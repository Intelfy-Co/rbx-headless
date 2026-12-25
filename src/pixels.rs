//! The pixels of EditableImages: every drawing call's blending, which rounds as Studio's
//! does. Channels are whole and from 0 to 255; alphas are single precision.
use mlua::{Buffer, Lua, Result, Table};
use std::io::{Read, Seek, SeekFrom, Write};

type Pixel = [u8; 4];

const OVERWRITE: u8 = 2;
const MULTIPLY: u8 = 4;
const ALPHA_BLEND: u8 = 5;

fn soft_light(s: i32, d: i32) -> i32 {
    let (s, d) = (f64::from(s) / 255.0, f64::from(d) / 255.0);
    let v = if s <= 0.5 {
        d - (1.0 - 2.0 * s) * d * (1.0 - d)
    } else {
        let g = if d <= 0.25 {
            ((16.0 * d - 12.0) * d + 4.0) * d
        } else {
            d.sqrt()
        };
        d + (2.0 * s - 1.0) * (g - d)
    };
    (v * 255.0 + 1e-9).floor() as i32
}

fn hard_light(s: i32, d: i32) -> i32 {
    if s < 128 {
        2 * s * d / 255
    } else {
        255 - 2 * (255 - s) * (255 - d) / 255
    }
}

/// The modes that work on each channel by itself, by their ImageCombineType.
fn separable(combine: u8) -> Option<fn(i32, i32) -> i32> {
    Some(match combine {
        8 => |s, d| s.min(d),
        9 => |s, d| s.max(d),
        10 => |s, d| 255 - (255 - s) * (255 - d) / 255,
        11 => |s, d| hard_light(d, s),
        12 => soft_light,
        13 => hard_light,
        14 => |s, d| (s - d).abs(),
        _ => return None,
    })
}

fn blend(combine: u8, s: Pixel, d: Pixel) -> Pixel {
    let (sa, da) = (i32::from(s[3]), i32::from(d[3]));
    let each = |f: &dyn Fn(i32, i32) -> i32| -> Pixel {
        std::array::from_fn(|i| f(i32::from(s[i]), i32::from(d[i])).clamp(0, 255) as u8)
    };
    let over = || {
        let a = f32::from(s[3]) / 255.0;
        let w = 1.0 - a;
        std::array::from_fn(|i| (f32::from(s[i]) * a + f32::from(d[i]) * w) as u8)
    };
    match combine {
        OVERWRITE => s,
        ALPHA_BLEND => over(),
        1 => {
            let inverse = 1.0f32 / 255.0;
            let a = f32::from(s[3]) * inverse;
            let w = f32::from(d[3]) * inverse * (1.0 - a);
            let whole = a + w;
            if whole == 0.0 {
                return [0; 4];
            }
            let part = 1.0 / whole;
            let mut out: Pixel =
                std::array::from_fn(|i| ((f32::from(s[i]) * a + f32::from(d[i]) * w) * part) as u8);
            out[3] = ((sa * 255 + da * (255 - sa)) / 255) as u8;
            out
        }
        6 => {
            let mixed: Pixel = over();
            let n: [f64; 3] = std::array::from_fn(|i| f64::from(mixed[i]) * 2.0 - 255.0);
            let length = (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt();
            let mut out = mixed;
            for i in 0..3 {
                out[i] = ((n[i] / length + 1.0) * 127.5).round() as u8;
            }
            out
        }
        3 | 7 => {
            let sign = if combine == 3 { 1 } else { -1 };
            let mut out = each(&|s, d| d + sign * (s * sa / 255));
            out[3] = (da + sign * sa).clamp(0, 255) as u8;
            out
        }
        MULTIPLY => each(&|s, d| (s * d + 254) / 255),
        _ => {
            let Some(f) = separable(combine) else {
                return s;
            };
            // Rust divides towards zero: towards the old value.
            let mut out = each(&|s, d| d + (f(s, d) - d) * sa / 255);
            out[3] = f(sa, da).clamp(0, 255) as u8;
            out
        }
    }
}

/// How to draw: an ImageCombineType and an ImageAlphaType.
#[derive(Clone, Copy)]
struct Mode {
    combine: u8,
    alpha: u8,
}

impl Mode {
    /// What a pixel becomes under another, or under so much of it.
    fn on(self, s: Pixel, d: Pixel, cover: f64) -> Pixel {
        let mut out = if cover >= 1.0 {
            blend(self.combine, s, d)
        } else {
            let whole = blend(self.combine, s, d);
            let a = f64::from(s[3]) / 255.0;
            std::array::from_fn(|i| {
                let old = f64::from(d[i]);
                let new = if self.combine == ALPHA_BLEND {
                    f64::from(s[i]) * a + old * (1.0 - a)
                } else {
                    f64::from(whole[i])
                };
                let mixed = old + (new - old) * cover;
                if self.combine == MULTIPLY {
                    (mixed - 1e-6).ceil() as u8
                } else {
                    (mixed + 1e-6).floor() as u8
                }
            })
        };
        match self.alpha {
            2 => out[3] = d[3],
            3 => out[..3].copy_from_slice(&d[..3]),
            _ => {}
        }
        out
    }
}

/// Some rows of an image, written back when done.
struct Rows {
    data: Buffer,
    width: usize,
    top: usize,
    bytes: Vec<u8>,
}

impl Rows {
    fn new(data: Buffer, width: usize, top: usize, bottom: usize) -> Result<Self> {
        let mut bytes = vec![0; bottom.saturating_sub(top) * width * 4];
        let mut from = data.clone().cursor();
        from.seek(SeekFrom::Start((top * width * 4) as u64))?;
        from.read_exact(&mut bytes)?;
        Ok(Self {
            data,
            width,
            top,
            bytes,
        })
    }
    fn draw(&mut self, x: usize, y: usize, s: Pixel, mode: Mode, cover: f64) {
        let i = ((y - self.top) * self.width + x) * 4;
        let d = [
            self.bytes[i],
            self.bytes[i + 1],
            self.bytes[i + 2],
            self.bytes[i + 3],
        ];
        self.bytes[i..i + 4].copy_from_slice(&mode.on(s, d, cover));
    }
    fn done(self) -> Result<()> {
        let mut to = self.data.cursor();
        to.seek(SeekFrom::Start((self.top * self.width * 4) as u64))?;
        to.write_all(&self.bytes)?;
        Ok(())
    }
}

fn pixel(bytes: &[u8], width: usize, x: usize, y: usize) -> Pixel {
    let i = (y * width + x) * 4;
    [bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3]]
}

/// An image's pixel at a point, or the mix of the four around it.
fn sample(bytes: &[u8], w: usize, h: usize, x: f32, y: f32, nearest: bool) -> Pixel {
    let at = |x: f32, y: f32| {
        pixel(
            bytes,
            w,
            x.clamp(0.0, (w - 1) as f32) as usize,
            y.clamp(0.0, (h - 1) as f32) as usize,
        )
    };
    if nearest {
        return at(x.floor(), y.floor());
    }
    let (x, y) = (x - 0.5, y - 0.5);
    let (left, top) = (x.floor(), y.floor());
    let (tx, ty) = (x - left, y - top);
    let corners = [
        (at(left, top), (1.0 - tx) * (1.0 - ty)),
        (at(left + 1.0, top), tx * (1.0 - ty)),
        (at(left, top + 1.0), (1.0 - tx) * ty),
        (at(left + 1.0, top + 1.0), tx * ty),
    ];
    std::array::from_fn(|i| {
        let mut v = 0.0f32;
        for (p, weight) in corners {
            v += f32::from(p[i]) * (1.0f32 / 255.0) * weight;
        }
        (v * 255.0 + 0.5) as u8
    })
}

type Shape = (Buffer, usize, usize, Pixel, u8, u8);

/// Draws one colour where `covers` lists pixels, `x, y, cover` each.
fn spots((data, w, h, color, combine, alpha): Shape, covers: &[(i64, i64, f64)]) -> Result<()> {
    let mode = Mode { combine, alpha };
    let inside = |&&(x, y, cover): &&(i64, i64, f64)| {
        cover > 0.0 && x >= 0 && y >= 0 && x < w as i64 && y < h as i64
    };
    let rows = covers.iter().filter(inside).map(|c| c.1 as usize);
    let (Some(top), Some(last)) = (rows.clone().min(), rows.max()) else {
        return Ok(());
    };
    let mut to = Rows::new(data, w, top, last + 1)?;
    for &(x, y, cover) in covers.iter().filter(inside) {
        to.draw(x as usize, y as usize, color, mode, cover);
    }
    to.done()
}

/// A circle about a whole pixel, whose edge fades smoothly over its last pixel.
fn circle(shape: Shape, x: f64, y: f64, radius: f64, smooth: bool) -> Result<()> {
    let (w, h) = (shape.1 as f64, shape.2 as f64);
    let span = |c: f64, limit: f64| {
        (
            (c - radius).max(0.0) as i64,
            (c + radius).min(limit - 1.0) as i64,
        )
    };
    let ((x0, x1), (y0, y1)) = (span(x, w), span(y, h));
    let mut list = Vec::new();
    for py in y0..=y1 {
        for px in x0..=x1 {
            let away = (px as f64 - x).hypot(py as f64 - y);
            let cover = if smooth {
                let t = (radius - away).clamp(0.0, 1.0);
                t * t * (3.0 - 2.0 * t)
            } else {
                f64::from(u8::from(away <= radius))
            };
            list.push((px, py, cover));
        }
    }
    spots(shape, &list)
}

/// Bresenham's line, or Xiaolin Wu's with anti-aliasing, whose ends are half there.
fn line(shape: Shape, from: (f64, f64), to: (f64, f64), smooth: bool) -> Result<()> {
    let ((mut x0, mut y0), (mut x1, mut y1)) = (from, to);
    let steep = (y1 - y0).abs() > (x1 - x0).abs();
    if steep {
        ((x0, y0), (x1, y1)) = ((y0, x0), (y1, x1));
    }
    if x0 > x1 {
        ((x0, y0), (x1, y1)) = ((x1, y1), (x0, y0));
    }
    let mut list = Vec::new();
    let mut put = |x: f64, y: f64, cover: f64| {
        let (x, y) = if steep { (y, x) } else { (x, y) };
        list.push((x as i64, y as i64, cover));
    };
    let slope = if x1 > x0 { (y1 - y0) / (x1 - x0) } else { 0.0 };
    // Nothing past the image's largest side can show.
    let last = x1.min(shape.1.max(shape.2) as f64);
    if smooth {
        put(x0, y0, 0.5);
        put(x1, y1, 0.5);
        let mut x = x0 + 1.0;
        while x <= last && x < x1 {
            let y = y0 + slope * (x - x0);
            let part = y - y.floor();
            put(x, y.floor(), 1.0 - part);
            put(x, y.floor() + 1.0, part);
            x += 1.0;
        }
    } else {
        let mut x = x0;
        while x <= last {
            put(x, (y0 + slope * (x - x0)).round(), 1.0);
            x += 1.0;
        }
    }
    spots(shape, &list)
}

/// An image, its width and its height.
type Picture = (Buffer, usize, usize);

fn image(to: Picture, from: Picture, at: (i64, i64), mode: Mode, itself: bool) -> Result<()> {
    let ((data, w, h), (source, sw, sh)) = (to, from);
    let span = |at: i64, size: usize, limit: usize| {
        (
            at.max(0) as usize,
            (at + size as i64).clamp(0, limit as i64) as usize,
        )
    };
    let ((x0, x1), (y0, y1)) = (span(at.0, sw, w), span(at.1, sh, h));
    if x0 >= x1 || y0 >= y1 {
        return Ok(());
    }
    // A clear pixel changes nothing in the modes that blend each channel by its alpha.
    let keeps = separable(mode.combine).is_some();
    let from_top = (y0 as i64 - at.1) as usize;
    // An image drawn on itself is read a row at a time, as it is written.
    let mut rows = Rows::new(
        data,
        w,
        if itself { 0 } else { y0 },
        if itself { h } else { y1 },
    )?;
    let read = if itself {
        None
    } else {
        Some(Rows::new(source, sw, from_top, from_top + y1 - y0)?)
    };
    let mut own = Vec::new();
    for y in y0..y1 {
        let sy = (y as i64 - at.1) as usize;
        let row = match &read {
            Some(read) => &read.bytes[(sy - from_top) * sw * 4..][..sw * 4],
            None => {
                own.clear();
                own.extend_from_slice(&rows.bytes[sy * w * 4..][..w * 4]);
                &own[..]
            }
        };
        for x in x0..x1 {
            let sx = (x as i64 - at.0) as usize;
            let s = pixel(row, sw, sx, 0);
            if s[3] > 0 || !keeps {
                rows.draw(x, y, s, mode, 1.0);
            }
        }
    }
    rows.done()
}

/// Draws an image turned, scaled and moved. The drawing's matrix is inverted by its
/// cofactors in single precision: that decides which pixel a centre on an edge falls in.
fn transformed(to: Picture, from: Picture, place: &[f32], mode: Mode, nearest: bool) -> Result<()> {
    let ((data, w, h), (source, sw, sh)) = (to, from);
    let &[x, y, scale_x, scale_y, turn, pivot_x, pivot_y] = place else {
        return Err(mlua::Error::runtime("transformed: 7 numbers"));
    };
    let bytes = source.to_vec();
    let (cos, sin) = (
        (f64::from(turn).cos()) as f32,
        (f64::from(turn).sin()) as f32,
    );
    let (a, b, c, d) = (cos * scale_x, -sin * scale_y, sin * scale_x, cos * scale_y);
    let tx = x - (a * pivot_x + b * pivot_y);
    let ty = y - (c * pivot_x + d * pivot_y);
    let inverse = 1.0 / (a * d - b * c);
    let (ia, ib, ic, id) = (d * inverse, -b * inverse, -c * inverse, a * inverse);
    let ix = (b * ty - d * tx) * inverse;
    let iy = (c * tx - a * ty) * inverse;
    let (width, height) = (sw as f32, sh as f32);
    let corners = [(0.0, 0.0), (width, 0.0), (0.0, height), (width, height)];
    let xs = corners.map(|(u, v)| a * u + b * v + tx);
    let ys = corners.map(|(u, v)| c * u + d * v + ty);
    let span = |v: [f32; 4], limit: usize| {
        let low = v.into_iter().fold(f32::INFINITY, f32::min) - 1.0;
        let high = v.into_iter().fold(f32::NEG_INFINITY, f32::max) + 1.0;
        (
            low.clamp(0.0, limit as f32) as usize,
            high.clamp(0.0, limit as f32) as usize,
        )
    };
    let ((x0, x1), (y0, y1)) = (span(xs, w), span(ys, h));
    if x0 >= x1 || y0 >= y1 {
        return Ok(());
    }
    let mut rows = Rows::new(data, w, y0, y1)?;
    for y in y0..y1 {
        for x in x0..x1 {
            let (px, py) = (x as f32 + 0.5, y as f32 + 0.5);
            let u = ia * px + ib * py + ix;
            let v = ic * px + id * py + iy;
            if u >= 0.0 && v >= 0.0 && u < width && v < height {
                rows.draw(x, y, sample(&bytes, sw, sh, u, v, nearest), mode, 1.0);
            }
        }
    }
    rows.done()
}

type Place = (Buffer, usize, usize, Buffer, usize, usize);

pub fn table(lua: &Lua) -> Result<Table> {
    let out = lua.create_table()?;
    out.set(
        "rectangle",
        lua.create_function(
            |_, (data, w, color, combine, alpha, box_): (Buffer, usize, Pixel, u8, u8, [usize; 4])| {
                let [x, y, width, height] = box_;
                let mode = Mode { combine, alpha };
                let mut rows = Rows::new(data, w, y, y + height)?;
                for py in y..y + height {
                    for px in x..x + width {
                        rows.draw(px, py, color, mode, 1.0);
                    }
                }
                rows.done()
            },
        )?,
    )?;
    out.set(
        "circle",
        lua.create_function(
            |_,
             (data, w, h, color, combine, alpha, at, smooth): (
                Buffer,
                usize,
                usize,
                Pixel,
                u8,
                u8,
                [f64; 3],
                bool,
            )| {
                circle(
                    (data, w, h, color, combine, alpha),
                    at[0],
                    at[1],
                    at[2],
                    smooth,
                )
            },
        )?,
    )?;
    out.set(
        "line",
        lua.create_function(
            |_,
             (data, w, h, color, combine, alpha, at, smooth): (
                Buffer,
                usize,
                usize,
                Pixel,
                u8,
                u8,
                [f64; 4],
                bool,
            )| {
                line(
                    (data, w, h, color, combine, alpha),
                    (at[0], at[1]),
                    (at[2], at[3]),
                    smooth,
                )
            },
        )?,
    )?;
    out.set(
        "image",
        lua.create_function(
            |_, (place, combine, alpha, at, itself): (Table, u8, u8, [i64; 2], bool)| {
                let (data, w, h, source, sw, sh): Place = places(&place)?;
                let mode = Mode { combine, alpha };
                image((data, w, h), (source, sw, sh), (at[0], at[1]), mode, itself)
            },
        )?,
    )?;
    out.set(
        "transformed",
        lua.create_function(
            |_, (place, combine, alpha, at, nearest): (Table, u8, u8, Vec<f32>, bool)| {
                let (data, w, h, source, sw, sh): Place = places(&place)?;
                let mode = Mode { combine, alpha };
                transformed((data, w, h), (source, sw, sh), &at, mode, nearest)
            },
        )?,
    )?;
    // One pixel, for what works out where each goes itself.
    out.set(
        "sample",
        lua.create_function(|_, (data, w, h, x, y): (Buffer, usize, usize, f32, f32)| {
            let mut out = [0.0f64; 4];
            let inside = |v: f32, size: usize| v.clamp(0.0, size as f32);
            let (x, y) = (inside(x, w), inside(y, h));
            let (left, top) = ((x - 0.5).floor(), (y - 0.5).floor());
            let (tx, ty) = (f64::from(x - 0.5 - left), f64::from(y - 0.5 - top));
            for (dx, dy, weight) in [
                (0.0, 0.0, (1.0 - tx) * (1.0 - ty)),
                (1.0, 0.0, tx * (1.0 - ty)),
                (0.0, 1.0, (1.0 - tx) * ty),
                (1.0, 1.0, tx * ty),
            ] {
                let px = (left + dx).clamp(0.0, (w - 1) as f32) as usize;
                let py = (top + dy).clamp(0.0, (h - 1) as f32) as usize;
                let p: Pixel = data.read_bytes((py * w + px) * 4);
                for i in 0..4 {
                    out[i] += f64::from(p[i]) * weight;
                }
            }
            Ok((
                out[0].round(),
                out[1].round(),
                out[2].round(),
                out[3].round(),
            ))
        })?,
    )?;
    out.set(
        "plot",
        lua.create_function(
            |_, (data, i, r, g, b, a, combine, alpha): (Buffer, usize, f64, f64, f64, f64, u8, u8)| {
                let old: Pixel = data.read_bytes(i);
                let new = [r, g, b, a].map(|v| v.round() as u8);
                data.write_bytes(i, &Mode { combine, alpha }.on(new, old, 1.0));
                Ok(())
            },
        )?,
    )?;
    Ok(out)
}

/// The image to draw on and the one to draw, each with its width and height.
fn places(place: &Table) -> Result<Place> {
    Ok((
        place.raw_get(1)?,
        place.raw_get(2)?,
        place.raw_get(3)?,
        place.raw_get(4)?,
        place.raw_get(5)?,
        place.raw_get(6)?,
    ))
}
