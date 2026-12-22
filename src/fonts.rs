// Text measuring with the widths Studio gives. fonts.bin holds, for each face of the
// font families Studio ships, the advance of 375 characters and the kerning between
// the printable ASCII ones, curly quotes, dashes and the ellipsis, in the font's own
// units. They were measured in Studio through TextService:GetTextBoundsAsync. The file
// is a zstd frame of little-endian numbers: how many faces, characters and kerned
// characters there are, the characters, the kerned ones, each face's family, weight,
// style and line height, then each face's advances and its square of kerning.
use mlua::{Lua, Result, Table};
use std::collections::HashMap;
use std::sync::OnceLock;
use unicode_normalization::UnicodeNormalization;
use unicode_segmentation::UnicodeSegmentation;

struct Face {
    height: f64,
    advances: Vec<u16>,
    kerning: Vec<i16>,
}

struct Fonts {
    chars: HashMap<char, usize>,
    kerned: HashMap<char, usize>,
    faces: Vec<Face>,
    names: HashMap<(String, u16, bool), usize>,
}

fn fonts() -> &'static Fonts {
    static FONTS: OnceLock<Fonts> = OnceLock::new();
    FONTS.get_or_init(|| {
        let data = zstd::decode_all(&include_bytes!("fonts.bin")[..]).expect("fonts.bin is whole");
        let mut at = 0;
        let mut take = |n: usize| {
            at += n;
            &data[at - n..at]
        };
        let short = |b: &[u8]| u16::from_le_bytes([b[0], b[1]]);
        let (count, width, square) = (
            short(take(2)) as usize,
            short(take(2)) as usize,
            short(take(2)) as usize,
        );
        let table = |b: &[u8]| -> HashMap<char, usize> {
            b.chunks(4)
                .enumerate()
                .filter_map(|(i, b)| {
                    let code = u32::from_le_bytes([b[0], b[1], b[2], b[3]]);
                    Some((char::from_u32(code)?, i))
                })
                .collect()
        };
        let chars = table(take(width * 4));
        let kerned = table(take(square * 4));
        let mut names = HashMap::new();
        let mut heights = Vec::new();
        for i in 0..count {
            let len = take(1)[0] as usize;
            let family = String::from_utf8_lossy(take(len)).to_lowercase();
            let weight = short(take(2));
            let italic = take(1)[0] == 1;
            heights.push(short(take(2)) as f64);
            names.insert((family, weight, italic), i);
        }
        let faces = heights
            .into_iter()
            .map(|height| Face {
                height,
                advances: take(width * 2).chunks(2).map(short).collect(),
                kerning: take(square * square * 2)
                    .chunks(2)
                    .map(|b| i16::from_le_bytes([b[0], b[1]]))
                    .collect(),
            })
            .collect();
        Fonts {
            chars,
            kerned,
            faces,
            names,
        }
    })
}

impl Fonts {
    // Studio uses the Regular face for a light weight that a family lacks and the Bold
    // one for a heavy weight, and an upright face when it has no italic.
    fn find(&self, family: &str, weight: u16, italic: bool) -> Option<usize> {
        let near = if weight <= 500 { 400 } else { 700 };
        [
            (weight, italic),
            (near, italic),
            (near, false),
            (400, false),
        ]
        .into_iter()
        .find_map(|(weight, italic)| {
            self.names
                .get(&(family.to_string(), weight, italic))
                .copied()
        })
    }

    // A character that was not measured takes the width of one like it.
    fn index(&self, c: char) -> Option<usize> {
        let like = match c as u32 {
            0x00AD | 0x0300..=0x036F | 0x200B..=0x200F | 0xFE00..=0xFE0F | 0x1F3FB..=0x1F3FF => {
                return None;
            }
            0..=0x1F => return None,
            _ if self.chars.contains_key(&c) => c,
            0x0370..=0x03FF if c.is_uppercase() => '\u{39F}',
            0x0370..=0x03FF => '\u{3B1}',
            0x0400..=0x052F if c.is_uppercase() => 'H',
            0x0400..=0x052F => '\u{438}',
            0x0590..=0x05FF => '\u{5D0}',
            0x0600..=0x06FF => '\u{627}',
            0x0900..=0x097F => '\u{905}',
            0x0E00..=0x0E7F => '\u{E01}',
            0x3040..=0x30FF => '\u{3042}',
            0xAC00..=0xD7AF => '\u{AC00}',
            0x2E80..=0x9FFF | 0xF900..=0xFAFF | 0xFF00..=0xFFEF => '\u{4E2D}',
            0x2600..=0x27BF | 0x1F000.. => '\u{1F600}',
            0x2190..=0x25FF => '\u{2192}',
            _ => 'n',
        };
        self.chars
            .get(&like)
            .or_else(|| self.chars.get(&'O'))
            .copied()
    }
}

struct Run {
    text: String,
    face: usize,
    // The height of a line, and the size its glyphs are scaled to.
    line: f64,
    scale: f64,
}

struct Glyph {
    width: f64,
    line: f64,
    space: bool,
    newline: bool,
}

fn glyphs(runs: &[Run]) -> Vec<Glyph> {
    let fonts = fonts();
    let mut out: Vec<Glyph> = Vec::new();
    for run in runs {
        let face = &fonts.faces[run.face];
        // Advances are rounded to a 128th of a pixel.
        let pixels = |units: f64| (units * run.scale / face.height * 128.0).round() / 128.0;
        let mut last = None;
        for cluster in run.text.graphemes(true) {
            let c = cluster.chars().next().unwrap_or(' ');
            let mut glyph = Glyph {
                width: 0.0,
                line: run.line,
                space: matches!(c, ' ' | '\t' | '\u{3000}'),
                newline: matches!(c, '\n' | '\r' | '\u{2028}' | '\u{2029}'),
            };
            let index = fonts.index(c);
            if c == '\t' {
                // A tab is four spaces, each rounded to half a pixel.
                let space = face.advances[0] as f64 * run.scale / face.height;
                glyph.width = 2.0 * (space * 2.0).round();
            } else if let Some(i) = index {
                glyph.width = pixels(face.advances[i] as f64);
            }
            // An accented letter is kerned as the letter without its accent.
            let kerned = c.nfd().next().and_then(|c| fonts.kerned.get(&c)).copied();
            if let (Some(l), Some(r), Some(before)) = (last, kerned, out.last_mut()) {
                let kern = face.kerning[l * fonts.kerned.len() + r];
                if kern != 0 {
                    before.width += pixels(kern as f64);
                }
            }
            last = kerned;
            out.push(glyph);
        }
    }
    out
}

struct Line {
    start: usize,
    width: f64,
    height: f64,
}

struct Lines {
    lines: Vec<Line>,
    broken: bool,
}

// The width between two places in a text laid end to end. Roblox puts both at the
// nearest half pixel, so a line's width depends a little on where it starts.
fn between(from: f64, to: f64) -> f64 {
    let half = |x: f64| (x * 2.0 + 0.5).floor() / 2.0;
    half(to) - half(from)
}

// Lines break after spaces, which hang past the limit, and within a word only when it
// is wider than a whole line.
fn lines(glyphs: &[Glyph], limit: f64, height: f64) -> Lines {
    let mut out = Lines {
        lines: Vec::new(),
        broken: false,
    };
    // Where each character starts.
    let mut places = vec![0.0];
    for g in glyphs {
        places.push(places[places.len() - 1] + g.width);
    }
    let wide = |from: usize, to: usize| between(places[from], places[to]);
    // Fresh is a paragraph's start, and forced a line one character already overfills.
    // Stop is where the line's last word ends: a wrapped line leaves out the spaces
    // after it.
    let (mut fresh, mut forced) = (true, false);
    let (mut at, mut start, mut stop) = (0, 0, 0);
    macro_rules! end {
        ($to:expr) => {{
            let to: usize = $to;
            let tall = glyphs[start..at].iter().fold(0.0f64, |a, g| a.max(g.line));
            out.lines.push(Line {
                start,
                width: wide(start, to),
                height: if tall > 0.0 { tall } else { height },
            });
        }};
    }
    while at < glyphs.len() {
        if glyphs[at].newline {
            end!(if stop > at { stop } else { at });
            at += 1;
            (start, stop) = (at, at);
            (fresh, forced) = (true, false);
            continue;
        }
        if glyphs[at].space {
            let alone = start == at && glyphs[at..].iter().all(|g| g.space);
            if wide(start, at + 1) <= limit || forced || alone {
                at += 1;
                continue;
            }
            let kept = if forced { at } else { stop.max(start) };
            while at < glyphs.len() && glyphs[at].space {
                at += 1;
            }
            end!(kept);
            if at < glyphs.len() && glyphs[at].newline {
                at += 1;
                fresh = true;
            } else if at < glyphs.len() {
                fresh = false;
            } else {
                return out;
            }
            forced = false;
            (start, stop) = (at, at);
            continue;
        }
        let word = at;
        let mut to = at;
        while to < glyphs.len() && !glyphs[to].space && !glyphs[to].newline {
            to += 1;
        }
        // A word that does not fit starts a line of its own, unless it would pass the
        // limit there at the same character or before: then it is broken where it is.
        let moves = word > start && wide(start, to) > limit && {
            let past = (word..to).find(|&i| wide(start, i + 1) > limit);
            past.is_some_and(|i| i == word || wide(word, i + 1) <= limit)
        };
        if moves {
            end!(if forced { word } else { stop.max(start) });
            fresh = false;
            forced = false;
            start = word;
        }
        if wide(start, to) <= limit {
            forced = false;
        } else {
            out.broken = true;
            while at < to {
                if wide(start, at + 1) > limit && (at > start || fresh) {
                    end!(at);
                    start = at;
                }
                fresh = false;
                forced = wide(start, at + 1) > limit;
                at += 1;
            }
        }
        (at, stop) = (to, to);
        fresh = false;
    }
    end!(at);
    out
}

// The width of a line cut to fit with an ellipsis: after the last whole word that
// leaves room for it, or within a word when not even one does. A cut of 2 is made anywhere, after a
// space too.
fn shortened(runs: &[Run], glyphs: &[Glyph], width: f64, cut: u8) -> f64 {
    let fonts = fonts();
    let Some(run) = runs.first() else { return 0.0 };
    let face = &fonts.faces[run.face];
    let dots = face.advances[fonts.chars[&'\u{2026}']] as f64 * run.scale / face.height;
    let dots = (dots * 128.0).round() / 128.0;
    let (mut reach, mut best, mut word) = (0.0, None, None);
    for (i, g) in glyphs.iter().enumerate() {
        if g.newline || reach + dots > width {
            break;
        }
        if i > 0 && (cut == 2 || !glyphs[i - 1].space) {
            best = Some(reach);
            if g.space {
                word = Some(reach);
            }
        }
        reach += g.width;
    }
    let kept = if cut == 1 { word.or(best) } else { best };
    match kept {
        Some(kept) => between(0.0, kept + dots),
        None if dots <= width => between(0.0, dots),
        None => 0.0,
    }
}

fn runs(list: &Table) -> Result<Vec<Run>> {
    list.sequence_values::<Table>()
        .map(|run| {
            let run = run?;
            let size: f64 = run.get(3)?;
            Ok(Run {
                text: run.get::<mlua::LuaString>(1)?.to_string_lossy(),
                face: run.get(2)?,
                line: size,
                scale: size + 0.5,
            })
        })
        .collect()
}

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    // The number of a family's face, or nil when the family was not measured.
    host.set(
        "fontFace",
        lua.create_function(|_, (family, weight, italic): (String, u16, bool)| {
            Ok(fonts().find(&family.to_lowercase(), weight, italic))
        })?,
    )?;
    // The size of some runs, {text, face, size}, whether they fit, and whether a word
    // had to be broken. Text wraps at a width, shows the lines that fit in a height, and
    // is cut short with an ellipsis: 1 cuts after a word, 2 anywhere. Lines after the
    // first are as far apart as the line height says, and an empty one takes the size
    // given last.
    host.set(
        "textExtentOf",
        lua.create_function(
            |_, (list, width, height, spacing, cut, size): (Table, f64, f64, f64, u8, f64)| {
                let runs = runs(&list)?;
                let glyphs = glyphs(&runs);
                let found = lines(&glyphs, width, size);
                let (mut w, mut h, mut shown) = (0.0f64, 0.0, 0);
                for line in &found.lines {
                    let next = if shown == 0 {
                        line.height
                    } else {
                        line.height * spacing
                    };
                    if shown > 0 && h + next > height + 1e-3 {
                        break;
                    }
                    h += next;
                    shown += 1;
                }
                // The lines that are cut off count for the width too.
                let whole = shown == found.lines.len();
                for (i, line) in found.lines.iter().enumerate() {
                    let mut reach = line.width;
                    if cut > 0 && i + 1 == shown && !whole {
                        reach = shortened(&runs, &glyphs[line.start..], width, cut);
                    }
                    w = w.max(reach);
                }
                Ok((
                    w.ceil(),
                    (h - 1e-3).ceil(),
                    whole && h <= height + 1e-3,
                    found.broken,
                ))
            },
        )?,
    )?;
    // The width of one line cut short to fit in a width, as above.
    host.set(
        "textShortened",
        lua.create_function(|_, (list, width, cut): (Table, f64, u8)| {
            let runs = runs(&list)?;
            let w = shortened(&runs, &glyphs(&runs), width, cut);
            Ok(w.ceil())
        })?,
    )?;
    Ok(())
}
