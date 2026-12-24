// Shirts, pants and T-shirts: their pictures laid out as the bodies of characters take them.
use crate::painter::Image;
use mlua::{Lua, Result, Table};

// The corners of a triangle: where it goes on the picture made, in pixels from the top left,
// and where it's taken from, from 0 to 1.
type Piece = [[f32; 4]; 3];

// The pieces of one of the flat meshes that Studio brings for this, which lie with Y upward.
fn pieces(name: &str, h: f32) -> Option<Vec<Piece>> {
    let data = crate::scene::meshed(name)?;
    let at = |t: &[u8], i: usize| f32::from_le_bytes([0, 1, 2, 3].map(|k| t[i * 4 + k]));
    let one = |t: &[u8]| {
        [0, 1, 2].map(|k| {
            [
                at(t, k * 3),
                h - at(t, k * 3 + 1),
                at(t, 18 + k * 2),
                at(t, 19 + k * 2),
            ]
        })
    };
    Some(data.chunks(96).map(one).collect())
}

// Two triangles for a rectangle: left, top, right and bottom, first of where it goes.
fn sheet(q: &[f32; 8]) -> [Piece; 2] {
    let p = |i: usize, j: usize| [q[i], q[j], q[4 + i], q[4 + j]];
    [[p(0, 1), p(2, 1), p(2, 3)], [p(0, 1), p(2, 3), p(0, 3)]]
}

// Draws a picture over what is there, whose colors are already less by how much shows.
fn lay(out: &mut [[f32; 4]], w: usize, h: usize, pieces: &[Piece], from: &Image, tint: [f32; 3]) {
    let (wide, high) = (from.size().0 as f32, from.size().1 as f32);
    for [a, b, c] in pieces {
        let (dx, dy, ex, ey) = (b[0] - a[0], b[1] - a[1], c[0] - a[0], c[1] - a[1]);
        let all = dx * ey - dy * ex;
        if all.abs() < 1e-6 {
            continue;
        }
        let across = |k: usize, i: f32, j: f32| i * (b[k] - a[k]) + j * (c[k] - a[k]);
        let ends = |k: usize, most: usize| {
            let (lo, hi) = (a[k].min(b[k]).min(c[k]), a[k].max(b[k]).max(c[k]));
            let to = |v: f32| (v.max(0.0) as usize).min(most);
            to(lo.floor())..to(hi.ceil())
        };
        for y in ends(1, h) {
            for x in ends(0, w) {
                let (px, py) = (x as f32 + 0.5 - a[0], y as f32 + 0.5 - a[1]);
                let (i, j) = ((px * ey - py * ex) / all, (dx * py - dy * px) / all);
                if i < 0.0 || j < 0.0 || i + j > 1.0 {
                    continue;
                }
                let (u, v) = (a[2] + across(2, i, j), a[3] + across(3, i, j));
                let c = from.sample((u * wide) as f64, (v * high) as f64, 1.0, false, false);
                let part = c[3] as f32 / 255.0;
                let to = &mut out[y * w + x];
                for k in 0..3 {
                    to[k] = to[k] * (1.0 - part) + c[k] as f32 * tint[k] * part;
                }
                to[3] = to[3] * (1.0 - part) + 255.0 * part;
            }
        }
    }
}

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    // A picture of layers, each with a `picture`, a `tint` and either the `mesh` or the
    // `sheets` that lay it out, or nothing when Studio isn't there to bring the mesh.
    host.set(
        "dressed",
        lua.create_function(|_, (w, h, layers): (usize, usize, Vec<Table>)| {
            let mut out = vec![[0.0f32; 4]; w * h];
            for layer in layers {
                let picture = layer.get::<mlua::AnyUserData>("picture")?;
                let list = match layer.get::<Option<String>>("mesh")? {
                    Some(name) => match pieces(&name, h as f32) {
                        Some(list) => list,
                        None => return Ok(None),
                    },
                    None => {
                        let sheets: Vec<[f32; 8]> = layer.get("sheets")?;
                        sheets.iter().flat_map(sheet).collect()
                    }
                };
                let tint = layer.get("tint")?;
                lay(&mut out, w, h, &list, &*picture.borrow::<Image>()?, tint);
            }
            let data = out.iter().flat_map(|c| c.map(|v| v.round() as u8));
            Ok(Some(Image::new(w, h, data.collect(), true)))
        })?,
    )
}
