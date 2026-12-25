//! Local MCP stdio transport. Only this process writes protocol responses.
mod session;
use crate::Args;
use anyhow::{Context, Result, ensure};
use serde_json::{Value, json};
use session::Session;
use std::{
    collections::BTreeMap,
    io::{self, BufRead, Write},
};

fn tools() -> Vec<Value> {
    let id = json!({"type":"integer","minimum":1,"maximum":9007199254740991_u64});
    let text = json!({"type":"string","minLength":1,"maxLength":256});
    let mut tools = vec![];
    let mut add = |name: &str, description: &str, mut properties: Value, required: &[&str]| {
        let mut required = required.to_vec();
        if name != "list_servers" && name != "start_server" {
            properties["session"] = text.clone();
            required.push("session");
        }
        tools.push(json!({"name":name,"description":description,
            "inputSchema":{"type":"object","properties":properties,"required":required,"additionalProperties":false}}));
    };
    add(
        "start_server",
        "Create an isolated simulation of the configured project. Returns a session ID. Set play=true to boot the game and join simulated players immediately.",
        json!({"players":{"type":"integer","minimum":0,"maximum":1000,"default":1},
        "seed":{"type":"integer","minimum":0,"maximum":4294967295_u32,"default":1}, "play":{"type":"boolean"},"serverOnly":{"type":"boolean"},"seconds":{"type":"number","minimum":0,"maximum":3600,"default":10}}),
        &[],
    );
    add(
        "play_session",
        "On a fresh zero-player session, start server scripts, join players, run client scripts and advance virtual time. Returns startup and compatibility diagnostics.",
        json!({"players":{"type":"integer","minimum":0,"maximum":1000,"default":1},"seconds":{"type":"number","minimum":0,"maximum":3600,"default":10},"serverOnly":{"type":"boolean"}}),
        &[],
    );
    add(
        "start_scripts",
        "Start enabled server Scripts in ServerScriptService and Workspace once. Returns their paths.",
        json!({}),
        &[],
    );
    add(
        "simulation_status",
        "Inspect server scripts, warnings, local analytics count, virtual time, players, casts, movement and pathfinding counters.",
        json!({}),
        &[],
    );
    add(
        "list_servers",
        "List active simulation sessions for this connection.",
        json!({}),
        &[],
    );
    add(
        "stop_server",
        "Discard a simulation and its snapshots.",
        json!({}),
        &[],
    );
    add(
        "spawn_player",
        "Connect a simulated player to this server.",
        json!({"userId":id,"name":text}),
        &["userId"],
    );
    add(
        "disconnect_player",
        "Disconnect a player and retire their client state.",
        json!({"userId":id}),
        &["userId"],
    );
    add(
        "execute_luau",
        "Run trusted Luau on the server or one client (userId). Return one JSON-compatible value. Use _G for persistent state.",
        json!({"userId":id,"code":{"type":"string","minLength":1,"maxLength":65536}}),
        &["code"],
    );
    add(
        "inspect_instance",
        "Read a server or client instance by game-relative dot or slash path, including attributes, children and selected properties.",
        json!({"userId":id,"path":text,"properties":{"type":"array","items":{"type":"string"}}}),
        &["path"],
    );
    add(
        "simulate_action",
        "Fire a RemoteEvent or invoke a RemoteFunction as a connected client.",
        json!({"userId":id,"path":text,"args":{"type":"array"}}),
        &["userId", "path"],
    );
    add(
        "configure_datastore",
        "Change simulated DataStore faults. Latency is in ms, outage in seconds from now, budget in requests per minute (0 unlimited).",
        json!({"errorRate":{"type":"number","minimum":0,"maximum":1},"latencyMs":{"type":"number","minimum":0},"outage":{"type":"number","minimum":0},"budget":{"type":"integer","minimum":0}}),
        &[],
    );
    add(
        "advance_time",
        "Advance virtual time and run scheduled tasks.",
        json!({"seconds":{"type":"number","minimum":0,"maximum":86400}}),
        &["seconds"],
    );
    add(
        "set_capture",
        "Set this session's 3D capture to replay, render or off. Requires mcp --capture-dir. Changing mode saves the previous file. Off by default.",
        json!({"mode":{"type":"string","enum":["off","replay","render"],"maxLength":6}}),
        &["mode"],
    );
    add(
        "take_screenshot",
        "Draw what a player sees, the world from their camera with their interface over it, and return it as a PNG image. world:false leaves the world out, and interface:false the interface. With path it is also kept in the directory given to mcp --screenshots.",
        json!({"userId":id,"scale":{"type":"number","minimum":0.1,"maximum":4},"world":{"type":"boolean"},"interface":{"type":"boolean"},"core":{"type":"boolean"},"path":text}),
        &[],
    );
    add(
        "record_sound",
        "Advance virtual time and record what a player hears meanwhile. Returns how loud it was in dB, 0 being the loudest and -120 silence, as a whole and second by second. With audio:true it returns the sound too, as a WAV file. With path it is kept in the directory given to mcp --recordings.",
        json!({"userId":id,"seconds":{"type":"number","minimum":0.1,"maximum":60},"audio":{"type":"boolean"},"path":text}),
        &["seconds"],
    );
    add(
        "get_errors",
        "Show up to 32 recent failed actions for this session.",
        json!({}),
        &[],
    );
    add(
        "snapshot_state",
        "Save a named replay point for deterministic scripts.",
        json!({"name":text}),
        &["name"],
    );
    add(
        "restore_state",
        "Rebuild a named point by replaying successful commands. Reject divergent outputs.",
        json!({"name":text}),
        &["name"],
    );
    tools
}

fn validate(schema: &Value, input: &Value) -> Result<()> {
    let fields = input.as_object().context("Expected an argument object")?;
    for required in schema["required"].as_array().unwrap() {
        ensure!(
            fields.contains_key(required.as_str().unwrap()),
            "Missing {required}"
        );
    }
    for (k, v) in fields {
        let spec = &schema["properties"][k];
        let ok = match spec["type"].as_str() {
            Some("string") => v.as_str().is_some_and(|s| {
                !s.is_empty()
                    && s.len() <= spec["maxLength"].as_u64().unwrap() as usize
                    && spec["enum"]
                        .as_array()
                        .is_none_or(|values| values.contains(v))
            }),
            Some("boolean") => v.is_boolean(),
            Some("array") => v
                .as_array()
                .is_some_and(|a| spec["items"].is_null() || a.iter().all(Value::is_string)),
            Some("integer" | "number") => v.as_f64().is_some_and(|n| {
                n >= 0.0
                    && (spec["type"] != "integer" || v.is_u64())
                    && n >= spec["minimum"].as_f64().unwrap_or(0.0)
                    && n <= spec["maximum"].as_f64().unwrap_or(f64::MAX)
            }),
            _ => false,
        };
        ensure!(ok, "Invalid argument: {k}");
    }
    Ok(())
}

#[derive(Default)]
struct Server {
    sessions: BTreeMap<String, Session>,
    serial: u64,
    initialized: bool,
}
impl Server {
    fn call(&mut self, args: &Args, name: &str, mut input: Value) -> Result<Value> {
        if name == "list_servers" {
            return Ok(json!({"sessions":self.sessions.keys().collect::<Vec<_>>()}));
        }
        if name == "start_server" {
            ensure!(
                self.sessions.len() < 8,
                "Limit of eight servers per connection"
            );
            ensure!(
                input["play"] == true
                    || (input.get("seconds").is_none() && input.get("serverOnly").is_none()),
                "seconds and serverOnly require play=true"
            );
            let mut session = Session::new(args, &input)?;
            let mut result = session.call(name, input)?;
            self.serial += 1;
            let id = format!("server-{}", self.serial);
            result["session"] = json!(id);
            self.sessions.insert(id, session);
            return Ok(result);
        }
        let id = input.as_object_mut().unwrap().remove("session").unwrap();
        let id = id.as_str().unwrap();
        if name == "stop_server" {
            let session = self.sessions.get_mut(id).context("Unknown session")?;
            let mut result = json!({"stopped":id});
            if session.recording() {
                result["saved"] =
                    session.call("set_capture", json!({"mode":"off"}))?["saved"].take();
            }
            self.sessions.remove(id);
            return Ok(result);
        }
        self.sessions
            .get_mut(id)
            .context("Unknown session")?
            .call(name, input)
    }

    fn handle(&mut self, args: &Args, request: Value) -> Option<Value> {
        let id = &request["id"];
        let error = |code: i32, message: &str| json!({"jsonrpc":"2.0","id":id,"error":{"code":code,"message":message}});
        if request["jsonrpc"] != "2.0" || !request["method"].is_string() {
            return Some(error(-32600, "Invalid request"));
        }
        request.get("id")?;
        let params = &request["params"];
        let result = match request["method"].as_str().unwrap() {
            "initialize" => {
                self.initialized = true;
                let version = params["protocolVersion"]
                    .as_str()
                    .filter(|v| {
                        matches!(
                            *v,
                            "2024-11-05" | "2025-03-26" | "2025-06-18" | "2025-11-25"
                        )
                    })
                    .unwrap_or("2025-11-25");
                json!({"protocolVersion":version,"capabilities":{"tools":{}},
                    "serverInfo":{"name":"rbx-headless","version":env!("CARGO_PKG_VERSION")}})
            }
            "ping" => json!({}),
            _ if !self.initialized => return Some(error(-32002, "Initialize first")),
            "tools/list" => json!({"tools":tools()}),
            "tools/call" => {
                let name = params["name"].as_str().unwrap_or("");
                let Some(tool) = tools().into_iter().find(|t| t["name"] == name) else {
                    return Some(error(-32602, "Unknown tool"));
                };
                let input = params.get("arguments").cloned().unwrap_or(json!({}));
                if let Err(e) = validate(&tool["inputSchema"], &input) {
                    return Some(error(-32602, &e.to_string()));
                }
                match self.call(args, name, input) {
                    Ok(data) if name == "take_screenshot" => {
                        let image = std::fs::read(data["path"].as_str().unwrap_or(""));
                        let image = crate::encoding::base64(&image.unwrap_or_default());
                        json!({"content":[{"type":"image","data":image,"mimeType":"image/png"},{"type":"text","text":data.to_string()}],"structuredContent":data,"isError":false})
                    }
                    Ok(mut data) if name == "record_sound" => {
                        let file = data.as_object_mut().and_then(|d| d.remove("sound"));
                        let mut content = vec![json!({"type":"text","text":data.to_string()})];
                        if let Some(file) = file {
                            let sound = std::fs::read(file.as_str().unwrap_or(""));
                            let sound = crate::encoding::base64(&sound.unwrap_or_default());
                            content
                                .push(json!({"type":"audio","data":sound,"mimeType":"audio/wav"}));
                        }
                        json!({"content":content,"structuredContent":data,"isError":false})
                    }
                    Ok(data) => {
                        json!({"content":[{"type":"text","text":data.to_string()}],"structuredContent":data,"isError":false})
                    }
                    Err(err) => {
                        json!({"content":[{"type":"text","text":format!("{err:#}")}],"isError":true})
                    }
                }
            }
            _ => return Some(error(-32601, "Unknown method")),
        };
        Some(json!({"jsonrpc":"2.0","id":id,"result":result}))
    }
}

pub fn serve(args: &Args) -> Result<()> {
    let mut server = Server::default();
    let mut out = io::stdout().lock();
    for line in io::stdin().lock().lines() {
        let line = line?;
        let reply = match serde_json::from_str(&line) {
            Ok(req) => server.handle(args, req),
            Err(_) => Some(
                json!({"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"Invalid JSON"}}),
            ),
        };
        if let Some(reply) = reply {
            writeln!(out, "{reply}")?;
            out.flush()?;
        }
    }
    Ok(())
}
