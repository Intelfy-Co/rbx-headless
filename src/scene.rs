// Draws the 3D world a camera sees. Shapes, light and colors were measured on Studio's
// own captures; nothing here comes from its shaders.
use crate::clouds::Clouds;
use crate::grass::{Growth, Shade, grow};
use crate::lens;
use crate::painter::Image;
use crate::surfaces::{grain, tiles};
use crate::terrain::{Picture, Pictures};
use glam::{Mat3, Vec2, Vec3, vec2, vec3};
use mlua::{Lua, Result, Table, UserData, UserDataMethods, UserDataRef};
use std::collections::HashMap;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, OnceLock};

// Where in a pixel its four samples lie.
const SAMPLES: [(f32, f32); 4] = [
    (0.375, 0.125),
    (0.875, 0.375),
    (0.125, 0.625),
    (0.625, 0.875),
];
const NEAR: f32 = 0.05;
// How far water's ripples turn what it mirrors, and how far they turn the glitter on them,
// how wide that is and how strong.
const RIPPLE: f32 = 0.3;
// How high the bumps of plastic are next to those on Studio's picture of them, and how much
// the sun lights the axles of hinges.
const GRAIN: f32 = 0.48;
const AXLE: f32 = 0.99;
const GLITTER: (f32, f32, f32) = (0.7, 0.08, 0.02);

#[derive(Clone)]
struct Look {
    // As a light would add up: the square of the color shown.
    color: Vec3,
    clear: f32,
    // Neon shows its color whatever the light.
    bright: bool,
    // A ForceField: only its edges show, and where it nears what is behind it.
    force: bool,
    // Glass: it bends and colors what is behind it, and mirrors the sky at a slant.
    glass: bool,
    shadow: bool,
    // Whether it dims the light of lamps in the Soft style, however clear it is.
    dims: bool,
    double: bool,
    // Its shape can't shade itself.
    whole: bool,
    // How much of its own color gives way to what it mirrors.
    mirror: f32,
    // How much of what it mirrors takes on its own color.
    metal: f32,
    // How wide its highlights are, and how strong next to plastic's.
    rough: f32,
    shine: f32,
    // How far its bumps tip it either way, as the cosine that changes.
    bumps: f32,
    // Pictures on its faces, the last on top, and half its size for those that repeat.
    papers: Vec<Paper>,
    coat: Option<Arc<Coat>>,
    // Where on the fine bumps of plastic its faces start, and -1 when they lie upside down.
    grain: Option<[f32; 3]>,
    // What each side is covered with: studs, crosses, inlets or both, from 1, or nothing.
    tiles: Option<[u8; 6]>,
    // Where a mesh's middle is, and how the camera's ways turn to its own.
    middle: Option<(Vec3, Mat3)>,
    half: Vec3,
    // How it is covered: 1 as a wedge, 2 as a corner wedge, 3 as what is round.
    slope: u8,
    board: Option<Board>,
    flame: Option<Flame>,
    soils: Option<Arc<Vec<Soil>>>,
    water: Option<Water>,
    // Which Highlight it has, from 1.
    mark: u32,
    // Shows its own color whatever the light, as adornments do.
    flat: bool,
    // An adornment: no light finds it, or is kept by it, in the corners of the world.
    loose: bool,
    // A see-through handle, lit from where the camera is.
    handle: bool,
    // The axle of a hinge or a motor, lit in its own way.
    axle: bool,
    // Blades of grass, which let light through.
    grass: bool,
    // Its front only shows where it turns this far away from the camera, and its back
    // where its front doesn't.
    rim: Option<f32>,
    // Half of it shows through what hides it.
    ghost: bool,
    // Drawn over the finished picture, the lowest first.
    over: Option<i32>,
}

// A Highlight: its colors, how much of each shows, and whether it shows through what is in
// front of it.
struct Mark {
    fill: (Vec3, f32),
    edge: (Vec3, f32),
    over: bool,
}

// Terrain's water. What lies behind it shows as the ripples on it bend it.
#[derive(Clone)]
struct Water {
    // WaterTransparency and WaterReflectance.
    clear: f32,
    mirror: f32,
    // A picture of the ways its ripples face.
    ripples: Image,
}

// A picture of all that is not see-through: the light at every pixel, and one over its depth.
struct Behind {
    colors: Vec<Vec3>,
    near: Vec<f32>,
}

// Rows of a picture while they are drawn: the light of every sample, one over its depth, and
// the triangle it shows.
struct Rows {
    colors: Vec<[Vec3; 4]>,
    depth: Vec<[f32; 4]>,
    first: Vec<[u32; 4]>,
}

// A material of terrain: its color on top, on its sides and underneath, as a light would add
// up, how rough it is and how far its bumps tip it.
struct Soil {
    colors: [Vec3; 3],
    glows: Vec3,
    rough: f32,
    bumps: f32,
    // Whether grass grows on it, which leaves it without a shine.
    grown: bool,
}

// What a Beam, a Trail or a particle shines with. Its corners have a color each, in place of
// the way they face, and how much of it shows, after their place on its picture.
#[derive(Clone)]
struct Flame {
    influence: f32,
    // Its Brightness, which LightInfluence takes the place of.
    bright: f32,
    // How much it adds to what is behind it instead of covering that: LightEmission.
    adds: f32,
    picture: Option<Image>,
    // Whether its picture repeats.
    wraps: bool,
    // How near to what is behind it it starts to fade.
    soft: f32,
    // How far on the picture the next one of a flipbook is, and how much of it shows.
    next: ([f32; 2], f32),
    // Whether the middle of its picture is white and its color is not its picture's.
    star: bool,
}

// What a SurfaceGui or BillboardGui shows: its LightInfluence, its Brightness, and the look
// of the part it is on, whose shade it never gets.
#[derive(Clone)]
struct Board {
    influence: f32,
    bright: f32,
    on: u32,
}

// A Decal, a Texture, or what a mesh is covered with.
#[derive(Clone)]
struct Paper {
    // Whether it is what a mesh is covered with, and repeats past its edges.
    skin: bool,
    // Whether the color of the part shows where its picture is clear, whose own colors are
    // already less by that.
    over: bool,
    // Which faces have it: a bit for each NormalId.
    faces: u8,
    picture: Image,
    tint: Vec3,
    clear: f32,
    // The studs that each repeat takes, and those before the first.
    tile: Option<([f32; 2], [f32; 2])>,
}

// A SurfaceAppearance: what a mesh is made of at each place of its picture.
struct Coat {
    color: Option<Image>,
    tint: Vec3,
    // What the clear places of its color do: 0 let the color of the part show, 1 let what
    // is behind it show, and 2 take on less of the tint.
    mode: u8,
    // Which way it faces, how rough and how much of a metal it is, and how much it glows.
    bumps: Option<Image>,
    rough: Option<Image>,
    metal: Option<Image>,
    glow: Option<Image>,
    glows: Vec3,
}

impl Soil {
    // Its color where it faces some way.
    fn over(&self, way: Vec3) -> Vec3 {
        let [top, side, under] = self.colors;
        let part = |a: f32, b: f32, v: f32| {
            let v = ((v - a) / (b - a)).clamp(0.0, 1.0);
            v * v * (3.0 - 2.0 * v)
        };
        side.lerp(top, part(0.36, 0.5, way.y))
            .lerp(under, part(0.6, 0.78, -way.y))
    }
}

struct Triangle {
    at: [Vec3; 3],
    normal: [Vec3; 3],
    look: u32,
    // Where its corners lie on the box of the shape, from -1 to 1, and which faces of
    // the box it covers. On a mesh, where they lie on its picture.
    lay: [Vec3; 3],
    faces: u8,
}

impl Triangle {
    // How much of a ForceField's color shows by how far it turns from who looks.
    fn rim(&self, ray: Vec3) -> f32 {
        let n = self.among(self.normal, ray).normalize_or_zero();
        let away = 1.0 - n.dot(ray).abs() / ray.length();
        ((away.powi(4) - 0.1) / 0.9).max(0.05)
    }

    // Where a ray from the camera meets its plane, as its corners are laid out.
    fn on(&self, ray: Vec3) -> Vec3 {
        self.among(self.lay, ray)
    }

    // The same for other places of its corners.
    fn among(&self, on: [Vec3; 3], ray: Vec3) -> Vec3 {
        let (e, f) = (self.at[1] - self.at[0], self.at[2] - self.at[0]);
        let out = e.cross(f);
        let r = ray * (out.dot(self.at[0]) / out.dot(ray)) - self.at[0];
        let area = out.length_squared();
        let v = r.cross(f).dot(out) / area;
        let w = e.cross(r).dot(out) / area;
        on[0] * (1.0 - v - w) + on[1] * v + on[2] * w
    }
    // How far across and down its corners are from where the bumps of plastic start, in
    // studs. On a mesh that is its middle, and they lie as on the side of a box that it
    // faces most.
    fn grained(&self, look: &Look) -> [Vec3; 3] {
        let on = |(u, v): (f32, f32)| vec3(u, v, 0.0);
        let Some((at, turn)) = look.middle else {
            return self.lay.map(|p| on(grained(self.faces, look.half, p)));
        };
        let way = turn * (self.at[1] - self.at[0]).cross(self.at[2] - self.at[0]);
        let far = way.abs();
        let (face, side) = if far.y >= far.x && far.y >= far.z {
            (1, way.y)
        } else if far.x > far.z {
            (0, way.x)
        } else {
            (2, way.z)
        };
        let face = if side < 0.0 { face + 3 } else { face };
        self.at.map(|p| {
            let (u, v) = laid(face, 3, turn * (p - at));
            on((u * 2.0 - 1.0, v * 2.0 - 1.0))
        })
    }

    // The ways across and up its picture, or none where it has no place on it.
    fn along(&self, on: [Vec3; 3]) -> Option<(Vec3, Vec3)> {
        let (e, f) = (self.at[1] - self.at[0], self.at[2] - self.at[0]);
        let (a, b) = (on[1] - on[0], on[2] - on[0]);
        let all = a.x * b.y - b.x * a.y;
        let across = (e * b.y - f * a.y) / all;
        let down = (f * a.x - e * b.x) / all;
        (all.abs() > 1e-12).then_some((across, -down))
    }

    // What its corners have there, for a flame: its color, and its place and how much shows.
    fn burns(&self, ray: Vec3) -> (Vec3, Vec3) {
        let (e, f) = (self.at[1] - self.at[0], self.at[2] - self.at[0]);
        let out = e.cross(f);
        let r = ray * (out.dot(self.at[0]) / out.dot(ray)) - self.at[0];
        let area = out.length_squared();
        let v = (r.cross(f).dot(out) / area).clamp(0.0, 1.0);
        let w = (e.cross(r).dot(out) / area).clamp(0.0, 1.0 - v);
        let mix = |c: &[Vec3; 3]| c[0] * (1.0 - v - w) + c[1] * v + c[2] * w;
        (mix(&self.normal), mix(&self.lay))
    }
}

// A PointLight, SpotLight or SurfaceLight.
struct Lamp {
    at: Vec3,
    // Where it points and the cosine of half its angle, or nothing for all around.
    cone: Option<(Vec3, f32)>,
    // Halves of the sides of the face that shines.
    sheet: Option<(Vec3, Vec3)>,
    range: f32,
    color: Vec3,
    shadows: bool,
    // The looks of the part it is in, which it shines through.
    own: (u32, u32),
}

impl Lamp {
    // Which way it is from a place, and how much of its light gets there.
    fn reach(&self, p: Vec3, range: f32) -> (Vec3, f32) {
        let mut from = self.at;
        if let Some((a, b)) = self.sheet {
            let off = p - from;
            from += a * (off.dot(a) / a.length_squared()).clamp(-1.0, 1.0);
            from += b * (off.dot(b) / b.length_squared()).clamp(-1.0, 1.0);
        }
        let to = from - p;
        let far = to.length().max(1e-4);
        let x = far / range;
        let toward = to / far;
        if x >= 1.0 {
            return (toward, 0.0);
        }
        // Full light over most of its range.
        let y = 5.78 * (1.0 - x * x).powi(2);
        let mut much = y / (1.0 + y.powi(7)).powf(1.0 / 7.0);
        if let Some((way, least)) = self.cone {
            let u = (-toward.dot(way) - least) / (1.0 - least).max(1e-4);
            much *= u.clamp(0.0, 1.0).powi(2);
            if self.sheet.is_some() && much > 0.0 {
                // The further from its middle, the wider it shines.
                let level = -toward.dot(way);
                much *= level.powf(-0.26 * (from - self.at).length().min(8.0));
            }
        }
        (toward, much)
    }
}

impl Lamp {
    // How much of its light gets to the middle of a cell of the air.
    fn fills(&self, p: Vec3) -> f32 {
        let mut from = self.at;
        if let Some((a, b)) = self.sheet {
            let off = p - from;
            from += a * (off.dot(a) / a.length_squared()).clamp(-1.0, 1.0);
            from += b * (off.dot(b) / b.length_squared()).clamp(-1.0, 1.0);
        }
        let to = from - p;
        let far = to.length();
        // Full light near it, then the further it reaches the more gently it ends.
        const ENDS: [(f32, f32); 8] = [
            (0.0, 1.4),
            (12.0, 1.25),
            (16.0, 1.3),
            (20.0, 1.6),
            (30.0, 2.0),
            (40.0, 2.6),
            (50.0, 3.15),
            (60.0, 3.9),
        ];
        let i = ENDS.iter().rposition(|e| e.0 <= self.range).unwrap_or(0);
        let (a, b) = (ENDS[i], ENDS[(i + 1).min(ENDS.len() - 1)]);
        let bend = a.1 + (b.1 - a.1) * ((self.range - a.0) / (b.0 - a.0).max(1.0)).min(1.0);
        let left = (3.7 * (1.0 - far / self.range.max(1e-3))).clamp(0.0, 1.0);
        let mut much = left.powf(bend);
        if let Some((way, least)) = self.cone {
            let level = if far > 1e-3 { -to.dot(way) / far } else { 1.0 };
            much *= ((level - least) / (1.0 - least).max(1e-4)).clamp(0.0, 1.0);
        }
        much
    }
}

// What an Atmosphere does.
struct Air {
    // How much is lost for each stud.
    thick: f32,
    offset: f32,
    // The color of the haze, and how much of it covers the sky at each of HEIGHTS.
    haze: Vec3,
    much: Vec<f32>,
    // How much of the sky is gone at each of them.
    hides: Vec<f32>,
    // How much of the sun's glare there is at each of them.
    shine: Vec<f32>,
    // What near things fade to: the mean of the sky.
    near: Vec3,
    // The sun's light in the haze, the way it comes from and how soon each color of it
    // is gone further from there.
    glare: Vec3,
    toward: Vec3,
    decay: Vec3,
}

const HEIGHTS: [f32; 15] = [
    0.0, 0.5, 1.0, 2.0, 3.0, 5.0, 7.0, 10.0, 16.0, 25.0, 35.0, 50.0, 60.0, 70.0, 90.0,
];

impl Air {
    fn glare(&self, way: Vec3) -> Vec3 {
        if self.glare == Vec3::ZERO {
            return Vec3::ZERO;
        }
        // 1 towards the sun and 0 the other way.
        let near = 0.5 + 0.5 * way.normalize_or_zero().dot(self.toward);
        self.glare * self.decay.map(|d| near.max(1e-6).powf(d))
    }
}

// What a list that goes by HEIGHTS has for a way up to the sky.
fn by_height(list: &[f32], up: f32) -> f32 {
    let at = up.clamp(0.0, 1.0).asin().to_degrees();
    let i = HEIGHTS
        .partition_point(|h| *h <= at)
        .clamp(1, HEIGHTS.len() - 1);
    let t = (at - HEIGHTS[i - 1]) / (HEIGHTS[i] - HEIGHTS[i - 1]);
    list[i - 1] + (list[i] - list[i - 1]) * t
}

// How open to the sky places around the camera are, in cells of 4 studs. Light comes
// down through every cell that nothing covers and spreads to the ones beside it.
struct Open {
    // The world position of its low corner, and its size in cells.
    low: Vec3,
    size: [usize; 3],
    cells: Vec<f32>,
}

const CELL: f32 = 4.0;
// The light of lamps in them is known to one part in so many.
const STEPS: f32 = 42.5;

// The triangles of one of the meshes that come with Studio, as `mesh` takes them, or
// nothing when it isn't installed or the file is of a kind not known.
pub fn meshed(name: &str) -> Option<Vec<u8>> {
    if name.contains("..") {
        return None;
    }
    let data = std::fs::read(crate::native::content()?.join(name)).ok()?;
    let short =
        |at: usize| Some(u16::from_le_bytes(data.get(at..at + 2)?.try_into().ok()?) as usize);
    let long =
        |at: usize| Some(u32::from_le_bytes(data.get(at..at + 4)?.try_into().ok()?) as usize);
    let start = data.iter().position(|b| *b == b'\n')? + 1;
    let head = start + short(start)?;
    // Where the corners and the faces are, and how far apart.
    let (wide, corners, faces, bones) = match data.get(8)? {
        b'2' => (
            *data.get(start + 2)? as usize,
            long(start + 4)?,
            long(start + 8)?,
            0,
        ),
        b'3' => (
            *data.get(start + 2)? as usize,
            long(start + 8)?,
            long(start + 12)?,
            0,
        ),
        b'4' | b'5' => (40, long(start + 4)?, long(start + 8)?, short(start + 14)?),
        _ => return None,
    };
    let list = head + corners * wide + if bones > 0 { corners * 8 } else { 0 };
    let mut out = Vec::with_capacity(faces * 96);
    for i in 0..faces {
        let at = [0, 1, 2].map(|k| long(list + i * 12 + k * 4));
        for (part, long) in [(0, 12), (12, 12), (24, 8)] {
            for v in at {
                let from = head + v? * wide + part;
                out.extend_from_slice(data.get(from..from + long)?);
            }
        }
    }
    Some(out)
}

// What a pixel sees of a picture, given where it, the pixel to its right and the one below it
// lie on it, from 0 to 1.
fn taken(picture: &Image, on: [(f32, f32); 3], wrap: bool) -> [f32; 4] {
    let (wide, high) = (picture.size().0 as f32, picture.size().1 as f32);
    let on = on.map(|(u, v)| (u * wide, v * high));
    let long = |i: usize| {
        let (x, y) = (on[i].0 - on[0].0, on[i].1 - on[0].1);
        ((x * x + y * y).sqrt().max(1e-6), (x, y))
    };
    let (a, b) = (long(1), long(2));
    let (more, less) = if a.0 > b.0 { (a, b) } else { (b, a) };
    // Several places along a stretch that is longer than it's wide.
    let n = (more.0 / less.0.max(1.0)).ceil().clamp(1.0, 8.0);
    let small = less.0.max(more.0 / n).max(1.0) as f64;
    let mut sum = [0.0f32; 4];
    for i in 0..n as usize {
        let k = (i as f32 + 0.5) / n - 0.5;
        let (u, v) = (on[0].0 + more.1.0 * k, on[0].1 + more.1.1 * k);
        let c = picture.sample(u as f64, v as f64, small, false, wrap);
        for (to, c) in sum.iter_mut().zip(c) {
            *to += c as f32 / n / 255.0;
        }
    }
    sum
}

// A part as the grid of open cells sees it: its place, half its size and its shape.
struct Solid {
    at: Vec3,
    turn: Mat3,
    half: Vec3,
    kind: String,
    // How much of the light it stops: less when it's see-through.
    stops: f32,
    look: u32,
    // Whether it keeps the sky out as well, which what is nearly clear does not.
    sky: bool,
}
// A bit of the surface of a mesh or of terrain.
struct Shell {
    at: Vec3,
    // Its largest shadow along an axis and all of it, in sides of a cell.
    part: f32,
    all: f32,
    look: u32,
    sky: bool,
}

impl Solid {
    // Whether a place inside its box, from -1 to 1, is in the shape itself.
    fn holds(&self, p: Vec3) -> bool {
        match self.kind.as_str() {
            "Wedge" => p.y <= p.z,
            "CornerWedge" => p.y <= p.x && p.y <= -p.z,
            "Ball" => p.length_squared() <= 1.0,
            "Cylinder" => p.y * p.y + p.z * p.z <= 1.0,
            _ => true,
        }
    }

    // Whether it is a block along the axes of the world.
    fn square(&self) -> bool {
        let axes = [self.turn.x_axis, self.turn.y_axis, self.turn.z_axis];
        self.kind == "Block" && axes.iter().all(|a| a.abs().max_element() > 0.99999)
    }

    // How much of the light of a lamp going along each axis cells keep, in the Soft style.
    fn bars(&self, low: Vec3, size: [usize; 3], mut add: impl FnMut(usize, Vec3)) {
        if self.square() {
            // As much as its part of the cell's side, however thin it is.
            let thick =
                (self.turn.abs() * self.half * 2.0 / CELL).clamp(Vec3::splat(1e-4), Vec3::ONE);
            self.fill(low, size, |i, much| add(i, self.stops * much / thick));
            return;
        }
        // Any other shape fills the cells whose middle is in it, taken at least a cell
        // thick, and a little of those beside it. Both were fitted to pictures of Studio's.
        const NEAR: f32 = 1.7;
        const BESIDE: f32 = 0.05;
        const WITHIN: f32 = 0.95;
        let half = self.half.max(Vec3::splat(CELL / 2.0));
        let reach = self.turn.abs() * half + NEAR;
        let from = ((self.at - reach - low) / CELL).floor().max(Vec3::ZERO);
        let to = ((self.at + reach - low) / CELL).ceil();
        let to = [0, 1, 2].map(|k| (to[k].max(0.0) as usize).min(size[k]));
        for y in from.y as usize..to[1] {
            for z in from.z as usize..to[2] {
                for x in from.x as usize..to[0] {
                    let middle = low + (vec3(x as f32, y as f32, z as f32) + 0.5) * CELL;
                    let p = self.turn.transpose() * (middle - self.at);
                    let q = p.abs() - half;
                    // How far inside it is.
                    let deep = match self.kind.as_str() {
                        "Ball" => half.min_element() - p.length(),
                        kind => {
                            let q = match kind {
                                "Cylinder" => {
                                    vec3(q.x, p.y.hypot(p.z) - half.y.min(half.z), f32::MIN)
                                }
                                _ => q,
                            };
                            let sides = match q.max_element() {
                                most if most > 0.0 => -q.max(Vec3::ZERO).length(),
                                most => -most,
                            };
                            let slope = |a: f32, b: f32, h: f32, k: f32| {
                                (b / k - a / h) / (1.0 / h).hypot(1.0 / k)
                            };
                            match kind {
                                "Wedge" => sides.min(slope(p.y, p.z, half.y, half.z)),
                                "CornerWedge" => sides
                                    .min(slope(p.y, p.x, half.y, half.x))
                                    .min(slope(p.y, -p.z, half.y, half.z)),
                                _ => sides,
                            }
                        }
                    };
                    let much = match deep {
                        d if d >= 0.0 => WITHIN + (1.0 - WITHIN) * (2.0 * d / CELL).min(1.0),
                        d if d > -NEAR => BESIDE,
                        _ => continue,
                    };
                    add(
                        (y * size[2] + z) * size[0] + x,
                        Vec3::splat(self.stops * much),
                    );
                }
            }
        }
    }

    // Tells how much of each cell it fills.
    fn fill(&self, low: Vec3, size: [usize; 3], mut add: impl FnMut(usize, f32)) {
        let place = |x: usize, y: usize, z: usize| (y * size[2] + z) * size[0] + x;
        if self.square() {
            let reach = self.turn.abs() * self.half;
            let (a, b) = (
                (self.at - reach - low) / CELL,
                (self.at + reach - low) / CELL,
            );
            let cells = |k: usize| {
                let (from, to) = (a[k].max(0.0), b[k].min(size[k] as f32));
                (from as usize..to.ceil().max(0.0) as usize)
                    .map(move |i| (i, (to.min(i as f32 + 1.0) - from.max(i as f32)).max(0.0)))
            };
            for (y, c) in cells(1) {
                for (z, b) in cells(2) {
                    for (x, a) in cells(0) {
                        add(place(x, y, z), a * b * c);
                    }
                }
            }
            return;
        }
        // Points a stud apart, of as much of it as is near.
        let middle = self.turn.transpose()
            * (low + vec3(size[0] as f32, size[1] as f32, size[2] as f32) * CELL / 2.0 - self.at);
        let across = 200.0;
        let steps = [0, 1, 2].map(|k| {
            let from = (middle[k] - across).max(-self.half[k]);
            let to = (middle[k] + across).min(self.half[k]);
            let n = ((to - from).ceil().max(0.0) as usize).max((to > from) as usize * 2);
            (from, (to - from) / n.max(1) as f32, n)
        });
        let part = steps[0].1 * steps[1].1 * steps[2].1 / (CELL * CELL * CELL);
        for i in 0..steps[0].2 {
            for j in 0..steps[1].2 {
                for k in 0..steps[2].2 {
                    let p = [i, j, k];
                    let v = [0, 1, 2].map(|a| steps[a].0 + (p[a] as f32 + 0.5) * steps[a].1);
                    let v = Vec3::from_array(v);
                    if self.holds(v / self.half) {
                        let q = (self.at + self.turn * v - low) / CELL;
                        if q.min_element() >= 0.0 && (0..3).all(|k| q[k] < size[k] as f32) {
                            add(place(q.x as usize, q.y as usize, q.z as usize), part);
                        }
                    }
                }
            }
        }
    }
}

impl Open {
    fn new(solids: &[Solid], shells: &[Shell], eye: Vec3) -> Open {
        let size = [160usize, 48, 160];
        let low = ((eye - vec3(320.0, 64.0, 320.0)) / CELL).round() * CELL;
        let layer = size[0] * size[2];
        let mut full = vec![0f32; layer * size[1]];
        for s in solids.iter().filter(|s| s.sky) {
            // One thinner than a cell counts as if it were a cell thick.
            let thin = (2.0 * s.half.min_element() / CELL).clamp(1e-4, 1.0) / s.stops;
            s.fill(low, size, |i, part| full[i] += part / thin);
        }
        for s in shells.iter().filter(|s| s.sky) {
            let q = (s.at - low) / CELL;
            if q.min_element() >= 0.0 && (0..3).all(|k| q[k] < size[k] as f32) {
                full[(q.y as usize * size[2] + q.z as usize) * size[0] + q.x as usize] += s.part;
            }
        }
        let mut cells = vec![1f32; full.len()];
        // What each cell of a layer passes on to the nine below it: what it got, less how
        // full it is.
        let mut above = vec![1f32; layer];
        for y in (0..size[1]).rev() {
            for (step, n) in [(1, size[0]), (size[0], size[2])] {
                above = (0..layer)
                    .map(|i| {
                        let k = i / step % n;
                        let a = if k > 0 { above[i - step] } else { 1.0 };
                        let b = if k + 1 < n { above[i + step] } else { 1.0 };
                        above[i] * 0.25 + (a + b) * 0.375
                    })
                    .collect();
            }
            let at = y * layer..(y + 1) * layer;
            // Four times over, a cell stays dark.
            for (c, v) in cells[at.clone()].iter_mut().zip(&above) {
                *c = 1.0 - (1.0 - v.min(1.0)).powi(4);
            }
            for (v, f) in above.iter_mut().zip(&full[at]) {
                *v = (*v - f).max(0.0);
            }
        }
        Open { low, size, cells }
    }

    fn at(&self, p: Vec3) -> f32 {
        let p = (p - self.low) / CELL - 0.5;
        let (f, t) = (p.floor(), p - p.floor());
        let mut sum = 0.0;
        for i in 0..8 {
            let d = [i & 1, i >> 1 & 1, i >> 2];
            let part: f32 = (0..3)
                .map(|k| if d[k] == 1 { t[k] } else { 1.0 - t[k] })
                .product();
            let q = [0, 1, 2].map(|k| f[k] as i64 + d[k] as i64);
            let inside = (0..3).all(|k| q[k] >= 0 && q[k] < self.size[k] as i64);
            let q = q.map(|v| v as usize);
            sum += part
                * if inside {
                    self.cells[(q[1] * self.size[2] + q[2]) * self.size[0] + q[0]]
                } else {
                    1.0
                };
        }
        sum
    }
}

impl Light {
    // What the sky's color some way is multiplied with.
    fn tint(&self, way: Vec3) -> Vec3 {
        let up = way.y / way.abs().max_element();
        let part = (0.73 - 0.78 * up).clamp(0.0, 1.0);
        let c = self.high.lerp(self.low, part);
        let glow = self.glow_high.lerp(self.glow_low, part);
        c * c + glow * glow
    }
}

// How many rows are drawn at once.
const BAND: usize = 16;

fn workers() -> usize {
    std::thread::available_parallelism().map_or(4, |n| n.get())
}

// What of a triangle is in front of the camera, on the picture.
struct Patch {
    of: u32,
    corners: Vec<(f64, f64)>,
    // One over its depth at a place of the picture: a x + b y + c.
    depth: [f64; 3],
    rows: (usize, usize),
    columns: (usize, usize),
}

struct Light {
    ambient: Vec3,
    // The same where the sky can't reach.
    indoor: Vec3,
    sun: Vec3,
    toward: Vec3,
    shadows: bool,
    // How far around a place its shadow is looked for, in studs.
    soft: f32,
    exposure: f32,
    // How much of the sky lights things, and shows in them.
    diffuse: f32,
    specular: f32,
    // What the sky's colors are multiplied with, below the horizon and overhead.
    low: Vec3,
    high: Vec3,
    // The faint glow it has outside the day, in the same way.
    glow_low: Vec3,
    glow_high: Vec3,
    // The sky's light on a face, as nine smooth waves over directions.
    waves: [Vec3; 9],
    // The same where the sky can't reach.
    inside: [Vec3; 9],
    // The sun and the moon in the sky, and how many stars, of which `share` shows, each as
    // bright as `night`.
    bodies: Vec<Body>,
    stars: usize,
    night: f32,
    share: f32,
    clock: f64,
    // Whether lamps light the cells of the air, and those what is near them.
    airy: bool,
    // Where fog starts and ends, and its color.
    fog: Option<(f32, f32, Vec3)>,
    air: Option<Air>,
    clouds: Option<Clouds>,
    // The light of the sky on them, as waves.
    dusk: [Vec3; 9],
}

// The sun or the moon: where it is, half its size at a distance of one, and its picture.
struct Body {
    at: Vec3,
    half: f32,
    picture: Option<Side>,
    bright: f32,
    moon: bool,
}

// Something known for the middles of cells, kept by blocks of 8 x 8 x 8 of them.
#[derive(Default)]
struct Field {
    blocks: HashMap<[i32; 3], Vec<Vec3>>,
}

impl Field {
    fn place(cell: [i32; 3]) -> ([i32; 3], usize) {
        let [x, y, z] = cell.map(|v| (v & 7) as usize);
        (cell.map(|v| v >> 3), x + 8 * (y + 8 * z))
    }
    fn add(&mut self, cell: [i32; 3], more: Vec3) {
        let (block, at) = Field::place(cell);
        let block = self.blocks.entry(block);
        block.or_insert_with(|| vec![Vec3::ZERO; 512])[at] += more;
    }
    // Between the middles of the 8 cells around a place.
    fn at(&self, low: [i32; 3], t: Vec3) -> Vec3 {
        let mut sum = Vec3::ZERO;
        let mut last: Option<([i32; 3], &Vec<Vec3>)> = None;
        for i in 0..8 {
            let d = [i & 1, i >> 1 & 1, i >> 2];
            let (block, at) = Field::place([0, 1, 2].map(|k| low[k] + d[k]));
            let cells = match last {
                Some((of, cells)) if of == block => cells,
                _ => match self.blocks.get(&block) {
                    Some(cells) => cells,
                    None => continue,
                },
            };
            last = Some((block, cells));
            let part = |k: usize| if d[k] == 1 { t[k] } else { 1.0 - t[k] };
            sum += cells[at] * part(0) * part(1) * part(2);
        }
        sum
    }
}

struct Scene {
    // Drawn for a ViewportFrame: without a sky behind it, in the colors shown.
    bare: bool,
    w: usize,
    h: usize,
    // Pixels for a slope of one.
    scale: f64,
    view: Mat3,
    light: Light,
    looks: Vec<Look>,
    // How far the center of each look is, for those that are see-through.
    far: Vec<f32>,
    triangles: Vec<Triangle>,
    // Front, back, left, right, up and down.
    sky: Heaven,
    // What stands in for the sky where it can't reach.
    room: Heaven,
    eye: Vec3,
    solids: Vec<Solid>,
    // Places on the triangles of meshes, and how much of a cell each fills.
    shells: Vec<Shell>,
    open: Option<Open>,
    lamps: Vec<Lamp>,
    // The lamps' light in the cells of the air, for beams, particles and the Soft style.
    field: OnceLock<Field>,
    // What the grass near the camera shades.
    shade: OnceLock<Shade>,
    bloom: lens::Bloom,
    blur: f32,
    grade: Option<lens::Grade>,
    focus: Option<lens::Focus>,
    rays: Option<lens::Rays>,
    marks: Vec<Mark>,
}

fn squared(c: [f32; 3]) -> Vec3 {
    let c = Vec3::from_array(c) / 255.0;
    c * c
}

// The last step of a picture: a curve of each color, by its value where 255 is full
// light. It keeps room for more light than that.
const CURVE: [(f32, f32); 36] = [
    (0.0, 0.0),
    (8.0, 0.9),
    (16.0, 3.5),
    (24.0, 7.6),
    (32.0, 13.3),
    (40.0, 20.1),
    (48.0, 28.4),
    (56.0, 37.5),
    (64.0, 47.4),
    (72.0, 57.8),
    (80.0, 68.6),
    (88.0, 79.5),
    (96.0, 90.6),
    (104.0, 101.4),
    (112.0, 111.9),
    (120.0, 122.2),
    (128.0, 132.0),
    (136.0, 141.4),
    (144.0, 150.1),
    (152.0, 158.7),
    (160.0, 166.2),
    (168.0, 173.7),
    (176.0, 180.3),
    (184.0, 186.7),
    (192.0, 192.5),
    (200.0, 197.7),
    (208.0, 202.7),
    (216.0, 207.2),
    (224.0, 211.3),
    (232.0, 215.2),
    (240.0, 218.4),
    (248.0, 221.7),
    (255.0, 224.1),
    (310.0, 237.5),
    (361.0, 247.0),
    (440.0, 255.0),
];

fn shown(curve: &[(f32, f32)], v: f32) -> f32 {
    let v = v.clamp(0.0, curve[curve.len() - 1].0);
    let i = curve
        .partition_point(|p| p.0 <= v)
        .clamp(1, curve.len() - 1);
    let (a, b) = (curve[i - 1], curve[i]);
    a.1 + (b.1 - a.1) * (v - a.0) / (b.0 - a.0)
}

// A picture of the sky on one side, as squares of its colors.
struct Side {
    w: usize,
    h: usize,
    colors: Vec<[f32; 3]>,
}

impl Side {
    // A picture, darker the clearer it is.
    fn of(image: &Image) -> Side {
        let (w, h) = image.size();
        let colors = image.colors(|part| part);
        Side { w, h, colors }
    }

    // The same as a light, of which only so much gets through.
    fn lit(image: &Image) -> Side {
        let (w, h) = image.size();
        let colors = image.colors(f32::sqrt);
        Side { w, h, colors }
    }

    // One of Studio's sky.
    fn blocks(data: &[u8]) -> Option<Side> {
        let word = |at: usize| Some(u32::from_le_bytes(data.get(at..at + 4)?.try_into().ok()?));
        let (h, w) = (word(12)? as usize, word(16)? as usize);
        let colors = blocks(data)?;
        Some(Side { w, h, colors })
    }

    // The color at a place from 0 to 1, between its four nearest.
    fn at(&self, u: f32, v: f32) -> Vec3 {
        let (x, y) = (u * self.w as f32 - 0.5, v * self.h as f32 - 0.5);
        let (fx, fy) = (x - x.floor(), y - y.floor());
        let pick = |dx: i64, dy: i64| {
            let x = (x.floor() as i64 + dx).clamp(0, self.w as i64 - 1) as usize;
            let y = (y.floor() as i64 + dy).clamp(0, self.h as i64 - 1) as usize;
            Vec3::from_array(self.colors[y * self.w + x])
        };
        let above = pick(0, 0).lerp(pick(1, 0), fx);
        let below = pick(0, 1).lerp(pick(1, 1), fx);
        let c = above.lerp(below, fy) / 255.0;
        c * c
    }
}

// The colors in the blocks of a DDS file with DXT1 compression, as Studio's sky has.
pub fn blocks(data: &[u8]) -> Option<Vec<[f32; 3]>> {
    let word = |at: usize| Some(u32::from_le_bytes(data.get(at..at + 4)?.try_into().ok()?));
    let (h, w) = (word(12)? as usize, word(16)? as usize);
    if data.get(..4)? != b"DDS " || data.get(84..88)? != b"DXT1" || w * h > 1 << 26 {
        return None;
    }
    let mut colors = vec![[0.0; 3]; w * h];
    let mut at = 128;
    for y in (0..h).step_by(4) {
        for x in (0..w).step_by(4) {
            let (ends, bits) = (word(at)?, word(at + 4)?);
            at += 8;
            let (a, b) = (ends & 0xFFFF, ends >> 16);
            let open = |c: u32| {
                [
                    (c >> 11) as f32 * 255.0 / 31.0,
                    (c >> 5 & 63) as f32 * 255.0 / 63.0,
                    (c & 31) as f32 * 255.0 / 31.0,
                ]
            };
            let (p, q) = (open(a), open(b));
            let mix = |t: f32| std::array::from_fn(|k| p[k] + (q[k] - p[k]) * t);
            let four = if a > b {
                [p, q, mix(1.0 / 3.0), mix(2.0 / 3.0)]
            } else {
                [p, q, mix(0.5), [0.0; 3]]
            };
            for i in 0..16 {
                let (px, py) = (x + i % 4, y + i / 4);
                if px < w && py < h {
                    colors[py * w + px] = four[(bits >> (2 * i) & 3) as usize];
                }
            }
        }
    }
    Some(colors)
}

// Boxes around boxes of triangles, to find what a ray meets.
struct Tree {
    nodes: Vec<(Vec3, Vec3, u32, u32)>,
    order: Vec<u32>,
    // The looks with holes, and how much shows of what has none.
    holes: HashMap<u32, (Arc<Coat>, f32)>,
}

impl Tree {
    fn new(triangles: &[Triangle], looks: &[Look]) -> Tree {
        let casts = |t: &Triangle| looks[t.look as usize].shadow;
        let mut order: Vec<u32> = (0..triangles.len() as u32)
            .filter(|i| casts(&triangles[*i as usize]))
            .collect();
        let mut tree = Tree {
            nodes: Vec::new(),
            order: Vec::new(),
            holes: HashMap::new(),
        };
        for (i, look) in looks.iter().enumerate() {
            if let Some(coat) = look
                .coat
                .as_ref()
                .filter(|c| c.mode == 1 && c.color.is_some())
            {
                tree.holes
                    .insert(i as u32, (coat.clone(), 1.0 - look.clear));
            }
        }
        if !order.is_empty() {
            let middles: Vec<Vec3> = triangles
                .iter()
                .map(|t| (t.at[0] + t.at[1] + t.at[2]) / 3.0)
                .collect();
            let n = order.len();
            tree.split(triangles, &middles, &mut order, 0, n);
        }
        tree.order = order;
        tree
    }
    fn split(&mut self, all: &[Triangle], middles: &[Vec3], order: &mut [u32], a: usize, b: usize) {
        let (mut low, mut high) = (Vec3::MAX, Vec3::MIN);
        let (mut near, mut far) = (Vec3::MAX, Vec3::MIN);
        for i in &order[a..b] {
            for p in all[*i as usize].at {
                (low, high) = (low.min(p), high.max(p));
            }
            let m = middles[*i as usize];
            (near, far) = (near.min(m), far.max(m));
        }
        let me = self.nodes.len();
        self.nodes.push((low, high, a as u32, (b - a) as u32));
        if b - a <= 4 {
            return;
        }
        let size = far - near;
        let axis = (0..3)
            .max_by(|i, j| size[*i].total_cmp(&size[*j]))
            .unwrap_or(0);
        let half = (a + b) / 2;
        order[a..b].select_nth_unstable_by(half - a, |i, j| {
            middles[*i as usize][axis].total_cmp(&middles[*j as usize][axis])
        });
        self.split(all, middles, order, a, half);
        // A node with no triangles of its own keeps where its second half begins.
        let second = self.nodes.len() as u32;
        self.nodes[me].2 = second;
        self.nodes[me].3 = 0;
        self.split(all, middles, order, half, b);
    }
    // Whether a ray enters anything, other than the `whole` round or flat-sided shape it
    // starts from. What it only leaves is behind the place, or touches it there.
    fn blocked(
        &self,
        all: &[Triangle],
        (own, whole): (u32, bool),
        from: Vec3,
        way: Vec3,
        (skip, most): (f32, f32),
        but: (u32, u32),
    ) -> bool {
        if self.nodes.is_empty() {
            return false;
        }
        let over = way.recip();
        // Where a ray enters the box of a node, if it does.
        let enters = |i: u32| {
            let (low, high, ..) = self.nodes[i as usize];
            let (a, b) = ((low - from) * over, (high - from) * over);
            let enter = a.min(b).max_element().max(0.0);
            (enter <= a.max(b).min_element().min(most)).then_some(enter)
        };
        // Halving never goes this deep.
        let mut stack = [0u32; 64];
        let mut high = usize::from(enters(0).is_some());
        while high > 0 {
            high -= 1;
            let i = stack[high];
            let (.., start, count) = self.nodes[i as usize];
            if count == 0 {
                // The half it enters first is next.
                let (a, b) = (enters(i + 1), enters(start));
                let (last, next) = match (a, b) {
                    (Some(x), Some(y)) if x > y => (Some(i + 1), Some(start)),
                    (a, b) => (b.map(|_| start), a.map(|_| i + 1)),
                };
                for node in [last, next].into_iter().flatten() {
                    stack[high] = node;
                    high += 1;
                }
                continue;
            }
            for k in start..start + count {
                let t = &all[self.order[k as usize] as usize];
                if (t.look == own && whole) || (but.0..but.1).contains(&t.look) {
                    continue;
                }
                if self.stops(t, from, way, (skip, most)) {
                    return true;
                }
            }
        }
        false
    }

    // Whether one triangle keeps a ray's light off.
    fn stops(&self, t: &Triangle, from: Vec3, way: Vec3, (skip, most): (f32, f32)) -> bool {
        let [p, q, r] = t.at;
        let (e, f) = (q - p, r - p);
        let c = way.cross(f);
        // Shade comes from the sides that face the light, so what lies low over a place
        // still shades it.
        let det = e.dot(c);
        if det > -1e-12 {
            return false;
        }
        let s = (from - p) / det;
        let u = s.dot(c);
        let d = s.cross(e);
        let v = way.dot(d);
        if !(u >= 0.0 && v >= 0.0 && u + v <= 1.0 && f.dot(d) > skip && f.dot(d) < most) {
            return false;
        }
        // What shows less than a quarter has no shade.
        if !self.holes.is_empty()
            && let Some((coat, much)) = self.holes.get(&t.look)
            && let Some(picture) = &coat.color
        {
            let on = t.lay[0] * (1.0 - u - v) + t.lay[1] * u + t.lay[2] * v;
            return taken(picture, [(on.x, on.y); 3], true)[3] * much > 0.253;
        }
        true
    }

    // Finds all that could stop any ray one way that starts within some distance of a
    // place, or gives up when that is too much. `u32::MAX` alone is something that stops
    // them all.
    fn around(
        &self,
        all: &[Triangle],
        ((own, whole), but): ((u32, bool), (u32, u32)),
        from: Vec3,
        way: Vec3,
        (wide, skip, most): (f32, f32, f32),
        found: &mut [u32; 48],
    ) -> Option<usize> {
        if self.nodes.is_empty() {
            return Some(0);
        }
        let over = way.recip();
        let wide = wide * 1.001 + 1e-4;
        let enters = |i: u32| {
            let (low, high, ..) = self.nodes[i as usize];
            let (a, b) = ((low - wide - from) * over, (high + wide - from) * over);
            a.min(b).max_element().max(-wide) <= a.max(b).min_element().min(most + wide)
        };
        let mut stack = [0u32; 64];
        let mut high = usize::from(enters(0));
        let mut many = 0;
        while high > 0 {
            high -= 1;
            let i = stack[high];
            let (.., start, count) = self.nodes[i as usize];
            if count == 0 {
                for node in [start, i + 1] {
                    if enters(node) {
                        stack[high] = node;
                        high += 1;
                    }
                }
                continue;
            }
            for k in start..start + count {
                let of = self.order[k as usize];
                let t = &all[of as usize];
                if (t.look == own && whole) || (but.0..but.1).contains(&t.look) {
                    continue;
                }
                let [p, q, r] = t.at;
                let (e, f) = (q - p, r - p);
                let c = way.cross(f);
                let det = e.dot(c);
                if det > -1e-12 {
                    continue;
                }
                // How far outside its sides the middle one is.
                let past = |on: Vec3, m: Vec3| (from - on).dot(m) / m.length().max(1e-9);
                let out = past(p, c)
                    .max(past(p, e.cross(way)))
                    .max(past(q, way.cross(q - r)));
                if out > wide {
                    continue;
                }
                let n = e.cross(f);
                let level = det.abs() / n.length().max(1e-12);
                let far = (p - from).dot(n) / way.dot(n);
                let sway = wide * (1.0 + 1.0 / level.max(1e-6));
                if far + sway < skip || far - sway > most {
                    continue;
                }
                if out < -wide
                    && far - sway > skip
                    && far + sway < most
                    && !self.holes.contains_key(&t.look)
                {
                    found[0] = u32::MAX;
                    return Some(1);
                }
                *found.get_mut(many)? = of;
                many += 1;
            }
        }
        Some(many)
    }
}

// Fills the rows of something in parts, on every core.
pub fn rows<T: Send>(w: usize, out: &mut [T], work: impl Fn(usize, &mut [T]) + Sync) {
    let parts: Mutex<Vec<(usize, &mut [T])>> =
        Mutex::new(out.chunks_mut((w * BAND).max(1)).enumerate().collect());
    std::thread::scope(|s| {
        for _ in 0..workers() {
            s.spawn(|| {
                while let Some((i, part)) = parts.lock().ok().and_then(|mut r| r.pop()) {
                    work(i * BAND, part);
                }
            });
        }
    });
}

impl Scene {
    // Cuts what is behind the camera off a triangle and puts the rest on the picture.
    fn place(&self, of: u32, t: &Triangle) -> Option<Patch> {
        let out = (t.at[1] - t.at[0]).cross(t.at[2] - t.at[0]);
        let away = out.dot(t.at[0]);
        if away == 0.0 || (away > 0.0 && !self.looks[t.look as usize].double) {
            return None;
        }
        let mut seen: Vec<Vec3> = Vec::with_capacity(4);
        for i in 0..3 {
            let (a, b) = (t.at[i], t.at[(i + 1) % 3]);
            if a.z <= -NEAR {
                seen.push(a);
            }
            if (a.z <= -NEAR) != (b.z <= -NEAR) {
                seen.push(a + (b - a) * ((-NEAR - a.z) / (b.z - a.z)));
            }
        }
        if seen.len() < 3 {
            return None;
        }
        let (w, h) = (self.w as f64, self.h as f64);
        let mut corners: Vec<(f64, f64)> = seen
            .iter()
            .map(|p| {
                let far = -p.z as f64;
                let (x, y) = (p.x as f64 / far, p.y as f64 / far);
                (w / 2.0 + x * self.scale, h / 2.0 - y * self.scale)
            })
            .collect();
        // Clockwise on the picture, whichever side is seen.
        if away < 0.0 {
            corners.reverse();
        }
        let (mut low, mut high) = ((f64::MAX, f64::MAX), (f64::MIN, f64::MIN));
        for c in &corners {
            low = (low.0.min(c.0), low.1.min(c.1));
            high = (high.0.max(c.0), high.1.max(c.1));
        }
        if high.0 <= 0.0 || high.1 <= 0.0 || low.0 >= w || low.1 >= h {
            return None;
        }
        // The ray through (x, y) is ((x - w/2) / s, (h/2 - y) / s, -1), and it meets the
        // plane n·p = d at a depth of d / n·ray.
        let (n, d) = (out.as_dvec3(), away as f64);
        let depth = [
            n.x / self.scale / d,
            -n.y / self.scale / d,
            (-n.x * w / 2.0 / self.scale + n.y * h / 2.0 / self.scale - n.z) / d,
        ];
        Some(Patch {
            of,
            corners,
            depth,
            rows: (low.1.max(0.0) as usize, (high.1.ceil().min(h)) as usize),
            columns: (low.0.max(0.0) as usize, (high.0.ceil().min(w)) as usize),
        })
    }

    fn ray(&self, x: f32, y: f32) -> Vec3 {
        let s = self.scale as f32;
        vec3(
            (x - self.w as f32 / 2.0) / s,
            (self.h as f32 / 2.0 - y) / s,
            -1.0,
        )
    }

    // The sky's color some way, behind any haze.
    fn heaven(&self, sky: Vec3, way: Vec3) -> Vec3 {
        let c = sky * self.light.tint(way);
        match &self.light.air {
            Some(air) => {
                let up = way.normalize().y;
                c * (1.0 - by_height(&air.hides, up))
                    + air.haze * by_height(&air.much, up)
                    + air.glare(way) * by_height(&air.shine, up)
            }
            None => c,
        }
    }

    // What fog and air leave of a color seen along a ray from so far away.
    fn faded(&self, c: Vec3, ray: Vec3, far: f32) -> Vec3 {
        if let Some(air) = &self.light.air {
            let lost = 1.0 - (-air.thick * far).exp();
            // Further away it's the sky behind that shows, unless Offset holds it back.
            const TURN: [(f32, f32); 11] = [
                (0.0, 0.0),
                (0.133, 0.06),
                (0.25, 0.135),
                (0.335, 0.22),
                (0.415, 0.335),
                (0.5, 0.53),
                (0.551, 0.65),
                (0.658, 0.84),
                (0.75, 0.945),
                (0.805, 1.0),
                (1.0, 1.0),
            ];
            let way = self.view * ray;
            let own = shown(&TURN, lost.min(1.0 - air.offset));
            let sky = self.heaven(self.sky.at(way), way);
            return c.lerp((air.near + air.glare(way)).lerp(sky, own), lost);
        }
        if let Some((start, end, color)) = self.light.fog {
            let t = ((far - start) / (end - start).max(1e-3)).clamp(0.0, 1.0);
            return c.lerp(color, t * (1.0 + 0.35 * (1.0 - t)));
        }
        c
    }

    // The color shown of the papers on a face, and how much they hide of it. `at` gives the
    // place of a ray through the picture on the face. What covers a mesh all over is its
    // `skin`, and not one of the papers on it.
    fn covered(
        &self,
        look: &Look,
        t: &Triangle,
        at: impl Fn(Vec3) -> Vec3,
        ray: Vec3,
        skin: bool,
    ) -> (Vec3, f32) {
        let (mut color, mut hides) = (Vec3::ZERO, 0.0);
        let step = 1.0 / self.scale as f32;
        let places = [Vec3::ZERO, Vec3::X * step, Vec3::Y * -step].map(|d| at(ray + d));
        for paper in look.papers.iter().filter(|p| p.skin == skin) {
            for face in 0..6 {
                if paper.faces & t.faces & (1 << face) == 0 {
                    continue;
                }
                let on = places.map(|p| {
                    let (mut u, mut v) = if t.faces == u8::MAX {
                        (p.x, p.y)
                    } else {
                        laid(face, look.slope, p)
                    };
                    if let Some((every, off)) = paper.tile {
                        let (across, down) = match face {
                            0 | 3 => (look.half.z, look.half.y),
                            1 | 4 => (look.half.x, look.half.z),
                            _ => (look.half.x, look.half.y),
                        };
                        u = (u * across * 2.0 + off[0]) / every[0];
                        v = (v * down * 2.0 + off[1]) / every[1];
                    }
                    (u, v)
                });
                let wrap = paper.tile.is_some() || (paper.skin && look.board.is_none());
                let sum = taken(&paper.picture, on, wrap);
                if skin {
                    let c = vec3(sum[0], sum[1], sum[2]) * paper.tint;
                    if paper.over {
                        let own = look.color.map(f32::sqrt);
                        return (c + own * (1.0 - sum[3]), 1.0);
                    }
                    return (c, sum[3]);
                }
                let part = sum[3] * (1.0 - paper.clear);
                if part <= 0.0 {
                    continue;
                }
                let c = vec3(sum[0], sum[1], sum[2]) * paper.tint;
                let all = 1.0 - (1.0 - hides) * (1.0 - part);
                color = (color * hides * (1.0 - part) + c * part) / all;
                hides = all;
                break;
            }
        }
        (color, hides)
    }

    // The light of the lamps on a place, each with the way halfway to the camera.
    fn lamps(
        &self,
        tree: &Tree,
        own: (u32, bool),
        p: Vec3,
        (n, flat): (Vec3, Vec3),
        out: &mut Vec<(Vec3, Vec3)>,
    ) {
        // The soft style has their light from the cells of the air, a cell and a half off
        // the surface, whichever way that faces. Nothing glitters in it.
        if self.light.airy {
            out.push((self.glow(p + n * (1.5 * CELL)), Vec3::ZERO));
            return;
        }
        let eye = -p.normalize_or_zero();
        for lamp in &self.lamps {
            let (toward, mut much) = lamp.reach(p, lamp.range + 0.12);
            let facing = n.dot(toward);
            if much <= 0.0 || facing <= 0.0 {
                continue;
            }
            if lamp.shadows {
                // Shade falls from its middle.
                let to = lamp.at - p;
                let far = to.length().max(1e-4);
                let soft = far * 0.006;
                let ray = (to / far, soft, far - 0.05, lamp.own);
                much *= self.lit(tree, own, p, flat, facing, ray);
            }
            let light = lamp.color * much * facing;
            out.push((light, (eye + toward).normalize_or_zero()));
        }
    }

    // How much of each cell is in terrain, by where lines down through it go in and out.
    fn ground(&self, low: Vec3, size: [usize; 3], mut add: impl FnMut(usize, f32)) {
        let [w, h, d] = size;
        let soil: Vec<bool> = (self.looks.iter())
            .map(|l| l.soils.is_some() && !l.grass && l.dims)
            .collect();
        if !soil.contains(&true) {
            return;
        }
        let half = CELL / 2.0;
        let mut lines: Vec<Vec<(f32, bool)>> = vec![Vec::new(); w * d * 4];
        for t in self.triangles.iter().filter(|t| soil[t.look as usize]) {
            let c = t.at.map(|p| (self.view * p + self.eye - low) / half - 0.5);
            let least = c[0].min(c[1]).min(c[2]).ceil().max(Vec3::ZERO);
            let most = c[0].max(c[1]).max(c[2]).floor();
            let turn = (c[1] - c[0]).cross(c[2] - c[0]);
            if turn.y.abs() < 1e-9 {
                continue;
            }
            for z in least.z as i32..=(most.z as i32).min(2 * d as i32 - 1) {
                for x in least.x as i32..=(most.x as i32).min(2 * w as i32 - 1) {
                    // Off the lines the triangles meet on.
                    let p = vec3(x as f32 + 1.3e-3, 0.0, z as f32 + 0.7e-3);
                    let inside = (0..3).all(|k| {
                        let (a, b) = (c[k], c[(k + 1) % 3]);
                        ((b.z - a.z) * (p.x - a.x) - (b.x - a.x) * (p.z - a.z)) * turn.y >= 0.0
                    });
                    if inside {
                        let off = p - c[0];
                        let y = c[0].y - (turn.x * off.x + turn.z * off.z) / turn.y;
                        let line = &mut lines[x as usize + 2 * w * z as usize];
                        line.push(((y + 0.5) / 2.0, turn.y > 0.0));
                    }
                }
            }
        }
        for (k, line) in lines.iter_mut().enumerate() {
            line.sort_by(|a, b| b.0.total_cmp(&a.0));
            let (x, z) = (k % (2 * w) / 2, k / (2 * w) / 2);
            for (n, (top, up)) in line.iter().enumerate() {
                if !up {
                    continue;
                }
                let end = line.get(n + 1).map_or(0.0, |l| l.0).max(0.0);
                let top = top.min(h as f32);
                for y in end as usize..top.ceil().max(0.0) as usize {
                    let part = top.min(y as f32 + 1.0) - end.max(y as f32);
                    add(x + w * (y + h * z), part.max(0.0) / 4.0);
                }
            }
        }
    }

    // How much of a lamp's light gets to each cell around it, in the Soft style. It is
    // handed on from cell to cell, away from the lamp: each gets what the cells beside it
    // on the lamp's side have, each by the square of how far the lamp is along that axis,
    // less how full it is itself.
    fn spread(&self, lamp: &Lamp, at: Vec3, low: [i32; 3], size: [usize; 3]) -> Vec<f32> {
        let [w, h, d] = size;
        let mut full = vec![Vec3::ZERO; w * h * d];
        let corner = Vec3::from_array(low.map(|v| v as f32)) * CELL;
        for s in &self.solids {
            if (lamp.own.0..lamp.own.1).contains(&s.look) {
                continue;
            }
            // It fills by layers, a layer by its rows.
            s.bars(corner, size, |i, much| {
                full[i % w + w * (i / w / d + h * (i / w % d))] += much;
            });
        }
        for s in &self.shells {
            let q = (s.at - corner) / CELL;
            let inside = q.min_element() >= 0.0 && (0..3).all(|k| q[k] < size[k] as f32);
            if inside && !(lamp.own.0..lamp.own.1).contains(&s.look) {
                let i = q.x as usize + w * (q.y as usize + h * q.z as usize);
                // Fitted: a mesh that just fills a cell stops all the light.
                full[i] += Vec3::splat(s.all / 6.0);
            }
        }
        self.ground(corner, size, |i, much| full[i] += Vec3::splat(much));
        let at = at / CELL;
        // The way back to the lamp along each axis, and what it counts.
        let steps = [0, 1, 2].map(|k| {
            let from = at[k].floor() as i32 + 1 - low[k];
            let stride = [1, w, w * h][k] as isize;
            let near = (0..size[k] as i32).filter(move |i| *i >= from);
            let far = (0..size[k] as i32).rev().filter(move |i| *i < from);
            near.chain(far)
                .map(|i| {
                    let (back, link) = match i - from {
                        -1 | 0 => (0, 0.0),
                        a if a > 0 => (-stride, (i + low[k] - 1) as f32 - at[k]),
                        _ => (stride, (i + low[k]) as f32 - at[k]),
                    };
                    (i as usize * stride as usize, back, link * link)
                })
                .collect::<Vec<_>>()
        });
        let mut open = vec![1f32; w * h * d];
        for z in &steps[2] {
            for y in &steps[1] {
                for x in &steps[0] {
                    let i = x.0 + y.0 + z.0;
                    let (mut sum, mut all) = (0.0, 0.0);
                    for (k, (_, back, much)) in [x, y, z].into_iter().enumerate() {
                        if *back != 0 {
                            let before = open[(i as isize + back) as usize];
                            sum += much * (before - full[i][k]).max(0.0);
                            all += much;
                        }
                    }
                    if all > 1e-9 {
                        open[i] = sum / all;
                    }
                }
            }
        }
        open
    }

    // The lamps' light in the air, which beams and particles have. It is known for cells of
    // 4 studs, each the mean of 27 around it, and mixed between their middles.
    fn glow(&self, p: Vec3) -> Vec3 {
        let (low, t) = self.within(p);
        self.field.get().map_or(Vec3::ZERO, |f| f.at(low, t))
    }
    // The lowest of the 8 cells whose middles are around a place, and how far it is from that.
    fn within(&self, p: Vec3) -> ([i32; 3], Vec3) {
        let p = (self.view * p + self.eye) / CELL - 0.5;
        let f = p.floor();
        ([f.x as i32, f.y as i32, f.z as i32], p - f)
    }
    // The light of the lamps in all the cells around them that may be seen.
    fn field(&self) -> Field {
        let back = self.view.transpose();
        let mut out = Field::default();
        for lamp in &self.lamps {
            if lamp.at.z - lamp.range > 4.0 * CELL {
                continue;
            }
            let half = lamp.sheet.map_or(Vec3::ZERO, |(a, b)| {
                (self.view * a).abs() + (self.view * b).abs()
            });
            let middle = self.view * lamp.at + self.eye;
            let reach = half + lamp.range;
            // Its light gets to one cell more on every side.
            let low = ((middle - reach) / CELL).floor() - 1.0;
            let size = ((middle + reach) / CELL).floor() + 2.0 - low;
            let [w, h, d] = size.to_array().map(|v| v as usize);
            let low = low.to_array().map(|v| v as i32);
            let cell = |i: usize| [i % w, i / w % h, i / w / h];
            // Studio's SurfaceLights shine through everything here.
            let open = (lamp.shadows && lamp.sheet.is_none())
                .then(|| self.spread(lamp, middle, low, [w, h, d]));
            let mut full = vec![0f32; w * h * d];
            rows(w, &mut full, |y0, part| {
                for (i, v) in part.iter_mut().enumerate() {
                    let c = cell(y0 * w + i);
                    let at = Vec3::from_array([0, 1, 2].map(|k| (low[k] + c[k] as i32) as f32));
                    let open = open.as_ref().map_or(1.0, |o| o[y0 * w + i]);
                    *v = open * lamp.fills(back * ((at + 0.5) * CELL - self.eye));
                }
            });
            // The mean of three along each way in turn.
            for (step, long, k) in [(1, w, 0), (w, h, 1), (w * h, d, 2)] {
                let from = full.clone();
                for (i, v) in full.iter_mut().enumerate() {
                    let at = cell(i)[k];
                    let before = if at > 0 { from[i - step] } else { 0.0 };
                    let after = if at + 1 < long { from[i + step] } else { 0.0 };
                    *v = (before + from[i] + after) / 3.0;
                }
            }
            for (i, v) in full.iter().enumerate() {
                // It is kept in steps.
                let light = (lamp.color * *v * STEPS).floor() / STEPS;
                if light != Vec3::ZERO {
                    let c = cell(i);
                    out.add([0, 1, 2].map(|k| low[k] + c[k] as i32), light);
                }
            }
        }
        out
    }

    // A place on a beam, a trail or a particle. The light on it is the same whichever way
    // it faces: all of the sun's, and the mean of the sky's.
    fn flame(&self, flame: &Flame, tree: &Tree, t: &Triangle, ray: Vec3, p: Vec3) -> (Vec3, f32) {
        let (mut c, lay) = t.burns(ray);
        let mut part = lay.z;
        if let Some(picture) = &flame.picture {
            let (wide, high) = (picture.size().0 as f32, picture.size().1 as f32);
            let step = 1.0 / self.scale as f32;
            let on = |d: Vec3| {
                let at = t.on(ray + d);
                (at.x * wide, at.y * high)
            };
            let (at, right, down) = (on(Vec3::ZERO), on(Vec3::X * step), on(Vec3::Y * -step));
            let long = |q: (f32, f32)| {
                let (x, y) = (q.0 - at.0, q.1 - at.1);
                (x * x + y * y).sqrt()
            };
            // Unlike a part's, its picture is as blurred both ways where it is seen aslant.
            let small = long(right).max(long(down)).max(1.0) as f64;
            let mut sum = [0.0f32; 4];
            let ([du, dv], mix) = flame.next;
            for (much, off) in [(1.0 - mix, (0.0, 0.0)), (mix, (du * wide, dv * high))] {
                if much <= 0.0 {
                    continue;
                }
                let (u, v) = (at.0 + off.0, at.1 + off.1);
                let c = picture.sample(u as f64, v as f64, small, false, flame.wraps);
                for (to, c) in sum.iter_mut().zip(c) {
                    *to += c as f32 * much / 255.0;
                }
            }
            if flame.star {
                let white = (2.4 * (sum[3] - 0.46)).clamp(0.0, 1.0);
                c = c.lerp(Vec3::splat(c.max_element().max(1.0)), white);
            } else {
                c *= vec3(sum[0], sum[1], sum[2]);
            }
            part *= sum[3];
        }
        if part <= 0.0 {
            return (Vec3::ZERO, 0.0);
        }
        let mix = flame.influence.clamp(0.0, 1.0).sqrt();
        let mut sum = Vec3::splat(flame.bright * (1.0 - mix));
        if mix > 0.0 {
            let light = &self.light;
            let toward = light.toward;
            let lit = if light.shadows {
                let to = (toward, light.soft, f32::MAX, (0, 0));
                self.lit(tree, (u32::MAX, true), p, toward, 1.0, to)
            } else {
                1.0
            };
            let mut on = light.ambient + light.sun * lit;
            if !self.lamps.is_empty() {
                on += self.glow(p);
            }
            let open = match &self.open {
                Some(open) => open.at(self.view * p + self.eye),
                None => 1.0,
            };
            on += (light.indoor - light.ambient) * (1.0 - open);
            if light.diffuse > 0.0 {
                let mean = |waves: &[Vec3; 9]| waves[0] * 0.282_095;
                on += mean(&light.inside).lerp(mean(&light.waves), open) * light.diffuse;
            }
            sum += on * mix;
        }
        let mut c = c * c * sum * 0.97;
        // What it adds to the light behind it gets no color from fog or haze.
        let covers = 1.0 - flame.adds.clamp(0.0, 1.0);
        let far = p.length();
        if self.light.air.is_some() {
            let haze = self.faded(Vec3::ZERO, ray, far);
            c = c * (self.faded(Vec3::ONE, ray, far) - haze) + haze * covers;
        } else if let Some((start, end, color)) = self.light.fog {
            let t = 0.855 * ((far - start) / (end - start).max(1e-3)).clamp(0.0, 1.0);
            let root = |c: Vec3| vec3(c.x.sqrt(), c.y.sqrt(), c.z.sqrt());
            let mix = root(c) * (1.0 - t) + root(color) * (t * covers);
            c = mix * mix;
        }
        // What only adds may add more than all of its color.
        let most = if flame.adds >= 1.0 { f32::MAX } else { 1.0 };
        (c, part.min(most))
    }

    // The light a triangle sends along a ray, and how much it hides of what is behind.
    fn shade(&self, tree: &Tree, t: &Triangle, ray: Vec3, ao: f32) -> (Vec3, f32) {
        self.lit_as(tree, t, ray, ao, (None, None))
    }

    // The same, or what a paper of some color on it sends, which lies flat over its bumps.
    fn lit_as(
        &self,
        tree: &Tree,
        t: &Triangle,
        ray: Vec3,
        ao: f32,
        (paper, past): (Option<Vec3>, Option<Vec3>),
    ) -> (Vec3, f32) {
        let look = &self.looks[t.look as usize];
        let glass = look.glass && !self.bare;
        let (e, f) = (t.at[1] - t.at[0], t.at[2] - t.at[0]);
        let out = e.cross(f);
        let p = ray * (out.dot(t.at[0]) / out.dot(ray));
        let r = p - t.at[0];
        let area = out.length_squared();
        let v = (r.cross(f).dot(out) / area).clamp(0.0, 1.0);
        let w = (e.cross(r).dot(out) / area).clamp(0.0, 1.0 - v);
        let n = t.normal[0] * (1.0 - v - w) + t.normal[1] * v + t.normal[2] * w;
        let mut n = n.normalize_or(out.normalize_or_zero());
        if look.double && n.dot(ray) > 0.0 {
            n = -n;
        }
        let coat = look.coat.as_deref();
        let place = |picture: &Image| {
            let step = 1.0 / self.scale as f32;
            let on = [Vec3::ZERO, Vec3::X * step, Vec3::Y * -step].map(|d| t.on(ray + d));
            taken(picture, on.map(|p| (p.x, p.y)), true)
        };
        if let Some(bumps) = coat.and_then(|c| c.bumps.as_ref())
            && let Some((across, up)) = t.along(t.lay)
        {
            let c = place(bumps).map(|v| v * 2.0 - 1.0);
            let across = (across - n * n.dot(across)).normalize_or_zero();
            let up = (up - n * n.dot(up)).normalize_or_zero();
            n = (across * c[0] + up * c[1] + n * c[2]).normalize_or(n);
        }
        let mut shaded = 1.0;
        let tiles = match look.tiles {
            Some(kinds) if look.middle.is_none() => {
                // A slope has those of the side it faces, and not the top's.
                let side = if t.faces == 2 {
                    1
                } else {
                    (t.faces & !2).trailing_zeros()
                };
                (kinds[side as usize] as usize)
                    .checked_sub(1)
                    .and_then(tiles)
            }
            _ => None,
        };
        let bumpy = look.grain.is_some() || tiles.is_some();
        if bumpy
            && paper.is_none()
            && let on = t.grained(look)
            && let Some((across, up)) = t.along(on)
        {
            let step = 1.0 / self.scale as f32;
            let places =
                [Vec3::ZERO, Vec3::X * step, Vec3::Y * -step].map(|d| t.among(on, ray + d));
            let (mut lean, mut out) = (Vec2::ZERO, 1.0);
            let ways = |c: [f32; 4]| vec2(c[3], c[1]) * 2.0 - 1.0;
            // They sink as it mirrors or lets light through, and are gone halfway.
            let sunk = |v: f32| (1.0 - 2.0 * v).max(0.0);
            let high = sunk(look.mirror) * sunk(look.clear);
            if let (Some(start), Some(bumps)) = (look.grain, grain()) {
                let at = |p: Vec3| (p.x * 1.3 + start[0], p.y * 1.3 * start[2] + start[1]);
                lean += ways(taken(bumps, places.map(at), true)) * GRAIN * high;
            }
            if let Some(tiles) = tiles {
                let on = places.map(|p| (p.x / 2.0, p.y / 2.0));
                let tilt = ways(taken(&tiles.ways, on, true));
                lean += tilt;
                // The fine bumps don't make its edges any steeper.
                out = (1.0 - tilt.length_squared()).max(0.0).sqrt();
                shaded = (taken(&tiles.shades, on, true)[1] * 2.0).powi(2);
            }
            let across = (across - n * n.dot(across)).normalize_or_zero();
            let up = (up - n * n.dot(up)).normalize_or_zero();
            n = (across * lean.x + up * lean.y + n * out).normalize_or(n);
        }
        let light = &self.light;
        let facing = n.dot(light.toward);
        if let Some(flame) = &look.flame {
            return self.flame(flame, tree, t, ray, p);
        }
        if let Some(board) = &look.board {
            return self.board(board, tree, t, ray, p, n);
        }
        let ao = if look.loose { 1.0 } else { ao };
        let level = n.dot(-ray.normalize());
        let front = out.dot(t.at[0]) < 0.0;
        if look.rim.is_some_and(|rim| (level >= rim) == front) {
            return (Vec3::ZERO, 0.0);
        }
        if look.handle {
            let shine = 0.8 * level.max(0.0).powi(39);
            let c = look.color.map(f32::sqrt) * (0.6 + 0.4 * level.max(0.0)) + shine;
            return (self.faded(c * c, ray, p.length()), 1.0 - look.clear);
        }
        if look.axle {
            // The light adds up as it's shown, some of it comes from behind when the sky
            // gives none, and nothing shades it.
            let from = if facing > 0.0 {
                1.0
            } else {
                0.384 * (1.0 - light.diffuse)
            };
            let sum = light.ambient + light.sun * (AXLE * from * facing.abs());
            let sum = sum + Vec3::splat(0.035 * light.diffuse);
            return (self.faded(look.color * sum * sum, ray, p.length()), 1.0);
        }
        if look.flat {
            let (mut color, mut hides) = (look.color, 1.0 - look.clear);
            if !look.papers.is_empty() {
                let (c, part) = self.covered(look, t, |ray| t.on(ray), ray, true);
                if part <= 0.0 {
                    return (Vec3::ZERO, 0.0);
                }
                (color, hides) = (c * c, hides * part);
            }
            // What glows does so through fog.
            let far = if look.bright { 0.0 } else { p.length() };
            return (self.faded(color, ray, far), hides);
        }
        // On a blade of grass: how far up it is, and how much of the sun it scatters by which
        // side faces it, how high the sun is and how far the camera looks toward it.
        let blade = look.grass.then(|| {
            let far = 1.0 - (t.lay[0].y * (1.0 - v - w) + t.lay[1].y * v + t.lay[2].y * w);
            let up = vec3(t.lay[0].z, t.lay[1].z, t.lay[2].z);
            let high = up.dot(self.view * light.toward).max(0.0);
            let deep = 1.0 - 0.9 * far * (1.0 - 0.6 * high);
            let through = ray.normalize().dot(light.toward).max(0.0);
            let (front, back) = (facing.max(0.0), (-facing).max(0.0));
            let all = 0.410 + 0.568 * front + 0.540 * back + through * (0.188 + 0.740 * back);
            (all * deep, far, up, high)
        });
        let mut sum = Vec3::ZERO;
        let mut gleam = Vec3::ZERO;
        // Every light that reaches it, and the way halfway between that and the camera.
        let mut lights: Vec<(Vec3, Vec3)> = Vec::new();
        let eye = -ray.normalize();
        if facing > 0.0 || blade.is_some() {
            let (out, facing) = match blade {
                Some((_, _, ground, high)) => (self.view.transpose() * ground, high),
                None => (out, facing),
            };
            let lit = if light.shadows {
                self.lit(
                    tree,
                    (t.look, look.whole),
                    p,
                    out.normalize_or_zero(),
                    facing,
                    (light.toward, light.soft, f32::MAX, (0, 0)),
                )
            } else {
                1.0
            };
            let lit = match self.shade.get() {
                Some(shade) if lit > 0.0 => {
                    // Blades shade each other less than the ground.
                    let clear = if blade.is_some() { 1.0 } else { 0.1 };
                    lit * shade.left(p, out.normalize_or_zero(), light.soft, clear)
                }
                _ => lit,
            };
            if lit > 0.0 {
                let half = (eye + light.toward).normalize_or_zero();
                if let Some((much, far, ground, high)) = blade {
                    sum += light.sun * (much * lit);
                    // It shines as if it faced further up than it does.
                    let up = self.view * n;
                    let up = if up.dot(ground) < 0.0 { -up } else { up };
                    let up = (up + ground * (0.9 * up.dot(ground))).normalize_or_zero();
                    let near = up.dot(self.view * half).max(0.0);
                    let wide = 0.0915;
                    let d = wide / (near * near * (wide - 1.0) + 1.0).powi(2);
                    gleam += light.sun * (0.0094 * d * (1.56 - 0.7 * far) * high * lit);
                } else {
                    lights.push((light.sun * facing * lit, half));
                }
            }
        }
        let near = lights.len();
        if !self.lamps.is_empty() {
            let own = (t.look, look.whole);
            self.lamps(tree, own, p, (n, out.normalize_or_zero()), &mut lights);
        }
        sum += lights[..near].iter().map(|l| l.0).sum::<Vec3>();
        // The light of lamps gets into corners.
        let lamps = lights[near..].iter().map(|l| l.0).sum::<Vec3>();
        let open = match &self.open {
            // Without shadows nothing keeps the sky out.
            Some(open) if light.shadows => open.at(self.view * (p + n * 6.0) + self.eye),
            _ => 1.0,
        };
        let always = light.ambient.lerp(light.indoor, 1.0 - open);
        let mut skies = Vec3::ZERO;
        if light.diffuse > 0.0 {
            let way = self.view * n;
            let sky = round(&light.waves, way);
            skies = round(&light.inside, way).lerp(sky, open) * light.diffuse;
        }
        // The sun doesn't shine off the ground under grass.
        let nearest = (0..3).fold(0, |k, i| {
            let near = [1.0 - v - w, v, w];
            if near[i] > near[k] { i } else { k }
        });
        let soil = |k: usize| look.soils.as_ref().and_then(|s| s.get(t.lay[k].x as usize));
        let dull = blade.is_none() && soil(nearest).is_some_and(|s| s.grown);
        // What a face of some color, roughness, bumps, metal and mirror sends back.
        let sent = |color: Vec3, [rough, bumps, metal, mirror]: [f32; 4], own_part: f32| {
            // It's a metal only as far as it mirrors the sky.
            let metal = metal * light.specular;
            let shows = Vec3::splat(0.04 * look.shine).lerp(color, metal);
            // Lights shine off glass more than the sky does.
            let (sharp, rough) = if glass {
                (shows * 1.92, 0.2)
            } else {
                (shows, rough)
            };
            let bright = |list: &[(Vec3, Vec3)]| {
                let one =
                    |(light, half): &(Vec3, Vec3)| *light * shine(sharp, rough, (n, eye, *half));
                let list = list.iter().filter(|l| l.1 != Vec3::ZERO);
                list.map(one).sum::<Vec3>()
            };
            let shine = if dull { near } else { 0 };
            let mut more = Vec3::ZERO;
            let rough = (rough * rough).max(0.002);
            let back = self.view * (n * (2.0 * n.dot(eye)) - eye);
            if light.specular > 0.0 && blade.is_none() {
                let level = n.dot(eye).clamp(0.0, 1.0);
                let sky = self.heaven(self.sky.blurred(rough, back), back);
                more += self.room.blurred(rough, back).lerp(sky, open)
                    * mirrored(shows, rough, level, bumps, p.length())
                    * light.specular;
            }
            let color = if mirror > 0.0 {
                color.lerp(self.heaven(self.sky.mirrored(back), back), mirror)
            } else {
                color
            };
            // What a face mirrors of the sun and the sky it can't scatter, and a metal
            // scatters none of it. Light from everywhere is all scattered.
            let own = color * (1.0 - metal) * (Vec3::ONE - shows * light.specular);
            // What is around it only keeps off the light from everywhere.
            ((color * always + own * skies + more) * ao + own * (sum + lamps)) * own_part
                + bright(&lights[shine..])
                + gleam
        };
        if let Some(color) = paper {
            return (sent(color, [0.1, 1.0, 0.0, 0.0], 1.0), 1.0);
        }
        let at = |ray: Vec3| t.on(ray);
        let root = |c: Vec3| vec3(c.x.sqrt(), c.y.sqrt(), c.z.sqrt());
        let mut color = look.color * shaded;
        let (mut rough, mut bumps) = (look.rough, look.bumps);
        let mut glows = Vec3::ZERO;
        if let Some(soils) = &look.soils {
            (color, rough, bumps) = (Vec3::ZERO, 0.0, 0.0);
            let up = self.view * n;
            // The corners' materials meet at a narrow seam halfway between them.
            let near = [1.0 - v - w, v, w];
            let parts: [f32; 3] = std::array::from_fn(|k| {
                (0..3)
                    .filter(|i| t.lay[*i].x == t.lay[k].x)
                    .map(|i| near[i])
                    .sum::<f32>()
                    .powi(5)
                    / (0..3).filter(|i| t.lay[*i].x == t.lay[k].x).count() as f32
            });
            let all: f32 = parts.iter().sum();
            for (k, part) in parts.map(|p| p / all).into_iter().enumerate() {
                let Some(soil) = soils.get(t.lay[k].x as usize) else {
                    continue;
                };
                color += soil.over(up) * part;
                glows += soil.glows * part;
                rough += soil.rough * part;
                bumps += soil.bumps * part;
            }
        }
        if blade.is_some()
            && let Some(soil) = soil(0)
        {
            // Its color is the material's own, not the mean of what the ground shows.
            (color, rough, bumps) = (soil.colors[0] * vec3(1.078, 1.055, 0.93), 0.5, 0.0);
        }
        let mut hides = if look.force { 0.0 } else { 1.0 - look.clear };
        let mut metal = look.metal;
        if let Some(coat) = coat {
            if let Some(c) = coat.color.as_ref().map(place) {
                let (own, part) = (vec3(c[0], c[1], c[2]), c[3]);
                color = match coat.mode {
                    0 => root(color).lerp(own * coat.tint, part),
                    1 | 3 => own * coat.tint,
                    _ => own * Vec3::ONE.lerp(coat.tint, part),
                };
                color *= color;
                // What is solid shows in only some places of a pixel instead.
                if coat.mode == 1 && look.clear > 0.0 {
                    hides *= part;
                }
            }
            if let Some(c) = coat.rough.as_ref().map(place) {
                rough = c[0];
            }
            if let Some(c) = coat.metal.as_ref().map(place) {
                metal = c[0];
            }
            if let Some(c) = coat.glow.as_ref().map(place) {
                glows += color * c[0] * coat.glows;
            }
        }
        if look.papers.iter().any(|p| p.skin) {
            // It takes the place of the color. Its own clear places show only on what is
            // seen through anyway.
            let (skin, part) = self.covered(look, t, at, ray, true);
            color = skin * skin;
            if look.clear > 0.0 {
                hides *= part;
            }
        }
        let mut c = if look.bright {
            color * color * 13.0
        } else {
            // The less solid glass is, the less of its own shading it has.
            let own = if glass {
                (1.0 - 2.0 * look.clear).max(0.0).powi(2)
            } else {
                1.0
            };
            let mirror = if glass { 0.0 } else { look.mirror };
            sent(color, [rough, bumps, metal, mirror], own) + glows
        };
        let far = if glass {
            // What is behind it takes on its color, less so the clearer it is. At a slant it
            // mirrors the sky, whatever EnvironmentSpecularScale says.
            let clear = look.clear;
            let tint = root(color).lerp(Vec3::ONE, (2.0 * clear - 1.0).max(0.0));
            let way = self.view * (n * (2.0 * n.dot(eye)) - eye);
            let sky = self.heaven(self.sky.mirrored(way), way);
            let sky = self.room.blurred(0.1, way).lerp(sky, open);
            let part = 0.86 * (1.0 - n.dot(eye).clamp(0.0, 1.0));
            let part = part * (1.07 - 0.14 * clear).max(1.0);
            let part = (part * part * (2.0 - 2.0 * clear).min(1.0).powf(1.17)).min(1.0);
            let shown = Vec3::splat(0.65) + root(color) * 0.35;
            let sky = sky * shown * shown;
            // Reflectance is a part of its own shading, though no light has to fall on it.
            let solid = (1.0 - 2.0 * clear).max(0.0);
            c = c * (1.0 - look.mirror) + sky * (look.mirror * solid);
            c = self.faded(c * (1.0 - part) + sky * part, ray, p.length());
            if let Some(past) = past {
                c += past * tint * ((2.0 * clear).min(1.0) * (1.0 - part));
            }
            hides = 1.0;
            0.0
        } else {
            p.length()
        };
        // Papers are drawn over it, and are no part of what it's made of.
        if look.papers.iter().any(|p| !p.skin) {
            let (paper, part) = self.covered(look, t, at, ray, false);
            if part > 0.0 {
                let over = if bumpy {
                    self.lit_as(tree, t, ray, ao, (Some(paper * paper), None)).0
                } else {
                    sent(paper * paper, [0.1, 1.0, 0.0, 0.0], 1.0)
                };
                let all = 1.0 - (1.0 - hides) * (1.0 - part);
                let under = root(c.min(Vec3::splat(4.0 / light.exposure))) * hides * (1.0 - part);
                let mix = (under + root(over) * part) / all;
                (c, hides) = (mix * mix, all);
            }
        }
        (self.faded(c, ray, far), hides)
    }

    // What is seen through glass, which moves it toward where it faces.
    fn bent(&self, t: &Triangle, ray: Vec3, i: usize, behind: &Behind) -> Vec3 {
        let look = &self.looks[t.look as usize];
        let n = t.among(t.normal, ray).normalize_or_zero();
        let far = {
            let out = (t.at[1] - t.at[0]).cross(t.at[2] - t.at[0]);
            -ray.z * (out.dot(t.at[0]) / out.dot(ray))
        };
        let (x, y) = ((i % self.w) as f32 + 0.5, (i / self.w) as f32 + 0.5);
        let (wide, high) = (self.w as f32, self.h as f32);
        // Things right behind it hardly move, and neither do those at the picture's edges.
        let gap = match behind.near[i] {
            near if near > 0.0 => (1.0 / near - far).clamp(0.0, 1.0),
            _ => 1.0,
        };
        let clear = (2.0 - 2.0 * look.clear).min(1.0);
        let much = 0.77 / (far + 3.0) * gap * clear * (3.0 - clear) / 2.0;
        let v = ray / -ray.z;
        let to = n + v * n.z;
        let edge = |at: f32, all: f32| 1.0 - (2.0 * at / all - 1.0).powi(2);
        let scale = self.scale as f32;
        let place = (
            x - to.x * much * scale * edge(x, wide),
            y + to.y * much * scale * edge(y, high),
        );
        let (fx, fy) = (
            (place.0 - 0.5).clamp(0.0, wide - 1.0),
            (place.1 - 0.5).clamp(0.0, high - 1.0),
        );
        let (x0, y0) = (fx as usize, fy as usize);
        let (x1, y1) = ((x0 + 1).min(self.w - 1), (y0 + 1).min(self.h - 1));
        let (a, b) = (fx.fract(), fy.fract());
        // What stands in front of it isn't seen in it.
        let at = |x: usize, y: usize| {
            let j = y * self.w + x;
            behind.colors[if behind.near[j] * far > 1.0 { i } else { j }]
        };
        (at(x0, y0) * (1.0 - a) + at(x1, y0) * a) * (1.0 - b)
            + (at(x0, y1) * (1.0 - a) + at(x1, y1) * a) * b
    }

    // What a ray from a place meets of what the picture shows, and how much of that counts:
    // less toward the picture's edges.
    fn found(&self, behind: &Behind, from: Vec3, way: Vec3) -> (Vec3, f32) {
        let none = (Vec3::ZERO, 0.0);
        let on = |far: f32| {
            let p = from + way * far;
            if p.z > -NEAR {
                return None;
            }
            let s = self.scale as f32 / -p.z;
            let (x, y) = (self.w as f32 / 2.0 + p.x * s, self.h as f32 / 2.0 - p.y * s);
            if x < 0.0 || y < 0.0 || x >= self.w as f32 || y >= self.h as f32 {
                return None;
            }
            let i = y as usize * self.w + x as usize;
            // How far it is behind what the picture shows there.
            let past = match behind.near[i] {
                0.0 => f32::MIN,
                d => -p.z - 1.0 / d,
            };
            Some((past, i, x / self.w as f32, y / self.h as f32))
        };
        let (mut last, mut far) = (0.0, 0.25);
        for _ in 0..56 {
            let Some((past, ..)) = on(far) else {
                return none;
            };
            if past > 0.0 {
                let long = far - last;
                let (mut a, mut b) = (last, far);
                for _ in 0..6 {
                    let half = (a + b) / 2.0;
                    match on(half) {
                        Some((past, ..)) if past <= 0.0 => a = half,
                        _ => b = half,
                    }
                }
                if let Some((past, i, x, y)) = on(b)
                    && past < 0.3 + long * 0.25
                {
                    let edge = x.min(1.0 - x).min(y).min(1.0 - y);
                    return (behind.colors[i], (edge * 10.0).min(1.0));
                }
            }
            (last, far) = (far, far * 1.12 + 0.1);
        }
        none
    }

    // Water at a pixel, as the picture keeps it.
    fn water(&self, tree: &Tree, water: &Water, t: &Triangle, behind: &Behind, i: usize) -> Vec3 {
        const TILE: f32 = 20.0;
        let (x, y) = (i % self.w, i / self.w);
        let ray = self.ray(x as f32 + 0.5, y as f32 + 0.5);
        let look = &self.looks[t.look as usize];
        let (e, f) = (t.at[1] - t.at[0], t.at[2] - t.at[0]);
        let out = e.cross(f);
        let p = ray * (out.dot(t.at[0]) / out.dot(ray));
        let r = p - t.at[0];
        let area = out.length_squared();
        let v = (r.cross(f).dot(out) / area).clamp(0.0, 1.0);
        let w = (e.cross(r).dot(out) / area).clamp(0.0, 1.0 - v);
        let n = t.normal[0] * (1.0 - v - w) + t.normal[1] * v + t.normal[2] * w;
        let mut n = n.normalize_or(out.normalize_or_zero());
        if out.dot(ray) > 0.0 {
            n = -n;
        }
        let eye = -ray.normalize();
        let level = n.dot(eye).clamp(0.0, 1.0);
        // The way its ripples face here, along the two axes it lies on most.
        let up = self.view * n;
        let at = self.view * p + self.eye;
        let far = up.abs();
        let (place, across, down) = if far.y >= far.x && far.y >= far.z {
            ((at.x, at.z), Vec3::X, Vec3::Z)
        } else if far.x > far.z {
            ((at.z, -at.y), Vec3::Z, -Vec3::Y)
        } else {
            ((at.x, -at.y), Vec3::X, -Vec3::Y)
        };
        let size = water.ripples.size().0 as f64;
        let much = size / TILE as f64;
        let wide = p.length() as f64 / self.scale / (level as f64).max(0.2) * much;
        let c = water.ripples.sample(
            place.0 as f64 * much,
            place.1 as f64 * much,
            wide.max(1.0),
            false,
            true,
        );
        let (a, b) = (c[3] as f32 / 127.5 - 1.0, c[1] as f32 / 127.5 - 1.0);
        // They move what is behind by a part of the picture, however far that is.
        let near = 1.0 / -p.z;
        let side = |v: f32, part: f32, most: usize| {
            ((v + part * most as f32) as usize).min(most.saturating_sub(1))
        };
        let moved = side(y as f32 + 0.5, b * 0.037, self.h) * self.w
            + side(x as f32 + 0.5, a * 0.033, self.w);
        let i = if behind.near[moved] > near { i } else { moved };
        // The further behind, up to 500 studs away, the less of it shows, and through water
        // that far away nothing does.
        let deep = (1.0 / behind.near[i]).min(500.0) - 1.0 / near;
        let away = ((1.0 / near - 250.0) / 250.0).max(0.0);
        let clear = (water.clear - 0.0005 * deep.max(0.0) - away).clamp(0.0, 1.0);

        let light = &self.light;
        let own = (t.look, look.whole);
        let flat = out.normalize_or_zero();
        let open = match &self.open {
            Some(open) if light.shadows => open.at(self.view * (p + n * 6.0) + self.eye),
            _ => 1.0,
        };
        let mut sum = light.ambient + (light.indoor - light.ambient) * (1.0 - open);
        if light.diffuse > 0.0 {
            let sky = round(&light.waves, up);
            sum += round(&light.inside, up).lerp(sky, open) * light.diffuse;
        }
        // The sun lights every side of it alike.
        let lit = if light.shadows {
            let to = (light.toward, light.soft, f32::MAX, (0, 0));
            self.lit(tree, own, p, flat, flat.dot(light.toward).abs(), to)
        } else {
            1.0
        };
        let mut lights = vec![(
            light.sun * lit * 0.972,
            (eye + light.toward).normalize_or_zero(),
        )];
        if !self.lamps.is_empty() {
            self.lamps(tree, own, p, (n, flat), &mut lights);
        }
        sum += lights.iter().map(|l| l.0).sum::<Vec3>();
        // What it mirrors, and the glitter of what lights it.
        let back = self.view.transpose();
        let bent = |much: f32| back * (up + (across * a + down * b) * much).normalize_or_zero();
        let turned = bent(RIPPLE);
        let way = self.view * (turned * (2.0 * turned.dot(eye)) - eye);
        let sky = self.heaven(self.sky.mirrored(way), way);
        let sky = self.room.blurred(0.1, way).lerp(sky, open);
        let to = turned * (2.0 * turned.dot(eye)) - eye;
        // Far away, some ripples would send it down through the water.
        let (seen, mut seen_part) = if to.dot(n) > 0.03 {
            self.found(behind, p, to)
        } else {
            (Vec3::ZERO, 0.0)
        };
        // The picture doesn't show the sides of things that would be mirrored back at it.
        seen_part *= (0.5 - 2.0 * to.dot(eye)).clamp(0.0, 1.0);
        let mirror = (1.063 - 2.32 * level).clamp(0.316, 1.0) * water.mirror.clamp(0.0, 1.0);
        let (much, wide, strong) = GLITTER;
        let sharp = bent(much);
        let glitter = lights
            .iter()
            .map(|(light, half)| *light * strong * glint(wide, sharp.dot(*half), eye.dot(*half)))
            .sum::<Vec3>();
        // What else is on the picture shows in it in place of the sky.
        let there = mirror * seen_part;
        let shows = clear * (1.0 - mirror);
        let own =
            look.color * sum * (1.0 - clear) * (1.0 - mirror) + sky * (mirror - there) + glitter;
        let part = (1.0 - shows - there).max(1e-3);
        // From inside it doesn't show what is outside.
        let past = if out.dot(ray) > 0.0 { 0.0 } else { shows };
        behind.colors[i] * past
            + seen * there
            + self.held(self.faded(own / part, ray, p.length())) * part
    }

    // A flat interface in the world. It sends back light as a dull part would, but less of
    // the sky's, and without that some of the sun's from behind. LightInfluence mixes that
    // with its own light.
    fn board(
        &self,
        board: &Board,
        tree: &Tree,
        t: &Triangle,
        ray: Vec3,
        p: Vec3,
        n: Vec3,
    ) -> (Vec3, f32) {
        const SKY: Vec3 = vec3(0.874, 0.936, 0.974);
        let look = &self.looks[t.look as usize];
        let (c, hides) = self.covered(look, t, |ray| t.on(ray), ray, true);
        if hides <= 0.0 {
            return (Vec3::ZERO, 0.0);
        }
        let c = c / hides;
        let light = &self.light;
        let part = board.influence.clamp(0.0, 1.0).sqrt();
        let mut sum = Vec3::splat(board.bright * (1.0 - part));
        if part > 0.0 {
            let own = (board.on, true);
            let mut on = light.ambient;
            let facing = n.dot(light.toward);
            // Shadows take a little of what comes through, too.
            let behind = (1.0 - light.diffuse).max(0.0) * if light.shadows { 0.33 } else { 0.41 };
            let through = if facing > 0.0 {
                facing
            } else {
                -behind * facing
            };
            if through > 0.0 {
                let to = (light.toward, light.soft, f32::MAX, (0, 0));
                let lit = if light.shadows {
                    self.lit(tree, own, p, n, facing.abs(), to)
                } else {
                    1.0
                };
                on += light.sun * through * lit;
            }
            if !self.lamps.is_empty() {
                let mut lights = Vec::new();
                self.lamps(tree, own, p, (n, n), &mut lights);
                on += lights.iter().map(|l| l.0).sum::<Vec3>();
            }
            let open = match &self.open {
                Some(open) => open.at(self.view * (p + n * 6.0) + self.eye),
                None => 1.0,
            };
            on += (light.indoor - light.ambient) * (1.0 - open);
            if light.diffuse > 0.0 {
                let way = self.view * n;
                let sky = round(&light.waves, way);
                on += round(&light.inside, way).lerp(sky, open) * light.diffuse * SKY;
            }
            sum += on * part;
        }
        (self.faded(c * c * sum * 0.97, ray, p.length()), hides)
    }

    // How much of the sun reaches a place: the mean around it, less the further away, all
    // of it near the place's own plane so that nothing shades itself.
    fn lit(
        &self,
        tree: &Tree,
        own: (u32, bool),
        p: Vec3,
        flat: Vec3,
        level: f32,
        (toward, soft, most, but): (Vec3, f32, f32, (u32, u32)),
    ) -> f32 {
        let side = if flat.dot(toward) >= 0.0 { flat } else { -flat };
        let from = p + side * (0.002 * p.length().max(1.0));
        let up = toward.any_orthonormal_vector();
        let across = toward.cross(up);
        let slope = side.dot(toward).max(0.05);
        let level = level.max(0.02);
        // Studio doesn't draw the shade of what is nearer than this.
        let skip = if most < f32::MAX {
            0.02
        } else {
            0.2 + 0.2 * (1.0 - level * level).sqrt() / level
        };
        // The furthest of the rays below starts so many times as far away as light is soft.
        let mut found = [0u32; 48];
        let wide = 3.12 * soft;
        let near = tree.around(
            &self.triangles,
            (own, but),
            from,
            toward,
            (wide, skip, most),
            &mut found,
        );
        if near == Some(0) || (near == Some(1) && found[0] == u32::MAX) {
            return if near == Some(0) { 1.0 } else { 0.0 };
        }
        let open = |(x, y): (f32, f32)| {
            let off = (up * x + across * y) * soft;
            // A side the sun only grazes doesn't look for shade far above and below it.
            let far = off.length();
            let on = off - toward * (off.dot(side) / slope).clamp(-far, far);
            if let Some(many) = near {
                return !found[..many].iter().any(|of| {
                    let t = &self.triangles[*of as usize];
                    tree.stops(t, from + on, toward, (skip, most))
                });
            }
            !tree.blocked(&self.triangles, own, from + on, toward, (skip, most), but)
        };
        // The rim first: most places are all in the light or all in the shade.
        let rim = |i: usize| {
            let (x, y) = (i as f32 * std::f32::consts::FRAC_PI_4).sin_cos();
            let far = if i < 8 { 2.2 } else { 1.0 };
            (x * far, y * far)
        };
        let first = open((0.0, 0.0));
        if soft <= 0.0 || (0..16).all(|i| open(rim(i)) == first) {
            return first as u8 as f32;
        }
        const RAYS: usize = 64;
        let seen = (0..RAYS)
            .filter(|i| {
                let far = (-2.0 * (1.0 - (*i as f32 + 0.5) / RAYS as f32).ln()).sqrt();
                let (x, y) = (*i as f32 * 2.399_963).sin_cos();
                open((x * far, y * far))
            })
            .count();
        ((seen as f32 / RAYS as f32 - 0.25) / 0.75).max(0.0)
    }

    // How much light is left at every pixel for what stands around it on the picture, up
    // to a fixed number of pixels away: found for one pixel in four, then smoothed among
    // those that are about as far away.
    fn corners(&self, solid: &[Patch]) -> Vec<f32> {
        // One over the depth of what is nearest at the middle of every pixel, and what
        // that is.
        let mut near = vec![(0f32, u32::MAX); self.w * self.h];
        rows(self.w, &mut near, |y0, near| {
            let y1 = y0 + near.len() / self.w;
            for p in solid {
                if self.looks[self.triangles[p.of as usize].look as usize].loose {
                    continue;
                }
                let sieve = self.sieve(p.of);
                self.cover(p, y0, y1, &[(0.5, 0.5)], |i, _, d| {
                    if sieve.is_some_and(|c| self.sifted(p.of, c, i % self.w, y0 + i / self.w) < 4)
                    {
                        return;
                    }
                    if d > near[i].0 {
                        near[i] = (d, p.of);
                    }
                });
            }
        });
        const DOTS: usize = 32;
        const REACH: f32 = 39.4;
        const MUCH: f32 = 2.25;
        const LEAST: f32 = 0.262;
        const FAR: f32 = 4.18;
        let reach = REACH * self.h as f32 / 1628.0;
        let step = ((self.h as f32 / 814.0).round() as usize).max(1);
        let (w, h) = (self.w.div_ceil(step), self.h.div_ceil(step));
        let dots: Vec<(f32, f32)> = (0..DOTS)
            .map(|i| {
                let far = reach * (i as f32 + 0.5) / DOTS as f32;
                let (s, c) = (i as f32 * 2.399_963).sin_cos();
                (c * far, s * far)
            })
            .collect();
        let mut some = vec![(0f32, 1f32); w * h];
        rows(w, &mut some, |y0, some| {
            for (i, out) in some.iter_mut().enumerate() {
                let (x, y) = (i % w * step, (y0 + i / w) * step);
                let (depth, of) = near[y * self.w + x];
                if of == u32::MAX {
                    continue;
                }
                let t = &self.triangles[of as usize].at;
                let n = (t[1] - t[0]).cross(t[2] - t[0]).normalize_or_zero();
                let p = self.ray(x as f32 + 0.5, y as f32 + 0.5) / depth;
                let n = if n.dot(p) > 0.0 { -n } else { n };
                let mut sum = 0.0;
                for (dx, dy) in &dots {
                    let (u, v) = ((x as f32 + dx).round(), (y as f32 + dy).round());
                    if u < 0.0 || v < 0.0 || u >= self.w as f32 || v >= self.h as f32 {
                        continue;
                    }
                    let (depth, other) = near[v as usize * self.w + u as usize];
                    if other == u32::MAX || other == of {
                        continue;
                    }
                    let to = self.ray(u + 0.5, v + 0.5) / depth - p;
                    let long = to.length().max(1e-6);
                    let up = (n.dot(to) / long - LEAST).max(0.0);
                    sum += up * (1.0 - long * long / (FAR * FAR)).max(0.0);
                }
                *out = (depth, (1.0 - MUCH * sum / DOTS as f32).max(0.0).powf(1.4));
            }
        });
        let mut out = vec![1f32; self.w * self.h];
        rows(self.w, &mut out, |y0, out| {
            for (i, out) in out.iter_mut().enumerate() {
                let (x, y) = (i % self.w, y0 + i / self.w);
                let (depth, of) = near[y * self.w + x];
                if of == u32::MAX {
                    continue;
                }
                let (x, y) = (x / step, y / step);
                let (mut sum, mut all) = (0.0, 0.0);
                for v in y.saturating_sub(2)..(y + 3).min(h) {
                    for (d, c) in &some[v * w + x.saturating_sub(2)..v * w + (x + 3).min(w)] {
                        if (d - depth).abs() < depth * 0.05 {
                            sum += c;
                            all += 1.0;
                        }
                    }
                }
                if all > 0.0 {
                    *out = sum / all;
                }
            }
        });
        out
    }

    // What a picture keeps of a light, before it's seen: no more than so much of a color.
    fn held(&self, c: Vec3) -> Vec3 {
        (c * self.light.exposure).min(Vec3::splat(if self.bare { 1.0 } else { 4.0 }))
    }

    fn draw(&self) -> (Vec<Vec3>, Vec<lens::Deep>) {
        let mut patches: Vec<Patch> = (0..self.triangles.len() as u32)
            .filter_map(|i| self.place(i, &self.triangles[i as usize]))
            .collect();
        let look = |p: &Patch| self.triangles[p.of as usize].look as usize;
        patches.retain(|p| self.looks[look(p)].over.is_none());
        let through: Vec<Patch> = {
            let (a, mut b): (Vec<Patch>, Vec<Patch>) = patches.into_iter().partition(|p| {
                let look = &self.looks[look(p)];
                look.clear <= 0.0 && !look.force
            });
            patches = a;
            let ghosts = patches.iter().filter(|p| self.looks[look(p)].ghost);
            b.extend(ghosts.filter_map(|p| self.place(p.of, &self.triangles[p.of as usize])));
            b.sort_by(|p, q| self.far[look(q)].total_cmp(&self.far[look(p)]));
            b
        };
        let tree = if self.light.shadows || self.lamps.iter().any(|l| l.shadows) {
            Tree::new(&self.triangles, &self.looks)
        } else {
            Tree::new(&[], &[])
        };
        if !self.lamps.is_empty() {
            let lit = |l: &Look| l.flame.as_ref().is_some_and(|f| f.influence > 0.0);
            if self.light.airy || self.looks.iter().any(lit) {
                let _ = self.field.set(self.field());
            }
        }
        if self.light.shadows && self.looks.iter().any(|l| l.grass) {
            let blades = self.triangles.iter();
            let blades = blades.filter(|t| self.looks[t.look as usize].grass);
            let shade = Shade::new(self.light.toward, blades.map(|t| t.at));
            let _ = self.shade.set(shade);
        }
        let corners = if self.bare {
            vec![1.0; self.w * self.h]
        } else {
            self.corners(&patches)
        };
        let stars = if self.bare {
            HashMap::new()
        } else {
            self.stars()
        };
        let done = if through.iter().any(|p| {
            let look = &self.looks[look(p)];
            look.water.is_some() || (look.glass && !self.bare)
        }) {
            // Water bends what is anywhere around it, so that is drawn first.
            let solid = self.bands(|y0, y1| {
                Mutex::new(self.solid(&tree, (&corners, &stars), &patches, y0, y1))
            });
            let mut behind = Behind {
                colors: Vec::with_capacity(self.w * self.h),
                near: Vec::with_capacity(self.w * self.h),
            };
            for rows in &solid {
                let Ok(rows) = rows.lock() else { continue };
                let mean = |c: &[Vec3; 4]| (c[0] + c[1] + c[2] + c[3]) / 4.0;
                behind.colors.extend(rows.colors.iter().map(mean));
                let least = |d: &[f32; 4]| d.iter().fold(f32::MAX, |a, b| a.min(*b));
                behind.near.extend(rows.depth.iter().map(least));
            }
            self.bands(|y0, y1| {
                let empty = Rows {
                    colors: Vec::new(),
                    depth: Vec::new(),
                    first: Vec::new(),
                };
                let rows = match solid[y0 / BAND].lock() {
                    Ok(mut rows) => std::mem::replace(&mut *rows, empty),
                    Err(_) => empty,
                };
                self.over(&tree, rows, &through, Some(&behind), y0, y1)
            })
        } else {
            self.bands(|y0, y1| {
                let rows = self.solid(&tree, (&corners, &stars), &patches, y0, y1);
                self.over(&tree, rows, &through, None, y0, y1)
            })
        };
        let (mut colors, mut deep) = (Vec::new(), Vec::new());
        for band in done {
            colors.extend(band.0);
            deep.extend(band.1);
        }
        (colors, deep)
    }

    // Does something for every few rows of the picture, on as many threads as there are.
    fn bands<T: Send>(&self, one: impl Fn(usize, usize) -> T + Sync) -> Vec<T> {
        let bands = self.h.div_ceil(BAND);
        let next = AtomicUsize::new(0);
        let done: Mutex<Vec<(usize, T)>> = Mutex::new(Vec::new());
        std::thread::scope(|s| {
            for _ in 0..workers().min(bands) {
                s.spawn(|| {
                    loop {
                        let band = next.fetch_add(1, Ordering::Relaxed);
                        if band >= bands {
                            break;
                        }
                        let out = one(band * BAND, ((band + 1) * BAND).min(self.h));
                        if let Ok(mut done) = done.lock() {
                            done.push((band, out));
                        }
                    }
                });
            }
        });
        let mut done = done.into_inner().unwrap_or_default();
        done.sort_by_key(|d| d.0);
        done.into_iter().map(|d| d.1).collect()
    }

    // The picture that says where a solid triangle has holes.
    fn sieve(&self, of: u32) -> Option<&Image> {
        let look = &self.looks[self.triangles[of as usize].look as usize];
        let coat = look.coat.as_ref().filter(|c| c.mode == 1);
        coat.and_then(|c| c.color.as_ref())
    }

    // In how many of its four places a pixel shows a triangle with holes. Neighbors take
    // turns between one number and the next.
    fn sifted(&self, of: u32, holes: &Image, x: usize, y: usize) -> usize {
        const TURNS: [[f32; 4]; 4] = [
            [0.0, 8.0, 2.0, 10.0],
            [12.0, 4.0, 14.0, 6.0],
            [3.0, 11.0, 1.0, 9.0],
            [15.0, 7.0, 13.0, 5.0],
        ];
        let t = &self.triangles[of as usize];
        let ray = self.ray(x as f32 + 0.5, y as f32 + 0.5);
        let step = 1.0 / self.scale as f32;
        let on = [Vec3::ZERO, Vec3::X * step, Vec3::Y * -step].map(|d| t.on(ray + d));
        let part = taken(holes, on.map(|p| (p.x, p.y)), true)[3] * 4.0;
        (part + 1.0 - (TURNS[y % 4][x % 4] + 0.5) / 16.0) as usize
    }

    // Draws what is not see-through on some rows.
    fn solid(
        &self,
        tree: &Tree,
        (corners, stars): (&[f32], &HashMap<usize, Vec3>),
        solid: &[Patch],
        y0: usize,
        y1: usize,
    ) -> Rows {
        let w = self.w;
        let mut depth = vec![[0f32; 4]; w * (y1 - y0)];
        let mut first = vec![[u32::MAX; 4]; w * (y1 - y0)];
        for p in solid {
            let sieve = self.sieve(p.of);
            let mut last = (usize::MAX, 4);
            self.cover(p, y0, y1, &SAMPLES, |i, k, near| {
                if let Some(coat) = sieve {
                    if last.0 != i {
                        last = (i, self.sifted(p.of, coat, i % w, y0 + i / w));
                    }
                    if k >= last.1 {
                        return;
                    }
                }
                if near > depth[i][k] {
                    depth[i][k] = near;
                    first[i][k] = p.of;
                }
            });
        }
        let mut out: Vec<[Vec3; 4]> = Vec::with_capacity(first.len());
        for (i, of) in first.iter().enumerate() {
            let (x, y) = ((i % w) as f32 + 0.5, (y0 + i / w) as f32 + 0.5);
            let ray = self.ray(x, y);
            let mut colors = [Vec3::ZERO; 4];
            for k in 0..4 {
                colors[k] = match (0..k).find(|j| of[*j] == of[k]) {
                    Some(j) => colors[j],
                    None if of[k] == u32::MAX && self.bare => Vec3::ZERO,
                    None if of[k] == u32::MAX => self.held(
                        self.behind(ray, stars.get(&(y0 * w + i)).copied().unwrap_or_default()),
                    ),
                    None => {
                        let ao = corners[y0 * w + i];
                        let t = &self.triangles[of[k] as usize];
                        self.held(self.shade(tree, t, ray, ao).0)
                    }
                };
            }
            out.push(colors);
        }
        Rows {
            colors: out,
            depth,
            first,
        }
    }

    // Draws what is see-through over that.
    fn over(
        &self,
        tree: &Tree,
        rows: Rows,
        through: &[Patch],
        behind: Option<&Behind>,
        y0: usize,
        y1: usize,
    ) -> (Vec<Vec3>, Vec<lens::Deep>) {
        let w = self.w;
        let Rows {
            colors: mut out,
            depth,
            first,
        } = rows;
        // How near the nearest water is: it takes the place of all behind it.
        let mut wet = behind
            .map(|_| vec![[0f32; 4]; out.len()])
            .unwrap_or_default();
        // What is see-through is in or out of focus by itself, but hides no sun.
        let mut near: Vec<f32> = depth
            .iter()
            .map(|d| d.iter().fold(0.0, |a: f32, b| a.max(*b)))
            .collect();
        let mut hides: Vec<[f32; 4]> = first
            .iter()
            .map(|of| of.map(|of| if of == u32::MAX { 0.0 } else { 1.0 }))
            .collect();
        for p in through {
            let t = &self.triangles[p.of as usize];
            let own = &self.looks[t.look as usize];
            let flame = &own.flame;
            let adds = flame.as_ref().map_or(0.0, |f| f.adds.clamp(0.0, 1.0));
            let soft = flame.as_ref().map_or(0.0, |f| f.soft);
            if own.force {
                let root = |c: Vec3| vec3(c.x.sqrt(), c.y.sqrt(), c.z.sqrt());
                let mut last = (usize::MAX, 0.0, None);
                self.cover(p, y0, y1, &SAMPLES, |i, k, at| {
                    if at * 1.00001 <= depth[i][k] {
                        return;
                    }
                    if last.0 != i {
                        let ray = self.ray((i % w) as f32 + 0.5, (y0 + i / w) as f32 + 0.5);
                        let front = (t.at[1] - t.at[0]).cross(t.at[2] - t.at[0]).dot(t.at[0]) < 0.0;
                        let paper = (front && own.papers.iter().any(|p| !p.skin)).then(|| {
                            let (c, hides) = self.shade(tree, t, ray, 1.0);
                            (root(self.held(c)), hides)
                        });
                        last = (i, t.rim(ray), paper);
                    }
                    near[i] = near[i].max(at);
                    let gap = if depth[i][k] > 0.0 {
                        (1.0 - 3.0 * (1.0 / depth[i][k] - 1.0 / at)).clamp(0.0, 1.0)
                    } else {
                        0.0
                    };
                    let part = last.1.max(gap * gap) * (1.0 - own.clear);
                    let mut c = root(out[i][k]) * (1.0 - part) + root(own.color) * part;
                    let mut all = part;
                    if let Some((paper, hides)) = last.2 {
                        c = c * (1.0 - hides) + paper * hides;
                        all += (1.0 - all) * hides;
                    }
                    out[i][k] = c * c;
                    hides[i][k] += (1.0 - hides[i][k]) * all;
                });
                continue;
            }
            let mut last = (usize::MAX, Vec3::ZERO, 0.0);
            if let (Some(water), Some(behind)) = (&self.looks[t.look as usize].water, behind) {
                self.cover(p, y0, y1, &SAMPLES, |i, k, at| {
                    if at * 1.00001 > depth[i][k] && at > wet[i][k] {
                        wet[i][k] = at;
                        near[i] = near[i].max(at);
                        if last.0 != i {
                            last = (i, self.water(tree, water, t, behind, y0 * w + i), 1.0);
                        }
                        out[i][k] = last.1;
                        hides[i][k] = 1.0;
                    }
                });
                continue;
            }
            self.cover(p, y0, y1, &SAMPLES, |i, k, at| {
                // What lies right on a face still shows.
                let front = at * 1.00001 > depth[i][k];
                if front && !(own.ghost && own.clear <= 0.0) || !front && own.ghost {
                    near[i] = near[i].max(at);
                    if last.0 != i {
                        let ray = self.ray((i % w) as f32 + 0.5, (y0 + i / w) as f32 + 0.5);
                        let (c, hides) = match behind {
                            Some(behind) if own.glass && !own.ghost => {
                                let past = self.bent(t, ray, y0 * w + i, behind);
                                let past = Some(past / self.light.exposure);
                                self.lit_as(tree, t, ray, 1.0, (None, past))
                            }
                            _ => self.shade(tree, t, ray, 1.0),
                        };
                        last = (i, self.held(c), hides);
                    }
                    // Colors mix, not the light of them.
                    let root = |c: Vec3| vec3(c.x.sqrt(), c.y.sqrt(), c.z.sqrt());
                    let mut shows = if front { last.2 } else { last.2 * 0.5 };
                    if soft > 0.0 && depth[i][k] > 0.0 {
                        shows *= ((1.0 / depth[i][k] - 1.0 / at) / soft).clamp(0.0, 1.0);
                    }
                    let part = shows * (1.0 - adds);
                    let c = root(out[i][k]) * (1.0 - part) + root(last.1) * shows;
                    out[i][k] = c * c;
                    hides[i][k] += (1.0 - hides[i][k]) * part;
                }
            });
        }
        let deep = depth
            .iter()
            .zip(near)
            .zip(&hides)
            .map(|((d, near), hides)| lens::Deep {
                near,
                hides: hides.iter().sum::<f32>() / 4.0,
                open: d.iter().filter(|d| **d <= 0.0).count() as f32 / 4.0,
            });
        let colors = out.iter().map(|c| {
            if self.bare {
                // The colors themselves are mixed, each as much as there is of it.
                let c = c
                    .iter()
                    .map(|c| vec3(c.x.sqrt(), c.y.sqrt(), c.z.sqrt()))
                    .sum::<Vec3>()
                    / 4.0;
                return c;
            }
            (c[0] + c[1] + c[2] + c[3]) / 4.0
        });
        (colors.collect(), deep.collect())
    }

    // Calls for every sample of some rows that a patch covers, with one over its depth.
    fn cover(
        &self,
        p: &Patch,
        y0: usize,
        y1: usize,
        samples: &[(f32, f32)],
        mut hit: impl FnMut(usize, usize, f32),
    ) {
        let n = p.corners.len();
        for y in p.rows.0.max(y0)..p.rows.1.min(y1) {
            for (k, (dx, dy)) in samples.iter().enumerate() {
                let v = y as f64 + *dy as f64;
                // The stretch of this line inside every edge.
                let (mut from, mut to) = (f64::MIN, f64::MAX);
                for i in 0..n {
                    let (a, b) = (p.corners[i], p.corners[(i + 1) % n]);
                    if a.1 == b.1 {
                        // Clockwise with y down: a top edge runs right.
                        if (b.0 > a.0 && v < a.1) || (b.0 < a.0 && v >= a.1) {
                            to = f64::MIN;
                        }
                        continue;
                    }
                    let (low, high) = if a.1 < b.1 { (a, b) } else { (b, a) };
                    let x = low.0 + (v - low.1) / (high.1 - low.1) * (high.0 - low.0);
                    if a.1 > b.1 {
                        from = from.max(x)
                    } else {
                        to = to.min(x)
                    }
                }
                let (x0, x1) = (p.columns.0 as f64, p.columns.1 as f64);
                let from = (from - *dx as f64).ceil().max(x0);
                let to = (to - *dx as f64).ceil().min(x1);
                let mut x = from;
                while x < to {
                    let near = p.depth[0] * (x + *dx as f64) + p.depth[1] * v + p.depth[2];
                    hit((y - y0) * self.w + x as usize, k, near as f32);
                    x += 1.0;
                }
            }
        }
    }

    // Draws what is always on top over a finished picture, in its own plain colors.
    fn top(&self, colors: &mut [Vec3]) {
        let mut order: Vec<(i32, u32)> = (0..self.looks.len() as u32)
            .filter_map(|i| Some((self.looks[i as usize].over?, i)))
            .collect();
        let far = |i: u32| self.far.get(i as usize).copied().unwrap_or(0.0);
        order.sort_by(|a, b| a.0.cmp(&b.0).then(far(b.1).total_cmp(&far(a.1))));
        for (_, own) in order {
            let look = &self.looks[own as usize];
            let patches: Vec<Patch> = (self.triangles.iter().enumerate())
                .filter(|(_, t)| t.look == own)
                .filter_map(|(i, t)| self.place(i as u32, t))
                .collect();
            let w = self.w;
            rows(w, colors, |y0, colors| {
                let y1 = y0 + colors.len() / w;
                let mut near: HashMap<usize, [(f32, u32); 4]> = HashMap::new();
                for p in &patches {
                    self.cover(p, y0, y1, &SAMPLES, |i, k, at| {
                        let one = &mut near.entry(i).or_insert([(0.0, 0); 4])[k];
                        if at > one.0 {
                            *one = (at, p.of);
                        }
                    });
                }
                for (i, places) in near {
                    let ray = self.ray((i % w) as f32 + 0.5, (y0 + i / w) as f32 + 0.5);
                    let (mut sum, mut all) = (Vec3::ZERO, 0.0);
                    for (_, of) in places.iter().filter(|p| p.0 > 0.0) {
                        let (mut c, mut part) = (look.color.map(f32::sqrt), 1.0 - look.clear);
                        if !look.papers.is_empty() {
                            let t = &self.triangles[*of as usize];
                            let (paper, shows) = self.covered(look, t, |ray| t.on(ray), ray, true);
                            (c, part) = (paper, part * shows);
                        }
                        sum += c * part / 4.0;
                        all += part / 4.0;
                    }
                    colors[i] = colors[i] * (1.0 - all) + sum;
                }
            });
        }
    }

    // Draws the Highlights over a finished picture.
    fn highlight(&self, colors: &mut [Vec3]) {
        // Hard edges, by the first of the places in a pixel.
        let one = &SAMPLES[..1];
        let mark = |t: &Triangle| self.looks[t.look as usize].mark;
        let shown = |t: &Triangle| {
            let look = &self.looks[t.look as usize];
            look.clear <= 0.02 && look.over.is_none()
        };
        let every = self.triangles.iter().enumerate().filter(|(_, t)| shown(t));
        let patches: Vec<Patch> = every.filter_map(|(i, t)| self.place(i as u32, t)).collect();
        // The nearest highlighted thing in every pixel that shows there.
        let bands = self.bands(|y0, y1| {
            let mut all = vec![0f32; self.w * (y1 - y0)];
            let mut near = vec![(0u32, 0f32); self.w * (y1 - y0)];
            for p in &patches {
                self.cover(p, y0, y1, one, |i, _, at| all[i] = all[i].max(at));
            }
            for p in &patches {
                let m = mark(&self.triangles[p.of as usize]);
                let Some(own) = (m as usize).checked_sub(1).map(|i| &self.marks[i]) else {
                    continue;
                };
                self.cover(p, y0, y1, one, |i, _, at| {
                    if at > near[i].1 && (own.over || at * 1.00001 >= all[i]) {
                        near[i] = (m, at);
                    }
                });
            }
            near
        });
        let near: Vec<(u32, f32)> = bands.into_iter().flatten().collect();
        let w = self.w;
        rows(w, colors, |y0, colors| {
            for (i, c) in colors.iter_mut().enumerate() {
                let (x, y, i) = (i % w, y0 + i / w, y0 * w + i);
                let own = near[i];
                if own.0 > 0 {
                    let (fill, part) = self.marks[own.0 as usize - 1].fill;
                    *c = c.lerp(fill, part);
                }
                let around = [
                    (x > 0).then(|| near[i - 1]),
                    (x + 1 < w).then(|| near[i + 1]),
                    (y > 0).then(|| near[i - w]),
                    (y + 1 < self.h).then(|| near[i + w]),
                ];
                let around = around.into_iter().flatten();
                if around.clone().all(|o| o.0 == own.0) {
                    continue;
                }
                // Each side of an edge has its own color, and nothing that of what is near it.
                let edge = |o: &(u32, f32)| Some(self.marks[(o.0 as usize).checked_sub(1)?].edge);
                let seen = |o: &(u32, f32)| edge(o).is_some_and(|e| e.1 > 0.0);
                let front = around
                    .filter(seen)
                    .max_by(|a, b| a.1.total_cmp(&b.1))
                    .filter(|_| !seen(&own))
                    .unwrap_or(own);
                if let Some((edge, part)) = edge(&front) {
                    *c = c.lerp(edge, part);
                }
            }
        });
    }

    fn behind(&self, ray: Vec3, star: Vec3) -> Vec3 {
        let way = (self.view * ray).normalize();
        // A little less of it shows than it lights with.
        let sum = self.heaven(self.sky.at(way), way) * 0.98;
        let mut add = star;
        for body in &self.light.bodies {
            // Off its middle, in halves of its picture.
            let level = way.dot(body.at);
            if level <= 0.0 {
                continue;
            }
            let off = (way / level - body.at) / body.half;
            let far = off.length();
            if let Some(picture) = &body.picture {
                // As seen from outside, so mirrored.
                let right = body.at.cross(Vec3::Y).normalize_or(Vec3::X);
                let (x, y) = (-off.dot(right), -off.dot(right.cross(body.at)));
                if x.abs() < 1.0 && y.abs() < 1.0 {
                    let c = picture.at((x + 1.0) / 2.0, (y + 1.0) / 2.0);
                    add += vec3(c.x.sqrt(), c.y.sqrt(), c.z.sqrt()) * body.bright;
                }
            } else if body.moon {
                // Without Studio's pictures, a disc as bright as that is on average, and a
                // sun that is much the same.
                add += 0.68 * body.bright * ((0.836 - far) * 40.0).clamp(0.0, 1.0);
            } else {
                const FADE: [f32; 13] = [
                    1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 0.718, 0.407, 0.207, 0.11, 0.055, 0.032, 0.0,
                ];
                let at = far * 64.0 / 4.78;
                if at < 12.0 {
                    let (i, t) = (at as usize, at.fract());
                    add += (FADE[i] + (FADE[i + 1] - FADE[i]) * t) * body.bright / 0.8;
                }
            }
        }
        let light = &self.light;
        let clouds = light.clouds.as_ref().and_then(|c| {
            // Of the light of the sky they show what comes from beyond them, more of it when
            // the sun is low. The brighter of that and what is all around counts.
            let toward = self.view * light.toward;
            let up = toward.y.clamp(0.0, 1.0);
            let more = 0.97 - 0.517 * up + 0.12 * up * up;
            let sky = round(&light.dusk, way).max(Vec3::ZERO) * light.diffuse * more;
            let (covered, own) = c.over(way, toward, (light.ambient * 0.976).max(sky))?;
            // Fog and haze take from their light, and then from how much they cover.
            let (thick, fog, offset) = match (&light.air, light.fog) {
                (Some(air), _) => (1.445 * air.thick, sum, air.offset),
                (None, Some((start, end, color))) => {
                    (1.0 / (end - start.max(0.0)).max(1e-3), color, 0.0)
                }
                _ => return Some((covered, own)),
            };
            let lost = (1.0 - (-thick / (way.y * way.y + 0.0014)).exp()).min(0.68);
            let left = 1.0 - lost * (1.0 - offset);
            let own = own * (1.0 - lost) + fog * lost * covered.sqrt();
            Some((covered * left * left, own))
        });
        if add == Vec3::ZERO && clouds.is_none() {
            return sum;
        }
        // They add to the color itself, not to its square as light does, and clouds cover both
        // the same way.
        let root = |c: Vec3| vec3(c.x.sqrt(), c.y.sqrt(), c.z.sqrt());
        let mut c = root(sum) + add;
        if let Some((covered, own)) = clouds {
            c = c.lerp(root(own), covered);
        }
        c * c
    }

    // What the stars add to the pixels of the picture. Where they are and how they flicker is
    // not as in Studio, only how many there are, how bright and in which colors.
    fn stars(&self) -> HashMap<usize, Vec3> {
        // How bright each tenth of them is in all, and the colors they have.
        const BRIGHT: [f32; 11] = [
            0.51, 0.98, 1.2, 1.39, 1.68, 2.01, 2.29, 2.74, 3.19, 3.82, 5.5,
        ];
        const COLORS: [([f32; 3], u32); 4] = [
            ([1.0, 1.0, 1.0], 38),
            ([0.688, 0.791, 1.0], 25),
            ([0.738, 0.477, 1.0], 22),
            ([1.0, 0.789, 0.686], 15),
        ];
        // How bright one is so many halves of a pixel from its middle.
        const SPOT: [f32; 6] = [0.192, 0.172, 0.118, 0.052, 0.011, 0.0];
        let mut out = HashMap::new();
        let light = &self.light;
        if light.night <= 0.0 {
            return out;
        }
        let back = self.view.transpose();
        let (w, h, scale) = (self.w as f32, self.h as f32, self.scale as f32);
        let second = light.clock.floor() as u64;
        for i in 0..light.stars as u64 {
            let part = |k: u64| (mixed(i << 8 | k) >> 40) as f32 / (1u64 << 24) as f32;
            if part(4) >= light.share {
                continue;
            }
            // A few more of them are up than down.
            const MORE: f32 = 0.27;
            let up = (((1.0 - MORE).powi(2) + 4.0 * MORE * part(0)).sqrt() - 1.0) / MORE;
            let (sin, cos) = (part(1) * std::f32::consts::TAU).sin_cos();
            let flat = (1.0 - up * up).max(0.0).sqrt();
            let way = vec3(flat * cos, up, flat * sin);
            let at = back * way;
            if at.z >= 0.0 {
                continue;
            }
            let (x, y) = (w / 2.0 - at.x / at.z * scale, h / 2.0 + at.y / at.z * scale);
            if x < -3.0 || y < -3.0 || x > w + 3.0 || y > h + 3.0 {
                continue;
            }
            let tenth = part(2) * 10.0;
            let j = tenth as usize;
            let mut bright = BRIGHT[j] + (BRIGHT[j + 1] - BRIGHT[j]) * tenth.fract();
            // Three in ten are brighter or dimmer for a second.
            let now = mixed(second << 32 | i);
            if now % 10 < 3 {
                bright *= (now >> 40) as f32 / (1u64 << 24) as f32 * 1.6 + 0.2;
            }
            // They are fainter near the horizon.
            bright *= 0.43 + 0.57 * (up.abs() * 1.7).min(1.0);
            let mut share = (part(3) * 100.0) as u32;
            let color = COLORS
                .iter()
                .find(|(_, part)| match share.checked_sub(*part) {
                    Some(left) => {
                        share = left;
                        false
                    }
                    None => true,
                });
            let color = Vec3::from_array(color.unwrap_or(&COLORS[0]).0);
            let mut color = color * bright * light.night;
            if let Some(air) = &light.air {
                color *= 1.0 - by_height(&air.hides, up);
            }
            for py in (y - 3.0).floor().max(0.0) as usize..((y + 3.0) as usize).min(self.h) {
                for px in (x - 3.0).floor().max(0.0) as usize..((x + 3.0) as usize).min(self.w) {
                    let far = (px as f32 + 0.5 - x).hypot(py as f32 + 0.5 - y) * 2.0;
                    let k = far as usize;
                    if k < 5 {
                        let c = color * (SPOT[k] + (SPOT[k + 1] - SPOT[k]) * far.fract());
                        *out.entry(py * self.w + px).or_insert(Vec3::ZERO) += c;
                    }
                }
            }
        }
        out
    }
}

// A number that looks random, always the same for the same one.
pub fn mixed(i: u64) -> u64 {
    let i = i.wrapping_add(0x9E37_79B9_7F4A_7C15);
    let i = (i ^ i >> 30).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    let i = (i ^ i >> 27).wrapping_mul(0x94D0_49BB_1331_11EB);
    i ^ i >> 31
}

// A highlight of the sun or a lamp on a face that shows so much of it head on: how much
// of its bumps mirror it, by the usual GGX curve, how many of them hide each other, and how
// much more they mirror at an angle. The numbers follow Studio's within 4% on strips of
// floor of seven roughnesses, in suns from 11 to 58 degrees high.
fn shine(shows: Vec3, rough: f32, (n, eye, half): (Vec3, Vec3, Vec3)) -> Vec3 {
    let wide = 0.8 * rough.max(0.1).powf(1.4);
    let wide = wide * wide;
    let near = n.dot(half).max(0.0);
    let away = eye.dot(half).clamp(0.0, 1.0);
    let sees = n.dot(eye).max(0.0);
    let lit = (2.0 * away * near - sees).max(0.0);
    let d = near * near * (wide - 1.0) + 1.0;
    let hidden = 4.0 * (0.6 * lit + 0.4) * (0.6 * sees + 0.4);
    let much = (0.65 + 0.5 * rough) * wide / (d * d * hidden);
    (shows + (Vec3::ONE - shows) * (1.0 - away).powi(5)) * much
}

// The same for water, and for how a sky softens.
fn glint(rough: f32, near: f32, half: f32) -> f32 {
    let wide = rough;
    let rough = wide * wide;
    let d = near * near * (rough - 1.0) + 1.0;
    let more = (0.45 + wide).max(1.0);
    0.9 * more * rough / (d * d * 4.0 * (half * half).max(0.1))
}

// How much a face that mirrors nothing head on mirrors by its roughness, in eighths, and
// by how much it faces the camera. Read off strips of floor under a white sky in Studio.
const LEVELS: [f32; 12] = [0.0, 0.05, 0.1, 0.15, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 1.0];
const RIMS: [[f32; 12]; 9] = [
    [
        1.0, 0.773, 0.592, 0.453, 0.332, 0.169, 0.08, 0.032, 0.009, 0.003, 0.001, 0.0,
    ],
    [
        0.635, 0.596, 0.508, 0.403, 0.306, 0.161, 0.078, 0.032, 0.011, 0.003, 0.0, 0.0,
    ],
    [
        0.405, 0.378, 0.342, 0.288, 0.233, 0.138, 0.072, 0.034, 0.013, 0.003, 0.0, 0.0,
    ],
    [
        0.255, 0.234, 0.207, 0.18, 0.152, 0.098, 0.056, 0.029, 0.013, 0.004, 0.001, 0.0,
    ],
    [
        0.16, 0.149, 0.129, 0.113, 0.095, 0.065, 0.04, 0.022, 0.011, 0.005, 0.001, 0.0,
    ],
    [
        0.108, 0.097, 0.084, 0.073, 0.062, 0.042, 0.027, 0.016, 0.008, 0.003, 0.0, 0.0,
    ],
    [
        0.076, 0.068, 0.057, 0.049, 0.041, 0.028, 0.018, 0.011, 0.006, 0.003, 0.0, 0.0,
    ],
    [
        0.058, 0.049, 0.042, 0.035, 0.029, 0.02, 0.013, 0.008, 0.004, 0.001, 0.0, 0.0,
    ],
    [
        0.045, 0.038, 0.031, 0.026, 0.02, 0.013, 0.009, 0.005, 0.003, 0.001, 0.0, 0.0,
    ],
];

// How much of the sky a face mirrors when it's seen at an angle from so far away, where
// it mirrors less, and a metal even less.
fn mirrored(shows: Vec3, rough: f32, level: f32, bumps: f32, far: f32) -> Vec3 {
    let r = rough.sqrt().min(1.0) * 8.0;
    let i = (r as usize).min(7);
    let at = |level: f32| {
        let k = LEVELS.partition_point(|l| *l <= level).clamp(1, 11) - 1;
        let part = (level - LEVELS[k]) / (LEVELS[k + 1] - LEVELS[k]);
        let along = |i: usize| RIMS[i][k] + (RIMS[i][k + 1] - RIMS[i][k]) * part;
        along(i) + (along(i + 1) - along(i)) * (r - i as f32)
    };
    let mut rim = at(level);
    if bumps > 0.0 {
        rim = (rim + at((level - bumps).max(0.0)) + at((level + bumps).min(1.0))) / 3.0;
    }
    let fade = (-far / 1250.0).exp();
    (shows * (1.0 - rim) * fade + Vec3::splat(rim)) * fade
}

const DULL: [f32; 4] = [0.1, 0.21, 0.35, 0.5];

// The sky all around, and how it lights things.
#[derive(Clone)]
struct Heaven {
    own: Arc<Six>,
    // How SkyboxOrientation turns it, and back.
    turn: Mat3,
    back: Mat3,
}

struct Six {
    sides: Vec<Side>,
    // What it lights things with and shows in mirrors, where that is not the same.
    lights: Option<Vec<Side>>,
    // Its color in 24 squares by 24 a side, each with its share of the sphere.
    parts: Vec<(Vec3, f32, Vec3)>,
    // What mirrors as rough as each of DULL show of it, 16 squares by 16 a side.
    dull: [Vec<Side>; 4],
}

fn waves(d: Vec3) -> [f32; 9] {
    [
        0.282_095,
        0.488_603 * d.y,
        0.488_603 * d.z,
        0.488_603 * d.x,
        1.092_548 * d.x * d.y,
        1.092_548 * d.y * d.z,
        0.315_392 * (3.0 * d.z * d.z - 1.0),
        1.092_548 * d.x * d.z,
        0.546_274 * (d.x * d.x - d.y * d.y),
    ]
}

fn round(light: &[Vec3; 9], n: Vec3) -> Vec3 {
    let mut sum = Vec3::ZERO;
    for (c, w) in light.iter().zip(waves(n)) {
        sum += *c * w;
    }
    sum.max(Vec3::ZERO)
}

// The way to a place of a side of the sky, from -1 to 1 right and down.
fn way(side: usize, x: f32, y: f32) -> Vec3 {
    match side {
        0 => vec3(x, -y, -1.0),
        1 => vec3(-x, -y, 1.0),
        2 => vec3(1.0, -y, x),
        3 => vec3(-1.0, -y, -x),
        4 => vec3(-y, 1.0, -x),
        _ => vec3(y, -1.0, -x),
    }
}

// A clear sky, by height only.
fn plain() -> Vec<Side> {
    const N: usize = 32;
    let color = |up: f32| {
        const STEPS: [(f32, [f32; 3]); 5] = [
            (-1.0, [92.0, 178.0, 224.0]),
            (-0.1, [130.0, 205.0, 235.0]),
            (0.05, [150.0, 212.0, 238.0]),
            (0.4, [110.0, 185.0, 232.0]),
            (1.0, [80.0, 145.0, 208.0]),
        ];
        let i = STEPS
            .partition_point(|s| s.0 < up)
            .clamp(1, STEPS.len() - 1);
        let (a, b) = (STEPS[i - 1], STEPS[i]);
        let t = ((up - a.0) / (b.0 - a.0)).clamp(0.0, 1.0);
        std::array::from_fn(|k| a.1[k] + (b.1[k] - a.1[k]) * t)
    };
    (0..6)
        .map(|side| {
            let at = |k: usize| (k as f32 + 0.5) / N as f32 * 2.0 - 1.0;
            let colors = (0..N * N)
                .map(|k| color(way(side, at(k % N), at(k / N)).normalize().y))
                .collect();
            Side { w: N, h: N, colors }
        })
        .collect()
}

impl Six {
    fn new(sides: Vec<Side>, lights: Option<Vec<Side>>) -> Six {
        const N: usize = 16;
        const M: usize = 24;
        let mut parts: Vec<(Vec3, f32, Vec3)> = Vec::new();
        for (i, side) in lights.as_ref().unwrap_or(&sides).iter().enumerate() {
            for y in 0..M {
                for x in 0..M {
                    let at = |k: usize, d: f32| (k as f32 + d) / M as f32;
                    let mut c = Vec3::ZERO;
                    for (dx, dy) in SAMPLES {
                        c += side.at(at(x, dx), at(y, dy)) / 4.0;
                    }
                    let d = way(i, at(x, 0.5) * 2.0 - 1.0, at(y, 0.5) * 2.0 - 1.0);
                    let far = d.length();
                    parts.push((d / far, 4.0 / (M * M) as f32 / (far * far * far), c));
                }
            }
        }
        let dull = DULL.map(|rough| {
            let side = |i: usize| {
                let colors = (0..N * N)
                    .map(|k| {
                        let at = |k: usize| (k as f32 + 0.5) / N as f32 * 2.0 - 1.0;
                        let n = way(i, at(k % N), at(k / N)).normalize();
                        let (mut c, mut all) = (Vec3::ZERO, 0.0);
                        for (d, share, color) in &parts {
                            let level = n.dot(*d);
                            if level > 0.0 {
                                let near = (n + *d).normalize().dot(n);
                                let w = glint(rough, near, near.max(0.5)) * level * share;
                                c += *color * w;
                                all += w;
                            }
                        }
                        let c = c / all;
                        [c.x, c.y, c.z].map(|v| v.sqrt() * 255.0)
                    })
                    .collect();
                Side { w: N, h: N, colors }
            };
            (0..6).map(side).collect()
        });
        Six {
            sides,
            lights,
            parts,
            dull,
        }
    }
}

impl Heaven {
    fn new(own: Arc<Six>, turn: Mat3) -> Heaven {
        Heaven {
            own,
            turn,
            back: turn.transpose(),
        }
    }

    // The light of it all on a face, each part multiplied with a tint.
    fn light(&self, tint: impl Fn(Vec3) -> Vec3) -> [Vec3; 9] {
        let mut sum = [Vec3::ZERO; 9];
        for (d, share, c) in &self.own.parts {
            let d = self.turn * *d;
            let c = *c * tint(d) * *share;
            for (to, w) in sum.iter_mut().zip(waves(d)) {
                *to += c * w;
            }
        }
        for (i, w) in sum.iter_mut().enumerate() {
            *w *= [1.0, 2.0 / 3.0, 0.25][(i > 0) as usize + (i > 3) as usize];
        }
        sum
    }

    // The mean of all of it, each part changed some way.
    fn mean(&self, change: impl Fn(Vec3, Vec3) -> Vec3) -> Vec3 {
        let parts = &self.own.parts;
        let sum: Vec3 = parts
            .iter()
            .map(|(d, share, c)| change(self.turn * *d, *c) * *share)
            .sum();
        sum / parts.iter().map(|p| p.1).sum::<f32>()
    }

    fn at(&self, d: Vec3) -> Vec3 {
        Heaven::pick(&self.own.sides, self.back * d)
    }

    // The same in a mirror.
    fn mirrored(&self, d: Vec3) -> Vec3 {
        let own = &self.own;
        Heaven::pick(own.lights.as_ref().unwrap_or(&own.sides), self.back * d)
    }

    fn blurred(&self, rough: f32, d: Vec3) -> Vec3 {
        let i = DULL.partition_point(|r| *r < rough).min(DULL.len() - 1);
        let i = if i > 0 && rough - DULL[i - 1] < DULL[i] - rough {
            i - 1
        } else {
            i
        };
        Heaven::pick(&self.own.dull[i], self.back * d)
    }

    fn pick(sides: &[Side], d: Vec3) -> Vec3 {
        let far = d.abs().max_element();
        // Which side it meets, and where: right and down as seen from inside.
        let (side, x, y) = if d.z.abs() == far {
            if d.z < 0.0 {
                (0, d.x, -d.y)
            } else {
                (1, -d.x, -d.y)
            }
        } else if d.x.abs() == far {
            if d.x > 0.0 {
                (2, d.z, -d.y)
            } else {
                (3, -d.z, -d.y)
            }
        } else if d.y > 0.0 {
            (4, -d.z, -d.x)
        } else {
            (5, -d.z, d.x)
        };
        sides[side].at((x / far + 1.0) / 2.0, (y / far + 1.0) / 2.0)
    }
}

// Where a place of a box from -1 to 1 lies on the picture on one of its faces, right and
// down from 0 to 1.
fn laid(face: usize, slope: u8, p: Vec3) -> (f32, f32) {
    let (u, v) = match (face, slope) {
        (0, _) => (-p.z, -p.y),
        (1, 2) => (p.x, p.z),
        // The slope of a wedge has the top's picture as the front would.
        (1, _) => (-p.x, -p.z),
        (2, _) => (p.x, -p.y),
        (3, _) => (p.z, -p.y),
        // Round shapes have it turned half around.
        (4, 3) => (-p.x, p.z),
        (4, _) => (p.x, -p.z),
        _ => (-p.x, -p.y),
    };
    ((u + 1.0) / 2.0, (v + 1.0) / 2.0)
}

// How far a place on a shape's box is from where its bumps start, in studs: the corner of
// each face, or the top edge of a slope, where they go by how far down and how far out it is.
fn grained(faces: u8, half: Vec3, p: Vec3) -> (f32, f32) {
    if faces.count_ones() == 2 {
        let side = (faces & !2).trailing_zeros() as usize;
        let (u, down) = laid(side, 0, p);
        let (wide, out) = match side {
            3 => (half.z, (1.0 - p.x) * half.x),
            2 => (half.x, (1.0 + p.z) * half.z),
            _ => (half.x, (1.0 - p.z) * half.z),
        };
        (u * 2.0 * wide, 0.99 * (down * 2.0 * half.y + out))
    } else {
        let side = faces.trailing_zeros() as usize;
        let (u, v) = laid(side, 3, p);
        let (wide, high) = match side {
            0 | 3 => (half.z, half.y),
            1 | 4 => (half.x, half.z),
            _ => (half.x, half.y),
        };
        (u * 2.0 * wide, v * 2.0 * high)
    }
}

// The faces of a shape's box that a triangle covers, as a bit for each NormalId: the
// side it lies in, or the two sides a slope is between.
fn sides(lay: &[Vec3; 3], normal: Vec3) -> u8 {
    for (face, way) in [Vec3::X, Vec3::Y, Vec3::Z, -Vec3::X, -Vec3::Y, -Vec3::Z]
        .into_iter()
        .enumerate()
    {
        if lay.iter().all(|p| p.dot(way) > 0.999) {
            return 1 << face;
        }
    }
    let side = if normal.z > 0.1 {
        4
    } else if normal.z < -0.1 {
        32
    } else {
        8
    };
    side | 2
}

// The corners of a shape within a box of 2 by 2 by 2, three for each triangle, and which
// way each faces. A ball is a cube with 6 by 6 squares a side, blown up, and the end of
// a cylinder a square divided alike.
fn shape(kind: &str) -> Vec<Corners> {
    let mut out: Vec<Corners> = Vec::new();
    let mut flat = |p: &[Vec3], inside: Vec3| {
        for i in 1..p.len() - 1 {
            let mut t = [p[0], p[i], p[i + 1]];
            let mut n = (t[1] - t[0]).cross(t[2] - t[0]);
            if n.dot(t[0] - inside) < 0.0 {
                t.swap(1, 2);
                n = -n;
            }
            out.push((t, [n.normalize_or_zero(); 3], t, 0));
        }
    };
    const S: f32 = 1.0;
    match kind {
        "Wedge" => {
            let v = [
                vec3(-S, -S, -S),
                vec3(S, -S, -S),
                vec3(S, -S, S),
                vec3(-S, -S, S),
                vec3(-S, S, S),
                vec3(S, S, S),
            ];
            let inside = vec3(0.0, -0.5, 0.5);
            for f in [
                &[0, 1, 2, 3][..],
                &[2, 3, 4, 5],
                &[0, 1, 5, 4],
                &[0, 3, 4],
                &[1, 2, 5],
            ] {
                flat(&f.iter().map(|i| v[*i]).collect::<Vec<Vec3>>(), inside);
            }
        }
        // The slope of a wedge alone, lit as if it were level.
        "Slope" => {
            let v = [
                vec3(-S, -S, -S),
                vec3(-S, S, S),
                vec3(S, S, S),
                vec3(S, -S, -S),
            ];
            for t in [[0, 1, 2], [0, 2, 3]] {
                let t = t.map(|i| v[i]);
                out.push((t, [Vec3::Y; 3], t, 0));
            }
            for (.., faces) in &mut out {
                *faces = 2;
            }
            return out;
        }
        "CornerWedge" => {
            let v = [
                vec3(-S, -S, -S),
                vec3(S, -S, -S),
                vec3(S, -S, S),
                vec3(-S, -S, S),
                vec3(S, S, -S),
            ];
            let inside = vec3(0.3, -0.5, -0.3);
            for f in [
                &[0, 1, 2, 3][..],
                &[0, 1, 4],
                &[1, 2, 4],
                &[2, 3, 4],
                &[3, 0, 4],
            ] {
                flat(&f.iter().map(|i| v[*i]).collect::<Vec<Vec3>>(), inside);
            }
        }
        "Ball" => {
            let at = |axis: usize, side: f32, i: usize, j: usize| {
                let mut p = Vec3::splat(side);
                p[(axis + 1) % 3] = i as f32 / 3.0 - 1.0;
                p[(axis + 2) % 3] = j as f32 / 3.0 - 1.0;
                p
            };
            for axis in 0..3 {
                for side in [-1.0, 1.0] {
                    for i in 0..6 {
                        for j in 0..6 {
                            let p = |a, b| at(axis, side, a, b);
                            let q = [p(i, j), p(i + 1, j), p(i + 1, j + 1), p(i, j + 1)];
                            for mut t in [[q[0], q[1], q[2]], [q[0], q[2], q[3]]] {
                                if side < 0.0 {
                                    t.swap(1, 2);
                                }
                                let on = t.map(Vec3::normalize);
                                out.push((on, on, t, 0));
                            }
                        }
                    }
                }
            }
        }
        "Cylinder" => {
            let square: Vec<Vec3> = (0..24)
                .map(|i| {
                    let along = (i % 6) as f32 / 3.0 - 1.0;
                    match i / 6 {
                        0 => vec3(0.0, along, 1.0),
                        1 => vec3(0.0, 1.0, -along),
                        2 => vec3(0.0, -along, -1.0),
                        _ => vec3(0.0, -1.0, along),
                    }
                })
                .collect();
            let rim: Vec<Vec3> = square.iter().map(|p| p.normalize()).collect();
            for x in [-1.0, 1.0] {
                let end: Vec<Vec3> = rim.iter().map(|p| *p + Vec3::X * x).collect();
                flat(&end, Vec3::ZERO);
            }
            for i in 0..24 {
                let (a, b) = (rim[i], rim[(i + 1) % 24]);
                let (l, m) = (square[i], square[(i + 1) % 24]);
                let q = [a - Vec3::X, b - Vec3::X, b + Vec3::X, a + Vec3::X];
                let s = [l - Vec3::X, m - Vec3::X, m + Vec3::X, l + Vec3::X];
                for (mut t, mut n, mut on) in [
                    ([q[0], q[1], q[2]], [a, b, b], [s[0], s[1], s[2]]),
                    ([q[0], q[2], q[3]], [a, b, a], [s[0], s[2], s[3]]),
                ] {
                    if (t[1] - t[0]).cross(t[2] - t[0]).dot(a) < 0.0 {
                        t.swap(1, 2);
                        n.swap(1, 2);
                        on.swap(1, 2);
                    }
                    out.push((t, n, on, 0));
                }
            }
        }
        _ => {
            for axis in 0..3 {
                for side in [-1.0, 1.0] {
                    let p = |i: f32, j: f32| {
                        let mut p = Vec3::splat(side);
                        p[(axis + 1) % 3] = i;
                        p[(axis + 2) % 3] = j;
                        p
                    };
                    flat(
                        &[p(-1.0, -1.0), p(1.0, -1.0), p(1.0, 1.0), p(-1.0, 1.0)],
                        Vec3::ZERO,
                    );
                }
            }
        }
    }
    for (_, n, lay, faces) in &mut out {
        *faces = sides(lay, n[0]);
    }
    out
}

fn papers(t: &Table) -> Result<Vec<Paper>> {
    let mut out = Vec::new();
    for p in t.get::<Option<Vec<Table>>>("papers")?.unwrap_or_default() {
        let picture = p.get::<mlua::AnyUserData>("picture")?;
        let picture = picture.borrow::<Image>()?.clone();
        out.push(Paper {
            skin: p.get::<Option<bool>>("skin")?.unwrap_or(false),
            over: p.get::<Option<bool>>("over")?.unwrap_or(false),
            faces: p.get("faces")?,
            picture,
            tint: vector(&p, "tint")?,
            clear: p.get("clear")?,
            tile: p.get::<Option<[f32; 2]>>("every")?.zip(p.get("off")?),
        });
    }
    Ok(out)
}

fn coat(t: Table) -> Result<Arc<Coat>> {
    let picture = |key: &str| -> Result<Option<Image>> {
        let picture = t.get::<Option<mlua::AnyUserData>>(key)?;
        picture
            .map(|p| Ok(p.borrow::<Image>()?.clone()))
            .transpose()
    };
    Ok(Arc::new(Coat {
        color: picture("color")?,
        tint: vector(&t, "tint")?,
        mode: t.get("mode")?,
        bumps: picture("bumps")?,
        rough: picture("rough")?,
        metal: picture("metal")?,
        glow: picture("glow")?,
        glows: vector(&t, "glows")?,
    }))
}

fn vector(t: &Table, key: &str) -> Result<Vec3> {
    let v: Vec<f32> = t.get(key)?;
    Ok(vec3(v[0], v[1], v[2]))
}

fn frame(v: &[f64]) -> ([f64; 3], Mat3) {
    let m: Vec<f32> = v[3..12].iter().map(|v| *v as f32).collect();
    // By rows, as CFrame:GetComponents gives them.
    let rows = Mat3::from_cols_slice(&m);
    ([v[0], v[1], v[2]], rows.transpose())
}

impl Scene {
    fn look(&mut self, t: &Table) -> Result<u32> {
        self.looks.push(Look {
            color: squared(vector(t, "color")?.to_array()) * vector(t, "part")?,
            clear: t.get::<Option<f32>>("clear")?.unwrap_or(0.0),
            bright: t.get::<Option<bool>>("bright")?.unwrap_or(false),
            force: t.get::<Option<bool>>("force")?.unwrap_or(false),
            glass: t.get::<Option<bool>>("glass")?.unwrap_or(false),
            shadow: t.get::<Option<bool>>("shadow")?.unwrap_or(false),
            dims: t.get::<Option<bool>>("dims")?.unwrap_or(false),
            double: t.get::<Option<bool>>("double")?.unwrap_or(false),
            whole: t.get::<Option<bool>>("whole")?.unwrap_or(false),
            mirror: t.get::<Option<f32>>("mirror")?.unwrap_or(0.0),
            metal: t.get::<Option<f32>>("metal")?.unwrap_or(0.0),
            rough: t.get::<Option<f32>>("rough")?.unwrap_or(0.4),
            shine: t.get::<Option<f32>>("shine")?.unwrap_or(1.0),
            bumps: t.get::<Option<f32>>("bumps")?.unwrap_or(0.0),
            papers: papers(t)?,
            coat: t.get::<Option<Table>>("coat")?.map(coat).transpose()?,
            grain: t.get("grain")?,
            tiles: t.get("tiles")?,
            middle: None,
            half: Vec3::ONE,
            slope: 0,
            board: None,
            flame: None,
            soils: None,
            water: None,
            mark: t.get::<Option<u32>>("mark")?.unwrap_or(0),
            flat: t.get::<Option<bool>>("flat")?.unwrap_or(false),
            loose: t.get::<Option<bool>>("loose")?.unwrap_or(false),
            handle: t.get::<Option<bool>>("handle")?.unwrap_or(false),
            axle: t.get::<Option<bool>>("axle")?.unwrap_or(false),
            grass: false,
            rim: t.get("rim")?,
            ghost: t.get::<Option<bool>>("ghost")?.unwrap_or(false),
            over: t.get("over")?,
        });
        Ok(self.looks.len() as u32 - 1)
    }
    // Adds triangles given in an object's own frame, `size` times as large.
    // Remembers a part that keeps the sky from what is around it.
    fn stand(&mut self, kind: String, half: Vec3, at: &[f64], look: u32) {
        if self.looks[look as usize].dims {
            let (p, turn) = frame(at);
            let at = vec3(p[0] as f32, p[1] as f32, p[2] as f32);
            let stops = 1.0 - self.looks[look as usize].clear;
            self.solids.push(Solid {
                at,
                turn,
                half,
                kind,
                stops,
                look,
                sky: self.looks[look as usize].shadow,
            });
        }
    }

    // The same for triangles, taken in places at most a stud apart.
    fn shell(&mut self, list: &[Corners], size: Vec3, at: &[f64], look: u32) {
        let own = &self.looks[look as usize];
        if !own.dims {
            return;
        }
        let (stops, sky, soil) = (1.0 - own.clear, own.shadow, own.soils.is_some());
        let (p, turn) = frame(at);
        let at = vec3(p[0] as f32, p[1] as f32, p[2] as f32);
        for (t, ..) in list {
            let t = t.map(|v| at + turn * (v * size));
            let (e, f) = (t[1] - t[0], t[2] - t[0]);
            let n = e.cross(f) / 2.0;
            // Its largest shadow along an axis, in sides of a cell.
            let area = n.abs().max_element() / (CELL * CELL) * stops;
            let whole = n.length() / (CELL * CELL) * stops;
            let long = e.length().max(f.length()).max((f - e).length());
            let steps = (long.ceil() as usize).clamp(1, 256);
            let count = (steps * steps) as f32;
            // Of terrain lamps go by what is inside, not by its surface.
            let (part, all) = (area / count, if soil { 0.0 } else { whole / count });
            let into = n.normalize_or_zero() * 0.01;
            for i in 0..steps {
                for j in 0..steps - i {
                    for off in [1.0 / 3.0, 2.0 / 3.0] {
                        if off < 0.5 || i + j + 1 < steps {
                            let (u, v) = (i as f32 + off, j as f32 + off);
                            let q = t[0] + (e * u + f * v) / steps as f32 - into;
                            self.shells.push(Shell {
                                at: q,
                                part,
                                all,
                                look,
                                sky,
                            });
                        }
                    }
                }
            }
        }
    }

    fn put(
        &mut self,
        list: impl Iterator<Item = Corners>,
        size: Vec3,
        at: &[f64],
        look: u32,
        eye: [f64; 3],
    ) {
        let (p, turn) = frame(at);
        let off = vec3(
            (p[0] - eye[0]) as f32,
            (p[1] - eye[1]) as f32,
            (p[2] - eye[2]) as f32,
        );
        let back = self.view.transpose();
        // One for each look, which the chunks of terrain share.
        if self.far.len() < self.looks.len() {
            self.far.push(off.length());
        }
        let bent = size.recip();
        for (at, normal, lay, faces) in list {
            let at = at.map(|v| back * (turn * (v * size) + off));
            let normal = normal.map(|n| back * (turn * (n * bent)).normalize_or_zero());
            self.triangles.push(Triangle {
                at,
                normal,
                look,
                lay,
                faces,
            });
        }
    }
}

#[derive(Clone)]
struct Sky(Heaven);

impl UserData for Sky {}

// The places of a triangle's corners, which way each faces, where each lies on the box
// or the picture of its shape, and which faces of the box it covers.
type Corners = ([Vec3; 3], [Vec3; 3], [Vec3; 3], u8);

// The triangles of a chunk of terrain, and where its corner is.
fn triangles(list: &[f32]) -> Vec<Corners> {
    let one = |t: &[f32; 21]| {
        let v = |i: usize| vec3(t[i], t[i + 1], t[i + 2]);
        (
            [v(0), v(7), v(14)],
            [v(3), v(10), v(17)],
            [6, 13, 20].map(|i| vec3(t[i], 0.0, 0.0)),
            0,
        )
    };
    list.as_chunks::<21>().0.iter().map(one).collect()
}

fn corner(one: &Picture) -> [f64; 12] {
    let [x, y, z] = one.at.map(|v| v as f64 * 64.0);
    [x, y, z, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0]
}

type MeshArguments = (mlua::Buffer, Vec<f32>, Vec<f64>, Table, Option<bool>);

struct World {
    scene: Scene,
    eye: [f64; 3],
}

impl UserData for World {
    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        // A shape by name, its size, CFrame and look.
        methods.add_method_mut(
            "shape",
            |_, w, (kind, size, at, look): (String, Vec<f32>, Vec<f64>, Table)| {
                let look = w.scene.look(&look)?;
                let size = vec3(size[0], size[1], size[2]) / 2.0;
                let own = &mut w.scene.looks[look as usize];
                own.half = size;
                own.slope = match kind.as_str() {
                    "Wedge" | "Slope" => 1,
                    "CornerWedge" => 2,
                    "Ball" | "Cylinder" => 3,
                    _ => 0,
                };
                w.scene
                    .put(shape(&kind).into_iter(), size, &at, look, w.eye);
                w.scene.stand(kind, size, &at, look);
                Ok(())
            },
        );
        // Triangles from a buffer of 24 numbers each: corners, normals, then the places on
        // its picture. Without pictures it has 18.
        methods.add_method_mut(
            "mesh",
            |_, w, (data, size, at, look, bare): MeshArguments| {
                // Another frame that its bumps go by.
                let own = look.get::<Option<Vec<f64>>>("own")?;
                let boxed = bare == Some(true) || look.get::<Option<bool>>("boxed")? == Some(true);
                let look = w.scene.look(&look)?;
                let size = vec3(size[0], size[1], size[2]);
                let data = data.to_vec();
                let numbers: Vec<f32> = data
                    .chunks_exact(4)
                    .map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]]))
                    .collect();
                let mut list: Vec<Corners> = numbers
                    .chunks_exact(if bare == Some(true) { 18 } else { 24 })
                    .map(|t| {
                        let v = |i: usize| vec3(t[i], t[i + 1], t[i + 2]);
                        let (a, b, c) = (v(0), v(3), v(6));
                        let (l, m, n) = (v(9), v(12), v(15));
                        let lay: [Vec3; 3] =
                            std::array::from_fn(|k| match t.get(18 + k * 2..20 + k * 2) {
                                Some(uv) => vec3(uv[0], uv[1], 0.0),
                                None => Vec3::ZERO,
                            });
                        // Its corners go around the side it faces.
                        if (b - a).cross(c - a).dot(l + m + n) < 0.0 {
                            ([a, c, b], [l, n, m], [lay[0], lay[2], lay[1]], u8::MAX)
                        } else {
                            ([a, b, c], [l, m, n], lay, u8::MAX)
                        }
                    })
                    .collect();
                if boxed {
                    // It's covered as the box around it would be, by the way each part of
                    // it faces.
                    let most = list
                        .iter()
                        .flat_map(|t| t.0)
                        .fold(Vec3::splat(1e-6), |m, p| m.max(p.abs()));
                    w.scene.looks[look as usize].half = most * size;
                    for (at, _, lay, faces) in &mut list {
                        *lay = at.map(|p| p / most);
                        let n = (at[1] - at[0]).cross(at[2] - at[0]) / size;
                        let axis = (0..3)
                            .max_by(|i, j| n[*i].abs().total_cmp(&n[*j].abs()))
                            .unwrap_or(0);
                        *faces = 1 << if n[axis] > 0.0 { axis } else { axis + 3 };
                    }
                }
                let (p, turn) = frame(own.as_ref().unwrap_or(&at));
                let p: [f32; 3] = std::array::from_fn(|k| (p[k] - w.eye[k]) as f32);
                let back = w.scene.view.transpose();
                w.scene.looks[look as usize].middle =
                    Some((back * Vec3::from_array(p), turn.transpose() * w.scene.view));
                w.scene.shell(&list, size, &at, look);
                w.scene.put(list.into_iter(), size, &at, look, w.eye);
                Ok(())
            },
        );
        // Terrain: its materials in order, 14 numbers each, then the surfaces of its chunks
        // with their places.
        type Chunks = (Vec<f32>, UserDataRef<Pictures>, Table, Option<Table>);
        methods.add_method_mut("terrain", |_, w, (soils, list, look, grass): Chunks| {
            let grass = grass
                .map(|t| {
                    let on: Vec<u32> = t.get("on")?;
                    Ok::<_, mlua::Error>(Growth {
                        length: t.get("length")?,
                        wind: t.get("wind")?,
                        clock: t.get("clock")?,
                        on: on.iter().fold(0, |all, i| all | 1 << i),
                    })
                })
                .transpose()?;
            let on = grass.as_ref().map_or(0, |g| g.on);
            let blades = grass.is_some().then(|| w.scene.look(&look)).transpose()?;
            let look = w.scene.look(&look)?;
            let soils: Vec<Soil> = soils
                .chunks_exact(14)
                .enumerate()
                .map(|(i, s)| Soil {
                    colors: [0, 3, 6].map(|k| vec3(s[k], s[k + 1], s[k + 2])),
                    glows: vec3(s[9], s[10], s[11]),
                    rough: s[12],
                    bumps: s[13],
                    grown: on >> i & 1 == 1,
                })
                .collect();
            let soils = Arc::new(soils);
            if let Some(blades) = blades {
                let own = &mut w.scene.looks[blades as usize];
                (own.soils, own.grass) = (Some(soils.clone()), true);
                (own.double, own.shadow) = (true, false);
            }
            w.scene.looks[look as usize].soils = Some(soils);
            for one in list.0.iter().filter(|p| !p.water) {
                let at = corner(one);
                let list = triangles(&one.list);
                // The sky's light goes by what is this near.
                if (0..3).all(|k| (at[k] + 32.0 - w.eye[k]).abs() < 420.0) {
                    w.scene.shell(&list, Vec3::ONE, &at, look);
                }
                w.scene.put(list.into_iter(), Vec3::ONE, &at, look, w.eye);
                if let (Some(grass), Some(blades)) = (&grass, blades) {
                    let middle =
                        Vec3::from_array([0, 1, 2].map(|k| (at[k] + 32.0 - w.eye[k]) as f32));
                    let list = grow(&one.list, middle.length(), grass);
                    let list = list.into_iter().map(|one| {
                        // Its slot, how far up it is, and which way the ground faces.
                        let up = one.ground;
                        let lay = [
                            vec3(one.slot, 0.0, up.x),
                            vec3(one.slot, 0.0, up.y),
                            vec3(one.slot, 1.0, up.z),
                        ];
                        (one.at, [one.faces; 3], lay, 0)
                    });
                    w.scene.put(list, Vec3::ONE, &at, blades, w.eye);
                }
            }
            Ok(())
        });
        // Terrain's water: buffers of triangles as above, with their places, its look, the
        // ways of its ripples, how high its waves are and how far they have moved.
        type Waves = (UserDataRef<Pictures>, Table, UserDataRef<Image>, f64, f64);
        methods.add_method_mut(
            "water",
            |_, w, (list, look, ripples, high, moved): Waves| {
                let water = Water {
                    clear: look.get("through")?,
                    mirror: look.get("mirrors")?,
                    ripples: ripples.clone(),
                };
                let look = w.scene.look(&look)?;
                w.scene.looks[look as usize].water = Some(water);
                // Two waves across each other, one of them standing. Lower ones are shorter.
                let (much, k) = (1.527 * high, 0.073_92 / high.max(1e-6).sqrt());
                for one in list.0.iter().filter(|p| p.water) {
                    let at = corner(one);
                    let wave = |v: Vec3, n: Vec3| {
                        if high <= 0.0 {
                            return (v, n);
                        }
                        let (x, z) = (at[0] + v.x as f64 + moved, at[2] + v.z as f64);
                        let ((a, da), (b, db)) = ((x * k).sin_cos(), (z * k).sin_cos());
                        let tilt =
                            vec3((da * b * much * k) as f32, 0.0, (a * db * much * k) as f32);
                        let up = vec3(0.0, (a * b * much) as f32, 0.0);
                        (v + up, (n - tilt * n.y).normalize_or_zero())
                    };
                    let list = triangles(&one.list).into_iter().map(|(p, n, lay, faces)| {
                        let v = [0, 1, 2].map(|i| wave(p[i], n[i]));
                        (v.map(|v| v.0), v.map(|v| v.1), lay, faces)
                    });
                    w.scene.put(list, Vec3::ONE, &at, look, w.eye);
                }
                Ok(())
            },
        );
        // A flat interface: its size, CFrame, facing its back, and picture.
        methods.add_method_mut(
            "board",
            |_, w, (size, at, look): (Vec<f32>, Vec<f64>, Table)| {
                let board = Board {
                    influence: look.get("influence")?,
                    bright: look.get("glow")?,
                    on: look.get::<Option<u32>>("on")?.unwrap_or(u32::MAX),
                };
                // Those further away are drawn first.
                let order: f32 = look.get("far")?;
                let look = w.scene.look(&look)?;
                w.scene.looks[look as usize].board = Some(board);
                let v = |x: f32, y: f32| vec3(x, y, 0.0);
                let to = |x: f32, y: f32| vec3(x + 0.5, 0.5 - y, 0.0);
                let turn = [Vec3::Z; 3];
                let (a, b, c, d) = ((-0.5, 0.5), (-0.5, -0.5), (0.5, -0.5), (0.5, 0.5));
                let list = [[a, b, c], [a, c, d]].map(|t| {
                    (
                        t.map(|p| v(p.0, p.1)),
                        turn,
                        t.map(|p| to(p.0, p.1)),
                        u8::MAX,
                    )
                });
                let size = vec3(size[0], size[1], 1.0);
                w.scene.put(list.into_iter(), size, &at, look, w.eye);
                if let Some(far) = w.scene.far.last_mut() {
                    *far = order;
                }
                Ok(())
            },
        );
        // Beams and particles: four corners for each piece of them, each with its place in the
        // world, its color, how much of it shows, and its place on the picture. Particles
        // have a distance, a softness and the next picture of a flipbook each.
        type Own = Option<Vec<f32>>;
        methods.add_method_mut(
            "flame",
            |_, w, (list, look, own): (Vec<f64>, Table, Own)| {
                let s = &mut w.scene;
                let papers = papers(&look)?;
                let flame = Flame {
                    influence: look.get("influence")?,
                    bright: look.get("glow")?,
                    adds: look.get("adds")?,
                    picture: papers.into_iter().next().map(|p| p.picture),
                    wraps: look.get("wraps")?,
                    soft: 0.0,
                    next: ([0.0; 2], 0.0),
                    star: look.get::<Option<bool>>("star")?.unwrap_or(false),
                };
                let far: Option<f32> = look.get("far")?;
                let mut look = s.look(&look)?;
                s.looks[look as usize].flame = Some(flame.clone());
                s.looks[look as usize].papers.clear();
                s.far.push(far.unwrap_or(0.0));
                let back = s.view.transpose();
                for (i, four) in list.chunks_exact(36).enumerate() {
                    if let Some(own) = own.as_ref().and_then(|o| o.get(i * 5..i * 5 + 5)) {
                        let mut mine = s.looks[look as usize].clone();
                        mine.flame = Some(Flame {
                            soft: own[1],
                            next: ([own[2], own[3]], own[4]),
                            ..flame.clone()
                        });
                        s.looks.push(mine);
                        s.far.push(own[0]);
                        look = s.looks.len() as u32 - 1;
                    }
                    let corner = |i: usize| {
                        let c = &four[i * 9..i * 9 + 9];
                        let off = [0, 1, 2].map(|k| (c[k] - w.eye[k]) as f32);
                        (
                            back * Vec3::from_array(off),
                            vec3(c[3] as f32, c[4] as f32, c[5] as f32),
                            vec3(c[7] as f32, c[8] as f32, c[6] as f32),
                        )
                    };
                    for list in [[0, 1, 2], [0, 2, 3]] {
                        let list = list.map(corner);
                        s.triangles.push(Triangle {
                            at: list.map(|c| c.0),
                            normal: list.map(|c| c.1),
                            look,
                            lay: list.map(|c| c.2),
                            faces: 0,
                        });
                    }
                }
                Ok(())
            },
        );
        // A light: its place, range and color, and what else it has.
        methods.add_method_mut("lamp", |_, w, t: Table| {
            let s = &mut w.scene;
            let back = s.view.transpose();
            let at: Vec<f64> = t.get("at")?;
            let off = vec3(
                (at[0] - w.eye[0]) as f32,
                (at[1] - w.eye[1]) as f32,
                (at[2] - w.eye[2]) as f32,
            );
            let way = |key: &str| -> Result<Option<Vec3>> {
                Ok(match t.get::<Option<Table>>(key)? {
                    Some(_) => Some(back * vector(&t, key)?),
                    None => None,
                })
            };
            let angle: Option<f32> = t.get("angle")?;
            let cone = way("way")?.zip(angle.map(|a| (a / 2.0).to_radians().cos()));
            s.lamps.push(Lamp {
                at: back * off,
                cone,
                sheet: way("right")?.zip(way("up")?),
                range: t.get("range")?,
                color: vector(&t, "color")?,
                shadows: t.get("shadows")?,
                own: t
                    .get::<Option<[u32; 2]>>("own")?
                    .map_or((0, 0), |o| (o[0], o[1])),
            });
            Ok(())
        });
        // A Highlight. The looks that have it name it by its number.
        methods.add_method_mut("mark", |_, w, t: Table| {
            let color = |key: &str, part: &str| -> Result<(Vec3, f32)> {
                Ok((vector(&t, key)?, t.get::<f32>(part)?.clamp(0.0, 1.0)))
            };
            let mark = Mark {
                fill: color("fill", "fillPart")?,
                edge: color("edge", "edgePart")?,
                over: t.get("over")?,
            };
            w.scene.marks.push(mark);
            Ok(w.scene.marks.len())
        });
        // How many looks there are: the next thing added has this one.
        methods.add_method("next", |_, w, ()| Ok(w.scene.looks.len()));
        // Draws a bare scene as a picture, over a color of some opacity. Where that is
        // clear, what hides only a part of it comes out darker, and clearer, than it is.
        methods.add_method_mut("picture", |_, w, (back, part): ([f32; 3], f32)| {
            let (colors, deep) = w.scene.draw();
            let back = if part > 0.0 {
                Vec3::from_array(back) / 255.0
            } else {
                Vec3::ZERO
            };
            let data = colors.iter().zip(&deep).flat_map(|(c, d)| {
                let c = ((*c + back * (1.0 - d.hides)) * 255.0).to_array();
                let [r, g, b] = c.map(|v| v.round().clamp(0.0, 255.0) as u8);
                let all = part + (1.0 - part) * d.hides.powf(1.5);
                [r, g, b, (all * 255.0).round() as u8]
            });
            Ok(Image::new(w.scene.w, w.scene.h, data.collect(), false))
        });
        // Draws all of it under what a canvas holds.
        methods.add_method_mut("draw", |_, w, canvas: mlua::AnyUserData| {
            let s = &mut w.scene;
            if s.light.diffuse > 0.0 || s.light.specular > 0.0 || s.light.indoor != s.light.ambient
            {
                let eye = s.eye;
                s.open = Some(Open::new(&s.solids, &s.shells, eye));
            }
            let mut canvas = canvas.borrow_mut::<crate::painter::Canvas>()?;
            let (mut colors, deep) = w.scene.draw();
            let (wide, high) = (w.scene.w, w.scene.h);
            if let Some(focus) = &w.scene.focus {
                lens::focus(&mut colors, &deep, wide, high, focus);
            }
            lens::glow(&mut colors, wide, high, &w.scene.bloom);
            if let Some(rays) = &w.scene.rays {
                let scale = w.scene.scale as f32;
                lens::rays(&mut colors, &deep, wide, high, scale, rays);
            }
            rows(wide, &mut colors, |_, colors| {
                for c in colors {
                    let v = c.max(Vec3::ZERO).to_array();
                    *c = Vec3::from_array(v.map(|v| shown(&CURVE, v.sqrt() * 255.0) / 255.0));
                }
            });
            lens::blur(&mut colors, wide, high, w.scene.blur);
            if let Some(grade) = &w.scene.grade {
                for c in &mut colors {
                    *c = grade.on(*c);
                }
            }
            if !w.scene.marks.is_empty() {
                w.scene.highlight(&mut colors);
            }
            w.scene.top(&mut colors);
            canvas.cover(colors.iter().map(|c| {
                c.to_array()
                    .map(|v| (v * 255.0).round().clamp(0.0, 255.0) as u8)
            }));
            Ok(())
        });
    }
}

fn ripples(at: usize) -> Image {
    const SIDE: usize = 256;
    const TURN: f32 = std::f32::consts::TAU;
    let waves: Vec<(f32, f32, f32, f32)> = (0..40)
        .map(|i| {
            // Whole waves on the picture, so that it repeats, mostly along one way.
            let long = 2.0 + i as f32 * 0.7;
            let turn = 1.2 + (i as f32 * 2.4).sin() * 0.7;
            let (x, y) = ((long * turn.cos()).round(), (long * turn.sin()).round());
            let start = i as f32 * 1.7 + at as f32 / 25.0 * TURN * (1 + i % 3) as f32;
            (x, y, start, 1.0 / (long + 3.0))
        })
        .collect();
    let all = waves.iter().map(|w| w.3 * w.3 / 2.0).sum::<f32>().sqrt();
    let mut data = Vec::with_capacity(SIDE * SIDE * 4);
    for y in 0..SIDE {
        for x in 0..SIDE {
            let (mut a, mut b) = (0.0, 0.0);
            for (kx, ky, start, much) in &waves {
                let at = (kx * x as f32 + ky * y as f32) / SIDE as f32 * TURN + start;
                a += at.sin() * much / all;
                b += (at + 0.9).sin() * much / all;
            }
            let byte = |v: f32| ((v.clamp(-1.0, 1.0) + 1.0) * 127.5).round() as u8;
            data.extend([0, byte(b * 0.21), 0, byte(a * 0.33)]);
        }
    }
    Image::new(SIDE, SIDE, data, true)
}

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    // The sky that Studio brings, read once. Without Studio, one much like it with no clouds.
    host.set(
        "studioSky",
        lua.create_function(|_, inside: bool| {
            static SKIES: [OnceLock<Arc<Six>>; 2] = [OnceLock::new(), OnceLock::new()];
            let read = || {
                let dir = crate::native::content()?.join("../PlatformContent/pc/textures/sky");
                let name = if inside { "indoor512" } else { "sky512" };
                let sides = ["ft", "bk", "lf", "rt", "up", "dn"].iter().map(|side| {
                    Side::blocks(&std::fs::read(dir.join(format!("{name}_{side}.tex"))).ok()?)
                });
                sides.collect::<Option<Vec<Side>>>()
            };
            let sky = SKIES[inside as usize].get_or_init(|| {
                let dim = |_| Side {
                    w: 1,
                    h: 1,
                    colors: vec![[58.0, 57.0, 55.0]],
                };
                let other = || {
                    if inside {
                        (0..6).map(dim).collect()
                    } else {
                        plain()
                    }
                };
                Arc::new(Six::new(read().unwrap_or_else(other), None))
            });
            Ok(Sky(Heaven::new(sky.clone(), Mat3::IDENTITY)))
        })?,
    )?;
    // A sky with pictures of its own: front, back, left, right, up and down.
    host.set(
        "paintedSky",
        lua.create_function(|_, list: Vec<mlua::UserDataRef<Image>>| {
            if list.len() != 6 {
                return Err(mlua::Error::runtime("A sky has six sides"));
            }
            let sides = list.iter().map(|i| Side::of(i)).collect();
            let lights = list.iter().map(|i| Side::lit(i)).collect();
            let six = Arc::new(Six::new(sides, Some(lights)));
            Ok(Sky(Heaven::new(six, Mat3::IDENTITY)))
        })?,
    )?;
    // The same sky, turned as a CFrame is.
    host.set(
        "turnedSky",
        lua.create_function(|_, (sky, at): (mlua::UserDataRef<Sky>, Vec<f64>)| {
            Ok(Sky(Heaven::new(sky.0.own.clone(), frame(&at).1)))
        })?,
    )?;
    // The ways that water's ripples face, x in its alpha and y in its green: one of Studio's
    // 25 pictures of them, or without Studio one much like them.
    host.set(
        "ripples",
        lua.create_function(|_, i: usize| {
            let read = || {
                let name = format!(
                    "../PlatformContent/pc/textures/water/normal_{:02}.dds",
                    i % 25 + 1
                );
                crate::painter::open(&crate::native::content()?.join(name)).ok()
            };
            Ok(read().unwrap_or_else(|| ripples(i)))
        })?,
    )?;
    // What is mirrored where there is no sky.
    host.set(
        "flatSky",
        lua.create_function(|_, ()| {
            static SKY: OnceLock<Arc<Six>> = OnceLock::new();
            let side = || Side {
                w: 1,
                h: 1,
                colors: vec![[250.0; 3]],
            };
            let sky =
                SKY.get_or_init(|| Arc::new(Six::new((0..6).map(|_| side()).collect(), None)));
            Ok(Sky(Heaven::new(sky.clone(), Mat3::IDENTITY)))
        })?,
    )?;
    host.set(
        "studioMesh",
        lua.create_function(|lua, name: String| {
            meshed(&name)
                .map(|data| lua.create_buffer(data))
                .transpose()
        })?,
    )?;
    // Whether every corner of a mesh is behind every one of its sides.
    host.set(
        "bulges",
        lua.create_function(|_, data: mlua::Buffer| {
            let data = data.to_vec();
            let corners: Vec<Vec3> = data
                .chunks_exact(96)
                .flat_map(|t| t[..36].chunks_exact(12))
                .map(|p| {
                    let at = |k: usize| f32::from_le_bytes([p[k], p[k + 1], p[k + 2], p[k + 3]]);
                    vec3(at(0), at(4), at(8))
                })
                .collect();
            let mut list: Vec<Vec3> = corners.clone();
            let bits = |p: &Vec3| p.to_array().map(f32::to_bits);
            list.sort_unstable_by_key(bits);
            list.dedup();
            // Something that large takes too long to tell.
            if corners.len() * list.len() > 30_000_000 {
                return Ok(false);
            }
            Ok(corners.chunks_exact(3).all(|t| {
                let out = (t[1] - t[0]).cross(t[2] - t[0]).normalize_or_zero();
                let far = out.dot(t[0]) + 2e-3;
                list.iter().all(|p| out.dot(*p) <= far)
            }))
        })?,
    )?;
    host.set(
        "scene",
        lua.create_function(|_, t: Table| {
            let at: Vec<f64> = t.get("camera")?;
            let (eye, view) = frame(&at);
            let (w, h): (usize, usize) = (t.get("w")?, t.get("h")?);
            let fov: f64 = t.get("fov")?;
            let sun: f32 = t.get("brightness")?;
            let mut scene = Scene {
                bare: t.get::<Option<bool>>("bare")?.unwrap_or(false),
                w,
                h,
                scale: h as f64 / 2.0 / (fov.to_radians() / 2.0).tan(),
                view,
                light: Light {
                    ambient: squared(vector(&t, "ambient")?.to_array()),
                    indoor: match t.get::<Option<Table>>("indoor")? {
                        Some(_) => squared(vector(&t, "indoor")?.to_array()),
                        None => squared(vector(&t, "ambient")?.to_array()),
                    },
                    sun: vector(&t, "color")? * sun,
                    toward: view.transpose() * vector(&t, "sun")?,
                    shadows: t.get("shadows")?,
                    exposure: t.get("exposure")?,
                    soft: t.get("soft")?,
                    diffuse: t.get("diffuse")?,
                    specular: t.get("specular")?,
                    low: vector(&t, "low")?,
                    high: vector(&t, "high")?,
                    glow_low: vector(&t, "glowLow")?,
                    glow_high: vector(&t, "glowHigh")?,
                    waves: [Vec3::ZERO; 9],
                    dusk: [Vec3::ZERO; 9],
                    inside: [Vec3::ZERO; 9],
                    bodies: t
                        .get::<Vec<Table>>("bodies")?
                        .iter()
                        .map(|b| {
                            let picture = b.get::<Option<mlua::UserDataRef<Image>>>("picture")?;
                            Ok(Body {
                                at: vector(b, "at")?,
                                half: (b.get::<f32>("size")? / 2.0).to_radians().tan(),
                                picture: picture.map(|p| Side::of(&p)),
                                bright: b.get("bright")?,
                                moon: b.get("moon")?,
                            })
                        })
                        .collect::<Result<_>>()?,
                    stars: t.get("stars")?,
                    night: t.get("night")?,
                    share: t.get("share")?,
                    clock: t.get("clock")?,
                    airy: t.get("airy")?,
                    fog: match t.get::<Option<[f32; 2]>>("fog")? {
                        Some([start, end]) => {
                            Some((start, end, squared(vector(&t, "fogColor")?.to_array())))
                        }
                        None => None,
                    },
                    air: None,
                    clouds: None,
                },
                looks: Vec::new(),
                far: Vec::new(),
                triangles: Vec::new(),
                sky: t
                    .get::<mlua::AnyUserData>("sky")?
                    .borrow::<Sky>()?
                    .0
                    .clone(),
                room: t
                    .get::<mlua::AnyUserData>("room")?
                    .borrow::<Sky>()?
                    .0
                    .clone(),
                eye: vec3(eye[0] as f32, eye[1] as f32, eye[2] as f32),
                solids: Vec::new(),
                shells: Vec::new(),
                open: None,
                lamps: Vec::new(),
                field: Default::default(),
                shade: Default::default(),
                bloom: lens::Bloom {
                    intensity: 1.0,
                    size: 24.0,
                    threshold: 2.0,
                },
                blur: t.get("blur")?,
                grade: None,
                focus: None,
                rays: None,
                marks: Vec::new(),
            };
            if let Some([far, at, around, near]) = t.get::<Option<[f32; 4]>>("focus")? {
                scene.focus = Some(lens::Focus {
                    far,
                    at,
                    around,
                    near,
                });
            }
            if let Some([intensity, spread]) = t.get::<Option<[f32; 2]>>("rays")? {
                scene.rays = Some(lens::Rays {
                    intensity,
                    spread,
                    color: vector(&t, "raysColor")?,
                    toward: scene.view.transpose() * vector(&t, "sunAt")?,
                });
            }
            if let Some([intensity, size, threshold]) = t.get::<Option<[f32; 3]>>("bloom")? {
                scene.bloom = lens::Bloom {
                    intensity,
                    size,
                    threshold,
                };
            }
            if let Some([brightness, contrast, saturation]) = t.get::<Option<[f32; 3]>>("grade")? {
                scene.grade = Some(lens::Grade {
                    brightness,
                    contrast,
                    saturation,
                    tint: vector(&t, "gradeTint")?,
                });
            }
            if let Some(air) = t.get::<Option<Table>>("air")? {
                let density: f32 = air.get("density")?;
                let color = vector(&air, "color")?;
                let plain = scene.sky.mean(|_, c| c);
                let mut air = Air {
                    thick: 0.1 * density.powi(4),
                    offset: air.get("offset")?,
                    haze: plain * vec3(0.967, 1.022, 1.019) * color * color,
                    much: air.get("much")?,
                    hides: air.get("hides")?,
                    shine: air.get("shine")?,
                    near: Vec3::ZERO,
                    glare: scene.light.sun * 0.97 * air.get::<f32>("glare")?,
                    toward: scene.view * scene.light.toward,
                    decay: vector(&air, "decay")?
                        .map(|c| (30.0 * ((-3.8 * c).exp() - (-3.8f32).exp())).max(0.0)),
                };
                let light = &scene.light;
                air.near = scene.sky.mean(|way, c| {
                    c * light.tint(way) * (1.0 - by_height(&air.hides, way.y))
                        + air.haze * by_height(&air.much, way.y)
                });
                scene.light.air = Some(air);
            }
            if let Some(clouds) = t.get::<Option<Table>>("clouds")? {
                scene.light.clouds = Clouds::new(
                    clouds.get("cover")?,
                    clouds.get("density")?,
                    vector(&clouds, "color")?,
                    scene.light.sun,
                    scene.eye,
                    clouds.get("moved")?,
                    scene.light.clock,
                );
                if let Some(clouds) = &scene.light.clouds {
                    scene.light.sun *= clouds.shade(scene.view * scene.light.toward);
                }
            }
            scene.light.waves = scene.sky.light(|way| scene.light.tint(way));
            scene.light.dusk = scene.sky.light(|way| scene.light.tint(way).powf(2.0));
            scene.light.inside = scene.room.light(|_| Vec3::ONE);
            Ok(World { scene, eye })
        })?,
    )
}
