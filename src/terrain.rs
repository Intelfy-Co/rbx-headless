//! Smooth terrain: four-stud voxels, the ways Studio's edits change them and the surface
//! Studio draws and collides with, all as measured in Studio on 2026-12-23.
//!
//! The surface runs between the middles of voxels. Where a solid voxel meets an empty
//! one it crosses the line between their middles as far from the solid one as that is
//! full. Every eight voxels around a corner have one vertex, at the mean of the
//! crossings among them, moved by its material; every crossing has a side of four
//! vertices. The surface is a shell: what starts under it does not meet it.

use crate::{smoothgrid, voxelgrid};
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
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    rc::Rc,
    sync::Arc,
};

type Spot = [i32; 3];
/// The material of each slot, by its index in `smoothgrid::MATERIALS`.
#[derive(Clone, Copy, PartialEq)]
struct Slots([u8; 64]);
impl Default for Slots {
    /// Each material has a slot of its own at first. The others are Grass until they are set.
    fn default() -> Self {
        let last = smoothgrid::MATERIALS.len();
        Self(std::array::from_fn(|i| if i < last { i as u8 } else { 2 }))
    }
}
impl Slots {
    fn of(&self, slot: u8) -> u8 {
        self.0[usize::from(slot & 63)]
    }
}
/// The side of a chunk, in voxels.
const SIDE: i32 = 16;
const CELLS: usize = (SIDE * SIDE * SIDE) as usize;
/// The side of the tiles that surfaces are made in, as in Studio, eight to a chunk.
const TILE: i32 = 8;
/// The most chunks an edit may reach.
const MOST: i64 = 1 << 21;
const FULL: u16 = 256;
const FAR: i32 = 32000;
const WATER: u8 = 1;

/// A voxel: its solid, by its slot, which up to 22 is its index in `smoothgrid::MATERIALS`, and
/// how full of that and of water it is, in 256ths.
#[derive(Clone, Copy, Default, PartialEq, Eq)]
struct Cell {
    mat: u8,
    solid: u16,
    liquid: u16,
}
impl Cell {
    fn is_empty(self) -> bool {
        self.solid == 0 && self.liquid == 0
    }
    fn tidy(mut self) -> Self {
        if self.solid == 0 || self.mat == 0 {
            (self.mat, self.solid) = (0, 0);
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

/// Copies of a chunk share its voxels until one changes them.
#[derive(Clone)]
enum Chunk {
    Same(Cell),
    Mixed(Rc<[Cell; CELLS]>),
}
/// Whether two chunks are known to hold the same.
fn alike(a: Option<&Chunk>, b: Option<&Chunk>) -> bool {
    match (a, b) {
        (None, None) => true,
        (Some(Chunk::Same(a)), Some(Chunk::Same(b))) => a == b,
        (Some(Chunk::Mixed(a)), Some(Chunk::Mixed(b))) => Rc::ptr_eq(a, b),
        _ => false,
    }
}
/// The chunks or tiles around one, itself included.
fn around(key: Spot) -> impl Iterator<Item = Spot> {
    (0..27).map(move |i| {
        [
            key[0] + i % 3 - 1,
            key[1] + i / 3 % 3 - 1,
            key[2] + i / 9 - 1,
        ]
    })
}
/// The surfaces of a tile, and what its chunk and those around it held when they were made.
struct Made {
    of: Vec<Option<Chunk>>,
    all: [Option<Arc<Surface>>; 2],
}
/// What pictures show of a chunk: its solids and its water.
struct Pictured {
    of: Vec<Option<Chunk>>,
    base: Slots,
    all: [Option<Arc<Vec<f32>>>; 2],
}
/// The triangles of a chunk's surface for a picture: three corners of 7 numbers each, its
/// place from the chunk's corner, the way it faces and its material.
pub struct Picture {
    pub at: Spot,
    pub water: bool,
    pub list: Arc<Vec<f32>>,
}
pub struct Pictures(pub Vec<Picture>);
impl UserData for Pictures {}
/// What an edit did, for the clients: a box that it wrote, in one chunk, which now holds
/// this, or a clear of blocks. A block is eight chunks, 128 studs a side: an edit goes to
/// the clients with all it wrote in the blocks where it changed anything, as in Studio.
enum Change {
    Box(Spot, Spot, Option<Chunk>),
    Clear(HashSet<Spot>),
}
/// The changes since the last ones were taken.
struct Changes(Vec<Change>);
impl mlua::UserData for Changes {}
/// Chunks for a client.
struct Cut(Vec<(Spot, Option<Chunk>)>);
impl mlua::UserData for Cut {}
fn index(at: Spot) -> usize {
    let [x, y, z] = at.map(|v| v.rem_euclid(SIDE));
    ((x * SIDE + y) * SIDE + z) as usize
}
fn chunk_of(at: Spot) -> Spot {
    at.map(|v| v.div_euclid(SIDE))
}
fn tile_of(at: Spot) -> Spot {
    at.map(|v| v.div_euclid(TILE))
}
fn block_of(chunk: Spot) -> Spot {
    chunk.map(|v| v.div_euclid(2))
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
    /// The voxels that its box crosses.
    fn tight(&self) -> (Spot, Spot) {
        let (lo, hi) = (self.at - self.reach(), self.at + self.reach());
        // A side on the edge of a voxel may miss it by a bit.
        let first = ((lo + 1e-4) / 4.).floor().as_ivec3().to_array();
        let last = ((hi - 1e-4) / 4.).floor().as_ivec3().to_array();
        (first, last)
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

/// The surface of a tile.
pub struct Surface {
    pub shape: SharedShape,
    /// The materials of each triangle's corners, by index.
    corners: Vec<[u8; 3]>,
    /// The tile, for its number.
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
        // On an edge the last triangle counts.
        let (mut best, mut last) = ((f32::MAX, 0), 0);
        for i in 0..5 {
            let near = Aabb::from_half_extents(at, V::splat(0.01 * 8f32.powi(i)));
            for t in s.mesh().bvh().intersect_aabb(&near) {
                let far = gap(&s.mesh().triangle(t), at);
                if far < best.0 - 1e-3 || far < best.0 + 1e-3 && t > last {
                    last = t;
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
    /// The materials of the slots.
    base: Slots,
    /// Tiles whose surfaces edits changed, and the numbers of those that are made.
    stale: HashSet<Spot>,
    built: HashMap<Spot, Vec<u32>>,
    /// Surfaces made that have no numbers yet.
    fresh: Vec<Arc<Surface>>,
    /// What chunks held before the edits since the last step, which says where there are
    /// surfaces until the next, and the surfaces those edits will change.
    settled: HashMap<Spot, Option<Chunk>>,
    waiting: HashSet<Spot>,
    /// The surfaces made last, for the server and its clients.
    made: Rc<RefCell<HashMap<Spot, Made>>>,
    pictured: Rc<RefCell<HashMap<Spot, Pictured>>>,
    /// The blocks that anything was written in since they were cleared.
    blocks: HashSet<Spot>,
    /// What changed, if anyone wants to know, and the blocks that this edit changed.
    log: Option<Vec<Change>>,
    wrote: HashSet<Spot>,
}
/// The voxels around a surface, a few to every side.
struct Near {
    lo: Spot,
    size: Spot,
    cells: Vec<Cell>,
    base: Slots,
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
    /// What a chunk held at the last step.
    fn before(&self, key: Spot) -> Option<&Chunk> {
        match self.settled.get(&key) {
            Some(was) => was.as_ref(),
            None => self.chunks.get(&key),
        }
    }
    /// Sets what a chunk holds. `lo` and `hi` are the corners of what changed.
    fn set(&mut self, key: Spot, to: Option<Chunk>, lo: Spot, hi: Spot) {
        let was = match to {
            Some(to) => self.chunks.insert(key, to),
            None => self.chunks.remove(&key),
        };
        self.settled.entry(key).or_insert(was);
        self.blocks.insert(block_of(key));
        self.touch(lo, hi);
        if self.log.is_some() {
            self.wrote.insert(block_of(key));
        }
    }
    /// Notes the box that an edit wrote, for the clients.
    fn note(&mut self, (lo, hi): (Spot, Spot)) {
        let mut blocks: Vec<Spot> = std::mem::take(&mut self.wrote).into_iter().collect();
        blocks.sort_unstable();
        let Some(log) = &mut self.log else { return };
        for block in blocks {
            for i in 0..8 {
                let key: Spot = std::array::from_fn(|a| block[a] * 2 + (i >> a & 1));
                let from: Spot = std::array::from_fn(|i| lo[i].max(key[i] * SIDE));
                let to: Spot = std::array::from_fn(|i| hi[i].min(key[i] * SIDE + SIDE - 1));
                if (0..3).all(|i| from[i] <= to[i]) {
                    log.push(Change::Box(from, to, None));
                }
            }
        }
    }
    /// The step takes in the edits before it. Returns the numbers of surfaces that are
    /// gone for certain.
    fn step(&mut self) -> Vec<u32> {
        self.settled.clear();
        let mut gone = vec![];
        for key in std::mem::take(&mut self.waiting) {
            if self.built.contains_key(&key) && self.plain(key, true) {
                gone.extend(self.built.remove(&key).unwrap_or_default());
            } else {
                self.stale.insert(key);
            }
        }
        gone.sort_unstable();
        gone
    }
    fn clear(&mut self) {
        let log = self.log.take();
        let keys: Vec<Spot> = self.chunks.keys().copied().collect();
        for key in keys {
            let lo = key.map(|v| v * SIDE);
            self.set(key, None, lo, lo.map(|v| v + SIDE - 1));
        }
        let blocks = std::mem::take(&mut self.blocks);
        self.wrote.clear();
        self.log = log.map(|mut log| {
            log.push(Change::Clear(blocks));
            log
        });
    }
    /// Makes the changes of another terrain here, but only to these chunks if any are
    /// given.
    fn follow(&mut self, changes: &[Change], held: Option<&HashSet<Spot>>) -> Result<()> {
        for change in changes {
            match change {
                Change::Box(lo, hi, to) => {
                    let key = chunk_of(*lo);
                    if held.is_some_and(|h| !h.contains(&key)) {
                        continue;
                    }
                    if (0..3).all(|i| hi[i] - lo[i] == SIDE - 1) {
                        self.set(key, to.clone(), *lo, *hi);
                        continue;
                    }
                    let cell = |at: Spot| match to {
                        None => Cell::default(),
                        Some(Chunk::Same(c)) => *c,
                        Some(Chunk::Mixed(cells)) => cells[index(at)],
                    };
                    self.edit((*lo, *hi), |_, _| None, |at, _| cell(at))?;
                }
                Change::Clear(blocks) => {
                    let keys: Vec<Spot> = (self.chunks.keys())
                        .filter(|k| blocks.contains(&block_of(**k)))
                        .copied()
                        .collect();
                    for key in keys {
                        let lo = key.map(|v| v * SIDE);
                        self.set(key, None, lo, lo.map(|v| v + SIDE - 1));
                    }
                }
            }
        }
        Ok(())
    }
    /// Marks the surfaces that voxels between two corners have a part in.
    fn touch(&mut self, lo: Spot, hi: Spot) {
        let (a, b) = (tile_of(lo.map(|v| v - 3)), tile_of(hi.map(|v| v + 3)));
        for x in a[0]..=b[0] {
            for y in a[1]..=b[1] {
                for z in a[2]..=b[2] {
                    self.waiting.insert([x, y, z]);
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
        for x in a[0]..=b[0] {
            for y in a[1]..=b[1] {
                for z in a[2]..=b[2] {
                    let key = [x, y, z];
                    let from: Spot = std::array::from_fn(|i| lo[i].max(key[i] * SIDE));
                    let end: Spot = std::array::from_fn(|i| hi[i].min(key[i] * SIDE + SIDE - 1));
                    let all = (0..3).all(|i| end[i] - from[i] == SIDE - 1);
                    let was = match self.chunks.get(&key) {
                        None => Some(Cell::default()),
                        Some(Chunk::Same(c)) => Some(*c),
                        Some(Chunk::Mixed(_)) => None,
                    };
                    if all
                        && let Some(was) = was
                        && let Some(to) = whole(from, was)
                    {
                        if to != was {
                            let now = (!to.is_empty()).then_some(Chunk::Same(to));
                            self.set(key, now, from, end);
                        }
                        continue;
                    }
                    let mut cells = match self.chunks.get(&key) {
                        Some(Chunk::Mixed(cells)) => cells.clone(),
                        _ => Rc::new([was.unwrap_or_default(); CELLS]),
                    };
                    let mut changed = false;
                    for x in from[0]..=end[0] {
                        for y in from[1]..=end[1] {
                            for z in from[2]..=end[2] {
                                let i = index([x, y, z]);
                                let to = each([x, y, z], cells[i]);
                                if to != cells[i] {
                                    Rc::make_mut(&mut cells)[i] = to;
                                    changed = true;
                                }
                            }
                        }
                    }
                    if !changed {
                        continue;
                    }
                    let first = cells[0];
                    let now = if cells.iter().any(|c| *c != first) {
                        Some(Chunk::Mixed(cells))
                    } else {
                        (!first.is_empty()).then_some(Chunk::Same(first))
                    };
                    self.set(key, now, from, end);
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
    /// The voxels between two corners, now or as of the last step.
    fn near(&self, lo: Spot, hi: Spot, now: bool) -> Near {
        let size: Spot = std::array::from_fn(|i| hi[i] - lo[i] + 1);
        let mut cells = vec![Cell::default(); size.iter().product::<i32>() as usize];
        let (a, b) = (chunk_of(lo), chunk_of(hi));
        for x in a[0]..=b[0] {
            for y in a[1]..=b[1] {
                for z in a[2]..=b[2] {
                    let key = [x, y, z];
                    let found = if now {
                        self.chunks.get(&key)
                    } else {
                        self.before(key)
                    };
                    let Some(chunk) = found else {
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
                                let at = ((x - lo[0]) * size[1] + y - lo[1]) * size[2] + z - lo[2];
                                cells[at as usize] = c;
                            }
                        }
                    }
                }
            }
        }
        let base = self.base;
        Near {
            lo,
            size,
            cells,
            base,
        }
    }
    /// Whether the chunks that a tile and those around it are in all hold one same voxel, now
    /// or as of the last step.
    fn plain(&self, tile: Spot, now: bool) -> bool {
        let lo = tile.map(|v| v * TILE);
        let (a, b) = (
            chunk_of(lo.map(|v| v - TILE)),
            chunk_of(lo.map(|v| v + 2 * TILE - 1)),
        );
        let mut first = None;
        (0..8).all(|i| {
            let k: Spot = std::array::from_fn(|n| if i >> n & 1 == 0 { a[n] } else { b[n] });
            let chunk = if now {
                self.chunks.get(&k)
            } else {
                self.before(k)
            };
            let cell = match chunk {
                None => Cell::default(),
                Some(Chunk::Same(c)) => *c,
                Some(Chunk::Mixed(_)) => return false,
            };
            *first.get_or_insert(cell) == cell
        })
    }
    /// Whether a tile counted at the last step: it held something or had a surface. Edits
    /// in others are met only from the next step on.
    fn counted(&self, tile: Spot) -> bool {
        if self.settled.is_empty() {
            return true;
        }
        let lo = tile.map(|v| v * TILE);
        let holds = match self.before(chunk_of(lo)) {
            None => false,
            Some(Chunk::Same(c)) => !c.is_empty(),
            Some(Chunk::Mixed(cells)) => (0..TILE * TILE * TILE).any(|i| {
                let o = [i / TILE / TILE, i / TILE % TILE, i % TILE];
                !cells[index(std::array::from_fn(|a| lo[a] + o[a]))].is_empty()
            }),
        };
        holds || self.surfaces(tile, false).iter().any(Option::is_some)
    }
    /// What a picture shows of all the surfaces, with the voxels as they are now. Those that
    /// nothing changed around since the last are kept.
    fn pictures(&self) -> Vec<Picture> {
        let keys: BTreeSet<Spot> = (self.chunks.keys())
            .flat_map(|k| {
                (0..8).map(move |i| [k[0] - (i & 1), k[1] - (i >> 1 & 1), k[2] - (i >> 2)])
            })
            .collect();
        let mut kept = self.pictured.borrow_mut();
        let mut out = vec![];
        let mut left = vec![];
        for key in keys {
            let of = || around(key).map(|k| self.chunks.get(&k));
            if let Some(last) = kept.get(&key)
                && last.base == self.base
                && of()
                    .zip(&last.of)
                    .all(|(now, was)| alike(now, was.as_ref()))
            {
                out.push((key, last.all.clone()));
                continue;
            }
            let first = self.chunks.get(&key);
            if matches!(first, None | Some(Chunk::Same(_))) && of().all(|c| alike(c, first)) {
                kept.remove(&key);
                continue;
            }
            left.push(key);
        }
        let threads = std::thread::available_parallelism().map_or(4, |n| n.get());
        for some in left.chunks(threads * 8) {
            let near = some.iter().map(|key| {
                let lo = key.map(|v| v * SIDE);
                (
                    lo,
                    self.near(lo.map(|v| v - 3), lo.map(|v| v + SIDE + 3), true),
                )
            });
            let near: Vec<(Spot, Near)> = near.collect();
            let made: Vec<[Option<Arc<Vec<f32>>>; 2]> = std::thread::scope(|s| {
                let part = near.len().div_ceil(threads);
                let work = near.chunks(part).map(|near| {
                    s.spawn(|| {
                        let both = |(lo, near): &(Spot, Near)| {
                            [false, true].map(|water| drawn(near, *lo, water).map(Arc::new))
                        };
                        near.iter().map(both).collect::<Vec<_>>()
                    })
                });
                let work: Vec<_> = work.collect();
                work.into_iter()
                    .flat_map(|w| w.join().unwrap_or_default())
                    .collect()
            });
            for (key, all) in some.iter().zip(made) {
                let last = Pictured {
                    of: around(*key).map(|k| self.chunks.get(&k).cloned()).collect(),
                    base: self.base,
                    all: all.clone(),
                };
                kept.insert(*key, last);
                out.push((*key, all));
            }
        }
        out.sort_unstable_by_key(|(key, _)| *key);
        let one = |(at, all): (Spot, [Option<Arc<Vec<f32>>>; 2])| {
            let [solid, wet] = all;
            [(solid, false), (wet, true)]
                .into_iter()
                .filter_map(move |(list, water)| {
                    Some(Picture {
                        at,
                        water,
                        list: list?,
                    })
                })
        };
        out.into_iter().flat_map(one).collect()
    }
    /// The solid surface and the water's of a tile.
    fn surfaces(&self, key: Spot, now: bool) -> [Option<Surface>; 2] {
        if self.plain(key, now) {
            return [None, None];
        }
        let lo = key.map(|v| v * TILE);
        let hi = lo.map(|v| v + TILE - 1);
        let near = self.near(lo.map(|v| v - 2), hi.map(|v| v + 3), now);
        let fields = [Some(solids(&near)), soaks(&near, lo).then(|| wets(&near))];
        fields.map(|field| {
            let (points, faces, corners) = mesh(&field?, lo, hi, |_| true);
            if faces.is_empty() {
                return None;
            }
            let points = points
                .iter()
                .map(|p| V::new(p.x as f32, p.y as f32, p.z as f32));
            let mesh =
                TriMesh::with_flags(points.collect(), faces, TriMeshFlags::FIX_INTERNAL_EDGES);
            let made = |of: [u8; 3]| of.map(|m| self.base.of(m));
            Some(Surface {
                shape: SharedShape::new(mesh.ok()?),
                corners: corners.into_iter().map(made).collect(),
                at: key,
            })
        })
    }
    /// Makes the surfaces that edits changed near a line and gives back the numbers of
    /// those they replace. As in Studio, what comes within four studs of a tile first makes
    /// its surface from the voxels of that moment, and it stays so until the next step. They
    /// are made in the order the line meets them, for a cast until it meets the ground.
    fn build(&mut self, a: V, b: V, pad: f32, cast: bool) -> Vec<u32> {
        let size = (TILE * 4) as f32;
        let wide = V::splat(pad + 4.);
        let lo = (a.min(b) - wide) / size;
        let hi = (a.max(b) + wide) / size;
        let half = V::splat(size / 2.) + wide;
        let meets = |k: &Spot| {
            let k = V::new(k[0] as f32, k[1] as f32, k[2] as f32);
            if (k - hi).max_element() > 0. || (lo - k - V::ONE).max_element() > 0. {
                return None;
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
            (enter <= leave + 1e-3).then_some(enter)
        };
        let cell = |v: V| -> Option<Spot> {
            let v = v.floor();
            (v.abs().max_element() < 1e8).then_some([v.x as i32, v.y as i32, v.z as i32])
        };
        // The tiles along the line, a piece of it at a time, or all there are if fewer.
        let pieces = ((b - a).length() / size).ceil().max(1.);
        let around = (2. + 2. * wide.x / size).ceil().powi(3);
        let found = |k: Spot| Some((meets(&k)?, k));
        let ends = cell(lo).and(cell(hi));
        let mut keys: Vec<(f32, Spot)> = match ends {
            Some(_) if pieces * around < self.stale.len() as f32 => {
                let mut keys = vec![];
                for i in 0..pieces as i32 {
                    let at = |i: i32| a + (b - a) * (i as f32 / pieces);
                    let (p, q) = (at(i), at(i + 1));
                    let from = ((p.min(q) - wide) / size).floor();
                    let to = ((p.max(q) + wide) / size).floor();
                    for x in from.x as i32..=to.x as i32 {
                        for y in from.y as i32..=to.y as i32 {
                            keys.extend((from.z as i32..=to.z as i32).map(|z| [x, y, z]));
                        }
                    }
                }
                keys.retain(|k| self.stale.contains(k));
                keys.sort_unstable();
                keys.dedup();
                keys.into_iter().filter_map(found).collect()
            }
            _ => self.stale.iter().copied().filter_map(found).collect(),
        };
        keys.sort_unstable_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
        let mut gone = vec![];
        let mut end = 1.;
        for (enter, key) in keys {
            if enter > end {
                break;
            }
            self.stale.remove(&key);
            gone.extend(self.built.remove(&key).unwrap_or_default());
            if !self.counted(key) {
                continue;
            }
            let all = self.shared(key);
            if let Some(solid) = all[0].as_ref().filter(|_| cast)
                && let Some((at, _)) = ray(solid.mesh(), a, b - a, end)
            {
                end = at;
            }
            self.fresh.extend(all.into_iter().flatten());
        }
        self.fresh.sort_by_key(|s| s.at);
        gone
    }
    /// The surfaces of a tile, made now unless those made last are the same.
    fn shared(&self, key: Spot) -> [Option<Arc<Surface>>; 2] {
        let mut made = self.made.borrow_mut();
        let chunk = chunk_of(key.map(|v| v * TILE));
        if let Some(last) = made.get(&key)
            && around(chunk)
                .zip(&last.of)
                .all(|(k, was)| alike(self.chunks.get(&k), was.as_ref()))
        {
            return last.all.clone();
        }
        let all = self.surfaces(key, true).map(|s| s.map(Arc::new));
        if all.iter().all(Option::is_none) {
            made.remove(&key);
        } else {
            let of = around(chunk)
                .map(|k| self.chunks.get(&k).cloned())
                .collect();
            let all = all.clone();
            made.insert(key, Made { of, all });
        }
        all
    }
    /// Whether a point is under the solid surface: a line to the middle of its voxel
    /// crosses the surface once if just one of them is.
    fn inside(&self, at: D) -> bool {
        let cell = (at / 4.).floor().as_ivec3().to_array();
        let near = self.near(cell.map(|v| v - 4), cell.map(|v| v + 5), true);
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
        let near = self.near(at.map(|v| v - 1), at.map(|v| v + 1), true);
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
    base: Slots,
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
        base: near.base,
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
    let base = near.base;
    Field {
        lo,
        size,
        cells,
        base,
    }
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
    let r = shaped(sum / n, field.base.of(mat), c);
    (
        (D::from_array(c.map(f64::from)) + r) * 4. + D::splat(2.),
        mat,
    )
}
/// Studio makes no water in a tile that has no voxel of water alone in it or within two of
/// it: whether one has, by its lower corner.
fn soaks(near: &Near, lo: Spot) -> bool {
    let reach = TILE + 4;
    (0..reach * reach * reach).any(|i| {
        let o = [i / reach / reach, i / reach % reach, i % reach];
        let c = near.at(std::array::from_fn(|a| lo[a] - 2 + o[a]));
        c.liquid > 0 && c.solid == 0
    })
}
/// The same for the tiles of a chunk: whether any has, and which do.
fn blocks(near: &Near, lo: Spot) -> (bool, impl Fn(Spot) -> bool) {
    let wet: Vec<bool> = (0..8)
        .map(|i| soaks(near, std::array::from_fn(|a| lo[a] + (i >> a & 1) * TILE)))
        .collect();
    let any = wet.contains(&true);
    let block = move |at: Spot| {
        let far = |a: usize| usize::from(at[a] - lo[a] >= TILE);
        wet[far(0) + 2 * far(1) + 4 * far(2)]
    };
    (any, block)
}
/// The triangles of a chunk's solids or water, for a picture.
fn drawn(near: &Near, lo: Spot, water: bool) -> Option<Vec<f32>> {
    let hi = lo.map(|v| v + SIDE - 1);
    let (some, block) = blocks(near, lo);
    if water && !some || !water && near.cells.iter().all(|c| c.solid == 0) {
        return None;
    }
    let field = if water { wets(near) } else { solids(near) };
    let (points, faces, corners) = mesh(&field, lo, hi, |at| !water || block(at));
    if faces.is_empty() {
        return None;
    }
    // The way a vertex faces goes by all the triangles around it, those of the chunks
    // beside this one too.
    let bits = |p: &D| p.to_array().map(f64::to_bits);
    let mut ways: HashMap<[u64; 3], D> = points.iter().map(|p| (bits(p), D::ZERO)).collect();
    let (all, around, _) = mesh(&field, lo.map(|v| v - 1), hi.map(|v| v + 1), |_| true);
    let out = |p: [D; 3]| (p[1] - p[0]).cross(p[2] - p[0]);
    for f in around {
        let p = f.map(|i| all[i as usize]);
        let n = out(p);
        for p in p {
            if let Some(way) = ways.get_mut(&bits(&p)) {
                *way += n;
            }
        }
    }
    let corner = D::from_array(lo.map(|v| f64::from(v) * 4.));
    let mut list = Vec::with_capacity(faces.len() * 21);
    for (f, mats) in faces.iter().zip(&corners) {
        let p = f.map(|i| points[i as usize]);
        let flat = out(p).normalize_or_zero();
        for (p, mat) in p.iter().zip(mats) {
            let n = match smoothgrid::MATERIALS[usize::from(near.base.of(*mat))] {
                "Brick" | "WoodPlanks" | "Concrete" | "Basalt" => flat,
                _ => ways[&bits(p)].normalize_or(flat),
            };
            let at = *p - corner;
            list.extend([at.x, at.y, at.z, n.x, n.y, n.z].map(|v| v as f32));
            list.push(f32::from(*mat));
        }
    }
    Some(list)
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
    let own = Terrain {
        base: Slots::default(),
        ..Terrain::default()
    };
    host.set("terrain", methods(lua, Rc::new(RefCell::new(own)))?)
}
/// What Luau does with a terrain.
fn methods(lua: &Lua, own: Rc<RefCell<Terrain>>) -> Result<Table> {
    let t = lua.create_table()?;
    t.set(
        "materials",
        lua.create_sequence_from(smoothgrid::MATERIALS)?,
    )?;
    // read gives the voxels of a box, six bytes each: the slot, nothing, and how
    // full of solid and of water it is, in 256ths. write takes the same.
    let own_ = own.clone();
    t.set(
        "read",
        lua.create_function(move |lua, (lo, size): (Ref<Vector3>, Ref<Vector3>)| {
            let own = own_.borrow();
            let (lo, hi) = range(&lo, &size);
            let near = own.near(lo, hi, true);
            let mut out = Vec::with_capacity(near.cells.len() * BYTES);
            for x in lo[0]..=hi[0] {
                for y in lo[1]..=hi[1] {
                    for z in lo[2]..=hi[2] {
                        let c = near.at([x, y, z]);
                        out.extend([c.mat, 0]);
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
                    solid: u16::from_le_bytes([b[2], b[3]]),
                    liquid: u16::from_le_bytes([b[4], b[5]]),
                });
                let n: Spot = std::array::from_fn(|i| bounds.1[i] - bounds.0[i] + 1);
                let cells: Vec<Cell> = cells.by_ref().map(Cell::tidy).collect();
                let mut own = own_.borrow_mut();
                own.edit(
                    bounds,
                    |_, _| None,
                    |at, was| {
                        let [x, y, z]: Spot = std::array::from_fn(|i| at[i] - bounds.0[i]);
                        let i = (x * n[1] + y) * n[2] + z;
                        cells.get(i as usize).copied().unwrap_or(was)
                    },
                )?;
                own.note(bounds);
                Ok(())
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
                let mut own = own_.borrow_mut();
                own.change(range(&lo, &size), |_| to)?;
                own.note(range(&lo, &size));
                Ok(())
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
                let mut own = own_.borrow_mut();
                own.edit(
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
                )?;
                own.note(fill.tight());
                Ok(())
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
                let bounds = range(&lo, &size);
                if from == 0 && to != 0 {
                    // Water rises over whatever leaves it room; a solid only takes what is
                    // wholly empty.
                    own.edit(
                        bounds,
                        |_, _| None,
                        |_, c| match (c.solid, c.liquid) {
                            (0, 0) if to != WATER => Cell {
                                mat: to,
                                solid: FULL,
                                ..c
                            },
                            (0, 0) | (1.., _) if to == WATER => Cell { liquid: FULL, ..c }.tidy(),
                            _ => c,
                        },
                    )?;
                    own.note(bounds);
                    return Ok(());
                }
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
                                solid: c.liquid,
                                liquid: 0,
                            };
                        }
                    } else if c.solid > 0 && c.mat == from {
                        if to == WATER {
                            c = Cell {
                                liquid: c.solid,
                                ..Cell::default()
                            };
                        } else {
                            c.mat = to;
                        }
                    }
                    c.tidy()
                })?;
                own.note(bounds);
                Ok(())
            },
        )?,
    )?;
    // A crater is a ball filled with Air that leaves the water.
    let own_ = own.clone();
    t.set(
        "crater",
        lua.create_function(move |_, (at, r): (Ref<Vector3>, f64)| {
            let cf = CFrame(glam::Mat4::from_translation(at.0));
            let fill = Fill::new(Kind::Ball, &cf, D::splat(r));
            let mut own = own_.borrow_mut();
            own.sweep(fill.bounds(), |c, was| match fill.cover(c) {
                Some(b) if was.solid > 0 => Cell {
                    liquid: was.liquid,
                    ..Cell { liquid: 0, ..was }.filled(0, b)
                },
                _ => was,
            })?;
            own.note(fill.tight());
            Ok(())
        })?,
    )?;
    let own_ = own.clone();
    t.set(
        "clear",
        lua.create_function(move |_, ()| {
            own_.borrow_mut().clear();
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
            if own.base.0[slot] != mat {
                own.base.0[slot] = mat;
                let keys: Vec<Spot> = own.chunks.keys().copied().collect();
                for lo in keys.into_iter().map(|k| k.map(|v| v * SIDE)) {
                    own.touch(lo, lo.map(|v| v + SIDE - 1));
                }
                own.made.borrow_mut().clear();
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
                let mut all = size.map(|size| range(&lo, &size));
                if let Some(all) = all {
                    own.sweep(all, |_, _| Cell::default())?;
                }
                // Chunk by chunk, each with the box it takes in.
                let lo = spot(&lo);
                let mut parts: BTreeMap<Spot, HashMap<Spot, Cell>> = BTreeMap::new();
                for (at, c) in &copied.0 {
                    let at: Spot = std::array::from_fn(|i| at[i] + lo[i]);
                    parts.entry(chunk_of(at)).or_default().insert(at, *c);
                }
                for cells in parts.values() {
                    let edge = |f: fn(i32, i32) -> i32| -> Spot {
                        std::array::from_fn(|i| {
                            cells.keys().map(|at| at[i]).reduce(f).unwrap_or_default()
                        })
                    };
                    let bounds = (edge(i32::min), edge(i32::max));
                    own.edit(
                        bounds,
                        |_, _| None,
                        |at, was| cells.get(&at).copied().unwrap_or(was),
                    )?;
                    all = Some(match all {
                        None => bounds,
                        Some((a, b)) => (
                            std::array::from_fn(|i| a[i].min(bounds.0[i])),
                            std::array::from_fn(|i| b[i].max(bounds.1[i])),
                        ),
                    });
                }
                if let Some(all) = all {
                    own.note(all);
                }
                Ok(())
            },
        )?,
    )?;
    // Reads a place's saved terrain and says whether it could.
    let own_ = own.clone();
    t.set(
        "load",
        lua.create_function(move |_, saved: mlua::Value| {
            let mut own = own_.borrow_mut();
            let mut chunks: HashMap<Spot, Box<[Cell; CELLS]>> = HashMap::new();
            let part = |v: f32| (v * f32::from(FULL)).round() as u16;
            let each = |x, y, z, cell: smoothgrid::Cell| {
                let c = match cell.material {
                    0 => (0, 0, cell.water),
                    WATER => (0, 0, cell.solid),
                    m => (m, part(cell.solid), cell.water),
                };
                let c = Cell {
                    mat: c.0,
                    solid: c.1,
                    liquid: part(c.2),
                };
                let at = [x, y, z];
                let chunk = chunks
                    .entry(chunk_of(at))
                    .or_insert_with(|| Box::new([Cell::default(); CELLS]));
                chunk[index(at)] = c.tidy();
            };
            let done = match &saved {
                mlua::Value::String(blob) => smoothgrid::decode(&blob.as_bytes(), each),
                mlua::Value::Table(entries) => {
                    let entries = (entries.pairs::<String, mlua::LuaString>())
                        .map(|e| e.map(|(k, v)| (k, v.as_bytes().to_vec())))
                        .collect::<Result<Vec<_>>>()?;
                    let entries = entries.iter().map(|(k, v)| (k.as_str(), v.as_slice()));
                    voxelgrid::decode(entries, each)
                }
                _ => return Ok(false),
            };
            if let Err(e) = done {
                eprintln!(
                    "Warning: the place's terrain could not be read ({e}). It loads without terrain."
                );
                return Ok(false);
            }
            for (key, cells) in chunks {
                let lo = key.map(|v| v * SIDE);
                let first = cells[0];
                let chunk = match cells.iter().all(|c| *c == first) {
                    true => Chunk::Same(first),
                    false => Chunk::Mixed(Rc::from(cells)),
                };
                own.set(key, Some(chunk), lo, lo.map(|v| v + SIDE - 1));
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
        lua.create_function(
            move |_, (a, b, pad, cast): (Ref<Vector3>, Ref<Vector3>, f32, bool)| {
                let mut own = own_.borrow_mut();
                let gone = own.build(vec(&a), vec(&b), pad, cast);
                let wet: Vec<bool> = (own.fresh.iter())
                    .map(|s| s.corners[0][0] == WATER)
                    .collect();
                let left = !own.stale.is_empty();
                Ok(match gone.is_empty() && wet.is_empty() {
                    true => (None, None, left),
                    false => (Some(gone), Some(wet), left),
                })
            },
        )?,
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
    // fork(whole) makes a client's terrain, with the same voxels or none.
    let own_ = own.clone();
    t.set(
        "fork",
        lua.create_function(move |lua, whole: bool| {
            let mut own = own_.borrow_mut();
            own.log.get_or_insert_default();
            let chunks = match whole {
                true => own.chunks.clone(),
                false => HashMap::new(),
            };
            let mut fork = Terrain {
                chunks,
                base: own.base,
                blocks: own.blocks.clone(),
                made: own.made.clone(),
                pictured: own.pictured.clone(),
                ..Terrain::default()
            };
            // Its surfaces come with its first step.
            for key in own.chunks.keys().filter(|_| whole) {
                let lo = key.map(|v| v * SIDE);
                fork.settled.insert(*key, None);
                fork.touch(lo, lo.map(|v| v + SIDE - 1));
            }
            methods(lua, Rc::new(RefCell::new(fork)))
        })?,
    )?;
    // changes() takes what changed since the last time, with the voxels as they are now,
    // and follow(changes, held) makes it so in a fork: only in the chunks held, if given.
    let own_ = own.clone();
    t.set(
        "changes",
        lua.create_function(move |_, ()| {
            let mut own = own_.borrow_mut();
            let Some(log) = own.log.as_mut().filter(|log| !log.is_empty()) else {
                return Ok(None);
            };
            let log = std::mem::take(log);
            let now = log.into_iter().map(|change| match change {
                Change::Box(lo, hi, _) => {
                    Change::Box(lo, hi, own.chunks.get(&chunk_of(lo)).cloned())
                }
                clear => clear,
            });
            Ok(Some(Changes(now.collect())))
        })?,
    )?;
    let own_ = own.clone();
    t.set(
        "follow",
        lua.create_function(
            move |_, (changes, held): (Ref<Changes>, Option<Vec<i32>>)| {
                let held: Option<HashSet<Spot>> =
                    held.map(|h| h.as_chunks::<3>().0.iter().copied().collect());
                own_.borrow_mut().follow(&changes.0, held.as_ref())
            },
        )?,
    )?;
    // cut(keys) keeps what chunks hold, and lay(cut) puts it in a fork.
    let own_ = own.clone();
    t.set(
        "cut",
        lua.create_function(move |_, keys: Vec<i32>| {
            let own = own_.borrow();
            let keys = keys.as_chunks::<3>().0.iter();
            Ok(Cut(keys
                .map(|k| (*k, own.chunks.get(k).cloned()))
                .collect()))
        })?,
    )?;
    let own_ = own.clone();
    t.set(
        "lay",
        lua.create_function(move |_, cut: Ref<Cut>| {
            let mut own = own_.borrow_mut();
            for (key, to) in &cut.0 {
                if !alike(own.chunks.get(key), to.as_ref()) {
                    let lo = key.map(|v| v * SIDE);
                    own.set(*key, to.clone(), lo, lo.map(|v| v + SIDE - 1));
                }
            }
            Ok(())
        })?,
    )?;
    // The chunks that hold anything, three numbers each.
    let own_ = own.clone();
    t.set(
        "keys",
        lua.create_function(move |_, ()| {
            let mut keys: Vec<Spot> = own_.borrow().chunks.keys().copied().collect();
            keys.sort_unstable();
            Ok(keys.into_iter().flatten().collect::<Vec<i32>>())
        })?,
    )?;
    // pictures() gives the surfaces as a picture shows them, whether there are any and
    // whether any is water's.
    let own_ = own.clone();
    t.set(
        "pictures",
        lua.create_function(move |_, ()| {
            let all = own_.borrow().pictures();
            let (some, wet) = (!all.is_empty(), all.iter().any(|p| p.water));
            Ok((Pictures(all), some, wet))
        })?,
    )?;
    // step() lets surfaces show the edits so far. It returns the numbers of those gone and
    // whether any wait to be made.
    let own_ = own.clone();
    t.set(
        "step",
        lua.create_function(move |_, ()| {
            let mut own = own_.borrow_mut();
            let gone = own.step();
            Ok((gone, !own.stale.is_empty()))
        })?,
    )?;
    Ok(t)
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
