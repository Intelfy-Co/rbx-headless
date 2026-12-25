//! Terrain voxels of a place saved with Expanded Terrain: the entries of
//! `Terrain.VoxelGridAssetContentMap`. Roblox does not document them. This was worked out
//! from the places in tests/fixtures/terrain, whose cells Studio wrote and read back.
//!
//! An entry's key, such as `L3;-1,0,0;N4`, names a chunk by its level and its place in
//! chunks. The entries of level 3 hold the cells of four studs, those of level 7 only
//! coarser copies of them. An entry is `VXFG`, a version of 2 in two bytes, seven bytes that
//! repeat the key, then how many channels there are and their names, each after its length.
//! Nodes follow up to the end. A node has a level, three coordinates in nodes of its level
//! and its number of channels, a byte each. A chunk of level 3 is 128 cells wide, and its
//! nodes of level 3 are 16. Those of lower levels cover twice the width each, with
//! averages of the cells below, which their channels say with a kind of 2.
//!
//! A channel has its kind, four times its number, an encoding and a count of bricks, a
//! byte each. A brick is 2³ cells of a byte each, Z first, then Y, then X. The encoding
//! holds the width of an index in its upper five bits. After the bricks comes an index for
//! each of the node's 8³ places, Z first, then X, then Y, from the lowest bit up. A
//! channel with one brick everywhere has an encoding of 1, a count of 0 and that brick.

use crate::smoothgrid::Cell;
use anyhow::{Context, Result, bail, ensure};

const NODE: i32 = 16;
const CHUNK: i32 = 128;
// Studio refuses chunks past 2^23 studs.
const FARTHEST: i32 = (1 << 23) / (CHUNK * 4);
const WATER: u8 = 1;

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn take(&mut self, n: usize) -> Result<&'a [u8]> {
        let (some, rest) = self.0.split_at_checked(n).context("truncated")?;
        self.0 = rest;
        Ok(some)
    }
    fn bytes<const N: usize>(&mut self) -> Result<[u8; N]> {
        Ok(self.take(N)?.try_into()?)
    }
}

/// The place in chunks that a key names, or None for the coarser copies.
fn chunk(key: &str) -> Result<Option<[i32; 3]>> {
    let mut parts = key.split(';');
    let (level, at, size) = (parts.next(), parts.next(), parts.next());
    let level: u8 = (level.and_then(|l| l.strip_prefix('L')))
        .and_then(|l| l.parse().ok())
        .with_context(|| format!("unknown entry {key}"))?;
    ensure!(size == Some("N4") && level >= 3, "unknown entry {key}");
    if level > 3 {
        return Ok(None);
    }
    let at = (at.unwrap_or_default().split(','))
        .map(|v| v.parse().ok().filter(|v: &i32| v.abs() <= FARTHEST))
        .collect::<Option<Vec<i32>>>()
        .and_then(|v| v.try_into().ok())
        .with_context(|| format!("unknown entry {key}"))?;
    Ok(Some(at))
}

/// The bricks of a channel and the one at each of the node's places.
type Channel<'a> = (&'a [u8], Vec<usize>);

fn channel<'a>(from: &mut Reader<'a>, encoding: u8, count: u8) -> Result<Channel<'a>> {
    if (encoding, count) == (1, 0) {
        return Ok((from.take(8)?, vec![0; 512]));
    }
    let width = usize::from(encoding >> 3);
    ensure!(
        encoding & 7 == 0 && (1..=8).contains(&width) && count > 0,
        "unknown encoding {encoding} of {count} bricks"
    );
    let bricks = from.take(8 * usize::from(count))?;
    let bits = from.take(64 * width)?;
    let index = |i: usize| {
        (0..width).fold(0, |n, b| {
            let bit = i * width + b;
            n | usize::from(bits[bit / 8] >> (bit % 8) & 1) << b
        })
    };
    let places: Vec<usize> = (0..512).map(index).collect();
    ensure!(
        places.iter().all(|i| *i < usize::from(count)),
        "a brick is missing"
    );
    Ok((bricks, places))
}

/// Calls `each(x, y, z, cell)` for every cell of the entries that is not empty air, in
/// cell coordinates, with cells as `smoothgrid::decode` gives them.
pub fn decode<'a>(
    entries: impl IntoIterator<Item = (&'a str, &'a [u8])>,
    mut each: impl FnMut(i32, i32, i32, Cell),
) -> Result<()> {
    for (key, data) in entries {
        let Some(chunk) = chunk(key)? else { continue };
        let mut from = Reader(data);
        ensure!(from.take(4)? == b"VXFG", "{key} is no voxel grid");
        let version = u16::from_le_bytes(from.bytes()?);
        ensure!(version == 2, "unknown version {version} of voxel grids");
        from.take(7)?;
        let [channels] = from.bytes()?;
        let mut names = vec![];
        for _ in 0..channels {
            let [length] = from.bytes()?;
            names.push(from.take(length.into())?);
        }
        let number = |name: &str| names.iter().position(|n| *n == name.as_bytes());
        let wanted = ["SolidMaterial", "SolidOccupancy", "LiquidOccupancy"].map(number);
        while !from.0.is_empty() {
            let [level, x, y, z, count] = from.bytes()?;
            let mut found: [Option<Channel>; 3] = [None, None, None];
            for _ in 0..count {
                let [kind, four, encoding, bricks] = from.bytes()?;
                let read = channel(&mut from, encoding, bricks)?;
                match kind {
                    0 if level == 3 => {}
                    2 => continue,
                    _ => bail!("unknown node of level {level} and kind {kind}"),
                }
                let slot = wanted
                    .iter()
                    .position(|w| *w == Some(usize::from(four / 4)));
                if let Some(slot) = slot {
                    found[slot] = Some(read);
                }
            }
            if found.iter().all(Option::is_none) {
                continue;
            }
            ensure!(x.max(y).max(z) < 8, "a node lies outside its chunk");
            let node = [x, y, z].map(i32::from);
            let value = |slot: usize, place: usize, cell: usize| {
                (found[slot].as_ref())
                    .map_or(0, |(bricks, places)| bricks[places[place] * 8 + cell])
            };
            for i in 0..4096 {
                let (place, cell) = (i / 8, i % 8);
                let [material, solid, liquid] = [0, 1, 2].map(|slot| value(slot, place, cell));
                // Studio saves 0.25, 0.5 and 0.75 of solid as 63, 127 and 191, and of water
                // as 64, 128 and 192.
                let water = match liquid {
                    255 => 1.,
                    l => f32::from(l) / 256.,
                };
                let cell_ = match material {
                    0 if liquid == 0 => continue,
                    0 => Cell {
                        material: WATER,
                        solid: water,
                        water: 0.,
                    },
                    m => Cell {
                        material: m,
                        solid: (f32::from(solid) + 1.) / 256.,
                        water,
                    },
                };
                let bit = |n: usize, by: usize| (n >> by & 1) as i32;
                let eight = |n: usize, by: usize| (n >> by & 7) as i32;
                let within = [
                    eight(place, 3) * 2 + bit(cell, 2),
                    eight(place, 6) * 2 + bit(cell, 1),
                    eight(place, 0) * 2 + bit(cell, 0),
                ];
                let [x, y, z] =
                    std::array::from_fn(|a| chunk[a] * CHUNK + node[a] * NODE + within[a]);
                each(x, y, z, cell_);
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(nodes: &[u8]) -> Vec<u8> {
        let mut out = b"VXFG\x02\0\0\0\0\0\0\0\xe0\x03".to_vec();
        for name in ["SolidMaterial", "SolidOccupancy", "LiquidOccupancy"] {
            out.push(name.len() as u8);
            out.extend(name.as_bytes());
        }
        out.extend(nodes);
        out
    }
    fn cells(key: &str, data: &[u8]) -> Result<Vec<(i32, i32, i32, Cell)>> {
        let mut out = vec![];
        decode([(key, data)], |x, y, z, c| out.push((x, y, z, c)))?;
        Ok(out)
    }

    #[test]
    fn reads_bricks_and_refuses_what_it_does_not_know() {
        // A node at (1, 0, 0) of chunk (-1, 0, 0) that is all Grass, but for the first brick
        // along X of its second place along X, which has a cell of Slate.
        let mut node = vec![3, 1, 0, 0, 3, 0, 0, 8, 2];
        node.extend([2; 8]);
        node.extend([2, 2, 2, 2, 3, 2, 2, 2]);
        let mut places = [0; 64];
        places[1] = 1;
        node.extend(places);
        node.extend([0, 4, 1, 0]);
        node.extend([255; 8]);
        node.extend([0, 8, 1, 0]);
        node.extend([0; 8]);
        let data = entry(&node);
        let all = cells("L3;-1,0,0;N4", &data).unwrap();
        assert_eq!(all.len(), 4096);
        let slate: Vec<_> = all.iter().filter(|c| c.3.material == 3).collect();
        let full = Cell {
            material: 3,
            solid: 1.,
            water: 0.,
        };
        assert_eq!(slate, [&(-128 + 16 + 3, 0, 0, full)]);
        assert_eq!(crate::smoothgrid::MATERIALS[3], "Slate");
        assert!(cells("L7;-1,0,0;N4", &data).unwrap().is_empty());
        for key in ["L3;-1,0,0;N5", "L3;-1,0;N4", "L3;99999,0,0;N4", "0"] {
            assert!(cells(key, &data).is_err(), "{key}");
        }
        assert!(cells("L3;0,0,0;N4", &data[..data.len() - 1]).is_err());
        assert!(cells("L3;0,0,0;N4", b"VXFG\x03\0").is_err());
    }
}
