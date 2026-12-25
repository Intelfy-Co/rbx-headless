// Solid modeling. A solid is a set of convex pieces that touch but never overlap, so
// unions, subtractions and intersections are exact: each clips convex pieces by the
// planes of others. Balls and cylinders are faceted, as in Roblox.
use glam::{DAffine3, DVec3};
use lune_roblox::datatypes::types::{CFrame, Vector3};
use mlua::{Error, Lua, Result, Table, UserDataRef as Ref};
use parry3d::{
    math::{Pose, Vector as V},
    shape::SharedShape,
    transformation::try_convex_hull,
};
use std::{cell::RefCell, collections::HashMap, rc::Rc};

// Points this close to a plane, in studs, lie on it.
const EPS: f64 = 1e-5;
// Pieces with less volume than this, in cubic studs, are rounding.
const SLIVER: f64 = 1e-7;
const MOST_PIECES: usize = 6000;

#[derive(Clone, Copy)]
struct Plane {
    n: DVec3,
    d: f64,
    // The color of the part this side came from, with a bit above it, or 0.
    paint: u32,
    // Which of the CURVES this side is a flat piece of, or 0.
    curve: u32,
}
impl Plane {
    fn side(&self, p: DVec3) -> f64 {
        self.n.dot(p) - self.d
    }
    fn flip(self) -> Self {
        Self {
            n: -self.n,
            d: -self.d,
            ..self
        }
    }
}
#[derive(Clone)]
struct Face {
    plane: Plane,
    points: Vec<DVec3>,
}
#[derive(Clone)]
struct Piece {
    faces: Vec<Face>,
    lo: DVec3,
    hi: DVec3,
}
fn area_vector(points: &[DVec3]) -> DVec3 {
    let o = points[0];
    points
        .windows(2)
        .skip(1)
        .fold(DVec3::ZERO, |sum, w| sum + (w[0] - o).cross(w[1] - o))
        / 2.
}
// Orders a convex polygon's corners counterclockwise about its normal.
fn around(rim: &mut [DVec3], n: DVec3) {
    let center = rim.iter().sum::<DVec3>() / rim.len() as f64;
    let u = n.any_orthonormal_vector();
    let v = n.cross(u);
    let angle = |p: &DVec3| (*p - center).dot(v).atan2((*p - center).dot(u));
    rim.sort_by(|a, b| angle(a).total_cmp(&angle(b)));
}
// The part of a polygon on the inner side of a plane.
fn trim(points: &[DVec3], plane: &Plane) -> Vec<DVec3> {
    let mut out = Vec::with_capacity(points.len() + 1);
    for (i, &a) in points.iter().enumerate() {
        let b = points[(i + 1) % points.len()];
        let (s, t) = (plane.side(a), plane.side(b));
        if s <= EPS {
            out.push(a);
        }
        if (s > EPS && t < -EPS) || (s < -EPS && t > EPS) {
            out.push(a + (b - a) * (s / (s - t)));
        }
    }
    out
}
impl Piece {
    fn new(faces: Vec<Face>) -> Self {
        let mut lo = DVec3::INFINITY;
        let mut hi = DVec3::NEG_INFINITY;
        for p in faces.iter().flat_map(|f| &f.points) {
            lo = lo.min(*p);
            hi = hi.max(*p);
        }
        Self { faces, lo, hi }
    }
    // The convex solid around the points, one face for each list of corners.
    fn build(points: &[DVec3], faces: &[Vec<usize>], at: &DAffine3) -> Self {
        let center = points.iter().sum::<DVec3>() / points.len() as f64;
        let faces = faces
            .iter()
            .map(|list| {
                let mut list: Vec<DVec3> = list.iter().map(|&i| points[i]).collect();
                if area_vector(&list).dot(list[0] - center) < 0. {
                    list.reverse();
                }
                let points: Vec<DVec3> = list.iter().map(|&p| at.transform_point3(p)).collect();
                let n = area_vector(&points).normalize();
                Face {
                    plane: Plane {
                        n,
                        d: n.dot(points[0]),
                        paint: 0,
                        curve: 0,
                    },
                    points,
                }
            })
            .collect();
        Self::new(faces)
    }
    // Marks its first sides as flat pieces of something round.
    fn round(mut self, sides: usize, ball: bool, at: DAffine3) -> Self {
        let curve = Curve { ball, at }.keep();
        for f in self.faces.iter_mut().take(sides) {
            f.plane.curve = curve;
        }
        self
    }
    fn primitive(kind: &str, size: DVec3, at: &DAffine3) -> Self {
        let h = size / 2.;
        let p = DVec3::new;
        match kind {
            "Ball" => {
                let r = h.min_element();
                let g = (1. + 5f64.sqrt()) / 2.;
                let mut points: Vec<DVec3> = [
                    (-1., g, 0.),
                    (1., g, 0.),
                    (-1., -g, 0.),
                    (1., -g, 0.),
                    (0., -1., g),
                    (0., 1., g),
                    (0., -1., -g),
                    (0., 1., -g),
                    (g, 0., -1.),
                    (g, 0., 1.),
                    (-g, 0., -1.),
                    (-g, 0., 1.),
                ]
                .map(|(x, y, z)| p(x, y, z).normalize() * r)
                .to_vec();
                let mut faces: Vec<[usize; 3]> = vec![
                    [0, 11, 5],
                    [0, 5, 1],
                    [0, 1, 7],
                    [0, 7, 10],
                    [0, 10, 11],
                    [1, 5, 9],
                    [5, 11, 4],
                    [11, 10, 2],
                    [10, 7, 6],
                    [7, 1, 8],
                    [3, 9, 4],
                    [3, 4, 2],
                    [3, 2, 6],
                    [3, 6, 8],
                    [3, 8, 9],
                    [4, 9, 5],
                    [2, 4, 11],
                    [6, 2, 10],
                    [8, 6, 7],
                    [9, 8, 1],
                ];
                // 320 faces hold 96.6% of the ball's volume; Studio's hold 96.9%.
                for _ in 0..2 {
                    let mut halves: HashMap<(usize, usize), usize> = HashMap::new();
                    let mut next = Vec::with_capacity(faces.len() * 4);
                    for [a, b, c] in faces {
                        let mut half = |i: usize, j: usize| {
                            *halves.entry((i.min(j), i.max(j))).or_insert_with(|| {
                                points.push((points[i] + points[j]).normalize() * r);
                                points.len() - 1
                            })
                        };
                        let (x, y, z) = (half(a, b), half(b, c), half(c, a));
                        next.extend([[a, x, z], [b, y, x], [c, z, y], [x, y, z]]);
                    }
                    faces = next;
                }
                let faces: Vec<Vec<usize>> = faces.iter().map(|f| f.to_vec()).collect();
                Self::build(&points, &faces, at).round(faces.len(), true, *at)
            }
            "Cylinder" => {
                const SIDES: usize = 24;
                let r = h.y.min(h.z);
                let points: Vec<DVec3> = (0..SIDES * 2)
                    .map(|i| {
                        let a = (i / 2) as f64 * std::f64::consts::TAU / SIDES as f64;
                        p(
                            if i % 2 == 0 { -h.x } else { h.x },
                            r * a.cos(),
                            r * a.sin(),
                        )
                    })
                    .collect();
                let mut faces: Vec<Vec<usize>> = (0..SIDES)
                    .map(|i| {
                        let j = (i + 1) % SIDES;
                        vec![i * 2, i * 2 + 1, j * 2 + 1, j * 2]
                    })
                    .collect();
                faces.push((0..SIDES).map(|i| i * 2).collect());
                faces.push((0..SIDES).map(|i| i * 2 + 1).collect());
                Self::build(&points, &faces, at).round(SIDES, false, *at)
            }
            "Wedge" | "WedgePart" => Self::build(
                &[
                    p(-h.x, -h.y, -h.z),
                    p(h.x, -h.y, -h.z),
                    p(h.x, -h.y, h.z),
                    p(-h.x, -h.y, h.z),
                    p(-h.x, h.y, h.z),
                    p(h.x, h.y, h.z),
                ],
                &[
                    vec![0, 1, 2, 3],
                    vec![2, 3, 4, 5],
                    vec![0, 1, 5, 4],
                    vec![0, 3, 4],
                    vec![1, 2, 5],
                ],
                at,
            ),
            "CornerWedge" | "CornerWedgePart" => Self::build(
                &[
                    p(-h.x, -h.y, -h.z),
                    p(h.x, -h.y, -h.z),
                    p(h.x, -h.y, h.z),
                    p(-h.x, -h.y, h.z),
                    p(h.x, h.y, -h.z),
                ],
                &[
                    vec![0, 1, 2, 3],
                    vec![0, 1, 4],
                    vec![1, 2, 4],
                    vec![2, 3, 4],
                    vec![3, 0, 4],
                ],
                at,
            ),
            _ => Self::build(
                &(0..8)
                    .map(|i| {
                        let s = |bit: usize| if i & bit == 0 { -1. } else { 1. };
                        h * p(s(1), s(2), s(4))
                    })
                    .collect::<Vec<_>>(),
                &[
                    vec![0, 2, 6, 4],
                    vec![1, 3, 7, 5],
                    vec![0, 1, 5, 4],
                    vec![2, 3, 7, 6],
                    vec![0, 1, 3, 2],
                    vec![4, 5, 7, 6],
                ],
                at,
            ),
        }
    }
    // A saved hull. One saved as a flat sheet still collides and stops rays, so it gets a
    // little thickness.
    fn saved(points: &[DVec3]) -> Option<Self> {
        Self::hull(points).or_else(|| {
            let from = *points.first()?;
            let far = |a: &DVec3, b: &DVec3| a.length_squared().total_cmp(&b.length_squared());
            let side = points.iter().map(|p| *p - from).max_by(far)?;
            let across = points.iter().map(|p| side.cross(*p - from)).max_by(far)?;
            let thin = across.normalize_or_zero() * side.length() * 5e-4;
            let sheet = points.iter().flat_map(|p| [*p - thin, *p + thin]);
            Self::hull(&sheet.collect::<Vec<_>>())
        })
    }
    // The convex hull of a set of points, or None when they are flat.
    fn hull(points: &[DVec3]) -> Option<Self> {
        let origin = *points.first()?;
        let near: Vec<V> = points
            .iter()
            .map(|p| V::from_array((*p - origin).as_vec3().to_array()))
            .collect();
        let (corners, triangles) = try_convex_hull(&near).ok()?;
        let corners: Vec<DVec3> = corners
            .iter()
            .map(|p| DVec3::from_array(p.to_array().map(f64::from)) + origin)
            .collect();
        let mut triangles: Vec<[DVec3; 3]> = triangles
            .iter()
            .map(|t| t.map(|i| corners[i as usize]))
            .collect();
        // Triangles of one flat face become one face, on the plane of its largest.
        let area = |t: &[DVec3; 3]| area_vector(t).length();
        triangles.sort_by(|a, b| area(b).total_cmp(&area(a)));
        let extent = near.iter().map(|p| p.length()).fold(0., f32::max);
        let flat = EPS.max(f64::from(extent) * 1e-6) * 2.;
        let mut faces: Vec<Face> = vec![];
        for t in &triangles {
            let n = area_vector(t).normalize_or_zero();
            if n == DVec3::ZERO
                || faces.iter().any(|f| {
                    f.plane.n.dot(n) > 0. && t.iter().all(|p| f.plane.side(*p).abs() <= flat)
                })
            {
                continue;
            }
            let plane = Plane {
                n,
                d: n.dot(t[0]),
                paint: 0,
                curve: 0,
            };
            let mut rim: Vec<DVec3> = vec![];
            for p in &corners {
                if plane.side(*p).abs() <= flat && !rim.iter().any(|q| q.distance(*p) < EPS) {
                    rim.push(*p);
                }
            }
            if rim.len() < 3 {
                continue;
            }
            around(&mut rim, n);
            faces.push(Face { plane, points: rim });
        }
        let piece = Self::new(faces);
        (piece.faces.len() >= 4 && piece.measure().0 > SLIVER).then_some(piece)
    }
    fn points(&self) -> impl Iterator<Item = &DVec3> {
        self.faces.iter().flat_map(|f| &f.points)
    }
    // What is left on the inner side of a plane.
    fn clip(&self, plane: &Plane) -> Option<Self> {
        let (mut inside, mut outside) = (false, false);
        for p in self.points() {
            let s = plane.side(*p);
            inside |= s < -EPS;
            outside |= s > EPS;
        }
        if !inside {
            return None;
        } else if !outside {
            return Some(self.clone());
        }
        let mut faces = Vec::with_capacity(self.faces.len() + 1);
        let mut rim: Vec<DVec3> = vec![];
        for face in &self.faces {
            let points = trim(&face.points, plane);
            for &p in &points {
                if plane.side(p).abs() <= EPS && !rim.iter().any(|q| q.distance(p) < EPS) {
                    rim.push(p);
                }
            }
            if points.len() >= 3 && area_vector(&points).length() > 1e-12 {
                faces.push(Face {
                    plane: face.plane,
                    points,
                });
            }
        }
        if rim.len() >= 3 {
            around(&mut rim, plane.n);
            faces.push(Face {
                plane: *plane,
                points: rim,
            });
        }
        let piece = Self::new(faces);
        (piece.faces.len() >= 4 && piece.measure().0 > SLIVER).then_some(piece)
    }
    // Where a line along X at y and z enters and leaves the piece.
    fn span(&self, y: f64, z: f64) -> Option<(f64, f64)> {
        let (mut from, mut to) = (f64::NEG_INFINITY, f64::INFINITY);
        for f in &self.faces {
            let left = f.plane.d - f.plane.n.y * y - f.plane.n.z * z;
            let x = f.plane.n.x;
            if x > 1e-12 {
                to = to.min(left / x);
            } else if x < -1e-12 {
                from = from.max(left / x);
            } else if left < 0. {
                return None;
            }
        }
        (from < to).then_some((from, to))
    }
    // Volume, and the center of mass times it.
    fn measure(&self) -> (f64, DVec3) {
        let o = self.faces[0].points[0];
        let (mut volume, mut moment) = (0., DVec3::ZERO);
        for f in &self.faces {
            let a = f.points[0] - o;
            for w in f.points.windows(2).skip(1) {
                let (b, c) = (w[0] - o, w[1] - o);
                let v = a.dot(b.cross(c)) / 6.;
                volume += v;
                moment += (a + b + c) / 4. * v;
            }
        }
        (volume, moment + o * volume)
    }
    fn apart(&self, other: &Self) -> bool {
        self.lo.cmpge(other.hi - EPS).any() || other.lo.cmpge(self.hi - EPS).any()
    }
    fn intersect(&self, other: &Self) -> Option<Self> {
        if self.apart(other) {
            return None;
        }
        let mut left = self.clone();
        for f in &other.faces {
            left = left.clip(&f.plane)?;
        }
        Some(left)
    }
    // This piece less another, as convex pieces.
    fn subtract(self, other: &Self, out: &mut Vec<Self>) {
        if self.intersect(other).is_none() {
            out.push(self);
            return;
        }
        let mut left = self;
        for f in &other.faces {
            out.extend(left.clip(&f.plane.flip()));
            match left.clip(&f.plane) {
                Some(rest) => left = rest,
                None => return,
            }
        }
    }
    // Takes from what is left of another piece's face all this one lies against.
    fn uncover(&self, face: &Face, left: &mut Vec<Vec<DVec3>>) {
        if !self.near(face) {
            return;
        }
        for b in &self.faces {
            if face.plane.n.dot(b.plane.n) > -1. + 1e-7
                || b.points
                    .iter()
                    .any(|p| face.plane.side(*p).abs() > EPS * 4.)
            {
                continue;
            }
            let mut next = vec![];
            for mut points in left.drain(..) {
                let mut kept = vec![];
                for f in &self.faces {
                    if f.plane.n.dot(b.plane.n) < 1. - 1e-7 {
                        let off = trim(&points, &f.plane.flip());
                        if off.len() >= 3 && area_vector(&off).length() > 1e-9 {
                            kept.push(off);
                        }
                        points = trim(&points, &f.plane);
                        if points.len() < 3 {
                            break;
                        }
                    }
                }
                next.append(&mut kept);
            }
            *left = next;
        }
    }
    // Whether a face's box meets this piece's.
    fn near(&self, face: &Face) -> bool {
        let (mut lo, mut hi) = (DVec3::INFINITY, DVec3::NEG_INFINITY);
        for p in &face.points {
            (lo, hi) = (lo.min(*p), hi.max(*p));
        }
        !(lo.cmpgt(self.hi + EPS).any() || hi.cmplt(self.lo - EPS).any())
    }
    // Whether two pieces share part of a face.
    fn joins(&self, other: &Self) -> bool {
        if self.lo.cmpgt(other.hi + EPS).any() || other.lo.cmpgt(self.hi + EPS).any() {
            return false;
        }
        self.faces.iter().any(|a| {
            other.faces.iter().any(|b| {
                if a.plane.n.dot(b.plane.n) > -1. + 1e-7
                    || b.points.iter().any(|p| a.plane.side(*p).abs() > EPS * 4.)
                {
                    return false;
                }
                let mut shared = a.points.clone();
                for f in &other.faces {
                    if f.plane.n.dot(b.plane.n) < 1. - 1e-7 {
                        shared = trim(&shared, &f.plane);
                        if shared.len() < 3 {
                            return false;
                        }
                    }
                }
                area_vector(&shared).length() > 1e-4
            })
        })
    }
}

fn subtract(solid: Vec<Piece>, cut: &[Piece]) -> Result<Vec<Piece>> {
    let mut left = solid;
    for c in cut {
        let mut next = Vec::with_capacity(left.len());
        for piece in left {
            piece.subtract(c, &mut next);
            if next.len() > MOST_PIECES {
                return Err(Error::runtime(
                    "the result is too complex for the simulator: over 6000 convex pieces",
                ));
            }
        }
        left = next;
    }
    Ok(left)
}
fn union(a: Vec<Piece>, b: Vec<Piece>) -> Result<Vec<Piece>> {
    let faces = |s: &[Piece]| s.iter().map(|p| p.faces.len()).sum::<usize>();
    // The simpler solid cuts the other, which leaves fewer pieces.
    let (keep, cut) = if faces(&a) <= faces(&b) {
        (a, b)
    } else {
        (b, a)
    };
    let mut out = subtract(cut, &keep)?;
    out.extend(keep);
    Ok(out)
}
fn intersect(a: &[Piece], b: &[Piece]) -> Vec<Piece> {
    a.iter()
        .flat_map(|p| b.iter().filter_map(|q| p.intersect(q)))
        .collect()
}
// The connected solids in a set of pieces. Solids that only share an edge or a
// corner are apart, as in Roblox.
fn split(pieces: Vec<Piece>) -> Vec<Vec<Piece>> {
    let mut group: Vec<usize> = (0..pieces.len()).collect();
    fn root(group: &mut [usize], mut i: usize) -> usize {
        while group[i] != i {
            group[i] = group[group[i]];
            i = group[i];
        }
        i
    }
    for i in 0..pieces.len() {
        for j in i + 1..pieces.len() {
            let (a, b) = (root(&mut group, i), root(&mut group, j));
            if a != b && pieces[i].joins(&pieces[j]) {
                group[a.max(b)] = a.min(b);
            }
        }
    }
    let mut out: Vec<(usize, Vec<Piece>)> = vec![];
    for (i, piece) in pieces.into_iter().enumerate() {
        let r = root(&mut group, i);
        match out.iter_mut().find(|(g, _)| *g == r) {
            Some((_, list)) => list.push(piece),
            None => out.push((r, vec![piece])),
        }
    }
    out.into_iter().map(|(_, list)| list).collect()
}

// The solid around each site: what lies nearer to it than to any other site. Cells of
// one group are kept together.
fn fragment(solid: &[Piece], groups: &[Vec<DVec3>]) -> Vec<Vec<Piece>> {
    let mut sites: Vec<(usize, DVec3)> = vec![];
    for (group, list) in groups.iter().enumerate() {
        for &site in list {
            // Two sites in one place split the space between them, as in Studio.
            let mut at = site;
            while sites.iter().any(|(_, s)| s.distance(at) < 1e-3) {
                at.y += 0.01;
            }
            sites.push((group, at));
        }
    }
    let mut out = vec![vec![]; groups.len()];
    for (i, &(group, site)) in sites.iter().enumerate() {
        let mut near: Vec<(f64, DVec3)> = sites
            .iter()
            .enumerate()
            .filter(|(j, _)| *j != i)
            .map(|(_, (_, s))| (s.distance(site), *s))
            .collect();
        near.sort_by(|a, b| a.0.total_cmp(&b.0));
        for piece in solid {
            let mut left = Some(piece.clone());
            for (distance, other) in &near {
                let Some(cell) = &left else { break };
                // Sites twice as far as the cell reaches cannot cut it.
                let reach = cell.points().map(|p| p.distance(site)).fold(0., f64::max);
                if *distance > reach * 2. {
                    break;
                }
                let n = (*other - site) / *distance;
                left = cell.clip(&Plane {
                    n,
                    d: n.dot((*other + site) / 2.),
                    paint: 0,
                    curve: 0,
                });
            }
            out[group].extend(left);
        }
    }
    out
}

// Which size and fidelity a built shape is for.
type ShapeKey = ([u32; 3], char);
struct Solid {
    pieces: Vec<Piece>,
    lo: DVec3,
    hi: DVec3,
    // What the hulls of a mesh's saved physics data span, which is not quite its Size.
    span: Option<(DVec3, DVec3)>,
    volume: f64,
    center: DVec3,
    // Whether the pieces overlap, as saved hulls and long sweeps do.
    overlap: bool,
    shapes: RefCell<HashMap<ShapeKey, SharedShape>>,
}
impl Solid {
    fn new(pieces: Vec<Piece>) -> Self {
        let mut lo = DVec3::INFINITY;
        let mut hi = DVec3::NEG_INFINITY;
        let (mut volume, mut moment) = (0., DVec3::ZERO);
        for p in &pieces {
            lo = lo.min(p.lo);
            hi = hi.max(p.hi);
            let (v, m) = p.measure();
            volume += v;
            moment += m;
        }
        Self {
            pieces,
            lo,
            hi,
            span: None,
            volume,
            center: moment / volume,
            overlap: false,
            shapes: RefCell::default(),
        }
    }
    // Pieces that may overlap. The volume and center come from lines through the
    // solid on a grid, each counting what any piece covers once.
    fn overlapping(pieces: Vec<Piece>) -> Self {
        const LINES: usize = 96;
        let mut solid = Self::new(pieces);
        let step = (solid.hi - solid.lo) / LINES as f64;
        let (mut length, mut moment) = (0., DVec3::ZERO);
        for i in 0..LINES * LINES {
            let (row, column) = ((i / LINES) as f64 + 0.5, (i % LINES) as f64 + 0.5);
            let (y, z) = (solid.lo.y + step.y * row, solid.lo.z + step.z * column);
            let mut spans: Vec<(f64, f64)> = solid
                .pieces
                .iter()
                .filter(|p| p.lo.y <= y && y <= p.hi.y && p.lo.z <= z && z <= p.hi.z)
                .filter_map(|p| p.span(y, z))
                .collect();
            spans.sort_by(|a, b| a.0.total_cmp(&b.0));
            let mut end = f64::NEG_INFINITY;
            for (from, to) in spans {
                let from = from.max(end);
                if to > from {
                    length += to - from;
                    moment += DVec3::new((from + to) / 2., y, z) * (to - from);
                    end = to;
                }
            }
        }
        if length > 0. {
            solid.volume = length * step.y * step.z;
            solid.center = moment / length;
        }
        solid.overlap = true;
        solid
    }
    // The collision shape at a size: P for the exact pieces, H for their hull and B
    // for their box, grown by `border`.
    fn shape(&self, size: V, fidelity: char, border: f32) -> Option<SharedShape> {
        let key = (size.to_array().map(f32::to_bits), fidelity);
        if border == 0.
            && let Some(s) = self.shapes.borrow().get(&key)
        {
            return Some(s.clone());
        }
        let own = (self.hi - self.lo).as_vec3();
        let scale = V::from_array((size.to_array()).into()) / V::from_array(own.to_array());
        let at = |p: &DVec3| V::from_array(p.as_vec3().to_array()) * scale;
        let hull = |points: Vec<V>| match border > 0. {
            true => SharedShape::round_convex_hull(&points, border),
            false => SharedShape::convex_hull(&points),
        };
        let corners = |p: &Piece| {
            let mut list: Vec<DVec3> = vec![];
            for q in p.points() {
                if !list.iter().any(|r| r.distance_squared(*q) < EPS * EPS) {
                    list.push(*q);
                }
            }
            list.iter().map(at).collect::<Vec<V>>()
        };
        let middle = (self.lo + self.hi).abs().max_element();
        let shape = match fidelity {
            'B' if border == 0. && middle < EPS => {
                let half = at(&self.hi);
                SharedShape::cuboid(half.x, half.y, half.z)
            }
            'B' => {
                let box_points = (0..8)
                    .map(|i| {
                        let pick =
                            |bit: usize, lo: f64, hi: f64| if i & bit == 0 { lo } else { hi };
                        at(&DVec3::new(
                            pick(1, self.lo.x, self.hi.x),
                            pick(2, self.lo.y, self.hi.y),
                            pick(4, self.lo.z, self.hi.z),
                        ))
                    })
                    .collect();
                hull(box_points)?
            }
            'H' => hull(self.pieces.iter().flat_map(corners).collect())?,
            _ => {
                let mut list: Vec<(Pose, SharedShape)> = self
                    .pieces
                    .iter()
                    .filter_map(|p| Some((Pose::IDENTITY, hull(corners(p))?)))
                    .collect();
                match list.len() {
                    0 => return None,
                    1 => list.remove(0).1,
                    _ => SharedShape::compound(list),
                }
            }
        };
        if border == 0. {
            let mut kept = self.shapes.borrow_mut();
            if kept.len() >= 8 {
                kept.clear();
            }
            kept.insert(key, shape.clone());
        }
        Some(shape)
    }
}

// A ball around the origin or a cylinder along X, and where it was put.
#[derive(Clone, Copy)]
struct Curve {
    ball: bool,
    at: DAffine3,
}
impl Curve {
    fn keep(self) -> u32 {
        CURVES.with_borrow_mut(|list| {
            list.push(self);
            list.len() as u32
        })
    }
    fn of(id: u32) -> Self {
        CURVES.with_borrow(|list| list[id as usize - 1])
    }
    fn moved(self, by: &DAffine3) -> Self {
        Self {
            at: *by * self.at,
            ..self
        }
    }
    // Which way the round side faces at a place on it.
    fn normal(&self, p: DVec3) -> DVec3 {
        let mut q = self.at.inverse().transform_point3(p);
        if !self.ball {
            q.x = 0.;
        }
        (self.at.matrix3.inverse().transpose() * q).normalize_or_zero()
    }
}

thread_local! {
    static CURVES: RefCell<Vec<Curve>> = const { RefCell::new(Vec::new()) };
    // Every solid this worker made. Parts name one by its number, so clones share it.
    static SOLIDS: RefCell<Vec<Rc<Solid>>> = const { RefCell::new(Vec::new()) };
}
fn find(id: usize) -> Option<Rc<Solid>> {
    SOLIDS.with_borrow(|list| list.get(id.checked_sub(1)?).cloned())
}
// The solid and fidelity of a shape kind such as "solid:12:P".
fn parse(kind: &str) -> Option<(Rc<Solid>, char)> {
    let (id, fidelity) = kind.strip_prefix("solid:")?.split_once(':')?;
    Some((find(id.parse().ok()?)?, fidelity.chars().next()?))
}
pub(crate) fn shape(kind: &str, size: V, border: f32) -> Option<SharedShape> {
    let (solid, fidelity) = parse(kind)?;
    solid.shape(size, fidelity, border)
}
// The volume of a solid part, which its mass comes from whatever shape it collides as.
pub(crate) fn volume(kind: &str, size: V) -> Option<f32> {
    let (solid, _) = parse(kind)?;
    let own = solid.hi - solid.lo;
    let scaled = DVec3::from_array(size.to_array().map(f64::from));
    Some((solid.volume * (scaled / own).element_product()) as f32)
}

// From left to right, as Studio lists them.
fn ordered(solids: Vec<Vec<Piece>>) -> Vec<Solid> {
    let mut list: Vec<Solid> = solids.into_iter().map(Solid::new).collect();
    list.sort_by(|a, b| {
        let axis = |i: usize| a.lo[i].total_cmp(&b.lo[i]);
        axis(0).then(axis(1)).then(axis(2))
    });
    list
}
fn keep(solid: Solid) -> usize {
    SOLIDS.with_borrow_mut(|list| {
        list.push(Rc::new(solid));
        list.len()
    })
}
// Keeps a solid and describes it to Luau, by its number and size.
fn store(lua: &Lua, solid: Solid) -> Result<Table> {
    let row = lua.create_table()?;
    row.set("size", Vector3((solid.hi - solid.lo).as_vec3()))?;
    row.set("solid", keep(solid))?;
    Ok(row)
}

pub fn bind(lua: &Lua, host: &Table) -> Result<()> {
    // A list of operands, each { cf, size, kind, solid }, read into pieces in the first
    // one's frame.
    // Pieces that overlap are merged, unless they only cut another solid.
    fn read(part: &Table, cuts: bool) -> Result<Vec<Piece>> {
        let cf: Ref<CFrame> = part.get("cf")?;
        let size: Ref<Vector3> = part.get("size")?;
        let at = DAffine3::from_mat4(cf.0.as_dmat4());
        let size = size.0.as_dvec3();
        if !at.is_finite() || !size.is_finite() {
            return Err(Error::runtime("nonfinite geometry"));
        }
        // The part's color, and whether it covers those of what the part was made of.
        let paint = part.get::<Option<u32>>("paint")?.unwrap_or(0);
        let over = part.get::<Option<bool>>("over")?.unwrap_or(false);
        let mut moved: HashMap<u32, u32> = HashMap::new();
        if let Some(solid) = part.get::<Option<usize>>("solid")?.and_then(find) {
            let at = at * DAffine3::from_scale(size / (solid.hi - solid.lo));
            let pieces: Vec<Piece> = solid
                .pieces
                .iter()
                .map(|p| {
                    let faces = p
                        .faces
                        .iter()
                        .map(|f| {
                            let points: Vec<DVec3> =
                                f.points.iter().map(|&p| at.transform_point3(p)).collect();
                            let n = area_vector(&points).normalize();
                            let paint = match f.plane.paint {
                                0 => paint,
                                _ if over => paint,
                                own => own,
                            };
                            let curve = match f.plane.curve {
                                0 => 0,
                                old => *moved
                                    .entry(old)
                                    .or_insert_with(|| Curve::of(old).moved(&at).keep()),
                            };
                            Face {
                                plane: Plane {
                                    n,
                                    d: n.dot(points[0]),
                                    paint,
                                    curve,
                                },
                                points,
                            }
                        })
                        .collect();
                    Piece::new(faces)
                })
                .collect();
            if !solid.overlap || cuts {
                return Ok(pieces);
            }
            return pieces
                .into_iter()
                .try_fold(vec![], |all, piece| union(all, vec![piece]));
        }
        let kind: String = part.get("kind")?;
        let mut piece = Piece::primitive(&kind, size, &at);
        for f in &mut piece.faces {
            f.plane.paint = paint;
        }
        Ok(vec![piece])
    }
    // Runs an operation. An Intersect keeps what the first operand shares with any of the
    // others, and a Meet what all of them share. Each result is { solid, size, offset }, the box's center in
    // the first operand's frame; with `center` the solid is moved onto that center.
    host.set(
        "solidModel",
        lua.create_function(
            |lua, (op, parts, apart, center): (String, Vec<Table>, bool, bool)| {
                let cuts = op == "Subtract";
                let mut list = parts
                    .iter()
                    .enumerate()
                    .map(|(i, part)| read(part, cuts && i > 0));
                let mut left = list.next().ok_or_else(|| Error::runtime("no geometry"))??;
                if op == "Intersect" {
                    let any = list
                        .by_ref()
                        .try_fold(vec![], |any, other| union(any, other?))?;
                    left = intersect(&left, &any);
                }
                for other in list {
                    let other = other?;
                    left = match op.as_str() {
                        "Union" => union(left, other)?,
                        "Subtract" => subtract(left, &other)?,
                        _ => intersect(&left, &other),
                    };
                }
                let solids = match (left.is_empty(), apart) {
                    (true, _) => vec![],
                    (_, true) => split(left),
                    _ => vec![left],
                };
                let out = lua.create_table()?;
                for mut solid in ordered(solids) {
                    let middle = (solid.lo + solid.hi) / 2.;
                    if center {
                        let by = DAffine3::from_translation(-middle);
                        let mut moved: HashMap<u32, u32> = HashMap::new();
                        for f in solid.pieces.iter_mut().flat_map(|p| &mut p.faces) {
                            f.points.iter_mut().for_each(|p| *p -= middle);
                            f.plane.d -= f.plane.n.dot(middle);
                            if f.plane.curve != 0 {
                                let old = f.plane.curve;
                                f.plane.curve = *moved
                                    .entry(old)
                                    .or_insert_with(|| Curve::of(old).moved(&by).keep());
                            }
                        }
                        for p in &mut solid.pieces {
                            p.lo -= middle;
                            p.hi -= middle;
                        }
                        solid = Solid::new(solid.pieces);
                    }
                    let row = store(lua, solid)?;
                    row.set("offset", Vector3(middle.as_vec3()))?;
                    out.push(row)?;
                }
                Ok(out)
            },
        )?,
    )?;
    // Breaks one operand up around groups of sites in its frame. Each result also
    // names its group.
    host.set(
        "solidFragment",
        lua.create_function(
            |lua, (part, groups, apart): (Table, Vec<Vec<Ref<Vector3>>>, bool)| {
                let groups: Vec<Vec<DVec3>> = groups
                    .iter()
                    .map(|list| list.iter().map(|v| v.0.as_dvec3()).collect())
                    .collect();
                let out = lua.create_table()?;
                for (i, pieces) in fragment(&read(&part, false)?, &groups)
                    .into_iter()
                    .enumerate()
                {
                    if pieces.is_empty() {
                        continue;
                    }
                    let solids = if apart { split(pieces) } else { vec![pieces] };
                    for solid in ordered(solids) {
                        let row = store(lua, solid)?;
                        row.set("index", i + 1)?;
                        out.push(row)?;
                    }
                }
                Ok(out)
            },
        )?,
    )?;
    // The shape a part keeps in its saved physics data, by its solid number, or nil
    // when the data is of a kind not known. Its box is `size` around the hulls' middle,
    // and `volume` and `center` are the ones saved beside it, if any.
    host.set(
        "solidSaved",
        lua.create_function(
            |_, (data, size, volume, center): (mlua::LuaString, Ref<Vector3>, f64, Ref<Vector3>)| {
                let data = data.as_bytes();
                let half = size.0.as_dvec3() / 2.;
                if !half.is_finite() || half.min_element() <= 0. {
                    return Ok(None);
                }
                let mut span = None;
                let pieces: Vec<Piece> = match crate::hulls::fidelity(&data) {
                    None => return Ok(None),
                    Some("Box") => {
                        vec![Piece::primitive("Block", half * 2., &DAffine3::IDENTITY)]
                    }
                    Some(_) => match crate::hulls::decode(&data) {
                        Some(hulls) => {
                            let points = || hulls.iter().flatten().copied();
                            span = points().reduce(DVec3::min).zip(points().reduce(DVec3::max));
                            hulls.iter().filter_map(|h| Piece::saved(h)).collect()
                        }
                        None => return Ok(None),
                    },
                };
                if pieces.is_empty() {
                    return Ok(None);
                }
                let mut solid = match pieces.len() {
                    1 => Solid::new(pieces),
                    _ => Solid::overlapping(pieces),
                };
                let middle = (solid.lo + solid.hi) / 2.;
                solid.span = span;
                (solid.lo, solid.hi) = (middle - half, middle + half);
                if volume > 0. {
                    (solid.volume, solid.center) = (volume, center.0.as_dvec3());
                }
                Ok(Some(keep(solid)))
            },
        )?,
    )?;
    host.set(
        "savedFidelity",
        lua.create_function(|_, data: mlua::LuaString| {
            Ok(crate::hulls::fidelity(&data.as_bytes()))
        })?,
    )?;
    // Sweeps one operand through CFrames: the convex hull of the operand at each two
    // neighbors, together. The result is centered, with `offset` its place in the world.
    host.set(
        "solidSweep",
        lua.create_function(|lua, (part, path): (Table, Vec<Ref<CFrame>>)| {
            let pieces = read(&part, true)?;
            let corners: Vec<DVec3> = pieces.iter().flat_map(|p| p.points().copied()).collect();
            let places: Vec<Vec<DVec3>> = path
                .iter()
                .map(|cf| {
                    let at = DAffine3::from_mat4(cf.0.as_dmat4());
                    corners.iter().map(|p| at.transform_point3(*p)).collect()
                })
                .collect();
            if !places.iter().flatten().all(|p| p.is_finite()) {
                return Err(Error::runtime("nonfinite geometry"));
            }
            let (mut lo, mut hi) = (DVec3::INFINITY, DVec3::NEG_INFINITY);
            for p in places.iter().flatten() {
                (lo, hi) = (lo.min(*p), hi.max(*p));
            }
            let middle = (lo + hi) / 2.;
            let hull = |list: &[&Vec<DVec3>]| {
                let points: Vec<DVec3> = list
                    .iter()
                    .copied()
                    .flatten()
                    .map(|p| *p - middle)
                    .collect();
                Piece::hull(&points)
            };
            let hulls: Vec<Piece> = match places.as_slice() {
                [one] => hull(&[one]).into_iter().collect(),
                _ => places
                    .windows(2)
                    .filter_map(|w| hull(&[&w[0], &w[1]]))
                    .collect(),
            };
            if hulls.is_empty() {
                return Ok(None);
            }
            // Simple sweeps merge exactly; round or long ones keep their hulls.
            let simple = hulls.iter().map(|p| p.faces.len()).sum::<usize>() <= 240;
            let merged = simple
                .then(|| {
                    hulls
                        .iter()
                        .try_fold(vec![], |all, p| union(all, vec![p.clone()]))
                        .ok()
                })
                .flatten()
                .filter(|list| list.len() <= 400);
            let solid = match merged {
                Some(list) => Solid::new(list),
                None => Solid::overlapping(hulls),
            };
            let row = store(lua, solid)?;
            row.set("offset", Vector3(middle.as_vec3()))?;
            Ok(Some(row))
        })?,
    )?;
    // The triangles of a solid's outside, by color: a list of { paint, corners }, the
    // corners as 18 numbers for each triangle, its three places and then its normals.
    host.set(
        "solidSurface",
        lua.create_function(|lua, id: usize| {
            let s = find(id).ok_or_else(|| Error::runtime("unknown solid"))?;
            let mut groups: Vec<(u32, Vec<u8>)> = vec![];
            for (i, piece) in s.pieces.iter().enumerate() {
                for f in &piece.faces {
                    let mut left = vec![f.points.clone()];
                    if !s.overlap {
                        for (j, other) in s.pieces.iter().enumerate() {
                            if i != j && !left.is_empty() {
                                other.uncover(f, &mut left);
                            }
                        }
                    }
                    if left.is_empty() {
                        continue;
                    }
                    let at = match groups.iter().position(|g| g.0 == f.plane.paint) {
                        Some(at) => at,
                        None => {
                            groups.push((f.plane.paint, vec![]));
                            groups.len() - 1
                        }
                    };
                    let curve = (f.plane.curve != 0).then(|| Curve::of(f.plane.curve));
                    let faces = |p: DVec3| {
                        let n = curve.map_or(f.plane.n, |c| c.normal(p));
                        if n.dot(f.plane.n) < 0. { -n } else { n }
                    };
                    for p in &left {
                        for w in p.windows(2).skip(1) {
                            let t = [p[0], w[0], w[1]];
                            for v in t.into_iter().chain(t.map(faces)) {
                                let v = v.as_vec3().to_array();
                                groups[at].1.extend(v.iter().flat_map(|n| n.to_le_bytes()));
                            }
                        }
                    }
                }
            }
            let out = lua.create_table()?;
            for (paint, data) in groups {
                let row = lua.create_table()?;
                row.set("paint", paint)?;
                row.set("corners", lua.create_buffer(data)?)?;
                out.push(row)?;
            }
            Ok(out)
        })?,
    )?;
    // A solid's size, volume, box center and center of mass as it was made, and what the
    // hulls it was saved with span, if it was.
    host.set(
        "solidInfo",
        lua.create_function(|_, id: usize| {
            let s = find(id).ok_or_else(|| Error::runtime("unknown solid"))?;
            Ok((
                Vector3((s.hi - s.lo).as_vec3()),
                s.volume,
                Vector3(((s.lo + s.hi) / 2.).as_vec3()),
                Vector3(s.center.as_vec3()),
                s.span.map(|(lo, _)| Vector3(lo.as_vec3())),
                s.span.map(|(_, hi)| Vector3(hi.as_vec3())),
            ))
        })?,
    )
}
