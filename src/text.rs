// Unicode work for the utf8 library: normal forms and grapheme clusters.
use mlua::{Lua, LuaString, Result, Table};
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
    // The first and last byte, counted from 1, of each grapheme cluster that reaches
    // into a range of bytes, in one flat list. A byte that is not UTF-8 stands alone.
    host.set(
        "graphemes",
        lua.create_function(|_, (text, from, to): (LuaString, usize, usize)| {
            let bytes = text.as_bytes();
            let (mut spans, mut at) = (Vec::new(), 1);
            let mut push = |len: usize| {
                if at + len > from && at <= to {
                    spans.extend([at, at + len - 1]);
                }
                at += len;
            };
            for chunk in bytes.utf8_chunks() {
                for cluster in chunk.valid().graphemes(true) {
                    push(cluster.len());
                }
                for _ in chunk.invalid() {
                    push(1);
                }
            }
            Ok(spans)
        })?,
    )?;
    Ok(())
}
