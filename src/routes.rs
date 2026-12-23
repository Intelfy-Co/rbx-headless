// Routes over the polygons of the navigation mesh, found as the Detour library finds them.

use super::super::navmesh::{Corner, TILE, Tile};
use super::{Edge, HashMap, Rc, RefCell, SIDES, Search, V, Way, cross, flat, sub};

// What a stud of a jump costs, next to a stud of walking.
const JUMP: f32 = 4.;

// A tile and one of its polygons.
type Polygon = ((i32, i32), usize);
// A polygon, or a jump from one: the tile it starts in and its place there.
#[derive(Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
enum Place {
    // A polygon counts apart for each side of a tile it is entered from.
    On(Polygon, u8),
    Jump((i32, i32), usize),
}
#[derive(Clone, Copy)]
struct Jump {
    // Half a stud past the edges at either end: what it costs is measured between these.
    leaves: V,
    lands: V,
    start: Polygon,
    end: Polygon,
}
// What was made so far.
type Made<K, T> = RefCell<HashMap<K, Rc<T>>>;
#[derive(Default)]
pub(super) struct Mesh {
    tiles: Made<(i32, i32), Tile>,
    jumps: Made<(i32, i32), Vec<Jump>>,
    beside: Made<Polygon, Vec<Beside>>,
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
    fn tile(&self, at: (i32, i32)) -> Rc<Tile> {
        if let Some(t) = self.mesh.tiles.borrow().get(&at) {
            return t.clone();
        }
        let floors = |x: i32, z: i32| self.column(x, z).iter().map(|f| (f.y, f.room)).collect();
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
        on.map_or(to, |c| (at + c) * 0.5)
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
            for i in 0..tile.polygons.len() {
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
    fn height(&self, at: V) -> f32 {
        (self.polygon(at)).map_or(at.y, |(t, i)| self.tile(t).over(i, at.x, at.z).1)
    }
    // Whether something rises by a polygon's side, rather than the ground falling away.
    fn walled(&self, a: V, b: V) -> bool {
        let out = V::new(b.z - a.z, 0., a.x - b.x).normalize_or_zero() * 0.5;
        let at = (a + b) * 0.5;
        let y = at.y.round() as i32;
        [out, -out].into_iter().any(|o| {
            let p = at + o;
            let column = self.column(super::cell(p.x), super::cell(p.z));
            let open = |f: &super::Floor| f.y <= y + 1 && f.room > y + 1 - f.y;
            !column.iter().any(open) && column.iter().any(|f| f.y > y + 1)
        })
    }
    // How much room there is between two sides of a polygon: as Studio has it, from
    // halfway along the walls on the left to halfway along those on the right. A side
    // that is open or where the ground falls away leaves all the room there is.
    fn room(&self, (at, i): Polygon, came: usize, goes: usize) -> f32 {
        let tile = self.tile(at);
        let p = &tile.polygons[i];
        let beside = self.beside_polygon((at, i));
        let point = |i: usize| {
            let c = tile.corners[p[i % p.len()]];
            V::new(c.x as f32, c.y as f32, c.z as f32)
        };
        let walls = |from: usize, to: usize| {
            let first = (from + 1) % p.len();
            let mut j = first;
            while j != to {
                if beside.iter().any(|b| b.edge == j) || !self.walled(point(j), point(j + 1)) {
                    return None;
                }
                j = (j + 1) % p.len();
            }
            Some((point(first) + point(to)) * 0.5)
        };
        match (walls(came, goes), walls(goes, came)) {
            (Some(a), Some(b)) => (a - b).with_y(0.).length(),
            _ => f32::MAX,
        }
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
    // The jumps that start on a tile, each belonging to the polygon it starts from.
    fn jumps_of(&self, tile: (i32, i32)) -> Rc<Vec<Jump>> {
        if let Some(j) = self.mesh.jumps.borrow().get(&tile) {
            return j.clone();
        }
        let mut out = vec![];
        let mut edges: Vec<Edge> = vec![];
        for (dx, dz) in [(0, 1), (1, 0), (0, -1), (-1, 0)] {
            for z in tile.1 * TILE..(tile.1 + 1) * TILE {
                for x in tile.0 * TILE..(tile.0 + 1) * TILE {
                    for f in self.column(x, z).iter().rev() {
                        if f.room < self.agent.height || self.step(f.y, x + dx, z + dz).is_some() {
                            continue;
                        }
                        edges.clear();
                        self.jumps((x, z, f.y), (dx, dz), true, &mut edges);
                        for e in &edges {
                            // It belongs to the polygons right beside the edges it crosses.
                            let (leaves, lands) = e.ends;
                            let side = self.polygon(leaves).filter(|p| p.0 == tile);
                            let (Some(start), Some(end)) = (side, self.polygon(lands)) else {
                                continue;
                            };
                            out.push(Jump {
                                leaves,
                                lands,
                                start,
                                end,
                            });
                        }
                    }
                }
            }
        }
        // Detour goes through links from the last one made to the first.
        out.reverse();
        let out = Rc::new(out);
        self.mesh.jumps.borrow_mut().insert(tile, out.clone());
        out
    }
    // The shortest way over the polygons: costs run from the middle of one side to the
    // middle of the next, so what it picks is not always the shortest there is.
    // Studio measures to the place asked for, not to the ground there, but guesses what is
    // left as it is seen from above.
    fn over_polygons(&self, from: V, to: V, asked: V) -> Option<Vec<(Place, (V, V))>> {
        let (start, goal) = (self.polygon(from)?, self.polygon(to)?);
        let to = asked;
        let first = Place::On(start, 0);
        // The polygon of a place, unless it is a jump.
        let on = |p: Place| match p {
            Place::On(p, _) => Some(p),
            Place::Jump(..) => None,
        };
        let there = |p: Place| on(p) == Some(goal);
        let guess = |at: V| at.with_y(0.).distance(to.with_y(0.)) * 0.999;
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
                    if self.agent.jump {
                        for (i, j) in self.jumps_of(p.0).iter().enumerate() {
                            if j.start == p {
                                next.push((Place::Jump(p.0, i), j.leaves, j.leaves));
                            }
                        }
                    }
                    // The side it came in over.
                    let came = (back.and_then(on))
                        .filter(|_| over.0 != over.1)
                        .and_then(|_| self.edge(p, over));
                    // A jump counts as coming and going over the side nearest it.
                    let came = match back {
                        Some(Place::Jump(..)) => Some(self.side_nearest(p, over.0)),
                        _ => came,
                    };
                    let narrow = |goes: usize| {
                        came.is_some_and(|c| {
                            c != goes && self.room(p, c, goes) < self.radius * 2. - 1e-3
                        })
                    };
                    next.retain(|n| !narrow(self.side_nearest(p, n.1)));
                    for b in self.beside_polygon(p).iter() {
                        if !narrow(b.edge) {
                            next.push((Place::On(b.to, b.crossed), b.left, b.right));
                        }
                    }
                }
                Place::Jump(tile, i) => {
                    let j = self.jumps_of(tile)[i];
                    next.push((Place::On(j.end, 0), j.lands, j.lands));
                }
            }
            for &(n, a, b) in &next {
                if back.is_some_and(|b| b == n || on(b).is_some() && on(b) == on(n)) {
                    continue;
                }
                // It keeps the place it was first entered at.
                let place = nodes.get(&n).map_or((a + b) * 0.5, |n| n.at);
                let price = if let Place::Jump(..) = here { JUMP } else { 1. };
                let step = cost + at.distance(place) * price;
                let (cost, rest) = if there(n) {
                    (step + place.distance(to), 0.)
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
    pub(super) fn route(&self, from: V, to: V, asked: V, spacing: f32) -> Option<Vec<Way>> {
        let places = self.over_polygons(from, to, asked)?;
        let mut out = vec![];
        let mut add = |p: V, kind: u32| {
            let at = p.with_y(self.height(p));
            // One on the far edge of a floor is over the next column.
            let over = |x: f32, z: f32| self.spot_at(at - V::new(x, 0., z));
            let spot = [(0., 0.), (0.1, 0.), (0., 0.1), (0.1, 0.1)];
            let spot = spot.into_iter().find_map(|(x, z)| over(x, z));
            let part = spot.map_or(0, |s| self.part(s));
            out.push(Way { at, kind, part });
            at
        };
        // The way between two places, and the points it is listed to begin and end at.
        let mut walk =
            |way: (V, V), ends: (V, V), sides: Vec<(V, V)>, over: Vec<Polygon>, kind: u32| {
                let pulled = pull(way.0, way.1, sides);
                let line: Vec<V> = pulled.iter().map(|p| p.0).collect();
                let mut at = add(ends.0, kind);
                for i in 1..line.len() {
                    let polygon = over.get(pulled[i].1).copied();
                    let mut bends = vec![ends.1];
                    if i + 1 < line.len() {
                        let way = |a: V, b: V| (b - a).with_y(0.).normalize_or_zero();
                        let (into, out) = (way(line[i - 1], line[i]), way(line[i], line[i + 1]));
                        let away = (into - out).normalize_or_zero();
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
                        while at.distance(bend) > spacing.max(0.1) {
                            at = add(at + (bend - at).normalize() * spacing.max(0.1), 0);
                        }
                        at = add(bend, 0);
                    }
                }
            };
        let (mut begin, mut first, mut kind) = (from, from, 0);
        let (mut sides, mut over) = (vec![], vec![]);
        for (place, side) in places {
            if let Place::Jump(tile, i) = place {
                let j = self.jumps_of(tile)[i];
                // The lower end lies back from the edge by the agent's radius as well.
                let way = (j.lands - j.leaves).with_y(0.).normalize_or_zero();
                let (near, far) = (0.5, self.radius + 0.5);
                let (back, on) = if j.lands.y < j.leaves.y {
                    (near, far)
                } else {
                    (far, near)
                };
                let from = self.pushed(Some(j.start), j.leaves, way * -back);
                let (sides, over) = (std::mem::take(&mut sides), std::mem::take(&mut over));
                walk((begin, j.leaves), (first, from), sides, over, kind);
                first = self.pushed(Some(j.end), j.lands, way * on);
                (begin, kind) = (j.lands, 1);
            } else if let Place::On(p, _) = place
                && side.0 != side.1
            {
                sides.push(side);
                over.push(p);
            }
        }
        walk((begin, to), (first, to), sides, over, kind);
        Some(out)
    }
}
