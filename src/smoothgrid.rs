//! Terrain voxels saved in a place: the `Terrain.SmoothGrid` blob. Roblox does not
//! document it. This decoder is ported from rbx-dom pull request #444
//! (https://github.com/rojo-rbx/rbx-dom/pull/444, MIT licensed, by checkraisefold
//! and the rbx-dom contributors), whose docs/smooth-grid.md specifies the format,
//! worked out from places Studio saved.
//!
//! The blob is a version byte (1) and log2 of the chunk size (5), then chunks of
//! 32³ four-stud cells. Each chunk starts with its offset from the last, in chunks,
//! as three big-endian i32s with their bytes interleaved, then run-length encoded
//! cells in Y, Z, X order. A cell's flag byte holds its material in the low six
//! bits, then whether an occupancy byte follows (else the cell is full), then
//! whether a count byte follows: the count of extra cells in the run, or 0 for a
//! single cell with a water occupancy byte, as shorelines save water beside a solid.

use anyhow::{Context, Result, bail, ensure};

/// Terrain materials by their index in the blob.
pub const MATERIALS: [&str; 23] = [
    "Air",
    "Water",
    "Grass",
    "Slate",
    "Concrete",
    "Brick",
    "Sand",
    "WoodPlanks",
    "Rock",
    "Glacier",
    "Snow",
    "Sandstone",
    "Mud",
    "Basalt",
    "Ground",
    "CrackedLava",
    "Asphalt",
    "Cobblestone",
    "Ice",
    "LeafyGrass",
    "Salt",
    "Limestone",
    "Pavement",
];
const SIDE: i32 = 32;
const CELLS: i32 = SIDE * SIDE * SIDE;
// Studio refuses chunks past 2^23 studs.
const MAX_CHUNK: i32 = (1 << 23) / (SIDE * 4);

/// A saved cell: its material's index in `MATERIALS`, or its slot, and its solid and water
/// occupancies from 0 to 1.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Cell {
    pub material: u8,
    pub solid: f32,
    pub water: f32,
}

/// A saved slot: its number, color, `Enum.Material` value and the name of its variant.
pub type Slot = (u32, [u8; 3], u32, String);
/// The slots of terrain saved in a place, `Terrain.Materials`: a version of 1, how many
/// there are, and for each its number, color and material and the length and letters of
/// its variant's name. All numbers have four bytes, the color three.
pub fn slots(blob: &[u8]) -> Result<Vec<Slot>> {
    let mut left = blob;
    let mut take = |n: usize| {
        let (some, rest) = (left.split_at_checked(n)).context("the material slots end early")?;
        left = rest;
        Ok::<_, anyhow::Error>(some)
    };
    let number = |b: &[u8]| b.iter().rev().fold(0u32, |n, b| n << 8 | u32::from(*b));
    let version = number(take(4)?);
    if version != 1 {
        bail!("unknown version {version} of material slots")
    }
    let count = number(take(4)?);
    let mut out = vec![];
    for _ in 0..count {
        let slot = number(take(4)?);
        let color = take(3)?;
        let color = [color[0], color[1], color[2]];
        let base = number(take(4)?);
        let length = number(take(4)?) as usize;
        let name = String::from_utf8_lossy(take(length)?).into_owned();
        if slot > 63 {
            bail!("unknown material slot {slot}")
        }
        out.push((slot, color, base, name));
    }
    Ok(out)
}

// An occupancy byte b means (b + 1) / 256: Studio saves 0.25, 0.5 and 0.75 as 63,
// 127 and 191 and reads them back exactly (tests/fixtures/terrain).
fn level(byte: u8) -> f32 {
    (f32::from(byte) + 1.) / 256.
}

/// Calls `each(x, y, z, cell)` for every cell that is not empty air, in cell
/// coordinates: cell (0, 0, 0) spans the origin to (4, 4, 4).
pub fn decode(blob: &[u8], mut each: impl FnMut(i32, i32, i32, Cell)) -> Result<()> {
    let mut at = 0;
    let mut next = || -> Result<u8> {
        let byte = *blob.get(at).ok_or_else(|| anyhow::anyhow!("truncated"))?;
        at += 1;
        Ok(byte)
    };
    let header = (next()?, next()?);
    ensure!(
        header == (1, 5),
        "expected version 1 and chunk size 5, got version {} and size {}",
        header.0,
        header.1
    );
    let mut chunk = [0i32; 3];
    let mut start = 2;
    while start < blob.len() {
        ensure!(blob.len() >= start + 12, "truncated");
        for (axis, value) in chunk.iter_mut().enumerate() {
            let bytes: [u8; 4] = std::array::from_fn(|b| blob[start + axis + 3 * b]);
            *value = value
                .checked_add(i32::from_be_bytes(bytes))
                .filter(|v| v.abs() <= MAX_CHUNK)
                .ok_or_else(|| anyhow::anyhow!("chunk out of range"))?;
        }
        let mut at = start + 12;
        let mut next = || -> Result<u8> {
            let byte = *blob.get(at).ok_or_else(|| anyhow::anyhow!("truncated"))?;
            at += 1;
            Ok(byte)
        };
        let mut index = 0;
        while index < CELLS {
            let flag = next()?;
            let material = flag & 0x3f;
            let solid = if flag & 0x40 != 0 { level(next()?) } else { 1. };
            let (mut run, mut water) = (1, 0.);
            if flag & 0x80 != 0 {
                match next()? {
                    0 => water = level(next()?),
                    count => run += i32::from(count),
                }
            }
            ensure!(index + run <= CELLS, "a run overflows its chunk");
            let cell = Cell {
                material,
                solid,
                water,
            };
            if material != 0 || water > 0. {
                for i in index..index + run {
                    each(
                        chunk[0] * SIDE + i % SIDE,
                        chunk[1] * SIDE + i / (SIDE * SIDE),
                        chunk[2] * SIDE + i / SIDE % SIDE,
                        cell,
                    );
                }
            }
            index += run;
        }
        start = at;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    // The blob rbx-dom's tests check against a place Roblox loaded: chunks (0, 0, 0)
    // and (1, 0, 0), each with full Water and Pavement cells at its first two cells.
    fn confirmed() -> Vec<u8> {
        let mut blob = vec![1, 5];
        for offset in [0, 1] {
            blob.extend([0; 9]);
            blob.extend([offset, 0, 0]);
            blob.extend([0x01, 0x16]);
            for _ in 0..127 {
                blob.extend([0x80, 0xff]);
            }
            blob.extend([0x80, 0xfd]);
        }
        blob
    }

    fn cells(blob: &[u8]) -> Result<Vec<(i32, i32, i32, Cell)>> {
        let mut out = Vec::new();
        decode(blob, |x, y, z, c| out.push((x, y, z, c)))?;
        Ok(out)
    }

    #[test]
    fn decodes_chunks_runs_occupancy_and_water() {
        let full = |material| Cell {
            material,
            solid: 1.,
            water: 0.,
        };
        assert_eq!(
            cells(&confirmed()).unwrap(),
            [
                (0, 0, 0, full(1)),
                (1, 0, 0, full(22)),
                (32, 0, 0, full(1)),
                (33, 0, 0, full(22)),
            ]
        );
        // A chunk at -1 on Z: a run of three Grass cells at half occupancy, a Sand
        // cell beside water, then air.
        let mut blob = vec![1, 5];
        blob.extend([0, 0, 0xff, 0, 0, 0xff, 0, 0, 0xff, 0, 0, 0xff]);
        blob.extend([0xc2, 0x80, 2, 0x86, 0, 51]);
        let mut left = CELLS - 4;
        while left > 0 {
            let run = left.min(256);
            blob.extend([0x80, (run - 1) as u8]);
            left -= run;
        }
        let half = 129. / 256.;
        let grass = Cell {
            material: 2,
            solid: half,
            water: 0.,
        };
        let sand = Cell {
            material: 6,
            solid: 1.,
            water: 52. / 256.,
        };
        assert_eq!(
            cells(&blob).unwrap(),
            [
                (0, 0, -32, grass),
                (1, 0, -32, grass),
                (2, 0, -32, grass),
                (3, 0, -32, sand),
            ]
        );
        assert!(cells(&[1, 5]).unwrap().is_empty());
    }

    #[test]
    fn rejects_unknown_headers_and_short_blobs() {
        assert!(cells(&[2, 5]).is_err());
        assert!(slots(&[1, 0, 0, 0, 1, 0, 0, 0, 9]).is_err());
        let blob = confirmed();
        assert!(cells(&blob[..blob.len() - 1]).is_err());
    }
}
