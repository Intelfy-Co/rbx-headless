// Rotation and vector math as Roblox computes it, to the last bit wherever that could be
// worked out. Each formula was fitted to values Studio gave in full precision: the order
// of the additions, which of them round once together with a multiplication (`mul_add`),
// and the points where Roblox changes method.
use crate::trig;
use glam::{Mat4, Vec3};
use lune_roblox::datatypes::types::{CFrame, Vector2, Vector3};
use mlua::{Lua, Result, Table, UserDataRef, Variadic};

type Rows = [[f32; 3]; 3];

fn rows(m: &Mat4) -> Rows {
    [0, 1, 2].map(|i| [m.x_axis[i], m.y_axis[i], m.z_axis[i]])
}
fn frame(r: Rows, at: Vec3) -> CFrame {
    let column = |i: usize| Vec3::new(r[0][i], r[1][i], r[2][i]).extend(0.0);
    CFrame(Mat4::from_cols(
        column(0),
        column(1),
        column(2),
        at.extend(1.0),
    ))
}
fn columns(x: Vec3, y: Vec3, z: Vec3, at: Vec3) -> CFrame {
    CFrame(Mat4::from_cols(
        x.extend(0.0),
        y.extend(0.0),
        z.extend(0.0),
        at.extend(1.0),
    ))
}
fn position(m: &Mat4) -> Vec3 {
    m.w_axis.truncate()
}
fn dot(a: Vec3, b: Vec3) -> f32 {
    a.x * b.x + a.y * b.y + a.z * b.z
}
fn cross(a: Vec3, b: Vec3) -> Vec3 {
    Vec3::new(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x,
    )
}
// Roblox runs with numbers too small for the normal format counted as zero.
fn flush(n: f32) -> f32 {
    if n.abs() < f32::MIN_POSITIVE { 0.0 } else { n }
}
fn unit(v: Vec3) -> Vec3 {
    v * (1.0 / flush(dot(v, v)).sqrt())
}

// Two products with one rounding each and a plain one before them.
fn fused(a: [f32; 3], b: [f32; 3]) -> f32 {
    a[2].mul_add(b[2], a[1].mul_add(b[1], a[0] * b[0]))
}
fn column(m: &Rows, i: usize) -> [f32; 3] {
    [m[0][i], m[1][i], m[2][i]]
}
fn transpose(m: &Rows) -> Rows {
    [column(m, 0), column(m, 1), column(m, 2)]
}
fn turned(m: &Rows, v: Vec3) -> Vec3 {
    Vec3::from_array([0, 1, 2].map(|i| fused(m[i], v.to_array())))
}

pub fn multiply(a: &Mat4, b: &Mat4) -> CFrame {
    let (p, q) = (rows(a), rows(b));
    let turn = p.map(|row| [0, 1, 2].map(|i| fused(row, column(&q, i))));
    frame(turn, turned(&p, position(b)) + position(a))
}
pub fn point(a: &Mat4, v: Vec3) -> Vec3 {
    direction(a, v) + position(a)
}
fn direction(a: &Mat4, v: Vec3) -> Vec3 {
    a.x_axis.truncate() * v.x + a.y_axis.truncate() * v.y + a.z_axis.truncate() * v.z
}
// The rotation is taken to be one, so its transpose undoes it.
fn inverse(a: &Mat4) -> CFrame {
    let back = transpose(&rows(a));
    frame(back, -turned(&back, position(a)))
}

// Which of some boxes, each a place and a size, covers the most ground: the first of equals.
pub fn widest(boxes: &[(Mat4, Vec3)]) -> Option<CFrame> {
    let (mut most, mut widest) = (0.0, None);
    for (cf, size) in boxes {
        let [x, y, z] = [cf.x_axis, cf.y_axis, cf.z_axis].map(|a| a.truncate());
        let half = (x * size.x).abs() + (y * size.y).abs() + (z * size.z).abs();
        let ground = f64::from(half.x) * f64::from(half.z);
        if ground > most {
            (most, widest) = (ground, Some(CFrame(*cf)));
        }
    }
    widest
}
// The corners of the box around them all that is turned so.
pub fn spread(turn: &Mat4, boxes: &[(Mat4, Vec3)]) -> Option<(Vec3, Vec3)> {
    let back = inverse(turn).0;
    let mut corners = None;
    for (cf, size) in boxes {
        let cf = multiply(&back, cf).0;
        let [x, y, z] = [cf.x_axis, cf.y_axis, cf.z_axis].map(|a| a.truncate().abs());
        let r = (x * size.x + y * size.y + z * size.z) / 2.0;
        let (a, b) = (position(&cf) - r, position(&cf) + r);
        corners = Some(corners.map_or((a, b), |(lo, hi): (Vec3, Vec3)| (lo.min(a), hi.max(b))));
    }
    corners
}

// Plain products, for building a turn out of its three angles. The zeros of a turn about
// one axis take no part, which shows in the sign of a zero result.
type Sparse = [[Option<f32>; 3]; 3];
fn about(axis: usize, angle: f32) -> Sparse {
    let (s, c) = (trig::sin(angle), trig::cos(angle));
    let (one, none) = (Some(1.0), None);
    match axis {
        0 => [
            [one, none, none],
            [none, Some(c), Some(-s)],
            [none, Some(s), Some(c)],
        ],
        1 => [
            [Some(c), none, Some(s)],
            [none, one, none],
            [Some(-s), none, Some(c)],
        ],
        _ => [
            [Some(c), Some(-s), none],
            [Some(s), Some(c), none],
            [none, none, one],
        ],
    }
}
fn times(a: &Sparse, b: &Sparse) -> Sparse {
    a.map(|row| {
        [0, 1, 2].map(|i| {
            (0..3)
                .filter_map(|n| Some(row[n]? * b[n][i]?))
                .reduce(|sum, n| sum + n)
        })
    })
}
fn axes(order: &str) -> Result<[usize; 3]> {
    Ok(match order {
        "XYZ" => [0, 1, 2],
        "XZY" => [0, 2, 1],
        "YZX" => [1, 2, 0],
        "YXZ" => [1, 0, 2],
        "ZXY" => [2, 0, 1],
        "ZYX" => [2, 1, 0],
        _ => {
            return Err(mlua::Error::runtime(format!(
                "Unknown rotation order {order}"
            )));
        }
    })
}
fn from_angles(angles: [f32; 3], order: &str) -> Result<CFrame> {
    let [i, j, k] = axes(order)?;
    let first = times(&about(i, angles[i]), &about(j, angles[j]));
    let turn = times(&first, &about(k, angles[k]));
    Ok(frame(
        turn.map(|row| row.map(|n| n.unwrap_or(0.0))),
        Vec3::ZERO,
    ))
}
fn to_angles(m: &Mat4, order: &str) -> Result<(f32, f32, f32)> {
    let r = rows(m);
    let [i, j, k] = axes(order)?;
    let sign = if (j + 3 - i) % 3 == 1 { 1.0 } else { -1.0 };
    let middle = sign * r[i][k];
    let mut angles = [0.0f32; 3];
    // This close to a pole the first and last turns share an axis, and the last is 0.
    if middle.abs() > 0.999_999_55 {
        angles[j] = std::f32::consts::FRAC_PI_2.copysign(middle);
        let side = 1f32.copysign(middle);
        angles[i] = if order == "ZYX" {
            trig::atan2(-r[0][1], r[0][2] * side)
        } else {
            trig::atan2(r[j][i] * side, r[j][j])
        };
    } else {
        angles[j] = trig::asin(middle);
        angles[i] = trig::atan2(-sign * r[j][k], r[k][k]);
        angles[k] = trig::atan2(-sign * r[i][j], r[i][i]);
    }
    Ok((angles[0], angles[1], angles[2]))
}

#[derive(Clone, Copy)]
struct Quat([f32; 4]);
impl Quat {
    fn dot(self, o: Quat) -> f32 {
        let ([x, y, z, w], [p, q, r, s]) = (self.0, o.0);
        (x * p + y * q) + (z * r + w * s)
    }
    fn unit(self) -> Quat {
        let scale = 1.0 / flush(self.dot(self)).sqrt();
        Quat(self.0.map(|n| n * scale))
    }
    fn of(m: &Rows) -> Quat {
        let [a, b, c] = [m[0][0], m[1][1], m[2][2]];
        let trace = a + b + c;
        let (biggest, size) = if trace > 0.0 {
            (3, trace + 1.0)
        } else if a > b && a > c {
            (0, (a - b) + (1.0 - c))
        } else if b > c {
            (1, ((b - a) + 1.0) - c)
        } else {
            (2, ((c - a) + 1.0) - b)
        };
        let (root, sum, less) = (
            size.sqrt(),
            |i: usize, j: usize| m[i][j] + m[j][i],
            |i: usize, j: usize| m[i][j] - m[j][i],
        );
        let (half, by) = (0.5 * root, 0.5 / root);
        Quat(match biggest {
            3 => [less(2, 1) * by, less(0, 2) * by, less(1, 0) * by, half],
            0 => [half, sum(1, 0) * by, sum(0, 2) * by, less(2, 1) * by],
            1 => [sum(1, 0) * by, half, sum(2, 1) * by, less(0, 2) * by],
            _ => [sum(0, 2) * by, sum(2, 1) * by, half, less(1, 0) * by],
        })
    }
    fn rows(self) -> Rows {
        let [x, y, z, w] = self.unit().0;
        let (x2, y2, z2) = (x + x, y + y, z + z);
        let (xx, xy, xz) = (x * x2, x * y2, x * z2);
        let (yy, yz, zz) = (y * y2, y * z2, z * z2);
        let (wx, wy, wz) = (w * x2, w * y2, w * z2);
        [
            [1.0 - (yy + zz), xy - wz, xz + wy],
            [xy + wz, 1.0 - (xx + zz), yz - wx],
            [xz - wy, yz + wx, 1.0 - (xx + yy)],
        ]
    }
    fn blend(self, other: Quat, t: f32) -> Quat {
        let mut near = self.dot(other);
        let sign = if near < 0.0 { -1.0 } else { 1.0 };
        near = near.abs();
        // Turns this close together are blended straight.
        let (from, to, straight) = if near > 0.999_815 {
            (1.0 - t, t, true)
        } else {
            let angle = trig::acos(near.min(1.0));
            let scale = 1.0 / (1.0 - near * near).sqrt();
            (
                trig::sin((1.0 - t) * angle) * scale,
                trig::sin(t * angle) * scale,
                false,
            )
        };
        let to = to * sign;
        let mixed = Quat([0, 1, 2, 3].map(|i| self.0[i] * from + other.0[i] * to));
        if straight { mixed.unit() } else { mixed }
    }
}

fn mix(a: Vec3, b: Vec3, t: f32) -> Vec3 {
    a + (b - a) * t
}
fn lerp(a: &Mat4, b: &Mat4, t: f32) -> CFrame {
    if t == 0.0 || t == 1.0 {
        return CFrame(if t == 0.0 { *a } else { *b });
    }
    let turn = Quat::of(&rows(a)).blend(Quat::of(&rows(b)), t);
    frame(turn.rows(), mix(position(a), position(b), t))
}
fn look(at: Vec3, along: Vec3, up: Vec3) -> CFrame {
    let ahead = unit(along);
    let up = unit(up);
    let mut side = cross(ahead, up);
    // With nothing between the two to stand on, the X axis is up, or else the Y axis.
    if dot(side, side).sqrt() < 5e-7 {
        side = cross(ahead, Vec3::X);
        if dot(side, side).sqrt() < 5e-7 {
            side = cross(ahead, Vec3::Y);
        }
    }
    let side = unit(side);
    columns(side, cross(side, ahead), -ahead, at)
}
// CFrame.new(at, target) keeps an older way to find its axes.
fn facing(at: Vec3, target: Vec3) -> CFrame {
    let back = -unit(target - at);
    let mut up = Vec3::Y;
    let mut along = dot(back, up);
    if along.abs() > 0.99 {
        up = Vec3::X;
        along = dot(back, up);
    }
    let up = unit(up - back * along);
    let side = -unit(cross(back, up));
    columns(side, cross(back, side), back, at)
}
fn between(a: Vec3, b: Vec3) -> CFrame {
    let size = flush(flush(dot(a, a)) * flush(dot(b, b))).sqrt();
    let real = size + dot(a, b);
    let turn = if real < 1e-5 * size {
        // Opposite ways: half a turn about something square to them.
        let axis = unit(if a.x.abs() <= a.y.abs() {
            Vec3::new(0.0, -a.z, a.y)
        } else {
            Vec3::new(-a.z, 0.0, a.x)
        });
        Quat([axis.x, axis.y, axis.z, 0.0])
    } else {
        let axis = cross(a, b);
        Quat([axis.x, axis.y, axis.z, real])
    };
    frame(turn.unit().rows(), Vec3::ZERO)
}
fn orthonormalize(m: &Mat4) -> CFrame {
    let x = unit(m.x_axis.truncate());
    let y = m.y_axis.truncate();
    let y = unit(y - x * dot(x, y));
    let z = m.z_axis.truncate();
    let z = unit(z - (x * dot(x, z) + y * dot(y, z)));
    columns(x, y, z, position(m))
}
fn from_matrix(at: Vec3, x: Vec3, y: Vec3) -> CFrame {
    let z = cross(x, y);
    let size = dot(z, z).sqrt();
    columns(x, y, if size > 1e-6 { z * (1.0 / size) } else { z }, at)
}
fn axis_angle(m: &Mat4) -> (Vec3, f32) {
    let r = rows(m);
    let cos = (r[0][0] + r[1][1] + r[2][2] - 1.0) * 0.5;
    let angle = libm::acos(f64::from(cos.clamp(-1.0, 1.0))) as f32;
    // A turn of nothing, or of no number, is about X.
    if angle.is_nan() || angle <= 0.0 {
        return (Vec3::X, angle);
    }
    let odd = Vec3::new(r[2][1] - r[1][2], r[0][2] - r[2][0], r[1][0] - r[0][1]);
    if angle < std::f32::consts::PI {
        let size = flush(dot(odd, odd));
        return (if size > 0.0 { unit(odd) } else { odd }, angle);
    }
    // At half a turn the axis shows in the diagonal instead.
    let i = if r[0][0] >= r[1][1] {
        if r[0][0] >= r[2][2] { 0 } else { 2 }
    } else if r[1][1] >= r[2][2] {
        1
    } else {
        2
    };
    let (j, k) = ((i + 1) % 3, (i + 2) % 3);
    let (first, second) = (j.min(k), j.max(k));
    let mut axis = Vec3::ZERO;
    axis[i] = 0.5 * (r[i][i] - r[first][first] - r[second][second] + 1.0).sqrt();
    let by = 0.5 / axis[i];
    axis[first] = by * r[i.min(first)][i.max(first)];
    axis[second] = by * r[i.min(second)][i.max(second)];
    (axis, angle)
}
fn angle_between(a: &Mat4, b: &Mat4) -> f64 {
    let (p, q) = (rows(a), rows(b));
    let mut sum = 0.0f64;
    for i in 0..3 {
        for j in 0..3 {
            sum += f64::from(p[j][i]) * f64::from(q[j][i]);
        }
    }
    ((sum - 1.0) / 2.0).clamp(-1.0, 1.0).acos()
}
// How Roblox compares two numbers: the allowed difference grows with the first one.
fn near(a: f32, b: f32, eps: f64) -> bool {
    a == b || (f64::from(a) - f64::from(b)).abs() <= eps * (f64::from(a.abs()) + 1.0)
}
fn close(a: Vec3, b: Vec3, eps: f64) -> bool {
    near(a.x, b.x, eps) && near(a.y, b.y, eps) && near(a.z, b.z, eps)
}
// Turns are compared by what is left of one after undoing the other.
fn fuzzy(a: &Mat4, b: &Mat4, eps: f64) -> bool {
    let (p, q) = (rows(a), rows(b));
    let mut off = 0.0f64;
    for i in 0..3 {
        for j in 0..3 {
            let sum: f64 = (0..3)
                .map(|n| f64::from(p[n][i]) * f64::from(q[n][j]))
                .sum();
            off += (sum - if i == j { 1.0 } else { 0.0 }).powi(2);
        }
    }
    close(position(a), position(b), eps) && off <= 2.0 * eps * eps
}
// The point of a ray nearest to another, and how far that is, both in 64 bits.
fn nearest(from: Vec3, along: Vec3, to: Vec3) -> (Vec3, f64) {
    let (o, d, p) = (from.as_dvec3(), along.as_dvec3(), to.as_dvec3());
    let square = d.x * d.x + d.y * d.y + d.z * d.z;
    let mut spot = o;
    // Without a direction the ray is its origin.
    if square.is_nan() || square > 1e-5 * (1.0 + square) {
        let size = square.sqrt();
        let u = glam::DVec3::new(d.x / size, d.y / size, d.z / size);
        let v = p - o;
        spot += u * (v.x * u.x + v.y * u.y + v.z * u.z).max(0.0);
    }
    let v = p - spot;
    (spot.as_vec3(), (v.x * v.x + v.y * v.y + v.z * v.z).sqrt())
}

// How an object keeps a CFrame it is given: `None` when it ignores it.
fn stored(rule: &str, m: &Mat4) -> Option<CFrame> {
    let same = Some(CFrame(*m));
    let turn = [m.x_axis, m.y_axis, m.z_axis].map(|axis| axis.truncate());
    let [x, y, z] = turn;
    let at = position(m);
    let plain = |at| columns(Vec3::X, Vec3::Y, Vec3::Z, at);
    // Whether the axes are of length one and square to each other.
    let square = |eps: f32| {
        turn.iter()
            .all(|axis| (dot(*axis, *axis) - 1.0).abs() <= eps)
            && [(x, y), (y, z), (z, x)]
                .iter()
                .all(|(a, b)| dot(*a, *b).abs() <= eps)
    };
    match rule {
        // A part with no place in the world is put far below it.
        "part" if !m.is_finite() => Some(plain(Vec3::new(0.0, -1e6, 0.0))),
        "part" if square(1e-5) => same,
        "part" => {
            let clean = orthonormalize(m);
            Some(if clean.0.is_finite() {
                clean
            } else {
                plain(at)
            })
        }
        "joint" if !m.is_finite() => Some(plain(Vec3::ZERO)),
        "joint" if square(5e-7) => same,
        "pose" if !m.is_finite() => None,
        "pose" if square(1e-5) => same,
        "joint" | "pose" => Some(orthonormalize(m)),
        // Attachments keep two axes, and the third follows from them.
        "axes" => {
            let first = unit(x);
            let second = unit(y - first * dot(first, y));
            if turn.iter().all(|axis| axis.is_finite())
                && !(first.is_finite() && second.is_finite())
            {
                return Some(plain(at));
            }
            Some(columns(first, second, cross(first, second), at))
        }
        "quaternion" => Some(frame(Quat::of(&rows(m)).rows(), at)),
        // The axis of the turn times its angle.
        "spin" => {
            let (axis, angle) = axis_angle(m);
            Some(if angle == 0.0 || axis == Vec3::ZERO {
                plain(at)
            } else {
                let mut turn = Mat4::from_axis_angle(axis, angle);
                turn.w_axis = at.extend(1.0);
                CFrame(turn)
            })
        }
        "grip" if square(1e-5) => same,
        "grip" => Some(orthonormalize(m)),
        "camera" if !m.is_finite() || turn.iter().any(|v| v.abs().max_element() > 1.2) => None,
        _ => same,
    }
}

type Frame = UserDataRef<CFrame>;
type V3 = UserDataRef<Vector3>;
type V2 = UserDataRef<Vector2>;

// Puts the functions into `host.math`, one table for each type's methods and one for the
// constructors of CFrame.
// A rotation as Roblox sends it between server and client. One whose X and Y axes each
// lie exactly along a world axis is sent as those two. Any other is a quaternion without
// its largest part, the rest rounded to 14 bits and a sign.
fn sent(m: &Rows) -> Rows {
    let along = |i: usize| {
        let axis = column(m, i);
        let at = axis.iter().position(|n| n.abs() == 1.0)?;
        let mut unit = [0.0; 3];
        unit[at] = axis[at];
        Some(Vec3::from_array(unit))
    };
    if let (Some(x), Some(y)) = (along(0), along(1)) {
        let z = cross(x, y);
        return [0, 1, 2].map(|i| [x[i], y[i], z[i]]);
    }
    let mut q = [0.0f32; 4];
    let trace = m[0][0] + m[1][1] + m[2][2];
    if trace > 0.0 {
        let root = (trace + 1.0).sqrt();
        let part = 0.5 / root;
        q = [
            (m[2][1] - m[1][2]) * part,
            (m[0][2] - m[2][0]) * part,
            (m[1][0] - m[0][1]) * part,
            root * 0.5,
        ];
    } else {
        let i = if m[0][0] > m[1][1] && m[0][0] > m[2][2] {
            0
        } else if m[1][1] > m[2][2] {
            1
        } else {
            2
        };
        let (j, k) = ((i + 1) % 3, (i + 2) % 3);
        let root = (m[i][i] - m[j][j] - m[k][k] + 1.0).max(0.0).sqrt();
        let part = 0.5 / root;
        q[i] = root * 0.5;
        q[j] = (m[j][i] + m[i][j]) * part;
        q[k] = (m[k][i] + m[i][k]) * part;
        q[3] = (m[k][j] - m[j][k]) * part;
    }
    let length = q.iter().map(|n| n * n).sum::<f32>().sqrt();
    let mut large = 0;
    for i in 1..4 {
        if q[i].abs() > q[large].abs() {
            large = i;
        }
    }
    let flip = if q[large] < 0.0 { -1.0 } else { 1.0 };
    const STEPS: f64 = 16383.0;
    let mut rest = 0.0f32;
    for (i, n) in q.iter_mut().enumerate() {
        if i != large {
            let part = f64::from(*n / length * flip) * std::f64::consts::SQRT_2;
            let whole = (part.abs() * STEPS + 0.5).floor().min(STEPS);
            *n = (whole.copysign(part) / STEPS) as f32 * std::f32::consts::FRAC_1_SQRT_2;
            rest += *n * *n;
        }
    }
    q[large] = (1.0 - rest).max(0.0).sqrt();
    let part = 1.0 / ((q[0] * q[0] + q[1] * q[1]) + (q[2] * q[2] + q[3] * q[3])).sqrt();
    let [x, y, z, w] = q.map(|n| n * part);
    [
        [
            1.0 - 2.0 * (y * y + z * z),
            2.0 * (x * y - w * z),
            2.0 * (x * z + w * y),
        ],
        [
            2.0 * (x * y + w * z),
            1.0 - 2.0 * (x * x + z * z),
            2.0 * (y * z - w * x),
        ],
        [
            2.0 * (x * z - w * y),
            2.0 * (y * z + w * x),
            1.0 - 2.0 * (x * x + y * y),
        ],
    ]
}
// The same for a CFrame as the instance model holds it.
pub fn sent_dom(c: &rbx_types::CFrame) -> rbx_types::CFrame {
    let list = |v: &rbx_types::Vector3| [v.x, v.y, v.z];
    let o = &c.orientation;
    let [x, y, z] = sent(&[list(&o.x), list(&o.y), list(&o.z)])
        .map(|row| rbx_types::Vector3::new(row[0], row[1], row[2]));
    rbx_types::CFrame::new(c.position, rbx_types::Matrix3::new(x, y, z))
}

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    host.set(
        "sentFrame",
        lua.create_function(|_, this: Frame| Ok(frame(sent(&rows(&this.0)), position(&this.0))))?,
    )?;
    let cf = lua.create_table()?;
    macro_rules! each {
        ($name:literal, $arg:ty, $run:expr) => {
            cf.set(
                $name,
                lua.create_function(|_, (this, rest): (Frame, Variadic<$arg>)| {
                    Ok(rest
                        .iter()
                        .map(|other| $run(&this.0, other.0))
                        .collect::<Variadic<_>>())
                })?,
            )?;
        };
    }
    each!("ToWorldSpace", Frame, |a: &Mat4, b: Mat4| multiply(a, &b));
    each!("ToObjectSpace", Frame, |a: &Mat4, b: Mat4| multiply(
        &inverse(a).0,
        &b
    ));
    each!("PointToWorldSpace", V3, |a: &Mat4, v| Vector3(point(a, v)));
    each!("PointToObjectSpace", V3, |a: &Mat4, v: Vec3| Vector3(
        turned(&transpose(&rows(a)), v - position(a))
    ));
    each!("VectorToWorldSpace", V3, |a: &Mat4, v| Vector3(direction(
        a, v
    )));
    each!("VectorToObjectSpace", V3, |a: &Mat4, v| Vector3(turned(
        &transpose(&rows(a)),
        v
    )));
    cf.set(
        "Inverse",
        lua.create_function(|_, this: Frame| Ok(inverse(&this.0)))?,
    )?;
    cf.set(
        "Lerp",
        lua.create_function(|_, (a, b, t): (Frame, Frame, f64)| Ok(lerp(&a.0, &b.0, t as f32)))?,
    )?;
    cf.set(
        "Orthonormalize",
        lua.create_function(|_, this: Frame| Ok(orthonormalize(&this.0)))?,
    )?;
    cf.set(
        "ToAxisAngle",
        lua.create_function(|_, this: Frame| {
            let (axis, angle) = axis_angle(&this.0);
            Ok((Vector3(axis), angle))
        })?,
    )?;
    cf.set(
        "FuzzyEq",
        lua.create_function(|_, (a, b, eps): (Frame, Frame, Option<f64>)| {
            Ok(fuzzy(&a.0, &b.0, eps.unwrap_or(1e-5)))
        })?,
    )?;
    cf.set(
        "AngleBetween",
        lua.create_function(|_, (a, b): (Frame, Frame)| Ok(angle_between(&a.0, &b.0)))?,
    )?;
    cf.set(
        "ToEulerAngles",
        lua.create_function(|_, (this, order): (Frame, Option<String>)| {
            to_angles(&this.0, order.as_deref().unwrap_or("XYZ"))
        })?,
    )?;
    for (name, order) in [
        ("ToEulerAnglesXYZ", "XYZ"),
        ("ToEulerAnglesYXZ", "YXZ"),
        ("ToOrientation", "YXZ"),
    ] {
        cf.set(
            name,
            lua.create_function(move |_, this: Frame| to_angles(&this.0, order))?,
        )?;
    }

    let make = lua.create_table()?;
    make.set(
        "fromEulerAngles",
        lua.create_function(|_, (x, y, z, order): (f64, f64, f64, Option<String>)| {
            from_angles(
                [x as f32, y as f32, z as f32],
                order.as_deref().unwrap_or("XYZ"),
            )
        })?,
    )?;
    for (name, order) in [
        ("Angles", "XYZ"),
        ("fromEulerAnglesXYZ", "XYZ"),
        ("fromEulerAnglesYXZ", "YXZ"),
        ("fromOrientation", "YXZ"),
    ] {
        make.set(
            name,
            lua.create_function(move |_, (x, y, z): (f64, f64, f64)| {
                from_angles([x as f32, y as f32, z as f32], order)
            })?,
        )?;
    }
    make.set(
        "facing",
        lua.create_function(|_, (at, target): (V3, V3)| Ok(facing(at.0, target.0)))?,
    )?;
    make.set(
        "lookAt",
        lua.create_function(|_, (at, target, up): (V3, V3, Option<V3>)| {
            Ok(look(at.0, target.0 - at.0, up.map_or(Vec3::Y, |up| up.0)))
        })?,
    )?;
    make.set(
        "lookAlong",
        lua.create_function(|_, (at, along, up): (V3, V3, Option<V3>)| {
            Ok(look(at.0, along.0, up.map_or(Vec3::Y, |up| up.0)))
        })?,
    )?;
    make.set(
        "fromMatrix",
        lua.create_function(|_, (at, x, y, z): (V3, V3, V3, Option<V3>)| {
            Ok(match z {
                Some(z) => columns(x.0, y.0, z.0, at.0),
                None => from_matrix(at.0, x.0, y.0),
            })
        })?,
    )?;
    make.set(
        "fromRotationBetweenVectors",
        lua.create_function(|_, (a, b): (V3, V3)| Ok(between(a.0, b.0)))?,
    )?;
    // The quaternion form of CFrame.new.
    make.set(
        "quaternion",
        lua.create_function(
            |_, (x, y, z, i, j, k, w): (f64, f64, f64, f64, f64, f64, f64)| {
                Ok(frame(
                    Quat([i as f32, j as f32, k as f32, w as f32]).rows(),
                    Vec3::new(x as f32, y as f32, z as f32),
                ))
            },
        )?,
    )?;

    let v3 = lua.create_table()?;
    v3.set(
        "Lerp",
        lua.create_function(|_, (a, b, t): (V3, V3, f64)| Ok(Vector3(mix(a.0, b.0, t as f32))))?,
    )?;
    v3.set(
        "Angle",
        lua.create_function(|_, (a, b, axis): (V3, V3, Option<V3>)| {
            let across = cross(a.0, b.0);
            let angle = trig::atan2(flush(dot(across, across)).sqrt(), dot(a.0, b.0));
            Ok(match axis {
                Some(axis) if dot(across, axis.0) < 0.0 => -angle,
                _ => angle,
            })
        })?,
    )?;
    v3.set(
        "FuzzyEq",
        lua.create_function(|_, (a, b, eps): (V3, V3, Option<f64>)| {
            Ok(close(a.0, b.0, eps.unwrap_or(1e-5)))
        })?,
    )?;
    let v2 = lua.create_table()?;
    v2.set(
        "FuzzyEq",
        lua.create_function(|_, (a, b, eps): (V2, V2, Option<f64>)| {
            Ok(close(a.0.extend(0.0), b.0.extend(0.0), eps.unwrap_or(1e-5)))
        })?,
    )?;
    v2.set(
        "Lerp",
        lua.create_function(|_, (a, b, t): (V2, V2, f64)| {
            Ok(Vector2(a.0 + (b.0 - a.0) * t as f32))
        })?,
    )?;
    v2.set(
        "Angle",
        lua.create_function(|_, (a, b, signed): (V2, V2, Option<bool>)| {
            let across = a.0.x * b.0.y - a.0.y * b.0.x;
            let along = a.0.x * b.0.x + a.0.y * b.0.y;
            let across = if signed == Some(true) {
                across
            } else {
                across.abs()
            };
            Ok(trig::atan2(across, along))
        })?,
    )?;

    let math = lua.create_table()?;
    math.set("CFrame", cf)?;
    math.set("make", make)?;
    math.set("Vector3", v3)?;
    math.set("Vector2", v2)?;
    math.set(
        "nearest",
        lua.create_function(|_, (from, along, to): (V3, V3, V3)| {
            let (spot, far) = nearest(from.0, along.0, to.0);
            Ok((Vector3(spot), far))
        })?,
    )?;
    math.set(
        "stored",
        lua.create_function(|_, (rule, cf): (String, Frame)| Ok(stored(&rule, &cf.0)))?,
    )?;
    // A frame of the axes just as they are.
    math.set(
        "frame",
        lua.create_function(|_, (at, x, y, z): (V3, V3, V3, V3)| Ok(columns(x.0, y.0, z.0, at.0)))?,
    )?;
    // Turns in degrees, as Orientation and Rotation give and take them.
    math.set(
        "degrees",
        lua.create_function(|_, (cf, order): (Frame, String)| {
            let (x, y, z) = to_angles(&cf.0, &order)?;
            Ok(Vector3(Vec3::new(x, y, z) * 180.0 / std::f32::consts::PI))
        })?,
    )?;
    math.set(
        "oriented",
        lua.create_function(|_, (at, v, order): (V3, V3, String)| {
            let angles = v.0 * std::f32::consts::PI / 180.0;
            let mut cf = from_angles(angles.to_array(), &order)?;
            cf.0.w_axis = at.0.extend(1.0);
            Ok(cf)
        })?,
    )?;
    // Blends pairs of numbers in 32 bits: mix(t, a, b, c, d) is a to b and c to d.
    math.set(
        "mix",
        lua.create_function(|_, (t, pairs): (f64, Variadic<f64>)| {
            Ok(pairs
                .chunks_exact(2)
                .map(|p| p[0] as f32 + (p[1] as f32 - p[0] as f32) * t as f32)
                .collect::<Variadic<_>>())
        })?,
    )?;
    math.set(
        "hsv",
        lua.create_function(|_, (r, g, b): (f64, f64, f64)| {
            if r.is_nan() || g.is_nan() || b.is_nan() {
                return Ok((f32::NAN, f32::NAN, f32::NAN));
            }
            let [r, g, b] = [r, g, b].map(|n| (n as f32).clamp(0.0, 1.0));
            let (most, least) = (r.max(g).max(b), r.min(g).min(b));
            let span = most - least;
            if span == 0.0 {
                return Ok((0.0, 0.0, most));
            }
            let far = |n: f32| (most - n) / span;
            // A red with as much green as blue has the highest hue, not the lowest.
            let sixths = if r == most {
                let from = far(b) - far(g);
                if g > b { from } else { 6.0 + from }
            } else if g == most {
                (far(r) - far(b)) + 2.0
            } else {
                (far(g) - far(r)) + 4.0
            };
            Ok((sixths / 6.0, span / most, most))
        })?,
    )?;
    host.set("math", math)
}
