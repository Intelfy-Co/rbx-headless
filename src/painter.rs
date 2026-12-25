// Draws a client's interface to pixels the way Studio does, as read from its own
// screenshots: whole device pixels for upright edges, coverage by distance along
// slanted and round ones, 8-bit blending, and gradients mixed in squared color.
use crate::fonts;
use anyhow::Context as _;
use mlua::{Lua, Result, Table, UserData, UserDataMethods};

type Px = [u8; 4];

// Where a point of an object's own upright space lands on the screen: a turn about
// the corner and a shift.
#[derive(Clone, Copy)]
struct Turn {
    cos: f64,
    sin: f64,
    x: f64,
    y: f64,
}

impl Turn {
    fn on(&self, x: f64, y: f64) -> (f64, f64) {
        (
            self.cos * x - self.sin * y + self.x,
            self.sin * x + self.cos * y + self.y,
        )
    }
    fn back(&self, x: f64, y: f64) -> (f64, f64) {
        let (x, y) = (x - self.x, y - self.y);
        (self.cos * x + self.sin * y, self.cos * y - self.sin * x)
    }
}

#[derive(Clone, Copy)]
struct Rect {
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,
}

impl Rect {
    fn read(t: &Table, key: &str) -> Result<Option<Rect>> {
        let Some(v) = t.get::<Option<Vec<f64>>>(key)? else {
            return Ok(None);
        };
        Ok(Some(Rect {
            x0: v[0],
            y0: v[1],
            x1: v[2],
            y1: v[3],
        }))
    }
    fn grown(&self, by: f64) -> Rect {
        Rect {
            x0: self.x0 - by,
            y0: self.y0 - by,
            x1: self.x1 + by,
            y1: self.y1 + by,
        }
    }
}

// How far inside a rectangle a point is, with its corners round, cut off or square.
#[derive(Clone, Copy, PartialEq)]
enum Join {
    Round,
    Bevel,
    Miter,
}

// The radii of the corners: top left, top right, bottom right, bottom left.
#[derive(Clone, Copy)]
struct Round([f64; 4]);

impl Round {
    fn read(t: &Table, key: &str) -> Result<Round> {
        Ok(Round(match t.get::<mlua::Value>(key)? {
            mlua::Value::Table(v) => [v.get(1)?, v.get(2)?, v.get(3)?, v.get(4)?],
            mlua::Value::Integer(v) => [v as f64; 4],
            mlua::Value::Number(v) => [v; 4],
            _ => [0.0; 4],
        }))
    }
    // The one that counts at a place in a rectangle.
    fn at(&self, r: &Rect, x: f64, y: f64) -> f64 {
        let (left, top) = (x < (r.x0 + r.x1) / 2.0, y < (r.y0 + r.y1) / 2.0);
        self.0[match (left, top) {
            (true, true) => 0,
            (false, true) => 1,
            (false, false) => 2,
            (true, false) => 3,
        }]
    }
}

fn depth(r: &Rect, round: &Round, join: Join, x: f64, y: f64) -> f64 {
    let radius = round.at(r, x, y);
    let dx = (x - r.x0).min(r.x1 - x);
    let dy = (y - r.y0).min(r.y1 - y);
    if radius > 0.0 && dx < radius && dy < radius {
        match join {
            Join::Round => return radius - (radius - dx).hypot(radius - dy),
            Join::Bevel => {
                // A cut corner is not softened.
                return if dx + dy - radius > -1e-9 {
                    dx.min(dy)
                } else {
                    -1.0
                };
            }
            Join::Miter => {}
        }
    }
    dx.min(dy)
}

// The error function, to about 1e-7.
fn erf(x: f64) -> f64 {
    let t = 1.0 / (1.0 + 0.5 * x.abs());
    let tail = [
        -1.26551223,
        1.00002368,
        0.37409196,
        0.09678418,
        -0.18628806,
        0.27886807,
        -1.13520398,
        1.48851587,
        -0.82215223,
        0.17087277,
    ]
    .iter()
    .rev()
    .fold(0.0, |sum, k| sum * t + k);
    let v = 1.0 - t * (tail - x * x).exp();
    if x < 0.0 { -v } else { v }
}

// How much of a blurred rectangle covers a point. Studio works one corner out on a
// square and stretches that over each quarter, so a long thin one narrows to its ends.
// The numbers follow its pictures.
fn blurred(r: &Rect, round: &Round, sigma: f64, x: f64, y: f64) -> f64 {
    let (w, h) = ((r.x1 - r.x0) / 2.0, (r.y1 - r.y0) / 2.0);
    if w <= 0.0 || h <= 0.0 {
        return 0.0;
    }
    let radius = round.at(r, x, y).min(w).min(h);
    let (x, y) = (
        (x - (r.x0 + r.x1) / 2.0).abs(),
        (y - (r.y0 + r.y1) / 2.0).abs(),
    );
    let reach = 3.0 * sigma;
    let (wide, high) = (
        w.min(reach.max(radius)) + reach,
        h.min(reach.max(radius)) + reach,
    );
    let side = wide.min(high);
    let edge = side - reach;
    let u = (x - (w + reach - wide)).max(0.0) * side / wide;
    let v = (y - (h + reach - high)).max(0.0) * side / high;
    let part = (edge / sigma).min(3.0);
    let bend = (radius.powf(2.2) + (0.82 * part * sigma).powf(2.2))
        .powf(1.0 / 2.2)
        .min(edge);
    let power = 2.0 + 0.817 * part.powf(0.703) * (-0.953 * radius / sigma).exp();
    let (a, b) = (u - edge + bend, v - edge + bend);
    let out = (a.max(0.0).powf(power) + b.max(0.0).powf(power)).powf(1.0 / power);
    let past = out + a.max(b).min(0.0) - bend;
    // Less than three sigmas across is not enough for its full strength.
    let strong = |half: f64| {
        let v = erf(half / sigma / std::f64::consts::SQRT_2);
        v * (1.6 - 0.6 * v)
    };
    strong(w) * strong(h) * 0.5 * (1.0 - erf(past / sigma / std::f64::consts::SQRT_2))
}

fn cover(depth: f64) -> f64 {
    (depth + 0.5).clamp(0.0, 1.0)
}

struct Gradient {
    // Linear color and opacity along it, and the way it runs.
    ramp: Vec<[f32; 4]>,
    center: (f64, f64),
    along: (f64, f64),
}

struct Paint {
    color: [f64; 3],
    alpha: f64,
    gradient: Option<Gradient>,
}

// How opaque a Transparency is, in 255ths.
fn opacity(transparency: f64) -> f64 {
    255.0 - (transparency.clamp(0.0, 1.0) * 255.0).floor()
}

impl Paint {
    fn read(t: &Table) -> Result<Paint> {
        let color: Vec<f64> = t.get("color")?;
        let gradient = match t.get::<Option<Table>>("gradient")? {
            None => None,
            Some(g) => {
                let colors: Vec<Vec<f64>> = g.get("colors")?;
                let clears: Vec<Vec<f64>> = g.get("clears")?;
                let r = Rect::read(&g, "rect")?.expect("a gradient has a rect");
                let (w, h) = (r.x1 - r.x0, r.y1 - r.y0);
                let turn = g.get::<f64>("rotation")?.to_radians();
                let shift: Vec<f64> = g.get("offset")?;
                let (sin, cos) = turn.sin_cos();
                // It spans the box as far as a line through its middle does.
                let reach = |half: f64, part: f64| {
                    if part.abs() < 1e-9 {
                        f64::INFINITY
                    } else {
                        half / part.abs()
                    }
                };
                let length = 2.0 * reach(w / 2.0, cos).min(reach(h / 2.0, sin)).max(1e-6);
                let at = |list: &[Vec<f64>], t: f64, i: usize, square: bool| -> f64 {
                    let value = |k: &Vec<f64>| if square { k[i] * k[i] } else { k[i] };
                    let next = list
                        .iter()
                        .position(|k| k[0] >= t)
                        .unwrap_or(list.len() - 1);
                    if next == 0 {
                        return value(&list[0]);
                    }
                    let (a, b) = (&list[next - 1], &list[next]);
                    let part = if b[0] > a[0] {
                        (t - a[0]) / (b[0] - a[0])
                    } else {
                        1.0
                    };
                    value(a) + (value(b) - value(a)) * part.clamp(0.0, 1.0)
                };
                let ramp = (0..=1024)
                    .map(|k| {
                        let t = k as f64 / 1024.0;
                        let mut c = [0.0; 4];
                        for (i, c) in c.iter_mut().enumerate().take(3) {
                            let v = at(&colors, t, i + 1, true);
                            *c = ((v * 255.0).round() / 255.0).sqrt() as f32;
                        }
                        c[3] = 1.0 - at(&clears, t, 1, false) as f32;
                        c
                    })
                    .collect();
                Some(Gradient {
                    ramp,
                    center: (
                        (r.x0 + r.x1) / 2.0 + shift[0] * w,
                        (r.y0 + r.y1) / 2.0 + shift[1] * h,
                    ),
                    along: (cos / length, sin / length),
                })
            }
        };
        Ok(Paint {
            color: [color[0], color[1], color[2]],
            alpha: opacity(t.get::<Option<f64>>("clear")?.unwrap_or(0.0)) / 255.0,
            gradient,
        })
    }
    // Color in 255ths and opacity at a point of the object's own space.
    fn at(&self, x: f64, y: f64) -> ([f64; 3], f64) {
        let Some(g) = &self.gradient else {
            return (self.color, self.alpha);
        };
        let t = 0.5 + (x - g.center.0) * g.along.0 + (y - g.center.1) * g.along.1;
        let c = g.ramp[(t.clamp(0.0, 1.0) * 1024.0).round() as usize];
        let mut color = self.color;
        for i in 0..3 {
            color[i] *= c[i] as f64;
        }
        (color, self.alpha * c[3] as f64)
    }
}

pub struct Canvas {
    w: usize,
    h: usize,
    // The picture, and above it the groups that are being drawn, each clear at first.
    layers: Vec<Vec<Px>>,
    // Pixels for each unit drawn, and where the first unit starts. Shapes stay sharp when
    // they are drawn larger, and text does not.
    zoom: f64,
    shift: (f64, f64),
}

// What a draw is limited to, in whole pixels.
#[derive(Clone, Copy)]
struct Clip {
    x0: i64,
    y0: i64,
    x1: i64,
    y1: i64,
}

fn blend(to: &mut Px, color: [f64; 3], alpha: f64) {
    if alpha <= 0.0 {
        return;
    }
    for i in 0..3 {
        let v = color[i] * alpha + to[i] as f64 * (1.0 - alpha);
        to[i] = v.round().clamp(0.0, 255.0) as u8;
    }
    let v = 255.0 * alpha + to[3] as f64 * (1.0 - alpha);
    to[3] = v.round().clamp(0.0, 255.0) as u8;
}

impl Canvas {
    // Where a point lands on the pixels, and the point that the middle of a pixel shows.
    fn to(&self, x: f64, y: f64) -> (f64, f64) {
        (x * self.zoom + self.shift.0, y * self.zoom + self.shift.1)
    }

    fn from(&self, x: i64, y: i64) -> (f64, f64) {
        (
            (x as f64 + 0.5 - self.shift.0) / self.zoom,
            (y as f64 + 0.5 - self.shift.1) / self.zoom,
        )
    }

    fn clip(&self, t: &Table) -> Result<Clip> {
        let r = Rect::read(t, "clip")?.map(|r| {
            let ((x0, y0), (x1, y1)) = (self.to(r.x0, r.y0), self.to(r.x1, r.y1));
            Rect { x0, y0, x1, y1 }
        });
        let all = Clip {
            x0: 0,
            y0: 0,
            x1: self.w as i64,
            y1: self.h as i64,
        };
        Ok(r.map_or(all, |r| Clip {
            x0: all.x0.max(r.x0.round() as i64),
            y0: all.y0.max(r.y0.round() as i64),
            x1: all.x1.min(r.x1.round() as i64),
            y1: all.y1.min(r.y1.round() as i64),
        }))
    }

    // Colors each pixel whose middle some box around a shape may cover, by what a
    // function says of the point there in the shape's own space.
    fn cast(
        &mut self,
        turn: &Turn,
        around: Rect,
        clip: Clip,
        paint: &Paint,
        inside: impl Fn(f64, f64) -> f64,
    ) {
        self.over(turn, around, clip, |u, v| {
            let part = inside(u, v);
            (part > 0.0).then(|| {
                let (color, alpha) = paint.at(u, v);
                (color, alpha * part)
            })
        });
    }

    // Fills all of it with colors, row by row.
    pub fn cover(&mut self, colors: impl Iterator<Item = [u8; 3]>) {
        for (to, c) in self.layers[0].iter_mut().zip(colors) {
            *to = [c[0], c[1], c[2], 255];
        }
    }

    fn over(
        &mut self,
        turn: &Turn,
        around: Rect,
        clip: Clip,
        inside: impl Fn(f64, f64) -> Option<([f64; 3], f64)>,
    ) {
        let corners = [
            turn.on(around.x0, around.y0),
            turn.on(around.x1, around.y0),
            turn.on(around.x0, around.y1),
            turn.on(around.x1, around.y1),
        ]
        .map(|(x, y)| self.to(x, y));
        let least = |f: fn(&(f64, f64)) -> f64| corners.iter().map(f).fold(f64::MAX, f64::min);
        let most = |f: fn(&(f64, f64)) -> f64| corners.iter().map(f).fold(f64::MIN, f64::max);
        let x0 = clip.x0.max(least(|c| c.0).floor() as i64);
        let y0 = clip.y0.max(least(|c| c.1).floor() as i64);
        let x1 = clip.x1.min(most(|c| c.0).ceil() as i64);
        let y1 = clip.y1.min(most(|c| c.1).ceil() as i64);
        for y in y0..y1 {
            for x in x0..x1 {
                let (u, v) = self.from(x, y);
                let (u, v) = turn.back(u, v);
                if let Some((color, alpha)) = inside(u, v) {
                    let layer = self.layers.last_mut().expect("there is a picture");
                    blend(&mut layer[y as usize * self.w + x as usize], color, alpha);
                }
            }
        }
    }
}

fn turn(t: &Table) -> Result<Turn> {
    let v: Vec<f64> = t.get("turn")?;
    Ok(Turn {
        cos: v[0],
        sin: v[1],
        x: v[2],
        y: v[3],
    })
}

// An outline as straight pieces, and how much of each pixel it covers.
struct Outline {
    pieces: Vec<[f64; 4]>,
}

struct Pen<'a> {
    pieces: &'a mut Vec<[f64; 4]>,
    place: &'a dyn Fn(f64, f64) -> (f64, f64),
    start: (f64, f64),
    at: (f64, f64),
}

impl Pen<'_> {
    fn to(&mut self, x: f64, y: f64) {
        let (a, b) = ((self.place)(self.at.0, self.at.1), (self.place)(x, y));
        self.pieces.push([a.0, a.1, b.0, b.1]);
        self.at = (x, y);
    }
}

impl skrifa::outline::OutlinePen for Pen<'_> {
    fn move_to(&mut self, x: f32, y: f32) {
        self.start = (x as f64, y as f64);
        self.at = self.start;
    }
    fn line_to(&mut self, x: f32, y: f32) {
        self.to(x as f64, y as f64);
    }
    fn quad_to(&mut self, bx: f32, by: f32, x: f32, y: f32) {
        let (a, b, c) = (self.at, (bx as f64, by as f64), (x as f64, y as f64));
        for i in 1..=8 {
            let t = i as f64 / 8.0;
            let (p, q, r) = ((1.0 - t) * (1.0 - t), 2.0 * t * (1.0 - t), t * t);
            self.to(p * a.0 + q * b.0 + r * c.0, p * a.1 + q * b.1 + r * c.1);
        }
    }
    fn curve_to(&mut self, bx: f32, by: f32, cx: f32, cy: f32, x: f32, y: f32) {
        let (a, b) = (self.at, (bx as f64, by as f64));
        let (c, d) = ((cx as f64, cy as f64), (x as f64, y as f64));
        for i in 1..=10 {
            let t = i as f64 / 10.0;
            let s = 1.0 - t;
            let (p, q, r, u) = (s * s * s, 3.0 * s * s * t, 3.0 * s * t * t, t * t * t);
            self.to(
                p * a.0 + q * b.0 + r * c.0 + u * d.0,
                p * a.1 + q * b.1 + r * c.1 + u * d.1,
            );
        }
    }
    fn close(&mut self) {
        let start = self.start;
        self.to(start.0, start.1);
    }
}

impl Outline {
    fn around(&self) -> Option<Rect> {
        let mut r = Rect {
            x0: f64::MAX,
            y0: f64::MAX,
            x1: f64::MIN,
            y1: f64::MIN,
        };
        for p in &self.pieces {
            r.x0 = r.x0.min(p[0]).min(p[2]);
            r.x1 = r.x1.max(p[0]).max(p[2]);
            r.y0 = r.y0.min(p[1]).min(p[3]);
            r.y1 = r.y1.max(p[1]).max(p[3]);
        }
        (!self.pieces.is_empty()).then_some(r)
    }

    // The share of each pixel in a box that lies inside, exactly.
    fn fill(&self, x0: i64, y0: i64, w: usize, h: usize) -> Vec<f32> {
        let mut sum = vec![0.0f32; w * h + 2];
        for p in &self.pieces {
            let (mut ax, mut ay) = (p[0] - x0 as f64, p[1] - y0 as f64);
            let (mut bx, mut by) = (p[2] - x0 as f64, p[3] - y0 as f64);
            if ay == by {
                continue;
            }
            let way = if ay < by { 1.0 } else { -1.0 };
            if ay > by {
                std::mem::swap(&mut ax, &mut bx);
                std::mem::swap(&mut ay, &mut by);
            }
            let slope = (bx - ax) / (by - ay);
            let mut x = if ay < 0.0 { ax - ay * slope } else { ax };
            for row in ay.max(0.0) as usize..h.min(by.ceil().max(0.0) as usize) {
                let line = row * w;
                let dy = (row as f64 + 1.0).min(by) - (row as f64).max(ay);
                if dy <= 0.0 {
                    continue;
                }
                let next = x + slope * dy;
                let d = dy * way;
                let (l, r) = if x < next { (x, next) } else { (next, x) };
                let left = l.floor();
                let last = r.ceil();
                let i = (left.max(0.0) as usize).min(w - 1);
                if last <= left + 1.0 {
                    let mid = (l + r) / 2.0 - left;
                    sum[line + i] += (d - d * mid) as f32;
                    sum[line + i + 1] += (d * mid) as f32;
                } else {
                    let s = 1.0 / (r - l);
                    let part = l - left;
                    let first = 0.5 * s * (1.0 - part) * (1.0 - part);
                    let end = r - last + 1.0;
                    let final_part = 0.5 * s * end * end;
                    sum[line + i] += (d * first) as f32;
                    if last == left + 2.0 {
                        sum[line + i + 1] += (d * (1.0 - first - final_part)) as f32;
                    } else {
                        let second = s * (1.5 - part);
                        sum[line + i + 1] += (d * (second - first)) as f32;
                        for k in left as usize + 2..last as usize - 1 {
                            sum[line + k] += (d * s) as f32;
                        }
                        let before = second + (last - left - 3.0) * s;
                        sum[line + last as usize - 1] += (d * (1.0 - before - final_part)) as f32;
                    }
                    sum[line + last as usize] += (d * final_part) as f32;
                }
                x = next;
            }
        }
        let mut out = Vec::with_capacity(w * h);
        for row in 0..h {
            let mut total = 0.0f32;
            for x in 0..w {
                total += sum[row * w + x];
                out.push(total.abs().min(1.0));
            }
        }
        out
    }

    // The distance from a point to the outline.
    fn away(&self, x: f64, y: f64) -> f64 {
        let mut least = f64::MAX;
        for p in &self.pieces {
            let (dx, dy) = (p[2] - p[0], p[3] - p[1]);
            let long = dx * dx + dy * dy;
            let t = if long > 0.0 {
                (((x - p[0]) * dx + (y - p[1]) * dy) / long).clamp(0.0, 1.0)
            } else {
                0.0
            };
            let (ex, ey) = (p[0] + t * dx - x, p[1] + t * dy - y);
            least = least.min(ex * ex + ey * ey);
        }
        least.sqrt()
    }
}

impl Canvas {
    // Lays a glyph's coverage over the picture, `swell` wider all around. Turned text is
    // drawn upright first, and the pixels of that are turned: only then does a glyph stay
    // `off` a whole pixel.
    fn stamp(
        &mut self,
        outline: &Outline,
        turn: &Turn,
        clip: Clip,
        paint: &Paint,
        swell: f64,
        off: f64,
    ) {
        let off = if turn.sin == 0.0 && turn.cos > 0.0 {
            0.0
        } else {
            off
        };
        let Some(r) = outline.around() else { return };
        let r = r.grown(swell + 1.0);
        let (x0, y0) = (r.x0.floor() as i64, r.y0.floor() as i64);
        let (w, h) = (
            (r.x1.ceil() as i64 - x0) as usize + 1,
            (r.y1.ceil() as i64 - y0) as usize + 1,
        );
        if w * h > 1 << 24 {
            return;
        }
        let mut fill = outline.fill(x0, y0, w, h);
        if swell > 0.0 {
            for (i, part) in fill.iter_mut().enumerate().filter(|(_, part)| **part < 1.0) {
                let (x, y) = ((i % w) as f64 + 0.5, (i / w) as f64 + 0.5);
                let away = outline.away(x0 as f64 + x, y0 as f64 + y);
                let deep = if *part >= 0.5 { away } else { -away };
                *part = part.max(cover(deep + swell) as f32);
            }
        }
        let around = Rect {
            x0: x0 as f64,
            y0: y0 as f64,
            x1: x0 as f64 + w as f64,
            y1: y0 as f64 + h as f64,
        };
        let at = |x: i64, y: i64| {
            let inside = x >= 0 && y >= 0 && x < w as i64 && y < h as i64;
            if inside {
                fill[y as usize * w + x as usize] as f64
            } else {
                0.0
            }
        };
        self.cast(turn, around.grown(1.0), clip, paint, |u, v| {
            let (x, y) = (u - off - around.x0 - 0.5, v - around.y0 - 0.5);
            let (left, top) = ((x + 1e-6).floor(), (y + 1e-6).floor());
            let (a, b) = ((x - left).max(0.0), (y - top).max(0.0));
            let (i, j) = (left as i64, top as i64);
            if a < 1e-5 && b < 1e-5 {
                return at(i, j);
            }
            let upper = at(i, j) * (1.0 - a) + at(i + 1, j) * a;
            let lower = at(i, j + 1) * (1.0 - a) + at(i + 1, j + 1) * a;
            upper * (1.0 - b) + lower * b
        });
    }
}

// The pixels of an image, and of ever smaller copies of one that comes from a file.
#[derive(Clone)]
pub struct Image {
    levels: std::sync::Arc<Vec<(usize, usize, Vec<u8>)>>,
}

impl Image {
    pub fn new(w: usize, h: usize, data: Vec<u8>, smaller: bool) -> Image {
        let mut levels = vec![(w, h, data)];
        while smaller && let Some((w, h, data)) = levels.last().filter(|l| l.0 > 1 || l.1 > 1) {
            let (nw, nh) = ((w / 2).max(1), (h / 2).max(1));
            let mut out = Vec::with_capacity(nw * nh * 4);
            for y in 0..nh {
                for x in 0..nw {
                    let pick = |dx: usize, dy: usize| {
                        let (x, y) = ((x * 2 + dx).min(w - 1), (y * 2 + dy).min(h - 1));
                        (y * w + x) * 4
                    };
                    let four = [pick(0, 0), pick(1, 0), pick(0, 1), pick(1, 1)];
                    for k in 0..4 {
                        let sum: u32 = four.iter().map(|i| data[i + k] as u32).sum::<u32>();
                        out.push(((sum + 2) / 4) as u8);
                    }
                }
            }
            levels.push((nw, nh, out));
        }
        Image {
            levels: std::sync::Arc::new(levels),
        }
    }

    // Reads a DDS file of one of the three old kinds of blocks, with the smaller copies in it.
    fn blocks(b: &[u8]) -> Option<Image> {
        let word = |at: usize| Some(u32::from_le_bytes(b.get(at..at + 4)?.try_into().ok()?));
        let (mut h, mut w) = (word(12)? as usize, word(16)? as usize);
        let kind = b.get(84..88)?;
        let long = match kind {
            b"DXT1" => 8,
            b"DXT3" | b"DXT5" => 16,
            _ => return None,
        };
        if w == 0 || h == 0 || w > 8192 || h > 8192 {
            return None;
        }
        let mut at = 128;
        let mut levels = Vec::new();
        for _ in 0..word(28)?.clamp(1, 14) {
            let mut out = vec![0; w * h * 4];
            for i in 0..w.div_ceil(4) * h.div_ceil(4) {
                let one = b.get(at..at + long)?;
                at += long;
                let c = &one[long - 8..];
                let part = |k: usize| u16::from_le_bytes([c[k], c[k + 1]]);
                let full = |v: u16| {
                    let (r, g, b) = (v >> 11, v >> 5 & 63, v & 31);
                    [r << 3 | r >> 2, g << 2 | g >> 4, b << 3 | b >> 2].map(|v| v as u32)
                };
                let (p, q) = (full(part(0)), full(part(2)));
                let four = long == 16 || part(0) > part(2);
                let mix = |a: u32, b: u32| [0, 1, 2].map(|k| (p[k] * a + q[k] * b) / (a + b));
                let colors = match four {
                    true => [p, q, mix(2, 1), mix(1, 2)],
                    false => [p, q, mix(1, 1), [0; 3]],
                };
                let picks = u32::from_le_bytes([c[4], c[5], c[6], c[7]]);
                let bits = u64::from_le_bytes(one[..8].try_into().ok()?);
                let (a, z) = (one[0] as u64, one[1] as u64);
                for k in 0..16 {
                    let (x, y) = (i % w.div_ceil(4) * 4 + k % 4, i / w.div_ceil(4) * 4 + k / 4);
                    if x >= w || y >= h {
                        continue;
                    }
                    let pick = (picks >> (2 * k) & 3) as usize;
                    let shows = match kind {
                        b"DXT1" => 255 * (four || pick < 3) as u64,
                        b"DXT3" => (bits >> (4 * k) & 15) * 17,
                        _ => match bits >> (16 + 3 * k) & 7 {
                            0 => a,
                            1 => z,
                            v if a > z => ((8 - v) * a + (v - 1) * z) / 7,
                            6 => 0,
                            7 => 255,
                            v => ((6 - v) * a + (v - 1) * z) / 5,
                        },
                    };
                    let to = (y * w + x) * 4;
                    for (j, v) in colors[pick].iter().enumerate() {
                        out[to + j] = *v as u8;
                    }
                    out[to + 3] = shows as u8;
                }
            }
            levels.push((w, h, out));
            if w == 1 && h == 1 {
                break;
            }
            (w, h) = ((w / 2).max(1), (h / 2).max(1));
        }
        Some(Image {
            levels: std::sync::Arc::new(levels),
        })
    }

    // Reads a PNG, JPEG or DDS file.
    fn open(path: &std::path::Path) -> anyhow::Result<Image> {
        if path.extension().is_some_and(|e| e == "dds") {
            return Image::blocks(&std::fs::read(path)?).context("Not a DDS file it can read");
        }
        let data = std::fs::read(path)?;
        if data.starts_with(&[0xFF, 0xD8]) {
            return Image::jpeg(&data);
        }
        let mut decoder = png::Decoder::new(std::io::Cursor::new(data));
        decoder.set_transformations(png::Transformations::normalize_to_color8());
        let mut reader = decoder.read_info()?;
        let mut data = vec![0; reader.output_buffer_size().unwrap_or(0)];
        let info = reader.next_frame(&mut data)?;
        data.truncate(info.buffer_size());
        let (w, h) = (info.width as usize, info.height as usize);
        let parts = info.color_type.samples();
        let mut out = Vec::with_capacity(w * h * 4);
        for p in data.chunks_exact(parts) {
            match parts {
                1 => out.extend([p[0], p[0], p[0], 255]),
                2 => out.extend([p[0], p[0], p[0], p[1]]),
                3 => out.extend([p[0], p[1], p[2], 255]),
                _ => out.extend([p[0], p[1], p[2], p[3]]),
            }
        }
        Ok(Image::new(w, h, out, true))
    }

    fn jpeg(data: &[u8]) -> anyhow::Result<Image> {
        use jpeg_decoder::PixelFormat;
        let mut decoder = jpeg_decoder::Decoder::new(data);
        let data = decoder.decode()?;
        let info = decoder.info().context("Not a JPEG file it can read")?;
        let parts = match info.pixel_format {
            PixelFormat::L8 => 1,
            PixelFormat::RGB24 => 3,
            other => anyhow::bail!("A JPEG file with {other:?} pixels"),
        };
        let colors = data
            .chunks_exact(parts)
            .flat_map(|p| [p[0], p[parts / 2], p[parts - 1], 255]);
        let (w, h) = (info.width as usize, info.height as usize);
        Ok(Image::new(w, h, colors.collect(), true))
    }

    // Its colors, each changed by how much of it shows.
    pub fn colors(&self, change: impl Fn(f32) -> f32) -> Vec<[f32; 3]> {
        let data = &self.levels[0].2;
        data.chunks_exact(4)
            .map(|p| [p[0], p[1], p[2]].map(|c| c as f32 * change(p[3] as f32 / 255.0)))
            .collect()
    }

    // A rectangle of it, given by its corner and size.
    pub fn part(&self, [x, y, w, h]: [usize; 4]) -> Option<Image> {
        let (wide, _, data) = &self.levels[0];
        let mut out = Vec::with_capacity(w * h * 4);
        for y in y..y + h {
            out.extend(data.get((y * wide + x) * 4..(y * wide + x + w) * 4)?);
        }
        Some(Image::new(w, h, out, true))
    }

    pub fn size(&self) -> (usize, usize) {
        (self.levels[0].0, self.levels[0].1)
    }

    // The color at a place in the image's own pixels, in 255ths.
    fn at(&self, level: usize, u: f64, v: f64, nearest: bool, wrap: bool) -> [f64; 4] {
        let (w, h, data) = &self.levels[level];
        let part = (1u64 << level) as f64;
        let (u, v) = (u / part, v / part);
        let pick = |x: f64, y: f64, k: usize| {
            let (w, h) = (*w as f64, *h as f64);
            let (x, y) = if wrap {
                (x.rem_euclid(w), y.rem_euclid(h))
            } else {
                (x, y)
            };
            let (x, y) = (
                x.clamp(0.0, w - 1.0) as usize,
                y.clamp(0.0, h - 1.0) as usize,
            );
            let w = w as usize;
            data[(y * w + x) * 4 + k] as f64
        };
        if nearest {
            // A place between two pixels goes to the earlier one.
            let (x, y) = ((u - 1e-5).floor(), (v - 1e-5).floor());
            return [0, 1, 2, 3].map(|k| pick(x, y, k));
        }
        let (x, y) = (u - 0.5, v - 0.5);
        let (l, t) = (x.floor(), y.floor());
        let (a, b) = (x - l, y - t);
        [0, 1, 2, 3].map(|k| {
            let upper = pick(l, t, k) * (1.0 - a) + pick(l + 1.0, t, k) * a;
            let lower = pick(l, t + 1.0, k) * (1.0 - a) + pick(l + 1.0, t + 1.0, k) * a;
            upper * (1.0 - b) + lower * b
        })
    }

    // The same between the two copies nearest in size.
    pub fn sample(&self, u: f64, v: f64, small: f64, nearest: bool, wrap: bool) -> [f64; 4] {
        let last = self.levels.len() - 1;
        let level = small.log2().clamp(0.0, last as f64);
        let (one, part) = (level.floor(), level.fract());
        let a = self.at(one as usize, u, v, nearest, wrap);
        if part < 1e-6 {
            return a;
        }
        let b = self.at((one as usize + 1).min(last), u, v, nearest, wrap);
        [0, 1, 2, 3].map(|k| a[k] * (1.0 - part) + b[k] * part)
    }
}

impl UserData for Image {
    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        methods.add_method("size", |_, image, ()| Ok(image.size()));
        // The same for images that are alike.
        methods.add_method("key", |_, image, ()| {
            let (w, h, data) = &image.levels[0];
            Ok(format!("{w}x{h}:{}", blake3::hash(data).to_hex()))
        });
    }
}

// Where along an image a place along a rectangle is taken from.
enum Along {
    Whole,
    // Repeats every so many pixels.
    Tile(f64),
    // The ends keep their size: how much of the image and of the rectangle each takes.
    Slice([f64; 4]),
}

impl Along {
    fn from(&self, at: f64, long: f64, first: f64, last: f64) -> f64 {
        match self {
            Along::Whole => first + at / long * (last - first),
            Along::Tile(every) => {
                let part = (at / every).rem_euclid(1.0);
                first + part * (last - first)
            }
            Along::Slice([a, b, wide_a, wide_b]) => {
                if at < *wide_a {
                    first + at / wide_a * a
                } else if at > long - wide_b {
                    last - (long - at) / wide_b * b
                } else {
                    let (from, to) = (first + a, last - b);
                    from + (at - wide_a) / (long - wide_a - wide_b) * (to - from)
                }
            }
        }
    }
}

// How a run of rich text differs from the rest.
struct Style {
    paint: Option<Paint>,
    stroke: Option<(Paint, f64)>,
    mark: Option<Paint>,
    // Whether it has a line under it and one through it.
    rules: [bool; 2],
}

impl Style {
    fn read(style: &Table, text: &Table) -> Result<Style> {
        let has =
            |key: &str| Ok::<_, mlua::Error>(style.get::<Option<bool>>(key)?.unwrap_or(false));
        let (color, clear): (Option<Vec<f64>>, Option<f64>) =
            (style.get("color")?, style.get("clear")?);
        let paint = if color.is_some() || clear.is_some() {
            let mut paint = Paint::read(text)?;
            if let Some(c) = color {
                paint.color = [c[0], c[1], c[2]];
            }
            if let Some(clear) = clear {
                paint.alpha = opacity(clear) / 255.0;
            }
            Some(paint)
        } else {
            None
        };
        let stroke = match style.get::<Option<Table>>("stroke")? {
            Some(s) => {
                let wide = s.get::<f64>("swell")? * text.get::<f64>("widen")?;
                Some((Paint::read(&s)?, wide))
            }
            None => None,
        };
        let mark = match style.get::<Option<Table>>("mark")? {
            Some(m) => Some(Paint::read(&m)?),
            None => None,
        };
        Ok(Style {
            paint,
            stroke,
            mark,
            rules: [has("under")?, has("strike")?],
        })
    }
}

fn shape(glyph: &fonts::Placed, shift: &[f64]) -> Outline {
    let mut pieces = Vec::new();
    // One made bolder grows to the right and up.
    let (dx, dy) = (shift[0] + glyph.bold, shift[1] - glyph.bold);
    let place = |x: f64, y: f64| (glyph.x + x + glyph.lean * y + dx, glyph.y - y + dy);
    let mut pen = Pen {
        pieces: &mut pieces,
        place: &place,
        start: (0.0, 0.0),
        at: (0.0, 0.0),
    };
    glyph.face.draw(glyph.id, glyph.scale, &mut pen);
    Outline { pieces }
}

impl Canvas {
    // A bar as wide as a glyph's step, for the lines and marks of rich text.
    fn bar(&mut self, turn: &Turn, clip: Clip, paint: &Paint, g: &fonts::Placed, y: f64, h: f64) {
        let r = Rect {
            x0: g.x,
            y0: y.round(),
            x1: g.x + g.wide,
            y1: (y + h).round(),
        };
        let z = self.zoom;
        self.cast(turn, r.grown(0.5), clip, paint, |x, y| {
            cover(depth(&r, &Round([0.0; 4]), Join::Miter, x, y) * z)
        });
    }
}

impl UserData for Canvas {
    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        // Covers a rectangle in the object's own space, with round corners, a hole for
        // a border, or both.
        methods.add_method_mut("fill", |_, canvas, t: Table| {
            let paint = Paint::read(&t)?;
            let rect = Rect::read(&t, "rect")?.expect("a fill has a rect");
            let hole = Rect::read(&t, "hole")?;
            let radius = Round::read(&t, "radius")?;
            let inner = Round::read(&t, "inner")?;
            let join = match t.get::<Option<String>>("join")?.as_deref() {
                Some("Bevel") => Join::Bevel,
                Some("Miter") => Join::Miter,
                _ => Join::Round,
            };
            // The edges of a turned rectangle fade out past them.
            let soft = if t.get::<Option<bool>>("soft")?.unwrap_or(false) {
                0.5
            } else {
                0.0
            };
            // A stroke ends where the shape it is drawn on does. That reaches this far past
            // its edge, and has all of the pixels whose middle it covers.
            let end: Option<f64> = t.get("ends")?;
            // One around an object without round corners fades smoothly, and not inwards.
            let plain = end == Some(0.0);
            let z = canvas.zoom;
            let (turn, clip) = (turn(&t)?, canvas.clip(&t)?);
            canvas.cast(&turn, rect.grown(0.5 + soft), clip, &paint, |x, y| {
                if let Some(by) = end {
                    let r = rect.grown(by);
                    let e = 1e-4;
                    if x < r.x0 - e || x >= r.x1 - e || y < r.y0 - e || y >= r.y1 - e {
                        return 0.0;
                    }
                }
                let whole = depth(&rect, &radius, join, x, y);
                let hard = |d: f64| if d > -1e-9 { 1.0 } else { 0.0 };
                // A cut or square corner comes without soft edges.
                let whole = if join != Join::Round {
                    hard(whole + end.unwrap_or(0.0))
                } else if plain {
                    let k = cover(whole * z);
                    k * k * (3.0 - 2.0 * k)
                } else {
                    cover((whole + soft) * z)
                };
                match &hole {
                    Some(hole) if hole.x1 > hole.x0 && hole.y1 > hole.y0 => {
                        let within = depth(hole, &inner, Join::Round, x, y);
                        let sharp = end.is_some() && inner.0 == [0.0; 4];
                        whole
                            * (1.0
                                - if sharp {
                                    hard(within)
                                } else {
                                    cover((within - soft) * z)
                                })
                    }
                    _ => whole,
                }
            });
            Ok(())
        });
        // Text whose glyphs src/fonts.rs placed. Rich text brings a style for each of its
        // runs; what goes under the text is plain.
        methods.add_method_mut("text", |_, canvas, t: Table| {
            let paint = Paint::read(&t)?;
            let (turn, clip) = (turn(&t)?, canvas.clip(&t)?);
            let swell: f64 = t.get::<Option<f64>>("swell")?.unwrap_or(0.0);
            let shift: Vec<f64> = t
                .get::<Option<Vec<f64>>>("shift")?
                .unwrap_or(vec![0.0, 0.0]);
            let mut styles = Vec::new();
            if !t.get::<Option<bool>>("plain")?.unwrap_or(false) {
                for run in t.get::<Table>("runs")?.sequence_values::<Table>() {
                    styles.push(match run?.get::<Option<Table>>(4)? {
                        Some(style) => Some(Style::read(&style, &t)?),
                        None => None,
                    });
                }
            }
            // Selected text is white, and opaque whatever the rest is.
            let white = if t.contains_key("picked")? {
                let mut white = Paint::read(&t)?;
                (white.color, white.alpha) = ([255.0; 3], 1.0);
                Some(white)
            } else {
                None
            };
            let glyphs = fonts::place(&t)?;
            let dense: f64 = t.get("dense")?;
            let outlines: Vec<Outline> = glyphs.iter().map(|g| shape(g, &shift)).collect();
            let style = |g: &fonts::Placed| styles.get(g.run).and_then(Option::as_ref);
            for g in &glyphs {
                if let Some(mark) = style(g).and_then(|s| s.mark.as_ref()) {
                    canvas.bar(&turn, clip, mark, g, g.line.0, g.line.1);
                }
            }
            for (g, outline) in glyphs.iter().zip(&outlines) {
                if let Some((stroke, wide)) = style(g).and_then(|s| s.stroke.as_ref()) {
                    canvas.stamp(outline, &turn, clip, stroke, *wide + g.bold, g.off);
                }
            }
            for (g, outline) in glyphs.iter().zip(&outlines) {
                let paint = match (&white, style(g)) {
                    (Some(white), _) if g.picked => white,
                    (_, style) => style.and_then(|s| s.paint.as_ref()).unwrap_or(&paint),
                };
                match g.color {
                    Some([r, green, b, a]) => {
                        let own = Paint {
                            color: [r as f64, green as f64, b as f64],
                            alpha: paint.alpha * a as f64 / 255.0,
                            gradient: None,
                        };
                        canvas.stamp(outline, &turn, clip, &own, swell + g.bold, g.off);
                    }
                    None => canvas.stamp(outline, &turn, clip, paint, swell + g.bold, g.off),
                }
                // Lines under and through text get thicker every 24 units of its size.
                let thick = ((g.size / 24.0).floor() + 1.0) * dense;
                let under = g.line.0 + g.line.1 - thick;
                let through = g.line.0 + (g.line.1 + dense) / 2.0;
                let rules = style(g).map_or([false; 2], |s| s.rules);
                for (y, drawn) in [under, through].into_iter().zip(rules) {
                    if drawn {
                        canvas.bar(&turn, clip, paint, g, y, thick);
                    }
                }
            }
            Ok(())
        });
        // An image over a rectangle: a part of it, whole, repeated or with its ends kept.
        methods.add_method_mut("image", |_, canvas, t: Table| {
            let paint = Paint::read(&t)?;
            let rect = Rect::read(&t, "rect")?.expect("an image has a rect");
            let from = Rect::read(&t, "from")?.expect("an image has a part");
            // What is seen of it may be less.
            let shape = Rect::read(&t, "shape")?.unwrap_or(rect);
            let radius = Round::read(&t, "radius")?;
            // A turned patch reaches a little over the ones beside it.
            let soft = if t.get::<Option<bool>>("soft")?.unwrap_or(false) {
                0.5
            } else {
                0.0
            };
            let nearest = t.get::<Option<bool>>("nearest")?.unwrap_or(false);
            // Whether the tiles run into each other.
            let wrap = t.get::<Option<bool>>("wrap")?.unwrap_or(false);
            let image = t.get::<mlua::AnyUserData>("image")?;
            let image = image.borrow::<Image>()?;
            let along = |k: usize| -> Result<Along> {
                if let Some(v) = t.get::<Option<Vec<f64>>>("tile")? {
                    return Ok(Along::Tile(v[k]));
                }
                Ok(match t.get::<Option<Vec<f64>>>("slice")? {
                    Some(v) => Along::Slice([v[k], v[k + 2], v[k + 4], v[k + 6]]),
                    None => Along::Whole,
                })
            };
            let (across, down) = (along(0)?, along(1)?);
            let (w, h) = (rect.x1 - rect.x0, rect.y1 - rect.y0);
            let (turn, clip) = (turn(&t)?, canvas.clip(&t)?);
            let around = shape.grown(0.5 + soft);
            let z = canvas.zoom;
            canvas.over(&turn, around, clip, |x, y| {
                let part = cover((depth(&shape, &radius, Join::Round, x, y) + soft) * z);
                if part <= 0.0 {
                    return None;
                }
                let place = |x: f64, y: f64| {
                    let (x, y) = (x.clamp(rect.x0, rect.x1), y.clamp(rect.y0, rect.y1));
                    (
                        across.from(x - rect.x0, w, from.x0, from.x1),
                        down.from(y - rect.y0, h, from.y0, from.y1),
                    )
                };
                let (u, v) = place(x, y);
                let small = if image.levels.len() > 1 {
                    let (u1, v1) = (place(x + 0.01, y).0, place(x, y + 0.01).1);
                    ((u1 - u).abs().max((v1 - v).abs()) * 100.0 / z).max(1e-6)
                } else {
                    1.0
                };
                let c = image.sample(u, v, small, nearest, wrap);
                let (color, alpha) = paint.at(x, y);
                let color = [0, 1, 2].map(|k| c[k] * color[k] / 255.0);
                Some((color, alpha * part * c[3] / 255.0))
            });
            Ok(())
        });
        // The shadow of a rectangle, outside it or cast into another.
        methods.add_method_mut("shadow", |_, canvas, t: Table| {
            let paint = Paint::read(&t)?;
            let rect = Rect::read(&t, "rect")?.expect("a shadow has a rect");
            let radius = Round::read(&t, "radius")?;
            let sigma: f64 = t.get("sigma")?;
            let within = Rect::read(&t, "within")?;
            let without = Rect::read(&t, "without")?;
            let edge = Round::read(&t, "edge")?;
            let soft = if t.get::<Option<bool>>("soft")?.unwrap_or(false) {
                0.5
            } else {
                0.0
            };
            let (turn, clip) = (turn(&t)?, canvas.clip(&t)?);
            let around = match &within {
                Some(within) => within.grown(0.5),
                None => rect.grown(3.0 * sigma + 1.0),
            };
            let z = canvas.zoom;
            canvas.cast(&turn, around, clip, &paint, |x, y| {
                let part = if sigma > 0.0 {
                    blurred(&rect, &radius, sigma, x, y)
                } else {
                    cover((depth(&rect, &radius, Join::Round, x, y) + soft) * z)
                };
                match (&within, &without) {
                    (Some(r), _) => (1.0 - part) * cover(depth(r, &edge, Join::Round, x, y) * z),
                    (_, Some(r)) => part * (1.0 - cover(depth(r, &edge, Join::Round, x, y) * z)),
                    _ => part,
                }
            });
            Ok(())
        });
        // Blurs all that was drawn since the last push.
        methods.add_method_mut("blur", |_, canvas, sigma: f64| {
            let sigma = sigma * canvas.zoom;
            let (w, h) = (canvas.w, canvas.h);
            let layer = canvas.layers.last_mut().expect("there is a picture");
            let reach = (3.0 * sigma).ceil() as isize;
            let weights: Vec<f64> = (-reach..=reach)
                .map(|k| (-(k * k) as f64 / (2.0 * sigma * sigma)).exp())
                .collect();
            let whole = weights.iter().sum::<f64>();
            for (count, lines, step, next) in [(w, h, 1, w), (h, w, w, 1)] {
                for line in 0..lines {
                    let place = |k: usize| line * next + k * step;
                    let old: Vec<[u8; 4]> = (0..count).map(|k| layer[place(k)]).collect();
                    if old.iter().all(|p| p[3] == 0) {
                        continue;
                    }
                    for k in 0..count {
                        let mut sum = [0.0; 4];
                        for (d, weight) in (-reach..=reach).zip(&weights) {
                            let from = k as isize + d;
                            if from >= 0 && (from as usize) < count {
                                for (to, v) in sum.iter_mut().zip(old[from as usize]) {
                                    *to += v as f64 * weight / whole;
                                }
                            }
                        }
                        layer[place(k)] = sum.map(|v| v.round() as u8);
                    }
                }
            }
            Ok(())
        });
        methods.add_method_mut("push", |_, canvas, ()| {
            let clear = vec![[0; 4]; canvas.w * canvas.h];
            canvas.layers.push(clear);
            Ok(())
        });
        // Lays a finished group over what is under it.
        methods.add_method_mut("pop", |_, canvas, t: Table| {
            let paint = Paint::read(&t)?;
            let rect = Rect::read(&t, "rect")?.expect("a group has a rect");
            let radius = Round::read(&t, "radius")?;
            let (turn, clip) = (turn(&t)?, canvas.clip(&t)?);
            let group = canvas.layers.pop().expect("a group was pushed");
            for y in clip.y0..clip.y1 {
                for x in clip.x0..clip.x1 {
                    let i = y as usize * canvas.w + x as usize;
                    let from = group[i];
                    if from[3] == 0 {
                        continue;
                    }
                    let (u, v) = canvas.from(x, y);
                    let (u, v) = turn.back(u, v);
                    let part = cover(depth(&rect, &radius, Join::Round, u, v) * canvas.zoom);
                    let (color, alpha) = paint.at(u, v);
                    let alpha = alpha * part;
                    let under = canvas.layers.last_mut().expect("there is a picture");
                    let to = &mut under[i];
                    for k in 0..3 {
                        let v = from[k] as f64 * color[k] / 255.0 * alpha
                            + to[k] as f64 * (1.0 - alpha * from[3] as f64 / 255.0);
                        to[k] = v.round().clamp(0.0, 255.0) as u8;
                    }
                    let a = from[3] as f64 * alpha
                        + to[3] as f64 * (1.0 - alpha * from[3] as f64 / 255.0);
                    to[3] = a.round().clamp(0.0, 255.0) as u8;
                }
            }
            Ok(())
        });
        // Lays a finished picture over a flat piece of the world: its top left corner, its
        // sides across and down as the camera has them, and the pixels for a slope of one.
        // What is drawn like this is on top of everything.
        methods.add_method_mut("lay", |_, canvas, t: Table| {
            let three = |key: &str| -> Result<glam::DVec3> {
                let v: Vec<f64> = t.get(key)?;
                Ok(glam::dvec3(v[0], v[1], v[2]))
            };
            let (at, across, down) = (three("at")?, three("across")?, three("down")?);
            let scale: f64 = t.get("scale")?;
            let image = t.get::<mlua::AnyUserData>("image")?;
            let image = image.borrow::<Image>()?;
            let out = across.cross(down);
            let level = out.dot(at);
            // Only from the front.
            if level <= 0.0 {
                return Ok(());
            }
            let (w, h) = (canvas.w as f64, canvas.h as f64);
            let (wide, high) = (image.size().0 as f64, image.size().1 as f64);
            let place = |x: f64, y: f64| {
                let ray = glam::dvec3((x - w / 2.0) / scale, (h / 2.0 - y) / scale, -1.0);
                let far = level / out.dot(ray);
                let p = ray * far - at;
                (
                    p.dot(across) / across.length_squared(),
                    p.dot(down) / down.length_squared(),
                    far,
                )
            };
            for y in 0..canvas.h {
                for x in 0..canvas.w {
                    let mut sum = [0.0; 4];
                    for (dx, dy) in [
                        (0.375, 0.125),
                        (0.875, 0.375),
                        (0.125, 0.625),
                        (0.625, 0.875),
                    ] {
                        let (u, v, far) = place(x as f64 + dx, y as f64 + dy);
                        if far > 0.05 && (0.0..1.0).contains(&u) && (0.0..1.0).contains(&v) {
                            let c = image.sample(u * wide, v * high, 1.0, false, false);
                            for k in 0..4 {
                                sum[k] += c[k] / 4.0;
                            }
                        }
                    }
                    if sum[3] > 0.0 {
                        let to = &mut canvas.layers[0][y * canvas.w + x];
                        for k in 0..4 {
                            let v = sum[k] + to[k] as f64 * (1.0 - sum[3] / 255.0);
                            to[k] = v.round().clamp(0.0, 255.0) as u8;
                        }
                    }
                }
            }
            Ok(())
        });
        methods.add_method("zoom", |_, canvas, ()| Ok(canvas.zoom));
        methods.add_method("pixels", |lua, canvas, ()| {
            lua.create_buffer(canvas.layers[0].concat())
        });
        methods.add_method("save", |_, canvas, path: String| {
            save(
                &path,
                canvas.w as u32,
                canvas.h as u32,
                &canvas.layers[0].concat(),
            )
            .map_err(|e| mlua::Error::runtime(format!("{path}: {e}")))
        });
    }
}

fn save(path: &str, w: u32, h: u32, rgba: &[u8]) -> anyhow::Result<()> {
    let file = std::io::BufWriter::new(std::fs::File::create(path)?);
    let mut encoder = png::Encoder::new(file, w, h);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    encoder.write_header()?.write_image_data(rgba)?;
    Ok(())
}

pub fn open(path: &std::path::Path) -> Result<Image> {
    Image::open(path).map_err(|e| mlua::Error::runtime(format!("{}: {e}", path.display())))
}

// Its size, color, zoom and shift.
type CanvasArguments = (usize, usize, Vec<u8>, Option<f64>, Option<f64>, Option<f64>);

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    host.set(
        "picture",
        lua.create_function(
            |_, (w, h, data, small): (usize, usize, mlua::Buffer, Option<bool>)| {
                if w.checked_mul(h).and_then(|n| n.checked_mul(4)) != Some(data.len()) {
                    return Err(mlua::Error::runtime(format!(
                        "An image of {w} by {h} has 4 bytes for each pixel, not {} in all",
                        data.len()
                    )));
                }
                Ok(Image::new(w, h, data.to_vec(), small == Some(true)))
            },
        )?,
    )?;
    // An image that Studio brings, named as after rbxasset://, or nil, and how many of
    // its pixels make one of the size it is known by. A dense screen gets the @2x or @3x
    // file where there is one.
    host.set(
        "studioPicture",
        lua.create_function(|_, (name, dense): (String, f64)| {
            let inside = std::path::Path::new(&name)
                .components()
                .all(|c| matches!(c, std::path::Component::Normal(_)));
            let Some(dir) = crate::native::content().filter(|_| inside) else {
                return Ok((None, 1.0));
            };
            let Some(stem) = name.strip_suffix(".png") else {
                return Ok((Image::open(&dir.join(name)).ok(), 1.0));
            };
            let most = dense.ceil().clamp(1.0, 3.0) as u32;
            let found = (1..=most).rev().find_map(|part| {
                let name = match part {
                    1 => name.clone(),
                    _ => format!("{stem}@{part}x.png"),
                };
                Some((Image::open(&dir.join(name)).ok()?, part as f64))
            });
            Ok(match found {
                Some((image, part)) => (Some(image), part),
                None => (None, 1.0),
            })
        })?,
    )?;
    host.set(
        "canvas",
        lua.create_function(|_, (w, h, back, zoom, x, y): CanvasArguments| {
            if w == 0 || h == 0 || w * h > 1 << 26 {
                return Err(mlua::Error::runtime("A picture has 1 to 67108864 pixels"));
            }
            Ok(Canvas {
                w,
                h,
                layers: vec![vec![[back[0], back[1], back[2], back[3]]; w * h]],
                zoom: zoom.unwrap_or(1.0),
                shift: (x.unwrap_or(0.0), y.unwrap_or(0.0)),
            })
        })?,
    )
}

#[cfg(test)]
mod tests {
    use super::Image;

    // A picture of one block: half see-through on the left and full on the right, red but
    // for a last row of blue.
    #[test]
    fn dds_blocks_are_read() {
        let mut file = vec![0u8; 128];
        file[12..16].copy_from_slice(&4u32.to_le_bytes());
        file[16..20].copy_from_slice(&4u32.to_le_bytes());
        file[28..32].copy_from_slice(&1u32.to_le_bytes());
        file[84..88].copy_from_slice(b"DXT5");
        let row: u64 = 1 | 1 << 3;
        let picks = row | row << 12 | row << 24 | row << 36;
        file.extend([255, 128]);
        file.extend(&picks.to_le_bytes()[..6]);
        file.extend(0xf800u16.to_le_bytes());
        file.extend(0x001fu16.to_le_bytes());
        file.extend([0, 0, 0, 0b0101_0101]);
        let image = Image::blocks(&file).unwrap();
        assert_eq!(image.size(), (4, 4));
        let at = |x: f64, y: f64| {
            image
                .sample(x, y, 1.0, false, false)
                .map(|v| v.round() as i32)
        };
        assert_eq!(at(3.5, 0.5), [255, 0, 0, 255]);
        assert_eq!(at(0.5, 0.5)[3], 128);
        assert_eq!(at(3.5, 3.5), [0, 0, 255, 255]);
        file[84..88].copy_from_slice(b"DXT2");
        assert!(Image::blocks(&file).is_none());
    }
}
