// Compiles a place's scripts and the simulator's own as Roblox does: with globals looked
// up once and the built-in functions called directly, which Luau does for environments
// marked safe.
use mlua::chunk::{ChunkMode, Compiler};
use mlua::{Function, Lua, Result, Table, Value};

// Globals whose members change, so they are read each time. Luau knows of _G itself.
const CHANGING: [&str; 9] = [
    "game",
    "Game",
    "workspace",
    "Workspace",
    "script",
    "shared",
    "plugin",
    "headless",
    "host",
];
const LIBRARIES: [&str; 6] = ["math", "bit32", "string", "table", "buffer", "vector"];

/// For the simulator's own modules, some of which replace members of Enum.
pub fn compiler() -> Compiler {
    Compiler::new().set_mutable_globals(CHANGING.iter().copied().chain(["Enum"]))
}

/// The source with the globals that Luau has instructions of their own for, and that the
/// environment has its own version of, marked as ones the script sets: then it calls
/// them as it does others. The mark goes on the first line of code, after the comments
/// that may hold directives, so that every line keeps its number.
fn marked(src: &str, replaced: &[String]) -> String {
    let own: Vec<&str> = ["pcall", "xpcall", "pairs", "ipairs", "next"]
        .into_iter()
        .filter(|name| replaced.iter().any(|r| r == name))
        .collect();
    if own.is_empty() {
        return src.into();
    }
    let mut at = 0;
    for line in src.split_inclusive('\n') {
        let text = line.trim_start();
        if !(text.is_empty() || text.starts_with("--") && !text.starts_with("--[")) {
            break;
        }
        at += line.len();
    }
    let names = own.join(",");
    format!(
        "{}if nil then {names}={names} end {}",
        &src[..at],
        &src[at..]
    )
}

/// Loads code as machine code, where the computer allows it. That takes longer than
/// loading it plainly, so it is for a place's scripts and the few modules of the
/// simulator that every read, write and call goes through.
pub fn native<T>(lua: &Lua, load: impl FnOnce() -> Result<T>) -> Result<T> {
    lua.enable_jit(true);
    let loaded = load();
    lua.enable_jit(false);
    loaded
}

/// The built-in functions that an environment has its own version of: a direct call
/// would pass those by.
fn replaced(lua: &Lua, base: &Table, env: &Table) -> Result<Vec<String>> {
    let mut names = Vec::new();
    let mut compare = |ours: &Table, theirs: &Table, library: &str| -> Result<()> {
        for pair in theirs.pairs::<String, Value>() {
            let (name, value) = pair?;
            if value.is_function() && ours.get::<Value>(name.as_str())? != value {
                names.push(format!("{library}{name}"));
            }
        }
        Ok(())
    };
    // The globals of a sandboxed state are behind an empty table.
    let whole = base
        .metatable()
        .and_then(|meta| meta.get::<Table>("__index").ok())
        .unwrap_or_else(|| base.clone());
    compare(env, &whole, "")?;
    for library in LIBRARIES {
        let theirs: Table = base.get(library)?;
        match env.get::<Value>(library)? {
            Value::Table(ours) => compare(&ours, &theirs, &format!("{library}."))?,
            _ => compare(&lua.create_table()?, &theirs, &format!("{library}."))?,
        }
    }
    Ok(names)
}

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    let (base, all) = (lua.globals(), lua.globals());
    // Luau looks globals up in those of the running thread, which must be env.
    host.set(
        "compile",
        lua.create_function(move |lua, (src, name, env): (String, String, Table)| {
            env.set_safeenv(true);
            let replaced = replaced(lua, &base, &env)?;
            let src = marked(&src, &replaced);
            // Studio plays scripts with short local functions inlined, which its stacks and
            // error positions show.
            let compiler = Compiler::new()
                .set_optimization_level(2)
                .set_mutable_globals(CHANGING)
                .set_disabled_builtins(replaced);
            native(lua, || {
                lua.load(src)
                    .set_mode(ChunkMode::Text)
                    .set_name(format!("@{name}"))
                    .set_compiler(compiler)
                    .set_environment(env)
                    .into_function()
            })
        })?,
    )?;
    // A chunk run with loadstring may change any global of the script that loads it.
    host.set(
        "unsafeEnvironment",
        lua.create_function(|_, env: Table| {
            env.set_safeenv(false);
            Ok(())
        })?,
    )?;
    // What getfenv gives, which also marks the environment as one that may change. That
    // makes all code in it slower.
    host.set(
        "environment",
        lua.create_function(move |_, of: Option<Function>| {
            Ok(match of {
                Some(function) => function.environment(),
                None => Some(all.clone()),
            })
        })?,
    )
}
