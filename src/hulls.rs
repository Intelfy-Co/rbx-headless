// The collision hulls Studio saves in a part's PhysicalConfigData, for unions and
// MeshParts: "CSGPHS", version 8, a collision fidelity, then zstd over a header, the
// bounds, a connectivity bit stream and every hull's vertices as f32s. Roblox does not
// document it; this was read from the files in tests/fixtures/unions. The vertices of
// one hull follow a walk over its triangles, each next to the last, so where one hull
// ends and the next begins shows in the vertices, and the bit stream is not needed.
use glam::DVec3;
use parry3d::{math::Vector as V, transformation::try_convex_hull};
use std::collections::HashSet;

const HEADER: usize = 60;
const LARGEST: usize = 16 << 20;
// Steps the search for hull boundaries may take before the part stays a box.
const EFFORT: usize = 20_000_000;
// The largest hull checked by walking it.
const WALKED: usize = 32;

// The fidelity a payload was saved for, as the name of a CollisionFidelity item.
pub fn fidelity(data: &[u8]) -> Option<&'static str> {
    if data.get(..6)? != b"CSGPHS" {
        return None;
    }
    if data.get(10..)? == b"BLOCK" {
        return Some("Box");
    }
    match (data.get(6..10)?, data.get(10)?) {
        ([8, 0, 0, 0], 1) => Some("Hull"),
        ([8, 0, 0, 0], 3) => Some("PreciseConvexDecomposition"),
        ([8, 0, 0, 0], 6) => Some("Default"),
        _ => None,
    }
}

pub fn decode(data: &[u8]) -> Option<Vec<Vec<DVec3>>> {
    if matches!(fidelity(data)?, "Box") {
        return None;
    }
    let packed = data.get(12..)?;
    let size = zstd::zstd_safe::get_frame_content_size(packed).ok()??;
    if size > LARGEST as u64 {
        return None;
    }
    let raw = zstd::bulk::decompress(packed, size as usize).ok()?;
    let word = |i: usize| {
        Some(u32::from_le_bytes(
            raw.get(i * 4..i * 4 + 4)?.try_into().ok()?,
        ))
    };
    let [count, vertices, triangles, most] =
        [word(0)?, word(1)?, word(2)?, word(3)?].map(|n| n as usize);
    let at = HEADER.checked_add(word(7)? as usize)?;
    let bytes = raw.get(at..at.checked_add(vertices.checked_mul(12)?)?)?;
    // Each hull is closed: twice its vertices less four triangles.
    if count == 0 || triangles + 4 * count != 2 * vertices {
        return None;
    }
    let points: Vec<DVec3> = bytes
        .chunks_exact(12)
        .map(|c| {
            let f = |i: usize| f64::from(f32::from_le_bytes(c[i..i + 4].try_into().unwrap()));
            DVec3::new(f(0), f(4), f(8))
        })
        .collect();
    if !points.iter().all(|p| p.is_finite()) {
        return None;
    }
    let mut search = Search {
        points: &points,
        most,
        effort: EFFORT,
        dead: HashSet::new(),
    };
    let mut lengths = vec![];
    if !search.split(0, count, false, &mut lengths) {
        return None;
    }
    let mut left = points.as_slice();
    let hulls = lengths
        .into_iter()
        .map(|n| {
            let (hull, rest) = left.split_at(n);
            left = rest;
            hull.to_vec()
        })
        .collect();
    Some(hulls)
}

struct Search<'a> {
    points: &'a [DVec3],
    most: usize,
    effort: usize,
    dead: HashSet<(usize, usize, bool)>,
}
impl Search<'_> {
    // Cuts the vertices from `at` into `count` hulls, the largest of `most` vertices.
    fn split(&mut self, at: usize, count: usize, full: bool, out: &mut Vec<usize>) -> bool {
        let left = self.points.len() - at;
        if count == 0 {
            return left == 0 && full;
        }
        if left < 4 * count || left > self.most * count || self.dead.contains(&(at, count, full)) {
            return false;
        }
        // The start of a hull can pass for a smaller one, so longer runs come first.
        for n in (4..=self.reach(at).min(self.most)).rev() {
            if self.hull(at, n) {
                out.push(n);
                if self.split(at + n, count - 1, full || n == self.most, out) {
                    return true;
                }
                out.pop();
            }
        }
        self.dead.insert((at, count, full));
        false
    }
    // How many vertices from `at` could be one hull: those before a vertex repeats or
    // lies across the first triangle's plane from another.
    fn reach(&self, at: usize) -> usize {
        let p = &self.points[at..];
        let normal = (p[1] - p[0]).cross(p[2] - p[0]).normalize_or_zero();
        if normal == DVec3::ZERO {
            return 0;
        }
        let (mut lo, mut hi, mut extent) = (0f64, 0f64, 0f64);
        for (i, q) in p.iter().enumerate() {
            let d = normal.dot(*q - p[0]);
            (lo, hi) = (lo.min(d), hi.max(d));
            extent = extent.max(q.distance(p[0]));
            let slack = 2e-3 * extent;
            if (lo < -slack && hi > slack) || p[..i].contains(q) {
                return i;
            }
        }
        p.len()
    }
    // Whether every vertex is a corner of the hull around them all.
    fn convex(p: &[DVec3], extent: f64) -> bool {
        let near: Vec<V> = p
            .iter()
            .map(|q| V::from_array((*q - p[0]).as_vec3().to_array()))
            .collect();
        let Ok((corners, triangles)) = try_convex_hull(&near) else {
            return false;
        };
        let planes: Vec<(V, f32)> = triangles
            .iter()
            .filter_map(|t| {
                let [a, b, c] = t.map(|i| corners[i as usize]);
                let normal = (b - a).cross(c - a).try_normalize()?;
                Some((normal, normal.dot(a)))
            })
            .collect();
        let slack = 1e-3 * extent as f32;
        near.iter()
            .all(|q| planes.iter().any(|(n, d)| d - n.dot(*q) <= slack))
    }
    // Whether n vertices are one hull in the order the walk meets them.
    fn hull(&mut self, at: usize, n: usize) -> bool {
        let p = &self.points[at..at + n];
        let extent = p.iter().fold(DVec3::ZERO, |m, q| m.max((*q - p[0]).abs()));
        let extent = extent.max_element();
        let slack = 1e-4 * extent;
        // Rounding can break the walk over a finely curved hull.
        if n > WALKED {
            self.effort = self.effort.saturating_sub(n * n / 8);
            return self.effort > 0 && Self::convex(p, extent);
        }
        // 1 when every vertex is behind the triangle, -1 when in front, 0 when neither.
        let side = |a: usize, b: usize, c: usize| {
            let normal = (p[b] - p[a]).cross(p[c] - p[a]);
            let length = normal.length();
            if length <= 1e-12 {
                return 0;
            }
            // Rounding turns a thin triangle's plane further, so far points miss by more.
            let longest = p[a]
                .distance(p[b])
                .max(p[b].distance(p[c]))
                .max(p[c].distance(p[a]));
            let slack = slack * (1. + extent * longest / length).min(50.);
            let normal = normal / length;
            let (lo, hi) = p.iter().fold((0f64, 0f64), |(lo, hi), q| {
                let d = normal.dot(*q - p[a]);
                (lo.min(d), hi.max(d))
            });
            match (hi <= slack, lo >= -slack) {
                (true, _) => 1,
                (_, true) => -1,
                _ => 0,
            }
        };
        let facing = side(0, 1, 2);
        if facing == 0 || self.effort == 0 {
            return false;
        }
        // Loops of edges with untouched surface beyond them, and the vertices met so far.
        // The next triangle always joins the last loop's first edge.
        let mut todo = vec![(vec![vec![2, 0, 1]], 3)];
        let mut seen = HashSet::new();
        while let Some((mut loops, met)) = todo.pop() {
            self.effort = self.effort.saturating_sub(n);
            if self.effort == 0 {
                return false;
            }
            let Some(edge) = loops.pop() else {
                if met == n {
                    return true;
                }
                continue;
            };
            let (a, b, len) = (edge[0], edge[1], edge.len());
            let mut push = |more: Vec<Vec<usize>>, met: usize| {
                let mut next = loops.clone();
                next.extend(more);
                if seen.insert((next.clone(), met)) {
                    todo.push((next, met));
                }
            };
            for i in 2..len {
                let v = edge[i];
                if side(b, a, v) != facing {
                    continue;
                }
                if len == 3 {
                    push(vec![], met);
                } else if i == 2 {
                    push(vec![[&[a], &edge[2..]].concat()], met);
                } else if i == len - 1 {
                    push(vec![[&[v], &edge[1..len - 1]].concat()], met);
                } else {
                    push(
                        vec![[&[a], &edge[i..]].concat(), [&[v], &edge[1..i]].concat()],
                        met,
                    );
                }
            }
            if met < n && side(b, a, met) == facing {
                push(vec![[&[a, met], &edge[1..]].concat()], met + 1);
            }
        }
        false
    }
}
