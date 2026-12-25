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
    // The part of the height that is the gap between lines.
    gap: f64,
    advances: Vec<u16>,
    kerning: Vec<i16>,
}

// Letters joined into one glyph: how much wider that is than the letters apart, and by how
// much more before and after some characters, in the font's units.
struct Joined {
    letters: &'static str,
    wider: f64,
    after: HashMap<char, f64>,
    before: HashMap<char, f64>,
}

struct Fonts {
    chars: HashMap<char, usize>,
    kerned: HashMap<char, usize>,
    faces: Vec<Face>,
    names: HashMap<(String, u16, bool), usize>,
    // The advances of the small capitals a to z in the faces that have them.
    small: HashMap<usize, Vec<f64>>,
    // The letters each face joins into one glyph.
    joined: HashMap<usize, Vec<Joined>>,
    // Each face's name.
    called: Vec<(String, u16, bool)>,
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
        let mut chars = table(take(width * 4));
        let kerned = table(take(square * 4));
        let mut names = HashMap::new();
        let (mut heights, mut called) = (Vec::new(), Vec::new());
        for i in 0..count {
            let len = take(1)[0] as usize;
            let family = String::from_utf8_lossy(take(len)).to_lowercase();
            let weight = short(take(2));
            let italic = take(1)[0] == 1;
            heights.push(short(take(2)) as f64);
            called.push((family.clone(), weight, italic));
            names.insert((family, weight, italic), i);
        }
        let mut faces: Vec<Face> = heights
            .into_iter()
            .zip(&called)
            .map(|(height, (family, ..))| Face {
                height,
                gap: match family.as_str() {
                    "arimo" => 67.0,
                    "ubuntu" => 28.0,
                    "guru" => 31.0,
                    "accanthisadfstd" => 17.0,
                    "permanentmarker" => 12.0,
                    _ => 0.0,
                },
                advances: take(width * 2).chunks(2).map(short).collect(),
                kerning: take(square * square * 2)
                    .chunks(2)
                    .map(|b| i16::from_le_bytes([b[0], b[1]]))
                    .collect(),
            })
            .collect();
        // Symbols and emoji look the same in every font. The list has the width in pixels
        // of 64 in a row of size 100, whose letters are half a pixel larger.
        for entry in include_str!("symbols.txt").split_whitespace() {
            let (codes, wide) = entry.split_once('=').expect("a width");
            let (from, to) = codes.split_once('-').unwrap_or((codes, codes));
            let code = |x| u32::from_str_radix(x, 16).expect("a code");
            let wide: f64 = wide.parse().expect("a number");
            for c in (code(from)..=code(to)).filter_map(char::from_u32) {
                chars.entry(c).or_insert(faces[0].advances.len());
            }
            for face in &mut faces {
                let units = wide / 64. * face.height / 100.5;
                face.advances.push(units.round() as u16);
            }
        }
        let mut small = HashMap::new();
        for line in include_str!("smallcaps.txt").lines() {
            let words: Vec<&str> = line.split(' ').collect();
            let name = |w: &[&str]| Some((w[0].to_string(), w[1].parse().ok()?, w[2] == "1"));
            if words.len() == 29
                && let Some(face) = name(&words).and_then(|name| names.get(&name))
            {
                let widths = words[3..].iter().filter_map(|w| w.parse().ok()).collect();
                small.insert(*face, widths);
            }
        }
        let mut joined: HashMap<usize, Vec<Joined>> = HashMap::new();
        for line in include_str!("ligatures.txt").lines() {
            let words: Vec<&'static str> = line.split(' ').collect();
            if line.starts_with('#') || words.len() < 4 {
                continue;
            }
            let Some(face) = words[1]
                .parse()
                .ok()
                .and_then(|weight| names.get(&(words[0].to_string(), weight, false)))
            else {
                continue;
            };
            let beside = |mark: char| {
                words[4..]
                    .iter()
                    .filter_map(|w| w.strip_prefix(mark))
                    .filter_map(|w| {
                        let c = w.chars().next()?;
                        Some((c, w[c.len_utf8()..].parse().ok()?))
                    })
                    .collect()
            };
            joined.entry(*face).or_default().push(Joined {
                letters: words[2],
                wider: words[3].parse().unwrap_or(0.0),
                after: beside('<'),
                before: beside('>'),
            });
        }
        for list in joined.values_mut() {
            list.sort_by_key(|j| std::cmp::Reverse(j.letters.len()));
        }
        Fonts {
            joined,
            small,
            chars,
            kerned,
            faces,
            names,
            called,
        }
    })
}

impl Face {
    // What a length in the font's units comes to in pixels at a size. A line's gap takes
    // whole 64ths of a dot, the font is scaled so that the line is as high as it should
    // be, by a factor with 16 binary places, and lengths are 64ths of a dot again.
    fn pixels(&self, units: f64, size: f64) -> f64 {
        self.scaled(units, size, 0.5)
    }

    // Kerning is rounded down instead of to the nearest.
    fn kern(&self, units: f64, size: f64) -> f64 {
        self.scaled(units, size, 0.0)
    }

    fn scaled(&self, units: f64, size: f64, up: f64) -> f64 {
        let grid = 64.0 * DENSE.get();
        let own = size / self.height;
        let line = (self.height - self.gap) * own + (self.gap * own * grid - 1e-9).ceil() / grid;
        let factor = (own * size / line * grid * 65536.0).round();
        (units * factor / 65536.0 + up).floor() / grid
    }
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
    rich: bool,
    text: String,
    // Whether its small letters are small capitals.
    small: bool,
    face: usize,
    // The height of a line, and the size its glyphs are scaled to.
    line: f64,
    scale: f64,
}

struct Glyph {
    width: f64,
    // How much of that is for the glyph after it.
    kern: f64,
    line: f64,
    space: bool,
    newline: bool,
    // Whether it is of rich text.
    rich: bool,
}

// The script a letter is of, as a number, and none for signs, digits and pictures.
fn script_of(c: char) -> Option<u32> {
    if !c.is_alphabetic() || matches!(c as u32, 0x02B9..=0x02DF) {
        return None;
    }
    Some(match c as u32 {
        0..=0x02B8 | 0x1E00..=0x1EFF => 0,
        0x0370..=0x03FF | 0x1F00..=0x1FFF => 1,
        0x0400..=0x052F => 2,
        0x3040..=0x309F => 3,
        0x30A0..=0x30FF => 4,
        0x2E80..=0x9FFF | 0xF900..=0xFAFF => 5,
        0xAC00..=0xD7AF => 6,
        other => 16 + other / 128,
    })
}

fn glyphs(runs: &[Run]) -> Vec<Glyph> {
    let fonts = fonts();
    let mut out: Vec<Glyph> = Vec::new();
    for run in runs {
        let face = &fonts.faces[run.face];
        let pixels = |units: f64| face.pixels(units, run.scale);
        let mut last = None;
        // Letters are kerned with what stands before them only in a stretch of their script.
        // Signs and digits belong to the script before them, or at the start to none.
        let mut script = None;
        for cluster in run.text.graphemes(true) {
            let c = cluster.chars().next().unwrap_or(' ');
            let its = script_of(c);
            if matches!(c, '\n' | '\r' | '\u{2028}' | '\u{2029}') {
                (script, last) = (None, None);
            } else if its.is_some() && its != script {
                (script, last) = (its, None);
            }
            let mut glyph = Glyph {
                width: 0.0,
                kern: 0.0,
                line: run.line,
                space: matches!(c, ' ' | '\t' | '\u{3000}'),
                newline: matches!(c, '\n' | '\r' | '\u{2028}' | '\u{2029}'),
                rich: run.rich,
            };
            let index = fonts.index(c);
            if c == '\t' {
                // A tab is four spaces, each rounded to a dot.
                let space = face.advances[0] as f64 * run.scale / face.height;
                let dense = DENSE.get();
                glyph.width = 4.0 * (space * dense).round() / dense;
            } else if let Some(i) = index {
                glyph.width = pixels(face.advances[i] as f64);
            }
            // An accented letter is kerned as the letter without its accent.
            let base = c.nfd().next().unwrap_or(c);
            let small = fonts.small.get(&run.face).filter(|_| run.small);
            let small = small.filter(|_| base.is_ascii_lowercase());
            let mut kerned = fonts.kerned.get(&base).copied();
            if let Some(widths) = small {
                glyph.width = pixels(widths[(base as u8 - b'a') as usize]);
                kerned = None;
            }
            if let (Some(l), Some(r), Some(before)) = (last, kerned, out.last_mut()) {
                let kern = face.kerning[l * fonts.kerned.len() + r];
                if kern != 0 {
                    before.kern = face.kern(kern as f64, run.scale);
                    before.width += before.kern;
                }
            }
            last = kerned;
            out.push(glyph);
        }
        // Letters the font joins take the room of the joined glyph.
        let Some(list) = fonts.joined.get(&run.face).filter(|_| !run.small) else {
            continue;
        };
        let text: Vec<&str> = run.text.graphemes(true).collect();
        let first = out.len() - text.len();
        let mut at = 0;
        while at < text.len() {
            let join = list.iter().find(|j| {
                let end = at + j.letters.len();
                end <= text.len()
                    && text[at..end]
                        .iter()
                        .zip(j.letters.as_bytes())
                        .all(|(c, l)| c.as_bytes() == [*l])
            });
            let Some(join) = join else {
                at += 1;
                continue;
            };
            let end = at + join.letters.len();
            let near = |c: Option<&&str>, by: &HashMap<char, f64>| {
                c.and_then(|c| by.get(&c.chars().next()?))
                    .copied()
                    .unwrap_or(0.0)
            };
            let before = at.checked_sub(1).and_then(|i| text.get(i));
            // What leads up to the first letter is not kerned with it.
            let before = before.filter(|_| {
                let line = text[..at].iter().rev().take_while(|c| **c != "\n");
                line.flat_map(|c| c.chars()).any(char::is_alphabetic)
            });
            let more = join.wider + near(before, &join.after) + near(text.get(end), &join.before);
            if more != 0.0 {
                out[first + end - 1].width += face.pixels(more, run.scale);
            }
            at = end;
        }
    }
    out
}

struct Line {
    start: usize,
    stop: usize,
    width: f64,
    height: f64,
}

struct Lines {
    lines: Vec<Line>,
    broken: bool,
}

thread_local! {
    // How many dots a pixel of the interface has where the text is laid out: 2 on a
    // client's screen, and 1 on a server, which has none.
    static DENSE: std::cell::Cell<f64> = const { std::cell::Cell::new(2.0) };
}

// The width between two places in a text laid end to end. Roblox puts both at the
// nearest dot, so a line's width depends a little on where it starts.
fn between(from: f64, to: f64) -> f64 {
    let dense = DENSE.get();
    let near = |x: f64| (x * dense + 0.5).floor() / dense;
    near(to) - near(from)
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
                stop: to,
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
            let own = forced && glyphs[at].rich && glyphs[at].width > limit;
            if wide(start, at + 1) <= limit || (forced && !own) || alone {
                at += 1;
                continue;
            }
            if own {
                // In rich text, spaces that no letter leaves room for take a line.
                end!(at);
                start = at;
                while at < glyphs.len() && glyphs[at].space {
                    at += 1;
                }
                end!(start);
                (start, stop) = (at, at);
                (fresh, forced) = (false, false);
                if at == glyphs.len() {
                    return out;
                }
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

// A line cut to fit with an ellipsis: how many of its glyphs are kept, how wide it is
// then, and how much of that is the ellipsis. It is cut after the last whole word that
// leaves room for it, unless the piece of the next word it drops, with the first letter
// that does not fit, is wider than the line left. Then it is cut within that word. A
// cut of 2 is made anywhere, after a space too; one before a space takes the space in and
// has no ellipsis. Nor has a wrapped line whose words, up to `stop`, fit just without it.
// The text before the line is `from` wide.
fn shortened(
    runs: &[Run],
    glyphs: &[Glyph],
    width: f64,
    cut: u8,
    stop: Option<usize>,
    from: f64,
) -> (usize, f64, f64) {
    let fonts = fonts();
    let Some(run) = runs.first() else {
        return (0, 0.0, 0.0);
    };
    let face = &fonts.faces[run.face];
    let dots = face.pixels(face.advances[fonts.chars[&'\u{2026}']] as f64, run.scale);
    let across = |reach: f64| between(from, from + reach);
    let bare = |to: usize| {
        let to = if cut == 2 && glyphs.get(to).is_some_and(|g| g.space) {
            to + 1
        } else {
            to
        };
        let reach: f64 = glyphs[..to].iter().map(|g| g.width).sum();
        (to, across(reach), 0.0)
    };
    // A letter is not kerned with one that is left out.
    let ends = |reach: f64, i: usize| {
        let kern = i.checked_sub(1).map_or(0.0, |i| glyphs[i].kern);
        across(reach - kern + dots)
    };
    if let Some(stop) = stop.filter(|s| glyphs.get(*s).is_some_and(|g| g.space)) {
        let reach: f64 = glyphs[..stop].iter().map(|g| g.width).sum();
        if ends(reach, stop) > width && across(reach) <= width {
            return bare(stop);
        }
    }
    if cut > 2 {
        // Rich text is cut after any letter.
        let mut reach = 0.0;
        let kept = glyphs.iter().enumerate().map_while(|(i, g)| {
            reach += g.width;
            let wide = across(reach + dots);
            (!g.newline && wide <= width).then_some((i + 1, wide, dots))
        });
        return kept.last().unwrap_or((0, 0.0, 0.0));
    }
    let (mut reach, mut best, mut word) = (0.0, None, None);
    let mut start = 0.0;
    for (i, g) in glyphs.iter().enumerate() {
        let wide = ends(reach, i);
        if g.newline || wide > width {
            break;
        }
        if i > 0 && (cut == 2 || !glyphs[i - 1].space) {
            best = Some((i, wide, dots));
            if g.space {
                word = Some((i, wide, dots));
            }
        }
        reach += g.width;
        if g.space {
            start = reach;
        }
    }
    let word = word.filter(|word| cut == 1 && reach - start <= word.1 + 0.01);
    match word.or(best) {
        Some((i, ..)) if cut == 2 && glyphs[i].space => bare(i),
        Some(kept) => kept,
        None if across(dots) <= width => (0, across(dots), dots),
        None => (0, 0.0, 0.0),
    }
}

fn runs(list: &Table) -> Result<Vec<Run>> {
    // Letters are one dot larger than their size.
    let dense = list.get::<Option<f64>>("dense")?.unwrap_or(2.0);
    DENSE.set(dense);
    list.sequence_values::<Table>()
        .map(|run| {
            let run = run?;
            let size: f64 = run.get(3)?;
            Ok(Run {
                text: run.get::<mlua::LuaString>(1)?.to_string_lossy(),
                small: run.get::<Option<bool>>(5)?.unwrap_or(false),
                rich: run.contains_key(4)?,
                face: run.get(2)?,
                line: size,
                scale: run.get::<Option<f64>>(6)?.unwrap_or(size) + 1.0 / dense,
            })
        })
        .collect()
}

// A glyph to draw: its outline, where its origin goes in pixels, and how large.
pub struct Placed {
    pub face: &'static crate::typefaces::Face,
    pub id: skrifa::GlyphId,
    // An emoji's own color.
    pub color: Option<[u8; 4]>,
    pub x: f64,
    // How far its place was from the whole pixel it is put at.
    pub off: f64,
    pub y: f64,
    pub scale: f64,
    pub lean: f64,
    // How much wider it is all around, where its font has no bold face.
    pub bold: f64,
    pub run: usize,
    // Whether it is of the text that is selected.
    pub picked: bool,
    // The text size of its run.
    pub size: f64,
    // How far the next glyph is.
    pub wide: f64,
    // The top and height of its line.
    pub line: (f64, f64),
}

fn spaced(cluster: &str) -> bool {
    cluster.chars().all(char::is_whitespace)
}

// Whether a character is of a script whose letters join or stack, or of several parts.
fn joins(cluster: &str) -> bool {
    let mut chars = cluster.chars();
    let first = chars.next().unwrap_or(' ') as u32;
    matches!(first, 0x0590..=0x109F | 0x1780..=0x17FF) || chars.next().is_some()
}

// The parts of a line from left to right, and whether each is read from the right.
fn order(line: &[&str]) -> Vec<(std::ops::Range<usize>, bool)> {
    let text = line.concat();
    if !text
        .chars()
        .any(|c| matches!(c as u32, 0x0590..=0x08FF | 0xFB1D..=0xFEFC))
    {
        return vec![(0..line.len(), false)];
    }
    let mut starts = Vec::new();
    let mut at = 0;
    for cluster in line {
        starts.push(at);
        at += cluster.len();
    }
    let read = unicode_bidi::BidiInfo::new(&text, None);
    let Some(whole) = read.paragraphs.first() else {
        return vec![(0..line.len(), false)];
    };
    let (levels, parts) = read.visual_runs(whole, whole.range.clone());
    let place = |byte: usize| starts.partition_point(|s| *s < byte);
    parts
        .into_iter()
        .map(|part| {
            let back = levels[part.start].is_rtl();
            (place(part.start)..place(part.end), back)
        })
        .collect()
}

// How many lines fit in a height, and how high they are. A text that is cut short shows
// one more when only the room between the lines is missing, and the line height counts
// for the first line too when it is rich text.
fn fitting(found: &Lines, height: f64, spacing: f64, cut: u8) -> (usize, f64) {
    if cut > 2 {
        let whole = fitting(found, height, spacing, 0);
        if whole.0 == found.lines.len() {
            return whole;
        }
    }
    let (mut shown, mut tall) = (0, 0.0);
    for line in &found.lines {
        let next = line.height * if shown == 0 && cut < 3 { 1.0 } else { spacing };
        let near = matches!(cut, 1 | 2) && tall + line.height < height - 1e-3;
        if shown > 0 && tall + next > height + 1e-3 && !near {
            break;
        }
        tall += next;
        shown += 1;
    }
    (shown, tall)
}

// The lines a cursor can be on: the bytes a cursor on each can be before, how far along
// they are, which is the last that shows, and the room the line takes.
fn rows(lua: &Lua, t: &Table) -> Result<Table> {
    let runs = runs(&t.get("runs")?)?;
    let (limit, height, room): (f64, f64, f64) =
        (t.get("width")?, t.get("height")?, t.get("room")?);
    let (spacing, size): (f64, f64) = (t.get("spacing")?, t.get("size")?);
    let cut: u8 = t.get("cut")?;
    let laid = glyphs(&runs);
    let found = lines(&laid, limit, size);
    let (shown, tall) = fitting(&found, height, spacing, cut);
    let mut bytes = vec![0];
    for run in &runs {
        for cluster in run.text.graphemes(true) {
            bytes.push(bytes[bytes.len() - 1] + cluster.len());
        }
    }
    let out = lua.create_table()?;
    let mut top = 0.0;
    for (i, line) in found.lines[..shown].iter().enumerate() {
        let high = line.height * if i == 0 && cut < 3 { 1.0 } else { spacing };
        let last = i + 1 == shown;
        let (mut kept, mut wide) = (line.stop.min(laid.len()), line.width);
        let mut most = wide;
        if cut > 0 && ((last && shown < found.lines.len()) || wide > room.ceil()) {
            let dot;
            let stop = (found.lines.len() > 1).then(|| line.stop - line.start);
            let mode = if cut > 2 { cut - 2 } else { cut };
            let from = laid[..line.start].iter().map(|g| g.width).sum();
            (kept, wide, dot) = shortened(&runs, &laid[line.start..], room, mode, stop, from);
            kept += line.start;
            most = wide - dot;
        }
        let until = match found.lines.get(i + 1) {
            Some(next) if !last => next.start,
            _ => laid.len() + 1,
        };
        let (mut places, mut reaches) = (Vec::new(), Vec::new());
        let mut reach = 0.0;
        for (at, byte) in bytes.iter().enumerate().take(until).skip(line.start) {
            places.push(byte + 1);
            reaches.push(if at < kept { between(0.0, reach) } else { most });
            reach += laid.get(at).map_or(0.0, |g| g.width);
        }
        let row = lua.create_table()?;
        row.set(
            "last",
            (kept.max(line.start) - line.start + 1).min(places.len()),
        )?;
        row.set("places", places)?;
        row.set("reaches", reaches)?;
        row.set("wide", wide)?;
        row.set(
            "sum",
            laid[line.start.min(kept)..kept]
                .iter()
                .map(|g| g.width)
                .sum::<f64>(),
        )?;
        row.set("top", top + high - line.height)?;
        row.set("high", line.height)?;
        out.push(row)?;
        top += high;
    }
    out.set("tall", tall)?;
    Ok(out)
}

// The glyphs of a text in a box, laid out as it is measured. The box is in pixels, of
// which there are `dense` to a unit.
pub fn place(t: &Table) -> Result<Vec<Placed>> {
    let runs = runs(&t.get("runs")?)?;
    let boxed: Vec<f64> = t.get("rect")?;
    let dense: f64 = t.get("dense")?;
    let (limit, height): (f64, f64) = (t.get("width")?, t.get("height")?);
    let (spacing, size): (f64, f64) = (t.get("spacing")?, t.get("size")?);
    let (across, down): (f64, f64) = (t.get("across")?, t.get("down")?);
    let fonts = fonts();
    let laid = glyphs(&runs);
    let found = lines(&laid, limit, size);
    let cut: u8 = t.get("cut")?;
    let (shown, tall) = fitting(&found, height, spacing, cut);
    // The characters after the first so many are only given room.
    let seen: Option<usize> = t.get("seen")?;
    let seen = seen.unwrap_or(usize::MAX);
    // The bytes that are selected, from one to before another.
    let picked: Option<[usize; 2]> = t.get("picked")?;
    // The characters again, with what draws each.
    let mut drawn = Vec::new();
    for (i, run) in runs.iter().enumerate() {
        let (family, weight, italic) = &fonts.called[run.face];
        let face = crate::typefaces::face(family, *weight, *italic);
        for cluster in run.text.graphemes(true) {
            drawn.push((cluster, face, run, i));
        }
    }
    let mut chosen = vec![false; drawn.len()];
    if let Some([from, to]) = picked {
        let mut byte = 1;
        for (one, (cluster, ..)) in chosen.iter_mut().zip(&drawn) {
            *one = byte >= from && byte < to;
            byte += cluster.len();
        }
    }
    let size_of = |run: &Run| run.scale / fonts.faces[run.face].height;
    let whole = shown == found.lines.len();
    let mut out = Vec::new();
    let mut top = ((boxed[3] - boxed[1]) / dense - tall) * down;
    for (i, line) in found.lines[..shown].iter().enumerate() {
        let high = line.height * if i == 0 && cut < 3 { 1.0 } else { spacing };
        // A line that is cut short ends in an ellipsis.
        let limit: f64 = t.get("room")?;
        let mut kept = line.stop.min(laid.len());
        let mut wide = line.width;
        let mut dots = None;
        if cut > 0 && ((i + 1 == shown && !whole) || line.width > limit.ceil()) {
            let dot;
            let stop = (found.lines.len() > 1).then(|| line.stop - line.start);
            let mode = if cut > 2 { cut - 2 } else { cut };
            let from = laid[..line.start].iter().map(|g| g.width).sum();
            (kept, wide, dot) = shortened(&runs, &laid[line.start..], limit, mode, stop, from);
            kept += line.start;
            dots = Some(dot).filter(|d| *d > 0.0);
        }
        // What is on a line shares the baseline of the highest of it.
        let ascent = drawn[line.start.min(drawn.len())..kept.max(line.start)]
            .iter()
            .filter_map(|(_, face, run, _)| Some(face.as_ref()?.0.ascent() * size_of(run)))
            .fold(0.0, f64::max);
        let end = drawn.first().map(|d| ("\u{2026}", d.1, d.2, d.3));
        let more = dots.and(end.as_ref()).map(|d| (d, dots.unwrap_or(0.0)));
        let whole = drawn[line.start.min(kept)..kept]
            .iter()
            .zip(&laid[line.start.min(kept)..]);
        let row: Vec<_> = whole.map(|(d, g)| (d, g.width)).chain(more).collect();
        let mut pieces = Vec::new();
        let mut reshaped = false;
        for (part, back) in order(&row.iter().map(|r| r.0.0).collect::<Vec<_>>()) {
            let first = pieces.len();
            let mut at = part.start;
            while at < part.end {
                let ((text, face, run, from), step) = row[at];
                let c = text.chars().next().unwrap_or(' ');
                let chosen = chosen.get(line.start + at).is_some_and(|c| *c);
                let (_, weight, italic) = &fonts.called[run.face];
                let mut scale = size_of(run);
                // A character that asks for its picture gets the emoji.
                let picture = text.contains(['\u{FE0F}', '\u{20E3}']);
                let mut used = face.filter(|(face, _)| !picture && face.glyph(c).is_some());
                if used.is_none() && !c.is_whitespace() {
                    used = crate::typefaces::fallback(c, *weight, *italic, picture);
                    scale = used.map_or(scale, |(face, _)| run.scale / face.height());
                    reshaped = true;
                }
                at += 1;
                // Letters that join are shaped together.
                let mut shaped = Vec::new();
                let mut wide = step;
                if line.start + at > seen {
                    pieces.push((None, shaped, scale, wide, *run, *from, false));
                    continue;
                }
                if let Some((face, _)) = used.filter(|_| run.small && !back && !joins(text)) {
                    shaped = face.small(text);
                    if let [(_, wide_too, _, _)] = &mut shaped[..] {
                        *wide_too = step / scale;
                    }
                }
                if let Some((face, _)) = used
                    && shaped.is_empty()
                    && (back || joins(text))
                    && !spaced(text)
                {
                    let mut word = text.to_string();
                    while at < part.end {
                        let ((next, _, _, same), wider) = row[at];
                        let first = next.chars().next().unwrap_or(' ');
                        let fits =
                            (back || joins(next)) && !spaced(next) && face.glyph(first).is_some();
                        if same != from || !fits {
                            break;
                        }
                        word.push_str(next);
                        wide += wider;
                        at += 1;
                    }
                    shaped = face.shape(&word, back);
                    reshaped = true;
                }
                if let Some((face, _)) = used
                    && shaped.is_empty()
                    && let Some(id) = face.glyph(c)
                {
                    // One that was not measured is as wide as its font says.
                    if !fonts.chars.contains_key(&c) && !c.is_whitespace() {
                        wide = face.advance(id) * scale;
                        reshaped = true;
                    }
                    shaped.push((id, wide / scale, 0.0, 0.0));
                } else if !shaped.is_empty() {
                    wide = shaped.iter().map(|g| g.1).sum::<f64>() * scale;
                }
                pieces.push((used, shaped, scale, wide, *run, *from, chosen));
            }
            if back {
                pieces[first..].reverse();
            }
        }
        if reshaped && dots.is_none() {
            wide = between(0.0, pieces.iter().map(|p| p.3).sum());
        }
        // A line starts at a whole pixel.
        let mut x = ((boxed[2] - boxed[0]) / dense - wide) * across;
        x = ((boxed[0] + x * dense) + 0.5).floor() / dense - boxed[0] / dense;
        let base = boxed[1] / dense + top + high - line.height + ascent;
        let (mut before, mut apart) = (None, 0.0);
        for (used, shaped, scale, wide, run, from, chosen) in pieces {
            let mut along = boxed[0] / dense + x;
            // A stretch of one font and style starts at a whole pixel.
            let stretch = used.map(|(face, _)| (face as *const _, from));
            if stretch != before && stretch.is_some() {
                let whole = (along * dense).round() / dense;
                (apart, before) = (whole - along, stretch);
            }
            along += apart;
            x += wide;
            let Some((face, lean)) = used else { continue };
            // Of the fonts for other scripts there is one weight.
            let bold = fonts.called[run.face].1 >= 600 && face.single();
            for (id, on, dx, dy) in shaped {
                let mut layers = face.layers(id);
                let plain = layers.is_empty();
                if plain {
                    layers.push((id, [0; 4]));
                }
                let place = (along + dx * scale) * dense;
                for (id, color) in layers {
                    out.push(Placed {
                        face,
                        id,
                        color: (!plain).then_some(color),
                        x: place.round(),
                        off: place - place.round(),
                        y: ((base - dy * scale) * dense).round(),
                        scale: scale * dense,
                        lean: if lean { 0.2 } else { 0.0 },
                        bold: if bold {
                            scale * face.units() * dense / 48.0
                        } else {
                            0.0
                        },
                        run: from,
                        picked: chosen,
                        size: run.line,
                        wide: ((along + on * scale) * dense).round() - place.round(),
                        line: (
                            boxed[1] + (top + high - line.height) * dense,
                            line.height * dense,
                        ),
                    });
                }
                along += on * scale;
            }
        }
        top += high;
    }
    Ok(out)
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
                let (shown, h) = fitting(&found, height, spacing, cut);
                let whole = shown == found.lines.len();
                // The lines that are cut off count for the width too, but not when an
                // ellipsis stands for them, except in rich text.
                let counted = if matches!(cut, 1 | 2) {
                    shown
                } else {
                    found.lines.len()
                };
                let (mut w, mut from) = (0.0f64, 0.0);
                for (i, line) in found.lines[..counted].iter().enumerate() {
                    let mut reach = line.width;
                    if cut > 0 && i + 1 == shown && !whole {
                        let stop = Some(line.stop - line.start);
                        reach = shortened(&runs, &glyphs[line.start..], width, cut, stop, from).1;
                    }
                    w = w.max(reach);
                    if let Some(next) = found.lines.get(i + 1) {
                        from += glyphs[line.start..next.start]
                            .iter()
                            .map(|g| g.width)
                            .sum::<f64>();
                    }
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
    // The lines of what host.textDrawn gives, for a cursor.
    host.set(
        "textRowsOf",
        lua.create_function(|lua, t: Table| rows(lua, &t))?,
    )?;
    // The width of one line cut short to fit in a width, as above.
    host.set(
        "textShortened",
        lua.create_function(|_, (list, width, cut): (Table, f64, u8)| {
            let runs = runs(&list)?;
            let glyphs = glyphs(&runs);
            if cut > 2 {
                // Rich text does not count the ellipsis.
                let mut reach = 0.0;
                let kept = glyphs.iter().map_while(|g| {
                    reach += g.width;
                    let wide = between(0.0, reach);
                    (!g.newline && wide <= width).then_some(wide)
                });
                return Ok(kept.last().unwrap_or(0.0).ceil());
            }
            let (_, w, _) = shortened(&runs, &glyphs, width, cut, None, 0.0);
            Ok(w.ceil())
        })?,
    )?;
    Ok(())
}
