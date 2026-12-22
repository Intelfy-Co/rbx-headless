// Lookups in src/reflection.txt, the engine's own list of classes and members, for the
// rules a failed or unusual property access needs, and Roblox's JSON forms.
use crate::encoding;
use lune_roblox::instance::Instance;
use mlua::{Error, Lua, MultiValue, Result, Table, Value};
use std::{collections::HashMap, ffi::c_void, fmt::Write, sync::OnceLock};

struct Member {
    kind: &'static str,
    // engine/script/enum/instance
    ty: &'static str,
    readable: bool,
    writable: bool,
}
struct Class {
    superclass: &'static str,
    permit: &'static str,
    // Capabilities creating it needs, as SecurityCapability values.
    needs: &'static str,
    members: HashMap<&'static str, Member>,
}

// Services Studio lets a script create although it lists them as GetService classes.
const CREATABLE_SERVICES: [&str; 5] = [
    "HeightmapImporterService",
    "MemoryStoreService",
    "ProximityPromptService",
    "TestService",
    "VirtualInputManager",
];

fn classes() -> &'static HashMap<&'static str, Class> {
    static CLASSES: OnceLock<HashMap<&'static str, Class>> = OnceLock::new();
    CLASSES.get_or_init(|| {
        let mut all: HashMap<&'static str, Class> = HashMap::new();
        let mut current = "";
        for line in include_str!("reflection.txt").lines() {
            let f: Vec<&'static str> = line.split('\t').collect();
            let at = |i: usize| f.get(i).copied().unwrap_or("");
            if at(0) == "C" {
                current = at(1);
                all.insert(
                    current,
                    Class {
                        superclass: at(2),
                        permit: at(4),
                        needs: at(5),
                        members: HashMap::new(),
                    },
                );
            } else if let Some(class) = all.get_mut(current) {
                let property = at(0) == "P";
                class.members.insert(
                    at(1),
                    Member {
                        kind: at(0),
                        ty: if property { at(3) } else { "" },
                        readable: !property || at(4) != "-",
                        writable: property && at(6) != "-",
                    },
                );
            }
        }
        all
    })
}

fn find(
    class: &str,
    wanted: impl Fn(&str, &Member) -> bool,
) -> Option<(&'static str, &'static Member)> {
    let mut class = classes().get(class);
    while let Some(c) = class {
        if let Some((name, member)) = c.members.iter().find(|(name, m)| wanted(name, m)) {
            return Some((name, member));
        }
        class = classes().get(c.superclass);
    }
    None
}

// A table with a value at 1 is an array up to its length, an empty one too, and any
// other is an object. Values JSON cannot hold are null.
fn encode(out: &mut String, value: &Value, open: &mut Vec<*const c_void>) -> Result<()> {
    match value {
        Value::Boolean(b) => out.push_str(if *b { "true" } else { "false" }),
        Value::Integer(n) => write!(out, "{n}").map_err(Error::external)?,
        Value::Number(n) if n.is_nan() => {
            out.push_str(r#"{"m":null,"t":"numeric","v":"nan"}"#);
        }
        Value::Number(n) if n.is_infinite() => {
            let v = if *n > 0.0 { "inf" } else { "-inf" };
            write!(out, r#"{{"m":null,"t":"numeric","v":"{v}"}}"#).map_err(Error::external)?;
        }
        Value::Number(n) if n.fract() == 0.0 && n.abs() < 1e21 => {
            write!(out, "{n:.0}").map_err(Error::external)?;
        }
        Value::Number(n) => out.push_str(&serde_json::json!(n).to_string()),
        Value::String(s) => {
            out.push_str(&serde_json::Value::from(s.to_string_lossy()).to_string());
        }
        Value::Buffer(b) => {
            let text = encoding::base64(&b.to_vec());
            write!(out, r#"{{"m":null,"t":"buffer","base64":"{text}"}}"#)
                .map_err(Error::external)?;
        }
        Value::Table(t) => {
            let id = t.to_pointer();
            if open.contains(&id) {
                return Err(Error::runtime("tables cannot be cyclic"));
            }
            open.push(id);
            if !t.raw_get::<Value>(1)?.is_nil() || t.is_empty() {
                out.push('[');
                for i in 1..=t.raw_len() {
                    if i > 1 {
                        out.push(',');
                    }
                    encode(out, &t.raw_get::<Value>(i)?, open)?;
                }
                out.push(']');
            } else {
                let mut entries = Vec::new();
                for pair in t.pairs::<Value, Value>() {
                    let (key, value) = pair?;
                    let key = match key {
                        Value::String(s) => s.to_string_lossy(),
                        Value::Integer(n) => n.to_string(),
                        Value::Number(n) => format!("{:.0}", n.trunc()),
                        Value::UserData(ud) if ud.is::<Instance>() => {
                            format!("<Instance> ({})", ud.borrow::<Instance>()?.get_name())
                        }
                        _ => return Err(Error::runtime("Invalid table key type used")),
                    };
                    entries.push((key, value));
                }
                // Roblox leaves the order open; sorting keeps runs the same.
                entries.sort_by(|a, b| a.0.cmp(&b.0));
                out.push('{');
                for (i, (key, value)) in entries.iter().enumerate() {
                    if i > 0 {
                        out.push(',');
                    }
                    out.push_str(&serde_json::Value::from(key.as_str()).to_string());
                    out.push(':');
                    encode(out, value, open)?;
                }
                out.push('}');
            }
            open.pop();
        }
        Value::UserData(ud) if ud.type_name()? == "Secret" => {
            return Err(Error::runtime("A Secret cannot be encoded as JSON"));
        }
        _ => out.push_str("null"),
    }
    Ok(())
}

fn decode(lua: &Lua, value: serde_json::Value) -> Result<Value> {
    use serde_json::Value as Json;
    Ok(match value {
        Json::Null => Value::Nil,
        Json::Bool(b) => Value::Boolean(b),
        Json::Number(n) => Value::Number(n.as_f64().unwrap_or(f64::NAN)),
        Json::String(s) => Value::String(lua.create_string(s)?),
        Json::Array(list) => {
            let table = lua.create_table_with_capacity(list.len(), 0)?;
            for (i, item) in list.into_iter().enumerate() {
                table.raw_set(i + 1, decode(lua, item)?)?;
            }
            Value::Table(table)
        }
        Json::Object(map) => {
            if map.len() == 3 && map.get("m") == Some(&Json::Null) {
                let text = |key: &str| map.get(key).and_then(Json::as_str);
                match (text("t"), text("v"), text("base64")) {
                    (Some("numeric"), Some("nan"), _) => return Ok(Value::Number(f64::NAN)),
                    (Some("numeric"), Some("inf"), _) => return Ok(Value::Number(f64::INFINITY)),
                    (Some("numeric"), Some("-inf"), _) => {
                        return Ok(Value::Number(f64::NEG_INFINITY));
                    }
                    (Some("buffer"), _, Some(data)) => {
                        if let Some(bytes) = encoding::unbase64(data) {
                            return Ok(Value::Buffer(lua.create_buffer(bytes)?));
                        }
                    }
                    _ => {}
                }
            }
            let table = lua.create_table()?;
            for (key, item) in map {
                table.raw_set(key, decode(lua, item)?)?;
            }
            Value::Table(table)
        }
    })
}

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    // Whether Instance.new makes a class for a game script, and the capability it lacks
    // for one it cannot make.
    host.set(
        "creatable",
        lua.create_function(|_, class: String| {
            let service = CREATABLE_SERVICES.contains(&class.as_str());
            let Some(found) = classes().get(class.as_str()).filter(|c| c.permit == "N") else {
                return Ok((service, None));
            };
            let lacking = found.needs.split(',').find_map(|need| match need {
                "25" => Some("WritePlayer"),
                "23" => Some("Plugin"),
                "26" => Some("RobloxScript"),
                "29" => Some("InternalTest"),
                _ => None,
            });
            Ok((lacking.is_none(), lacking))
        })?,
    )?;
    // A member's kind (P, M or E), type, and whether scripts can read and write it.
    host.set(
        "member",
        lua.create_function(|_, (class, key): (String, String)| {
            Ok(match find(&class, |name, _| name == key) {
                Some((_, m)) => (Some(m.kind), Some(m.ty), m.readable, m.writable),
                None => (None, None, false, false),
            })
        })?,
    )?;
    // The current spelling of a deprecated lower-case member, such as Size for size.
    host.set(
        "memberTwin",
        lua.create_function(|_, (class, key): (String, String)| {
            Ok(find(&class, |name, _| {
                name != key
                    && name.eq_ignore_ascii_case(&key)
                    && name.starts_with(char::is_uppercase)
            })
            .map(|(name, _)| name))
        })?,
    )?;
    // A chunk with a given environment, or nil and why it does not compile.
    host.set(
        "loadstring",
        lua.create_function(|lua, (src, name, env): (mlua::LuaString, String, Table)| {
            let chunk = lua
                .load(src.as_bytes().to_vec())
                .set_mode(mlua::chunk::ChunkMode::Text)
                .set_name(name)
                .set_environment(env)
                .into_function();
            Ok(match chunk {
                Ok(f) => (Some(f), None),
                Err(Error::SyntaxError { message, .. }) => (None, Some(message)),
                Err(e) => (None, Some(e.to_string())),
            })
        })?,
    )?;
    host.set(
        "toJSON",
        lua.create_function(|_, value: MultiValue| {
            let mut out = String::new();
            let value = value.into_iter().next().unwrap_or(Value::Nil);
            encode(&mut out, &value, &mut Vec::new())?;
            Ok(out)
        })?,
    )?;
    host.set(
        "fromJSON",
        lua.create_function(|lua, text: mlua::LuaString| {
            match serde_json::from_slice(&text.as_bytes()) {
                Ok(value) => decode(lua, value),
                Err(_) => Err(Error::runtime("Can't parse JSON")),
            }
        })?,
    )
}
