// The polygons Studio walks on, as its navigation mesh overlay showed them on 2026-12-23.
// Tiles of 64 studs are cut into regions row by row, each region's outline is made
// simple, and the triangles inside are merged into convex polygons of up to 6 corners.
// This follows the published method of the Recast library, which Studio's mesh matches.
use std::collections::{BTreeSet, HashMap};

pub const TILE: i32 = 64;
const CLIMB: i32 = 1;
const CORNERS: usize = 6;
// How far a simple outline may lie from the cells', in studs.
const ERROR: f32 = 0.5;
// Studio's tiles count their cells from 7 outside them, ours from 1.
const MARGIN: i32 = 6;
// Regions of no more cells than this join one beside them.
const SMALL: u32 = 20;
// Ground of fewer cells than this is left out, unless it goes on in the next tile.
const LEAST: u32 = 8;
const OUTSIDE: u32 = 0x8000;
const REGION: u32 = 0xffff;
const BORDER: u32 = 0x10000;
// The ground goes on past a side, as another area.
const CHANGE: u32 = 0x20000;
// A floor of a column: its height, the room above it and its area.
pub type Floor = (i32, i32, u32);
pub const AROUND: [(i32, i32); 4] = [(-1, 0), (0, 1), (1, 0), (0, -1)];

// A floor with room above it, and the floor beside it on each of the four sides.
#[derive(Clone, Copy)]
struct Span {
    y: i32,
    room: i32,
    // What it is made of or marked as: regions do not go over from one to another.
    area: u32,
    region: u32,
    next: [u32; 4],
}
const NONE: u32 = u32::MAX;
// The area of ground too low to stand on. It is a region of its own while the mesh is made,
// and is left out of it at the end.
const LOW: u32 = u32::MAX;

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Corner {
    pub x: i32,
    pub y: i32,
    pub z: i32,
}
#[derive(Clone, Copy)]
struct Bend {
    at: Corner,
    flags: u32,
    index: usize,
}
pub struct Tile {
    // In world studs.
    pub corners: Vec<Corner>,
    pub polygons: Vec<Vec<usize>>,
    // The area of each.
    pub areas: Vec<u32>,
    // The least and the greatest x and z of each.
    boxes: Vec<[f32; 4]>,
    // The least and the greatest height of the corners of each.
    tall: Vec<(i32, i32)>,
    // The polygons as they are looked through: of two as near, the first one counts.
    pub order: Vec<usize>,
}

fn area2(a: Corner, b: Corner, c: Corner) -> i32 {
    (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z)
}
fn left(a: Corner, b: Corner, c: Corner) -> bool {
    area2(a, b, c) < 0
}
fn left_on(a: Corner, b: Corner, c: Corner) -> bool {
    area2(a, b, c) <= 0
}
fn same(a: Corner, b: Corner) -> bool {
    a.x == b.x && a.z == b.z
}
fn crosses(a: Corner, b: Corner, c: Corner, d: Corner) -> bool {
    let flat = |a, b, c| area2(a, b, c) == 0;
    !(flat(a, b, c) || flat(a, b, d) || flat(c, d, a) || flat(c, d, b))
        && left(a, b, c) != left(a, b, d)
        && left(c, d, a) != left(c, d, b)
}
fn between(a: Corner, b: Corner, c: Corner) -> bool {
    let within = |a: i32, b: i32, c: i32| a.min(b) <= c && c <= a.max(b);
    area2(a, b, c) == 0
        && if a.x != b.x {
            within(a.x, b.x, c.x)
        } else {
            within(a.z, b.z, c.z)
        }
}
fn touches(a: Corner, b: Corner, c: Corner, d: Corner) -> bool {
    crosses(a, b, c, d)
        || between(a, b, c)
        || between(a, b, d)
        || between(c, d, a)
        || between(c, d, b)
}
// Whether a line between two corners of an outline stays inside it.
fn diagonal(at: &[Corner], ring: &[usize], i: usize, j: usize, loose: bool) -> bool {
    let n = ring.len();
    let p = |k: usize| at[ring[k % n]];
    let (here, there, after, before) = (p(i), p(j), p(i + 1), p(i + n - 1));
    let inside = if left_on(before, here, after) {
        let left = if loose { left_on } else { left };
        left(here, there, before) && left(there, here, after)
    } else {
        !(left_on(here, there, after) && left_on(there, here, before))
    };
    inside
        && (0..n).all(|k| {
            let l = (k + 1) % n;
            if k == i || l == i || k == j || l == j {
                return true;
            }
            let (c, d) = (p(k), p(l));
            if [c, d].iter().any(|q| same(here, *q) || same(there, *q)) {
                return true;
            }
            !if loose {
                crosses(here, there, c, d)
            } else {
                touches(here, there, c, d)
            }
        })
}
// Cuts off the ear with the shortest side until a triangle is left.
fn triangles(at: &[Corner], ring: &[usize]) -> Vec<[usize; 3]> {
    let mut ring = ring.to_vec();
    let mut out = vec![];
    let clear = |ring: &[usize], i: usize| {
        let n = ring.len();
        diagonal(at, ring, (i + n - 1) % n, (i + 1) % n, false)
    };
    let mut ears: Vec<bool> = (0..ring.len()).map(|i| clear(&ring, i)).collect();
    while ring.len() > 3 {
        let n = ring.len();
        let long = |i: usize| {
            let (a, b) = (at[ring[i]], at[ring[(i + 2) % n]]);
            (b.x - a.x).pow(2) + (b.z - a.z).pow(2)
        };
        let shortest = |fits: &dyn Fn(usize) -> bool| {
            (0..n).filter(|i| fits(*i)).min_by_key(|i| (long(*i), *i))
        };
        let found = shortest(&|i| ears[(i + 1) % n])
            .or_else(|| shortest(&|i| diagonal(at, &ring, i, (i + 2) % n, true)));
        let Some(i) = found else { return out };
        let cut = (i + 1) % n;
        out.push([ring[i], ring[cut], ring[(i + 2) % n]]);
        ring.remove(cut);
        ears.remove(cut);
        let n = ring.len();
        let after = if cut >= n { 0 } else { cut };
        let before = (after + n - 1) % n;
        ears[before] = clear(&ring, before);
        ears[after] = clear(&ring, after);
    }
    out.push([ring[0], ring[1], ring[2]]);
    out
}
// The side two polygons share, if they make one convex polygon.
fn joint(at: &[Corner], a: &[usize], b: &[usize]) -> Option<(usize, usize)> {
    let (n, m) = (a.len(), b.len());
    if n + m - 2 > CORNERS {
        return None;
    }
    let (mut i, mut j) = (None, 0);
    for s in 0..n {
        let side = (a[s], a[(s + 1) % n]);
        if let Some(t) =
            (0..m).find(|t| (b[(t + 1) % m], b[*t]) == side || (b[*t], b[(t + 1) % m]) == side)
        {
            (i, j) = (Some(s), t);
        }
    }
    let i = i?;
    let convex = left(at[a[(i + n - 1) % n]], at[a[i]], at[b[(j + 2) % m]])
        && left(at[b[(j + m - 1) % m]], at[b[j]], at[a[(i + 2) % n]]);
    convex.then_some((i, j))
}
// Joins polygons while they stay convex: of all pairs that do, the first whose first
// polygon has the fewest corners. Recast takes the longest shared side; Studio's own
// pictures fit this.
fn merge(at: &[Corner], polygons: Vec<Vec<usize>>) -> Vec<Vec<usize>> {
    let mut polygons: Vec<Option<Vec<usize>>> = polygons.into_iter().map(Some).collect();
    // The polygons at each side: only those that share one can be joined.
    let mut sides: HashMap<(usize, usize), Vec<usize>> = HashMap::new();
    let around = |p: &[usize]| -> Vec<(usize, usize)> {
        let n = p.len();
        let side = |i: usize| (p[i].min(p[(i + 1) % n]), p[i].max(p[(i + 1) % n]));
        (0..n).map(side).collect()
    };
    for (i, p) in polygons.iter().enumerate() {
        for side in around(p.as_deref().unwrap_or(&[])) {
            sides.entry(side).or_default().push(i);
        }
    }
    // The pairs that can be, by the corners of the first, then by their places.
    let mut pairs: BTreeSet<(usize, usize, usize)> = BTreeSet::new();
    let fits = |polygons: &[Option<Vec<usize>>], a: usize, b: usize| {
        let (p, q) = (polygons[a].as_ref()?, polygons[b].as_ref()?);
        joint(at, p, q).map(|_| (p.len(), a, b))
    };
    for all in sides.values() {
        for (n, a) in all.iter().enumerate() {
            for b in all[n + 1..].iter().filter(|b| *b != a) {
                pairs.extend(fits(&polygons, *a.min(b), *a.max(b)));
            }
        }
    }
    while let Some((_, a, b)) = pairs.pop_first() {
        let (Some(p), Some(q)) = (polygons[a].take(), polygons[b].take()) else {
            continue;
        };
        let Some((i, j)) = joint(at, &p, &q) else {
            continue;
        };
        for (at, polygon) in [(a, &p), (b, &q)] {
            for side in around(polygon) {
                if let Some(all) = sides.get_mut(&side) {
                    all.retain(|o| *o != at);
                }
            }
        }
        pairs.retain(|(_, c, d)| ![a, b].contains(c) && ![a, b].contains(d));
        let (n, m) = (p.len(), q.len());
        let joined: Vec<usize> = (0..n - 1)
            .map(|k| p[(i + 1 + k) % n])
            .chain((0..m - 1).map(|k| q[(j + 1 + k) % m]))
            .collect();
        let new = around(&joined);
        polygons[a] = Some(joined);
        for side in new {
            let all = sides.entry(side).or_default();
            for b in all.iter().filter(|b| **b != a) {
                pairs.extend(fits(&polygons, a.min(*b), a.max(*b)));
            }
            all.push(a);
        }
    }
    polygons.into_iter().flatten().collect()
}

// Drops neighbours that repeat, the last and the first included.
fn tidy(ring: &mut Vec<u32>) {
    ring.dedup();
    while ring.len() > 1 && ring.first() == ring.last() {
        ring.pop();
    }
}
// A side of a column where its ground ends: the column, its height and the side.
pub type Edge = (i32, i32, i32, usize);
// The edges of the ground of a tile and of what lies around it, in the order Recast walks
// along its outlines.
pub fn edges(
    x: i32,
    z: i32,
    around: i32,
    height: i32,
    mut floors: impl FnMut(i32, i32) -> Vec<Floor>,
) -> Vec<Edge> {
    let high = |i, k| {
        let mut all = floors(i, k);
        all.retain(|f| f.1 >= height);
        all
    };
    let mut edges = Field::new(x, z, around, height, high).edges(around);
    for e in &mut edges {
        (e.0, e.1) = (e.0 + x - around, e.1 + z - around);
    }
    edges
}

struct Field {
    // How many cells it has along a side.
    side: i32,
    cells: Vec<(u32, u32)>,
    spans: Vec<Span>,
}
impl Field {
    // `floors` gives the floors of a column, highest first.
    fn new(
        x: i32,
        z: i32,
        around: i32,
        height: i32,
        mut floors: impl FnMut(i32, i32) -> Vec<Floor>,
    ) -> Self {
        let mut spans = vec![];
        let side = TILE + 2 * around;
        let mut cells = Vec::with_capacity((side * side) as usize);
        for k in 0..side {
            for i in 0..side {
                let first = spans.len() as u32;
                for (y, room, area) in floors(x + i - around, z + k - around).into_iter().rev() {
                    let area = if room >= height { area } else { LOW };
                    if room >= 1 {
                        spans.push(Span {
                            y,
                            room,
                            area,
                            region: 0,
                            next: [NONE; 4],
                        });
                    }
                }
                cells.push((first, spans.len() as u32));
            }
        }
        let mut field = Self { side, cells, spans };
        for k in 0..side {
            for i in 0..side {
                for s in field.at(i, k) {
                    for (dir, (dx, dz)) in AROUND.into_iter().enumerate() {
                        let here = field.spans[s];
                        let near = field.at(i + dx, k + dz).find(|n| {
                            let there = field.spans[*n];
                            let top = |s: Span| s.y.saturating_add(s.room);
                            let low = here.area == LOW || there.area == LOW;
                            let least = if low { 0 } else { height };
                            top(here).min(top(there)) - here.y.max(there.y) >= least
                                && (here.y - there.y).abs() <= CLIMB
                        });
                        field.spans[s].next[dir] = near.map_or(NONE, |n| n as u32);
                    }
                }
            }
        }
        field
    }
    fn at(&self, i: i32, k: i32) -> std::ops::Range<usize> {
        let side = 0..self.side;
        if !side.contains(&i) || !side.contains(&k) {
            return 0..0;
        }
        let (a, b) = self.cells[(k * self.side + i) as usize];
        a as usize..b as usize
    }
    fn beside(&self, s: usize, dir: usize) -> Option<usize> {
        let n = self.spans[s].next[dir];
        (n != NONE).then_some(n as usize)
    }
    // The edges of the ground, walked with the ground on the left from the first cell of a
    // row that has one: the cell's place, its height and the side the edge is on.
    // It starts no closer to the sides than `around`.
    fn edges(&self, around: i32) -> Vec<Edge> {
        let mut out = vec![];
        let mut left: Vec<u8> = (0..self.spans.len())
            .map(|s| {
                (0..4)
                    .map(|d| u8::from(self.beside(s, d).is_none()) << d)
                    .sum::<u8>()
            })
            .collect();
        for k in around..self.side - around {
            for i in around..self.side - around {
                for first in self.at(i, k) {
                    if left[first] == 0 || left[first] == 15 {
                        continue;
                    }
                    let start = left[first].trailing_zeros() as usize;
                    let (mut s, mut dir, mut x, mut z) = (first, start, i, k);
                    loop {
                        if let Some(n) = self.beside(s, dir) {
                            (x, z) = (x + AROUND[dir].0, z + AROUND[dir].1);
                            (s, dir) = (n, (dir + 3) & 3);
                        } else {
                            out.push((x, z, self.spans[s].y, dir));
                            left[s] &= !(1 << dir);
                            dir = (dir + 1) & 3;
                        }
                        if (s, dir) == (first, start) {
                            break;
                        }
                    }
                }
            }
        }
        // Then those of outlines it did not come to.
        for k in 0..self.side {
            for i in 0..self.side {
                for s in self.at(i, k) {
                    let more = (0..4).filter(|d| left[s] & (1 << d) != 0);
                    out.extend(more.map(|d| (i, k, self.spans[s].y, d)));
                }
            }
        }
        out
    }
    // Numbers the regions: runs of a row that continue one run of the row before.
    fn regions(&mut self) {
        let end = self.side - 1;
        let mut id = 1;
        let edges: [&dyn Fn(i32, i32) -> bool; 4] =
            [&|i, _| i == 0, &|i, _| i == end, &|_, k| k == 0, &|_, k| {
                k == end
            }];
        for edge in edges {
            for k in 0..=end {
                for i in 0..=end {
                    if edge(i, k) {
                        for s in self.at(i, k) {
                            self.spans[s].region = id | OUTSIDE;
                        }
                    }
                }
            }
            id += 1;
        }
        // A run's region behind it: none yet, one, or several.
        #[derive(Clone, Copy)]
        struct Run {
            behind: Option<u32>,
            several: bool,
            count: u32,
        }
        for k in 1..end {
            let mut runs: Vec<Run> = vec![];
            let mut met: HashMap<u32, u32> = HashMap::new();
            let mut row: Vec<(usize, usize)> = vec![];
            let mut of: HashMap<usize, usize> = HashMap::new();
            for i in 1..end {
                for s in self.at(i, k) {
                    let like = |n: &usize| self.spans[*n].area == self.spans[s].area;
                    let before = self.beside(s, 0).filter(like);
                    let run = (before.and_then(|n| of.get(&n).copied())).unwrap_or_else(|| {
                        runs.push(Run {
                            behind: None,
                            several: false,
                            count: 0,
                        });
                        runs.len() - 1
                    });
                    if let Some(n) = self.beside(s, 3).filter(like) {
                        let region = self.spans[n].region;
                        if region != 0 && region & OUTSIDE == 0 {
                            let r = &mut runs[run];
                            if r.behind.is_none_or(|b| b == region) && !r.several {
                                r.behind = Some(region);
                                r.count += 1;
                                *met.entry(region).or_default() += 1;
                            } else {
                                r.several = true;
                            }
                        }
                    }
                    of.insert(s, run);
                    row.push((s, run));
                }
            }
            let ids: Vec<u32> = (runs.iter())
                .map(|r| match r.behind {
                    Some(b) if !r.several && met[&b] == r.count => b,
                    _ => {
                        id += 1;
                        id - 1
                    }
                })
                .collect();
            for (s, run) in row {
                self.spans[s].region = ids[run];
            }
        }
    }
    // The regions met on the way around one, in order, from a side of one of its spans.
    fn ring(&self, mut s: usize, mut dir: usize) -> Vec<u32> {
        let mine = self.spans[s].region;
        let of = |s: usize, dir| self.beside(s, dir).map_or(0, |n| self.spans[n].region);
        let start = (s, dir);
        let mut out = vec![of(s, dir)];
        for _ in 0..40_000 {
            let region = of(s, dir);
            if region != mine {
                if out.last() != Some(&region) {
                    out.push(region);
                }
                dir = (dir + 1) & 3;
            } else {
                let Some(n) = self.beside(s, dir) else {
                    break;
                };
                s = n;
                dir = (dir + 3) & 3;
            }
            if (s, dir) == start {
                break;
            }
        }
        tidy(&mut out);
        out
    }
    // Leaves out what is too small and joins small regions to the smallest one beside
    // them, as Recast does.
    fn join(&mut self) {
        #[derive(Clone, Default)]
        struct Region {
            size: u32,
            id: u32,
            area: u32,
            // The regions around it, in order.
            ring: Vec<u32>,
            // The regions over and under it.
            floors: Vec<u32>,
            twice: bool,
        }
        let most = (self.spans.iter().map(|s| s.region))
            .filter(|r| r & OUTSIDE == 0)
            .max()
            .unwrap_or(0) as usize;
        let mut all = vec![Region::default(); most + 1];
        for (i, r) in all.iter_mut().enumerate() {
            r.id = i as u32;
        }
        for (a, b) in self.cells.clone() {
            for s in a as usize..b as usize {
                let id = self.spans[s].region;
                if id == 0 || id & OUTSIDE != 0 {
                    continue;
                }
                all[id as usize].size += 1;
                all[id as usize].area = self.spans[s].area;
                for other in (a as usize..b as usize).filter(|o| *o != s) {
                    let other = self.spans[other].region;
                    let r = &mut all[id as usize];
                    r.twice |= other == id;
                    if other != 0 && other != id && !r.floors.contains(&other) {
                        r.floors.push(other);
                    }
                }
                if all[id as usize].ring.is_empty() {
                    let of = |d: &usize| self.beside(s, *d).map_or(0, |n| self.spans[n].region);
                    if let Some(dir) = (0..4).find(|d| of(d) != id) {
                        all[id as usize].ring = self.ring(s, dir);
                    }
                }
            }
        }
        let mut seen = vec![false; all.len()];
        for i in 1..all.len() {
            if seen[i] || all[i].size == 0 {
                continue;
            }
            seen[i] = true;
            let (mut ground, mut size, mut on, mut at) = (vec![i], 0, false, 0);
            while let Some(r) = ground.get(at).map(|r| &all[*r]) {
                at += 1;
                size += r.size;
                for &n in &r.ring {
                    if n & OUTSIDE != 0 {
                        on = true;
                    } else if n != 0 && !std::mem::replace(&mut seen[n as usize], true) {
                        ground.push(n as usize);
                    }
                }
            }
            if size < LEAST && !on {
                for r in ground {
                    (all[r].size, all[r].id) = (0, 0);
                }
            }
        }
        let may = |a: &Region, b: &Region| {
            a.area == b.area
                && a.ring.iter().filter(|r| **r == b.id).count() <= 1
                && !a.floors.contains(&b.id)
        };
        loop {
            let mut joined = false;
            for i in 1..all.len() {
                let r = &all[i];
                if r.twice || r.size == 0 || r.size > SMALL && r.ring.contains(&0) {
                    continue;
                }
                let near = (r.ring.iter())
                    .filter(|n| **n != 0 && **n & OUTSIDE == 0)
                    .filter(|n| {
                        let n = &all[**n as usize];
                        !n.twice && may(r, n) && may(n, r)
                    });
                let Some(into) = near.min_by_key(|n| all[**n as usize].size).copied() else {
                    continue;
                };
                let old = r.id;
                let (Some(a), Some(b)) = (
                    all[into as usize].ring.iter().position(|r| *r == old),
                    all[i].ring.iter().position(|r| *r == into),
                ) else {
                    continue;
                };
                let gone = std::mem::take(&mut all[i]);
                all[i].id = old;
                let target = &mut all[into as usize];
                let after = |ring: &[u32], at: usize| -> Vec<u32> {
                    (1..ring.len())
                        .map(|k| ring[(at + k) % ring.len()])
                        .collect()
                };
                let mut ring = after(&target.ring, a);
                ring.extend(after(&gone.ring, b));
                tidy(&mut ring);
                target.ring = ring;
                target.size += gone.size;
                for f in gone.floors {
                    if !target.floors.contains(&f) {
                        target.floors.push(f);
                    }
                }
                for r in &mut all {
                    if r.id == old {
                        r.id = into;
                    }
                    let mut changed = false;
                    for n in &mut r.ring {
                        if *n == old {
                            (*n, changed) = (into, true);
                        }
                    }
                    for n in &mut r.floors {
                        if *n == old {
                            *n = into;
                        }
                    }
                    if changed {
                        tidy(&mut r.ring);
                    }
                }
                joined = true;
            }
            if !joined {
                break;
            }
        }
        for s in &mut self.spans {
            if s.region & OUTSIDE == 0 {
                s.region = all[s.region as usize].id;
            }
        }
    }
    // The height of a corner of a cell, and whether two regions meet there on the edge
    // of the tile.
    fn corner(&self, s: usize, dir: usize) -> (i32, bool) {
        let turn = (dir + 1) & 3;
        let mut y = self.spans[s].y;
        let of = |s: usize| (self.spans[s].region, self.spans[s].area);
        let mut regions = [of(s), (0, 0), (0, 0), (0, 0)];
        for (one, two, slot) in [(dir, turn, 1), (turn, dir, 3)] {
            if let Some(n) = self.beside(s, one) {
                y = y.max(self.spans[n].y);
                regions[slot] = of(n);
                if let Some(f) = self.beside(n, two) {
                    y = y.max(self.spans[f].y);
                    regions[2] = of(f);
                }
            }
        }
        let edge = (0..4).any(|j| {
            let r = |k: usize| regions[(j + k) & 3];
            r(0).0 & r(1).0 & OUTSIDE != 0
                && r(0) == r(1)
                && (r(2).0 | r(3).0) & OUTSIDE == 0
                && r(2).1 == r(3).1
                && r(0).1 == r(2).1
                && regions.iter().all(|r| r.0 != 0)
        });
        (y, edge)
    }
    // The outline of the region a span is in, along the sides in `open`.
    fn walk(&self, (mut i, mut k): (i32, i32), mut s: usize, open: &mut [u8]) -> Vec<Bend> {
        let mut dir = (0..4).find(|d| open[s] & (1 << d) != 0).unwrap_or(0);
        let start = (s, dir);
        let mut out = vec![];
        for _ in 0..40_000 {
            if open[s] & (1 << dir) != 0 {
                let (y, edge) = self.corner(s, dir);
                let (dx, dz) = [(0, 1), (1, 1), (1, 0), (0, 0)][dir];
                let region = self.beside(s, dir).map_or(0, |n| {
                    let other = self.spans[n].area != self.spans[s].area;
                    self.spans[n].region | if other { CHANGE } else { 0 }
                });
                out.push(Bend {
                    at: Corner {
                        x: i + dx,
                        y,
                        z: k + dz,
                    },
                    flags: region | if edge { BORDER } else { 0 },
                    index: 0,
                });
                open[s] &= !(1 << dir);
                dir = (dir + 1) & 3;
            } else {
                let Some(n) = self.beside(s, dir) else {
                    return out;
                };
                (i, k) = (i + AROUND[dir].0, k + AROUND[dir].1);
                s = n;
                dir = (dir + 3) & 3;
            }
            if (s, dir) == start {
                break;
            }
        }
        out
    }
}
// An outline with only the corners it needs to stay near the cells' own.
fn simple(points: &[Bend]) -> Vec<Bend> {
    let n = points.len();
    let region = |i: usize| points[i % n].flags & (REGION | CHANGE);
    let loose = |i: usize| region(i) & REGION == 0 || region(i) & CHANGE != 0;
    let pick = |i: usize| Bend {
        index: i,
        ..points[i]
    };
    let mut out: Vec<Bend> = vec![];
    if (0..n).any(|i| region(i) & REGION != 0) {
        out.extend((0..n).filter(|i| region(*i) != region(*i + 1)).map(pick));
    }
    if out.is_empty() {
        let order = |c: Corner| (c.x, c.z);
        let low = (0..n).min_by_key(|i| (order(points[*i].at), *i));
        let high = (0..n).max_by_key(|i| (order(points[*i].at), n - *i));
        out.extend([pick(low.unwrap_or(0)), pick(high.unwrap_or(0))]);
    }
    let mut i = 0;
    while i < out.len() {
        let (a, b) = (out[i], out[(i + 1) % out.len()]);
        // Always from the same end, whichever way the outline goes.
        let forward = (b.at.x, b.at.z) > (a.at.x, a.at.z);
        let (a, b, step) = if forward { (a, b, 1) } else { (b, a, n - 1) };
        let mut c = (a.index + step) % n;
        let mut far = (0f32, None);
        if loose(c) {
            while c != b.index {
                let p = points[c].at;
                let (dx, dz) = ((b.at.x - a.at.x) as f32, (b.at.z - a.at.z) as f32);
                let (px, pz) = ((p.x - a.at.x) as f32, (p.z - a.at.z) as f32);
                let long = dx * dx + dz * dz;
                let t = if long > 0. {
                    ((dx * px + dz * pz) / long).clamp(0., 1.)
                } else {
                    0.
                };
                // Added up as Recast does, for its rounding decides between equals.
                let off =
                    |a: i32, d: f32, p: i32| (a + MARGIN) as f32 + t * d - (p + MARGIN) as f32;
                let (u, v) = (off(a.at.x, dx, p.x), off(a.at.z, dz, p.z));
                let off = u * u + v * v;
                if off > far.0 {
                    far = (off, Some(c));
                }
                c = (c + step) % n;
            }
        }
        match far {
            (off, Some(c)) if off > ERROR * ERROR => out.insert(i + 1, pick(c)),
            _ => i += 1,
        }
    }
    for b in &mut out {
        b.flags = region(b.index + 1) | points[b.index].flags & BORDER;
    }
    let mut i = 0;
    while i < out.len() && out.len() > 1 {
        if same(out[i].at, out[(i + 1) % out.len()].at) {
            out.remove(i);
        } else {
            i += 1;
        }
    }
    out
}

// Takes a corner that lies on the edge of the tile out, and fills the hole again.
fn drop_corner(tile: &mut Tile, gone: usize) -> bool {
    let holds = |p: &Vec<usize>| p.contains(&gone);
    let left: usize = (tile.polygons.iter().filter(|p| holds(p)))
        .map(|p| p.len() - 2)
        .sum();
    if left <= 2 {
        return false;
    }
    let mut ends: HashMap<usize, u32> = HashMap::new();
    for p in tile.polygons.iter().filter(|p| holds(p)) {
        for j in 0..p.len() {
            let (a, b) = (p[j], p[(j + 1) % p.len()]);
            if a == gone || b == gone {
                *ends.entry(if a == gone { b } else { a }).or_default() += 1;
            }
        }
    }
    if ends.values().filter(|n| **n < 2).count() > 2 {
        return false;
    }
    // The sides around the hole, and the area each was a side of.
    let mut sides = vec![];
    let mut i = 0;
    while i < tile.polygons.len() {
        if !holds(&tile.polygons[i]) {
            i += 1;
            continue;
        }
        let p = tile.polygons.swap_remove(i);
        let area = tile.areas.swap_remove(i);
        for j in 0..p.len() {
            let (a, b) = (p[(j + p.len() - 1) % p.len()], p[j]);
            if a != gone && b != gone {
                sides.push((a, b, area));
            }
        }
    }
    tile.corners.remove(gone);
    let shift = |v: &mut usize| *v -= usize::from(*v > gone);
    tile.polygons.iter_mut().flatten().for_each(shift);
    for (a, b, _) in &mut sides {
        shift(a);
        shift(b);
    }
    let Some(first) = sides.first() else {
        return true;
    };
    let mut hole = vec![first.0];
    let mut areas = vec![first.2];
    while !sides.is_empty() {
        let mut found = false;
        let mut i = 0;
        while i < sides.len() {
            let (a, b, area) = sides[i];
            if hole[0] == b {
                hole.insert(0, a);
                areas.insert(0, area);
            } else if hole[hole.len() - 1] == a {
                hole.push(b);
                areas.push(area);
            } else {
                i += 1;
                continue;
            }
            sides.swap_remove(i);
            found = true;
        }
        if !found {
            break;
        }
    }
    if hole.len() > 1 && hole[0] == hole[hole.len() - 1] {
        hole.pop();
    }
    if hole.len() >= 3 {
        let cut = triangles(&tile.corners, &hole);
        let filled = merge(&tile.corners, cut.into_iter().map(|t| t.to_vec()).collect());
        // Each is of the area at its first corner.
        let area = |p: &Vec<usize>| hole.iter().position(|v| *v == p[0]).map_or(0, |i| areas[i]);
        tile.areas.extend(filled.iter().map(area));
        tile.polygons.extend(filled);
    }
    true
}

// A polygon, and the least and the greatest x, y and z of it.
type Bounds = (usize, [(i32, i32); 3]);
// Puts polygons in the order of the tree Detour finds them by: sorted along the longest
// side of the box around them all, then each half of them the same way.
fn halve(boxes: &mut [Bounds]) {
    if boxes.len() < 2 {
        return;
    }
    let long = |axis: usize| {
        let least = boxes.iter().map(|b| b.1[axis].0).min();
        let most = boxes.iter().map(|b| b.1[axis].1).max();
        most.unwrap_or(0) - least.unwrap_or(0)
    };
    // The first of the longest.
    let axis = (1..3).fold(0, |a, b| if long(b) > long(a) { b } else { a });
    boxes.sort_by_key(|b| b.1[axis].0);
    let (a, b) = boxes.split_at_mut(boxes.len() / 2);
    halve(a);
    halve(b);
}
impl Tile {
    // How far a point is from a polygon seen from above, and the polygon's height there.
    pub fn over(&self, polygon: usize, x: f32, z: f32) -> (f32, f32) {
        let (off, at) = self.nearest(polygon, x, z);
        (off, at.1)
    }
    // The least and the greatest height of a polygon's corners.
    pub fn heights(&self, polygon: usize) -> (i32, i32) {
        self.tall[polygon]
    }
    // No polygon is nearer than its box, which is quicker to tell.
    pub fn beyond(&self, polygon: usize, x: f32, z: f32) -> f32 {
        let b = self.boxes[polygon];
        (b[0] - x).max(x - b[2]).max(b[1] - z).max(z - b[3]).max(0.)
    }
    // Whether a point may be on a polygon seen from above: `nearest` takes what is a little
    // outside one for on it.
    pub fn may_hold(&self, polygon: usize, x: f32, z: f32) -> bool {
        self.beyond(polygon, x, z) < 0.1
    }
    // Whether a point is on a polygon seen from above, as the Detour library tells: one on
    // a far side is not.
    pub fn holds(&self, polygon: usize, x: f32, z: f32) -> bool {
        let p = &self.polygons[polygon];
        let at = |i: usize| (self.corners[p[i]].x as f32, self.corners[p[i]].z as f32);
        let mut inside = false;
        for i in 0..p.len() {
            let (a, b) = (at(i), at((i + p.len() - 1) % p.len()));
            if (a.1 > z) != (b.1 > z) && x < (b.0 - a.0) * (z - a.1) / (b.1 - a.1) + a.0 {
                inside = !inside;
            }
        }
        inside
    }
    // The place on a polygon nearest a point, seen from above, and how far off it is.
    pub fn nearest(&self, polygon: usize, x: f32, z: f32) -> (f32, (f32, f32, f32)) {
        let p = &self.polygons[polygon];
        let at = |i: usize| {
            let c = self.corners[p[i]];
            [c.x as f32, c.y as f32, c.z as f32]
        };
        let mut best = (f32::MAX, (x, 0., z));
        for i in 2..p.len() {
            // A fan of triangles from the first corner.
            let (a, b, c) = (at(0), at(i - 1), at(i));
            let (u, v) = ([b[0] - a[0], b[2] - a[2]], [c[0] - a[0], c[2] - a[2]]);
            let w = [x - a[0], z - a[2]];
            let all = u[0] * v[1] - u[1] * v[0];
            if all.abs() > 1e-6 {
                let s = (w[0] * v[1] - w[1] * v[0]) / all;
                let t = (u[0] * w[1] - u[1] * w[0]) / all;
                if s >= -1e-4 && t >= -1e-4 && s + t <= 1. + 1e-4 {
                    return (0., (x, a[1] + s * (b[1] - a[1]) + t * (c[1] - a[1]), z));
                }
            }
        }
        for i in 0..p.len() {
            let (a, b) = (at(i), at((i + 1) % p.len()));
            let (dx, dz) = (b[0] - a[0], b[2] - a[2]);
            let long = (dx * dx + dz * dz).max(1e-9);
            let t = (((x - a[0]) * dx + (z - a[2]) * dz) / long).clamp(0., 1.);
            let on = (a[0] + t * dx, a[1] + t * (b[1] - a[1]), a[2] + t * dz);
            let off = (on.0 - x).hypot(on.2 - z);
            if off < best.0 {
                best = (off, on);
            }
        }
        best
    }
    // The tile whose first column is (x, z).
    pub fn new(x: i32, z: i32, height: i32, floors: impl FnMut(i32, i32) -> Vec<Floor>) -> Self {
        let mut field = Field::new(x, z, 1, height, floors);
        field.regions();
        field.join();
        let mut open: Vec<u8> = (0..field.spans.len())
            .map(|s| {
                let mine = field.spans[s].region;
                if mine == 0 || mine & OUTSIDE != 0 {
                    return 0;
                }
                let shut =
                    |d: &usize| field.beside(s, *d).map_or(0, |n| field.spans[n].region) != mine;
                (0..4).filter(shut).map(|d| 1 << d).sum()
            })
            .collect();
        let mut tile = Self {
            corners: vec![],
            polygons: vec![],
            areas: vec![],
            boxes: vec![],
            tall: vec![],
            order: vec![],
        };
        let mut edges = vec![];
        let mut known: HashMap<(i32, i32), Vec<usize>> = HashMap::new();
        for k in 0..field.side {
            for i in 0..field.side {
                for s in field.at(i, k) {
                    if open[s] == 0 || open[s] == 0xf {
                        open[s] = 0;
                        continue;
                    }
                    let outline = simple(&field.walk((i, k), s, &mut open));
                    if outline.len() < 3 {
                        continue;
                    }
                    let at: Vec<Corner> = outline.iter().map(|b| b.at).collect();
                    let ring: Vec<usize> = (0..at.len()).collect();
                    let cut = triangles(&at, &ring);
                    let place: Vec<usize> = (outline.iter())
                        .map(|b| {
                            let near = known.entry((b.at.x, b.at.z)).or_default();
                            let found = (near.iter().copied())
                                .find(|v: &usize| (tile.corners[*v].y - b.at.y).abs() <= 1);
                            let v = found.unwrap_or_else(|| {
                                tile.corners.push(b.at);
                                edges.push(false);
                                near.push(tile.corners.len() - 1);
                                tile.corners.len() - 1
                            });
                            edges[v] |= b.flags & BORDER != 0;
                            v
                        })
                        .collect();
                    let cut = (cut.into_iter())
                        .map(|t| t.map(|v| place[v]))
                        .filter(|t| t[0] != t[1] && t[0] != t[2] && t[1] != t[2])
                        .map(|t| t.to_vec())
                        .collect();
                    let merged = merge(&tile.corners, cut);
                    let area = field.spans[s].area;
                    tile.areas.extend(merged.iter().map(|_| area));
                    tile.polygons.extend(merged);
                }
            }
        }
        let mut v = 0;
        while v < tile.corners.len() {
            if edges[v] && drop_corner(&mut tile, v) {
                edges.remove(v);
            } else {
                v += 1;
            }
        }
        let mut kept = tile.areas.iter().map(|a| *a != LOW);
        tile.polygons.retain(|_| kept.next().unwrap_or(true));
        tile.areas.retain(|a| *a != LOW);
        for c in &mut tile.corners {
            c.x += x - 1;
            c.z += z - 1;
        }
        tile.boxes = (tile.polygons.iter())
            .map(|p| {
                let least = |f: fn(Corner) -> i32| p.iter().map(|c| f(tile.corners[*c])).min();
                let (x, z) = (least(|c| c.x), least(|c| c.z));
                let (u, w) = (least(|c| -c.x), least(|c| -c.z));
                [x, z, u, w].map(|v| v.unwrap_or(0) as f32)
            })
            .map(|[x, z, u, w]| [x, z, -u, -w])
            .collect();
        let mut boxes: Vec<Bounds> = (tile.polygons.iter().enumerate())
            .map(|(i, p)| {
                let of = |f: fn(Corner) -> i32| {
                    let all = || p.iter().map(|c| f(tile.corners[*c]));
                    (all().min().unwrap_or(0), all().max().unwrap_or(0))
                };
                (i, [of(|c| c.x), of(|c| c.y), of(|c| c.z)])
            })
            .collect();
        tile.tall = boxes.iter().map(|b| b.1[1]).collect();
        halve(&mut boxes);
        tile.order = boxes.into_iter().map(|b| b.0).collect();
        tile
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    // A floor of 80 by 80 studs around (0, 0), whose tiles start at (ox, oz).
    fn shown(ox: i32, oz: i32, solid: impl Fn(i32, i32) -> bool) -> Vec<Vec<(i32, i32)>> {
        around(ox, oz, |x, z| if solid(x, z) { 10 } else { 0 })
    }
    // The polygons at the floor, whose columns are as high as asked.
    fn around(ox: i32, oz: i32, top: impl Fn(i32, i32) -> i32) -> Vec<Vec<(i32, i32)>> {
        let floor = |x: i32, z: i32| {
            if (-40..40).contains(&x) && (-40..40).contains(&z) {
                vec![(top(x, z), i32::MAX, 0)]
            } else {
                vec![]
            }
        };
        let tile = Tile::new(ox, oz, 5, floor);
        let mut out: Vec<Vec<(i32, i32)>> = (tile.polygons.iter())
            .filter(|p| p.iter().all(|v| tile.corners[*v].y <= 1))
            .map(|p| {
                let mut p: Vec<_> = p
                    .iter()
                    .map(|v| (tile.corners[*v].x, tile.corners[*v].z))
                    .collect();
                p.sort_unstable();
                p
            })
            .collect();
        out.sort();
        out
    }
    fn sorted(want: &[&[(i32, i32)]]) -> Vec<Vec<(i32, i32)>> {
        let mut want: Vec<Vec<_>> = want.iter().map(|p| p.to_vec()).collect();
        want.iter_mut().for_each(|p| p.sort_unstable());
        want.sort();
        want
    }
    // As Studio's overlay showed them, 2026-12-23.
    #[test]
    fn a_wall_is_cut_around_as_in_studio() {
        let wall = shown(-8, -24, |x, z| {
            (-1..1).contains(&x) && (-10..10).contains(&z)
        });
        let want = sorted(&[
            &[(-8, -24), (40, -24), (1, -10), (-1, -10)],
            &[(1, -10), (40, -24), (40, -10)],
            &[(1, -10), (40, -10), (40, 10), (1, 10)],
            &[(1, 10), (40, 10), (40, 40)],
            &[(-1, 10), (1, 10), (40, 40), (-8, 40)],
            &[(-8, -24), (-1, -10), (-1, 10), (-8, 40)],
        ]);
        assert_eq!(wall, want);
    }
    #[test]
    fn two_walls_are_cut_around_as_in_studio() {
        let two = shown(-56, -24, |x, z| {
            ((-7..-5).contains(&x) && (-10..30).contains(&z))
                || ((5..7).contains(&x) && (-30..10).contains(&z))
        });
        let want = sorted(&[
            &[(-40, -24), (5, -24), (-5, -10), (-7, -10)],
            &[(-40, -24), (-7, -10), (-40, -10)],
            &[(5, -24), (5, -10), (-5, -10)],
            &[(-40, -10), (-7, -10), (-7, 30), (-40, 30)],
            &[(-5, -10), (5, -10), (5, 10), (-5, 10)],
            &[(-40, 30), (-7, 30), (-40, 40)],
            &[(-7, 30), (-5, 30), (8, 40), (-40, 40)],
            &[(5, 10), (-5, 10), (-5, 30)],
            &[(5, 10), (7, 10), (8, 40), (-5, 30)],
            &[(7, 10), (7, -24), (8, -24), (8, 40)],
        ]);
        assert_eq!(two, want);
    }
    #[test]
    fn staircases_are_smoothed_as_in_studio() {
        type Case = ([i32; 14], &'static [(i32, i32)]);
        let cases: [Case; 3] = [
            (
                [0, 1, 1, 2, 3, 4, 5, 5, 6, 6, 7, 7, 8, 8],
                &[
                    (0, 9),
                    (0, 14),
                    (1, 8),
                    (1, 9),
                    (3, 7),
                    (3, 8),
                    (4, 6),
                    (4, 7),
                    (5, 6),
                    (6, 4),
                    (8, 3),
                    (8, 4),
                    (10, 2),
                    (10, 3),
                    (12, 1),
                    (12, 2),
                    (14, 1),
                    (14, 14),
                ],
            ),
            (
                [0, 1, 4, 4, 4, 5, 5, 5, 7, 8, 8, 8, 8, 8],
                &[
                    (0, 9),
                    (0, 14),
                    (2, 5),
                    (2, 8),
                    (8, 2),
                    (8, 4),
                    (9, 1),
                    (9, 2),
                    (14, 1),
                    (14, 14),
                ],
            ),
            (
                [0, 0, 1, 1, 1, 1, 3, 3, 4, 4, 6, 7, 8, 8],
                &[
                    (0, 9),
                    (0, 14),
                    (2, 8),
                    (2, 9),
                    (6, 6),
                    (6, 8),
                    (10, 3),
                    (10, 5),
                    (11, 3),
                    (12, 1),
                    (14, 1),
                    (14, 14),
                ],
            ),
        ];
        let block = 0..14;
        for (steps, want) in cases {
            let solid = |x: i32, z: i32| {
                block.contains(&x) && block.contains(&z) && z >= 9 - steps[x as usize]
            };
            let mut got = shown(-30, -30, solid).concat();
            got.retain(|p| (0..15).contains(&p.0) && (0..15).contains(&p.1));
            got.sort_unstable();
            got.dedup();
            assert_eq!(got, want);
        }
    }
    #[test]
    fn small_regions_join_as_in_studio() {
        // Blocks 1 to 6 studs wide in a row.
        let solid = |x: i32, z: i32| {
            (1..=6).any(|k| (k * 8..k * 9).contains(&(x + 30)) && (20..20 + k).contains(&(z + 30)))
        };
        // On the way from block to block the rows between them stay apart, those beside
        // them do not.
        let got = shown(-30, -30, solid);
        let has = |p: &[(i32, i32)]| {
            let mut p: Vec<_> = p.iter().map(|(x, z)| (x - 30, z - 30)).collect();
            p.sort_unstable();
            got.contains(&p)
        };
        assert!(has(&[(9, 20), (9, 21), (16, 20), (16, 22)]), "{got:?}");
        assert!(has(&[(18, 20), (18, 22), (24, 20), (24, 23)]), "{got:?}");
        assert!(has(&[(27, 20), (27, 23), (32, 20), (32, 24)]), "{got:?}");
        assert!(has(&[(36, 20), (36, 24), (40, 20), (40, 25)]), "{got:?}");
        assert!(has(&[(45, 20), (45, 25), (48, 20), (48, 26)]), "{got:?}");
    }
    #[test]
    fn blocks_near_each_other_are_cut_around_as_in_studio() {
        let two = shown(-32, -32, |x, z| {
            ((-7..7).contains(&x) && (-2..14).contains(&z))
                || ((-6..15).contains(&x) && (-11..-7).contains(&z))
        });
        let want = sorted(&[
            &[(-32, -32), (32, -32), (-6, -11)],
            &[(-32, -32), (-7, -2), (-6, -7), (-6, -11)],
            &[(-32, 32), (-32, -32), (-7, -2), (-7, 14)],
            &[(-32, 32), (-7, 14), (7, 14)],
            &[(-32, 32), (7, 14), (32, 32)],
            &[(-7, -2), (-6, -7), (15, -7), (7, -2)],
            &[(7, -2), (15, -7), (32, 32), (7, 14)],
            &[(32, -32), (15, -11), (15, -7), (32, 32)],
            &[(-6, -11), (15, -11), (32, -32)],
        ]);
        assert_eq!(two, want);
        // Corner, width, depth and height.
        let blocks = [
            [-7, 15, 21, 3, 5],
            [12, -12, 19, 19, 1],
            [-15, 22, 11, 15, 9],
            [2, -23, 3, 24, 4],
            [-11, -12, 24, 5, 1],
            [1, -13, 15, 2, 7],
        ];
        let six = around(-32, -32, |x, z| {
            let over = |b: &&[i32; 5]| {
                (b[0]..b[0] + b[2]).contains(&x) && (b[1]..b[1] + b[3]).contains(&z)
            };
            blocks.iter().filter(over).map(|b| b[4]).max().unwrap_or(0)
        });
        let want = sorted(&[
            &[(-32, -32), (2, -23), (5, -23), (32, -32)],
            &[(-32, -32), (1, -13), (2, -13), (2, -23)],
            &[(32, -32), (5, -23), (5, -13), (16, -13)],
            &[(32, -32), (16, -13), (16, -11), (32, 32)],
            &[
                (-32, -32),
                (1, -13),
                (1, -11),
                (-7, 15),
                (-15, 22),
                (-32, 32),
            ],
            &[(1, -11), (2, -11), (2, 1), (-7, 15)],
            &[(2, 1), (5, 1), (14, 15), (-7, 15)],
            &[(5, -11), (16, -11), (14, 15), (5, 1)],
            &[(16, -11), (32, 32), (14, 18), (14, 15)],
            &[(-7, 15), (-7, 18), (-15, 22)],
            &[(-7, 18), (14, 18), (-4, 22), (-15, 22)],
            &[(14, 18), (32, 32), (-4, 32), (-4, 22)],
            &[(-15, 22), (-15, 32), (-32, 32)],
        ]);
        assert_eq!(six, want);
    }

    type Line = [(i32, i32); 2];
    // The lines Studio's overlay draws over the floor around some blocks.
    #[test]
    fn floors_are_divided_as_in_studio() {
        // Corner, width, depth and height of each block.
        let layouts: [(&[[i32; 5]], &[Line]); 2] = [
            (
                &[
                    [1, -10, 2, 2, 5],
                    [-11, 3, 18, 15, 6],
                    [8, -20, 12, 24, 5],
                    [-4, -6, 18, 5, 6],
                    [-2, -14, 10, 8, 8],
                ],
                &[
                    [(-32, -32), (-11, 3)],
                    [(-32, -32), (-2, -14)],
                    [(-32, -32), (8, -20)],
                    [(-32, 32), (-11, 18)],
                    [(-32, 32), (7, 18)],
                    [(-11, 3), (-4, -6)],
                    [(-11, 3), (-4, -1)],
                    [(-4, -6), (-2, -14)],
                    [(-4, -1), (7, 3)],
                    [(7, 3), (8, 3)],
                    [(7, 18), (8, 4)],
                    [(7, 18), (20, 4)],
                    [(7, 18), (32, 32)],
                    [(20, -20), (32, -32)],
                    [(20, 4), (32, 32)],
                ],
            ),
            (
                &[
                    [-19, 18, 19, 6, 1],
                    [-1, -11, 24, 19, 1],
                    [-17, 11, 23, 12, 8],
                    [13, 1, 3, 19, 8],
                    [-13, -17, 9, 6, 6],
                ],
                &[
                    [(-32, -32), (-17, 11)],
                    [(-32, -32), (-13, -17)],
                    [(-32, 32), (-17, 23)],
                    [(-32, 32), (6, 23)],
                    [(-17, 11), (-13, -11)],
                    [(-17, 11), (13, 1)],
                    [(-13, -11), (13, 1)],
                    [(-4, -17), (16, 1)],
                    [(-4, -17), (32, -32)],
                    [(-4, -11), (13, 1)],
                    [(6, 11), (13, 1)],
                    [(6, 11), (13, 11)],
                    [(6, 20), (13, 20)],
                    [(6, 23), (13, 20)],
                    [(6, 23), (32, 32)],
                    [(16, 1), (32, -32)],
                    [(16, 20), (32, 32)],
                ],
            ),
        ];
        for (blocks, want) in layouts {
            let tile = Tile::new(-32, -32, 5, |x, z| {
                let over = |b: &&[i32; 5]| {
                    (b[0]..b[0] + b[2]).contains(&x) && (b[1]..b[1] + b[3]).contains(&z)
                };
                if !(-40..40).contains(&x) || !(-40..40).contains(&z) {
                    return vec![];
                }
                let top = blocks.iter().filter(over).map(|b| b[4]).max();
                vec![(top.unwrap_or(0), i32::MAX, 0)]
            });
            let mut lines: Vec<Line> = vec![];
            for p in &tile.polygons {
                for (i, a) in p.iter().enumerate() {
                    let (a, b) = (tile.corners[*a], tile.corners[p[(i + 1) % p.len()]]);
                    if a.y <= 1 && b.y <= 1 {
                        let mut line = [(a.x, a.z), (b.x, b.z)];
                        line.sort();
                        lines.push(line);
                    }
                }
            }
            lines.sort();
            // One that two polygons share lies inside the floor.
            let mut inner: Vec<Line> = (lines.windows(2))
                .filter(|w| w[0] == w[1])
                .map(|w| w[0])
                .collect();
            inner.dedup();
            assert_eq!(inner, want);
        }
    }
}
