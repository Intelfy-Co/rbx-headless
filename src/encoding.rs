// Byte work for EncodingService: Base64 with the standard alphabet and padding,
// the cryptographic hashes HashAlgorithm names and Zstandard frames, which
// record their decompressed size.
use mlua::{Buffer, Lua, Result, Table, Value};

const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
// Decompression refuses sizes over 1 GB, as Roblox documents.
const MAX_SIZE: u64 = 1 << 30;

pub fn base64(input: &[u8]) -> String {
    String::from_utf8(encode(input)).unwrap_or_default()
}
pub fn unbase64(text: &str) -> Option<Vec<u8>> {
    decode(text.as_bytes())
}

fn encode(input: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(input.len().div_ceil(3) * 4);
    for chunk in input.chunks(3) {
        let n = chunk.len();
        let word = (chunk[0] as u32) << 16
            | (*chunk.get(1).unwrap_or(&0) as u32) << 8
            | *chunk.get(2).unwrap_or(&0) as u32;
        for i in 0..4 {
            out.push(if i <= n {
                ALPHABET[(word >> (18 - 6 * i) & 63) as usize]
            } else {
                b'='
            });
        }
    }
    out
}

// Strict RFC 4648 decoding: whole 4-character groups, padding only at the end.
fn decode(input: &[u8]) -> Option<Vec<u8>> {
    if input.len() % 4 != 0 {
        return None;
    }
    let mut out = Vec::with_capacity(input.len() / 4 * 3);
    let groups = input.len() / 4;
    for (g, chunk) in input.chunks(4).enumerate() {
        let pad = chunk.iter().rev().take_while(|&&c| c == b'=').count();
        if pad > 2 || (pad > 0 && g + 1 != groups) {
            return None;
        }
        let mut word = 0u32;
        for &c in &chunk[..4 - pad] {
            let v = ALPHABET.iter().position(|&a| a == c)? as u32;
            word = word << 6 | v;
        }
        word <<= 6 * pad as u32;
        let bytes = [(word >> 16) as u8, (word >> 8) as u8, word as u8];
        out.extend_from_slice(&bytes[..3 - pad]);
    }
    Some(out)
}

fn hash(input: &[u8], algorithm: &str) -> Option<Vec<u8>> {
    use sha2::Digest;
    Some(match algorithm {
        "Blake2b" => blake2::Blake2b::<blake2::digest::consts::U32>::digest(input).to_vec(),
        "Blake3" => blake3::hash(input).as_bytes().to_vec(),
        "Md5" => md5::Md5::digest(input).to_vec(),
        "Sha1" => sha1::Sha1::digest(input).to_vec(),
        "Sha256" => sha2::Sha256::digest(input).to_vec(),
        _ => return None,
    })
}

// The size a Zstandard frame records, or None without one or past the limit.
fn frame_size(input: &[u8]) -> Option<u64> {
    match zstd::zstd_safe::get_frame_content_size(input) {
        Ok(Some(size)) if size <= MAX_SIZE => Some(size),
        _ => None,
    }
}

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    host.set(
        "base64Encode",
        lua.create_function(|lua, input: Buffer| lua.create_buffer(encode(&input.to_vec())))?,
    )?;
    host.set(
        "base64Decode",
        lua.create_function(|lua, input: Buffer| match decode(&input.to_vec()) {
            Some(bytes) => Ok(Value::Buffer(lua.create_buffer(bytes)?)),
            None => Ok(Value::Nil),
        })?,
    )?;
    host.set(
        "hashBytes",
        lua.create_function(|lua, (input, algorithm): (mlua::LuaString, String)| {
            match hash(&input.as_bytes(), &algorithm) {
                Some(bytes) => Ok(Value::String(lua.create_string(bytes)?)),
                None => Ok(Value::Nil),
            }
        })?,
    )?;
    host.set(
        "zstdCompress",
        lua.create_function(|lua, (input, level): (Buffer, i32)| {
            let bytes = zstd::bulk::compress(&input.to_vec(), level)
                .map_err(|e| mlua::Error::runtime(e.to_string()))?;
            lua.create_buffer(bytes)
        })?,
    )?;
    host.set(
        "zstdSize",
        lua.create_function(|_, input: Buffer| Ok(frame_size(&input.to_vec())))?,
    )?;
    // The decompressed bytes, or nil for data without a valid size or frame.
    host.set(
        "zstdDecompress",
        lua.create_function(|lua, input: Buffer| {
            let bytes = input.to_vec();
            let Some(size) = frame_size(&bytes) else {
                return Ok(Value::Nil);
            };
            match zstd::bulk::decompress(&bytes, size as usize) {
                Ok(out) if out.len() as u64 == size => Ok(Value::Buffer(lua.create_buffer(out)?)),
                _ => Ok(Value::Nil),
            }
        })?,
    )?;
    Ok(())
}
