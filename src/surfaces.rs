// What the sides of plastic parts are covered with: its fine bumps, and the studs, inlets,
// crosses and both by turns that a SurfaceType puts on a side.

use crate::painter::Image;
use std::sync::OnceLock;

// The ways that a surface faces, x in alpha and y in green, and its shades, of which half is
// no change. Both are 2 studs wide and repeat.
pub struct Tiles {
    pub ways: Image,
    pub shades: Image,
}

const SIDE: usize = 128;

// The bumps of plastic: Studio's picture of them, or none without it.
pub fn grain() -> Option<&'static Image> {
    static GRAIN: OnceLock<Option<Image>> = OnceLock::new();
    let read = || open("normaldetail");
    GRAIN.get_or_init(read).as_ref()
}

fn open(name: &str) -> Option<Image> {
    let dir = crate::native::content()?.join("../PlatformContent/pc/textures/plastic");
    crate::painter::open(&dir.join(format!("{name}.dds"))).ok()
}

// Studs, crosses, inlets, and studs and inlets by turns: Studio's pictures, or some drawn
// alike without it.
pub fn tiles(kind: usize) -> Option<&'static Tiles> {
    static TILES: OnceLock<Vec<Tiles>> = OnceLock::new();
    let read = || {
        let (ways, shades) = (open("normal")?, open("diffuse")?);
        let part = |picture: &Image, i: usize| picture.part([0, i * 4 * SIDE, SIDE, SIDE]);
        (0..4)
            .map(|i| {
                Some(Tiles {
                    ways: part(&ways, i)?,
                    shades: part(&shades, i)?,
                })
            })
            .collect::<Option<Vec<Tiles>>>()
    };
    TILES
        .get_or_init(|| read().unwrap_or_else(|| (0..4).map(drawn).collect()))
        .get(kind)
}

// How something goes on between places a number of pixels apart.
fn between(list: &[f32], every: f32, at: f32) -> f32 {
    let at = (at / every).clamp(0.0, list.len() as f32 - 1.0);
    let i = (at as usize).min(list.len() - 2);
    list[i] + (list[i + 1] - list[i]) * (at - i as f32)
}

// By pixels from the middle of a stud, 64 to each: how far its side leans out, and its shade,
// and that of an inlet.
const LEANS: [f32; 9] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.1, 0.98, 0.5, 0.0];
const HIGH: [f32; 9] = [
    137.0, 137.0, 137.0, 137.0, 137.0, 137.0, 105.0, 122.0, 127.0,
];
const DEEP: [f32; 9] = [95.0, 95.0, 95.0, 95.0, 95.0, 90.0, 87.0, 122.0, 127.0];

fn drawn(kind: usize) -> Tiles {
    let (mut ways, mut shades) = (Vec::new(), Vec::new());
    for y in 0..SIDE {
        for x in 0..SIDE {
            let odd = (x / 64 + y / 64) % 2 == 1;
            let (a, b) = ((x % 64) as f32 - 31.5, (y % 64) as f32 - 31.5);
            let (lean, shade) = if kind == 1 {
                // A groove from corner to corner.
                let turn = if odd { -1.0 } else { 1.0 };
                let (across, along) = ((a - b * turn) / 2.0, (a + b * turn) / 2.0);
                let deep = between(&[0.5, 0.69, 0.69, 0.0], 2.0, across.abs());
                let ends = (30.0 - along.abs()).clamp(0.0, 1.0);
                let deep = -deep * across.signum() * ends;
                let shade = between(&[56.0, 90.0, 110.0, 127.0], 1.5, across.abs());
                let shade = 127.0 + (shade - 127.0) * ends;
                ((deep * 0.7, -deep * turn * 0.7), shade)
            } else {
                // A square whose corners are round.
                let (p, q) = (a.abs().max(10.0) - 10.0, b.abs().max(10.0) - 10.0);
                let far = (p * p + q * q).sqrt();
                let at = if far > 0.0 {
                    10.0 + far
                } else {
                    a.abs().max(b.abs())
                };
                let deep = kind == 2 || kind == 3 && odd;
                let lean = between(&LEANS, 2.5, at) * if deep { -1.0 } else { 1.0 };
                let far = far.max(1e-3);
                let lean = (p / far * a.signum() * lean, q / far * b.signum() * lean);
                (lean, between(if deep { &DEEP } else { &HIGH }, 2.5, at))
            };
            let byte = |v: f32| ((v + 1.0) * 127.5).round() as u8;
            ways.extend([0, byte(-lean.1), 0, byte(lean.0)]);
            shades.extend([shade as u8, shade as u8, shade as u8, 255]);
        }
    }
    Tiles {
        ways: Image::new(SIDE, SIDE, ways, true),
        shades: Image::new(SIDE, SIDE, shades, true),
    }
}
