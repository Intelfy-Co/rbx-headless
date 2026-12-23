// Paths as Studio's PathfindingService finds them, measured on 2026-12-22 and 23. The
// world is a grid of 1-stud columns in which everything solid fills whole studs. What is
// here tells the floors of each column; routes go over the polygons made of them (see
// navmesh.rs and routes.rs).
#[path = "routes.rs"]
mod routes;

use super::{Aabb, Body, Costs, Pose, Region, V, World, query};
use parry3d::bounding_volume::BoundingVolume;
use parry3d::shape::{Ball, ConvexPolyhedron, Shape, TypedShape};
use std::{
    cell::{OnceCell, RefCell},
    cmp::Reverse,
    hash::{BuildHasherDefault, Hasher},
    rc::Rc,
};

// A quick hash for the small integer keys of a search.
#[derive(Default)]
struct Mix(u64);
impl Hasher for Mix {
    fn finish(&self) -> u64 {
        self.0 ^ (self.0 >> 29)
    }
    fn write(&mut self, bytes: &[u8]) {
        for b in bytes {
            self.write_i32(i32::from(*b));
        }
    }
    fn write_i32(&mut self, v: i32) {
        self.0 = (self.0.rotate_left(23) ^ v as u32 as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15);
    }
}
type HashMap<K, T> = std::collections::HashMap<K, T, BuildHasherDefault<Mix>>;

const EDGE: f32 = 5e-4;
// How far terrain gets into the next stud before it counts there.
const SKIN: f32 = 0.01035;
// How many materials there are, and how many Studio numbers lower than plastic, whose area
// is 0 here.
const MATERIALS: u32 = 45;
const PLASTIC: u32 = 20;
const LEAP: i32 = 6;
const SIDES: [(i32, i32); 4] = [(1, 0), (-1, 0), (0, 1), (0, -1)];

#[derive(Clone, Copy)]
struct Floor {
    y: i32,
    // The studs free above it.
    room: i32,
    // What it is made of, or the label of the modifier it lies in.
    area: u32,
    terrain: bool,
}
// A column's floors, highest first.
type Column = Rc<[Floor]>;
// A place to stand: a column and the height of its floor.
pub(super) type Spot = (i32, i32, i32);
#[derive(Clone, Copy)]
pub(super) struct Way {
    pub at: V,
    // 0 for a walk, 1 for a jump and 2 + n for the end of link n. Climbs count as the one
    // after the last link.
    pub kind: u32,
    pub area: u32,
}
#[derive(Clone, Copy)]
struct Agent {
    height: i32,
    jump: bool,
}
// Whose eyes a search saw the ground with, how tall the agent is, and the parts it took
// for water: another finds the same ground only if all of it is the same.
#[derive(Default, PartialEq)]
struct Seen {
    view: u32,
    height: i32,
    water: Vec<u32>,
}
// The columns something may fill, from the first to the last.
fn around(body: &Body) -> ((i32, i32), (i32, i32)) {
    let near = |v: f32| v.clamp(-1e8, 1e8).floor() as i32;
    let (a, b) = (body.bounds.mins, body.bounds.maxs);
    (
        (near(a.x) - 1, near(a.z) - 1),
        (near(b.x) + 1, near(b.z) + 1),
    )
}
#[derive(Default)]
struct Known {
    seen: Seen,
    columns: HashMap<(i32, i32), Column>,
    mesh: routes::Mesh,
    // Where modifiers were.
    regions: Rc<Vec<Region>>,
    // From where to where something changed since, in columns.
    changes: Vec<((i32, i32), (i32, i32))>,
}
// What the last few kinds of search know of the ground.
#[derive(Default)]
pub(super) struct Ground(Vec<Known>);
impl Ground {
    // A part that comes, goes or was there before it changed.
    pub(super) fn changed(&mut self, id: u32, body: &Body) {
        let within = around(body);
        self.0.retain_mut(|k| {
            let water = k.seen.water.binary_search(&id).is_ok();
            if (body.solid || water) && k.changes.last() != Some(&within) {
                k.changes.push(within);
            }
            k.changes.len() < 500
        });
    }
    fn known(&mut self, world: &World, costs: &Costs, height: i32) -> Known {
        let sorted = |ids: &std::collections::HashSet<u32>| {
            let mut ids: Vec<u32> = ids.iter().copied().collect();
            ids.sort_unstable();
            ids
        };
        let seen = Seen {
            view: world.view.get(),
            height,
            water: sorted(&costs.water),
        };
        let at = self.0.iter().position(|k| k.seen == seen);
        self.0.truncate(4);
        let known = at.filter(|i| *i < self.0.len()).map(|i| self.0.remove(i));
        let Some(mut known) = known.filter(|k| k.columns.len() < 4_000_000) else {
            return Known {
                seen,
                regions: costs.regions.clone(),
                ..Known::default()
            };
        };
        // Modifiers that came, went or moved change the ground in them.
        let (was, now) = (known.regions.clone(), costs.regions.clone());
        for (some, others) in [(&was, &now), (&now, &was)] {
            let gone = some.iter().filter(|r| !others.contains(r));
            known.changes.extend(gone.map(|r| around(&r.body)));
        }
        known.regions = now;
        for (a, b) in std::mem::take(&mut known.changes) {
            let wide = i64::from(b.0 - a.0 + 1) * i64::from(b.1 - a.1 + 1);
            if wide > known.columns.len() as i64 {
                let inside =
                    |c: &(i32, i32)| (a.0..=b.0).contains(&c.0) && (a.1..=b.1).contains(&c.1);
                known.columns.retain(|c, _| !inside(c));
            } else {
                for x in a.0..=b.0 {
                    for z in a.1..=b.1 {
                        known.columns.remove(&(x, z));
                    }
                }
            }
            known.mesh.forget(a, b);
        }
        known
    }
}
pub(super) struct Search<'a> {
    world: &'a World,
    costs: &'a Costs,
    agent: Agent,
    radius: f32,
    columns: RefCell<HashMap<(i32, i32), Column>>,
    mesh: routes::Mesh,
    seen: Seen,
    // Where the links meet the mesh.
    ties: OnceCell<Vec<routes::Tie>>,
}
// Keeps what a search found out about the ground for the next one.
impl Drop for Search<'_> {
    fn drop(&mut self) {
        self.world.ground.borrow_mut().0.insert(
            0,
            Known {
                seen: std::mem::take(&mut self.seen),
                columns: self.columns.take(),
                mesh: std::mem::take(&mut self.mesh),
                regions: self.costs.regions.clone(),
                changes: vec![],
            },
        );
    }
}

// The column a coordinate is in, just short of the next one counting as that.
fn cell(v: f32) -> i32 {
    (v + 1e-4).floor() as i32
}
fn cross(a: (f32, f32), b: (f32, f32)) -> f32 {
    a.0 * b.1 - a.1 * b.0
}
fn sub(a: (f32, f32), b: (f32, f32)) -> (f32, f32) {
    (a.0 - b.0, a.1 - b.1)
}
fn flat(v: V) -> (f32, f32) {
    (v.x, v.z)
}
fn upright(body: &Body) -> bool {
    [V::X, V::Y, V::Z].into_iter().all(|axis| {
        let v = (body.pose.rotation * axis).abs();
        v.max_element() > 0.999_999
    })
}
// What a column takes up, without its sides.
fn column_at(x: i32, z: i32) -> Aabb {
    Aabb::new(
        V::new(x as f32 + EDGE, -1e6, z as f32 + EDGE),
        V::new((x + 1) as f32 - EDGE, 1e6, (z + 1) as f32 - EDGE),
    )
}
// The heights a body fills in a column it reaches into, piece by piece.
fn heights(b: &Body, x: i32, z: i32) -> Vec<(i32, i32)> {
    match b.shape.as_typed_shape() {
        TypedShape::Cuboid(_) if upright(b) => vec![(
            (b.bounds.mins.y + EDGE).floor() as i32,
            (b.bounds.maxs.y - EDGE).ceil() as i32,
        )],
        TypedShape::Compound(c) => (c.shapes().iter())
            .filter_map(|(at, piece)| {
                let hull = piece.as_convex_polyhedron()?;
                clipped(hull, &(b.pose * *at), x, z)
            })
            .collect(),
        TypedShape::ConvexPolyhedron(hull) if b.carved => {
            Vec::from_iter(clipped(hull, &b.pose, x, z))
        }
        _ => Vec::from_iter(filled(b, x, z)),
    }
}
/// What a span of terrain has for its part: this and the material.
pub(super) const GROUND: u32 = 1 << 31;
// And this where the surface faces down, which is no floor.
const BELOW: u32 = 1 << 8;
// Whether a triangle seen from above has a point in it. One right on a side is in the
// triangle that goes on from there to a greater x, or else to a greater z.
fn under(corners: [V; 3], x: f32, z: f32) -> bool {
    let side = |i: usize| {
        let (a, b) = (corners[i], corners[(i + 1) % 3]);
        let (dx, dz) = (b.x - a.x, b.z - a.z);
        let on = dx * (z - a.z) - dz * (x - a.x);
        [on, -dz, dx].into_iter().find(|v| *v != 0.).unwrap_or(0.)
    };
    let sides = [side(0), side(1), side(2)];
    sides.iter().all(|s| *s > 0.) || sides.iter().all(|s| *s < 0.)
}
// The heights that terrain fills in the column of a cell, each with its material. Its surface
// is a thin shell, measured at the triangles below the middle of the cell: as high as their
// planes get at the cell's corners, but no higher than the triangle itself. The corners of
// the triangles are moved to whole sixteenths of a stud for this, as in Studio.
fn ground(id: u32, x: i32, z: i32) -> Vec<(i32, i32, u32)> {
    let Some(surface) = crate::terrain::numbered(id) else {
        return vec![];
    };
    let (x, z) = (x as f32 + 0.5, z as f32 + 0.5);
    let ends = surface.shape.compute_local_aabb();
    let column = Aabb::new(V::new(x, ends.mins.y, z), V::new(x, ends.maxs.y, z)).loosened(0.1);
    let range = |v: [f32; 3]| {
        let least = v.iter().copied().fold(f32::MAX, f32::min);
        (least, v.iter().copied().fold(f32::MIN, f32::max))
    };
    let whole = |v: f32| (v * 16. + 0.5).floor() / 16.;
    let mut spans: Vec<(i32, i32, u32)> = vec![];
    for (i, t, n) in crate::terrain::within(surface.mesh(), &column) {
        let corners = [t.a, t.b, t.c].map(|c| V::new(whole(c.x), c.y, whole(c.z)));
        if !under(corners, x, z) {
            continue;
        }
        // The height is told from the first corner.
        let c = corners[0];
        let y = c.y - (n.x * (x - c.x) + n.z * (z - c.z)) / n.y;
        let rise = (n.x.abs() + n.z.abs()) / n.y.abs() / 2.;
        let (low, high) = range(corners.map(|c| c.y));
        let (lo, hi) = ((y - rise).max(low), (y + rise).min(high));
        let lo = (lo + 1e-4).floor() as i32;
        let hi = ((hi - SKIN).ceil() as i32).max(lo + 1);
        let side = if n.y < 0. { BELOW } else { 0 };
        spans.push((lo, hi, GROUND + side + u32::from(surface.first(i))));
    }
    spans
}
// The heights a piece of a union or a mesh fills in the column of a cell: of all it has
// there, its top reaching into the stud above when it ends right at a whole one.
fn clipped(hull: &ConvexPolyhedron, pose: &Pose, x: i32, z: i32) -> Option<(i32, i32)> {
    let corners: Vec<V> = (hull.points().iter())
        .map(|p| pose.transform_point(*p))
        .collect();
    let sides = [
        (V::X, x as f32 + EDGE),
        (V::NEG_X, -(x as f32 + 1. - EDGE)),
        (V::Z, z as f32 + EDGE),
        (V::NEG_Z, -(z as f32 + 1. - EDGE)),
    ];
    let outside = |(n, d): &(V, f32)| corners.iter().all(|p| p.dot(*n) < *d);
    if sides.iter().any(outside) {
        return None;
    }
    let (mut lo, mut hi) = (f32::MAX, f32::MIN);
    for face in hull.to_trimesh().1 {
        let mut ring = face.map(|i| corners[i as usize]).to_vec();
        for (n, d) in sides {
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
        for p in ring {
            (lo, hi) = (lo.min(p.y), hi.max(p.y));
        }
    }
    (lo <= hi).then(|| {
        (
            (lo + EDGE).floor() as i32,
            (hi + EDGE / 10.).floor() as i32 + 1,
        )
    })
}
// The half size and the slopes of a wedge or a corner wedge, as normals through its middle.
fn wedge(shape: &dyn Shape) -> Option<(V, Vec<V>)> {
    let hull = shape.as_convex_polyhedron()?;
    let half = hull.local_aabb().half_extents();
    let cornered = |p: &V| (p.abs() - half).abs().max_element() < 1e-3 * half.max_element();
    let along = V::new(0., half.z, -half.y);
    let slopes = match hull.points().len() {
        6 => vec![along],
        5 => vec![V::new(-half.y, half.x, 0.), V::new(0., half.z, half.y)],
        _ => return None,
    };
    let fits = |p: &V| {
        slopes
            .iter()
            .all(|n| n.dot(*p) <= 1e-3 * half.length_squared())
    };
    let own = hull.points().iter().all(|p| cornered(p) && fits(p));
    own.then_some((half, slopes))
}
// Where the middle of the lowest cell in a column is as a block sees it, and the heights the
// block may fill there: only cells its bounds reach into. Studio goes there cell by cell from
// the first corner of the bounds, in single precision, and what that rounds decides where a
// slope passes right through a middle.
fn stepped(b: &Body, half: V, x: i32, z: i32) -> Option<(V, i32, i32)> {
    let [right, up, back] = b.sides;
    let reach =
        |k: usize| (right[k].abs() * half.x + up[k].abs() * half.y) + back[k].abs() * half.z;
    let first: [i32; 3] =
        std::array::from_fn(|k| (b.pose.translation[k] - reach(k)).floor() as i32);
    let end = |k: usize| (b.pose.translation[k] + reach(k)).ceil() as i32;
    if x < first[0] || x >= end(0) || z < first[2] || z >= end(2) {
        return None;
    }
    let from = V::from_array(std::array::from_fn(|k| {
        first[k] as f32 + 0.5 - b.pose.translation[k]
    }));
    let seen = |side: V| {
        let y = from.y.mul_add(side.y, from.x * side.x);
        from.z.mul_add(side.z, y)
    };
    let mut at = V::new(seen(right), seen(up), seen(back));
    for (k, to) in [(0, x), (2, z)] {
        let step = V::new(right[k], up[k], back[k]);
        for _ in first[k]..to {
            at += step;
        }
    }
    Some((at, first[1], end(1)))
}
// The heights a convex shape fills in the column of a cell, in whole studs: those whose
// middle is within half a stud of it. For a block that is along its own sides, and so it is
// for a wedge, whose slopes reach half a stud further level with its base, not upwards.
fn filled(b: &Body, x: i32, z: i32) -> Option<(i32, i32)> {
    let (shape, pose, bounds) = (b.shape.as_ref(), &b.pose, &b.bounds);
    let block = (shape.as_cuboid().map(|b| (b.half_extents, vec![]))).or_else(|| wedge(shape));
    if let Some((half, slopes)) = block {
        let (at, first, end) = stepped(b, half, x, z)?;
        let [right, up, back] = b.sides;
        let up = V::new(right.y, up.y, back.y);
        // How many cells up from the first it starts and ends.
        let (mut from, mut to) = (f64::MIN, f64::MAX);
        let dot = |a: V, b: V| {
            (0..3)
                .map(|k| f64::from(a[k]) * f64::from(b[k]))
                .sum::<f64>()
        };
        let mut within = |rise: f64, room: f64| {
            if rise.abs() < 1e-6 {
                return room > 0.;
            }
            if rise > 0. {
                to = to.min(room / rise);
            } else {
                from = from.max(room / rise);
            }
            from < to
        };
        for k in 0..3 {
            let (at, rise) = (f64::from(at[k]), f64::from(up[k]));
            let room = f64::from(half[k]) + 0.5;
            if !within(rise, room - at) || !within(-rise, room + at) {
                return None;
            }
        }
        for n in slopes {
            // Half a stud sideways, or up where the slope is steep.
            let wide = f64::from((n.x.abs() + n.z.abs()).min(n.y.abs())) / 2.;
            if !within(dot(n, up), wide - dot(n, at)) {
                return None;
            }
        }
        let lo = (from.floor() as i32).saturating_add(1).max(0);
        let hi = (to.ceil() as i32).min(end - first);
        return (lo < hi).then_some((first + lo, first + hi));
    }
    // A ball let through the column from below and from above.
    const NEAR: f32 = 0.5 - EDGE;
    let (cx, cz) = (x as f32 + 0.5, z as f32 + 0.5);
    let (below, above) = (bounds.mins.y - 1., bounds.maxs.y + 1.);
    let ball = Ball::new(NEAR);
    let meet = |y: f32, way: f32| {
        let at = Pose::from_translation(V::new(cx, y, cz));
        let options = query::ShapeCastOptions::with_max_time_of_impact(above - below);
        let hit = query::cast_shapes(&at, V::Y * way, &ball, pose, V::ZERO, shape, options);
        Some(y + way * hit.ok()??.time_of_impact)
    };
    let (from, to) = (meet(below, 1.)?, meet(above, -1.)?);
    let (lo, hi) = ((from - 0.5).ceil() as i32, (to - 0.5).floor() as i32 + 1);
    (lo < hi).then_some((lo, hi))
}
// Takes what is solid between two heights out of a column. What reaches higher keeps its
// top, what starts lower its bottom, and of the lowest of the others the floor stays that it
// stood on, unless there is one already.
fn opened(spans: &mut Vec<(i32, i32, u32)>, lo: i32, hi: i32) {
    spans.sort_unstable();
    let mut left: Vec<(i32, i32, u32)> = vec![];
    let mut rest = &spans[..];
    while let Some(&(from, mut to, id)) = rest.first() {
        // All that touches is one.
        let mut n = 0;
        while n < rest.len() && rest[n].0 <= to {
            to = to.max(rest[n].1);
            n += 1;
        }
        let run;
        (run, rest) = rest.split_at(n);
        if to < lo || from >= hi {
            left.extend(run);
            continue;
        }
        let stands = left.iter().any(|s| s.1 >= lo);
        if from >= lo && to < hi && !stands {
            left.push((from, from, id));
        }
        for (a, b, id) in run {
            left.extend((*a < lo).then_some((*a, *b.min(&lo), *id)));
            left.extend((*b >= hi).then_some((*a.max(&hi), *b, *id)));
        }
    }
    *spans = left;
}
impl<'a> Search<'a> {
    pub(super) fn new(
        world: &'a World,
        costs: &'a Costs,
        radius: f32,
        height: f32,
        jump: bool,
    ) -> Self {
        let height = (height - EDGE).ceil() as i32;
        let known = world.ground.borrow_mut().known(world, costs, height);
        Self {
            world,
            costs,
            agent: Agent { height, jump },
            radius,
            columns: RefCell::new(known.columns),
            mesh: known.mesh,
            seen: known.seen,
            ties: OnceCell::new(),
        }
    }
    // What fills columns: solid parts and water, which an agent swims on top of.
    fn blocks(&self, id: u32) -> bool {
        self.world.blocks(id) || self.costs.water.contains(&id)
    }
    fn column(&self, x: i32, z: i32) -> Column {
        if let Some(c) = self.columns.borrow().get(&(x, z)) {
            return c.clone();
        }
        let cell = column_at(x, z);
        let mut spans: Vec<(i32, i32, u32)> = vec![];
        for id in self.world.nearby(&cell) {
            if self.blocks(id) {
                let b = &self.world.parts[&id];
                if b.shape.as_trimesh().is_some() {
                    spans.extend(ground(id, x, z));
                    continue;
                }
                spans.extend(heights(b, x, z).into_iter().map(|(lo, hi)| (lo, hi, id)));
            }
        }
        // What the modifiers here fill, a stud more at the top.
        let marks: Vec<(i32, i32, u32, bool)> = (self.costs.regions.iter())
            .filter(|r| r.body.bounds.intersects(&cell))
            .flat_map(|r| {
                let all = heights(&r.body, x, z).into_iter();
                all.map(|(lo, hi)| (lo, hi + 1, r.area, r.pass))
            })
            .collect();
        for (lo, hi, ..) in marks.iter().filter(|m| m.3) {
            opened(&mut spans, *lo, *hi);
        }
        // Of what ends at the same height the material counts that Studio numbers highest.
        let area = |id: u32| self.world.areas.get(&id).copied().unwrap_or(0);
        spans.sort_unstable_by_key(|s| (Reverse((s.1, (area(s.2) + PLASTIC) % MATERIALS)), s.2));
        let mut floors: Vec<Floor> = vec![];
        // The bottom of what is above.
        let mut above = i32::MAX;
        for (lo, hi, part) in spans {
            let terrain = part >= GROUND;
            if hi < above && !(terrain && part & BELOW != 0) {
                let room = if above == i32::MAX { above } else { above - hi };
                let area = area(part);
                floors.push(Floor {
                    y: hi,
                    room,
                    area,
                    terrain,
                });
            }
            above = above.min(lo);
        }
        // Of two modifiers in one place Studio takes either; here it is the first made. None
        // changes terrain.
        for f in floors.iter_mut().filter(|f| !f.terrain) {
            if let Some(m) = marks.iter().find(|m| (m.0..m.1).contains(&f.y)) {
                f.area = m.2;
            }
        }
        let column: Column = floors.into();
        self.columns.borrow_mut().insert((x, z), column.clone());
        column
    }
    fn floor(&self, (x, z, y): Spot) -> Option<Floor> {
        self.column(x, z).iter().find(|f| f.y == y).copied()
    }
    // The lowest stud a column fills.
    fn bottom(&self, x: i32, z: i32) -> i32 {
        let cell = column_at(x, z);
        (self.world.nearby(&cell).into_iter())
            .filter(|id| self.blocks(*id))
            .map(|id| (self.world.parts[&id].bounds.mins.y + EDGE).floor() as i32)
            .min()
            .unwrap_or(i32::MAX)
    }
    pub(super) fn path(&self, from: V, to: V, spacing: f32) -> Vec<Way> {
        if !from.is_finite() || !to.is_finite() || from.distance(to) > 3000. {
            return vec![];
        }
        match (self.snap(from), self.snap(to)) {
            (Some(a), Some(b)) if a.0.distance(b.0) >= 1e-3 => {
                self.route(a, b, spacing).unwrap_or_default()
            }
            _ => vec![],
        }
    }
    // Whether a waypoint still has ground near its height with room above it.
    pub(super) fn stands(&self, at: V) -> bool {
        (self.column(cell(at.x), cell(at.z)).iter())
            .any(|f| (f.y as f32 - at.y).abs() < 3. && f.room >= self.agent.height)
    }
}
