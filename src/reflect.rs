// Lookups in src/reflection.txt, the engine's own list of classes and members, for the
// rules a failed or unusual property access needs, and Roblox's JSON forms.
use crate::encoding;
use mlua::{Error, Function, Lua, MultiValue, Result, Table, Value};
use std::{collections::HashMap, ffi::c_void, fmt::Write, sync::OnceLock};

struct Member {
    kind: &'static str,
    // engine/script/enum/instance
    ty: &'static str,
    readable: bool,
    writable: bool,
    // What reading and writing a property takes, as SecurityCapability values.
    reads: &'static str,
    writes: &'static str,
    // A method's parameters, each name:type with =default when it has one.
    params: Vec<&'static str>,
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
                        reads: at(if at(0) == "E" { 2 } else { 4 }),
                        writes: if property { at(6) } else { "" },
                        params: if at(0) == "M" {
                            f.get(8..).unwrap_or_default().to_vec()
                        } else {
                            Vec::new()
                        },
                    },
                );
            }
        }
        all
    })
}

// The parameters of each Class.Method that a script can leave out although Studio lists
// no default for them, by position, from tests/parity/refresh.py.
fn optional() -> &'static HashMap<&'static str, &'static str> {
    static OPTIONAL: OnceLock<HashMap<&'static str, &'static str>> = OnceLock::new();
    OPTIONAL.get_or_init(|| {
        include_str!("optional.txt")
            .lines()
            .filter_map(|line| line.split_once('\t'))
            .collect()
    })
}

fn find(
    class: &str,
    wanted: impl Fn(&str, &Member) -> bool,
) -> Option<(&'static str, &'static Member)> {
    owner(class, wanted).map(|(_, name, member)| (name, member))
}

// The class that defines a member, with the member's name and data.
fn owner(
    class: &str,
    wanted: impl Fn(&str, &Member) -> bool,
) -> Option<(&'static str, &'static str, &'static Member)> {
    let mut class = classes().get_key_value(class);
    while let Some((owner, c)) = class {
        if let Some((name, member)) = c.members.iter().find(|(name, m)| wanted(name, m)) {
            return Some((owner, name, member));
        }
        class = classes().get_key_value(c.superclass);
    }
    None
}

// A number in its shortest form, laid out as JavaScript does but with no plus sign.
// Numbers below the smallest normal one are zero.
fn number(out: &mut String, n: f64) -> Result<()> {
    let sign = if n.is_sign_negative() { "-" } else { "" };
    if !n.is_normal() {
        return write!(out, "{sign}0").map_err(Error::external);
    }
    let short = format!("{:e}", n.abs());
    let (digits, exponent) = short.split_once('e').unwrap_or((&short, "0"));
    let exponent: i32 = exponent.parse().map_err(Error::external)?;
    if !(-6..21).contains(&exponent) {
        return write!(out, "{sign}{digits}e{exponent}").map_err(Error::external);
    }
    let digits = digits.replace('.', "");
    out.push_str(sign);
    if exponent < 0 {
        out.push_str("0.");
        out.push_str(&"0".repeat(exponent.unsigned_abs() as usize - 1));
        out.push_str(&digits);
    } else {
        let whole = exponent as usize + 1;
        if digits.len() > whole {
            write!(out, "{}.{}", &digits[..whole], &digits[whole..]).map_err(Error::external)?;
        } else {
            write!(out, "{digits:0<whole$}").map_err(Error::external)?;
        }
    }
    Ok(())
}

fn text(out: &mut String, bytes: &[u8]) -> Result<()> {
    let s = std::str::from_utf8(bytes).map_err(|_| Error::runtime("Can't convert to JSON"))?;
    out.push('"');
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\u{8}' => out.push_str("\\b"),
            '\u{c}' => out.push_str("\\f"),
            c if c < ' ' => write!(out, "\\u{:04X}", c as u32).map_err(Error::external)?,
            c => out.push(c),
        }
    }
    out.push('"');
    Ok(())
}

// A table with a value at 1 is an array up to its length, an empty one too, and any
// other is an object. Values JSON cannot hold are null.
fn encode(
    out: &mut String,
    value: &Value,
    open: &mut Vec<*const c_void>,
    host: &Table,
) -> Result<()> {
    match value {
        Value::Boolean(b) => out.push_str(if *b { "true" } else { "false" }),
        Value::Integer(n) => number(out, *n as f64)?,
        Value::Number(n) if n.is_nan() => {
            out.push_str(r#"{"m":null,"t":"numeric","v":"nan"}"#);
        }
        Value::Number(n) if n.is_infinite() => {
            let v = if *n > 0.0 { "inf" } else { "-inf" };
            write!(out, r#"{{"m":null,"t":"numeric","v":"{v}"}}"#).map_err(Error::external)?;
        }
        Value::Number(n) => number(out, *n)?,
        Value::String(s) => text(out, &s.as_bytes())?,
        Value::Buffer(b) => {
            let text = encoding::base64(&b.to_vec());
            write!(out, r#"{{"m":null,"t":"buffer","base64":"{text}"}}"#)
                .map_err(Error::external)?;
        }
        // Signals and a few other Roblox values are tables here.
        Value::Table(t)
            if t.metatable().is_some()
                && host.get::<Function>("typeName")?.call::<String>(t)? != "table" =>
        {
            out.push_str("null");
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
                    encode(out, &t.raw_get::<Value>(i)?, open, host)?;
                }
                out.push(']');
            } else {
                let mut entries = Vec::new();
                for pair in t.pairs::<Value, Value>() {
                    let (key, value) = pair?;
                    let key = match key {
                        Value::String(s) => s,
                        key => host.get::<Function>("keyName")?.call(key)?,
                    };
                    entries.push((key.as_bytes().to_vec(), value));
                }
                out.push('{');
                for (i, (key, value)) in entries.iter().enumerate() {
                    if i > 0 {
                        out.push(',');
                    }
                    text(out, key)?;
                    out.push(':');
                    encode(out, value, open, host)?;
                }
                out.push('}');
            }
            open.pop();
        }
        Value::UserData(ud) if ud.type_name().is_ok_and(|name| name == "Secret") => {
            return Err(Error::runtime("A Secret cannot be encoded as JSON"));
        }
        _ => out.push_str("null"),
    }
    Ok(())
}

// Roblox reads -0 as 0, but not -0.0, and skips a byte order mark.
fn parse(bytes: &[u8]) -> serde_json::Result<serde_json::Value> {
    let bytes = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(bytes);
    if !bytes.windows(2).any(|pair| pair == b"-0") {
        return serde_json::from_slice(bytes);
    }
    let mut out = Vec::with_capacity(bytes.len());
    let (mut quoted, mut escaped) = (false, false);
    for (i, &b) in bytes.iter().enumerate() {
        if quoted {
            quoted = escaped || b != b'"';
            escaped = !escaped && b == b'\\';
        } else if b == b'"' {
            quoted = true;
        } else if b == b'-'
            && bytes.get(i + 1) == Some(&b'0')
            && !matches!(bytes.get(i + 2), Some(b'.' | b'e' | b'E' | b'0'..=b'9'))
            && !(i > 0 && matches!(bytes[i - 1], b'e' | b'E' | b'-'))
        {
            continue;
        }
        out.push(b);
    }
    serde_json::from_slice(&out)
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

// The capability among these that a game's scripts lack.
fn lacking(needs: &str) -> Option<&'static str> {
    needs.split(',').find_map(|need| match need {
        "23" => Some("Plugin"),
        "24" => Some("LocalUser"),
        "25" => Some("WritePlayer"),
        "26" => Some("RobloxScript"),
        "27" => Some("RobloxEngine"),
        "29" => Some("InternalTest"),
        "30" => Some("PluginOrOpenCloud"),
        _ => None,
    })
}

pub fn install(lua: &Lua, host: &Table) -> Result<()> {
    // Whether Instance.new makes a class for a game script, and the capability it lacks
    // for one it cannot make.
    host.set(
        "creatable",
        lua.create_function(|_, class: String| {
            let service = CREATABLE_SERVICES.contains(&class.as_str());
            // Its record says scripts can create one, but Studio refuses.
            let refused = class == "DebuggerWatch";
            let found = classes()
                .get(class.as_str())
                .filter(|c| c.permit == "N" && !refused);
            let Some(found) = found else {
                return Ok((service, None));
            };
            let lacking = lacking(found.needs);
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
    // The capabilities a script lacks to read and to write a property, "" for one that is
    // read only, and the names of the properties that have either.
    host.set(
        "lacking",
        lua.create_function(|_, (class, key): (String, String)| {
            Ok(match find(&class, |name, _| name == key) {
                Some((_, m)) => {
                    let read = lacking(m.reads);
                    let closed = (m.writes == "-").then_some("");
                    (read, read.or(lacking(m.writes)).or(closed))
                }
                None => (None, None),
            })
        })?,
    )?;
    host.set(
        "lockedNames",
        lua.create_function(|_, ()| {
            Ok(classes()
                .values()
                .flat_map(|class| &class.members)
                .filter(|(_, m)| {
                    m.kind == "P"
                        && (m.writes == "-" || lacking(m.reads).or(lacking(m.writes)).is_some())
                })
                .map(|(name, _)| (name.to_string(), true))
                .collect::<HashMap<_, _>>())
        })?,
    )?;
    // The capability a script lacks to call a method or listen to an event, and the names
    // of those that take one.
    host.set(
        "restricted",
        lua.create_function(|_, (class, key): (String, String)| {
            Ok(match find(&class, |name, _| name == key) {
                Some((_, m)) if m.kind != "P" => (Some(m.kind), lacking(m.reads)),
                _ => (None, None),
            })
        })?,
    )?;
    host.set(
        "restrictedNames",
        lua.create_function(|_, ()| {
            Ok(classes()
                .values()
                .flat_map(|class| &class.members)
                .filter(|(_, m)| m.kind != "P" && lacking(m.reads).is_some())
                .map(|(name, _)| (name.to_string(), true))
                .collect::<HashMap<_, _>>())
        })?,
    )?;
    // The names of properties that no script can read on some class.
    host.set(
        "hiddenNames",
        lua.create_function(|_, ()| {
            Ok(classes()
                .values()
                .flat_map(|class| &class.members)
                .filter(|(_, m)| m.kind == "P" && !m.readable)
                .map(|(name, _)| (name.to_string(), true))
                .collect::<std::collections::HashMap<_, _>>())
        })?,
    )?;
    // The classes that are Objects without being Instances.
    host.set(
        "plainObjects",
        lua.create_function(|_, ()| {
            Ok(classes()
                .keys()
                .filter(|name| {
                    let (mut at, mut last) = (Some(**name), "");
                    while let Some(class) = at {
                        last = class;
                        at = (class != "Instance")
                            .then(|| classes().get(class).map(|c| c.superclass))
                            .flatten();
                    }
                    last != "Instance" && **name != "Object"
                })
                .map(|name| (name.to_string(), true))
                .collect::<HashMap<_, _>>())
        })?,
    )?;
    // A method's parameters: for each its engine type, its enum and whether a script can
    // leave it out. Nothing for a member that is no method.
    host.set(
        "parameters",
        lua.create_function(|lua, (class, key): (String, String)| {
            let Some((owner, _, method)) = owner(&class, |name, m| name == key && m.kind == "M")
            else {
                return Ok(None);
            };
            let free = optional().get(format!("{owner}.{key}").as_str());
            let list = lua.create_table()?;
            for (i, param) in method.params.iter().enumerate() {
                let ty = param.split_once(':').map_or("", |(_, ty)| ty);
                let (ty, default) = ty.split_once('=').map_or((ty, None), |(t, d)| (t, Some(d)));
                let part: Vec<&str> = ty.split('/').collect();
                let at = |i: usize| part.get(i).copied().unwrap_or("");
                let entry = lua.create_table()?;
                entry.set("engine", at(0))?;
                entry.set("enum", at(2))?;
                entry.set("class", at(3))?;
                let position = (i + 1).to_string();
                let free = free.is_some_and(|f| f.split(',').any(|n| n == position));
                entry.set(
                    "optional",
                    free || default.is_some() || at(1).ends_with('?'),
                )?;
                list.push(entry)?;
            }
            Ok(Some(list))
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
    let names = host.clone();
    host.set(
        "toJSON",
        lua.create_function(move |_, value: MultiValue| {
            let mut out = String::new();
            let value = value.into_iter().next().unwrap_or(Value::Nil);
            encode(&mut out, &value, &mut Vec::new(), &names)?;
            Ok(out)
        })?,
    )?;
    host.set(
        "fromJSON",
        lua.create_function(|lua, text: mlua::LuaString| match parse(&text.as_bytes()) {
            Ok(value) => decode(lua, value),
            Err(_) => Err(Error::runtime("Can't parse JSON")),
        })?,
    )
}
