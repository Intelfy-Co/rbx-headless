// The Clouds under Terrain: a layer some 13,000 to 16,000 studs up, cut out of three noises
// that repeat, with the light of the sun and the moon in it. Measured in Studio.

use glam::{Vec3, vec3};
use std::sync::OnceLock;

// After so many studs the layer repeats: 32 km.
const TILE: f32 = 32_000.0 / 0.28;
// Where the layer starts, and how thick it is, in studs.
const LOW: f32 = 12_770.0;
const THICK: f32 = TILE / 32.0;
// It bends down toward the horizon, as if around a ball with this radius, in tiles.
const ROUND: f64 = 50.0;
// From up here none are drawn, and for so many studs below they get thinner.
const HIGHEST: f32 = 7_000.0;
const FADE: f32 = 1_000.0;
// At how many heights it's looked into, and how often from each of them toward the sun.
const STEPS: usize = 16;
const UP: usize = 5;
// They are a little fuller where it's worked out what they take from the ground.
const SHADE: f32 = 0.035;

// A noise in a box that repeats, `side` wide and `deep` high.
struct Noise {
    side: usize,
    deep: usize,
    data: Vec<f32>,
}

impl Noise {
    fn at(&self, x: f32, y: f32, z: f32) -> f32 {
        let split = |v: f32, n: usize| {
            let v = v * n as f32 - 0.5;
            let low = v.floor();
            let i = (low as i64).rem_euclid(n as i64) as usize;
            (i, if i + 1 == n { 0 } else { i + 1 }, v - low)
        };
        let (x0, x1, fx) = split(x, self.side);
        let (y0, y1, fy) = split(y, self.side);
        let (z0, z1, fz) = split(z, self.deep);
        let row = |z: usize, y: usize| {
            let from = (z * self.side + y) * self.side;
            let (a, b) = (self.data[from + x0], self.data[from + x1]);
            a + (b - a) * fx
        };
        let slice = |z: usize| {
            let (a, b) = (row(z, y0), row(z, y1));
            a + (b - a) * fy
        };
        let (a, b) = (slice(z0), slice(z1));
        a + (b - a) * fz
    }
}

struct Noises {
    // What there is no cloud where it's high, what frays the edges, and how the wind bends
    // both, right and forward.
    shape: Noise,
    detail: Noise,
    bend: [Noise; 2],
}

impl Noises {
    // Studio's own.
    fn studio() -> Option<Noises> {
        let dir = crate::native::content()?.join("sky");
        let bytes = |name: &str, side: usize, deep: usize| {
            let data = std::fs::read(dir.join(name)).ok()?;
            let all = data.get(148..148 + side * side * deep)?;
            let data = all.iter().map(|v| *v as f32 / 255.0).collect();
            Some(Noise { side, deep, data })
        };
        let bend = crate::scene::blocks(&std::fs::read(dir.join("cloudAdvection.dds")).ok()?)?;
        let way = |k: usize| Noise {
            side: 256,
            deep: 1,
            data: bend.iter().map(|c| c[k] / 255.0).collect(),
        };
        (bend.len() == 256 * 256).then_some(())?;
        Some(Noises {
            shape: bytes("clouds.dds", 256, 32)?,
            detail: bytes("cloudDetail3D.dds", 64, 64)?,
            bend: [way(0), way(1)],
        })
    }

    // Some much like them, for where Studio isn't installed.
    fn own() -> Noises {
        // How often each twentieth of the values is met in Studio's.
        const SHAPE: [f32; 11] = [
            0.02, 0.43, 0.52, 0.53, 0.55, 0.57, 0.6, 0.64, 0.68, 0.73, 0.99,
        ];
        const DETAIL: [f32; 11] = [
            0.02, 0.17, 0.2, 0.23, 0.25, 0.27, 0.29, 0.31, 0.34, 0.39, 0.5,
        ];
        let shape = cells(96, 16, &[(5, 1, 1.0), (13, 2, 0.45), (29, 4, 0.2)], 1);
        let detail = cells(48, 48, &[(12, 12, -1.0)], 2);
        let bend = |seed| cells(64, 1, &[(4, 1, 1.0), (9, 1, 0.5)], seed);
        Noises {
            shape: spread(shape, &SHAPE),
            detail: spread(detail, &DETAIL),
            bend: [3, 4].map(|s| spread(bend(s), &[0.38, 0.5, 0.62])),
        }
    }

    fn get() -> &'static Noises {
        static ALL: OnceLock<Noises> = OnceLock::new();
        ALL.get_or_init(|| Noises::studio().unwrap_or_else(Noises::own))
    }
}

// How far everything is from the nearest of some points, one in each cell: for each entry so
// many cells along the sides and the height, added up by a weight.
fn cells(side: usize, deep: usize, layers: &[(i64, i64, f32)], seed: u64) -> Noise {
    let mut data = vec![0.0; side * side * deep];
    for (n, (wide, high, weight)) in layers.iter().enumerate() {
        let point = |x: i64, y: i64, z: i64| {
            let (x, y, z) = (
                x.rem_euclid(*wide),
                y.rem_euclid(*wide),
                z.rem_euclid(*high),
            );
            let id = ((z * wide + y) * wide + x) as u64;
            let part = |k: u64| {
                let mixed = crate::scene::mixed(seed << 40 | (n as u64) << 32 | id << 2 | k);
                (mixed >> 40) as f32 / (1u64 << 24) as f32
            };
            vec3(part(0), part(1), part(2))
        };
        let points: Vec<Vec3> = (0..wide * wide * high)
            .map(|i| point(i % wide, i / wide % wide, i / wide / wide))
            .collect();
        for (i, out) in data.iter_mut().enumerate() {
            let at = |i: usize, n: usize, cells: i64| (i as f32 + 0.5) / n as f32 * cells as f32;
            let p = vec3(
                at(i % side, side, *wide),
                at(i / side % side, side, *wide),
                at(i / side / side, deep, *high),
            );
            let base = p.floor();
            let (x, y, z) = (base.x as i64, base.y as i64, base.z as i64);
            let mut least = f32::MAX;
            for dz in -1..=1 {
                for dy in -1..=1 {
                    for dx in -1..=1 {
                        let (x, y, z) = (
                            (x + dx).rem_euclid(*wide),
                            (y + dy).rem_euclid(*wide),
                            (z + dz).rem_euclid(*high),
                        );
                        let own = points[((z * wide + y) * wide + x) as usize];
                        let off = base + vec3(dx as f32, dy as f32, dz as f32) + own - p;
                        least = least.min(off.length_squared());
                    }
                }
            }
            *out += least.sqrt() * weight;
        }
    }
    Noise { side, deep, data }
}

// Gives a noise the values of a list, as often as each stands for.
fn spread(mut noise: Noise, values: &[f32]) -> Noise {
    let mut order: Vec<usize> = (0..noise.data.len()).collect();
    order.sort_by(|a, b| noise.data[*a].total_cmp(&noise.data[*b]));
    let last = (order.len() - 1) as f32;
    for (rank, i) in order.into_iter().enumerate() {
        let at = rank as f32 / last * (values.len() - 1) as f32;
        let low = (at as usize).min(values.len() - 2);
        noise.data[i] = values[low] + (values[low + 1] - values[low]) * (at - low as f32);
    }
    noise
}

pub struct Clouds {
    noises: &'static Noises,
    // Below this there is cloud.
    limit: f32,
    density: f32,
    color: Vec3,
    // Where the camera is above the layer's noises, in tiles, and how far below its start.
    x: f32,
    z: f32,
    below: f32,
    // Where it's looked up what they take from the light on the ground.
    aside: f32,
    // The light of the sun above them.
    sun: Vec3,
    // How far the detail and what bends it have moved.
    drift: f32,
    roll: f32,
}

impl Clouds {
    // The wind has moved them by `moved` studs, east and south.
    pub fn new(
        cover: f32,
        density: f32,
        color: Vec3,
        sun: Vec3,
        eye: Vec3,
        moved: [f64; 2],
        clock: f64,
    ) -> Option<Clouds> {
        let limit = 0.408 - 0.255 * cover + 1.15 * cover * cover;
        if density <= 0.0 || eye.y >= HIGHEST {
            return None;
        }
        let tile = |at: f32, moved: f64| ((at as f64 - moved) / TILE as f64).rem_euclid(1.0) as f32;
        Some(Clouds {
            noises: Noises::get(),
            limit,
            density: density * 10.25 * ((HIGHEST - eye.y) / FADE).min(1.0),
            color,
            sun,
            x: tile(eye.x, moved[0]),
            z: tile(eye.z, moved[1]),
            below: (LOW - eye.y) / TILE,
            aside: (0.85 - clock * 0.00141).rem_euclid(1.0) as f32,
            drift: (clock * 0.004875).fract() as f32,
            roll: (clock * 0.0175).fract() as f32,
        })
    }

    // How dense it is somewhere, `high` from the bottom of the layer at 0 to its top at 1.
    fn dense(&self, x: f32, z: f32, high: f32) -> f32 {
        self.thick(x, z, high, 0.0)
    }

    // The same with `more` to them all over.
    fn thick(&self, x: f32, z: f32, high: f32, more: f32) -> f32 {
        let all = self.noises;
        let (u, v) = (x * 4.0, z * 4.0 - self.roll);
        let bend = |k: usize| 0.06 * (all.bend[k].at(u, v, 0.5) - 0.5);
        let (x, z) = (x + bend(0), z + bend(1));
        let left = self.limit + more - all.shape.at(x, z, high - 0.027);
        if left <= 0.0 {
            return 0.0;
        }
        let (u, v, h) = (x * 4.0 + self.drift, z * 4.0, high / 8.0 - 0.0036);
        let left = left - 0.485 * all.detail.at(u, h, v);
        if left <= 0.0 {
            return 0.0;
        }
        (left - 0.085 * all.detail.at(u * 4.0, h * 4.0, v * 4.0)).max(0.0) * self.density
    }

    // What part of the light from the sun or the moon they leave for all there is below. In
    // Studio too that's by the clouds in another place than those between it and the
    // camera, one that moves along with time.
    pub fn shade(&self, toward: Vec3) -> f32 {
        let part = THICK / TILE;
        let up = toward.y.max(0.2);
        let slope = (toward.x / up, toward.z / up);
        let mut all = 0.0;
        for i in 0..STEPS {
            let high = (i as f32 + 0.5) / STEPS as f32;
            let far = self.below + part * (1.0 + high);
            let (x, z) = (self.x + self.aside + slope.0 * far, self.z + slope.1 * far);
            all += self.thick(x, z, high, SHADE) / STEPS as f32;
        }
        1.0 - 0.512 * (all / 1.1).min(1.0).powi(2)
    }

    // How much of the sky they cover some way, and their light there. The light of the sun
    // comes from `toward`.
    pub fn over(&self, way: Vec3, toward: Vec3, ambient: Vec3) -> Option<(f32, Vec3)> {
        if way.y <= 0.0 {
            return None;
        }
        // They thin out toward the horizon.
        let near = (0.33 + 17.2 * way.y).min(1.0);
        let slope = (way.x / way.y, way.z / way.y);
        let part = THICK / TILE;
        let up = toward.y.max(0.2);
        let lean = (toward.x / up * part, toward.z / up * part);
        let (mut all, mut left, mut weight) = (0.0, 1f32, 0.0);
        let (mut straight, mut spread) = (0.0, 0.0);
        for i in 0..STEPS {
            let high = (i as f32 + 0.5) / STEPS as f32;
            // How far away it is there, along a way that rises by one.
            let (rise, up) = ((self.below + part * high) as f64, way.y as f64);
            let level = ROUND * up;
            let far = up * ((level * level + 2.0 * ROUND * rise + rise * rise).sqrt() - level);
            let far = far as f32;
            let (x, z) = (self.x + slope.0 * far, self.z + slope.1 * far);
            let own = self.dense(x, z, high) * near / STEPS as f32;
            if own <= 0.0 {
                continue;
            }
            all += own;
            let through = (-4.93 * own).exp();
            let shows = left * (1.0 - through);
            left *= through;
            if shows < 0.003 {
                continue;
            }
            // What is between here and the sun takes from its light.
            let mut above = 0.0;
            for k in 0..UP {
                let more = (k as f32 + 0.5) / UP as f32;
                if high + more >= 1.0 {
                    break;
                }
                above += self.dense(x + lean.0 * more, z + lean.1 * more, high + more);
            }
            let above = above / UP as f32;
            straight += shows * (-3.15 * above).exp();
            spread += shows * (-1.243 * above).exp();
            weight += shows;
        }
        if weight <= 0.0 {
            return None;
        }
        let much = 1.0 - (-4.93 * all).exp();
        // More of it goes on ahead than back.
        const AHEAD: f32 = 0.642;
        let square = AHEAD * AHEAD;
        let round = 1.0 + square - 2.0 * AHEAD * way.dot(toward);
        let ahead = (1.0 - square) / (round * round.sqrt());
        let (straight, spread) = (straight / weight, spread / weight);
        let thin = 1.0 + 1.64 * (-2.59 * all).exp();
        let sun = thin * (0.28 * ahead * straight + 0.094 * spread + 0.096);
        let light = (ambient + self.sun * sun) * much;
        Some((much * much, light * self.color))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn own_noises_stand_in_for_studios() {
        let own = Noises::own();
        let mean = |n: &Noise| n.data.iter().sum::<f32>() / n.data.len() as f32;
        assert!((mean(&own.shape) - 0.6).abs() < 0.05);
        assert!((mean(&own.detail) - 0.27).abs() < 0.03);
        assert!((own.shape.at(0.0, 0.3, 0.2) - own.shape.at(1.0, 0.3, 0.2)).abs() < 1e-3);
    }
}
