//! A room: early reflections and a tail that dies away, laid out as measured in Studio.
//!
//! The early sound is eight reflections, each further than the last, smeared by two
//! all-pass filters. The tail starts from eight more, which Diffusion mixes with each other
//! on their way into eight long delays that feed back, each losing its high part as it goes.
//! What the left ear hears takes its reflections from the left and right side in turn, and
//! the right ear the other way round. The delays of the first pass are Studio's; those around
//! the loop are close to them in number and length, not the same.

const RATE: f64 = 48000.0;

/// An AudioReverb's settings: levels as factors, times in seconds and frequencies in Hz.
#[derive(Clone, PartialEq)]
pub struct Setting {
    pub dry: f64,
    pub wet: f64,
    pub decay: f64,
    pub ratio: f64,
    pub density: f64,
    pub diffusion: f64,
    pub early: f64,
    pub late: f64,
    pub cut: f64,
    pub low: f64,
    pub deep: f64,
    pub reference: f64,
}

const FIRST: [usize; 8] = [0, 239, 380, 605, 963, 1532, 2437, 3876];
const SMEAR: [usize; 2] = [282, 368];
const BACK: f32 = 0.618;
const EARLY: f32 = 0.33;
const BEFORE: [usize; 8] = [71, 105, 155, 228, 335, 493, 726, 1067];
const AFTER: [usize; 8] = [897, 1157, 1493, 1927, 2485, 3207, 4137, 0];
const AROUND: [usize; 8] = [4822, 6220, 8024, 10351, 13353, 17225, 22220, 3738];
const TAIL: f32 = 0.308;
// Which way around each goes into the mixing, and where: with these its signs are Studio's.
const PLACE: [usize; 8] = [0, 3, 1, 6, 4, 7, 5, 2];
const SIGN: [f32; 8] = [1.0, -1.0, 1.0, -1.0, 1.0, -1.0, 1.0, -1.0];

/// The last samples of something, up to a number of them.
#[derive(Default)]
struct Line {
    kept: Vec<f32>,
    at: usize,
}

impl Line {
    fn put(&mut self, v: f32) {
        self.at = (self.at + 1) % self.kept.len();
        self.kept[self.at] = v;
    }
    // The one from so many samples before the last.
    fn back(&self, n: usize) -> f32 {
        let size = self.kept.len();
        self.kept[(self.at + size - n) % size]
    }
    fn grow(&mut self, n: usize) {
        if self.kept.len() < n + 1 {
            // The oldest are after the last: more room goes between.
            let extra = n + 1 - self.kept.len();
            let at = (self.at + 1).min(self.kept.len());
            self.kept
                .splice(at..at, std::iter::repeat_n(0.0, extra))
                .for_each(drop);
        }
    }
}

/// One filter of two poles, or none.
#[derive(Default, Clone, Copy)]
struct Two {
    by: [f64; 5],
    past: [f64; 2],
}

impl Two {
    fn run(&mut self, x: f64) -> f64 {
        let [b0, b1, b2, a1, a2] = self.by;
        let y = b0 * x + self.past[0];
        self.past[0] = b1 * x - a1 * y + self.past[1];
        self.past[1] = b2 * x - a2 * y;
        y
    }
}

fn high_cut(hertz: f64) -> [f64; 5] {
    if hertz >= 20000.0 {
        return [1.0, 0.0, 0.0, 0.0, 0.0];
    }
    let (s, c) = (std::f64::consts::TAU * hertz / RATE).sin_cos();
    let a = s * std::f64::consts::FRAC_1_SQRT_2;
    let all = 1.0 + a;
    [
        (1.0 - c) / 2.0 / all,
        (1.0 - c) / all,
        (1.0 - c) / 2.0 / all,
        -2.0 * c / all,
        (1.0 - a) / all,
    ]
}

fn low_shelf(hertz: f64, decibels: f64) -> [f64; 5] {
    let g = 10f64.powf(decibels / 40.0);
    let (s, c) = (std::f64::consts::TAU * hertz / RATE).sin_cos();
    let a = s * std::f64::consts::FRAC_1_SQRT_2;
    let r = 2.0 * g.sqrt() * a;
    let all = (g + 1.0) + (g - 1.0) * c + r;
    [
        g * ((g + 1.0) - (g - 1.0) * c + r) / all,
        2.0 * g * ((g - 1.0) - (g + 1.0) * c) / all,
        g * ((g + 1.0) - (g - 1.0) * c - r) / all,
        -2.0 * ((g - 1.0) + (g + 1.0) * c) / all,
        ((g + 1.0) + (g - 1.0) * c - r) / all,
    ]
}

/// What a Setting comes to.
struct Plan {
    of: Setting,
    early: usize,
    late: usize,
    around: [usize; 8],
    // How much is left once around each line, and how much of the high part it holds back.
    again: [f32; 8],
    dull: [f32; 8],
    tail: f32,
    turn: (f32, f32),
}

fn plan(s: &Setting) -> Plan {
    let decay = s.decay.max(0.01);
    let left = |n: usize| 10f64.powf(-3.0 * n as f64 / RATE / decay);
    let density = s.density.clamp(0.0, 1.0);
    // With less Density the ways around are shorter.
    let around = AROUND.map(|n| (n as f64 * (0.17 + 0.83 * density)) as usize);
    let turn = std::f64::consts::TAU * s.reference.clamp(20.0, 20000.0) / RATE;
    let dull = |n: usize| {
        let r = left(n).powf(1.0 / s.ratio.max(0.01) - 1.0).powi(2);
        if r > 1.0 - 1e-9 {
            return 0.0;
        }
        // (1 - a)^2 = r (1 - 2 a cos + a^2)
        let half = (1.0 - r * turn.cos()) / (1.0 - r);
        ((half - (half * half - 1.0).max(0.0).sqrt()) as f32).min(0.98)
    };
    let (sin, cos) = (s.diffusion.clamp(0.0, 1.0) * std::f64::consts::FRAC_PI_4).sin_cos();
    Plan {
        early: (s.early * RATE).round() as usize,
        late: ((s.early + s.late) * RATE).round() as usize,
        again: around.map(|n| left(n) as f32),
        dull: around.map(dull),
        tail: TAIL * (0.83 + 0.17 * density as f32),
        around,
        turn: (cos as f32, sin as f32),
        of: s.clone(),
    }
}

/// What one ear hears.
#[derive(Default)]
struct Ear {
    heard: [Line; 2],
    smear: [Line; 2],
    lines: [Line; 8],
    soft: [f32; 8],
    shape: [Two; 2],
}

impl Ear {
    fn fit(&mut self, p: &Plan) {
        for line in &mut self.heard {
            line.grow((p.early + FIRST[7]).max(p.late + BEFORE[7]));
        }
        for (line, n) in self.smear.iter_mut().zip(SMEAR) {
            line.grow(n);
        }
        for (line, n) in self.lines.iter_mut().zip(p.around) {
            line.grow(n.max(AFTER[6]));
        }
        self.shape[0].by = high_cut(p.of.cut);
        self.shape[1].by = low_shelf(p.of.deep, p.of.low);
    }

    fn hear(&mut self, p: &Plan, own: f32, other: f32) -> f32 {
        self.heard[0].put(own);
        self.heard[1].put(other);
        let mut early = 0.0;
        for (k, n) in FIRST.into_iter().enumerate() {
            early += self.heard[k % 2].back(p.early + n);
        }
        early *= EARLY;
        for (line, n) in self.smear.iter_mut().zip(SMEAR) {
            // Before this sample is put, the last is one back.
            let past = line.back(n - 1);
            let into = early + BACK * past;
            early = BACK * into - past;
            line.put(into);
        }
        let mut v = [0f32; 8];
        for k in 0..8 {
            let round = self.lines[k].back(p.around[k] - 1) * p.again[k];
            v[PLACE[k]] = (self.heard[k % 2].back(p.late + BEFORE[k]) + round) * SIGN[k];
        }
        let (cos, sin) = p.turn;
        for step in [1, 2, 4] {
            for i in (0..8).filter(|i| i & step == 0) {
                let (a, b) = (v[i], v[i + step]);
                v[i] = a * cos - b * sin;
                v[i + step] = b * cos + a * sin;
            }
        }
        let mut late = 0.0;
        for k in 0..8 {
            let soft = &mut self.soft[k];
            *soft += (v[PLACE[k]] * SIGN[k] - *soft) * (1.0 - p.dull[k]);
            // Too quiet to matter is nothing, which keeps this fast.
            if soft.abs() < 1e-15 {
                *soft = 0.0;
            }
            self.lines[k].put(*soft);
            late += self.lines[k].back(AFTER[k]);
        }
        let mut all = f64::from(early + late * p.tail);
        for shape in &mut self.shape {
            all = shape.run(all);
        }
        all as f32
    }
}

#[derive(Default)]
pub struct Room {
    plan: Option<Plan>,
    ears: [Ear; 2],
}

impl Room {
    /// Both sides, or with `one` the first alone, which both ears then hear alike.
    pub fn run(&mut self, sides: &mut [Vec<f32>; 2], one: bool, s: &Setting) {
        if self.plan.as_ref().is_none_or(|p| p.of != *s) {
            let p = plan(s);
            for ear in &mut self.ears {
                ear.fit(&p);
            }
            self.plan = Some(p);
        }
        let Some(p) = &self.plan else { return };
        let (dry, wet) = (s.dry as f32, s.wet as f32);
        let [first, second] = &mut self.ears;
        let [left, right] = sides;
        if one {
            for v in left {
                *v = *v * dry + first.hear(p, *v, *v) * wet;
            }
            return;
        }
        for (l, r) in left.iter_mut().zip(right) {
            let (a, b) = (*l, *r);
            *l = a * dry + first.hear(p, a, b) * wet;
            *r = b * dry + second.hear(p, b, a) * wet;
        }
    }
}
