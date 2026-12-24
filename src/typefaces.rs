// The outlines of fonts, read from an installed Roblox Studio or a folder like its
// content/fonts. Nothing of them is in this repository.
use skrifa::color::{Brush, ColorPainter, CompositeMode, Transform};
use skrifa::instance::{LocationRef, Size};
use skrifa::metrics::BoundingBox;
use skrifa::outline::{
    DrawSettings, Engine, HintingInstance, HintingOptions, OutlineGlyphFormat, OutlinePen,
    SmoothMode, Target,
};
use skrifa::raw::TableProvider;
use skrifa::{FontRef, GlyphId, MetadataProvider};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Mutex, OnceLock};

pub struct Face {
    font: FontRef<'static>,
    units: f64,
    ascent: f64,
    single: bool,
    shapes: Option<harfrust::Font>,
    // How the outlines are fitted to rows of pixels at each size drawn, as FreeType's
    // light automatic hinting does.
    fits: Mutex<HashMap<u32, Option<&'static HintingInstance>>>,
}

impl Face {
    fn new(data: &'static [u8], single: bool) -> Option<Face> {
        let font = FontRef::new(data).ok()?;
        let metrics = font.metrics(Size::unscaled(), LocationRef::default());
        Some(Face {
            units: metrics.units_per_em as f64,
            ascent: metrics.ascent as f64,
            font,
            single,
            shapes: harfrust::Font::new(data, 0),
            fits: Default::default(),
        })
    }
    pub fn glyph(&self, c: char) -> Option<GlyphId> {
        self.font.charmap().map(c).filter(|id| id.to_u32() != 0)
    }
    // In the font's own units, as the scales below are per unit.
    pub fn ascent(&self) -> f64 {
        self.ascent
    }
    // From the top of its lines to the bottom.
    pub fn height(&self) -> f64 {
        let Ok(lines) = self.font.hhea() else {
            return self.units;
        };
        let (up, down) = (lines.ascender().to_i16(), lines.descender().to_i16());
        up as f64 - down as f64 + lines.line_gap().to_i16() as f64
    }
    pub fn units(&self) -> f64 {
        self.units
    }
    // Whether its family has no other weight.
    pub fn single(&self) -> bool {
        self.single
    }
    pub fn advance(&self, id: GlyphId) -> f64 {
        let metrics = self
            .font
            .glyph_metrics(Size::unscaled(), LocationRef::default());
        metrics.advance_width(id).unwrap_or(0.0) as f64
    }
    // The glyphs of a text whose characters join or stack, left to right: how far each
    // moves on, and how far it is off its place.
    pub fn shape(&self, text: &str, back: bool) -> Vec<(GlyphId, f64, f64, f64)> {
        self.lay(text, back, &[])
    }
    // The same with small capitals for small letters.
    pub fn small(&self, text: &str) -> Vec<(GlyphId, f64, f64, f64)> {
        let small = harfrust::Feature::new(harfrust::Tag::new(b"smcp"), 1, ..);
        self.lay(text, false, &[small])
    }
    fn lay(
        &self,
        text: &str,
        back: bool,
        features: &[harfrust::Feature],
    ) -> Vec<(GlyphId, f64, f64, f64)> {
        let Some(font) = &self.shapes else {
            return Vec::new();
        };
        let mut buffer = harfrust::Buffer::new();
        buffer.push_str(text);
        buffer.guess_segment_properties();
        if back {
            buffer.set_direction(harfrust::Direction::RightToLeft);
        }
        let font = harfrust::ShaperFont::new(font);
        let how = harfrust::ShapeOptions::new().features(features);
        if harfrust::shape(&font, &mut buffer, how).is_err() {
            return Vec::new();
        }
        let places = buffer.glyph_positions().iter();
        let glyphs = buffer.glyph_infos().iter().zip(places);
        glyphs
            .map(|(glyph, at)| {
                let id = GlyphId::new(glyph.glyph_id);
                let (x, y) = (at.x_offset as f64, at.y_offset as f64);
                (id, at.x_advance as f64, x, y)
            })
            .collect()
    }
    // The colored glyphs, bottom to top, that make up one of an emoji font.
    pub fn layers(&self, id: GlyphId) -> Vec<(GlyphId, [u8; 4])> {
        let mut seen = Layers {
            palette: self.font.color_palettes().get(0).map_or(Vec::new(), |p| {
                let colors = p.colors().iter();
                colors.map(|c| [c.red, c.green, c.blue, c.alpha]).collect()
            }),
            glyphs: Vec::new(),
            out: Vec::new(),
        };
        if let Some(glyph) = self.font.color_glyphs().get(id) {
            let _ = glyph.paint(LocationRef::default(), &mut seen);
        }
        seen.out
    }
    // Draws a glyph `scale` pixels large per unit, upwards from its origin.
    pub fn draw(&self, id: GlyphId, scale: f64, pen: &mut impl OutlinePen) {
        let size = Size::new((scale * self.units) as f32);
        let outlines = self.font.outline_glyphs();
        let Some(glyph) = outlines.get(id) else {
            return;
        };
        let fit = self.fits.lock().ok().and_then(|mut fits| {
            let key = size.ppem()?.to_bits();
            *fits.entry(key).or_insert_with(|| {
                let place = LocationRef::default();
                // Those of PostScript fonts are fitted by their own hints.
                let own = outlines.format() != Some(OutlineGlyphFormat::Glyf);
                let how = HintingOptions {
                    engine: if own {
                        Engine::Interpreter
                    } else {
                        Engine::Auto(None)
                    },
                    target: Target::Smooth {
                        mode: SmoothMode::Light,
                        symmetric_rendering: true,
                        preserve_linear_metrics: false,
                    },
                };
                HintingInstance::new(&outlines, size, place, how)
                    .ok()
                    .map(|fit| &*Box::leak(Box::new(fit)))
            })
        });
        let hinted =
            fit.is_some_and(|fit| glyph.draw(DrawSettings::hinted(fit, false), pen).is_ok());
        if !hinted {
            let _ = glyph.draw(DrawSettings::unhinted(size, LocationRef::default()), pen);
        }
    }
}

fn folder() -> Option<PathBuf> {
    static FOLDER: OnceLock<Option<PathBuf>> = OnceLock::new();
    FOLDER
        .get_or_init(|| {
            if let Some(dir) = std::env::var_os("RBX_HEADLESS_FONTS") {
                return Some(PathBuf::from(dir));
            }
            crate::native::content().map(|dir| dir.join("fonts"))
        })
        .clone()
        .filter(|dir| dir.join("families").is_dir())
}

struct Layers {
    palette: Vec<[u8; 4]>,
    glyphs: Vec<GlyphId>,
    out: Vec<(GlyphId, [u8; 4])>,
}

impl ColorPainter for Layers {
    fn push_transform(&mut self, _: Transform) {}
    fn pop_transform(&mut self) {}
    fn push_clip_glyph(&mut self, id: GlyphId) {
        self.glyphs.push(id);
    }
    fn push_clip_box(&mut self, _: BoundingBox) {}
    fn pop_clip(&mut self) {
        self.glyphs.pop();
    }
    fn fill(&mut self, brush: Brush<'_>) {
        if let (Brush::Solid { palette_index, .. }, Some(id)) = (brush, self.glyphs.last()) {
            let color = self.palette.get(palette_index as usize);
            self.out
                .push((*id, color.copied().unwrap_or([0, 0, 0, 255])));
        }
    }
    fn push_layer(&mut self, _: CompositeMode) {}
}

// The face Studio falls back to for a character that a font lacks, and whether it is to
// be leaned over: Source Sans, then Arimo, then the fonts for single scripts, then the
// one for Chinese, Japanese and Korean, and last the emoji.
pub fn fallback(
    c: char,
    weight: u16,
    italic: bool,
    picture: bool,
) -> Option<(&'static Face, bool)> {
    const SCRIPTS: [&str; 10] = [
        "NotoNaskhArabicUI-Regular.ttf",
        "NotoSansBengaliUI-Regular.ttf",
        "NotoSansDevanagariUI-Regular.ttf",
        "NotoSansGeorgian-Regular.ttf",
        "NotoSansKhmerUI-Regular.ttf",
        "NotoSansMyanmarUI-Regular.ttf",
        "NotoSansSinhalaUI-Regular.ttf",
        "NotoSansThaiUI-Regular.ttf",
        "NotoSansCJKjp-Regular.otf",
        "TwemojiMozilla.ttf",
    ];
    let has = |face: &(&'static Face, bool)| face.0.glyph(c).is_some();
    let lean = |file: &&str| Some((load(file)?, italic && *file != "TwemojiMozilla.ttf"));
    if picture && let Some(face) = load("TwemojiMozilla.ttf").filter(|f| f.glyph(c).is_some()) {
        return Some((face, false));
    }
    ["sourcesanspro", "arimo"]
        .iter()
        .filter_map(|name| face(name, weight, italic))
        .find(has)
        .or_else(|| SCRIPTS.iter().filter_map(lean).find(has))
}

fn load(file: &str) -> Option<&'static Face> {
    type Loaded = HashMap<String, Option<&'static Face>>;
    static LOADED: OnceLock<Mutex<Loaded>> = OnceLock::new();
    let mut loaded = LOADED.get_or_init(Default::default).lock().ok()?;
    *loaded.entry(file.to_string()).or_insert_with(|| {
        // A face lives as long as the process, which draws with it again and again.
        // The largest one has a folder of its own.
        let own = folder()?;
        let apart = own.join("../../PlatformContent/pc/fonts").join(file);
        let data = std::fs::read(own.join(file)).or_else(|_| std::fs::read(apart));
        let data: &'static [u8] = Box::leak(data.ok()?.into());
        Some(Box::leak(Box::new(Face::new(
            data,
            file.starts_with("Noto"),
        )?)))
    })
}

// The faces of a family: file, weight and whether it is italic.
fn family(name: &str) -> Vec<(String, u16, bool)> {
    type Families = HashMap<String, Vec<(String, u16, bool)>>;
    static FAMILIES: OnceLock<Families> = OnceLock::new();
    let families = FAMILIES.get_or_init(|| {
        let mut out = Families::new();
        let Some(dir) = folder() else { return out };
        for entry in std::fs::read_dir(dir.join("families"))
            .into_iter()
            .flatten()
            .flatten()
        {
            let path = entry.path();
            let (Some(stem), Ok(text)) = (path.file_stem(), std::fs::read_to_string(&path)) else {
                continue;
            };
            let Ok(json) = serde_json::from_str::<serde_json::Value>(&text) else {
                continue;
            };
            let faces = json["faces"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(|f| {
                    let file = f["assetId"].as_str()?.strip_prefix("rbxasset://fonts/")?;
                    Some((
                        file.to_string(),
                        f["weight"].as_u64()? as u16,
                        f["style"].as_str()? == "italic",
                    ))
                });
            out.insert(stem.to_string_lossy().to_lowercase(), faces.collect());
        }
        out
    });
    families.get(name).cloned().unwrap_or_default()
}

// The face of a family that is nearest a weight, and whether it has to be leaned over
// for want of an italic one.
pub fn face(name: &str, weight: u16, italic: bool) -> Option<(&'static Face, bool)> {
    let near = |italic: bool| {
        family(name)
            .into_iter()
            .filter(|f| f.2 == italic)
            .min_by_key(|f| f.1.abs_diff(weight))
    };
    let found = if italic { near(true) } else { None };
    let lean = italic && found.is_none();
    match found.or_else(|| near(false)) {
        Some(found) => Some((load(&found.0)?, lean)),
        None => Some((system(weight >= 600)?, italic)),
    }
}

// Without Roblox's fonts text is drawn in a plain one of the computer's, at the places
// Studio's own font would put it.
fn system(bold: bool) -> Option<&'static Face> {
    static FOUND: OnceLock<[Option<&'static Face>; 2]> = OnceLock::new();
    if folder().is_some() {
        return None;
    }
    let found = FOUND.get_or_init(|| {
        let windows = std::env::var("WINDIR").unwrap_or("C:/Windows".into()) + "/Fonts";
        let places = [
            "/System/Library/Fonts/Supplemental",
            "/usr/share/fonts/truetype/liberation",
            "/usr/share/fonts/truetype/liberation2",
            "/usr/share/fonts/liberation-sans",
            "/usr/share/fonts/liberation",
            "/usr/share/fonts/truetype/dejavu",
            "/usr/share/fonts/dejavu-sans-fonts",
            "/usr/share/fonts/TTF",
            &windows,
        ];
        let open = |names: [&str; 4]| {
            places.iter().find_map(|place| {
                names.iter().find_map(|name| {
                    let data = std::fs::read(std::path::Path::new(place).join(name)).ok()?;
                    let face = Face::new(Box::leak(data.into()), false)?;
                    Some(&*Box::leak(Box::new(face)))
                })
            })
        };
        let plain = open([
            "Arial.ttf",
            "arial.ttf",
            "LiberationSans-Regular.ttf",
            "DejaVuSans.ttf",
        ]);
        let heavy = open([
            "Arial Bold.ttf",
            "arialbd.ttf",
            "LiberationSans-Bold.ttf",
            "DejaVuSans-Bold.ttf",
        ]);
        [plain, heavy.or(plain)]
    });
    found[bold as usize]
}
