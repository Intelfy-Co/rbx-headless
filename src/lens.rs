// What happens to a picture of the world after it's drawn: light that glows past its
// edges, blur and color grading. All of it was measured on Studio's own captures.
use glam::{Vec3, vec3};

// A BloomEffect. Studio draws one of (1, 24, 2) when a place has none.
pub struct Bloom {
    pub intensity: f32,
    pub size: f32,
    pub threshold: f32,
}

// How far the glow spreads by Size: how much of it lies in bells 5, 10, 20 and 40 pixels
// wide on a picture 1628 pixels high. What is left of 4.5 stays where it is.
const SPREAD: [(f32, [f32; 4]); 6] = [
    (4.0, [0.83, 0.41, 0.0, 0.0]),
    (10.0, [0.88, 0.88, 0.0, 0.0]),
    (16.0, [0.94, 0.8, 0.68, 0.0]),
    (24.0, [0.94, 0.78, 0.93, 0.28]),
    (36.0, [0.8, 0.99, 0.67, 0.96]),
    (56.0, [0.8, 1.04, 0.59, 1.13]),
];

// Smooths a picture by a bell `wide` pixels wide, across and then down. Outside the
// picture is nothing when `dark`, or else more of what is at its edge.
fn soften(from: &[Vec3], w: usize, h: usize, wide: f32, dark: bool) -> Vec<Vec3> {
    let reach = (wide * 3.5).ceil() as i64;
    let part = |k: i64| (-(k * k) as f32 / (2.0 * wide * wide)).exp();
    let parts: Vec<f32> = (-reach..=reach).map(part).collect();
    let all: f32 = parts.iter().sum();
    let pass = |from: &[Vec3], across: bool| {
        let mut out = vec![Vec3::ZERO; from.len()];
        crate::scene::rows(w, &mut out, |y0, out| {
            for (i, to) in out.iter_mut().enumerate() {
                let (x, y) = ((i % w) as i64, (y0 + i / w) as i64);
                let mut c = Vec3::ZERO;
                for (k, part) in (-reach..=reach).zip(&parts) {
                    let (mut x, mut y) = if across { (x + k, y) } else { (x, y + k) };
                    if x < 0 || y < 0 || x >= w as i64 || y >= h as i64 {
                        if dark {
                            continue;
                        }
                        x = x.clamp(0, w as i64 - 1);
                        y = y.clamp(0, h as i64 - 1);
                    }
                    c += from[y as usize * w + x as usize] * *part;
                }
                *to = c / all;
            }
        });
        out
    };
    pass(&pass(from, true), false)
}

// Lets bright light glow. A picture keeps no more than 4 times full light.
pub fn glow(colors: &mut [Vec3], w: usize, h: usize, bloom: &Bloom) {
    let over = |c: Vec3| {
        let most = c.max_element().max(1e-6);
        // It starts a little before the threshold.
        let past = (most.min(3.97) - bloom.threshold + 0.03).clamp(0.0, most);
        c / most * past * bloom.intensity
    };
    if colors.iter().all(|c| over(*c) == Vec3::ZERO) {
        return;
    }
    let i = SPREAD.partition_point(|s| s.0 < bloom.size).clamp(1, 5);
    let (a, b) = (SPREAD[i - 1], SPREAD[i]);
    let t = ((bloom.size - a.0) / (b.0 - a.0)).clamp(0.0, 1.0);
    let parts: [f32; 4] = std::array::from_fn(|k| a.1[k] + (b.1[k] - a.1[k]) * t);
    let stays = 4.25 - parts.iter().sum::<f32>();
    let mut all: Vec<Vec3> = colors.iter().map(|c| over(*c) * stays).collect();
    // What spreads is the mean of squares of 10 pixels: a thin line glows less for its
    // size than something wide.
    let unit = h as f32 / 1628.0;
    let size = ((10.0 * unit).round() as usize).max(1);
    let (sw, sh) = (w.div_ceil(size), h.div_ceil(size));
    let mut small = vec![(Vec3::ZERO, 0.0f32); sw * sh];
    for (i, c) in colors.iter().enumerate() {
        let to = &mut small[i / w / size * sw + i % w / size];
        to.0 += c.min(Vec3::splat(4.0));
        to.1 += 1.0;
    }
    let small: Vec<Vec3> = small.iter().map(|(c, n)| over(*c / *n)).collect();
    // Drawing the squares again without steps smooths them by itself.
    let own = 0.5 * size as f32;
    for (part, wide) in parts.iter().zip([5.0, 10.0, 20.0, 40.0]) {
        if *part <= 0.0 {
            continue;
        }
        let wide = ((wide * unit).powi(2) - own * own).max(0.0).sqrt() / size as f32;
        let softened = if wide > 0.1 {
            soften(&small, sw, sh, wide, true)
        } else {
            small.clone()
        };
        for (i, to) in all.iter_mut().enumerate() {
            let (x0, x1, fx) = between(i % w, size, sw);
            let (y0, y1, fy) = between(i / w, size, sh);
            let above = softened[y0 * sw + x0].lerp(softened[y0 * sw + x1], fx);
            let below = softened[y1 * sw + x0].lerp(softened[y1 * sw + x1], fx);
            *to += above.lerp(below, fy) * *part;
        }
    }
    for (c, more) in colors.iter_mut().zip(all) {
        *c += more;
    }
}

// What a picture knows of what is behind each pixel: one over how far it is, 0 for the
// sky, and how much of the pixel is sky.
#[derive(Clone, Copy, Default)]
pub struct Deep {
    pub near: f32,
    pub open: f32,
    // How much of what is behind everything is hidden.
    pub hides: f32,
}

// A DepthOfFieldEffect.
pub struct Focus {
    pub far: f32,
    pub at: f32,
    pub around: f32,
    pub near: f32,
}

impl Focus {
    // How much of a thing past the focus is blurred, and how wide on a picture 1628 high.
    fn beyond(&self, one_over: f32) -> (f32, f32) {
        let end = self.at + self.around;
        let out = (1.0 - end * one_over).max(0.0) * (1.0 - end / 380.0).max(0.0);
        if out <= 0.0 || self.far <= 0.0 {
            return (0.0, 0.0);
        }
        let wide = 24.0 * out.max(0.5) * self.far;
        // Studio's own steps through smaller pictures blur a little by themselves.
        let own = (25.0 * self.far).min(6.0);
        ((2.0 * out).min(1.0), wide.hypot(own))
    }

    // The same for a thing in front of it. Past half of the way it's sharp.
    fn before(&self, one_over: f32) -> (f32, f32) {
        let start = (self.at - self.around).min(182.0);
        if start <= 0.0 || self.near <= 0.0 || one_over <= 0.0 {
            return (0.0, 0.0);
        }
        let part = (0.6 - 1.0 / (one_over * start)) / 0.1;
        (part.clamp(0.0, 1.0), (36.0 * self.near).min(19.0))
    }
}

// Blurs what is out of focus.
pub fn focus(colors: &mut [Vec3], deep: &[Deep], w: usize, h: usize, by: &Focus) {
    // Half as many pixels each way are enough to spread from.
    let unit = h as f32 / 1628.0 / 2.0;
    let (sw, sh) = (w.div_ceil(2), h.div_ceil(2));
    #[derive(Clone, Copy, Default)]
    struct Spot {
        color: Vec3,
        far: (f32, f32),
        near: (f32, f32),
        depth: f32,
    }
    let mut small = vec![Spot::default(); sw * sh];
    rows_of(sw, &mut small, |x, y, to| {
        let (mut sum, mut n, mut depth) = (Vec3::ZERO, 0.0, 0.0f32);
        for (x, y) in [(0, 0), (1, 0), (0, 1), (1, 1)].map(|(a, b)| (x * 2 + a, y * 2 + b)) {
            if x < w && y < h {
                let i = y * w + x;
                sum += colors[i].min(Vec3::splat(4.0));
                n += 1.0;
                depth = depth.max(deep[i].near);
            }
        }
        *to = Spot {
            color: sum / n,
            far: by.beyond(depth),
            near: by.before(depth),
            depth,
        };
    });
    if small.iter().all(|s| s.far.0 <= 0.0 && s.near.0 <= 0.0) {
        return;
    }
    // All pixels of a disc some radius wide, nearest first.
    let widest = (30.0 * unit).ceil() as i64 + 1;
    let mut disc: Vec<(i64, i64, f32)> = (-widest..=widest)
        .flat_map(|y| (-widest..=widest).map(move |x| (x, y, ((x * x + y * y) as f32).sqrt())))
        .collect();
    disc.sort_by(|a, b| a.2.total_cmp(&b.2));
    let around = |x: usize, y: usize, radius: f32, each: &mut dyn FnMut(&Spot, f32)| {
        for (dx, dy, far) in &disc {
            let part = (radius + 0.5 - far).min(1.0);
            if part <= 0.0 {
                break;
            }
            let x = (x as i64 + dx).clamp(0, sw as i64 - 1) as usize;
            let y = (y as i64 + dy).clamp(0, sh as i64 - 1) as usize;
            each(&small[y * sw + x], part);
        }
    };
    let front = small.iter().map(|s| s.near.1).fold(0.0, f32::max) * unit;
    // Behind: what is as far or farther mixes in, what is sharper only as far as it blurs.
    let mut behind = vec![Vec3::ZERO; sw * sh];
    rows_of(sw, &mut behind, |x, y, to| {
        let own = small[y * sw + x];
        let covered = own.near.0 > 0.0;
        let radius = if covered { front } else { own.far.1 * unit };
        if radius <= 0.0 {
            *to = own.color;
            return;
        }
        let (mut sum, mut all) = (Vec3::ZERO, 0.0);
        around(x, y, radius, &mut |s, part| {
            let clear = 1.0 - s.near.0;
            let part = part
                * if covered || s.depth <= own.depth * 1.02 {
                    clear
                } else {
                    clear * (s.far.1 / own.far.1).min(1.0) * s.far.0
                };
            sum += s.color * part;
            all += part;
        });
        *to = if all > 1e-3 { sum / all } else { own.color };
    });
    // In front: how much of it lies over each pixel, and its color.
    let mut before = vec![(Vec3::ZERO, 0.0f32); if front > 0.0 { sw * sh } else { 0 }];
    rows_of(sw, &mut before, |x, y, to| {
        let mut all = 0.0;
        around(x, y, front, &mut |s, part| {
            to.0 += s.color * s.near.0 * part;
            to.1 += s.near.0 * part;
            all += part;
        });
        if to.1 > 0.0 {
            to.0 /= to.1;
            to.1 /= all;
        }
    });
    rows_of(w, colors, |x, y, c| {
        let ((x0, x1, fx), (y0, y1, fy)) = (between(x, 2, sw), between(y, 2, sh));
        let at = deep[y * w + x].near;
        let soft = by.beyond(at).0.max(by.before(at).0);
        let four = [
            (y0 * sw + x0, (1.0 - fx) * (1.0 - fy)),
            (y0 * sw + x1, fx * (1.0 - fy)),
            (y1 * sw + x0, (1.0 - fx) * fy),
            (y1 * sw + x1, fx * fy),
        ];
        if soft > 0.0 {
            let sum = four
                .iter()
                .fold(Vec3::ZERO, |sum, (i, f)| sum + behind[*i] * *f);
            *c = c.lerp(sum, soft);
        }
        if front > 0.0 {
            let cover: f32 = four.iter().map(|(i, f)| before[*i].1 * f).sum();
            if cover > 0.0 {
                let sum = four.iter().fold(Vec3::ZERO, |sum, (i, f)| {
                    sum + before[*i].0 * before[*i].1 * *f
                });
                *c = *c * (1.0 - cover) + sum;
            }
        }
    });
}

// Where a pixel lies between the squares of a picture `size` times as small.
fn between(v: usize, size: usize, n: usize) -> (usize, usize, f32) {
    let v = ((v as f32 + 0.5) / size as f32 - 0.5).max(0.0);
    let low = (v as usize).min(n - 1);
    (low, (low + 1).min(n - 1), v - low as f32)
}

// Fills a picture by a function of where a pixel is.
fn rows_of<T: Send>(w: usize, out: &mut [T], each: impl Fn(usize, usize, &mut T) + Sync) {
    crate::scene::rows(w, out, |y0, out| {
        for (i, to) in out.iter_mut().enumerate() {
            each(i % w, y0 + i / w, to);
        }
    });
}

// A SunRaysEffect.
pub struct Rays {
    pub intensity: f32,
    pub spread: f32,
    // The sun's color in them by the hour.
    pub color: Vec3,
    // The way to the sun, as the camera sees.
    pub toward: Vec3,
}

// How the rays thin out from the sun, by Spread: how fast, and how bright they are at it.
const FAN: [(f32, f32, f32); 10] = [
    (0.0, 0.0036, 94.95),
    (0.05, 0.0056, 138.4),
    (0.1, 0.0083, 128.66),
    (0.2, 0.0191, 65.23),
    (0.3, 0.0338, 40.76),
    (0.4, 0.0525, 28.15),
    (0.5, 0.0781, 20.16),
    (0.7, 0.1579, 10.98),
    (0.85, 0.2452, 7.73),
    (1.0, 0.3979, 5.75),
];

// Adds the light of the sun's rays, as far as the way to the sun is open on the picture.
pub fn rays(colors: &mut [Vec3], deep: &[Deep], w: usize, h: usize, scale: f32, by: &Rays) {
    let to = by.toward;
    if to.z >= 0.0 || by.intensity <= 0.0 || by.color == Vec3::ZERO {
        return;
    }
    let i = FAN
        .partition_point(|f| f.0 < by.spread)
        .clamp(1, FAN.len() - 1);
    let (a, b) = (FAN[i - 1], FAN[i]);
    let t = ((by.spread - a.0) / (b.0 - a.0)).clamp(0.0, 1.0);
    let mix = |a: f32, b: f32| (a.ln() + (b.ln() - a.ln()) * t).exp();
    let (fast, bright) = (mix(a.1, b.1), mix(a.2, b.2) * by.intensity);
    let least = (1.0 + 1.0 / fast).powf(-1.6);
    // That part is less, the more the camera looks past the sun.
    let least_on = 0.15 * (-to.z / 0.35).min(1.0).powi(2);
    let rest = -to.z * (0.84 - 0.27 * by.spread);
    const SIZE: usize = 4;
    let (sw, sh) = (w.div_ceil(SIZE), h.div_ceil(SIZE));
    let mut open = vec![0.0f32; sw * sh];
    rows_of(sw, &mut open, |x, y, to| {
        let mut n = 0.0;
        for y in y * SIZE..((y + 1) * SIZE).min(h) {
            for d in &deep[y * w + x * SIZE..y * w + ((x + 1) * SIZE).min(w)] {
                *to += d.open;
                n += 1.0;
            }
        }
        *to /= n;
    });
    // The sun on the small picture, which may be past its edges.
    let sun = (
        (w as f32 / 2.0 - to.x / to.z * scale) / SIZE as f32 - 0.5,
        (h as f32 / 2.0 + to.y / to.z * scale) / SIZE as f32 - 0.5,
    );
    // What is by the sun hides the most: from half of the way on it counts less and less.
    const STEPS: usize = 96;
    let steps: Vec<(f32, f32)> = (0..STEPS)
        .map(|k| (k as f32 + 0.5) / STEPS as f32 * 0.875)
        .map(|v| (v, ((0.875 - v) / 0.375).min(1.0)))
        .collect();
    let all: f32 = steps.iter().map(|s| s.1).sum();
    let mut lit = vec![0.0f32; sw * sh];
    rows_of(sw, &mut lit, |x, y, to| {
        let (x, y) = (x as f32, y as f32);
        for (v, part) in &steps {
            let at = (sun.0 + (x - sun.0) * v, sun.1 + (y - sun.1) * v);
            // Past the edges it's as open as at them.
            let px = at.0.clamp(0.0, sw as f32 - 1.0);
            let py = at.1.clamp(0.0, sh as f32 - 1.0);
            let (x0, y0) = (px as usize, py as usize);
            let (x1, y1) = ((x0 + 1).min(sw - 1), (y0 + 1).min(sh - 1));
            let (fx, fy) = (px - x0 as f32, py - y0 as f32);
            let row = |y: usize| open[y * sw + x0] * (1.0 - fx) + open[y * sw + x1] * fx;
            *to += (row(y0) * (1.0 - fy) + row(y1) * fy) * part;
        }
        *to /= all;
    });
    rows_of(w, colors, |x, y, c| {
        let ((x0, x1, fx), (y0, y1, fy)) = (between(x, SIZE, sw), between(y, SIZE, sh));
        let row = |y: usize| lit[y * sw + x0] * (1.0 - fx) + lit[y * sw + x1] * fx;
        let open = row(y0) * (1.0 - fy) + row(y1) * fy;
        // How much of the way to the sun is on the picture.
        let part = |from: f32, to: f32, end: f32| {
            let edge = if to > from { end } else { 0.0 };
            if to > end || to < 0.0 {
                (edge - from) / (to - from)
            } else {
                1.0
            }
        };
        let on = part(x as f32, sun.0 * SIZE as f32, w as f32).min(part(
            y as f32,
            sun.1 * SIZE as f32,
            h as f32,
        ));
        let ray = vec3(
            (x as f32 + 0.5 - w as f32 / 2.0) / scale,
            (h as f32 / 2.0 - y as f32 - 0.5) / scale,
            -1.0,
        );
        let long = ray.length();
        let off = 1.0 - (ray.dot(to) / long).max(0.0);
        // All of it thins out to a part that is the same everywhere past a right angle.
        let fan = (1.0 + off / fast).powf(-1.6) - least;
        let on = least_on + 0.4 * on + (0.6 - least_on) * on.powi(4);
        let much = bright * (fan / long * on + least * rest) * open;
        *c = (*c + by.color * much).min(Vec3::splat(4.0));
    });
}

// Blurs the colors shown, as far as a BlurEffect's Size says.
pub fn blur(colors: &mut Vec<Vec3>, w: usize, h: usize, size: f32) {
    let wide = 0.57 * size * h as f32 / 1628.0;
    if wide > 0.1 {
        *colors = soften(colors, w, h, wide, false);
    }
}

// All ColorCorrectionEffects together: their settings add up.
pub struct Grade {
    pub brightness: f32,
    pub contrast: f32,
    pub saturation: f32,
    pub tint: Vec3,
}

impl Grade {
    // Takes and gives colors shown, from 0 to 1.
    pub fn on(&self, c: Vec3) -> Vec3 {
        let gray = Vec3::splat(c.dot(vec3(0.34, 0.55, 0.11)));
        let c = gray + (c - gray) * (1.0 + self.saturation);
        let c = (c - 0.5) * (1.0 + self.contrast) + 0.5 + self.brightness;
        (c * self.tint).clamp(Vec3::ZERO, Vec3::ONE)
    }
}
