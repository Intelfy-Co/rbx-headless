//! The grass that Terrain.Decoration puts on Grass, by rules measured from Studio's own
//! captures. Studio has one patch of blades, 64 studs a side, that repeats over the world and
//! always lies in the same places. The blades here are others, with the same spread of sizes,
//! leans and places.
use glam::{Vec3, vec2, vec3};
use std::collections::HashMap;
use std::sync::LazyLock;

/// A blade: a flat triangle on its base. Sizes are those of the shortest grass.
struct Blade {
    x: f32,
    z: f32,
    // Half its base, and how far its tip is from the middle of that.
    side: Vec3,
    tip: Vec3,
    // How far from the camera it still shows, as a share, and where its sway begins.
    rank: f32,
    phase: f32,
}

const PATCH: f32 = 64.0;
// Cells of 4 studs, where blades have much the same places in each.
const CELLS: usize = 16;
const EACH: usize = 122;
// How many voxels of a column have their own blades.
const DENSEST: usize = 3;

static BLADES: LazyLock<Vec<Vec<Blade>>> = LazyLock::new(|| {
    let mut seed = 0x9e37_79b9_7f4a_7c15u64;
    let mut any = |low: f32, high: f32| {
        // SplitMix64.
        seed = seed.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut v = seed;
        v = (v ^ (v >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        v = (v ^ (v >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        low + (high - low) * ((v ^ (v >> 31)) >> 40) as f32 / (1u64 << 24) as f32
    };
    let places: Vec<_> = (0..EACH * DENSEST)
        .map(|_| (any(0.0, 4.0), any(0.0, 4.0)))
        .collect();
    let mut cells: Vec<Vec<Blade>> = (0..CELLS * CELLS).map(|_| Vec::new()).collect();
    for cell in 0..CELLS * CELLS {
        for (x, z) in &places {
            let x = (cell % CELLS) as f32 * 4.0 + x + any(-0.4, 0.4);
            let z = (cell / CELLS) as f32 * 4.0 + z + any(-0.4, 0.4);
            let (x, z) = (x.rem_euclid(PATCH), z.rem_euclid(PATCH));
            let (sin, cos) = any(0.0, std::f32::consts::TAU).sin_cos();
            let (lean, up) = any(0.14, 0.70).sin_cos();
            let long = any(0.78, 1.95);
            let at = (z / 4.0) as usize % CELLS * CELLS + (x / 4.0) as usize % CELLS;
            cells[at].push(Blade {
                x,
                z,
                side: vec3(cos, 0.0, sin) * (any(0.10, 0.31) / 2.0),
                tip: vec3(-sin * lean, up, cos * lean) * long,
                rank: any(0.0, DENSEST as f32),
                phase: any(0.0, std::f32::consts::TAU),
            });
        }
    }
    for cell in &mut cells {
        cell.sort_by(|a, b| a.rank.total_cmp(&b.rank));
    }
    cells
});

/// How the grass of a Terrain is now.
pub struct Growth {
    /// Its GrassLength.
    pub length: f32,
    /// The wind over it, in studs a second along X and Z.
    pub wind: [f32; 2],
    /// Seconds, for its sway.
    pub clock: f64,
    /// Which slots of material it grows on: a bit for each.
    pub on: u64,
}

/// How many of the blades show in a chunk whose middle is this far from the camera.
fn shown(far: f32) -> f32 {
    const AT: [(f32, f32); 11] = [
        (0.0, 1.0),
        (20.0, 1.0),
        (44.0, 0.924),
        (80.0, 0.727),
        (104.0, 0.600),
        (128.0, 0.503),
        (154.0, 0.404),
        (178.0, 0.332),
        (228.0, 0.198),
        (278.0, 0.087),
        (326.0, 0.0),
    ];
    let mut last = AT[0];
    for one in AT {
        if far < one.0 {
            return last.1 + (one.1 - last.1) * (far - last.0) / (one.0 - last.0);
        }
        last = one;
    }
    0.0
}

/// A blade as it stands: both ends of its base and its tip, the way it faces and that the
/// ground faces there, and the slot of what it is on.
pub struct Grown {
    pub at: [Vec3; 3],
    pub faces: Vec3,
    pub ground: Vec3,
    pub slot: f32,
}

/// The blades on the triangles of a chunk of terrain, whose corner is a multiple of 64 studs
/// in the world. `far` is how far the middle of the chunk is from the camera.
pub fn grow(list: &[f32], far: f32, how: &Growth) -> Vec<Grown> {
    let mut out = Vec::new();
    let some = shown(far);
    if some <= 0.0 {
        return out;
    }
    // Longer grass is larger and sparser.
    let length = how.length.clamp(0.1, 1.0);
    let size = (1.0 + 2.0 * length) / 1.2;
    let some = some * (-1.2 * (length - 0.1)).exp();
    let wind = vec2(how.wind[0], how.wind[1]);
    let pushed = wind.normalize_or_zero() * (wind.length() * 0.048).min(1.03);
    // Every voxel that the ground passes has its own blades, so a slope has more of them where
    // it passes two of a column.
    let mut levels: HashMap<(i32, i32), u32> = HashMap::new();
    rooted(
        list,
        how.on,
        |_| some,
        |cell, _, root, _, _| {
            let level = ((root.y + 2.0) / 4.0).floor() as i32 + 1;
            *levels.entry(cell).or_default() |= 1 << level.clamp(0, 31);
        },
    );
    let most = |cell| {
        let levels = levels.get(&cell).map_or(1, |l| l.count_ones());
        some * (levels as f32).min(DENSEST as f32)
    };
    rooted(list, how.on, most, |_, blade, root, ground, slot| {
        let mut tip = blade.tip * size;
        let sway = (how.clock * 1.7 + blade.phase as f64).sin() as f32 * 0.08;
        let aside = pushed * (1.0 + sway) + vec2(1.0, 0.6) * sway;
        tip += vec3(aside.x, 0.0, aside.y);
        let side = blade.side * size;
        // The light on it stays as it is without the wind.
        let faces = blade.side.cross(blade.tip);
        let at = [root - side, root + side, root + tip];
        out.push(Grown {
            at,
            faces,
            ground,
            slot,
        });
    });
    out
}

/// Finds where the blades up to some rank in each cell stand on the ground.
fn rooted(
    list: &[f32],
    on: u64,
    most: impl Fn((i32, i32)) -> f32,
    mut found: impl FnMut((i32, i32), &Blade, Vec3, Vec3, f32),
) {
    for t in list.as_chunks::<21>().0 {
        let v = |i: usize| vec3(t[i], t[i + 1], t[i + 2]);
        let slots = [t[6], t[13], t[20]];
        let grows = |slot: f32| on >> (slot as u32).min(63) & 1 == 1;
        if !slots.iter().any(|s| grows(*s)) {
            continue;
        }
        let [a, b, c] = [v(0), v(7), v(14)];
        let up = [v(3), v(10), v(17)];
        if (b - a).cross(c - a).normalize_or_zero().y < STEEP {
            continue;
        }
        let (low, high) = (a.min(b).min(c), a.max(b).max(c));
        let flat = |p: Vec3| vec2(p.x, p.z);
        let (e, f) = (flat(b) - flat(a), flat(c) - flat(a));
        let area = e.perp_dot(f);
        let cells = |low: f32, high: f32| (low / 4.0).floor() as i32..=(high / 4.0).floor() as i32;
        for z in cells(low.z, high.z) {
            for x in cells(low.x, high.x) {
                let turn = |v: i32| v.rem_euclid(CELLS as i32) as usize;
                let past = vec2(
                    x.div_euclid(CELLS as i32) as f32,
                    z.div_euclid(CELLS as i32) as f32,
                ) * PATCH;
                let most = most((x, z));
                for blade in &BLADES[turn(z) * CELLS + turn(x)] {
                    if blade.rank >= most {
                        break;
                    }
                    let r = vec2(blade.x, blade.z) + past - flat(a);
                    let (v, w) = (r.perp_dot(f) / area, e.perp_dot(r) / area);
                    // Edges belong to one of the triangles beside them.
                    if v < 0.0 || w < 0.0 || v + w >= 1.0 {
                        continue;
                    }
                    let near = [1.0 - v - w, v, w];
                    let k = (0..3).fold(0, |k, i| if near[i] > near[k] { i } else { k });
                    if grows(slots[k]) {
                        let root = a + (b - a) * v + (c - a) * w;
                        let up = up[0] * near[0] + up[1] * near[1] + up[2] * near[2];
                        found((x, z), blade, root, up.normalize_or(Vec3::Y), slots[k]);
                    }
                }
            }
        }
    }
}
// How far up a face has to look to have grass.
const STEEP: f32 = 0.66;

/// Which blades near the camera are first in the sun's way, on a grid across its light: how
/// far toward the sun each is. Studio's own shadows of grass fade out with distance.
pub struct Shade {
    up: Vec3,
    across: Vec3,
    toward: Vec3,
    near: Vec<f32>,
}
const SIDE: usize = 1536;
const FINE: f32 = 0.08;

impl Shade {
    pub fn new(toward: Vec3, blades: impl Iterator<Item = [Vec3; 3]>) -> Self {
        let up = toward.any_orthonormal_vector();
        let across = toward.cross(up);
        let mut near = vec![f32::MIN; SIDE * SIDE];
        let half = SIDE as f32 / 2.0;
        for at in blades {
            let [a, b, c] = at.map(|p| vec2(p.dot(up), p.dot(across)) / FINE + half);
            let (low, high) = (a.min(b).min(c), a.max(b).max(c));
            if high.min_element() < 0.0 || low.max_element() >= SIDE as f32 {
                continue;
            }
            let area = (b - a).perp_dot(c - a);
            if area.abs() < 1e-6 {
                continue;
            }
            let deep = at.map(|p| p.dot(toward));
            let ends = |low: f32, high: f32| {
                (low.floor().max(0.0) as usize)..=(high.ceil().min(SIDE as f32 - 1.0) as usize)
            };
            for y in ends(low.y, high.y) {
                for x in ends(low.x, high.x) {
                    let r = vec2(x as f32 + 0.5, y as f32 + 0.5) - a;
                    let v = r.perp_dot(c - a) / area;
                    let w = (b - a).perp_dot(r) / area;
                    if v < 0.0 || w < 0.0 || v + w > 1.0 {
                        continue;
                    }
                    let d = deep[0] * (1.0 - v - w) + deep[1] * v + deep[2] * w;
                    let to = &mut near[y * SIDE + x];
                    *to = to.max(d);
                }
            }
        }
        Shade {
            up,
            across,
            toward,
            near,
        }
    }

    /// How much of the sun blades leave a place, seen from the camera at zero, that lies
    /// this way.
    pub fn left(&self, p: Vec3, side: Vec3, soft: f32, clear: f32) -> f32 {
        const TIMES: usize = 32;
        const FULL: f32 = 35.0;
        const LEAST: f32 = 0.14;
        let fades = FULL / p.length().max(FULL);
        let half = SIDE as f32 / 2.0;
        let middle = vec2(p.dot(self.up), p.dot(self.across));
        let deep = p.dot(self.toward);
        let slope = side.dot(self.toward).max(0.2);
        let tilt = vec2(side.dot(self.up), side.dot(self.across)) / slope;
        let mut hidden = 0;
        for i in 0..TIMES {
            let far = (-2.0 * (1.0 - (i as f32 + 0.5) / TIMES as f32).ln()).sqrt() * soft;
            let (x, y) = (i as f32 * 2.399_963).sin_cos();
            let off = vec2(x, y) * far;
            let at = (middle + off) / FINE + half;
            if at.min_element() < 0.0 || at.max_element() >= SIDE as f32 {
                continue;
            }
            let near = self.near[at.y as usize * SIDE + at.x as usize];
            hidden += (near > deep - off.dot(tilt) + clear) as usize;
        }
        let hidden = hidden as f32 / TIMES as f32;
        1.0 - ((hidden - LEAST) / (1.0 - LEAST)).max(0.0) * fades
    }
}
