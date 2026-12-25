// Routes over the polygons of the navigation mesh, found as the Detour library finds them.

use super::super::navmesh::{self, Corner, TILE, Tile};
use super::{HashMap, LEAP, Rc, RefCell, SIDES, Search, Spot, V, Way, cross, flat, sub};
use parry3d::bounding_volume::BoundingVolume;

// A tile and one of its polygons.
pub(super) type Polygon = ((i32, i32), usize);
// A polygon, or a jump: the tile it was found from and its place there.
#[derive(Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
enum Place {
    // A polygon counts apart for each side of a tile it is entered from.
    On(Polygon, u8),
    Jump((i32, i32), usize),
    // A PathfindingLink or a climb, by its number.
    Link(usize),
}
#[derive(Clone, Copy)]
struct Jump {
    // Half a stud past the edges at either end: what it costs is measured between these.
    leaves: V,
    lands: V,
    start: Polygon,
    end: Polygon,
    // Which ways it goes: from start to end, and back.
    forth: bool,
    back: bool,
}
// A link or a climb that joins the mesh, what a stud of it costs and its kind of waypoint.
pub(super) struct Tie {
    way: Jump,
    cost: f32,
    kind: u32,
}
// A landing: how many columns lie between, its height, and which ways the jump goes.
struct Leap {
    gap: i32,
    y: i32,
    forth: bool,
    back: bool,
}
// The kind of a place a route goes through without telling.
const UNTOLD: u32 = u32::MAX;
// The radius of the agents the mesh is made for.
const MADE_FOR: f32 = 1.;
// What was made so far.
type Made<K, T> = RefCell<HashMap<K, Rc<T>>>;
#[derive(Default)]
pub(super) struct Mesh {
    tiles: Made<(i32, i32), Tile>,
    jumps: Made<(i32, i32), Vec<Jump>>,
    // The jumps at each polygon of a tile, in the order Detour goes through them.
    links: Made<(i32, i32), HashMap<usize, Vec<Place>>>,
    beside: Made<Polygon, Vec<Beside>>,
}
// Detour rounds the boxes it looks for polygons with outwards to even and odd steps, counted
// from its lowest height. Studio's answers fit an odd one.
const BASE: i32 = 1;
// Whether such a box around a height reaches a polygon between two heights.
fn meets(y: f32, reach: f32, lo: i32, hi: i32) -> bool {
    let from = ((y - reach).floor() as i32 + BASE) & !1;
    let to = ((y + reach).floor() as i32 + BASE + 1) | 1;
    from <= hi + BASE && to >= lo + BASE
}
// How far a place is from a polygon as Detour counts it, squared: over one, a climb up or
// down is nothing.
fn far_from(over: bool, off: f32, up: f32) -> f32 {
    if over {
        (up.abs() - 1.).max(0.).powi(2)
    } else {
        off * off + up * up
    }
}
impl Mesh {
    // Drops what was made of the ground between two columns, and what leads there.
    pub(super) fn forget(&mut self, from: (i32, i32), to: (i32, i32)) {
        // How far a tile looks beyond its own columns.
        const NEAR: i32 = 4;
        let tile = |v: i32| v.div_euclid(TILE);
        let (a, b) = ((from.0 - NEAR, from.1 - NEAR), (to.0 + NEAR, to.1 + NEAR));
        let (a, b) = ((tile(a.0), tile(a.1)), (tile(b.0), tile(b.1)));
        let away = |t: &(i32, i32), by: i32| {
            t.0 < a.0 - by || t.0 > b.0 + by || t.1 < a.1 - by || t.1 > b.1 + by
        };
        self.tiles.get_mut().retain(|t, _| away(t, 0));
        // Those of the tiles around may lead into it.
        self.jumps.get_mut().retain(|t, _| away(t, 1));
        self.links.get_mut().retain(|t, _| away(t, 1));
        self.beside.get_mut().retain(|p, _| away(&p.0, 1));
    }
}
// A polygon next to another: which side of a tile lies between them, the side of the
// polygon they share and what they share of it, its left end first.
#[derive(Clone, Copy)]
struct Beside {
    to: Polygon,
    crossed: u8,
    edge: usize,
    left: V,
    right: V,
}
struct Node {
    at: V,
    cost: f32,
    total: f32,
    back: Option<Place>,
    // The side it was entered over, its left end first.
    side: (V, V),
    shut: bool,
}

// The open places, least first. Detour's own heap, as its order settles which of two ways
// that cost the same is taken.
#[derive(Default)]
struct Open(Vec<(f32, Place)>);
impl Open {
    fn rise(&mut self, mut i: usize, node: (f32, Place)) {
        while i > 0 && self.0[(i - 1) / 2].0 > node.0 {
            self.0[i] = self.0[(i - 1) / 2];
            i = (i - 1) / 2;
        }
        self.0[i] = node;
    }
    // Puts one in, or moves it to a lower total.
    fn put(&mut self, total: f32, place: Place) {
        let i = (self.0.iter().position(|n| n.1 == place)).unwrap_or(self.0.len());
        if i == self.0.len() {
            self.0.push((total, place));
        }
        self.rise(i, (total, place));
    }
    fn pop(&mut self) -> Option<Place> {
        let last = self.0.pop()?;
        let Some(&first) = self.0.first() else {
            return Some(last.1);
        };
        let mut i = 0;
        let mut child = 1;
        while child < self.0.len() {
            if child + 1 < self.0.len() && self.0[child].0 > self.0[child + 1].0 {
                child += 1;
            }
            self.0[i] = self.0[child];
            i = child;
            child = i * 2 + 1;
        }
        self.rise(i, last);
        Some(first.1)
    }
}

// Whether a point lies between two others, seen from above.
fn on_line(p: V, a: V, b: V) -> bool {
    nearest_on(p, a, b).0 < 1e-6
}
// How far off a stretch a point is, squared and seen from above, and the place on it nearest.
fn nearest_on(p: V, a: V, b: V) -> (f32, V) {
    let (d, e) = ((b - a).with_y(0.), (p - a).with_y(0.));
    let t = (d.dot(e) / d.length_squared().max(1e-9)).clamp(0., 1.);
    (e.distance_squared(d * t), a.lerp(b, t))
}
// The string between two points pulled tight through the sides on its way.
// With each comes the side it lies on.
fn pull(from: V, to: V, mut sides: Vec<(V, V)>) -> Vec<(V, usize)> {
    sides.push((to, to));
    let turn = |a: V, b: V, c: V| cross(sub(flat(c), flat(a)), sub(flat(b), flat(a)));
    let equal = |a: V, b: V| a.with_y(0.).distance_squared(b.with_y(0.)) < 1e-6;
    // Whether a corner straight ahead lies farther on than where the way goes next.
    let past = |a: V, corner: V, next: V| {
        turn(a, corner, next) == 0.
            && a.distance_squared(corner.with_y(a.y)) > a.distance_squared(next.with_y(a.y))
    };
    let mut out = vec![(from, 0)];
    let (mut apex, mut l, mut r) = (from, from, from);
    let (mut li, mut ri) = (0, 0);
    let mut i = 0;
    while i < sides.len() {
        let (left, right) = sides[i];
        // One that starts on a side is past it.
        if i == 0 && sides.len() > 1 && on_line(from, left, right) {
            i += 1;
            continue;
        }
        if turn(apex, r, right) <= 0. {
            if equal(apex, r) || turn(apex, l, right) > 0. || past(apex, l, right) {
                (r, ri) = (right, i);
            } else {
                (apex, i) = (l, li);
                out.push((apex, i));
                (l, r, ri) = (apex, apex, i);
                i += 1;
                continue;
            }
        }
        if turn(apex, l, left) >= 0. {
            if equal(apex, l) || turn(apex, r, left) <= 0. {
                (l, li) = (left, i);
            } else {
                (apex, i) = (r, ri);
                out.push((apex, i));
                (l, r, li) = (apex, apex, i);
                i += 1;
                continue;
            }
        }
        i += 1;
    }
    out.push((to, sides.len() - 1));
    out.dedup_by(|a, b| equal(a.0, b.0));
    if out.len() < 2 {
        out.push((to, sides.len() - 1));
    }
    out
}

impl Search<'_> {
    fn floors(&self, x: i32, z: i32) -> Vec<navmesh::Floor> {
        let column = self.column(x, z);
        column.iter().map(|f| (f.y, f.room, f.area)).collect()
    }
    // What a stud over a polygon costs, or nothing where the agent may not go.
    fn price(&self, (at, i): Polygon) -> Option<f32> {
        let cost = self.costs.of(self.tile(at).areas[i]);
        cost.is_finite().then_some(cost)
    }
    fn tile(&self, at: (i32, i32)) -> Rc<Tile> {
        if let Some(t) = self.mesh.tiles.borrow().get(&at) {
            return t.clone();
        }
        let floors = |x: i32, z: i32| self.floors(x, z);
        let tile = Tile::new(at.0 * TILE, at.1 * TILE, self.agent.height, floors);
        let tile = Rc::new(tile);
        self.mesh.tiles.borrow_mut().insert(at, tile.clone());
        tile
    }
    // A place on a polygon moved over the mesh, as Detour's moveAlongSurface does: through
    // the sides that lie on the way to where it is wanted, else to the nearest edge.
    fn moved(&self, polygon: Polygon, at: V, to: V) -> Option<V> {
        let middle = (at + to) * 0.5;
        let reach = (at - to).with_y(0.).length() * 0.5 + 0.001;
        let mut best = (f32::MAX, at);
        let mut seen = vec![polygon];
        let mut next = 0;
        while let Some(&(tile, i)) = seen.get(next) {
            next += 1;
            let mesh = self.tile(tile);
            if mesh.holds(i, to.x, to.z) {
                return None;
            }
            let beside = self.beside_polygon((tile, i));
            let p = &mesh.polygons[i];
            let point = |i: usize| {
                let c = mesh.corners[p[i % p.len()]];
                V::new(c.x as f32, c.y as f32, c.z as f32)
            };
            for j in 0..p.len() {
                let (a, b) = (point(j), point(j + 1));
                if !beside.iter().any(|b| b.edge == j) {
                    let (off, on) = nearest_on(to, a, b);
                    if off < best.0 {
                        best = (off, on);
                    }
                } else if nearest_on(middle, a, b).0 <= reach * reach {
                    for b in beside.iter().filter(|b| b.edge == j) {
                        if !seen.contains(&b.to) {
                            seen.push(b.to);
                        }
                    }
                }
            }
        }
        Some(best.1)
    }
    // A place moved away from an edge. If that takes it off the mesh, it goes halfway to
    // the nearest place it can reach.
    fn pushed(&self, polygon: Option<Polygon>, at: V, by: V) -> V {
        let to = at + by;
        let on = polygon.and_then(|p| self.moved(p, at, to));
        on.map_or(to, |c| {
            let on = (at + c) * 0.5;
            // A column holds its low sides only, so along its high ones it finds no ground.
            let column = |v: f32| (v + 0.001).floor() as i32;
            let (x, z) = (column(on.x), column(on.z));
            let near =
                |f: &super::Floor| f.room >= self.agent.height && (f.y as f32 - on.y).abs() <= 2.;
            if self.column(x, z).iter().any(near) {
                on
            } else {
                at
            }
        })
    }
    // The polygon under or over a point, the nearest in height of those there.
    fn polygon(&self, at: V) -> Option<Polygon> {
        let near = |v: f32| (v / TILE as f32).floor() as i32;
        let mut best: Option<(f32, Polygon)> = None;
        // The tile it is in first, then those within reach.
        let own = (near(at.x), near(at.z));
        let mut tiles = vec![own];
        for tx in near(at.x - 2.)..=near(at.x + 2.) {
            for tz in near(at.z - 2.)..=near(at.z + 2.) {
                if (tx, tz) != own {
                    tiles.push((tx, tz));
                }
            }
        }
        for t in tiles {
            let tile = self.tile(t);
            for i in tile.order.iter().copied() {
                let least = tile.beyond(i, at.x, at.z);
                if least > 2. || best.is_some_and(|b| least * 100. >= b.0) {
                    continue;
                }
                let (off, y) = tile.over(i, at.x, at.z);
                let d = off * 100. + (y - at.y).abs();
                if off <= 2. && best.is_none_or(|b| d < b.0) {
                    best = Some((d, (t, i)));
                }
            }
        }
        best.map(|b| b.1)
    }
    // The place on the mesh nearest a point, as the Detour library tells: a floor over or
    // under it counts from some way up or down only, one beside it from where it is.
    pub(super) fn snap(&self, at: V) -> Option<(V, Polygon)> {
        const SIDE: f32 = 60.;
        const NEAR: f32 = 7.;
        let tile = |v: f32| (v / TILE as f32).floor() as i32;
        let mut tiles = vec![];
        for x in tile(at.x - SIDE)..=tile(at.x + SIDE) {
            for z in tile(at.z - SIDE)..=tile(at.z + SIDE) {
                let side = TILE as f32;
                let off = |v: f32, t: i32| {
                    let from = t as f32 * side;
                    (from - v).max(v - from - side).max(0.)
                };
                tiles.push((off(at.x, x).hypot(off(at.z, z)), (x, z)));
            }
        }
        tiles.sort_by(|a, b| a.0.total_cmp(&b.0));
        let mut best: Option<(f32, V, Polygon)> = None;
        for (off, t) in tiles {
            if off > SIDE || best.is_some_and(|b| off >= b.0) {
                break;
            }
            let tile = self.tile(t);
            for i in tile.order.iter().copied() {
                let least = tile.beyond(i, at.x, at.z);
                if least > SIDE || best.is_some_and(|b| least >= b.0 && least > 0.) {
                    continue;
                }
                let (off, on) = tile.nearest(i, at.x, at.z);
                let up = (on.1 - at.y).abs();
                let d = if tile.holds(i, at.x, at.z) {
                    (up - NEAR).max(0.)
                } else {
                    off.hypot(up)
                };
                let near = off <= SIDE && up < 100. && best.is_none_or(|b| d < b.0);
                if near && self.price((t, i)).is_some() {
                    best = Some((d, V::new(on.0, on.1, on.2), (t, i)));
                }
            }
        }
        best.map(|b| (b.1, b.2))
    }
    fn height(&self, at: V) -> f32 {
        (self.polygon(at)).map_or(at.y, |(t, i)| self.tile(t).over(i, at.x, at.z).1)
    }
    // Whether a side with nothing beside it is a wall: something rises there. To an agent
    // wider than the mesh was made for, ground going on level without joining is one too.
    fn walled(&self, a: V, b: V) -> bool {
        let p = (a + b) * 0.5 + V::new(a.z - b.z, 0., b.x - a.x).normalize_or_zero() * 0.5;
        let y = p.y.round() as i32;
        let column = self.column(super::cell(p.x), super::cell(p.z));
        let open = |f: &super::Floor| f.y <= y + 1 && f.room > y + 1 - f.y;
        let rises = !column.iter().any(open) && column.iter().any(|f| f.y > y + 1);
        rises || self.radius > MADE_FOR && column.iter().any(|f| (y..=y + 1).contains(&f.y))
    }
    // Whether a polygon is too narrow for the agent to come in over one side and go on over
    // another. As Studio has it, the room is from halfway along the sides on the left to
    // halfway along those on the right. It counts where the sides next to the one it came
    // in over are walls: where one is open, or the ground falls away there, there is room.
    // Where sides further on are open, Studio compares with whole studs of the radius.
    fn narrow(&self, (at, i): Polygon, came: usize, goes: usize) -> bool {
        let tile = self.tile(at);
        let p = &tile.polygons[i];
        let n = p.len();
        let beside = self.beside_polygon((at, i));
        let point = |i: usize| {
            let c = tile.corners[p[i % n]];
            V::new(c.x as f32, c.y as f32, c.z as f32)
        };
        let wall =
            |j: usize| !beside.iter().any(|b| b.edge == j) && self.walled(point(j), point(j + 1));
        let mut least = self.radius;
        // The middle between the ends of the sides from one to the other.
        let mut middle = |from: usize, to: usize| {
            let first = (from + 1) % n;
            let next = if from == came {
                first
            } else {
                (to + n - 1) % n
            };
            if first != to && !wall(next) {
                return None;
            }
            let mut j = first;
            while j != to {
                if !wall(j) {
                    least = self.radius.floor();
                }
                j = (j + 1) % n;
            }
            Some((point(first) + point(to)) * 0.5)
        };
        let (Some(a), Some(b)) = (middle(came, goes), middle(goes, came)) else {
            return false;
        };
        (a - b).length() < least * 2. - 1e-3
    }
    // The side of a polygon a stretch lies on.
    fn edge(&self, (at, i): Polygon, side: (V, V)) -> Option<usize> {
        let tile = self.tile(at);
        let p = &tile.polygons[i];
        let point = |i: usize| {
            let c = tile.corners[p[i % p.len()]];
            V::new(c.x as f32, c.y as f32, c.z as f32)
        };
        (0..p.len()).find(|j| {
            let (a, b) = (point(*j), point(j + 1));
            on_line(side.0, a, b) && on_line(side.1, a, b)
        })
    }
    // The side of a polygon nearest a point, seen from above.
    fn side_nearest(&self, (at, i): Polygon, p: V) -> usize {
        let tile = self.tile(at);
        let q = &tile.polygons[i];
        let point = |i: usize| {
            let c = tile.corners[q[i % q.len()]];
            V::new(c.x as f32, 0., c.z as f32)
        };
        let off = |i: usize| nearest_on(p, point(i), point(i + 1)).0;
        (0..q.len())
            .min_by(|a, b| off(*a).total_cmp(&off(*b)))
            .unwrap_or(0)
    }
    fn beside_polygon(&self, polygon: Polygon) -> Rc<Vec<Beside>> {
        if let Some(b) = self.mesh.beside.borrow().get(&polygon) {
            return b.clone();
        }
        let out = Rc::new(self.find_beside(polygon));
        self.mesh.beside.borrow_mut().insert(polygon, out.clone());
        out
    }
    fn find_beside(&self, (at, i): Polygon) -> Vec<Beside> {
        let tile = self.tile(at);
        let p = &tile.polygons[i];
        let point = |c: Corner| V::new(c.x as f32, c.y as f32, c.z as f32);
        let mut out = vec![];
        for j in 0..p.len() {
            let (a, b) = (p[j], p[(j + 1) % p.len()]);
            let (from, to) = (point(tile.corners[a]), point(tile.corners[b]));
            let shares =
                |q: &Vec<usize>| (0..q.len()).any(|k| (q[(k + 1) % q.len()], q[k]) == (a, b));
            if let Some(k) = (tile.polygons.iter()).position(shares) {
                out.push(Beside {
                    to: (at, k),
                    crossed: 0,
                    edge: j,
                    left: from,
                    right: to,
                });
                continue;
            }
            for ((dx, dz), crossed) in SIDES.into_iter().zip([0, 2, 1, 3]) {
                // The line this tile shares with the next one.
                let line = if dx + dz > 0 { 1 } else { 0 };
                let on = |c: V| {
                    if dx != 0 {
                        c.x == ((at.0 + line) * TILE) as f32
                    } else {
                        c.z == ((at.1 + line) * TILE) as f32
                    }
                };
                if !on(from) || !on(to) {
                    continue;
                }
                let along = |c: V| if dx != 0 { c.z } else { c.x };
                let next = (at.0 + dx, at.1 + dz);
                let other = self.tile(next);
                for (k, q) in other.polygons.iter().enumerate() {
                    for l in 0..q.len() {
                        let c = point(other.corners[q[l]]);
                        let d = point(other.corners[q[(l + 1) % q.len()]]);
                        if !on(c) || !on(d) {
                            continue;
                        }
                        let (lo, hi) = (
                            along(from).min(along(to)).max(along(c).min(along(d))),
                            along(from).max(along(to)).min(along(c).max(along(d))),
                        );
                        if hi - lo < 0.01 {
                            continue;
                        }
                        let share =
                            |a: V, b: V, v: f32| a.lerp(b, (v - along(a)) / (along(b) - along(a)));
                        let off = |v: f32| share(from, to, v).y - share(c, d, v).y;
                        // Detour lets borders join up to twice the climb, or where they cross.
                        let (u, v) = (off(lo), off(hi));
                        if u.abs() > 2.01 && v.abs() > 2.01 && u * v > 0. {
                            continue;
                        }
                        // Detour keeps a border's ends as bytes along the side.
                        let kept = |v: f32| {
                            let part = (v - along(from)) / (along(to) - along(from));
                            let byte = (part.clamp(0., 1.) * 255.).floor() / 255.;
                            along(from) + (along(to) - along(from)) * byte
                        };
                        let (lo, hi) = (kept(lo), kept(hi));
                        let (s, e) = if along(from) < along(to) {
                            (lo, hi)
                        } else {
                            (hi, lo)
                        };
                        out.push(Beside {
                            to: (next, k),
                            crossed,
                            edge: j,
                            left: share(from, to, s),
                            right: share(from, to, e),
                        });
                    }
                }
            }
        }
        out
    }
    // The jumps from an edge toward +x or +z, as seen in Studio on 2026-12-23. It looks for
    // them only that way, and most go both ways: over up to 6 studs to land level, fewer
    // the more the ends differ in height. What it meets first below ends the search for
    // landings below, while higher ones are found past it.
    fn leaps(&self, (x, z, y): Spot, (dx, dz): (i32, i32)) -> Vec<Leap> {
        let mut out = vec![];
        let Some(here) = self.floor((x, z, y)) else {
            return out;
        };
        let tall = self.agent.height;
        let apex = LEAP + tall;
        // How far apart the ends of a jump up may be.
        let reach = |rise: i32| match rise {
            0 => LEAP,
            1..=3 => LEAP - rise,
            4..=LEAP => 3,
            _ => -1,
        };
        let (mut solid, mut lower, mut peak) = (0, false, y);
        for gap in 0..=LEAP {
            let (a, b) = (x + dx * (gap + 1), z + dz * (gap + 1));
            let column = self.column(a, b);
            let ground = column.iter().find(|f| f.y <= y + LEAP);
            if let Some(f) = ground {
                let rise = f.y - y;
                let (forth, back) = if rise < 0 {
                    // A drop only needs room to fall.
                    let up = gap <= reach(-rise) && f.room >= apex && here.room >= tall;
                    (!lower && f.room >= tall - rise, !lower && up)
                } else {
                    let near = gap <= reach(rise);
                    let up = here.room >= apex && f.room >= tall;
                    let down = if rise > 0 {
                        here.room >= tall + rise
                    } else {
                        f.room >= apex && here.room >= tall
                    };
                    (near && up, near && down)
                };
                // Coming back it has to rise over the same things.
                let back = back && peak <= f.y + LEAP;
                peak = peak.max(f.y);
                if forth || back {
                    let y = f.y;
                    out.push(Leap {
                        gap,
                        y,
                        forth,
                        back,
                    });
                }
                // Something high between lets it land lower once more.
                lower = rise < 0 || lower && rise <= 1;
                // Level ground ends it: a longer jump starts nearer.
                if (-1..=1).contains(&rise) {
                    break;
                }
                solid += i32::from(rise > 1);
            }
            // It has to pass over what is in the way, below what hangs there.
            let clear = match ground {
                Some(f) => f.room >= (apex + y - f.y).max(tall),
                None => column.is_empty() || self.bottom(a, b) >= y + apex,
            };
            if !clear || here.room < apex || solid > 4 {
                break;
            }
        }
        out
    }
    fn jumps_of(&self, tile: (i32, i32)) -> Rc<Vec<Jump>> {
        if let Some(j) = self.mesh.jumps.borrow().get(&tile) {
            return j.clone();
        }
        let mut out = vec![];
        let floors = |x: i32, z: i32| self.floors(x, z);
        let (x, z) = (tile.0 * TILE, tile.1 * TILE);
        let edges = navmesh::edges(x, z, LEAP + 1, self.agent.height, floors);
        let place: HashMap<_, _> = edges.iter().enumerate().map(|(i, e)| (*e, i)).collect();
        for (i, &(x, z, y, dir)) in edges.iter().enumerate() {
            if (x.div_euclid(TILE), z.div_euclid(TILE)) != tile {
                continue;
            }
            let (dx, dz) = navmesh::AROUND[dir];
            let along = V::new(dx as f32, 0., dz as f32);
            let leaves = V::new(x as f32 + 0.5, y as f32, z as f32 + 0.5);
            // Ground too small to be on the mesh has no polygon.
            let on = |at: V| {
                let t = (
                    (at.x / TILE as f32).floor() as i32,
                    (at.z / TILE as f32).floor() as i32,
                );
                let tile = self.tile(t);
                let mut best: Option<(f32, V, usize)> = None;
                for &i in &tile.order {
                    let (lo, hi) = tile.heights(i);
                    if !tile.may_hold(i, at.x, at.z) || !meets(at.y, 1., lo, hi) {
                        continue;
                    }
                    let (off, y) = tile.over(i, at.x, at.z);
                    if off >= 1e-3 {
                        continue;
                    }
                    let d = far_from(tile.holds(i, at.x, at.z), off, y - at.y);
                    if best.is_none_or(|b| d < b.0) {
                        best = Some((d, at.with_y(y), i));
                    }
                }
                best.map(|b| (b.1, (t, b.2)))
            };
            // As in Detour its ends are on the mesh, not on the ground it was made for.
            let Some((leaves, start)) = on(leaves).filter(|p| p.1.0 == tile) else {
                continue;
            };
            for l in self.leaps((x, z, y), (dx, dz)) {
                let far = l.gap + 1;
                // One that may go both ways is only looked for from the edge walked first.
                // Outlines that lie outside the tile are not walked.
                let facing = (x + dx * far, z + dz * far, l.y, (dir + 2) & 3);
                if l.y >= y - LEAP && place.get(&facing).is_none_or(|e| *e < i) {
                    continue;
                }
                let lands = (leaves + along * far as f32).with_y(l.y as f32);
                let Some((lands, end)) = on(lands) else {
                    continue;
                };
                out.push(Jump {
                    leaves,
                    lands,
                    start,
                    end,
                    forth: l.forth,
                    back: l.back,
                });
            }
        }
        let out = Rc::new(out);
        self.mesh.jumps.borrow_mut().insert(tile, out.clone());
        out
    }
    // The jumps from or to the polygons of a tile. Detour goes through links from the last
    // one made to the first, and it makes those at the far ends after those at the near.
    fn links_of(&self, tile: (i32, i32)) -> Rc<HashMap<usize, Vec<Place>>> {
        if let Some(l) = self.mesh.links.borrow().get(&tile) {
            return l.clone();
        }
        let mut out: HashMap<usize, Vec<Place>> = HashMap::default();
        for from in [(tile.0 - 1, tile.1), (tile.0, tile.1 - 1), tile] {
            for (i, j) in self.jumps_of(from).iter().enumerate().rev() {
                if j.back && j.end.0 == tile {
                    out.entry(j.end.1).or_default().push(Place::Jump(from, i));
                }
            }
        }
        for (i, j) in self.jumps_of(tile).iter().enumerate().rev() {
            if j.forth {
                out.entry(j.start.1).or_default().push(Place::Jump(tile, i));
            }
        }
        let out = Rc::new(out);
        self.mesh.links.borrow_mut().insert(tile, out.clone());
        out
    }
    // The links whose ends both lie on the mesh. As in Studio the first end has to be within
    // a stud of the ground, the second within two whole studs, and neither past an edge.
    fn ties(&self) -> &[Tie] {
        self.ties.get_or_init(|| {
            let mut out = vec![];
            let mut tie = |from: V, to: V, back: bool, cost: f32, kind: usize| {
                let first = self.under(from, |up| up.abs() <= 1.);
                let second = self.under(to, |up| (-2. ..3.).contains(&up));
                if let (Some((a, start)), Some((b, end))) = (first, second)
                    && cost.is_finite()
                {
                    let way = Jump {
                        leaves: a,
                        lands: b,
                        start,
                        end,
                        forth: true,
                        back,
                    };
                    let kind = kind as u32 + 2;
                    out.push(Tie { way, cost, kind });
                }
            };
            for (n, l) in self.costs.links.iter().enumerate() {
                tie(l.from, l.to, l.both, l.cost, n);
            }
            for (from, to) in self.climbs() {
                tie(from, to, false, self.costs.climb, self.costs.links.len());
            }
            out
        })
    }
    // Where trusses can be climbed: at each column of one, from 2 studs before it up to its
    // middle. It has to go up at least 7 studs and begin no more than 2 over the ground.
    // Other ground from 2 studs above its foot to 1 above its top rules it out, when it
    // lies 2 to 4 columns before the truss and no more than 2 to the side.
    fn climbs(&self) -> Vec<(V, V)> {
        let mut runs: std::collections::BTreeMap<(i32, i32), Vec<(i32, i32)>> = Default::default();
        // Whether a line through the middle of a column hits a truss, along x and along z.
        let mut met: HashMap<(i32, i32), (bool, bool)> = HashMap::default();
        for body in (self.costs.trusses.iter()).filter_map(|id| self.world.parts.get(id)) {
            let (a, b) = super::around(body);
            for x in a.0..=b.0 {
                for z in a.1..=b.1 {
                    if body.bounds.intersects(&super::column_at(x, z)) {
                        let fills = super::heights(body, x, z);
                        runs.entry((x, z)).or_default().extend(fills);
                        let (lo, hi) = (body.bounds.mins, body.bounds.maxs);
                        let in_it = |v: i32, lo: f32, hi: f32| {
                            (lo + super::EDGE..hi - super::EDGE).contains(&(v as f32 + 0.5))
                        };
                        let met = met.entry((x, z)).or_insert((false, false));
                        met.0 |= in_it(z, lo.z, hi.z);
                        met.1 |= in_it(x, lo.x, hi.x);
                    }
                }
            }
        }
        for all in runs.values_mut() {
            all.sort_unstable();
            // Trusses on top of each other are one.
            all.dedup_by(|b, a| {
                let on = b.0 <= a.1;
                if on {
                    a.1 = a.1.max(b.1);
                }
                on
            });
        }
        let mut out = vec![];
        for ((x, z), all) in &runs {
            for &(lo, hi) in all {
                for (dx, dz) in SIDES {
                    let met = met[&(*x, *z)];
                    if !(if dx != 0 { met.0 } else { met.1 }) {
                        continue;
                    }
                    let (a, b) = (x + dx, z + dz);
                    let foot = (self.column(a, b).iter())
                        .find(|f| (0..=2).contains(&(lo - f.y)) && f.room > hi - f.y)
                        .map(|f| f.y);
                    let Some(y) = foot.filter(|y| hi - y > LEAP) else {
                        continue;
                    };
                    let taken = (2..=4).any(|k| {
                        (-2..=2).any(|s| {
                            let (a, b) = (x + dx * k + dz * s, z + dz * k + dx * s);
                            let between = (y + 2) as f32 - 0.5..(hi + 1) as f32 + 0.5;
                            self.lies(a, b, between)
                        })
                    });
                    if !taken {
                        let at = |k: f32, y: i32| {
                            let (dx, dz) = (dx as f32 * k, dz as f32 * k);
                            V::new(*x as f32 + 0.5 + dx, y as f32, *z as f32 + 0.5 + dz)
                        };
                        out.push((at(2.5, y), at(0., hi)));
                    }
                }
            }
        }
        out
    }
    // Whether the mesh has a polygon over or under a place, by the heights of its corners.
    fn near(&self, at: V) -> bool {
        let t = (
            (at.x / TILE as f32).floor() as i32,
            (at.z / TILE as f32).floor() as i32,
        );
        let tile = self.tile(t);
        (0..tile.polygons.len()).any(|i| {
            let (lo, hi) = tile.heights(i);
            tile.may_hold(i, at.x, at.z)
                && meets(at.y, 1., lo, hi)
                && tile.over(i, at.x, at.z).0 < 1e-3
        })
    }
    // Whether the mesh covers the middle of a column between two heights.
    fn lies(&self, x: i32, z: i32, between: std::ops::Range<f32>) -> bool {
        let tile = self.tile((x.div_euclid(TILE), z.div_euclid(TILE)));
        let at = (x as f32 + 0.5, z as f32 + 0.5);
        let mut near = (0..tile.polygons.len()).filter(|i| tile.may_hold(*i, at.0, at.1));
        near.any(|i| {
            let (off, y) = tile.over(i, at.0, at.1);
            off < 1e-3 && between.contains(&y)
        })
    }
    // The polygon right under a point that is far enough up or down, and the place on it.
    fn under(&self, at: V, near: impl Fn(f32) -> bool) -> Option<(V, Polygon)> {
        let t = |v: f32| (v / TILE as f32).floor() as i32;
        let t = (t(at.x), t(at.z));
        let tile = self.tile(t);
        let over = (tile.order.iter().copied())
            .filter(|i| tile.may_hold(*i, at.x, at.z))
            .map(|i| (i, tile.over(i, at.x, at.z)))
            .filter(|(_, (off, _))| *off < 1e-3)
            .filter(|(i, (_, y))| near(at.y - y) && self.price((t, *i)).is_some());
        let far = |&(i, (off, y)): &(usize, (f32, f32))| {
            far_from(tile.holds(i, at.x, at.z), off, y - at.y)
        };
        let best = over.min_by(|a, b| far(a).total_cmp(&far(b)))?;
        Some((at.with_y(best.1.1), (t, best.0)))
    }
    // A jump or link, by its place.
    fn leap(&self, place: Place) -> Option<Jump> {
        match place {
            Place::On(..) => None,
            Place::Jump(tile, i) => Some(self.jumps_of(tile)[i]),
            Place::Link(n) => Some(self.ties()[n].way),
        }
    }
    // The shortest way over the polygons: costs run from the middle of one side to the
    // middle of the next, so what it picks is not always the shortest there is.
    fn over_polygons(
        &self,
        (from, start): (V, Polygon),
        (to, goal): (V, Polygon),
    ) -> Option<Vec<(Place, (V, V))>> {
        let first = Place::On(start, 0);
        // The polygon of a place, unless it is a jump.
        let on = |p: Place| match p {
            Place::On(p, _) => Some(p),
            _ => None,
        };
        let there = |p: Place| on(p) == Some(goal);
        // Scaled by the least cost there is a guess is never more than what is left, but as
        // in Studio nothing is scaled by a cost of zero.
        let least = Some(self.costs.least).filter(|c| *c > 0.).unwrap_or(1.);
        let guess = |at: V| at.distance(to) * 0.999 * least;
        let mut nodes: HashMap<Place, Node> = HashMap::default();
        nodes.insert(
            first,
            Node {
                at: from,
                cost: 0.,
                total: guess(from),
                back: None,
                side: (from, from),
                shut: false,
            },
        );
        let mut open = Open::default();
        open.put(guess(from), first);
        let mut next: Vec<(Place, V, V)> = vec![];
        let end = loop {
            let here = open.pop()?;
            let node = nodes.get_mut(&here)?;
            node.shut = true;
            if there(here) {
                break here;
            }
            let (at, cost, back, over) = (node.at, node.cost, node.back, node.side);
            next.clear();
            match here {
                Place::On(p, _) => {
                    if self.agent.jump && self.costs.jump.is_finite() {
                        let links = self.links_of(p.0);
                        for link in links.get(&p.1).into_iter().flatten() {
                            if let Place::Jump(tile, i) = *link {
                                let j = self.jumps_of(tile)[i];
                                let at = if j.start == p { j.leaves } else { j.lands };
                                next.push((*link, at, at));
                            }
                        }
                    }
                    // The last link made comes first.
                    for (n, l) in self.ties().iter().enumerate().rev() {
                        let l = l.way;
                        if l.back && l.end == p {
                            next.push((Place::Link(n), l.lands, l.lands));
                        }
                        if l.start == p {
                            next.push((Place::Link(n), l.leaves, l.leaves));
                        }
                    }
                    // The side it came in over.
                    let came = (back.and_then(on))
                        .filter(|_| over.0 != over.1)
                        .and_then(|_| self.edge(p, over));
                    let walked = matches!(back, Some(Place::On(..)));
                    // A jump counts as coming and going over the side nearest it.
                    let came = match back {
                        Some(Place::Jump(..) | Place::Link(_)) => {
                            Some(self.side_nearest(p, over.0))
                        }
                        _ => came,
                    };
                    let narrow =
                        |goes: usize| came.is_some_and(|c| c != goes && self.narrow(p, c, goes));
                    next.retain(|n| !narrow(self.side_nearest(p, n.1)));
                    for b in self.beside_polygon(p).iter() {
                        // It never walks on over the side it walked in over.
                        let again = walked && came == Some(b.edge);
                        if !again && !narrow(b.edge) {
                            next.push((Place::On(b.to, b.crossed), b.left, b.right));
                        }
                    }
                }
                Place::Jump(..) | Place::Link(_) => {
                    let j = self.leap(here)?;
                    // It goes on to the end it was not entered at.
                    next.push((Place::On(j.end, 0), j.lands, j.lands));
                    next.push((Place::On(j.start, 0), j.leaves, j.leaves));
                }
            }
            for &(n, a, b) in &next {
                if back.is_some_and(|b| b == n || on(b).is_some() && on(b) == on(n)) {
                    continue;
                }
                // It keeps the place it was first entered at.
                let place = nodes.get(&n).map_or((a + b) * 0.5, |n| n.at);
                let price = |p: Place| match p {
                    Place::On(p, _) => self.price(p),
                    Place::Jump(..) => Some(self.costs.jump),
                    Place::Link(n) => Some(self.ties()[n].cost),
                };
                let (Some(mine), Some(its)) = (price(here), price(n)) else {
                    continue;
                };
                let step = cost + at.distance(place) * mine;
                let (cost, rest) = if there(n) {
                    (step + place.distance(to) * its, 0.)
                } else {
                    (step, guess(place))
                };
                let total = cost + rest;
                if nodes.get(&n).is_some_and(|n| total >= n.total) {
                    continue;
                }
                nodes.insert(
                    n,
                    Node {
                        at: place,
                        cost,
                        total,
                        back: Some(here),
                        side: (a, b),
                        shut: false,
                    },
                );
                open.put(total, n);
            }
        };
        let mut out = vec![];
        let mut at = end;
        while let Some(back) = nodes[&at].back {
            out.push((at, nodes[&at].side));
            at = back;
        }
        out.reverse();
        Some(out)
    }
    // A route as waypoints, its bends pushed off the corners.
    pub(super) fn route(
        &self,
        (from, start): (V, Polygon),
        (to, goal): (V, Polygon),
        spacing: f32,
    ) -> Option<Vec<Way>> {
        let places = self.over_polygons((from, start), (to, goal))?;
        let out = RefCell::new(vec![]);
        let add = |p: V, kind: u32, area: u32| {
            let at = p.with_y(self.height(p));
            out.borrow_mut().push(Way { at, kind, area });
            at
        };
        // The way between two places, and the points it is listed to begin and end at.
        let walk = |way: (V, V),
                    ends: (V, V),
                    sides: Vec<(V, V)>,
                    on: Vec<Polygon>,
                    (leapt, kind): (Option<V>, u32)| {
            let pulled = pull(way.0, way.1, sides);
            let mut line: Vec<V> = pulled.iter().map(|p| p.0).collect();
            // The first bend after a jump turns from where the jump began.
            line[0] = leapt.unwrap_or(line[0]);
            // The area of the polygon entered over a side, counted from 1.
            let area = |i: usize| {
                let (tile, p) = on[i.min(on.len() - 1)];
                self.tile(tile).areas[p]
            };
            let entered = |i: usize| if i == 0 { 0 } else { pulled[i].1 + 1 };
            let told = kind != UNTOLD;
            let mut at = ends.0;
            if told {
                at = add(at, kind, area(0));
            }
            for i in 1..line.len() {
                let polygon = on.get(entered(i)).copied();
                let mut bends = vec![ends.1];
                if i + 1 < line.len() {
                    let way = |a: V, b: V| (b - a).with_y(0.).normalize_or_zero();
                    let (into, out) = (way(line[i - 1], line[i]), way(line[i], line[i + 1]));
                    let turn = into - out;
                    // A corner passed without turning counts as one on the same side always.
                    let away = if turn.length() < 1e-4 {
                        V::new(-into.z, 0., into.x)
                    } else {
                        turn.normalize()
                    };
                    // Square to a way, on the outside of the bend.
                    let square = |w: V| {
                        let s = V::new(-w.z, 0., w.x);
                        if s.dot(away) < 0. { -s } else { s }
                    };
                    // A sharp one is rounded.
                    let round = if into.dot(out) < 0. {
                        vec![square(into), away, square(out)]
                    } else {
                        vec![away]
                    };
                    let far = self.radius + 0.5;
                    bends = (round.iter())
                        .map(|r| self.pushed(polygon, line[i], *r * far))
                        .collect();
                }
                for bend in bends {
                    let bend = bend.with_y(self.height(bend));
                    // A bend less than a step away is gone to at once: seen from above, but for
                    // the first step.
                    let step = spacing.max(0.1);
                    let left = |at: V| (bend - at).with_y(0.).length();
                    let (mut close, mut far) = (f32::MAX, (bend - at).length());
                    while (told || i > 1) && far > step && left(at) < close {
                        close = left(at);
                        at += (bend - at).normalize() * step;
                        if !self.near(at) {
                            break;
                        }
                        // One on the way is of the ground it is on, a bend of what comes next.
                        let area = self.polygon(at).map_or(0, |(t, p)| self.tile(t).areas[p]);
                        at = add(at, 0, area);
                        far = left(at);
                    }
                    at = add(bend, 0, area(entered(i)));
                }
            }
        };
        let (mut begin, mut first, mut leapt) = (from, from, (None, 0));
        let (mut sides, mut over) = (vec![], vec![start]);
        for (place, side) in places {
            if let Some(mut j) = self.leap(place) {
                if side.0 == j.lands {
                    (j.leaves, j.lands) = (j.lands, j.leaves);
                    (j.start, j.end) = (j.end, j.start);
                }
                // As in Studio, one that starts where a link or a jump does is not told to take it.
                let here = begin == from && from.distance(j.leaves) < 1e-3;
                if here || matches!(place, Place::Link(_)) {
                    let over = std::mem::replace(&mut over, vec![j.end]);
                    let sides = std::mem::take(&mut sides);
                    if here {
                        out.borrow_mut().push(Way {
                            at: j.leaves,
                            kind: 0,
                            area: self.tile(start.0).areas[start.1],
                        });
                    } else {
                        walk((begin, j.leaves), (first, j.leaves), sides, over, leapt);
                    }
                    (begin, first) = (j.lands, j.lands);
                    leapt = (
                        Some(j.leaves),
                        match place {
                            Place::Link(n) if !here => self.ties()[n].kind,
                            _ => UNTOLD,
                        },
                    );
                    continue;
                }
                // The lower end lies back from the edge by the agent's radius as well.
                let way = (j.lands - j.leaves).with_y(0.).normalize_or_zero();
                let (near, far) = (0.5, self.radius + 0.5);
                let (back, on) = if j.lands.y < j.leaves.y {
                    (near, far)
                } else {
                    (far, near)
                };
                let from = self.pushed(Some(j.start), j.leaves, way * -back);
                let over = std::mem::replace(&mut over, vec![j.end]);
                let sides = std::mem::take(&mut sides);
                walk((begin, j.leaves), (first, from), sides, over, leapt);
                first = self.pushed(Some(j.end), j.lands, way * on);
                (begin, leapt) = (j.lands, (Some(j.leaves), 1));
            } else if let Place::On(p, _) = place
                && side.0 != side.1
            {
                sides.push(side);
                over.push(p);
            }
        }
        walk((begin, to), (first, to), sides, over, leapt);
        Some(out.into_inner())
    }
}
