// The collision hulls Studio saves in a part's PhysicalConfigData, for unions and
// MeshParts: "CSGPHS", version 8, a collision fidelity, then zstd over a header with the
// bounds, an optional block, the hulls' connectivity and every hull's vertices as f32s.
// Roblox does not document it; this was read from the files in tests/fixtures/unions.
// A hull's connectivity is a walk over its triangles in the Edgebreaker code: from the
// first triangle on, a triangle with a new vertex is one bit and the others three. The
// walk splits at some and closes at others, and where it closes the last time the hull
// ends. That gives each hull's number of vertices, which is all that is needed here.
use glam::DVec3;

const HEADER: usize = 60;
const LARGEST: usize = 16 << 20;

// The fidelity a payload was saved for, as the name of a CollisionFidelity item.
pub fn fidelity(data: &[u8]) -> Option<&'static str> {
    if data.get(..6)? != b"CSGPHS" {
        return None;
    }
    if data.get(10..)? == b"BLOCK" {
        return Some("Box");
    }
    match (data.get(6..10)?, data.get(10)?) {
        ([8, 0, 0, 0], 1) => Some("Hull"),
        ([8, 0, 0, 0], 3) => Some("PreciseConvexDecomposition"),
        ([8, 0, 0, 0], 2 | 6) => Some("Default"),
        _ => None,
    }
}

pub fn decode(data: &[u8]) -> Option<Vec<Vec<DVec3>>> {
    if matches!(fidelity(data)?, "Box") {
        return None;
    }
    let packed = data.get(12..)?;
    let size = zstd::zstd_safe::get_frame_content_size(packed).ok()??;
    if size > LARGEST as u64 {
        return None;
    }
    let raw = zstd::bulk::decompress(packed, size as usize).ok()?;
    let word = |i: usize| {
        Some(u32::from_le_bytes(
            raw.get(i * 4..i * 4 + 4)?.try_into().ok()?,
        ))
    };
    let [count, vertices, triangles, most] =
        [word(0)?, word(1)?, word(2)?, word(3)?].map(|n| n as usize);
    let at = HEADER.checked_add(word(5)? as usize)?;
    let bits = Bits {
        words: raw.get(at..at.checked_add(word(7)? as usize)?)?,
        count: word(6)? as usize,
    };
    let at = at + bits.words.len();
    let bytes = raw.get(at..at.checked_add(vertices.checked_mul(12)?)?)?;
    // Each hull is closed: twice its vertices less four triangles.
    if count == 0 || triangles + 4 * count != 2 * vertices {
        return None;
    }
    let points: Vec<DVec3> = bytes
        .chunks_exact(12)
        .map(|c| {
            let f = |i: usize| f64::from(f32::from_le_bytes(c[i..i + 4].try_into().unwrap()));
            DVec3::new(f(0), f(4), f(8))
        })
        .collect();
    if !points.iter().all(|p| p.is_finite()) {
        return None;
    }
    let lengths = bits.hulls(count)?;
    if lengths.iter().sum::<usize>() != points.len() || lengths.iter().max() != Some(&most) {
        return None;
    }
    let mut left = points.as_slice();
    let hulls = lengths
        .into_iter()
        .map(|n| {
            let (hull, rest) = left.split_at(n);
            left = rest;
            hull.to_vec()
        })
        .collect();
    Some(hulls)
}

// Bits from the top of each 32-bit word, the last word holding only those left.
struct Bits<'a> {
    words: &'a [u8],
    count: usize,
}
impl Bits<'_> {
    fn get(&self, i: usize) -> Option<bool> {
        let start = i / 32 * 32;
        let held = self.count.checked_sub(start)?.min(32);
        let bytes = self.words.get(start / 8..start / 8 + 4)?;
        let word = u32::from_le_bytes(bytes.try_into().ok()?);
        Some(word >> held.checked_sub(i - start + 1)? & 1 == 1)
    }
    // The number of vertices of each of `count` hulls.
    fn hulls(&self, count: usize) -> Option<Vec<usize>> {
        let mut at = 0;
        let mut out = vec![];
        for _ in 0..count {
            let (mut vertices, mut open) = (3, 0);
            loop {
                if !self.get(at)? {
                    vertices += 1;
                    at += 1;
                    continue;
                }
                let turn = (self.get(at + 1)?, self.get(at + 2)?);
                at += 3;
                match turn {
                    (false, false) => open += 1,
                    (true, true) if open == 0 => break,
                    (true, true) => open -= 1,
                    _ => {}
                }
            }
            out.push(vertices);
        }
        (at == self.count).then_some(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // Two tetrahedra, with a block between the header and the connectivity, saved as a
    // Default of the kind older files hold.
    #[test]
    fn hulls_end_where_their_walk_closes() {
        let points: Vec<[f32; 3]> = [0., 5.]
            .iter()
            .flat_map(|x| [[*x, 0., 0.], [x + 1., 0., 0.], [*x, 1., 0.], [*x, 0., 1.]])
            .collect();
        // A new vertex, a triangle to the right, and the last one: 0 101 111.
        let walks: u32 = 0b0101111_0101111;
        let mut raw = vec![0; HEADER];
        for (i, n) in [2u32, 8, 8, 4, 4, 12, 14, 4, 96].iter().enumerate() {
            raw[i * 4..i * 4 + 4].copy_from_slice(&n.to_le_bytes());
        }
        raw.extend([9; 12]);
        raw.extend(walks.to_le_bytes());
        raw.extend(points.iter().flatten().flat_map(|v| v.to_le_bytes()));
        let mut data = b"CSGPHS\x08\0\0\0\x02\0".to_vec();
        data.extend(zstd::bulk::compress(&raw, 3).unwrap());
        assert_eq!(fidelity(&data), Some("Default"));
        let hulls = decode(&data).unwrap();
        assert_eq!(hulls.iter().map(Vec::len).collect::<Vec<_>>(), [4, 4]);
        assert_eq!(hulls[1][0], DVec3::new(5., 0., 0.));
    }
}
