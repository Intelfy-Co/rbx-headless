use crate::capture::{Mode, Recorder};
use anyhow::{Context, Result, ensure};
use lune_roblox::document::{Document, DocumentKind, DocumentResult};
use lune_roblox::instance::{Instance, instance_to_lua, registry::InstanceRegistry};
use mlua::{Error, Function, Lua, LuaSerdeExt, Table, Value};
use serde_json::{Value as Json, json};
use std::{
    fs,
    io::{self, BufRead, Write},
    path::Path,
};

// The scripts of the legacy chat, by name: see oldchat.luau.
const LEGACY_CHAT: [(&str, &str); 37] = [
    ("BubbleChat", include_str!("legacychat/BubbleChat.luau")),
    ("ChatChannel", include_str!("legacychat/ChatChannel.luau")),
    (
        "ChatCommandsTeller",
        include_str!("legacychat/ChatCommandsTeller.luau"),
    ),
    (
        "ChatConstants",
        include_str!("legacychat/ChatConstants.luau"),
    ),
    (
        "ChatFloodDetector",
        include_str!("legacychat/ChatFloodDetector.luau"),
    ),
    (
        "ChatLocalization",
        include_str!("legacychat/ChatLocalization.luau"),
    ),
    ("ChatMain", include_str!("legacychat/ChatMain.luau")),
    (
        "ChatMessageValidator",
        include_str!("legacychat/ChatMessageValidator.luau"),
    ),
    ("ChatScript", include_str!("legacychat/ChatScript.luau")),
    ("ChatService", include_str!("legacychat/ChatService.luau")),
    (
        "ChatServiceRunner",
        include_str!("legacychat/ChatServiceRunner.luau"),
    ),
    ("ChatSettings", include_str!("legacychat/ChatSettings.luau")),
    (
        "ClearMessages",
        include_str!("legacychat/ClearMessages.luau"),
    ),
    ("CommandUtil", include_str!("legacychat/CommandUtil.luau")),
    ("CreatorUtil", include_str!("legacychat/CreatorUtil.luau")),
    (
        "DefaultChatMessage",
        include_str!("legacychat/DefaultChatMessage.luau"),
    ),
    (
        "DeveloperConsole",
        include_str!("legacychat/DeveloperConsole.luau"),
    ),
    (
        "DisplayNameHelpers",
        include_str!("legacychat/DisplayNameHelpers.luau"),
    ),
    (
        "ExtraDataInitializer",
        include_str!("legacychat/ExtraDataInitializer.luau"),
    ),
    (
        "FriendJoinNotifier",
        include_str!("legacychat/FriendJoinNotifier.luau"),
    ),
    ("GetVersion", include_str!("legacychat/GetVersion.luau")),
    ("InProgress", include_str!("legacychat/InProgress.luau")),
    ("MeCommand", include_str!("legacychat/MeCommand.luau")),
    (
        "MeCommandMessage",
        include_str!("legacychat/MeCommandMessage.luau"),
    ),
    ("MuteSpeaker", include_str!("legacychat/MuteSpeaker.luau")),
    ("PlayEmote", include_str!("legacychat/PlayEmote.luau")),
    (
        "PrivateMessaging",
        include_str!("legacychat/PrivateMessaging.luau"),
    ),
    (
        "SetCoreMessage",
        include_str!("legacychat/SetCoreMessage.luau"),
    ),
    ("Speaker", include_str!("legacychat/Speaker.luau")),
    (
        "SwallowGuestChat",
        include_str!("legacychat/SwallowGuestChat.luau"),
    ),
    (
        "SwitchChannel",
        include_str!("legacychat/SwitchChannel.luau"),
    ),
    (
        "SystemMessage",
        include_str!("legacychat/SystemMessage.luau"),
    ),
    ("TeamChat", include_str!("legacychat/TeamChat.luau")),
    (
        "UnknownMessage",
        include_str!("legacychat/UnknownMessage.luau"),
    ),
    ("Util", include_str!("legacychat/Util.luau")),
    (
        "WelcomeMessage",
        include_str!("legacychat/WelcomeMessage.luau"),
    ),
    (
        "WhisperMessage",
        include_str!("legacychat/WhisperMessage.luau"),
    ),
];

// Only numeric model files in the configured directory are exposed to Luau.
// No path supplied by game code is ever opened.
pub fn local_models(root: &Path) -> Result<std::collections::BTreeMap<u64, std::path::PathBuf>> {
    local_files(root, &["rbxm", "rbxmx"])
}

// Where a named picture (a png) or recording (a wav) goes: under the directory given, and
// nowhere else.
pub fn output_file(root: Option<&Path>, name: &str, kind: &str) -> Result<String> {
    let (option, what, one) = if kind == "png" {
        ("--screenshots", "pictures", "picture")
    } else {
        ("--recordings", "sounds", "recording")
    };
    let root = root.with_context(|| format!("Pass {option} DIR to save {what}"))?;
    let name = Path::new(name);
    ensure!(
        name.file_name().is_some()
            && name
                .components()
                .all(|c| matches!(c, std::path::Component::Normal(_))),
        "A {one}'s Path is a file name inside the {option} directory"
    );
    let file = root.join(name).with_extension(kind);
    std::fs::create_dir_all(file.parent().unwrap_or(root))?;
    Ok(file.to_string_lossy().into_owned())
}

pub fn local_files(
    root: &Path,
    kinds: &[&str],
) -> Result<std::collections::BTreeMap<u64, std::path::PathBuf>> {
    let mut files = std::collections::BTreeMap::new();
    for entry in fs::read_dir(root)
        .with_context(|| format!("Reading offline assets at {}", root.display()))?
    {
        let entry = entry?;
        let path = entry.path();
        if entry.file_type()?.is_file()
            && path
                .extension()
                .and_then(|e| e.to_str())
                .is_some_and(|e| kinds.contains(&e))
            && let Some(id) = path
                .file_stem()
                .and_then(|v| v.to_str())
                .and_then(|v| v.parse::<u64>().ok())
        {
            ensure!(files.insert(id, path).is_none(), "Two files for asset {id}");
        }
    }
    Ok(files)
}

// What setting some properties does to others, for files that hold only the first. Studio
// sets them in the order of their names.
fn settle(item: &Instance) {
    use rbx_types::Variant;
    let class = item.get_class_name();
    if matches!(class, "TextLabel" | "TextButton" | "TextBox") {
        if let Some(Variant::Bool(true)) = item.get_property("TextScaled") {
            match item.get_property("TextWrapped") {
                None => item.set_property("TextWrapped", Variant::Bool(true)),
                Some(Variant::Bool(false)) => {
                    item.set_property("TextScaled", Variant::Bool(false));
                }
                _ => {}
            }
        }
    } else if class == "Lighting"
        && item.get_property("TimeOfDay").is_none()
        && let Some(Variant::Float32(hour)) = item.get_property("ClockTime")
    {
        let s = (f64::from(hour) * 3600.).round() as i64;
        let time = format!("{:02}:{:02}:{:02}", s / 3600, s / 60 % 60, s % 60);
        item.set_property("TimeOfDay", Variant::String(time));
    }
}

// Files keep a model's pivot in WorldPivotData, which counts where the outermost model
// has NeedsPivotMigration false. Where it does not, as in files older than pivots, the
// file's own are dropped and Studio works out one for that model and each inside it as
// it loads. In a place, Workspace is the outermost model of all. Returns the models
// that need one.
fn load_pivots(items: &[Instance], place: bool) -> Vec<Instance> {
    use rbx_types::Variant;
    let old = |i: &Instance| {
        !matches!(
            i.get_property("NeedsPivotMigration"),
            Some(Variant::Bool(false))
        )
    };
    let whole = place.then(|| {
        (items.iter())
            .flat_map(Instance::get_children)
            .find(|c| c.get_class_name() == "Workspace")
            .is_some_and(|w| old(&w))
    });
    let mut stack: Vec<(Instance, Option<bool>)> = items.iter().map(|i| (*i, whole)).collect();
    let mut found = vec![];
    while let Some((item, mut within)) = stack.pop() {
        settle(&item);
        if item.is_a("Model") {
            let migrates = *within.get_or_insert_with(|| old(&item));
            let saved = item.get_property("WorldPivotData");
            if migrates {
                found.push(item);
            } else if let Some(Variant::OptionalCFrame(Some(cf))) = saved {
                item.set_property("WorldPivot", Variant::CFrame(cf));
            }
        }
        stack.extend(item.get_children().into_iter().map(|c| (c, within)));
    }
    found
}

fn read_document(data: Vec<u8>, kind: DocumentKind) -> DocumentResult<Document> {
    let xml = data.starts_with(b"<roblox") && !data.starts_with(b"<roblox!");
    Document::from_bytes(if xml { characters(data) } else { data }, kind)
}

// Studio writes each byte of a character outside ASCII as a character of its own, such as
// &#195;&#169; for an e with an accent, and leaves control characters as they are, which
// the reader of XML does not take.
fn characters(data: Vec<u8>) -> Vec<u8> {
    let control = |b: u8| b < 32 && !b"\t\n\r".contains(&b);
    // The number that stands for one byte at the start of the text, and its length.
    let byte = |text: &[u8]| {
        let digits = text.strip_prefix(b"&#")?;
        let end = digits.iter().take(5).position(|b| *b == b';')?;
        let digits = std::str::from_utf8(&digits[..end]).ok()?;
        let n = match digits.strip_prefix('x') {
            Some(hex) => u8::from_str_radix(hex, 16),
            None => digits.parse(),
        };
        Some((n.ok()?, end + 3))
    };
    if !data.iter().any(|b| control(*b)) && !data.windows(2).any(|w| w == b"&#") {
        return data;
    }
    let mut out = Vec::with_capacity(data.len());
    let mut at = 0;
    while at < data.len() {
        let rest = &data[at..];
        if rest.starts_with(b"<![CDATA[") {
            let end = rest.windows(3).position(|w| w == b"]]>");
            let end = end.map_or(rest.len(), |i| i + 3);
            out.extend(rest[..end].iter().filter(|b| !control(**b)));
            at += end;
        } else if let Some((first, length)) = byte(rest) {
            let mut bytes = vec![first];
            let mut end = length;
            while first >= 128
                && let Some((next, length)) = byte(&rest[end..])
                && next >= 128
            {
                bytes.push(next);
                end += length;
            }
            if first >= 128 && std::str::from_utf8(&bytes).is_ok() {
                out.extend(&bytes);
            } else if !control(first) {
                out.extend(&rest[..end]);
            }
            at += end;
        } else {
            out.extend((!control(rest[0])).then_some(rest[0]));
            at += 1;
        }
    }
    out
}

fn model_items(lua: &Lua, host: &Table, document: Document) -> mlua::Result<Table> {
    let items = document.into_instance_array().map_err(Error::external)?;
    let old = load_pivots(&items, false);
    let out = lua.create_table()?;
    for item in items {
        crate::descriptions::unpack(&item);
        out.raw_push(instance_to_lua(lua, item)?)?;
    }
    migrate_pivots(lua, host, old)?;
    Ok(out)
}

fn migrate_pivots(lua: &Lua, host: &Table, old: Vec<Instance>) -> mlua::Result<()> {
    if !old.is_empty() {
        let list = lua.create_table()?;
        for item in old {
            list.raw_push(instance_to_lua(lua, item)?)?;
        }
        host.get::<Function>("fixPivots")?.call::<()>(list)?;
    }
    Ok(())
}

pub fn run(args: &super::Args) -> Result<()> {
    let game = if let Some(path) = &args.project {
        let game =
            read_document(fs::read(path)?, DocumentKind::Place)?.into_data_model_instance()?;
        crate::descriptions::unpack(&game);
        game
    } else {
        Instance::new_orphaned("DataModel")
    };
    let lua = Lua::new();
    lua.set_memory_limit(args.heap_mib as usize * 1024 * 1024)
        .map_err(|e| anyhow::anyhow!("{e}"))?;
    if args.check {
        return check(&lua, game);
    }
    let old = load_pivots(&[game], true);
    let (init, host) = initialize(&lua, game, args).map_err(|e| anyhow::anyhow!("{e}"))?;
    migrate_pivots(&lua, &host, old).map_err(|e| anyhow::anyhow!("{e}"))?;
    let mut capture = if args.capture != Mode::Off {
        Some(Recorder::start(
            &lua,
            &host,
            args.capture,
            args.capture_dir
                .as_deref()
                .context("Missing capture directory")?,
            args.fps,
            args.seed,
        )?)
    } else {
        None
    };
    if args.session_worker {
        let mut stdout = io::stdout().lock();
        for line in io::stdin().lock().lines() {
            let line = line?;
            let request = serde_json::from_str::<Json>(&line)?;
            if request["tool"] == "set_capture" {
                let mut control = || -> Result<Json> {
                    let mode: Mode = serde_json::from_value(request["mode"].clone())?;
                    if mode == Mode::Off {
                        let frames = capture.take().context("No active capture")?.finish()?;
                        return Ok(json!({"frames":frames}));
                    }
                    ensure!(capture.is_none(), "Already capturing");
                    let path = Path::new(request["dir"].as_str().context("Missing directory")?);
                    capture = Some(Recorder::start(
                        &lua, &host, mode, path, args.fps, args.seed,
                    )?);
                    Ok(json!({"mode":mode}))
                };
                let answer = match control() {
                    Ok(v) => json!({"result":v}),
                    Err(e) => json!({"error":format!("{e:#}")}),
                };
                writeln!(stdout, "{answer}")?;
                stdout.flush()?;
                continue;
            }
            // Taking a picture changes nothing, so it is no step of the session either.
            if request["tool"] == "take_screenshot" {
                let shoot: Function = host.get("shootTo").map_err(|e| anyhow::anyhow!("{e}"))?;
                let id = request["userId"].as_u64();
                let answer = match shoot.call::<(u32, u32)>((
                    id,
                    request["scale"].as_f64().unwrap_or(1.0),
                    request["file"].as_str(),
                    request["world"].as_bool(),
                    request["interface"].as_bool(),
                    request["core"].as_bool(),
                )) {
                    Ok((w, h)) => json!({"result":{"width":w,"height":h}}),
                    Err(e) => json!({"error":format!("{e:#}")}),
                };
                writeln!(stdout, "{answer}")?;
                stdout.flush()?;
                continue;
            }
            let mut answer = match init.call::<String>(line) {
                Ok(s) if s.len() <= 128 * 1024 => {
                    json!({"result":serde_json::from_str::<Json>(&s)?})
                }
                Ok(_) => json!({"error":"Tool output exceeds 128 KiB"}),
                Err(e) => json!({"error":e.to_string().chars().take(8192).collect::<String>()}),
            };
            if answer.get("error").is_some()
                && let Some(recorder) = capture.take()
            {
                match recorder.finish() {
                    Ok(frames) => answer["frames"] = json!(frames),
                    Err(e) => {
                        answer["error"] = json!(format!("{}; capture: {e:#}", answer["error"]))
                    }
                }
            }
            writeln!(stdout, "{answer}")?;
            stdout.flush()?;
            if answer.get("error").is_some() {
                break;
            }
        }
        return Ok(());
    }
    let (name, source) = if let Some(src) = &args.eval {
        ("<eval>".to_owned(), src.to_owned())
    } else {
        ensure!(args.paths.len() == 1, "Expected one worker input");
        let test = &args.paths[0];
        (
            test.display().to_string(),
            fs::read_to_string(test).with_context(|| format!("Reading {}", test.display()))?,
        )
    };
    let result = init
        .call::<()>((source, name))
        .map_err(|e| anyhow::anyhow!("{e}"));
    if args.play
        && let Ok(report) = host.get::<Function>("report")
    {
        let summary = host
            .get::<Function>("status")
            .and_then(|f| f.call::<String>(()))
            .map_err(|e| anyhow::anyhow!("{e}"))?;
        report
            .call::<()>(summary)
            .map_err(|e| anyhow::anyhow!("{e}"))?;
    }
    if let Some(recorder) = capture
        && let Err(e) = recorder.finish()
    {
        if let Err(test) = result {
            anyhow::bail!("{test:#}\nCapture failed: {e:#}")
        }
        return Err(e.context("Capture failed"));
    }
    result
}

fn check(lua: &Lua, game: Instance) -> Result<()> {
    let mut count = 0;
    let mut failed = 0;
    for obj in game.get_descendants() {
        if !obj.is_a("LuaSourceContainer") {
            continue;
        }
        count += 1;
        let name = obj.get_full_name();
        let source = instance_to_lua(lua, obj).and_then(|v| {
            use mlua::ObjectLike;
            v.as_userdata()
                .ok_or_else(|| Error::runtime("Invalid script instance"))?
                .get::<String>("Source")
        });
        let result = source.and_then(|src| {
            lua.load(src)
                .set_mode(mlua::chunk::ChunkMode::Text)
                .set_name(format!("@{name}"))
                .into_function()
        });
        if let Err(err) = result {
            eprintln!("{name}: {err}");
            failed += 1;
        }
    }
    ensure!(count > 0, "No scripts found in this place");
    ensure!(
        failed == 0,
        "{failed} of {count} scripts failed compilation"
    );
    println!("Compiled {count} scripts");
    Ok(())
}

// The voxels of the place's Terrain, if it holds any: the entries that Expanded Terrain
// saves, or the SmoothGrid blob.
enum Voxels {
    Smooth(Vec<u8>),
    Expanded(Vec<(String, Vec<u8>)>),
}
fn saved_terrain(game: &Instance) -> Option<Voxels> {
    use rbx_types::Variant;
    let workspace = game.find_child(|c| c.class == "Workspace")?;
    let terrain = workspace.find_child(|c| c.class == "Terrain")?;
    if let Some(Variant::AssetContentMap(map)) = terrain.get_property("VoxelGridAssetContentMap") {
        if map.bundle_asset_id().is_some() {
            eprintln!(
                "Warning: this place keeps its Expanded Terrain in an uploaded asset. It loads without terrain."
            );
            return None;
        } else if !map.is_empty() {
            let entries = map.iter();
            return Some(Voxels::Expanded(
                entries
                    .map(|(k, v)| (k.clone(), v.clone().into_vec()))
                    .collect(),
            ));
        }
    }
    match terrain.get_property("SmoothGrid") {
        Some(Variant::BinaryString(blob)) => Some(blob.into_vec())
            .filter(|b| b.len() > 3)
            .map(Voxels::Smooth),
        _ => None,
    }
}

// The material slots of the place's Terrain, if it has any saved.
fn saved_slots(game: &Instance) -> Vec<crate::smoothgrid::Slot> {
    use rbx_types::Variant;
    let terrain = (game.find_child(|c| c.class == "Workspace"))
        .and_then(|w| w.find_child(|c| c.class == "Terrain"));
    let blob = match terrain.and_then(|t| t.get_property("Materials")) {
        Some(Variant::SharedString(blob)) if !blob.data().is_empty() => blob,
        _ => return vec![],
    };
    crate::smoothgrid::slots(blob.data()).unwrap_or_else(|e| {
        eprintln!("Warning: the materials of this place's terrain could not be read: {e}");
        vec![]
    })
}

fn initialize(lua: &Lua, game: Instance, args: &super::Args) -> mlua::Result<(Function, Table)> {
    let globals = lua.globals();
    let plain = if args.plain {
        let scope = lua.create_table()?;
        for pair in globals.clone().pairs::<String, Value>() {
            let (k, v) = pair?;
            scope.set(k, v)?;
        }
        Some(scope)
    } else {
        None
    };
    for item in lune_roblox::module(lua.clone())?.pairs::<String, Value>() {
        let (name, value) = item?;
        globals.set(name, value)?;
    }
    let exact: mlua::Function = lua
        .load(include_str!("materials.luau"))
        .set_name("@materials")
        .eval()?;
    let physical: mlua::Table = exact.call(globals.get::<mlua::Table>("PhysicalProperties")?)?;
    globals.set("PhysicalProperties", physical)?;
    let terrain = saved_terrain(&game);
    let slots = saved_slots(&game);
    globals.set("game", instance_to_lua(lua, game)?)?;
    globals.set("require", Value::Nil)?;
    globals.set(
        "warn",
        lua.create_function(|_, message: String| {
            eprintln!("{message}");
            Ok(())
        })?,
    )?;
    let host = lua.create_table()?;
    host.set("screenshots", args.screenshots.is_some())?;
    let shots = args.screenshots.clone();
    host.set(
        "screenshotFile",
        lua.create_function(move |_, name: String| {
            output_file(shots.as_deref(), &name, "png").map_err(Error::external)
        })?,
    )?;
    let recordings = args.recordings.clone();
    host.set(
        "recordingFile",
        lua.create_function(move |_, name: String| {
            output_file(recordings.as_deref(), &name, "wav").map_err(Error::external)
        })?,
    )?;
    if let Some(root) = &args.assets {
        let pictures = local_files(root, &["png"]).map_err(Error::external)?;
        host.set(
            "localPicture",
            lua.create_function(move |_, id: u64| match pictures.get(&id) {
                Some(path) => crate::painter::open(path).map(Some),
                None => Ok(None),
            })?,
        )?;
        let files = local_models(root).map_err(Error::external)?;
        let owner = host.clone();
        host.set(
            "localModel",
            lua.create_function(move |lua, id: u64| {
                let Some(path) = files.get(&id) else {
                    return Ok(None);
                };
                let document =
                    read_document(fs::read(path)?, DocumentKind::Model).map_err(Error::external)?;
                model_items(lua, &owner, document).map(Some)
            })?,
        )?;
    }
    // The instances in a model's bytes, such as the operands a union saves.
    host.set(
        "modelInstances",
        lua.create_function(|lua, data: mlua::LuaString| {
            let items = read_document(data.as_bytes().to_vec(), DocumentKind::Model)
                .and_then(Document::into_instance_array)
                .map_err(Error::external)?;
            let out = lua.create_table()?;
            for (i, item) in items.into_iter().enumerate() {
                crate::descriptions::unpack(&item);
                out.raw_set(i + 1, instance_to_lua(lua, item)?)?;
            }
            Ok(out)
        })?,
    )?;
    // A blob, or the entries of Expanded Terrain by their keys.
    match terrain {
        Some(Voxels::Smooth(blob)) => host.set("savedTerrain", lua.create_string(blob)?)?,
        Some(Voxels::Expanded(entries)) => {
            let saved = lua.create_table()?;
            for (key, data) in entries {
                saved.set(key, lua.create_string(data)?)?;
            }
            host.set("savedTerrain", saved)?;
        }
        None => {}
    }
    // Four values each: the slot, the color, the material and the variant.
    let saved = lua.create_table()?;
    for (slot, color, base, variant) in slots {
        saved.raw_push(slot)?;
        saved.raw_push(color.to_vec())?;
        saved.raw_push(base)?;
        saved.raw_push(variant)?;
    }
    host.set("savedSlots", saved)?;
    // Luau collects in steps that can fall behind, and an allocation past the limit fails
    // even when most of the heap is garbage. So a heap past half the limit is collected
    // whole whenever it has grown by an eighth of the limit since.
    let limit = args.heap_mib as usize * 1024 * 1024;
    let kept = std::cell::Cell::new(0);
    // Memory that a script's own threads take, for SceneAnalysisService.
    host.set(
        "setMemoryGroup",
        lua.create_function(|lua, name: String| lua.set_memory_category(&name))?,
    )?;
    host.set(
        "memoryByGroup",
        lua.create_function(|lua, ()| {
            lua.gc_collect()?;
            let dump = lua.heap_dump()?;
            let sizes = lua.create_table()?;
            for (name, size) in dump.size_by_category() {
                sizes.set(name, size)?;
            }
            Ok(sizes)
        })?,
    )?;
    host.set("collect", lua.create_function(|lua, ()| lua.gc_collect())?)?;
    host.set(
        "tidy",
        lua.create_function(move |lua, ()| {
            if lua.used_memory() > (limit / 2).max(kept.get() + limit / 8) {
                lua.gc_collect()?;
                // One that ends a cycle already under way keeps what was marked by then.
                if lua.used_memory() > limit / 4 {
                    lua.gc_collect()?;
                }
                kept.set(lua.used_memory());
            }
            Ok(())
        })?,
    )?;
    host.set("plain", plain)?;
    host.set("newPlace", args.project.is_none())?;
    host.set("boot", args.boot)?;
    host.set("play", args.play)?;
    host.set("warmup", args.warmup)?;
    host.set("networkLatency", f64::from(args.network_latency) / 1000.)?;
    host.set("serverOnly", args.server_only)?;
    host.set("realClock", args.real_clock)?;
    if args.play
        && let Some(path) = std::env::var_os("RBX_PLAY_REPORT")
    {
        host.set(
            "report",
            lua.create_function(move |_, data: String| {
                fs::write(&path, data)?;
                Ok(())
            })?,
        )?;
    }
    host.set("failOnWarn", args.fail_on_warn || args.strict)?;
    host.set("strict", args.strict)?;
    host.set("studio", !args.no_studio)?;
    host.set("session", args.session_worker)?;
    if args.session_worker {
        let epoch = std::env::var("RBX_SESSION_TIME")
            .ok()
            .and_then(|s| s.parse::<i64>().ok());
        host.set("epoch", epoch)?;
        lua.load(
            r#"
            local log = {}
            local size = 0
            function print(...)
                if size >= 16384 then return end
                local a=table.pack(...)
                for i=1,a.n do a[i]=tostring(a[i]) end
                local line=string.sub(table.concat(a," ",1,a.n),1,16384-size)
                size+=#line+1
                table.insert(log,line)
            end
            warn=print
            function takeLog()
                local result=table.concat(log,"\n")
                log={}
                size=0
                return result
            end
        "#,
        )
        .exec()?;
        host.set("takeLog", globals.get::<Function>("takeLog")?)?;
        globals.set("takeLog", Value::Nil)?;
    }
    host.set("seed", args.seed)?;
    host.set("players", args.players)?;
    host.set("duration", args.duration)?;
    host.set(
        "faults",
        lua.to_value(&serde_json::json!({
            "errorRate":args.datastore_error_rate, "latencyMs":args.datastore_latency,
            "outage":args.simulate_outage, "budget":args.datastore_budget
        }))?,
    )?;
    host.set(
        "method",
        lua.create_function(|lua, (class, key, f): (String, String, Function)| {
            InstanceRegistry::insert_method(lua, &class, &key, f).map_err(Error::external)
        })?,
    )?;
    host.set(
        "property",
        lua.create_function(|lua, (class, key, f): (String, String, Function)| {
            InstanceRegistry::insert_property_getter(lua, &class, &key, f).map_err(Error::external)
        })?,
    )?;
    host.set(
        "setter",
        lua.create_function(|lua, (class, key, f): (String, String, Function)| {
            InstanceRegistry::insert_property_setter(lua, &class, &key, f).map_err(Error::external)
        })?,
    )?;
    // The properties a class saves with a default and scripts may write, its
    // superclasses' included, so a client can start with a service's state. With
    // `fixed`, those a script may only read.
    host.set(
        "writableProperties",
        lua.create_function(|_, (class, fixed): (String, Option<bool>)| {
            let wanted = if fixed == Some(true) {
                "Read"
            } else {
                "ReadWrite"
            };
            let db = lune_roblox::reflection::Database::new();
            let mut names = Vec::new();
            let mut found = db.get_class(&class);
            // The class itself lists the defaults of what it inherits.
            let defaults = found.as_ref().map(|c| c.get_defaults()).unwrap_or_default();
            while let Some(c) = found {
                for (name, property) in c.get_properties() {
                    if defaults.contains_key(&name) && property.get_scriptability_str() == wanted {
                        names.push(name);
                    }
                }
                found = c.get_superclass().and_then(|s| db.get_class(s));
            }
            names.sort();
            Ok(names)
        })?,
    )?;
    // The properties of a class and its superclasses that hold an instance, other
    // than Parent and read-only ones such as AssemblyRootPart, so a client's copies
    // can point at its own instances.
    host.set(
        "refProperties",
        lua.create_function(|_, class: String| {
            let db = rbx_reflection_database::get().map_err(Error::external)?;
            let mut names = Vec::new();
            let mut found = db.classes.get(class.as_str());
            while let Some(c) = found {
                for (name, property) in &c.properties {
                    if *name != "Parent"
                        && !matches!(property.scriptability, rbx_reflection::Scriptability::Read)
                        && matches!(
                            property.data_type,
                            rbx_reflection::DataType::Value(rbx_types::VariantType::Ref)
                        )
                    {
                        names.push(name.to_string());
                    }
                }
                found = c.superclass.and_then(|s| db.classes.get(s));
            }
            names.sort();
            Ok(names)
        })?,
    )?;
    // Whether the instance model lists a property for a class or its superclasses,
    // or for any class when no class is given.
    host.set(
        "isProperty",
        lua.create_function(|_, (class, key): (Option<String>, String)| {
            let db = lune_roblox::reflection::Database::new();
            let Some(class) = class else {
                return Ok(db.get_class_names().iter().any(|name| {
                    db.get_class(name)
                        .is_some_and(|c| c.get_properties().contains_key(&key))
                }));
            };
            let mut found = db.get_class(&class);
            while let Some(c) = found {
                if c.get_properties().contains_key(&key) {
                    return Ok(true);
                }
                found = c.get_superclass().and_then(|s| db.get_class(s));
            }
            Ok(false)
        })?,
    )?;
    crate::compile::install(lua, &host)?;
    host.set(
        "resolve",
        lua.create_function(|_, (parent, request): (String, String)| {
            if !request.starts_with("./") && !request.starts_with("../") {
                return Err(Error::runtime(
                    "Expected a relative Luau path or ModuleScript",
                ));
            }
            let base = Path::new(&parent)
                .parent()
                .unwrap_or(Path::new("."))
                .join(&request);
            let mut candidates = Vec::new();
            for ext in ["luau", "lua"] {
                if base.extension().is_some_and(|e| e == ext) {
                    candidates.push(base.clone())
                }
                candidates.push(base.with_added_extension(ext));
                candidates.push(base.join(format!("init.{ext}")));
            }
            let mut files = candidates.into_iter().filter(|p| p.is_file());
            let file = files
                .next()
                .ok_or_else(|| Error::runtime(format!("Cannot resolve {request} from {parent}")))?;
            if files.next().is_some() {
                return Err(Error::runtime(format!("Ambiguous module {request}")));
            }
            let file = file.canonicalize()?;
            Ok((
                file.to_string_lossy().into_owned(),
                fs::read_to_string(file)?,
            ))
        })?,
    )?;
    host.set(
        "encode",
        lua.create_function(|lua, v: Value| {
            Ok(lua.from_value::<serde_json::Value>(v)?.to_string())
        })?,
    )?;
    host.set(
        "decode",
        lua.create_function(|lua, s: String| {
            lua.to_value(&serde_json::from_str::<serde_json::Value>(&s).map_err(Error::external)?)
        })?,
    )?;
    if args.session_worker {
        host.set("resolve", Value::Nil)?;
    }
    lua.set_compiler(crate::compile::compiler());
    lua.enable_jit(false);
    lua.sandbox(true)?;
    let scheduler: Function = lua
        .load(include_str!("scheduler.luau"))
        .set_name("@scheduler")
        .eval()?;
    let stores: Function = lua
        .load(include_str!("datastore.luau"))
        .set_name("@datastore")
        .eval()?;
    let clients: Function = lua
        .load(include_str!("clients.luau"))
        .set_name("@clients")
        .eval()?;
    let agent: Function = lua
        .load(include_str!("agent.luau"))
        .set_name("@agent")
        .eval()?;
    crate::random::install(lua, &host)?;
    crate::datatypes::install(lua, &host)?;
    crate::frames::install(lua, &host)?;
    crate::encoding::install(lua, &host)?;
    crate::text::install(lua, &host)?;
    crate::fonts::install(lua, &host)?;
    crate::painter::install(lua, &host)?;
    host.set("pixels", crate::pixels::table(lua)?)?;
    crate::scene::install(lua, &host)?;
    crate::clothes::install(lua, &host)?;
    let sounds = match &args.assets {
        Some(root) => local_files(root, &crate::sound::KINDS).map_err(Error::external)?,
        None => Default::default(),
    };
    crate::sound::install(lua, &host, sounds)?;
    crate::reads::install(lua, &host)?;
    crate::physics::install(lua, &host)?;
    crate::reflect::install(lua, &host)?;
    host.set(
        "services",
        lua.load(include_str!("services.luau"))
            .set_name("@services")
            .eval::<Function>()?,
    )?;
    host.set(
        "globals",
        crate::compile::native(lua, || {
            lua.load(include_str!("globals.luau"))
                .set_name("@globals")
                .eval::<Function>()
        })?,
    )?;
    host.set(
        "voxels",
        lua.load(include_str!("voxels.luau"))
            .set_name("@voxels")
            .eval::<Function>()?,
    )?;
    host.set(
        "images",
        lua.load(include_str!("images.luau"))
            .set_name("@images")
            .eval::<Function>()?,
    )?;
    host.set(
        "meshes",
        lua.load(include_str!("meshes.luau"))
            .set_name("@meshes")
            .eval::<Function>()?,
    )?;
    host.set(
        "calls",
        lua.load(include_str!("calls.luau"))
            .set_name("@calls")
            .eval::<Function>()?,
    )?;
    host.set(
        "logs",
        lua.load(include_str!("logs.luau"))
            .set_name("@logs")
            .eval::<Function>()?,
    )?;
    host.set(
        "content",
        lua.load(include_str!("content.luau"))
            .set_name("@content")
            .eval::<Function>()?,
    )?;
    host.set(
        "platform",
        lua.load(include_str!("platform.luau"))
            .set_name("@platform")
            .eval::<Function>()?,
    )?;
    host.set(
        "avatarEditor",
        lua.load(include_str!("avatareditor.luau"))
            .set_name("@avatareditor")
            .eval::<Function>()?,
    )?;
    host.set(
        "captures",
        lua.load(include_str!("captures.luau"))
            .set_name("@captures")
            .eval::<Function>()?,
    )?;
    host.set(
        "commerce",
        lua.load(include_str!("commerce.luau"))
            .set_name("@commerce")
            .eval::<Function>()?,
    )?;
    host.set(
        "generation",
        lua.load(include_str!("generation.luau"))
            .set_name("@generation")
            .eval::<Function>()?,
    )?;
    host.set(
        "effects",
        lua.load(include_str!("effects.luau"))
            .set_name("@effects")
            .eval::<Function>()?,
    )?;
    host.set(
        "encoding",
        lua.load(include_str!("encoding.luau"))
            .set_name("@encoding")
            .eval::<Function>()?,
    )?;
    host.set(
        "properties",
        lua.load(include_str!("properties.luau"))
            .set_name("@properties")
            .eval::<Function>()?,
    )?;
    host.set(
        "layoutEngine",
        lua.load(include_str!("layout.luau"))
            .set_name("@layout")
            .eval::<Function>()?,
    )?;
    host.set(
        "textEngine",
        lua.load(include_str!("texts.luau"))
            .set_name("@texts")
            .eval::<Function>()?,
    )?;
    host.set(
        "translations",
        lua.load(include_str!("words.luau"))
            .set_name("@words")
            .eval::<Function>()?,
    )?;
    host.set(
        "caretEngine",
        lua.load(include_str!("carets.luau"))
            .set_name("@carets")
            .eval::<Function>()?,
    )?;
    host.set(
        "pictures",
        lua.load(include_str!("pictures.luau"))
            .set_name("@pictures")
            .eval::<Function>()?,
    )?;
    host.set(
        "sparks",
        lua.load(include_str!("sparks.luau"))
            .set_name("@sparks")
            .eval::<Function>()?,
    )?;
    host.set(
        "embers",
        lua.load(include_str!("embers.luau"))
            .set_name("@embers")
            .eval::<Function>()?,
    )?;
    host.set(
        "plumes",
        lua.load(include_str!("plumes.luau"))
            .set_name("@plumes")
            .eval::<Function>()?,
    )?;
    host.set(
        "rigging",
        lua.load(include_str!("rigging.luau"))
            .set_name("@rigging")
            .eval::<Function>()?,
    )?;
    host.set(
        "clothes",
        lua.load(include_str!("clothes.luau"))
            .set_name("@clothes")
            .eval::<Function>()?,
    )?;
    host.set(
        "viewports",
        lua.load(include_str!("viewports.luau"))
            .set_name("@viewports")
            .eval::<Function>()?,
    )?;
    host.set(
        "boards",
        lua.load(include_str!("boards.luau"))
            .set_name("@boards")
            .eval::<Function>()?,
    )?;
    host.set(
        "looks",
        lua.load(include_str!("looks.luau"))
            .set_name("@looks")
            .eval::<Table>()?,
    )?;
    host.set(
        "views",
        lua.load(include_str!("views.luau"))
            .set_name("@views")
            .eval::<Function>()?,
    )?;
    host.set(
        "dragDetectors",
        lua.load(include_str!("dragdetectors.luau"))
            .set_name("@dragdetectors")
            .eval::<Function>()?,
    )?;
    host.set(
        "keyframes",
        lua.load(include_str!("keyframes.luau"))
            .set_name("@keyframes")
            .eval::<Function>()?,
    )?;
    host.set(
        "adornments",
        lua.load(include_str!("adornments.luau"))
            .set_name("@adornments")
            .eval::<Function>()?,
    )?;
    host.set(
        "ik",
        lua.load(include_str!("ik.luau"))
            .set_name("@ik")
            .eval::<Function>()?,
    )?;
    host.set(
        "archivable",
        lua.load(include_str!("archivable.luau"))
            .set_name("@archivable")
            .eval::<Function>()?,
    )?;
    host.set(
        "status",
        lua.load(include_str!("status.luau"))
            .set_name("@status")
            .eval::<Function>()?,
    )?;
    host.set(
        "descriptions",
        lua.load(include_str!("descriptions.luau"))
            .set_name("@descriptions")
            .eval::<Function>()?,
    )?;
    host.set(
        "touches",
        lua.load(include_str!("touches.luau"))
            .set_name("@touches")
            .eval::<Function>()?,
    )?;
    host.set(
        "tools",
        lua.load(include_str!("tools.luau"))
            .set_name("@tools")
            .eval::<Function>()?,
    )?;
    host.set("bodiesText", include_str!("bodies.txt"))?;
    host.set(
        "bodies",
        lua.load(include_str!("bodies.luau"))
            .set_name("@bodies")
            .eval::<Function>()?,
    )?;
    host.set(
        "prompts",
        lua.load(include_str!("prompts.luau"))
            .set_name("@prompts")
            .eval::<Function>()?,
    )?;
    host.set(
        "sensors",
        lua.load(include_str!("sensors.luau"))
            .set_name("@sensors")
            .eval::<Function>()?,
    )?;
    host.set(
        "modelScale",
        lua.load(include_str!("modelscale.luau"))
            .set_name("@modelscale")
            .eval::<Function>()?,
    )?;
    host.set(
        "controllers",
        lua.load(include_str!("controllers.luau"))
            .set_name("@controllers")
            .eval::<Function>()?,
    )?;
    host.set(
        "stats",
        lua.load(include_str!("stats.luau"))
            .set_name("@stats")
            .eval::<Function>()?,
    )?;
    host.set(
        "skateboards",
        lua.load(include_str!("skateboards.luau"))
            .set_name("@skateboards")
            .eval::<Function>()?,
    )?;
    host.set(
        "bins",
        lua.load(include_str!("bins.luau"))
            .set_name("@bins")
            .eval::<Function>()?,
    )?;
    host.set(
        "movers",
        lua.load(include_str!("movers.luau"))
            .set_name("@movers")
            .eval::<Function>()?,
    )?;
    host.set(
        "animationCurves",
        lua.load(include_str!("curves.luau"))
            .set_name("@curves")
            .eval::<Function>()?,
    )?;
    host.set(
        "constrainedValues",
        lua.load(include_str!("constrained.luau"))
            .set_name("@constrained")
            .eval::<Function>()?,
    )?;
    host.set(
        "matchmaking",
        lua.load(include_str!("matchmaking.luau"))
            .set_name("@matchmaking")
            .eval::<Function>()?,
    )?;
    host.set(
        "procedural",
        lua.load(include_str!("procedural.luau"))
            .set_name("@procedural")
            .eval::<Function>()?,
    )?;
    host.set(
        "tweens",
        lua.load(include_str!("tweens.luau"))
            .set_name("@tweens")
            .eval::<Function>()?,
    )?;
    host.set(
        "welds",
        lua.load(include_str!("welds.luau"))
            .set_name("@welds")
            .eval::<Function>()?,
    )?;
    host.set(
        "legacyHinges",
        lua.load(include_str!("hinges.luau"))
            .set_name("@hinges")
            .eval::<Function>()?,
    )?;
    host.set(
        "tracks",
        lua.load(include_str!("tracks.luau"))
            .set_name("@tracks")
            .eval::<Function>()?,
    )?;
    host.set(
        "videos",
        lua.load(include_str!("videos.luau"))
            .set_name("@videos")
            .eval::<Function>()?,
    )?;
    host.set(
        "gamepadCursorSetup",
        lua.load(include_str!("gamepadcursor.luau"))
            .set_name("@gamepadcursor")
            .eval::<Function>()?,
    )?;
    host.set(
        "serialization",
        lua.load(include_str!("serialization.luau"))
            .set_name("@serialization")
            .eval::<Function>()?,
    )?;
    host.set(
        "recommendations",
        lua.load(include_str!("recommendations.luau"))
            .set_name("@recommendations")
            .eval::<Function>()?,
    )?;
    // Studio's reflection data, from tests/parity/dump_reflection.luau.
    host.set(
        "reflectionData",
        lua.create_function(|_, ()| Ok(include_str!("reflection.txt")))?,
    )?;
    host.set(
        "reflection",
        lua.load(include_str!("reflection.luau"))
            .set_name("@reflection")
            .eval::<Function>()?,
    )?;
    host.set(
        "rigs",
        lua.load(include_str!("rigs.luau"))
            .set_name("@rigs")
            .eval::<Function>()?,
    )?;
    host.set(
        "wraps",
        lua.load(include_str!("wraps.luau"))
            .set_name("@wraps")
            .eval::<Function>()?,
    )?;
    host.set(
        "water",
        lua.load(include_str!("water.luau"))
            .set_name("@water")
            .eval::<Function>()?,
    )?;
    host.set(
        "fluids",
        lua.load(include_str!("fluids.luau"))
            .set_name("@fluids")
            .eval::<Function>()?,
    )?;
    host.set(
        "drawings",
        lua.load(include_str!("drawings.luau"))
            .set_name("@drawings")
            .eval::<Function>()?,
    )?;
    host.set(
        "groupIds",
        lua.load(include_str!("groupids.luau"))
            .set_name("@groupids")
            .eval::<Function>()?,
    )?;
    host.set(
        "chatWindow",
        lua.load(include_str!("chatwindow.luau"))
            .set_name("@chatwindow")
            .eval::<Function>()?,
    )?;
    host.set(
        "coreGui",
        lua.load(include_str!("coregui.luau"))
            .set_name("@coregui")
            .eval::<Function>()?,
    )?;
    host.set(
        "coreSettings",
        lua.load(include_str!("coresettings.luau"))
            .set_name("@coresettings")
            .eval::<Function>()?,
    )?;
    host.set(
        "legacy",
        lua.load(include_str!("legacy.luau"))
            .set_name("@legacy")
            .eval::<Function>()?,
    )?;
    host.set(
        "retired",
        lua.load(include_str!("retired.luau"))
            .set_name("@retired")
            .eval::<Function>()?,
    )?;
    host.set(
        "haptics",
        lua.load(include_str!("haptics.luau"))
            .set_name("@haptics")
            .eval::<Function>()?,
    )?;
    host.set(
        "configs",
        lua.load(include_str!("configs.luau"))
            .set_name("@configs")
            .eval::<Function>()?,
    )?;
    host.set(
        "joints",
        lua.load(include_str!("joints.luau"))
            .set_name("@joints")
            .eval::<Function>()?,
    )?;
    host.set(
        "hearing",
        lua.load(include_str!("hearing.luau"))
            .set_name("@hearing")
            .eval::<Function>()?,
    )?;
    host.set(
        "sounds",
        lua.load(include_str!("sounds.luau"))
            .set_name("@sounds")
            .eval::<Function>()?,
    )?;
    host.set(
        "audio",
        lua.load(include_str!("audio.luau"))
            .set_name("@audio")
            .eval::<Function>()?,
    )?;
    host.set(
        "inputActions",
        lua.load(include_str!("inputactions.luau"))
            .set_name("@inputactions")
            .eval::<Function>()?,
    )?;
    host.set(
        "assets",
        lua.load(include_str!("assets.luau"))
            .set_name("@assets")
            .eval::<Function>()?,
    )?;
    host.set(
        "pointer",
        lua.load(include_str!("pointer.luau"))
            .set_name("@pointer")
            .eval::<Function>()?,
    )?;
    host.set(
        "touchScrolling",
        lua.load(include_str!("touchscroll.luau"))
            .set_name("@touchscroll")
            .eval::<Function>()?,
    )?;
    host.set(
        "virtualinput",
        lua.load(include_str!("virtualinput.luau"))
            .set_name("@virtualinput")
            .eval::<Function>()?,
    )?;
    host.set(
        "webstreams",
        lua.load(include_str!("webstreams.luau"))
            .set_name("@webstreams")
            .eval::<Function>()?,
    )?;
    host.set(
        "avatarCreation",
        lua.load(include_str!("avatarcreation.luau"))
            .set_name("@avatarcreation")
            .eval::<Function>()?,
    )?;
    host.set(
        "csg",
        lua.load(include_str!("csg.luau"))
            .set_name("@csg")
            .eval::<Function>()?,
    )?;
    host.set(
        "styles",
        lua.load(include_str!("styles.luau"))
            .set_name("@styles")
            .eval::<Function>()?,
    )?;
    host.set(
        "accessories",
        lua.load(include_str!("accessories.luau"))
            .set_name("@accessories")
            .eval::<Function>()?,
    )?;
    host.set(
        "dressing",
        lua.load(include_str!("dressing.luau"))
            .set_name("@dressing")
            .eval::<Function>()?,
    )?;
    host.set(
        "bodyrig",
        lua.load(include_str!("bodyrig.luau"))
            .set_name("@bodyrig")
            .eval::<Function>()?,
    )?;
    host.set(
        "avatarRules",
        lua.load(include_str!("avatarrules.luau"))
            .set_name("@avatarrules")
            .eval::<Function>()?,
    )?;
    host.set(
        "characterScripts",
        lua.load(include_str!("characterscripts.luau"))
            .set_name("@characterscripts")
            .eval::<Function>()?,
    )?;
    host.set(
        "playerScripts",
        lua.load(include_str!("playerscripts.luau"))
            .set_name("@playerscripts")
            .eval::<Function>()?,
    )?;
    let chat = lua.create_table()?;
    for (name, source) in LEGACY_CHAT {
        chat.set(name, source)?;
    }
    host.set("legacyChatSources", chat)?;
    host.set(
        "legacyChat",
        lua.load(include_str!("oldchat.luau"))
            .set_name("@oldchat")
            .eval::<Function>()?,
    )?;
    host.set(
        "collections",
        lua.load(include_str!("collections.luau"))
            .set_name("@collections")
            .eval::<Function>()?,
    )?;
    host.set(
        "changes",
        lua.load(include_str!("changes.luau"))
            .set_name("@changes")
            .eval::<Function>()?,
    )?;
    host.set(
        "guises",
        lua.load(include_str!("guises.luau"))
            .set_name("@guises")
            .eval::<Function>()?,
    )?;
    host.set(
        "copies",
        lua.load(include_str!("copies.luau"))
            .set_name("@copies")
            .eval::<Function>()?,
    )?;
    host.set(
        "swimming",
        lua.load(include_str!("swimming.luau"))
            .set_name("@swimming")
            .eval::<Function>()?,
    )?;
    host.set(
        "walking",
        lua.load(include_str!("walking.luau"))
            .set_name("@walking")
            .eval::<Function>()?,
    )?;
    host.set(
        "links",
        lua.load(include_str!("links.luau"))
            .set_name("@links")
            .eval::<Function>()?,
    )?;
    host.set(
        "regions",
        lua.load(include_str!("regions.luau"))
            .set_name("@regions")
            .eval::<Function>()?,
    )?;
    host.set(
        "leavers",
        lua.load(include_str!("quits.luau"))
            .set_name("@quits")
            .eval::<Function>()?,
    )?;
    host.set(
        "poses",
        lua.load(include_str!("poses.luau"))
            .set_name("@poses")
            .eval::<Function>()?,
    )?;
    host.set(
        "composition",
        lua.load(include_str!("composition.luau"))
            .set_name("@composition")
            .eval::<Function>()?,
    )?;
    host.set(
        "testing",
        lua.load(include_str!("testing.luau"))
            .set_name("@testing")
            .eval::<Function>()?,
    )?;
    host.set(
        "unreleased",
        lua.load(include_str!("unreleased.luau"))
            .set_name("@unreleased")
            .eval::<Function>()?,
    )?;
    host.set(
        "libraries",
        lua.load(include_str!("libraries.luau"))
            .set_name("@libraries")
            .eval::<Function>()?,
    )?;
    host.set("limits", include_str!("limits.txt"))?;
    host.set(
        "engineErrors",
        crate::compile::native(lua, || {
            lua.load(include_str!("faults.luau"))
                .set_name("@faults")
                .eval::<Function>()
        })?,
    )?;
    host.set(
        "argumentRules",
        lua.load(include_str!("arguments.luau"))
            .set_name("@arguments")
            .eval::<Function>()?,
    )?;
    host.set(
        "datatypeRules",
        crate::compile::native(lua, || {
            lua.load(include_str!("values.luau"))
                .set_name("@values")
                .eval::<Function>()
        })?,
    )?;
    host.set(
        "handles",
        lua.load(include_str!("handles.luau"))
            .set_name("@handles")
            .eval::<Function>()?,
    )?;
    let init = crate::compile::native(lua, || {
        lua.load(include_str!("server.luau"))
            .set_name("@server")
            .into_function()
    })?
    .call((host.clone(), scheduler, stores, clients, agent))?;
    Ok((init, host))
}
