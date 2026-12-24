//! Moves the pitch of a sound and keeps its speed, with a phase vocoder: each frequency's
//! turning is measured between overlapping stretches, moved, and turned on from there.

use std::f64::consts::TAU;

const OVER: usize = 4;

/// The discrete Fourier transform in place, of a power of two of values.
pub fn transform(x: &mut [[f64; 2]], back: bool) {
    let n = x.len();
    let bits = n.trailing_zeros();
    for i in 0..n {
        let j = i.reverse_bits() >> (usize::BITS - bits);
        if i < j {
            x.swap(i, j);
        }
    }
    let mut size = 2;
    while size <= n {
        let turn = if back { TAU } else { -TAU } / size as f64;
        for start in (0..n).step_by(size) {
            for k in 0..size / 2 {
                let (s, c) = (turn * k as f64).sin_cos();
                let (a, b) = (x[start + k], x[start + k + size / 2]);
                let b = [b[0] * c - b[1] * s, b[0] * s + b[1] * c];
                x[start + k] = [a[0] + b[0], a[1] + b[1]];
                x[start + k + size / 2] = [a[0] - b[0], a[1] - b[1]];
            }
        }
        size *= 2;
    }
}

/// One channel's.
pub struct Shifter {
    size: usize,
    heard: Vec<f64>,
    // Added up so far, and the turn of each frequency in and out.
    out: Vec<f64>,
    last: Vec<f64>,
    sum: Vec<f64>,
    at: usize,
}

impl Shifter {
    pub fn new(size: usize) -> Shifter {
        Shifter {
            size,
            heard: vec![0.0; size],
            out: vec![0.0; size],
            last: vec![0.0; size / 2 + 1],
            sum: vec![0.0; size / 2 + 1],
            at: 0,
        }
    }

    pub fn run(&mut self, side: &mut [f32], ratio: f64, size: usize) {
        if size != self.size {
            *self = Shifter::new(size);
        }
        let hop = size / OVER;
        for v in side {
            self.heard[size - hop + self.at] = f64::from(*v);
            *v = self.out[self.at] as f32;
            self.at += 1;
            if self.at == hop {
                self.at = 0;
                self.stretch(ratio, hop);
                self.heard.copy_within(hop.., 0);
            }
        }
    }

    fn stretch(&mut self, ratio: f64, hop: usize) {
        let n = self.size;
        let window = |i: usize| 0.5 - 0.5 * (TAU * i as f64 / n as f64).cos();
        let mut x: Vec<[f64; 2]> = (0..n).map(|i| [self.heard[i] * window(i), 0.0]).collect();
        transform(&mut x, false);
        let each = TAU * hop as f64 / n as f64;
        let mut moved = vec![(0.0, 0.0); n / 2 + 1];
        for k in 0..=n / 2 {
            let high = x[k][0].hypot(x[k][1]);
            let turn = x[k][1].atan2(x[k][0]);
            let mut off = turn - self.last[k] - k as f64 * each;
            self.last[k] = turn;
            off -= TAU * (off / TAU).round();
            let real = k as f64 + off / each;
            let to = (k as f64 * ratio).round() as usize;
            if to <= n / 2 {
                moved[to].0 += high;
                moved[to].1 = real * ratio;
            }
        }
        let mut y = vec![[0.0; 2]; n];
        for (k, (high, real)) in moved.into_iter().enumerate() {
            self.sum[k] = (self.sum[k] + real * each) % TAU;
            y[k] = [high * self.sum[k].cos(), high * self.sum[k].sin()];
        }
        transform(&mut y, true);
        self.out.copy_within(hop.., 0);
        self.out[n - hop..].fill(0.0);
        // Four windows on each other add up to 3 / 2, of the half of the spectrum there is.
        for (i, o) in self.out.iter_mut().enumerate() {
            *o += y[i][0] * window(i) * 2.0 / (n as f64 * 1.5);
        }
    }
}
