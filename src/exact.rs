//! Where a ray or a moving ball meets a part. parry finds these for a cylinder's side,
//! and for a ball against anything with edges, by a search that stops at about a
//! thousandth, so the hit is worked out again here to the last digit.
use glam::DVec3 as D;
use parry3d::{
    bounding_volume::BoundingVolume,
    math::{Pose, Vector as V},
    query::{Ray, RayCast},
    shape::{ConvexPolyhedron, Shape},
};

fn wide(v: V) -> D {
    D::new(v.x.into(), v.y.into(), v.z.into())
}
fn narrow(v: D) -> V {
    V::new(v.x as f32, v.y as f32, v.z as f32)
}

/// Where a ray from outside enters a cylinder about the Y axis of its own space: how
/// much of `d` it covers first and the normal there.
fn into_cylinder(half: f64, radius: f64, p: D, d: D) -> Option<(f64, D)> {
    let (mut enter, mut leave, mut normal) = (f64::NEG_INFINITY, f64::INFINITY, D::ZERO);
    if d.y != 0. {
        let (a, b) = ((-half - p.y) / d.y, (half - p.y) / d.y);
        (enter, leave) = (a.min(b), a.max(b));
        normal = D::new(0., -d.y.signum(), 0.);
    } else if p.y.abs() > half {
        return None;
    }
    let a = d.x * d.x + d.z * d.z;
    let c = p.x * p.x + p.z * p.z - radius * radius;
    if a > 0. {
        let b = p.x * d.x + p.z * d.z;
        let root = b * b - a * c;
        if root < 0. {
            return None;
        }
        let first = (-b - root.sqrt()) / a;
        if first > enter {
            enter = first;
            let at = p + d * first;
            normal = D::new(at.x, 0., at.z).normalize();
        }
        leave = leave.min((-b + root.sqrt()) / a);
    } else if c > 0. {
        return None;
    }
    (enter <= leave && enter >= 0.).then_some((enter, normal))
}

/// Where a ray from outside enters a hull. One that runs along a side of it touches it,
/// so rays do not slip between two hulls that share a side.
fn into_hull(hull: &ConvexPolyhedron, p: V, d: V) -> Option<(f32, V)> {
    let bounds = hull.local_aabb();
    let slack = f64::from(bounds.extents().max_element()) * 1e-5;
    let (points, corners) = (hull.points(), hull.vertices_adj_to_face());
    let (from, along) = (wide(p), wide(d));
    let length = along.length();
    let (mut enter, mut leave, mut normal) = (f64::NEG_INFINITY, f64::INFINITY, V::ZERO);
    for face in hull.faces() {
        let n = wide(face.normal);
        let on = wide(points[corners[face.first_vertex_or_edge as usize] as usize]);
        let (out, speed) = (n.dot(from - on), n.dot(along));
        if speed.abs() <= 1e-6 * length {
            if out > slack {
                return None;
            }
        } else if speed < 0. {
            if -out / speed > enter {
                (enter, normal) = (-out / speed, face.normal);
            }
        } else {
            leave = leave.min((slack - out) / speed);
        }
    }
    (enter <= leave && enter >= 0.).then_some((enter as f32, normal))
}

/// Where a ray from outside meets a block or a ball, whose middle is `mid` and whose sides
/// point along `sides`: the distance, the normal and the place. Every step is rounded to
/// 32 bits in the order that gives Studio's own digits, so do not rearrange it.
pub fn surface(shape: &dyn Shape, sides: &[V; 3], mid: V, p: V, d: V) -> Option<(f32, V, V)> {
    let dot = |a: V, b: V| a.x * b.x + a.y * b.y + a.z * b.z;
    let out = |v: V| {
        let row = |a: f32, b: f32, c: f32| a * v.x + b * v.y + c * v.z;
        let [x, y, z] = sides;
        V::new(row(x.x, y.x, z.x), row(x.y, y.y, z.y), row(x.z, y.z, z.z))
    };
    let into = |v: V| V::new(dot(sides[0], v), dot(sides[1], v), dot(sides[2], v));
    let length = dot(d, d).sqrt();
    let from = into(p - mid);
    let along = into(d * (1. / length));
    let (t, normal) = if let Some(b) = shape.as_cuboid() {
        let half = b.half_extents;
        let (mut enter, mut leave, mut normal) = (f32::NEG_INFINITY, f32::INFINITY, V::ZERO);
        for i in 0..3 {
            if along[i] == 0. {
                if from[i].abs() > half[i] {
                    return None;
                }
                continue;
            }
            let (way, over) = (along[i].signum(), 1. / along[i]);
            let near = (-half[i] * way - from[i]) * over;
            if near > enter {
                (enter, normal) = (near, sides[i] * -way);
            }
            leave = leave.min((half[i] * way - from[i]) * over);
        }
        if enter > leave {
            return None;
        }
        (enter, normal)
    } else {
        let r = shape.as_ball()?.radius;
        let b = dot(from, along);
        let under = b * b - (dot(from, from) - r * r);
        if under < 0. {
            return None;
        }
        let t = -b - under.sqrt();
        let at = from + along * t;
        // Only the length of the normal is found in 64 bits.
        let long = wide(at).length();
        (t, out(narrow(wide(at) / long)))
    };
    if !(t >= 0. && t < length) {
        return None;
    }
    let at = out(from + along * t) + mid;
    // A side that points straight along an axis has no negative zeros.
    Some((t / length, normal + V::ZERO, at))
}

/// The first hit of a ray from outside the shape, as the part of `d` before it and the
/// normal.
pub fn ray(shape: &dyn Shape, pose: &Pose, p: V, d: V, limit: f32) -> Option<(f32, V)> {
    if let Some(c) = shape.as_cylinder() {
        let (from, along) = (pose.inverse_transform_point(p), pose.rotation.inverse() * d);
        let (t, n) = into_cylinder(
            c.half_height.into(),
            c.radius.into(),
            wide(from),
            wide(along),
        )?;
        return (t <= limit.into()).then(|| (t as f32, pose.rotation * narrow(n)));
    }
    if let Some(mesh) = shape.as_trimesh() {
        return crate::terrain::ray(mesh, p, d, limit);
    }
    if let Some(hull) = shape.as_convex_polyhedron() {
        let turn = pose.rotation.inverse();
        let (t, n) = into_hull(hull, pose.inverse_transform_point(p), turn * d)?;
        return (t <= limit).then(|| (t, pose.rotation * n));
    }
    if let Some(all) = shape.as_compound() {
        let (from, along) = (pose.inverse_transform_point(p), pose.rotation.inverse() * d);
        let line = Ray::new(from, along);
        let mut first: Option<(f32, V)> = None;
        for ((at, piece), bounds) in all.shapes().iter().zip(all.aabbs()) {
            let most = first.map_or(limit, |f| f.0);
            if bounds
                .loosened(1e-3)
                .cast_local_ray(&line, most, true)
                .is_some()
                && let Some(hit) = ray(piece.as_ref(), at, from, along, most)
            {
                first = Some(hit);
            }
        }
        return first.map(|(t, n)| (t, pose.rotation * n));
    }
    let hit = shape.cast_ray_and_get_normal(pose, &Ray::new(p, d), limit, false)?;
    Some((hit.time_of_impact, hit.normal))
}

fn on_triangle(p: D, [a, b, c]: [D; 3]) -> D {
    let (ab, ac, ap) = (b - a, c - a, p - a);
    let (d1, d2) = (ab.dot(ap), ac.dot(ap));
    if d1 <= 0. && d2 <= 0. {
        return a;
    }
    let bp = p - b;
    let (d3, d4) = (ab.dot(bp), ac.dot(bp));
    if d3 >= 0. && d4 <= d3 {
        return b;
    }
    let vc = d1 * d4 - d3 * d2;
    if vc <= 0. && d1 >= 0. && d3 <= 0. {
        return a + ab * (d1 / (d1 - d3));
    }
    let cp = p - c;
    let (d5, d6) = (ab.dot(cp), ac.dot(cp));
    if d6 >= 0. && d5 <= d6 {
        return c;
    }
    let vb = d5 * d2 - d1 * d6;
    if vb <= 0. && d2 >= 0. && d6 <= 0. {
        return a + ac * (d2 / (d2 - d6));
    }
    let va = d3 * d6 - d5 * d4;
    if va <= 0. && d4 - d3 >= 0. && d5 - d6 >= 0. {
        return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)));
    }
    let whole = va + vb + vc;
    a + ab * (vb / whole) + ac * (vc / whole)
}

fn triangles(hull: &ConvexPolyhedron) -> Vec<[D; 3]> {
    let (points, faces) = hull.to_trimesh();
    faces
        .iter()
        .map(|f| f.map(|i| wide(points[i as usize])))
        .collect()
}

/// Works out where a ball that moves by `d` first touches the shape, from a hit `t`
/// close to it. The gap to a convex shape shrinks no faster than it does at first, so
/// each step ends short of the hit or on it.
pub fn ball(shape: &dyn Shape, pose: &Pose, p: V, r: f32, d: V, t: f32) -> Option<(f32, V)> {
    let faces = match shape.as_convex_polyhedron() {
        Some(hull) if hull.points().len() <= 32 => triangles(hull),
        Some(_) => return None,
        None => vec![],
    };
    let nearest: Box<dyn Fn(D) -> D> = if !faces.is_empty() {
        Box::new(move |at| {
            faces
                .iter()
                .map(|f| on_triangle(at, *f))
                .min_by(|a, b| a.distance_squared(at).total_cmp(&b.distance_squared(at)))
                .unwrap_or(at)
        })
    } else if let Some(b) = shape.as_cuboid() {
        let half = wide(b.half_extents);
        Box::new(move |at| at.clamp(-half, half))
    } else {
        let c = shape.as_cylinder()?;
        let (half, radius) = (f64::from(c.half_height), f64::from(c.radius));
        Box::new(move |at| {
            let out = (at.x * at.x + at.z * at.z).sqrt();
            let k = if out > radius { radius / out } else { 1. };
            D::new(at.x * k, at.y.clamp(-half, half), at.z * k)
        })
    };
    let from = wide(pose.inverse_transform_point(p));
    let along = wide(pose.rotation.inverse() * d);
    let (r, mut t, mut normal) = (f64::from(r), f64::from(t), None);
    for _ in 0..16 {
        let at = from + along * t;
        let out = at - nearest(at);
        let gap = out.length();
        if gap < 1e-6 {
            return None;
        }
        let n = out / gap;
        let closing = -n.dot(along);
        if closing <= 1e-9 {
            break;
        }
        normal = Some(n);
        let step = (gap - r) / closing;
        t += step;
        if step.abs() < 1e-9 {
            break;
        }
    }
    let n = normal?;
    (0. ..=1.)
        .contains(&t)
        .then(|| (t as f32, pose.rotation * narrow(n)))
}

/// A shape as a few corners about its centre with everything within `round` of them.
struct Body {
    corners: Vec<D>,
    round: f64,
    /// The normals of its sides and the directions of its edges.
    sides: Vec<D>,
    edges: Vec<D>,
}

fn seen_before(list: &[D], n: D) -> bool {
    list.iter().any(|m| m.dot(n) > 1. - 1e-10)
}

impl Body {
    fn new(shape: &dyn Shape, pose: &Pose) -> Option<Self> {
        let block = |half: V| {
            let (x, y, z) = (half.x, half.y, half.z);
            let corner = |i: i32| {
                let side = |bit: i32, v: f32| if i & bit == 0 { v } else { -v };
                V::new(side(1, x), side(2, y), side(4, z))
            };
            (0..8).map(corner).collect::<Vec<_>>()
        };
        let (corners, round) = if let Some(b) = shape.as_cuboid() {
            (block(b.half_extents), 0.)
        } else if let Some(b) = shape.as_round_cuboid() {
            (block(b.inner_shape.half_extents), b.border_radius)
        } else if let Some(b) = shape.as_ball() {
            (vec![V::ZERO], b.radius)
        } else if let Some(b) = shape.as_convex_polyhedron() {
            (b.points().to_vec(), 0.)
        } else if let Some(t) = shape.as_triangle() {
            (vec![t.a, t.b, t.c], 0.)
        } else {
            let b = shape.as_round_convex_polyhedron()?;
            (b.inner_shape.points().to_vec(), b.border_radius)
        };
        if corners.len() > 8 {
            return None;
        }
        let turn = |v: &V| {
            let q = pose.rotation;
            glam::DQuat::from_xyzw(q.x.into(), q.y.into(), q.z.into(), q.w.into()).normalize()
                * wide(*v)
        };
        let corners: Vec<D> = corners.iter().map(turn).collect();
        let size = corners.iter().fold(0f64, |a, v| a.max(v.length()));
        let (mut sides, mut held) = (vec![], vec![]);
        for (i, a) in corners.iter().enumerate() {
            for (j, b) in corners.iter().enumerate().skip(i + 1) {
                for c in &corners[j + 1..] {
                    let n = (b - a).cross(c - a);
                    if n.length() <= size * size * 1e-9 {
                        continue;
                    }
                    let n = n.normalize();
                    for n in [n, -n] {
                        let top = n.dot(*a);
                        let on = |v: &D| n.dot(*v) - top;
                        if corners.iter().all(|v| on(v) < size * 1e-6) && !seen_before(&sides, n) {
                            sides.push(n);
                            held.push(
                                corners
                                    .iter()
                                    .map(|v| on(v) > -size * 1e-6)
                                    .collect::<Vec<_>>(),
                            );
                        }
                    }
                }
            }
        }
        // Two corners that share two sides are the ends of an edge.
        let mut edges: Vec<D> = vec![];
        for i in 0..corners.len() {
            for j in i + 1..corners.len() {
                let shared = held.iter().filter(|on| on[i] && on[j]).count();
                let along = corners[j] - corners[i];
                if shared >= 2 && along.length() > size * 1e-9 {
                    let e = along.normalize();
                    if !seen_before(&edges, e) && !seen_before(&edges, -e) {
                        edges.push(e);
                    }
                }
            }
        }
        Some(Self {
            corners,
            round: round.into(),
            sides,
            edges,
        })
    }
    fn reach(&self, n: D) -> f64 {
        self.corners
            .iter()
            .fold(f64::NEG_INFINITY, |a, v| a.max(n.dot(*v)))
    }
}

/// The corners of the side of A - B that faces `n`, in order around it, each with the
/// corner of A it comes from.
fn face(a: &Body, b: &Body, scale: f64, n: D) -> Vec<(D, D)> {
    let (top, low) = (a.reach(n), b.reach(-n));
    let near = |list: &[D], n: D, top: f64| -> Vec<D> {
        list.iter()
            .copied()
            .filter(|v| n.dot(*v) > top - 1e-5)
            .collect()
    };
    let mut all: Vec<(D, D)> = vec![];
    for p in near(&a.corners, n, top) {
        for q in near(&b.corners, -n, low) {
            all.push((p - q * scale, p));
        }
    }
    // Gift wrapping, which leaves out the points inside.
    let (x, y) = n.any_orthonormal_pair();
    let flat = |v: D| (v.dot(x), v.dot(y));
    all.sort_by(|a, b| {
        let (a, b) = (flat(a.0), flat(b.0));
        a.0.total_cmp(&b.0).then(a.1.total_cmp(&b.1))
    });
    all.dedup_by(|a, b| a.0.distance(b.0) < 1e-7);
    if all.len() < 3 {
        return all;
    }
    let turn = |o: D, a: D, b: D| {
        let ((ox, oy), (ax, ay), (bx, by)) = (flat(o), flat(a), flat(b));
        (ax - ox) * (by - oy) - (ay - oy) * (bx - ox)
    };
    let half = |points: &mut dyn Iterator<Item = (D, D)>| {
        let mut out: Vec<(D, D)> = vec![];
        for p in points {
            while out.len() >= 2 && turn(out[out.len() - 2].0, out[out.len() - 1].0, p.0) <= 1e-9 {
                out.pop();
            }
            out.push(p);
        }
        out.pop();
        out
    };
    let mut hull = half(&mut all.iter().copied());
    hull.extend(half(&mut all.iter().rev().copied()));
    hull
}

/// The point of a face closest to `at`, and the point of A it comes from.
fn on_face(face: &[(D, D)], at: D) -> Option<(D, D)> {
    let first = face.first()?;
    let mut best: Option<(D, D)> = None;
    for i in 1..face.len().max(2) {
        let b = face.get(i).unwrap_or(first);
        let c = face.get(i + 1).unwrap_or(b);
        if face.len() > 2 && i + 1 == face.len() {
            break;
        }
        let p = on_triangle(at, [first.0, b.0, c.0]);
        if best.is_some_and(|(q, _)| q.distance_squared(at) <= p.distance_squared(at) + 1e-12) {
            continue;
        }
        // How much of each corner makes up the point.
        let (u, v, w) = (b.0 - first.0, c.0 - first.0, p - first.0);
        let (uu, uv, vv, wu, wv) = (u.dot(u), u.dot(v), v.dot(v), w.dot(u), w.dot(v));
        let whole = uu * vv - uv * uv;
        let (s, t) = if whole > 1e-14 {
            ((vv * wu - uv * wv) / whole, (uu * wv - uv * wu) / whole)
        } else if uu > 0. {
            (wu / uu, 0.)
        } else {
            (0., 0.)
        };
        best = Some((p, first.1 + (b.1 - first.1) * s + (c.1 - first.1) * t));
    }
    best
}

/// Where a shape that moves by `d`, and grows from 1 to 1 + `gradient` times its size on
/// the way, first touches a part: how much of `d` that takes, the part's normal and the
/// point on the part. The outer None is for shapes with too many corners. The point is
/// the one Studio gives: the solver there keeps three corner pairs, and mixes the part's
/// corners as the pairs mix to the hit.
#[allow(clippy::type_complexity)]
pub fn solid(
    part: (&dyn Shape, &Pose),
    probe: (&dyn Shape, &Pose),
    end: &dyn Shape,
    d: V,
    gradient: f32,
) -> Option<Option<(f32, V, V)>> {
    let (a, b) = (Body::new(part.0, part.1)?, Body::new(probe.0, probe.1)?);
    let centre = wide(part.1.translation);
    let from = wide(probe.1.translation) - centre;
    let (d, g) = (wide(d), f64::from(gradient));
    let last = match end.as_ball() {
        Some(ball) => ball.radius.into(),
        None => b.round,
    };
    let mut ways: Vec<D> = a.sides.clone();
    let mut add = |n: D| {
        if !seen_before(&ways, n) {
            ways.push(n);
        }
    };
    b.sides.iter().for_each(|n| add(-*n));
    for e in &a.edges {
        for f in &b.edges {
            let n = e.cross(*f);
            if n.length() > 1e-7 {
                let n = n.normalize();
                add(n);
                add(-n);
            }
        }
    }
    let done = |t: f64, n: D, at: D| {
        let hit = centre + at + n * a.round;
        Some((t > 0. && t < 1.).then(|| (t as f32, narrow(n), narrow(hit))))
    };
    if a.round + b.round == 0. && last == 0. {
        // Between flat sides the hit is where the last of them lets it in.
        let (mut enter, mut leave, mut normal) = (f64::NEG_INFINITY, f64::INFINITY, None);
        for n in &ways {
            let room = a.reach(*n) + b.reach(-*n) - n.dot(from);
            let speed = n.dot(d) - g * b.reach(-*n);
            if speed.abs() < 1e-12 {
                if room < 0. {
                    return Some(None);
                }
            } else if speed < 0. {
                if room / speed > enter + 1e-9 {
                    (enter, normal) = (room / speed, Some(*n));
                }
            } else {
                leave = leave.min(room / speed);
            }
        }
        let Some(n) = normal.filter(|_| enter <= leave) else {
            return Some(None);
        };
        let side = face(&a, &b, 1. + g * enter, n);
        let (_, at) = on_face(&side, from + d * enter)?;
        return done(enter, n, at);
    }
    // Rounded shapes touch when the gap is as wide as both borders. The gap shrinks no
    // faster than it does at first, so each step ends short of the hit or on it.
    let mut t = 0.;
    for _ in 0..100 {
        let (at, scale) = (from + d * t, 1. + g * t);
        let mut best: Option<(D, D)> = None;
        let mut try_face = |n: D| {
            if let Some(p) = on_face(&face(&a, &b, scale, n), at)
                && best.is_none_or(|q| p.0.distance_squared(at) < q.0.distance_squared(at) - 1e-12)
            {
                best = Some(p);
            }
        };
        for n in &ways {
            if n.dot(at) > a.reach(*n) + b.reach(-*n) * scale {
                try_face(*n);
            }
        }
        if ways.is_empty() {
            try_face(D::Y);
        }
        let (near, on) = best?;
        let gap = (at - near).length();
        if gap < 1e-9 {
            return None;
        }
        let n = (at - near) / gap;
        let speed = n.dot(d) - g * b.reach(-n) - (last - b.round);
        let left = gap - a.round - b.round - (last - b.round) * t;
        if left.abs() < 1e-9 {
            return done(t, n, on);
        }
        if speed > -1e-9 {
            return Some(None);
        }
        t -= left / speed;
        if !(0. ..=1.).contains(&t) {
            return Some(None);
        }
    }
    Some(None)
}
