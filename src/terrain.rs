//! Smooth terrain: four-stud voxels, the ways Studio's edits change them and the surface
//! Studio draws and collides with, all as measured in Studio on 2026-12-23.
//!
//! The surface runs between the middles of voxels. Where a solid voxel meets an empty
//! one it crosses the line between their middles as far from the solid one as that is
//! full. Every eight voxels around a corner have one vertex, at the mean of the
//! crossings among them, moved by its material; every crossing has a side of four
//! vertices. The surface is a shell: what starts under it does not meet it.

use crate::smoothgrid;
use glam::DVec3 as D;
use lune_roblox::datatypes::types::{CFrame, Vector3};
use mlua::{Buffer, Error, Lua, Result, Table, UserData, UserDataRef as Ref};
use parry3d::{
    bounding_volume::Aabb,
    math::Vector as V,
    shape::{SharedShape, TriMesh, TriMeshFlags, Triangle},
};
use std::{
    cell::RefCell,
    collections::{HashMap, HashSet},
    rc::Rc,
    sync::Arc,
};

type Spot = [i32; 3];
/// The side of a chunk, in voxels.
const SIDE: i32 = 16;
const CELLS: usize = (SIDE * SIDE * SIDE) as usize;
/// The most chunks an edit may reach.
const MOST: i64 = 1 << 21;
const FULL: u16 = 256;
const FAR: i32 = 32000;
const WATER: u8 = 1;

/// A voxel: its solid, by its index in `smoothgrid::MATERIALS` or by slot from 2 on, and
/// how full of that and of water it is, in 256ths.
#[derive(Clone, Copy, Default, PartialEq, Eq)]
struct Cell {
    mat: u8,
    slot: u8,
    solid: u16,
    liquid: u16,
}
impl Cell {
    fn is_empty(self) -> bool {
        self.solid == 0 && self.liquid == 0
    }
    fn tidy(mut self) -> Self {
        if self.solid == 0 || (self.mat == 0 && self.slot == 0) {
            (self.mat, self.slot, self.solid) = (0, 0, 0);
        } else if self.solid >= FULL {
            self.liquid = 0;
        }
        self
    }
    /// What a fill with `mat` leaves here that covers `b` 255ths of the voxel. A solid
    /// takes a voxel that is no fuller than the fill, and Air empties it; else Air
    /// leaves what it does not cover. Water rises, but in full solids.
    fn filled(self, mat: u8, b: u16) -> Self {
        let (k, solid) = (b + 1, self.solid > 0);
        let own = if solid { self.solid } else { self.liquid };
        let mut to = self;
        if mat == WATER {
            // Beside a solid it is a 256th less, unless it fills the voxel.
            let k = if solid && b < 255 { b } else { k };
            if k > self.liquid && self.solid < FULL {
                to.liquid = k;
            }
        } else if mat != 0 {
            if k >= own {
                let liquid = if solid && k < FULL { self.liquid } else { 0 };
                to = Self {
                    mat,
                    slot: 0,
                    solid: k,
                    liquid,
                };
            }
        } else if k >= own {
            to = Self::default();
        } else if own > FULL - b {
            *(if solid { &mut to.solid } else { &mut to.liquid }) = FULL - b;
        }
        to
    }
}

enum Chunk {
    Same(Cell),
    Mixed(Box<[Cell; CELLS]>),
}
fn index(at: Spot) -> usize {
    let [x, y, z] = at.map(|v| v.rem_euclid(SIDE));
    ((x * SIDE + y) * SIDE + z) as usize
}
fn chunk_of(at: Spot) -> Spot {
    at.map(|v| v.div_euclid(SIDE))
}

/// A filled shape, about its middle in its own frame.
struct Fill {
    kind: Kind,
    at: D,
    axes: [D; 3],
    half: D,
}
#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Ball,
    Block,
    Cylinder,
    Wedge,
}
impl Fill {
    fn new(kind: Kind, cf: &CFrame, half: D) -> Self {
        let m = cf.0;
        let axis = |v: glam::Vec4| v.truncate().as_dvec3();
        let mut fill = Self {
            kind,
            at: axis(m.w_axis),
            axes: [axis(m.x_axis), axis(m.y_axis), axis(m.z_axis)],
            half,
        };
        if kind == Kind::Cylinder {
            // Studio puts a cylinder in the middle of the voxels around it.
            let reach = fill.reach();
            let (lo, hi) = (
                ((fill.at - reach) / 4.).floor(),
                ((fill.at + reach) / 4.).ceil(),
            );
            fill.at = (lo + hi) * 2.;
        }
        fill
    }
    /// How far it reaches along each axis of the world.
    fn reach(&self) -> D {
        if self.kind == Kind::Ball {
            return self.half;
        }
        let [x, y, z] = self.axes.map(D::abs);
        if self.kind == Kind::Cylinder {
            let round = (D::ONE - y * y).max(D::ZERO);
            return y * self.half.y
                + D::new(round.x.sqrt(), round.y.sqrt(), round.z.sqrt()) * self.half.x;
        }
        x * self.half.x + y * self.half.y + z * self.half.z
    }
    /// The voxels it can reach.
    fn bounds(&self) -> (Spot, Spot) {
        let reach = self.reach() + D::splat(2.);
        let cell = |v: D| (v / 4.).floor().as_ivec3().to_array();
        (cell(self.at - reach), cell(self.at + reach))
    }
    /// How much of the voxel it covers, in 255ths, if any.
    fn cover(&self, cell: Spot) -> Option<u16> {
        let p = D::from_array(cell.map(|v| f64::from(v) * 4. + 2.)) - self.at;
        let [x, y, z] = self.axes.map(|a| a.dot(p));
        let half = self.half;
        let over = |d: f64, h: f64| ((d + 2.).min(h) - (d - 2.).max(-h)) / 4.;
        let part = match self.kind {
            Kind::Ball => (half.x - p.length()) / 4. + 0.5,
            Kind::Block => over(x, half.x).min(over(y, half.y)).min(over(z, half.z)),
            Kind::Wedge => {
                if over(y, half.y) <= 1e-6 || over(z, half.z) <= 1e-6 {
                    return None;
                }
                let height = (z - 2. + half.z) * half.y / half.z - half.y;
                over(x, half.x).min((height - (y - 2.)) / 4.)
            }
            Kind::Cylinder => {
                if y.abs() > half.y + 1e-4 {
                    return None;
                }
                (half.x - x.hypot(z)) / 4.
            }
        }
        .min(1.);
        let b = match self.kind {
            Kind::Cylinder => (part * 255. + 1e-3).floor(),
            _ => (part * 255.).round(),
        };
        (b > 0.).then_some(b as u16)
    }
}

/// The surface of a chunk.
pub struct Surface {
    pub shape: SharedShape,
    /// The materials of each triangle's corners, by index.
    corners: Vec<[u8; 3]>,
    /// The chunk, for its height.
    at: Spot,
}
impl Surface {
    pub fn mesh(&self) -> &TriMesh {
        self.shape.as_trimesh().expect("a surface is a mesh")
    }
    /// The material of a point on a triangle: that of the corner nearest to it.
    pub fn material(&self, triangle: u32, at: V) -> u8 {
        let t = self.mesh().triangle(triangle);
        let far = [t.a, t.b, t.c].map(|c| c.distance_squared(at));
        let near = (0..3)
            .min_by(|a, b| far[*a].total_cmp(&far[*b]))
            .unwrap_or(0);
        self.corners[triangle as usize][near]
    }
    /// The material a path sees on a triangle: that of its first corner.
    pub fn first(&self, triangle: u32) -> u8 {
        self.corners[triangle as usize][0]
    }
}
thread_local! {
    // The surfaces that the scene holds, by their numbers there.
    static SURFACES: RefCell<HashMap<u32, Arc<Surface>>> = RefCell::default();
}
/// The surface a kind of shape names, as `terrain:` and its number.
pub fn surface(kind: &str) -> Option<Arc<Surface>> {
    let id = kind.strip_prefix("terrain:")?.parse().ok()?;
    SURFACES.with_borrow(|s| s.get(&id).cloned())
}
/// The surface with a number.
pub fn numbered(id: u32) -> Option<Arc<Surface>> {
    SURFACES.with_borrow(|s| s.get(&id).cloned())
}
/// The material index of terrain at a place on its surface.
fn material(id: u32, at: V) -> u8 {
    SURFACES.with_borrow(|s| {
        let Some(s) = s.get(&id) else {
            return 0;
        };
        let mut best = (f32::MAX, 0);
        for i in 0..5 {
            let near = Aabb::from_half_extents(at, V::splat(0.01 * 8f32.powi(i)));
            for t in s.mesh().bvh().intersect_aabb(&near) {
                let far = gap(&s.mesh().triangle(t), at);
                if far < best.0 {
                    best = (far, s.material(t, at));
                }
            }
            if best.0 < f32::MAX {
                break;
            }
        }
        best.1
    })
}
fn gap(t: &Triangle, at: V) -> f32 {
    use parry3d::query::PointQuery;
    t.distance_to_local_point(at, true)
}

/// Where a ray crosses a triangle, as the part of `d` before it. Rays through an edge
/// count, so that none slips between two triangles.
pub fn cross([a, b, c]: [D; 3], p: D, d: D) -> Option<f64> {
    let (ab, ac) = (b - a, c - a);
    let h = d.cross(ac);
    let det = ab.dot(h);
    if det.abs() < 1e-12 {
        return None;
    }
    let s = p - a;
    let u = s.dot(h) / det;
    let q = s.cross(ab);
    let v = d.dot(q) / det;
    const EDGE: f64 = 1e-7;
    (u >= -EDGE && v >= -EDGE && u + v <= 1. + EDGE).then(|| ac.dot(q) / det)
}
fn wide(v: V) -> D {
    D::new(v.x.into(), v.y.into(), v.z.into())
}
/// The triangles in a box, with their numbers and normals.
pub fn within(mesh: &TriMesh, bounds: &Aabb) -> Vec<(u32, Triangle, V)> {
    (mesh.bvh().intersect_aabb(bounds))
        .filter_map(|i| {
            let t = mesh.triangle(i);
            Some((i, t, t.normal()?))
        })
        .collect()
}
/// Where a ray meets the front of a mesh first.
pub fn ray(mesh: &TriMesh, p: V, d: V, limit: f32) -> Option<(f32, V)> {
    let (from, along) = (wide(p), wide(d));
    let end = p + d * limit;
    let bounds = Aabb::new(p.min(end), p.max(end));
    let (centre, half) = (wide(bounds.center()), wide(bounds.half_extents()));
    let line = along.normalize();
    // The box of the ray and the ray itself both have to reach a box.
    let leaves = mesh.bvh().leaves(|node| {
        let b = node.aabb();
        let (c, h) = (
            wide(b.center()) - centre,
            wide(b.half_extents()) + D::splat(1e-3),
        );
        if (c.abs() - h - half).max_element() > 0. {
            return false;
        }
        let away = (wide(b.center()) - from).cross(line).abs();
        let l = line.abs();
        away.x <= h.y * l.z + h.z * l.y
            && away.y <= h.x * l.z + h.z * l.x
            && away.z <= h.x * l.y + h.y * l.x
    });
    let mut best: Option<(f64, V)> = None;
    for i in leaves {
        let t = mesh.triangle(i);
        let Some(n) = t.normal() else { continue };
        if wide(n).dot(along) >= 0. {
            continue;
        }
        if let Some(at) = cross([wide(t.a), wide(t.b), wide(t.c)], from, along)
            && (0. ..=f64::from(limit)).contains(&at)
            && best.is_none_or(|(least, _)| at < least)
        {
            best = Some((at, n));
        }
    }
    best.map(|(t, n)| (t as f32, n))
}

#[derive(Default)]
struct Terrain {
    chunks: HashMap<Spot, Chunk>,
    /// The materials of slots 2 to 63.
    base: Vec<u8>,
    /// Chunks whose surfaces edits changed, and the numbers of those that are made.
    stale: HashSet<Spot>,
    built: HashMap<Spot, Vec<u32>>,
    /// Surfaces made that have no numbers yet.
    fresh: Vec<Arc<Surface>>,
}
/// The voxels around a surface, a few to every side.
struct Near {
    lo: Spot,
    size: Spot,
    cells: Vec<Cell>,
}
impl Near {
    fn at(&self, at: Spot) -> Cell {
        let [x, y, z]: Spot = std::array::from_fn(|i| at[i] - self.lo[i]);
        self.cells[((x * self.size[1] + y) * self.size[2] + z) as usize]
    }
}
impl Terrain {
    fn get(&self, at: Spot) -> Cell {
        match self.chunks.get(&chunk_of(at)) {
            None => Cell::default(),
            Some(Chunk::Same(c)) => *c,
            Some(Chunk::Mixed(cells)) => cells[index(at)],
        }
    }
    fn put(&mut self, at: Spot, to: Cell) {
        let chunk = (self.chunks.entry(chunk_of(at))).or_insert(Chunk::Same(Cell::default()));
        if let Chunk::Same(c) = chunk {
            *chunk = Chunk::Mixed(Box::new([*c; CELLS]));
        }
        if let Chunk::Mixed(cells) = chunk {
            cells[index(at)] = to;
        }
    }
    fn mat(&self, c: Cell) -> u8 {
        match c.slot {
            0 => c.mat,
            slot => self.base.get(usize::from(slot)).copied().unwrap_or(0),
        }
    }
    /// Marks the surfaces that voxels between two corners have a part in.
    fn touch(&mut self, lo: Spot, hi: Spot) {
        let (a, b) = (chunk_of(lo.map(|v| v - 3)), chunk_of(hi.map(|v| v + 3)));
        for x in a[0]..=b[0] {
            for y in a[1]..=b[1] {
                for z in a[2]..=b[2] {
                    self.stale.insert([x, y, z]);
                }
            }
        }
    }
    /// Changes every voxel between two corners, corners included. `whole` says what a
    /// chunk's voxels all turn into alike, when they do.
    fn edit(
        &mut self,
        (lo, hi): (Spot, Spot),
        whole: impl Fn(Spot, Cell) -> Option<Cell>,
        mut each: impl FnMut(Spot, Cell) -> Cell,
    ) -> Result<()> {
        // Terrain ends 32000 voxels from the middle.
        let (lo, hi) = (lo.map(|v| v.max(-FAR)), hi.map(|v| v.min(FAR)));
        if (0..3).any(|i| lo[i] > hi[i]) {
            return Ok(());
        }
        let (a, b) = (chunk_of(lo), chunk_of(hi));
        if (0..3).map(|i| i64::from(b[i] - a[i]) + 1).product::<i64>() > MOST {
            return Err(Error::runtime("The terrain region is too large"));
        }
        self.touch(lo, hi);
        for x in a[0]..=b[0] {
            for y in a[1]..=b[1] {
                for z in a[2]..=b[2] {
                    let key = [x, y, z];
                    let from: Spot = std::array::from_fn(|i| lo[i].max(key[i] * SIDE));
                    let to: Spot = std::array::from_fn(|i| hi[i].min(key[i] * SIDE + SIDE - 1));
                    let all = (0..3).all(|i| to[i] - from[i] == SIDE - 1);
                    let was = match self.chunks.get(&key) {
                        None => Some(Cell::default()),
                        Some(Chunk::Same(c)) => Some(*c),
                        Some(Chunk::Mixed(_)) => None,
                    };
                    if all
                        && let Some(was) = was
                        && let Some(to) = whole(from, was)
                    {
                        match to.is_empty() {
                            true => self.chunks.remove(&key),
                            false => self.chunks.insert(key, Chunk::Same(to)),
                        };
                        continue;
                    }
                    let mut cells = match self.chunks.remove(&key) {
                        Some(Chunk::Mixed(cells)) => cells,
                        _ => Box::new([was.unwrap_or_default(); CELLS]),
                    };
                    for x in from[0]..=to[0] {
                        for y in from[1]..=to[1] {
                            for z in from[2]..=to[2] {
                                let c = &mut cells[index([x, y, z])];
                                *c = each([x, y, z], *c);
                            }
                        }
                    }
                    let first = cells[0];
                    if cells.iter().any(|c| *c != first) {
                        self.chunks.insert(key, Chunk::Mixed(cells));
                    } else if !first.is_empty() {
                        self.chunks.insert(key, Chunk::Same(first));
                    }
                }
            }
        }
        Ok(())
    }
    /// Changes every voxel between two corners alike.
    fn change(&mut self, bounds: (Spot, Spot), to: impl Fn(Cell) -> Cell) -> Result<()> {
        self.edit(bounds, |_, c| Some(to(c)), |_, c| to(c))
    }
    /// Changes the voxels between two corners that hold anything, wherever they are.
    fn sweep(&mut self, (lo, hi): (Spot, Spot), to: impl Fn(Spot, Cell) -> Cell) -> Result<()> {
        for key in self.reached(lo, hi) {
            let from = std::array::from_fn(|i| lo[i].max(key[i] * SIDE));
            let end = std::array::from_fn(|i| hi[i].min(key[i] * SIDE + SIDE - 1));
            self.edit((from, end), |_, _| None, &to)?;
        }
        Ok(())
    }
    /// The chunks that hold anything between two corners, in order.
    fn reached(&self, lo: Spot, hi: Spot) -> Vec<Spot> {
        let (a, b) = (chunk_of(lo), chunk_of(hi));
        let mut keys: Vec<Spot> = (self.chunks.keys())
            .filter(|k| (0..3).all(|i| (a[i]..=b[i]).contains(&k[i])))
            .copied()
            .collect();
        keys.sort_unstable();
        keys
    }
    /// Calls `each` for every voxel between two corners that holds anything.
    fn visit(&self, lo: Spot, hi: Spot, mut each: impl FnMut(Spot, Cell)) {
        for key in self.reached(lo, hi) {
            let from: Spot = std::array::from_fn(|i| lo[i].max(key[i] * SIDE));
            let to: Spot = std::array::from_fn(|i| hi[i].min(key[i] * SIDE + SIDE - 1));
            for x in from[0]..=to[0] {
                for y in from[1]..=to[1] {
                    for z in from[2]..=to[2] {
                        let c = self.get([x, y, z]);
                        if !c.is_empty() {
                            each([x, y, z], c);
                        }
                    }
                }
            }
        }
    }
    fn near(&self, lo: Spot, hi: Spot) -> Near {
        let size: Spot = std::array::from_fn(|i| hi[i] - lo[i] + 1);
        let mut cells = vec![Cell::default(); size.iter().product::<i32>() as usize];
        let (a, b) = (chunk_of(lo), chunk_of(hi));
        for x in a[0]..=b[0] {
            for y in a[1]..=b[1] {
                for z in a[2]..=b[2] {
                    let key = [x, y, z];
                    let Some(chunk) = self.chunks.get(&key) else {
                        continue;
                    };
                    let from: Spot = std::array::from_fn(|i| lo[i].max(key[i] * SIDE));
                    let to: Spot = std::array::from_fn(|i| hi[i].min(key[i] * SIDE + SIDE - 1));
                    for x in from[0]..=to[0] {
                        for y in from[1]..=to[1] {
                            for z in from[2]..=to[2] {
                                let c = match chunk {
                                    Chunk::Same(c) => *c,
                                    Chunk::Mixed(cells) => cells[index([x, y, z])],
                                };
                                let c = match c.slot {
                                    0 => c,
                                    _ => Cell {
                                        mat: self.mat(c),
                                        slot: 0,
                                        ..c
                                    },
                                };
                                let at = ((x - lo[0]) * size[1] + y - lo[1]) * size[2] + z - lo[2];
                                cells[at as usize] = c;
                            }
                        }
                    }
                }
            }
        }
        Near { lo, size, cells }
    }
    /// Whether every voxel in and around a chunk is the same.
    fn plain(&self, key: Spot) -> bool {
        let one = |k: Spot| match self.chunks.get(&k) {
            None => Some(Cell::default()),
            Some(Chunk::Same(c)) => Some(*c),
            Some(Chunk::Mixed(_)) => None,
        };
        let Some(first) = one(key) else { return false };
        (0..27).all(|i| {
            one([
                key[0] + i % 3 - 1,
                key[1] + i / 3 % 3 - 1,
                key[2] + i / 9 - 1,
            ]) == Some(first)
        })
    }
    /// The solid surface and the water's of a chunk.
    fn surfaces(&self, key: Spot) -> [Option<Surface>; 2] {
        if self.plain(key) {
            return [None, None];
        }
        let lo = key.map(|v| v * SIDE);
        let hi = lo.map(|v| v + SIDE - 1);
        let near = self.near(lo.map(|v| v - 2), hi.map(|v| v + 3));
        // Studio makes the water in blocks of eight voxels a side, but none in one that has
        // no voxel of water alone in it or within two of it.
        const BLOCK: i32 = 8;
        let wet: Vec<bool> = (0..8)
            .map(|i| {
                let from: Spot = std::array::from_fn(|a| lo[a] + (i >> a & 1) * BLOCK - 2);
                let reach = BLOCK + 4;
                (0..reach * reach * reach).any(|i| {
                    let o = [i / reach / reach, i / reach % reach, i % reach];
                    let c = near.at(std::array::from_fn(|a| from[a] + o[a]));
                    c.liquid > 0 && c.solid == 0
                })
            })
            .collect();
        let block = |at: Spot| {
            let far = |a: usize| usize::from(at[a] - lo[a] >= BLOCK);
            wet[far(0) + 2 * far(1) + 4 * far(2)]
        };
        let fields = [
            Some(solids(&near)),
            wet.contains(&true).then(|| wets(&near)),
        ];
        let mut water = false;
        fields.map(|field| {
            let of = std::mem::replace(&mut water, true);
            let (points, faces, corners) = mesh(&field?, lo, hi, |at| !of || block(at));
            if faces.is_empty() {
                return None;
            }
            let points = points
                .iter()
                .map(|p| V::new(p.x as f32, p.y as f32, p.z as f32));
            let mesh =
                TriMesh::with_flags(points.collect(), faces, TriMeshFlags::FIX_INTERNAL_EDGES);
            Some(Surface {
                shape: SharedShape::new(mesh.ok()?),
                corners,
                at: key,
            })
        })
    }
    /// Makes the surfaces that edits changed near a line and gives back the numbers of
    /// those they replace.
    fn build(&mut self, a: V, b: V, pad: f32) -> Vec<u32> {
        let size = (SIDE * 4) as f32;
        let wide = V::splat(pad + 4.);
        let lo = (a.min(b) - wide) / size;
        let hi = (a.max(b) + wide) / size;
        let half = V::splat(size / 2.) + wide;
        let hits = |k: &Spot| {
            let k = V::new(k[0] as f32, k[1] as f32, k[2] as f32);
            if (k - hi).max_element() > 0. || (lo - k - V::ONE).max_element() > 0. {
                return false;
            }
            // Where the line is in the box along each axis.
            let (p, d) = (a - (k + V::splat(0.5)) * size, b - a);
            let (mut enter, mut leave) = (0f32, 1f32);
            for i in 0..3 {
                if d[i].abs() > 1e-6 {
                    let (s, t) = ((-half[i] - p[i]) / d[i], (half[i] - p[i]) / d[i]);
                    enter = enter.max(s.min(t));
                    leave = leave.min(s.max(t));
                }
            }
            enter <= leave + 1e-3
        };
        let cell = |v: V| -> Option<Spot> {
            let v = v.floor();
            (v.abs().max_element() < 1e8).then_some([v.x as i32, v.y as i32, v.z as i32])
        };
        let count = cell(lo).zip(cell(hi)).map(|(a, b)| {
            let count = (0..3).map(|i| i64::from(b[i] - a[i]) + 1).product::<i64>();
            (a, b, count)
        });
        let mut keys: Vec<Spot> = match count {
            Some((a, b, count)) if count < self.stale.len() as i64 => {
                let mut keys = vec![];
                for x in a[0]..=b[0] {
                    for y in a[1]..=b[1] {
                        keys.extend((a[2]..=b[2]).map(|z| [x, y, z]));
                    }
                }
                keys.retain(|k| self.stale.contains(k) && hits(k));
                keys
            }
            _ => self.stale.iter().filter(|k| hits(k)).copied().collect(),
        };
        keys.sort_unstable();
        let mut gone = vec![];
        for key in keys {
            self.stale.remove(&key);
            gone.extend(self.built.remove(&key).unwrap_or_default());
            let made = self.surfaces(key);
            self.fresh.extend(made.into_iter().flatten().map(Arc::new));
        }
        gone
    }
    /// Whether a point is under the solid surface: a line to the middle of its voxel
    /// crosses the surface once if just one of them is.
    fn inside(&self, at: D) -> bool {
        let cell = (at / 4.).floor().as_ivec3().to_array();
        let near = self.near(cell.map(|v| v - 4), cell.map(|v| v + 5));
        let field = solids(&near);
        let solid = near.at(cell).solid > 0;
        let (points, faces, _) = mesh(&field, cell.map(|v| v - 2), cell.map(|v| v + 1), |_| true);
        let middle = D::from_array(cell.map(|v| f64::from(v) * 4. + 2.));
        // Off the diagonals that many edges lie on.
        let from = middle + D::new(1.3e-4, 2.7e-4, -3.1e-4);
        let crossed = (faces.iter())
            .filter(|f| {
                let t = f.map(|i| points[i as usize]);
                cross(t, from, at - from).is_some_and(|t| (0. ..=1.).contains(&t))
            })
            .count();
        solid != (crossed % 2 == 1)
    }
    /// How full of water a voxel counts as, from 0 to 1.
    fn wet(&self, at: Spot) -> f64 {
        let near = self.near(at.map(|v| v - 1), at.map(|v| v + 1));
        f64::from(wetness(&near, at)) / f64::from(FULL)
    }
    /// How high the water over a voxel reaches, when it has any.
    fn level(&self, mut at: Spot) -> Option<f64> {
        let mut part = self.wet(at);
        if part <= 0. {
            return None;
        }
        loop {
            let above = [at[0], at[1] + 1, at[2]];
            let next = self.wet(above);
            if next <= 0. {
                return Some(4. * (f64::from(at[1]) + part));
            }
            (at, part) = (above, next);
        }
    }
}
/// A place in the world: a middle and three axes.
struct Place {
    at: D,
    axes: [D; 3],
}
fn place(cf: &CFrame, moved: Option<D>) -> Place {
    let axis = |v: glam::Vec4| v.truncate().as_dvec3();
    Place {
        at: axis(cf.0.w_axis) + moved.unwrap_or(D::ZERO),
        axes: [axis(cf.0.x_axis), axis(cf.0.y_axis), axis(cf.0.z_axis)],
    }
}
impl Terrain {
    /// The top of the highest water that a box reaches.
    fn over(&self, place: &Place, size: D) -> Option<f64> {
        let reach = (0..3).fold(D::ZERO, |sum, i| sum + place.axes[i].abs() * size[i] / 2.);
        let cell = |v: D| (v / 4.).floor().as_ivec3().to_array();
        let (lo, hi) = (cell(place.at - reach), cell(place.at + reach));
        let upright = place.axes.iter().all(|a| a.abs().max_element() > 1. - 1e-9);
        let mut top: Option<f64> = None;
        for x in lo[0]..=hi[0] {
            for z in lo[2]..=hi[2] {
                for y in (lo[1]..=hi[1]).rev() {
                    let part = self.wet([x, y, z]);
                    if part <= 0. || 4. * (f64::from(y) + part) < place.at.y - reach.y {
                        continue;
                    }
                    let half = D::new(2., 2. * part, 2.);
                    let middle = D::new(x.into(), y.into(), z.into()) * 4. + half;
                    if upright || meet(place, size / 2., middle, half) {
                        let here = self.level([x, y, z]);
                        top = if here > top { here } else { top };
                        break;
                    }
                }
            }
        }
        top
    }
}
/// Whether a turned box and an upright one meet.
fn meet(place: &Place, half: D, middle: D, other: D) -> bool {
    let apart = middle - place.at;
    let clear = |axis: D| {
        let reach = (0..3).map(|i| place.axes[i].dot(axis).abs() * half[i]);
        apart.dot(axis).abs() > reach.sum::<f64>() + other.dot(axis.abs()) + 1e-9
    };
    !(D::AXES.into_iter().chain(place.axes).any(clear)
        || (D::AXES.iter()).any(|a| place.axes.iter().any(|b| clear(a.cross(*b)))))
}

/// Terrain water holding up and slowing bodies, as Studio 0.751 playtests showed on
/// 2026-12-22 and 2026-12-23. The first frame of 190 still parts of every shape, at all
/// heights and several angles, comes out within 0.03 studs a second.
///
/// A part counts as eight blocks, the eighths of its box, each with its share of the
/// part's volume. The share of a block under water is how far the surface is up between
/// its lowest and its highest corner. Water has a density of 1 and lifts each block at its
/// middle by the weight it displaces, so a wedge under water turns over as it rises.
///
/// Drag along each of the part's axes is 11.4 times the area it shows that way times the
/// part's speed along it, shared among the four blocks that go ahead by their volume and
/// how far they are under. A box that rises out of the water so stops dragging once its
/// upper half is out. It acts at the blocks' middles by the speed of the part's own
/// middle, so water does not slow a part's spin. A ball counts as one piece, and a ball or
/// a cylinder drags at its middle by its whole share.
const DRAG: f64 = 11.4;
struct Wet {
    share: f64,
    middle: D,
    drag: D,
    ends: [D; 3],
}
/// The shares of volume in the eighths of a shape by the signs of x, y and z, with z
/// changing first, and the share of its box's area that it shows along each axis.
const EIGHTHS: [([f64; 8], D); 5] = {
    const E: f64 = 1. / 8.;
    const S: f64 = 3. / 16.;
    const ROUND: f64 = std::f64::consts::FRAC_PI_4;
    [
        ([E; 8], D::ONE),
        ([E; 8], D::new(ROUND, ROUND, ROUND)),
        ([E; 8], D::new(ROUND, 1., 1.)),
        // A wedge is full at its back and slopes to nothing at its lower front edge.
        ([E, 2. * E, 0., E, E, 2. * E, 0., E], D::new(0.5, 1., 1.)),
        // A corner wedge's tip is over its right front corner.
        ([S, E, 0., 0., 3. * E, S, E, 0.], D::new(0.5, 1., 0.5)),
    ]
};
const BALL: usize = 1;
const CYLINDER: usize = 2;
/// How much of a quarter disc lies within that share of its radius from its flat side.
fn quarter(up: f64) -> f64 {
    std::f64::consts::FRAC_2_PI * (up.asin() + up * (1. - up * up).sqrt())
}
fn soaked(place: &Place, mut size: D, kind: usize, level: f64, v: D) -> Option<Wet> {
    let (shares, area) = &EIGHTHS[kind];
    if kind == BALL {
        let width = size.min_element();
        let up = ((level - place.at.y) / width + 0.5).clamp(0., 1.);
        let share = up * up * (3. - 2. * up);
        return (share > 0.).then(|| Wet {
            share,
            middle: place.at,
            drag: *area * (width * width * DRAG * share),
            ends: [place.at; 3],
        });
    }
    let round = kind == CYLINDER;
    if round {
        size = D::new(size.x, size.y.min(size.z), size.y.min(size.z));
    }
    let arms = [0, 1, 2].map(|i| place.axes[i] * (size[i] / 4.));
    let reach: f64 = arms.iter().map(|a| a.y.abs()).sum::<f64>();
    let stands = place.axes[0].y.abs();
    let ahead = place.axes.map(|a| a.dot(v) >= 0.);
    let (mut share, mut middle) = (0., D::ZERO);
    let (mut leads, mut ends) = ([0.; 3], [D::ZERO; 3]);
    for (i, own) in shares.iter().enumerate() {
        let side = [i & 4 != 0, i & 2 != 0, i & 1 != 0];
        let [a, b, c] = [0, 1, 2].map(|k| if side[k] { arms[k] } else { -arms[k] });
        let center = a + b + c;
        let mut up = ((level - place.at.y - center.y) / (2. * reach) + 0.5).clamp(0., 1.);
        if up <= 0. || *own <= 0. {
            continue;
        }
        if round && up < 1. {
            // One that lies flat counts as the disc it is, one that stands as a box.
            let lies = if (b + c).y > 0. {
                quarter(up)
            } else {
                1. - quarter(1. - up)
            };
            up = lies + (up - lies) * stands;
        }
        let part = up * own;
        share += part;
        middle += part * if round { a + (b + c) * stands } else { center };
        for k in 0..3 {
            if side[k] == ahead[k] {
                leads[k] += part;
                ends[k] += part * center;
            }
        }
    }
    if share <= 0. {
        return None;
    }
    let sides = D::new(size.y * size.z, size.x * size.z, size.x * size.y) * *area * DRAG;
    let whole = |k: usize| if round { share } else { 2. * leads[k] };
    Some(Wet {
        share: if share > 1. - 1e-9 { 1. } else { share },
        middle: place.at + middle / share,
        drag: sides * D::from([0, 1, 2].map(whole)),
        ends: [0, 1, 2].map(|k| {
            let off = if round || leads[k] <= 0. {
                D::ZERO
            } else {
                ends[k] / leads[k]
            };
            place.at + off
        }),
    })
}
/// How full of water a voxel counts as for the water's surface. One with any solid does
/// not go by its own water: it is full under water, and else as full as the wettest of
/// the eight beside it.
fn wetness(near: &Near, at: Spot) -> u16 {
    let own = near.at(at);
    if own.solid == 0 {
        return own.liquid;
    }
    let [x, y, z] = at;
    if near.at([x, y + 1, z]).liquid > 0 {
        return FULL;
    }
    (0..9)
        .filter(|i| *i != 4)
        .map(|i| near.at([x + i % 3 - 1, y, z + i / 3 - 1]).liquid)
        .max()
        .unwrap_or(0)
}
/// How full voxels are, with their materials.
struct Field {
    lo: Spot,
    size: Spot,
    cells: Vec<(u16, u8)>,
}
impl Field {
    fn at(&self, at: Spot) -> (u16, u8) {
        let [x, y, z]: Spot = std::array::from_fn(|i| at[i] - self.lo[i]);
        self.cells[((x * self.size[1] + y) * self.size[2] + z) as usize]
    }
}
fn solids(near: &Near) -> Field {
    Field {
        lo: near.lo,
        size: near.size,
        cells: near.cells.iter().map(|c| (c.solid, c.mat)).collect(),
    }
}
fn wets(near: &Near) -> Field {
    // The outermost voxels have no neighbours to go by.
    let (lo, size) = (near.lo.map(|v| v + 1), near.size.map(|v| v - 2));
    let mut cells = Vec::with_capacity(size.iter().product::<i32>() as usize);
    for x in lo[0]..lo[0] + size[0] {
        for y in lo[1]..lo[1] + size[1] {
            for z in lo[2]..lo[2] + size[2] {
                cells.push((wetness(near, [x, y, z]), WATER));
            }
        }
    }
    Field { lo, size, cells }
}

/// The corners of a cell between eight voxels in the order that decides its material.
const ORDER: [Spot; 8] = [
    [0, 0, 0],
    [1, 0, 0],
    [1, 1, 0],
    [0, 1, 0],
    [0, 0, 1],
    [1, 0, 1],
    [1, 1, 1],
    [0, 1, 1],
];
/// The material of a vertex: the solid voxels around it meet in pairs, round by round. Two
/// of one material add up; else the fuller goes on, and of two alike the lower material.
fn blend(field: &Field, c: Spot) -> u8 {
    let mut left = [(0u32, 0u8); 8];
    let mut n = 0;
    for o in ORDER {
        let (part, mat) = field.at([c[0] + o[0], c[1] + o[1], c[2] + o[2]]);
        if part > 0 {
            left[n] = (part.into(), mat);
            n += 1;
        }
    }
    while n > 1 {
        for i in 0..n.div_ceil(2) {
            left[i] = match (left[2 * i], left.get(2 * i + 1).filter(|_| 2 * i + 1 < n)) {
                (a, None) => a,
                (a, Some(b)) if a.1 == b.1 => (a.0 + b.0, a.1),
                (a, Some(b)) if a.0 > b.0 || (a.0 == b.0 && a.1 < b.1) => a,
                (_, Some(b)) => *b,
            };
        }
        n = n.div_ceil(2);
    }
    left[0].1
}
/// Three numbers from 0 to 1 for a cell, the same in every place.
fn noise(c: Spot) -> D {
    let mut h = 0u32;
    for v in c {
        h ^= (v as u32)
            .wrapping_add(0x9e37_79b9)
            .wrapping_add(h << 6)
            .wrapping_add(h >> 2);
    }
    h = h.wrapping_add(!(h << 15));
    h ^= h >> 10;
    h = h.wrapping_add(h << 3);
    h ^= h >> 6;
    h = h.wrapping_add(!(h << 11));
    h ^= h >> 16;
    let byte = |i: u32| f64::from(h >> (8 * i) & 255) / 255.;
    D::new(byte(0), byte(1), byte(2))
}
/// Where a vertex goes for its material, within its cell from 0 to 1.
fn shaped(r: D, mat: u8, c: Spot) -> D {
    let shifted = |by: f64| (r + (noise(c) * 2. - D::ONE) * by).clamp(D::ZERO, D::ONE);
    // To whole steps from the middle, halves going outwards.
    let stepped = |step: f64, most: f64| {
        let to = |v: f64| {
            let n = (v - 0.5) / step;
            let whole = (n.abs() + 0.5 + 1e-9).floor().min(most);
            0.5 + step * whole.copysign(n)
        };
        D::new(to(r.x), to(r.y), to(r.z))
    };
    match smoothgrid::MATERIALS[usize::from(mat)] {
        "Rock" => shifted(0.3),
        "Basalt" => shifted(0.2),
        "Ice" => shifted(0.15),
        "Slate" | "CrackedLava" => shifted(0.1),
        "WoodPlanks" | "Brick" => D::splat(0.5),
        "Concrete" => stepped(0.5, 1.),
        "Pavement" => stepped(0.25, 2.),
        "Cobblestone" => stepped(0.15, 3.),
        "Water" => r - D::Y * 0.5,
        _ => r,
    }
}
fn vertex(field: &Field, c: Spot) -> (D, u8) {
    let (mut sum, mut n) = (D::ZERO, 0.);
    for axis in 0..3 {
        let (u, v) = ((axis + 1) % 3, (axis + 2) % 3);
        for i in 0..4 {
            let mut o = [0; 3];
            (o[u], o[v]) = (i & 1, i >> 1);
            let a: Spot = std::array::from_fn(|k| c[k] + o[k]);
            let mut b = a;
            b[axis] += 1;
            let (a, b) = (field.at(a).0, field.at(b).0);
            if (a > 0) == (b > 0) {
                continue;
            }
            let mut p = o.map(f64::from);
            p[axis] = match a > 0 {
                true => f64::from(a) / f64::from(FULL),
                false => 1. - f64::from(b) / f64::from(FULL),
            };
            sum += D::from_array(p);
            n += 1.;
        }
    }
    let mat = blend(field, c);
    let r = shaped(sum / n, mat, c);
    (
        (D::from_array(c.map(f64::from)) + r) * 4. + D::splat(2.),
        mat,
    )
}
type Mesh = (Vec<D>, Vec<[u32; 3]>, Vec<[u8; 3]>);
/// The sides between voxels, for those whose lower voxel is between two corners.
fn mesh(field: &Field, lo: Spot, hi: Spot, shown: impl Fn(Spot) -> bool) -> Mesh {
    let (mut points, mut mats) = (vec![], vec![]);
    let (mut faces, mut corners) = (vec![], vec![]);
    let mut known: HashMap<Spot, u32> = HashMap::new();
    for x in lo[0]..=hi[0] {
        for y in lo[1]..=hi[1] {
            for z in lo[2]..=hi[2] {
                let at = [x, y, z];
                if !shown(at) {
                    continue;
                }
                let full = field.at(at).0 > 0;
                for axis in 0..3 {
                    let mut next = at;
                    next[axis] += 1;
                    if full == (field.at(next).0 > 0) {
                        continue;
                    }
                    let (u, v) = ((axis + 1) % 3, (axis + 2) % 3);
                    let p = [(-1, -1), (0, -1), (0, 0), (-1, 0)].map(|(i, j)| {
                        let mut c = at;
                        c[u] += i;
                        c[v] += j;
                        *known.entry(c).or_insert_with(|| {
                            let (at, mat) = vertex(field, c);
                            points.push(at);
                            mats.push(mat);
                            points.len() as u32 - 1
                        })
                    });
                    let m = p.map(|i| mats[i as usize]);
                    // It is cut from the second corner to the fourth where those are of
                    // one material that another shares, and else the other way. The first
                    // corner of each half is the one a path measures and names it by.
                    let cut = usize::from(m[1] == m[3] && (m[0] == m[1] || m[2] == m[1]));
                    let halves = match (full, cut, axis) {
                        (true, 0, 1) | (true, 1, _) => [[1, 2, 0], [0, 2, 3]],
                        (true, ..) => [[2, 0, 1], [3, 0, 2]],
                        (false, 0, _) => [[0, 2, 1], [3, 2, 0]],
                        (false, ..) => [[1, 0, 2], [2, 0, 3]],
                    };
                    for t in halves.map(|t| t.map(|i| (i + cut) % 4)) {
                        faces.push(t.map(|i: usize| p[i]));
                        corners.push(t.map(|i| m[i]));
                    }
                }
            }
        }
    }
    (points, faces, corners)
}

/// The voxels that `CopyRegion` keeps, from its lower corner.
struct Copied(Vec<(Spot, Cell)>);
impl UserData for Copied {}

fn spot(v: &Vector3) -> Spot {
    v.0.floor().as_ivec3().to_array()
}
fn vec(v: &Vector3) -> V {
    V::from_array(v.0.to_array())
}
/// The voxels of a box, by its lower corner and size.
fn range(lo: &Vector3, size: &Vector3) -> (Spot, Spot) {
    let (lo, size) = (spot(lo), spot(size));
    (lo, std::array::from_fn(|i| lo[i] + size[i] - 1))
}
const BYTES: usize = 6;

pub fn bind(lua: &Lua, host: &Table) -> Result<()> {
    let own = Rc::new(RefCell::new(Terrain {
        base: vec![0; 64],
        ..Terrain::default()
    }));
    let t = lua.create_table()?;
    t.set(
        "materials",
        lua.create_sequence_from(smoothgrid::MATERIALS)?,
    )?;
    // read gives the voxels of a box, six bytes each: the material, the slot, and how
    // full of solid and of water it is, in 256ths. write takes the same.
    let own_ = own.clone();
    t.set(
        "read",
        lua.create_function(move |lua, (lo, size): (Ref<Vector3>, Ref<Vector3>)| {
            let own = own_.borrow();
            let (lo, hi) = range(&lo, &size);
            let near = own.near(lo, hi);
            let mut out = Vec::with_capacity(near.cells.len() * BYTES);
            // A slot's material goes with the slot.
            for x in lo[0]..=hi[0] {
                for y in lo[1]..=hi[1] {
                    for z in lo[2]..=hi[2] {
                        let c = near.at([x, y, z]);
                        out.extend([c.mat, own.get([x, y, z]).slot]);
                        out.extend(c.solid.to_le_bytes());
                        out.extend(c.liquid.to_le_bytes());
                    }
                }
            }
            lua.create_buffer(out)
        })?,
    )?;
    let own_ = own.clone();
    t.set(
        "write",
        lua.create_function(
            move |_, (lo, size, data): (Ref<Vector3>, Ref<Vector3>, Buffer)| {
                let bounds = range(&lo, &size);
                let data = data.to_vec();
                let mut cells = data.as_chunks::<BYTES>().0.iter().map(|b| Cell {
                    mat: b[0],
                    slot: b[1],
                    solid: u16::from_le_bytes([b[2], b[3]]),
                    liquid: u16::from_le_bytes([b[4], b[5]]),
                });
                let n: Spot = std::array::from_fn(|i| bounds.1[i] - bounds.0[i] + 1);
                let cells: Vec<Cell> = cells.by_ref().map(Cell::tidy).collect();
                own_.borrow_mut().edit(
                    bounds,
                    |_, _| None,
                    |at, was| {
                        let [x, y, z]: Spot = std::array::from_fn(|i| at[i] - bounds.0[i]);
                        let i = (x * n[1] + y) * n[2] + z;
                        cells.get(i as usize).copied().unwrap_or(was)
                    },
                )
            },
        )?,
    )?;
    let own_ = own.clone();
    t.set(
        "fillRegion",
        lua.create_function(
            move |_, (lo, size, mat): (Ref<Vector3>, Ref<Vector3>, u8)| {
                let solid = Cell {
                    mat,
                    slot: 0,
                    solid: FULL,
                    liquid: 0,
                };
                let to = match mat {
                    0 => Cell::default(),
                    WATER => Cell {
                        liquid: FULL,
                        ..Cell::default()
                    },
                    _ => solid,
                };
                own_.borrow_mut().change(range(&lo, &size), |_| to)
            },
        )?,
    )?;
    let own_ = own.clone();
    t.set(
        "fill",
        lua.create_function(
            move |_, (kind, cf, size, mat): (String, Ref<CFrame>, Ref<Vector3>, u8)| {
                let kind = match kind.as_str() {
                    "Ball" => Kind::Ball,
                    "Cylinder" => Kind::Cylinder,
                    "Wedge" => Kind::Wedge,
                    _ => Kind::Block,
                };
                let half = size.0.as_dvec3() / 2.;
                if !cf.0.is_finite() || !half.is_finite() {
                    return Ok(());
                }
                let fill = Fill::new(kind, &cf, half);
                // The shapes are convex, so one that covers a chunk's corners whole
                // covers all of it.
                own_.borrow_mut().edit(
                    fill.bounds(),
                    |at, was| {
                        let far = SIDE - 1;
                        (0..8)
                            .all(|i| {
                                let to = [i & 1, i >> 1 & 1, i >> 2].map(|v| v * far);
                                let corner = std::array::from_fn(|i| at[i] + to[i]);
                                fill.cover(corner) == Some(255)
                            })
                            .then(|| was.filled(mat, 255))
                    },
                    |at, was| match fill.cover(at) {
                        Some(b) => was.filled(mat, b),
                        None => was,
                    },
                )
            },
        )?,
    )?;
    // Water that turns into a solid does so only where it is alone, and a solid that
    // turns into water takes the place of what is there.
    let own_ = own.clone();
    t.set(
        "replace",
        lua.create_function(
            move |_, (lo, size, from, to): (Ref<Vector3>, Ref<Vector3>, u8, u8)| {
                let mut own = own_.borrow_mut();
                let base = own.base.clone();
                let whole = |c: Cell| match c.slot {
                    0 => c.mat,
                    slot => base[usize::from(slot)],
                };
                let bounds = range(&lo, &size);
                own.sweep(bounds, |_, mut c| {
                    if from == to {
                        return c;
                    }
                    if from == WATER {
                        if c.liquid > 0 && to == 0 {
                            c.liquid = 0;
                        } else if c.liquid > 0 && c.solid == 0 {
                            c = Cell {
                                mat: to,
                                slot: 0,
                                solid: c.liquid,
                                liquid: 0,
                            };
                        }
                    } else if c.solid > 0 && whole(c) == from {
                        if to == WATER {
                            c = Cell {
                                liquid: c.solid,
                                ..Cell::default()
                            };
                        } else {
                            (c.mat, c.slot) = (to, 0);
                        }
                    }
                    c.tidy()
                })
            },
        )?,
    )?;
    // A crater takes the solids whose middles are within reach and leaves the water.
    let own_ = own.clone();
    t.set(
        "crater",
        lua.create_function(move |_, (at, r): (Ref<Vector3>, f64)| {
            let at = at.0.as_dvec3();
            let cell = |v: D| (v / 4.).floor().as_ivec3().to_array();
            let bounds = (cell(at - D::splat(r)), cell(at + D::splat(r)));
            own_.borrow_mut().sweep(bounds, |c, was| {
                let middle = D::from_array(c.map(|v| f64::from(v) * 4. + 2.));
                match middle.distance(at) <= r {
                    true => Cell {
                        liquid: was.liquid,
                        ..Cell::default()
                    },
                    false => was,
                }
            })
        })?,
    )?;
    let own_ = own.clone();
    t.set(
        "clear",
        lua.create_function(move |_, ()| {
            // The bodies go with the voxels.
            let mut own = own_.borrow_mut();
            let base = std::mem::take(&mut own.base);
            *own = Terrain {
                base,
                ..Terrain::default()
            };
            Ok(())
        })?,
    )?;
    let own_ = own.clone();
    t.set(
        "count",
        lua.create_function(move |_, ()| {
            let count = |c: &Chunk| match c {
                Chunk::Same(_) => CELLS,
                Chunk::Mixed(cells) => cells.iter().filter(|c| !c.is_empty()).count(),
            };
            Ok(own_.borrow().chunks.values().map(count).sum::<usize>())
        })?,
    )?;
    // slot(i, material) sets what a slot's voxels are made of.
    let own_ = own.clone();
    t.set(
        "slot",
        lua.create_function(move |_, (slot, mat): (usize, u8)| {
            let mut own = own_.borrow_mut();
            if own.base[slot] != mat {
                own.base[slot] = mat;
                let keys: Vec<Spot> = own.chunks.keys().copied().collect();
                own.stale.extend(keys);
            }
            Ok(())
        })?,
    )?;
    let own_ = own.clone();
    t.set(
        "copy",
        lua.create_function(move |_, (lo, hi): (Ref<Vector3>, Ref<Vector3>)| {
            let (lo, hi) = (spot(&lo), spot(&hi));
            let mut cells = vec![];
            own_.borrow().visit(lo, hi, |at, c| {
                cells.push((std::array::from_fn(|i| at[i] - lo[i]), c));
            });
            Ok(Copied(cells))
        })?,
    )?;
    // paste(copied, corner, size) sets the copied voxels, and empties the others in the
    // box if it has a size.
    let own_ = own.clone();
    t.set(
        "paste",
        lua.create_function(
            move |_, (copied, lo, size): (Ref<Copied>, Ref<Vector3>, Option<Ref<Vector3>>)| {
                let mut own = own_.borrow_mut();
                if let Some(size) = size {
                    own.sweep(range(&lo, &size), |_, _| Cell::default())?;
                }
                let lo = spot(&lo);
                let mut last = None;
                for (at, c) in &copied.0 {
                    let at: Spot = std::array::from_fn(|i| at[i] + lo[i]);
                    let key = chunk_of(at);
                    if last != Some(key) {
                        last = Some(key);
                        let lo = key.map(|v| v * SIDE);
                        own.touch(lo, lo.map(|v| v + SIDE - 1));
                    }
                    own.put(at, *c);
                }
                Ok(())
            },
        )?,
    )?;
    // Reads a place's saved terrain and says whether it could.
    let own_ = own.clone();
    t.set(
        "load",
        lua.create_function(move |_, blob: mlua::LuaString| {
            let mut own = own_.borrow_mut();
            let mut chunks: HashMap<Spot, Box<[Cell; CELLS]>> = HashMap::new();
            let part = |v: f32| (v * f32::from(FULL)).round() as u16;
            let done = smoothgrid::decode(&blob.as_bytes(), |x, y, z, cell| {
                let c = match cell.material {
                    0 => (0, 0, cell.water),
                    WATER => (0, 0, cell.solid),
                    m => (m, part(cell.solid), cell.water),
                };
                let c = Cell {
                    mat: c.0,
                    slot: 0,
                    solid: c.1,
                    liquid: part(c.2),
                };
                let at = [x, y, z];
                let chunk = chunks
                    .entry(chunk_of(at))
                    .or_insert_with(|| Box::new([Cell::default(); CELLS]));
                chunk[index(at)] = c.tidy();
            });
            if let Err(e) = done {
                eprintln!(
                    "Warning: the place's terrain could not be read ({e}). It loads without terrain."
                );
                return Ok(false);
            }
            for (key, cells) in chunks {
                let lo = key.map(|v| v * SIDE);
                own.touch(lo, lo.map(|v| v + SIDE - 1));
                let first = cells[0];
                let chunk = match cells.iter().all(|c| *c == first) {
                    true => Chunk::Same(first),
                    false => Chunk::Mixed(cells),
                };
                own.chunks.insert(key, chunk);
            }
            Ok(true)
        })?,
    )?;
    // build(a, b, pad) makes the changed surfaces near a line: it returns the numbers of
    // the bodies that they replace, whether each new one is water, and whether others are
    // left. keep then gives the new ones their numbers.
    let own_ = own.clone();
    t.set(
        "build",
        lua.create_function(move |_, (a, b, pad): (Ref<Vector3>, Ref<Vector3>, f32)| {
            let mut own = own_.borrow_mut();
            let gone = own.build(vec(&a), vec(&b), pad);
            let wet: Vec<bool> = (own.fresh.iter())
                .map(|s| s.corners[0][0] == WATER)
                .collect();
            let left = !own.stale.is_empty();
            Ok(match gone.is_empty() && wet.is_empty() {
                true => (None, None, left),
                false => (Some(gone), Some(wet), left),
            })
        })?,
    )?;
    let own_ = own.clone();
    t.set(
        "keep",
        lua.create_function(move |_, ids: Vec<u32>| {
            let mut own = own_.borrow_mut();
            let fresh = std::mem::take(&mut own.fresh);
            for (s, id) in fresh.into_iter().zip(ids) {
                own.built.entry(s.at).or_default().push(id);
                SURFACES.with_borrow_mut(|all| all.insert(id, s));
            }
            Ok(())
        })?,
    )?;
    t.set(
        "drop",
        lua.create_function(|_, id: u32| {
            SURFACES.with_borrow_mut(|all| all.remove(&id));
            Ok(())
        })?,
    )?;
    // The material of a surface at a place on it, counting from 1 as in `materials`.
    t.set(
        "material",
        lua.create_function(|_, (id, at): (u32, Ref<Vector3>)| Ok(material(id, vec(&at)) + 1))?,
    )?;
    // Whether a point is in water and not under the ground.
    let own_ = own.clone();
    t.set(
        "wet",
        lua.create_function(move |_, at: Ref<Vector3>| {
            let (own, at) = (own_.borrow(), at.0.as_dvec3());
            let cell = (at / 4.).floor().as_ivec3().to_array();
            Ok(own.level(cell).is_some_and(|top| at.y < top) && !own.inside(at))
        })?,
    )?;
    // The top of the highest water that a box reaches.
    let own_ = own.clone();
    t.set(
        "level",
        lua.create_function(move |_, (cf, size): (Ref<CFrame>, Ref<Vector3>)| {
            let place = place(&cf, None);
            Ok(own_.borrow().over(&place, size.0.as_dvec3()))
        })?,
    )?;
    // How a part lies in water, by its place, size and shape, how far to move it and its
    // speed: its share under water, the middle of that, its drag along each of its axes
    // and where those act. Nothing out of the water.
    let own_ = own.clone();
    type Lying = (
        Ref<CFrame>,
        Ref<Vector3>,
        usize,
        Option<Ref<Vector3>>,
        Option<Ref<Vector3>>,
    );
    t.set(
        "soak",
        lua.create_function(move |_, (cf, size, kind, moved, v): Lying| {
            let place = place(&cf, moved.map(|m| m.0.as_dvec3()));
            let v = v.map_or(D::ZERO, |v| v.0.as_dvec3());
            let wet = own_
                .borrow()
                .over(&place, size.0.as_dvec3())
                .and_then(|level| soaked(&place, size.0.as_dvec3(), kind, level, v));
            let give = |v: D| Vector3(v.as_vec3());
            let of = |f: fn(&Wet) -> D| wet.as_ref().map(|w| give(f(w)));
            Ok((
                wet.as_ref().map(|w| w.share),
                of(|w| w.middle),
                of(|w| w.drag),
                of(|w| w.ends[0]),
                of(|w| w.ends[1]),
                of(|w| w.ends[2]),
            ))
        })?,
    )?;
    // The same for a whole body, by the frame it is asked in and its middle there: what
    // it displaces, how much a speed and a turn of the body slow it, each as the columns
    // of a matrix in that frame, and whether part of it is out of the water.
    let own_ = own.clone();
    type Body = (
        Ref<CFrame>,
        Ref<Vector3>,
        Vec<Ref<CFrame>>,
        Vec<Ref<Vector3>>,
        Vec<usize>,
        Vec<f64>,
        Ref<Vector3>,
        Ref<Vector3>,
    );
    t.set(
        "float",
        lua.create_function(
            move |_, (frame, middle, places, sizes, kinds, volumes, moved, v): Body| {
                let own = own_.borrow();
                let (frame, middle) = (place(&frame, None), middle.0.as_dvec3());
                let (moved, v) = (moved.0.as_dvec3(), v.0.as_dvec3());
                let (mut lift, mut partly) = (0., false);
                let (mut slow, mut spin) = ([D::ZERO; 3], [D::ZERO; 3]);
                for (i, cf) in places.iter().enumerate() {
                    let (at, size) = (place(cf, Some(moved)), sizes[i].0.as_dvec3());
                    let Some(level) = own.over(&at, size) else {
                        partly = true;
                        continue;
                    };
                    let Some(wet) = soaked(&at, size, kinds[i], level, v) else {
                        partly = true;
                        continue;
                    };
                    lift += wet.share * volumes[i];
                    partly |= wet.share < 1.;
                    let turned = |a: D| D::from(frame.axes.map(|b| b.dot(a)));
                    let arm = turned(at.at - moved - frame.at) - middle;
                    for (axis, k) in at.axes.map(turned).iter().zip(wet.drag.to_array()) {
                        for j in 0..3 {
                            slow[j] += *axis * (axis[j] * k);
                            // The speed that a turn about axis j gives the part's middle.
                            let sweep = D::AXES[j].cross(arm);
                            spin[j] += *axis * (axis.dot(sweep) * k);
                        }
                    }
                }
                let give = |v: D| Vector3(v.as_vec3());
                let ([a, b, c], [d, e, f]) = (slow.map(give), spin.map(give));
                Ok((lift, a, b, c, d, e, f, partly))
            },
        )?,
    )?;
    // How high a surface reaches in an upright box that it crosses.
    t.set(
        "top",
        lua.create_function(|_, (id, lo, hi): (u32, Ref<Vector3>, Ref<Vector3>)| {
            let (lo, hi) = (vec(&lo), vec(&hi));
            SURFACES.with_borrow(|all| {
                let mesh = all.get(&id).map(|s| s.mesh());
                let found = mesh.map_or(vec![], |m| within(m, &Aabb::new(lo, hi)));
                Ok((found.iter())
                    .flat_map(|(_, t, _)| cut(t, lo.x, hi.x, lo.z, hi.z))
                    .map(|p| p.y)
                    .reduce(f32::max))
            })
        })?,
    )?;
    host.set("terrain", t)
}
/// The corners of what of a triangle is in an upright column.
fn cut(t: &Triangle, x0: f32, x1: f32, z0: f32, z1: f32) -> Vec<V> {
    let mut ring = vec![t.a, t.b, t.c];
    for (n, d) in [(V::X, x0), (-V::X, -x1), (V::Z, z0), (-V::Z, -z1)] {
        let mut kept = vec![];
        for (i, a) in ring.iter().enumerate() {
            let b = ring[(i + 1) % ring.len()];
            let (from, to) = (a.dot(n) - d, b.dot(n) - d);
            if from >= 0. {
                kept.push(*a);
            }
            if (from >= 0.) != (to >= 0.) {
                kept.push(*a + (b - *a) * (from / (from - to)));
            }
        }
        ring = kept;
    }
    ring
}
