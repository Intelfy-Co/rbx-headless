// Paths as Studio's PathfindingService finds them, measured on 2026-12-22 and 23. The
// world is a grid of 1-stud columns in which everything solid fills whole studs. Plain
// paths go over the polygons made of them (see routes.rs); those with costs or links still
// search the columns: there an agent
// walks steps of 1 stud, jumps up to 6 and over gaps and walls, and needs its height
// above it and 2 studs between walls. The shortest route bends around the corners of
// filled columns, and each bend is pushed out by the agent's radius and half a stud.
#[path = "routes.rs"]
mod routes;

use super::{Aabb, Body, Costs, Pose, V, World, query};
use parry3d::shape::{Cuboid, Cylinder, Shape, TypedShape};
use std::{
    cell::RefCell,
    cmp::Reverse,
    collections::BinaryHeap,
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
type HashSet<K> = std::collections::HashSet<K, BuildHasherDefault<Mix>>;

const EDGE: f32 = 5e-4;
const LEAP: i32 = 6;
const MOST: usize = 150_000;
// What a jump costs over walking as far, in studs.
const HOP: f32 = 0.5;
const SIDES: [(i32, i32); 4] = [(1, 0), (-1, 0), (0, 1), (0, -1)];

#[derive(Clone, Copy)]
struct Floor {
    y: i32,
    // The studs free above it.
    room: i32,
    part: u32,
}
// A column's floors, highest first.
type Column = Rc<[Floor]>;
// A place to stand: a column and the height of its floor.
pub(super) type Spot = (i32, i32, i32);
#[derive(Clone, Copy)]
pub(super) struct Way {
    pub at: V,
    // 0 for a walk, 1 for a jump and 2 + n for the end of link n.
    pub kind: u32,
    pub part: u32,
}
#[derive(Clone, Copy)]
struct Agent {
    height: i32,
    wide: i32,
    jump: bool,
}
#[derive(Clone, Copy)]
struct Edge {
    to: Spot,
    from: V,
    at: V,
    kind: u32,
}
// Whose eyes a search saw the ground with, how tall the agent is, and the parts it took
// for open and for water: another finds the same ground only if all of it is the same.
#[derive(Default, PartialEq)]
struct Seen {
    view: u32,
    height: i32,
    open: Vec<u32>,
    water: Vec<u32>,
}
#[derive(Default)]
struct Known {
    seen: Seen,
    columns: HashMap<(i32, i32), Column>,
    mesh: routes::Mesh,
    // From where to where something changed since, in columns.
    changes: Vec<((i32, i32), (i32, i32))>,
}
// What the last few kinds of search know of the ground.
#[derive(Default)]
pub(super) struct Ground(Vec<Known>);
impl Ground {
    // A part that comes, goes or was there before it changed.
    pub(super) fn changed(&mut self, id: u32, body: &Body) {
        let near = |v: f32| v.clamp(-1e8, 1e8).floor() as i32;
        let (a, b) = (body.bounds.mins, body.bounds.maxs);
        let within = (
            (near(a.x) - 1, near(a.z) - 1),
            (near(b.x) + 1, near(b.z) + 1),
        );
        self.0.retain_mut(|k| {
            let water = k.seen.water.binary_search(&id).is_ok();
            let open = k.seen.open.binary_search(&id).is_ok();
            if (body.solid && !open || water) && k.changes.last() != Some(&within) {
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
            open: sorted(&world.ignore.borrow()),
            water: sorted(&costs.water),
        };
        let at = self.0.iter().position(|k| k.seen == seen);
        self.0.truncate(4);
        let known = at.filter(|i| *i < self.0.len()).map(|i| self.0.remove(i));
        let Some(mut known) = known.filter(|k| k.columns.len() < 4_000_000) else {
            return Known {
                seen,
                ..Known::default()
            };
        };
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
    fits: RefCell<HashMap<Spot, bool>>,
    weights: RefCell<HashMap<Spot, f32>>,
    mesh: routes::Mesh,
    seen: Seen,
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
// The heights a convex shape fills in the column of a cell, in whole studs.
fn filled(shape: &dyn Shape, pose: &Pose, bounds: &Aabb, x: i32, z: i32) -> Option<(i32, i32)> {
    let (lo, hi) = (
        (bounds.mins.y + EDGE).floor() as i32,
        (bounds.maxs.y - EDGE).ceil() as i32,
    );
    let (cx, cz) = (x as f32 + 0.5, z as f32 + 0.5);
    // Whether the shape is in the cell between these heights. A block that stands upright
    // sees the cell turned as it is itself, any other shape sees it as a disc.
    let turned = shape.as_cuboid().is_some() && (pose.rotation * V::Y).y.abs() > 0.999_999;
    let hits = |from: i32, to: i32| {
        let half = (to - from) as f32 * 0.5 - EDGE;
        let at = V::new(cx, (from + to) as f32 * 0.5, cz);
        let touches = |at: Pose, cell: &dyn Shape| {
            query::intersection_test(&at, cell, pose, shape).is_ok_and(|s| s.intersecting)
        };
        if turned {
            let cell = Cuboid::new(V::new(0.5 - EDGE, half, 0.5 - EDGE));
            touches(Pose::from_parts(at, pose.rotation), &cell)
        } else {
            let cell = Cylinder::new(half, 0.5 - EDGE);
            touches(Pose::from_translation(at), &cell)
        }
    };
    if hi <= lo || !hits(lo, hi) {
        return None;
    }
    // The first stud from which nothing is above, and the last below which nothing is.
    let (mut a, mut b) = (lo + 1, hi);
    while a < b {
        let m = a + (b - a) / 2;
        if hits(m, hi) {
            a = m + 1;
        } else {
            b = m;
        }
    }
    let mut over = a;
    while !hits(over - 1, over) {
        over -= 1;
        if over <= lo {
            return None;
        }
    }
    let (mut a, mut b) = (lo, over - 1);
    while a < b {
        let m = a + (b - a + 1) / 2;
        if hits(lo, m) {
            b = m - 1;
        } else {
            a = m;
        }
    }
    while !hits(a, a + 1) {
        a += 1;
    }
    Some((a, over))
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
            agent: Agent {
                height,
                // Agents wider than 6 studs need room for all of it.
                wide: if radius > 3. {
                    (radius * 2.).ceil() as i32
                } else {
                    2
                },
                jump,
            },
            radius,
            columns: RefCell::new(known.columns),
            fits: RefCell::default(),
            weights: RefCell::default(),
            mesh: known.mesh,
            seen: known.seen,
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
        let cell = Aabb::new(
            V::new(x as f32 + EDGE, -1e6, z as f32 + EDGE),
            V::new((x + 1) as f32 - EDGE, 1e6, (z + 1) as f32 - EDGE),
        );
        let mut spans: Vec<(i32, i32, u32)> = vec![];
        for id in self.world.nearby(&cell) {
            let b = &self.world.parts[&id];
            if !self.blocks(id) {
                continue;
            }
            let mut add = |s: Option<(i32, i32)>| spans.extend(s.map(|(lo, hi)| (lo, hi, id)));
            match b.shape.as_typed_shape() {
                TypedShape::Cuboid(_) if upright(b) => add(Some((
                    (b.bounds.mins.y + EDGE).floor() as i32,
                    (b.bounds.maxs.y - EDGE).ceil() as i32,
                ))),
                TypedShape::Compound(c) => {
                    for (at, piece) in c.shapes() {
                        let pose = b.pose * *at;
                        let bounds = piece.compute_aabb(&pose);
                        add(filled(piece.as_ref(), &pose, &bounds, x, z));
                    }
                }
                _ => add(filled(b.shape.as_ref(), &b.pose, &b.bounds, x, z)),
            }
        }
        spans.retain(|s| s.1 > s.0);
        spans.sort_unstable_by_key(|s| Reverse((s.1, s.0)));
        let mut floors: Vec<Floor> = vec![];
        // The bottom of what is above.
        let mut above = i32::MAX;
        for (lo, hi, part) in spans {
            if hi < above {
                let room = if above == i32::MAX { above } else { above - hi };
                floors.push(Floor { y: hi, room, part });
            }
            above = above.min(lo);
        }
        let column: Column = floors.into();
        self.columns.borrow_mut().insert((x, z), column.clone());
        column
    }
    fn floor(&self, (x, z, y): Spot) -> Option<Floor> {
        self.column(x, z).iter().find(|f| f.y == y).copied()
    }
    // The floor a walker at a height steps onto in a column.
    fn step(&self, y: i32, x: i32, z: i32) -> Option<i32> {
        let column = self.column(x, z);
        let f = column.iter().find(|f| f.y <= y + 1)?;
        (f.y >= y - 1 && f.room >= self.agent.height + (y - f.y).max(0)).then_some(f.y)
    }
    // Whether something at a column stands in the way at a height.
    fn wall(&self, y: i32, x: i32, z: i32) -> bool {
        let column = self.column(x, z);
        match column.iter().find(|f| f.y <= y + 1) {
            Some(f) => f.room < self.agent.height + (y - f.y).max(0),
            None => {
                column.last().is_some_and(|f| f.y > y + 1) && {
                    // Only what hangs lower than the agent's head is in the way.
                    self.bottom(x, z) < y + self.agent.height
                }
            }
        }
    }
    // The lowest stud a column fills.
    fn bottom(&self, x: i32, z: i32) -> i32 {
        let cell = Aabb::new(
            V::new(x as f32 + EDGE, -1e6, z as f32 + EDGE),
            V::new((x + 1) as f32 - EDGE, 1e6, (z + 1) as f32 - EDGE),
        );
        (self.world.nearby(&cell).into_iter())
            .filter(|id| self.blocks(*id))
            .map(|id| (self.world.parts[&id].bounds.mins.y + EDGE).floor() as i32)
            .min()
            .unwrap_or(i32::MAX)
    }
    // Whether an agent fits: walls across it stand far enough apart both ways.
    fn open(&self, spot: Spot) -> bool {
        if let Some(fits) = self.fits.borrow().get(&spot) {
            return *fits;
        }
        let (x, z, y) = spot;
        let run = |dx: i32, dz: i32| {
            let mut n = 1;
            for side in [1, -1] {
                let mut level = y;
                for k in 1..self.agent.wide {
                    if n >= self.agent.wide {
                        return true;
                    }
                    let (a, b) = (x + dx * side * k, z + dz * side * k);
                    if self.wall(level, a, b) {
                        break;
                    }
                    level = self.step(level, a, b).unwrap_or(level);
                    n += 1;
                }
            }
            n >= self.agent.wide
        };
        let fits = run(1, 0) && run(0, 1);
        self.fits.borrow_mut().insert(spot, fits);
        fits
    }
    // What a stud of walking costs here: the highest cost of the modifier regions
    // around it, else its floor's material's. Infinite cost means impassable.
    fn weight(&self, spot: Spot) -> f32 {
        if self.costs.regions.is_empty() && self.costs.parts.is_empty() {
            return 1.;
        }
        if let Some(w) = self.weights.borrow().get(&spot) {
            return *w;
        }
        let (x, z, y) = spot;
        let cell = Cuboid::new(V::new(0.5 - EDGE, 0.6, 0.5 - EDGE));
        let at = Pose::from_translation(V::new(x as f32 + 0.5, y as f32 + 0.4, z as f32 + 0.5));
        let region = (self.costs.regions.iter())
            .filter(|(b, _)| {
                query::intersection_test(&at, &cell, &b.pose, b.shape.as_ref())
                    .is_ok_and(|s| s.intersecting)
            })
            .map(|r| r.1)
            .reduce(f32::max);
        let w = region.unwrap_or_else(|| {
            (self.floor(spot))
                .and_then(|f| self.costs.parts.get(&f.part).copied())
                .unwrap_or(1.)
        });
        self.weights.borrow_mut().insert(spot, w);
        w
    }
    fn walkable(&self, spot: Spot) -> bool {
        self.open(spot) && self.weight(spot).is_finite()
    }
    fn walk(&self, (x, z, y): Spot, dx: i32, dz: i32) -> Option<Spot> {
        let to = |x: i32, z: i32, y: i32| {
            (self.step(y, x, z))
                .map(|y| (x, z, y))
                .filter(|s| self.walkable(*s))
        };
        if dx == 0 || dz == 0 {
            return to(x + dx, z + dz, y);
        }
        // Not past a corner.
        let (a, b) = (to(x + dx, z, y)?, to(x, z + dz, y)?);
        let (c, d) = (to(x + dx, z + dz, a.2)?, to(x + dx, z + dz, b.2)?);
        (c == d).then_some(c)
    }
    // Jumps toward one side, over whatever is lower than a jump. To land level or
    // higher it leaves 2 studs before the edge and lands 1 past the far one, up to 6
    // studs across, and fewer the higher it lands; to land lower it leaves 1 stud
    // before and lands 2 past.
    fn jumps(&self, spot: Spot, (dx, dz): (i32, i32), out: &mut Vec<Edge>) {
        let (x, z, y) = spot;
        let Some(here) = self.floor(spot) else { return };
        if self.step(y, x + dx, z + dz).is_some() {
            return;
        }
        let along = V::new(dx as f32, 0., dz as f32);
        // The middle of the edge this column shares with the next.
        let face = V::new(x as f32 + 0.5, y as f32, z as f32 + 0.5) + along * 0.5;
        // As far back as there is floor to stand on.
        let back = |to: V, dir: V, spot: Spot, far: i32| {
            let mut at = spot;
            let mut n = 1;
            while n < far {
                match self.walk(at, dir.x as i32, dir.z as i32) {
                    Some(next) if next.2 == spot.2 => at = next,
                    _ => break,
                }
                n += 1;
            }
            to + dir * if n < far { n as f32 - 0.5 } else { far as f32 }
        };
        let apex = LEAP + self.agent.height;
        let (mut solid, mut lower, mut last) = (0, false, None);
        for k in 0..=LEAP {
            let (a, b) = (x + dx * (k + 1), z + dz * (k + 1));
            let far = face + along * k as f32;
            let column = self.column(a, b);
            let ground = column.iter().find(|f| f.y <= y + LEAP);
            if let Some(f) = ground {
                let rise = f.y - y;
                let to = (a, b, f.y);
                let across = match rise {
                    ..=0 => LEAP,
                    1..=3 => LEAP - rise,
                    _ => 3,
                };
                // A jump passes 6 studs up, and a drop only needs room to fall.
                let room = if rise < 0 {
                    f.room >= self.agent.height - rise
                } else {
                    here.room >= apex && f.room >= self.agent.height
                };
                // Onto the near edge of a surface, not farther along it.
                let along_it = last.is_some_and(|l: i32| rise > 1 && (l - rise).abs() <= 1);
                if k <= across && !(rise < 0 && lower) && !along_it && room && self.walkable(to) {
                    let (from, at) = if rise < 0 {
                        (face - along, back(far, along, to, 2))
                    } else {
                        (back(face, -along, spot, 2), back(far, along, to, 1))
                    };
                    out.push(Edge {
                        to,
                        from,
                        at: at.with_y(f.y as f32),
                        kind: 1,
                    });
                }
                // Something high between lets it land lower once more.
                lower = rise < 0 || lower && rise <= 1;
                last = Some(rise);
                // Level ground ends it: a longer jump starts nearer.
                if (-1..=1).contains(&rise) {
                    return;
                }
                solid += i32::from(rise > 1);
            } else {
                last = None;
            }
            // It has to pass over what is in the way, below what hangs there.
            let clear = match ground {
                Some(f) => f.room >= (apex + y - f.y).max(self.agent.height),
                None => column.is_empty() || self.bottom(a, b) >= y + apex,
            };
            if !clear || here.room < apex || solid > 4 {
                return;
            }
        }
    }
    fn spot_at(&self, at: V) -> Option<Spot> {
        let (x, z) = (cell(at.x), cell(at.z));
        let y = (at.y - EDGE).ceil() as i32;
        self.step(y, x, z).map(|y| (x, z, y))
    }
    // The place to stand nearest a point, as Studio picks it: a floor within 8 studs
    // above or below, else one that near within 2 studs around, else whichever takes
    // less, going up or down beyond those 8 studs or sideways.
    fn nearest(&self, at: V) -> Option<(Spot, V)> {
        const NEAR: f32 = 8.;
        let (x, z) = (cell(at.x), cell(at.z));
        let fit = |s: Spot, f: &Floor| f.room >= self.agent.height && self.walkable(s);
        let mut best: Option<(f32, Spot, V)> = None;
        for f in self.column(x, z).iter() {
            let off = (f.y as f32 - at.y).abs();
            if off >= 100. || !fit((x, z, f.y), f) {
                continue;
            }
            // Of two as near, the lower.
            if best.is_none_or(|b| off <= b.0 + NEAR) {
                best = Some((off - NEAR, (x, z, f.y), at.with_y(f.y as f32)));
            }
        }
        if let Some((d, spot, at)) = best
            && d <= 0.
        {
            return Some((spot, at));
        }
        let reach = best.map_or(60, |b| b.0.ceil().max(2.) as i32 + 1).min(60);
        for ring in 1..=reach {
            // Within 2 studs a side counts before any floor above or below.
            if best.is_some_and(|b| b.0 < (ring - 1) as f32) && ring > 3 {
                break;
            }
            for a in -ring..=ring {
                for b in -ring..=ring {
                    if a.abs().max(b.abs()) != ring {
                        continue;
                    }
                    let (i, k) = (x + a, z + b);
                    let edge = V::new(
                        at.x.clamp(i as f32, i as f32 + 1.),
                        at.y,
                        at.z.clamp(k as f32, k as f32 + 1.),
                    );
                    let aside = edge.distance(at);
                    for f in self.column(i, k).iter() {
                        let off = (f.y as f32 - at.y).abs();
                        // Of equally near ones, the one it is most over.
                        let center = V::new(i as f32 + 0.5, at.y, k as f32 + 0.5);
                        let d = aside.hypot((off - NEAR).max(0.)) + off * 1e-3
                            - if aside <= 2. + EDGE && off <= NEAR {
                                1e3
                            } else {
                                0.
                            }
                            + center.distance(at) * 1e-3
                            - (a + b) as f32 * 1e-6;
                        if best.is_none_or(|b| d < b.0) && off < 100. && fit((i, k, f.y), f) {
                            best = Some((d, (i, k, f.y), edge.with_y(f.y as f32)));
                        }
                    }
                }
            }
        }
        best.map(|(_, spot, at)| (spot, at))
    }
    // Each spot a line crosses on foot, or None where it cannot. A line through a
    // corner of columns needs the columns on both sides of it, or one if `loose`.
    fn line(&self, from: Spot, a: V, b: V, loose: bool, most: f32) -> Option<Spot> {
        let (mut x, mut z, mut y) = from;
        let d = b - a;
        let sign = |v: f32| if v > 0. { 1 } else { -1 };
        let (sx, sz) = (sign(d.x), sign(d.z));
        let limit = (d.x.abs() + d.z.abs()) as i32 + 4;
        let reach = |i: i32, s: i32, p: f32, v: f32| {
            if v.abs() < 1e-9 {
                f32::INFINITY
            } else {
                ((if s > 0 { i + 1 } else { i }) as f32 - p) / v
            }
        };
        let to = |x: i32, z: i32, y: i32| {
            (self.step(y, x, z))
                .map(|y| (x, z, y))
                .filter(|s| self.walkable(*s) && self.weight(*s) <= most)
        };
        for _ in 0..limit {
            let (tx, tz) = (reach(x, sx, a.x, d.x), reach(z, sz, a.z, d.z));
            if tx.min(tz) >= 1. - 1e-6 {
                return Some((x, z, y));
            }
            if (tx - tz).abs() * d.length() < 1e-4 {
                let (p, q) = (to(x + sx, z, y), to(x, z + sz, y));
                if (p.is_none() || q.is_none()) && !(loose && (p.is_some() || q.is_some())) {
                    return None;
                }
                y = to(x + sx, z + sz, p.or(q)?.2)?.2;
                (x, z) = (x + sx, z + sz);
            } else if tx < tz {
                y = to(x + sx, z, y)?.2;
                x += sx;
            } else {
                y = to(x, z + sz, y)?.2;
                z += sz;
            }
        }
        None
    }
    // The spots around a point that can be walked to from the one it was found by.
    fn beside(&self, at: V, spot: Spot, most: f32) -> Vec<Spot> {
        let near = |i: i32, v: f32| i as f32 - 1e-3 <= v && v <= i as f32 + 1. + 1e-3;
        let mut out = vec![spot];
        let mut i = 0;
        while i < out.len() {
            for (dx, dz) in SIDES {
                if let Some(s) = self.walk(out[i], dx, dz)
                    && near(s.0, at.x)
                    && near(s.1, at.z)
                    && self.weight(s) <= most
                    && !out.contains(&s)
                {
                    out.push(s);
                }
            }
            i += 1;
        }
        out
    }
    // The shortest way from a to c on the side of b, around what fills the triangle.
    // Points come with a spot beside them.
    fn around(&self, a: (V, Spot), b: (V, Spot), c: (V, Spot), most: f32) -> Vec<(V, Spot)> {
        let tri = [flat(a.0), flat(b.0), flat(c.0)];
        let turn = cross(sub(tri[1], tri[0]), sub(tri[2], tri[0]));
        if turn.abs() < 1e-4 {
            return vec![];
        }
        let sign = turn.signum();
        // How far a point lies inside each side.
        let inside = |p: (f32, f32), slack: f32| {
            (0..3).all(|i| {
                let (s, e) = (tri[i], tri[(i + 1) % 3]);
                let side = sub(e, s);
                let long = side.0.hypot(side.1).max(1e-6);
                cross(side, sub(p, s)) * sign / long >= -slack
            })
        };
        // Whether a column shares some area with the triangle.
        let meets = |x: i32, z: i32| {
            let corners =
                [(0, 0), (1, 0), (0, 1), (1, 1)].map(|(i, k)| ((x + i) as f32, (z + k) as f32));
            let apart = (0..3).any(|i| {
                let (s, e) = (tri[i], tri[(i + 1) % 3]);
                let side = sub(e, s);
                let long = side.0.hypot(side.1).max(1e-6);
                (corners.iter()).all(|p| cross(side, sub(*p, s)) * sign / long <= 1e-3)
            });
            let clear = |lo: f32, hi: f32, pick: fn(&(f32, f32)) -> f32| {
                let v = tri.iter().map(pick);
                let (least, most) = v.fold((f32::MAX, f32::MIN), |m, v| (m.0.min(v), m.1.max(v)));
                most <= lo + 1e-3 || least >= hi - 1e-3
            };
            !apart
                && !clear(x as f32, x as f32 + 1., |p| p.0)
                && !clear(z as f32, z as f32 + 1., |p| p.1)
        };
        let mut seen: HashMap<(i32, i32), i32> = HashMap::default();
        let mut queue: Vec<Spot> = vec![];
        for s in [b, a, c]
            .into_iter()
            .flat_map(|(p, s)| self.beside(p, s, most))
        {
            if seen.insert((s.0, s.1), s.2).is_none() && meets(s.0, s.1) {
                queue.push(s);
            }
            // Spots spread from the bend first, since both ends lead to it.
            while let Some((x, z, y)) = queue.pop() {
                for (dx, dz) in SIDES {
                    let n = (x + dx, z + dz);
                    if seen.contains_key(&n) || !meets(n.0, n.1) {
                        continue;
                    }
                    if let Some(s) = self.walk((x, z, y), dx, dz)
                        && self.weight(s) <= most
                    {
                        seen.insert(n, s.2);
                        queue.push(s);
                    }
                }
            }
        }
        let bounds = |pick: fn(&(f32, f32)) -> f32| {
            let v = tri.iter().map(pick);
            let (lo, hi) = v.fold((f32::MAX, f32::MIN), |m, v| (m.0.min(v), m.1.max(v)));
            (lo.floor() as i32, hi.ceil() as i32)
        };
        let ((x0, x1), (z0, z1)) = (bounds(|p| p.0), bounds(|p| p.1));
        let mut points = vec![];
        for x in x0..=x1 {
            for z in z0..=z1 {
                let p = (x as f32, z as f32);
                if !inside(p, 1e-3) {
                    continue;
                }
                let around = [(x - 1, z - 1), (x, z - 1), (x - 1, z), (x, z)];
                let full = |c: &&(i32, i32)| meets(c.0, c.1) && !seen.contains_key(*c);
                if around.iter().any(|c| full(&c))
                    && let Some(c) = around.iter().find(|c| seen.contains_key(*c))
                {
                    points.push((p, (c.0, c.1, seen[c])));
                }
            }
        }
        // The hull of those corners from a to c, bulging toward b.
        let base = sub(tri[2], tri[0]);
        let long = base.0.hypot(base.1).max(1e-6);
        let along = |p: (f32, f32)| {
            let d = sub(p, tri[0]);
            (d.0 * base.0 + d.1 * base.1) / long
        };
        let off = |p: (f32, f32)| -cross(base, sub(p, tri[0])) * sign / long;
        points.retain(|(p, _)| off(*p) > 1e-3);
        points.sort_by(|m, n| {
            (along(m.0).total_cmp(&along(n.0))).then(off(m.0).total_cmp(&off(n.0)))
        });
        let mut hull: Vec<((f32, f32), Spot)> = vec![(tri[0], a.1)];
        points.push((tri[2], c.1));
        for p in points {
            while hull.len() >= 2 {
                let (s, e) = (hull[hull.len() - 2].0, hull[hull.len() - 1].0);
                if cross(sub(e, s), sub(p.0, e)) * sign <= 1e-4 {
                    hull.pop();
                } else {
                    break;
                }
            }
            hull.push(p);
        }
        hull[1..hull.len() - 1]
            .iter()
            .map(|(p, s)| (V::new(p.0, s.2 as f32, p.1), *s))
            .collect()
    }
    // One walk between two points along the columns a search went by, as its bends.
    fn taut(&self, from: (V, Spot), to: (V, Spot), spots: &[Spot]) -> Vec<(V, Spot)> {
        let most = spots.iter().map(|s| self.weight(*s)).fold(1., f32::max);
        let center = |s: &Spot| V::new(s.0 as f32 + 0.5, s.2 as f32, s.1 as f32 + 0.5);
        let mut points = vec![from];
        points.extend(spots.iter().map(|s| (center(s), *s)));
        points.push(to);
        // Skip whatever a straight line does as well.
        let mut line = vec![points[0]];
        let mut i = 0;
        while i + 1 < points.len() {
            let sees = |j: usize| {
                let (a, b) = (points[i], points[j]);
                self.line(a.1, a.0, b.0, false, most) == Some(b.1)
            };
            let last = points.len() - 1;
            let mut j = i + 1;
            if sees(last) {
                j = last;
            } else {
                let mut stride = 1;
                while i + stride * 2 < last && sees(i + stride * 2) {
                    stride *= 2;
                }
                j = j.max(i + stride);
                while stride > 0 {
                    if j + stride < last && sees(j + stride) {
                        j += stride;
                    }
                    stride /= 2;
                }
            }
            line.push(points[j]);
            i = j;
        }
        for _ in 0..200 {
            let mut changed = false;
            let mut i = 1;
            while i + 1 < line.len() {
                let bend = self.around(line[i - 1], line[i], line[i + 1], most);
                if bend.len() == 1 && bend[0].0.distance_squared(line[i].0) < 1e-6 {
                    i += 1;
                    continue;
                }
                changed = true;
                let n = bend.len();
                line.splice(i..=i, bend);
                i += n;
            }
            if !changed {
                break;
            }
        }
        line
    }
    // Pushes a walk's bends away from the corners they turn on.
    fn widen(&self, line: &[(V, Spot)]) -> Vec<(V, Spot)> {
        let mut out = line.to_vec();
        for i in 1..line.len().saturating_sub(1) {
            let way = |a: V, b: V| (b - a).with_y(0.).normalize_or_zero();
            let (at, spot) = line[i];
            let away = (way(line[i - 1].0, at) - way(at, line[i + 1].0)).normalize_or_zero();
            let center = V::new(spot.0 as f32 + 0.5, at.y, spot.1 as f32 + 0.5);
            for share in [1., 0.75, 0.5, 0.25, 0.1] {
                let p = at + away * ((self.radius + 0.5) * share);
                if let Some(s) = self.line(spot, center, p, true, f32::MAX) {
                    out[i] = (p.with_y(s.2 as f32), s);
                    break;
                }
            }
        }
        out
    }
    fn part(&self, spot: Spot) -> u32 {
        self.floor(spot).map_or(0, |f| f.part)
    }
    pub(super) fn path(&self, from: V, to: V, spacing: f32) -> Vec<Way> {
        if !from.is_finite() || !to.is_finite() || from.distance(to) > 3000. {
            return vec![];
        }
        let mesh = self.costs.regions.is_empty()
            && self.costs.parts.is_empty()
            && self.costs.links.is_empty();
        if mesh {
            return match (self.snap(from), self.snap(to)) {
                (Some(a), Some(b)) if a.distance(b) >= 1e-3 => {
                    self.route(a, b, spacing).unwrap_or_default()
                }
                _ => vec![],
            };
        }
        let (Some((start, from)), Some((goal, to))) = (self.nearest(from), self.nearest(to)) else {
            return vec![];
        };
        if from.distance(to) < 1e-3 {
            return vec![];
        }
        let center = |s: Spot| V::new(s.0 as f32 + 0.5, s.2 as f32, s.1 as f32 + 0.5);
        let mut links: HashMap<Spot, Vec<Edge>> = HashMap::default();
        for &(a, b, cost, n) in &self.costs.links {
            if let (Some((s, a)), Some((e, b))) = (self.nearest(a), self.nearest(b))
                && cost.is_finite()
            {
                links.entry(s).or_default().push(Edge {
                    to: e,
                    from: a,
                    at: b,
                    kind: n + 2,
                });
            }
        }
        let guess = |s: Spot| {
            let d = (center(goal) - center(s)).abs();
            let (long, short) = (d.x.max(d.z), d.x.min(d.z));
            (long + short * 0.414_213_57) * self.costs.least
        };
        let key = |v: f32| (v as f64 * 4096.).round() as i64;
        type Node = (f32, Spot, Option<Edge>);
        let mut nodes: HashMap<Spot, Node> = HashMap::default();
        nodes.insert(start, (0., start, None));
        let mut done: HashSet<Spot> = HashSet::default();
        // Of equal routes the one nearest the goal goes first.
        let mut open = BinaryHeap::from([Reverse((key(guess(start)), 0i64, start))]);
        let mut edges = vec![];
        while let Some(Reverse((_, _, here))) = open.pop() {
            if here == goal {
                break;
            }
            if !done.insert(here) {
                continue;
            }
            if done.len() > MOST {
                return vec![];
            }
            let g = nodes[&here].0;
            let mut visit = |to: Spot, cost: f32, edge: Option<Edge>| {
                let g = g + cost;
                if !done.contains(&to) && nodes.get(&to).is_none_or(|n| g < n.0 - 1e-4) {
                    nodes.insert(to, (g, here, edge));
                    let h = guess(to);
                    open.push(Reverse((key(g + h), key(h), to)));
                }
            };
            let mine = self.weight(here);
            for dx in -1..=1 {
                for dz in -1..=1 {
                    if (dx, dz) != (0, 0)
                        && let Some(to) = self.walk(here, dx, dz)
                    {
                        let long = if dx * dz == 0 {
                            1.
                        } else {
                            std::f32::consts::SQRT_2
                        };
                        visit(to, long * (mine + self.weight(to)) * 0.5, None);
                    }
                }
            }
            if self.agent.jump {
                edges.clear();
                for side in SIDES {
                    self.jumps(here, side, &mut edges);
                }
                for e in &edges {
                    let long = (e.to.0 - here.0).abs() + (e.to.1 - here.1).abs();
                    let cost = long as f32 * (mine + self.weight(e.to)) * 0.5 + HOP;
                    visit(e.to, cost, Some(*e));
                }
            }
            for e in links.get(&here).into_iter().flatten() {
                let weight = self.costs.links[e.kind as usize - 2..]
                    .iter()
                    .chain(&self.costs.links)
                    .find(|l| l.3 + 2 == e.kind)
                    .map_or(1., |l| l.2);
                visit(e.to, (e.at - e.from).length() * weight, Some(*e));
            }
        }
        if !nodes.contains_key(&goal) {
            return vec![];
        }
        // Back to the start, as walks with jumps and links between them.
        let mut walks: Vec<(Vec<Spot>, Option<Edge>)> = vec![];
        let (mut at, mut spots) = (goal, vec![goal]);
        while at != start {
            let (_, prev, edge) = nodes[&at];
            if let Some(e) = edge {
                spots.reverse();
                walks.push((std::mem::take(&mut spots), Some(e)));
            }
            spots.push(prev);
            at = prev;
        }
        spots.reverse();
        walks.push((spots, None));
        walks.reverse();
        let mut out = vec![Way {
            at: from,
            kind: 0,
            part: self.part(start),
        }];
        for (i, (spots, edge)) in walks.iter().enumerate() {
            let first = edge.map_or(from, |e| e.at);
            if let Some(e) = edge {
                out.push(Way {
                    at: e.at,
                    kind: e.kind,
                    part: self.part(e.to),
                });
            }
            let next = walks.get(i + 1).and_then(|w| w.1);
            let last = next.map_or(to, |e| e.from);
            // An end on the border of its column stays in it, but a jump can leave from
            // behind the column the search came to.
            let at = |p: V, spot: Spot| {
                let near = |i: i32, v: f32| (v - i as f32 - 0.5).abs() < 0.501;
                if near(spot.0, p.x) && near(spot.1, p.z) {
                    return spot;
                }
                self.spot_at(p).unwrap_or(spot)
            };
            let end = at(last, *spots.last().unwrap());
            let begin = at(first, spots[0]);
            let line = self.widen(&self.taut((first, begin), (last, end), spots));
            for leg in line.windows(2) {
                let (a, b) = (leg[0].0, leg[1].0);
                let long = (b - a).with_y(0.).length();
                if long < 1e-3 {
                    continue;
                }
                let step = spacing.max(0.1);
                let mut d = step;
                while d < long - 1e-3 {
                    let p = a + (b - a) * (d / long);
                    let s = self.line(leg[0].1, a, p, true, f32::MAX);
                    out.push(Way {
                        at: s.map_or(p, |s| p.with_y(s.2 as f32)),
                        kind: 0,
                        part: s.map_or(0, |s| self.part(s)),
                    });
                    d += step;
                }
                out.push(Way {
                    at: b,
                    kind: 0,
                    part: self.part(leg[1].1),
                });
            }
        }
        out
    }
    // Whether a waypoint still has ground near its height with room above it.
    pub(super) fn stands(&self, at: V) -> bool {
        (self.column(cell(at.x), cell(at.z)).iter())
            .any(|f| (f.y as f32 - at.y).abs() < 3. && f.room >= self.agent.height)
    }
}
