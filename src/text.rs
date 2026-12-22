// Unicode work for the utf8 library: normal forms and grapheme clusters.
use mlua::{Error, Lua, LuaString, Result, Table};
use unicode_normalization::UnicodeNormalization;
use unicode_segmentation::UnicodeSegmentation;

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    // The text in Normal Form C or D, or nil when it is not UTF-8.
    host.set(
        "normalizeText",
        lua.create_function(|_, (text, compose): (LuaString, bool)| {
            Ok(std::str::from_utf8(&text.as_bytes()).ok().map(|text| {
                if compose {
                    text.nfc().collect::<String>()
                } else {
                    text.nfd().collect()
                }
            }))
        })?,
    )?;
    // The first and last byte of each grapheme cluster between two bytes, counted
    // from 1, in one flat list, or nil when the text there is not UTF-8.
    host.set(
        "graphemes",
        lua.create_function(|_, (text, from, to): (LuaString, usize, usize)| {
            let bytes = text.as_bytes();
            let part = bytes
                .get(from.saturating_sub(1)..to)
                .ok_or_else(|| Error::runtime("out of range"))?;
            Ok(std::str::from_utf8(part).ok().map(|part| {
                part.grapheme_indices(true)
                    .flat_map(|(at, cluster)| [from + at, from + at + cluster.len() - 1])
                    .collect::<Vec<_>>()
            }))
        })?,
    )?;
    Ok(())
}
