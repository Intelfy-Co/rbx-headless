use serde_json::{Value, json};
use std::{
    io::{BufRead, BufReader, Write},
    process::{Child, ChildStdout, Command, Stdio},
};

struct Agent {
    proc: Child,
    out: BufReader<ChildStdout>,
    id: u32,
}
impl Agent {
    fn start() -> Self {
        Self::with_options(&[])
    }
    fn with_options(extra: &[&str]) -> Self {
        let mut proc = Command::new(env!("CARGO_BIN_EXE_rbx-headless"))
            .arg("mcp")
            // A short wall budget per call, unless the test sets its own.
            .args(if extra.contains(&"--timeout") {
                Vec::new()
            } else {
                vec!["--timeout", "2"]
            })
            .args(if extra.contains(&"-p") {
                Vec::new()
            } else {
                vec!["--empty"]
            })
            .args(extra)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let out = BufReader::new(proc.stdout.take().unwrap());
        let mut agent = Self { proc, out, id: 0 };
        let r=agent.request("initialize",json!({"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}));
        assert_eq!(r["result"]["protocolVersion"], "2025-11-25");
        writeln!(
            agent.proc.stdin.as_mut().unwrap(),
            "{}",
            json!({"jsonrpc":"2.0","method":"notifications/initialized"})
        )
        .unwrap();
        agent
    }
    fn request(&mut self, method: &str, params: Value) -> Value {
        self.id += 1;
        writeln!(
            self.proc.stdin.as_mut().unwrap(),
            "{}",
            json!({"jsonrpc":"2.0","method":method,"params":params,"id":self.id})
        )
        .unwrap();
        let mut line = String::new();
        self.out.read_line(&mut line).unwrap();
        let r: Value = serde_json::from_str(&line).unwrap();
        assert_eq!(r["id"], self.id);
        r
    }
    fn call(&mut self, name: &str, args: Value) -> Value {
        let r = self.request("tools/call", json!({"name":name,"arguments":args}));
        assert_eq!(r["result"]["isError"], false, "{name}: {r}");
        r["result"]["structuredContent"].clone()
    }
}
impl Drop for Agent {
    fn drop(&mut self) {
        drop(self.proc.stdin.take());
        let _ = self.proc.wait();
    }
}
#[test]
fn tools_session_isolation_remote_actions_and_restore() {
    let mut a = Agent::start();
    assert_eq!(
        a.request("tools/list", json!({}))["result"]["tools"]
            .as_array()
            .unwrap()
            .len(),
        19
    );
    let bad = a.request(
        "tools/call",
        json!({"name":"start_server","arguments":{"players":-1}}),
    );
    assert_eq!(bad["error"]["code"], -32602);
    let s = a.call("start_server", json!({"players":0,"seed":11}))["session"].clone();
    let other = a.call("start_server", json!({}))["session"].clone();
    assert_ne!(s, other);
    a.call(
        "spawn_player",
        json!({"session":s,"userId":42,"name":"River"}),
    );
    let setup = a.call(
        "execute_luau",
        json!({"session":s,"code":r#"
        local remote=Instance.new("RemoteFunction")
        remote.Name="Buy"
        remote.Parent=game:GetService("ReplicatedStorage")
        workspace:SetAttribute("sold",0)
        remote.OnServerInvoke=function(p,n)
            assert(p.UserId==42)
            workspace:SetAttribute("sold",n)
            return n*10
        end
        task.delay(1,function() _G.ready=true end)
        print("ready")
    "#}),
    );
    assert_eq!(setup["log"], "ready");
    a.call("snapshot_state", json!({"session":s,"name":"before"}));
    let buy = a.call(
        "simulate_action",
        json!({"session":s,"userId":42,"path":"ReplicatedStorage.Buy","args":[3]}),
    );
    assert_eq!(buy["value"], 30);
    a.call("advance_time", json!({"session":s,"seconds":2}));
    let r = a.call(
        "execute_luau",
        json!({"session":s,"code":"return _G.ready"}),
    );
    assert_eq!(r["value"], true);
    let r = a.call(
        "inspect_instance",
        json!({"session":s,"userId":42,"path":"Workspace","properties":["Name"]}),
    );
    assert_eq!(r["value"]["attributes"]["sold"], 3);
    let r=a.call("execute_luau",json!({"session":other,"code":"return workspace:GetAttribute('sold') == nil and not _G.ready"}));
    assert_eq!(r["value"], true);
    a.call("restore_state", json!({"session":s,"name":"before"}));
    let r=a.call("execute_luau",json!({"session":s,"userId":42,"code":"return game.Players.LocalPlayer.Name .. workspace:GetAttribute('sold')"}));
    assert_eq!(r["value"], "River0");
    assert_eq!(r["time"], 0);
    a.call(
        "configure_datastore",
        json!({"session":s,"latencyMs":250,"errorRate":1}),
    );
    let r=a.call("execute_luau",json!({"session":s,"code":"local db=game:GetService('DataStoreService'):GetDataStore('foo'); return pcall(db.GetAsync,db,'x')"}));
    assert_eq!(r["value"], false);
    assert_eq!(r["datastore"]["injected"], 1);
    assert_eq!(r["time"], 0.25);
    a.call("disconnect_player", json!({"session":s,"userId":42}));
    a.call("stop_server", json!({"session":s}));
    assert_eq!(
        a.call("list_servers", json!({}))["sessions"],
        json!([other])
    );
}

#[test]
fn rollback_after_error_and_timeout() {
    let mut a = Agent::start();
    let s = a.call("start_server", json!({}))["session"].clone();
    a.call("execute_luau", json!({"session":s,"code":"_G.x=32"}));
    for code in ["_G.x=1; error('boom')", "while true do end"] {
        let r = a.request(
            "tools/call",
            json!({"name":"execute_luau","arguments":{"session":s,"code":code}}),
        );
        assert_eq!(r["result"]["isError"], true);
        assert_eq!(
            a.call("execute_luau", json!({"session":s,"code":"return _G.x"}))["value"],
            32
        );
    }
    let errors = a.call("get_errors", json!({"session":s}));
    assert!(errors["errors"][0].as_str().unwrap().contains("boom"));
    assert!(errors["errors"][1].as_str().unwrap().contains("timed out"));
}

#[test]
fn session_capture_is_opt_in_and_never_part_of_snapshot_history() {
    let mut locked = Agent::start();
    let id = locked.call("start_server", json!({}))["session"].clone();
    let err = locked.request(
        "tools/call",
        json!({"name":"set_capture","arguments":{"session":id,"mode":"replay"}}),
    );
    assert_eq!(err["result"]["isError"], true);
    let dir = tempfile::tempdir().unwrap();
    let mut a =
        Agent::with_options(&["--capture-dir", dir.path().to_str().unwrap(), "--fps", "10"]);
    let s = a.call("start_server", json!({}))["session"].clone();
    let other = a.call("start_server", json!({}))["session"].clone();
    a.call("advance_time", json!({"session":s,"seconds":5}));
    assert_eq!(dir.path().read_dir().unwrap().count(), 0);
    a.call("set_capture", json!({"session":s,"mode":"replay"}));
    a.call("advance_time", json!({"session":other,"seconds":4}));
    a.call("advance_time", json!({"session":s,"seconds":0.5}));
    a.call("snapshot_state", json!({"session":s,"name":"here"}));
    let r = a.call("set_capture", json!({"session":s,"mode":"off"}));
    assert_eq!(r["saved"]["frames"], 6);
    assert!(std::path::Path::new(r["saved"]["path"].as_str().unwrap()).is_file());
    a.call("restore_state", json!({"session":s,"name":"here"}));
    assert_eq!(dir.path().read_dir().unwrap().count(), 1);
    a.call("set_capture", json!({"session":s,"mode":"replay"}));
    let r = a.call("stop_server", json!({"session":s}));
    assert_eq!(r["saved"]["frames"], 1);
}

#[test]
fn session_switches_between_replay_and_video() {
    if Command::new("ffmpeg").arg("-version").output().is_err() {
        return;
    }
    let d = tempfile::tempdir().unwrap();
    let mut a = Agent::with_options(&["--capture-dir", d.path().to_str().unwrap()]);
    let s = a.call("start_server", json!({}))["session"].clone();
    a.call("set_capture", json!({"session":s,"mode":"replay"}));
    a.call(
        "execute_luau",
        json!({"session":s,"code":"Instance.new('Part').Parent=workspace"}),
    );
    let r = a.call("set_capture", json!({"session":s,"mode":"render"}));
    assert_eq!(r["saved"]["mode"], "replay");
    a.call("advance_time", json!({"session":s,"seconds":0.1}));
    let r = a.call("set_capture", json!({"session":s,"mode":"off"}));
    assert_eq!(r["saved"]["frames"], 4);
    assert_eq!(r["saved"]["mode"], "render");
    assert!(
        std::fs::metadata(r["saved"]["path"].as_str().unwrap())
            .unwrap()
            .len()
            > 100
    );
}

#[test]
fn agent_starts_scripts_and_restores_live_physics() {
    let mut a = Agent::start();
    let s = a.call("start_server", json!({"players":0}))["session"].clone();
    a.call("execute_luau",json!({"session":s,"code":r#"
 local scripts=game:GetService("ServerScriptService")
 local skip=Instance.new("Script")
 skip.Enabled=false skip.Source="error('disabled')" skip.Parent=scripts
 local main=Instance.new("Script")
 main.Name="Main" main.Parent=scripts
 main.Source=[=[
 local part=Instance.new("Part")
 part.Name="Ground" part.Anchored=true part.Size=Vector3.new(100,1,100)
 part.Parent=workspace
 local m=game.Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"),Enum.HumanoidRigType.R15)
 m.Parent=workspace m.Name="Agent" m:PivotTo(CFrame.new(0,5,0))
 m.Humanoid:MoveTo(Vector3.new(20,3.5,0))
 ]=]
 "#}));
    let started = a.call("start_scripts", json!({"session":s}));
    assert_eq!(started["value"][0], "ServerScriptService.Main");
    a.call("advance_time", json!({"session":s,"seconds":0.5}));
    let info = a.call("simulation_status", json!({"session":s}));
    assert!(info["value"]["physics"]["steps"].as_u64().unwrap() >= 29);
    let query =
        json!({"session":s,"path":"Workspace.Agent.HumanoidRootPart","properties":["Position"]});
    let before = a.call("inspect_instance", query.clone());
    a.call("snapshot_state", json!({"session":s,"name":"walk"}));
    a.call("advance_time", json!({"session":s,"seconds":1.0}));
    assert_ne!(
        before["value"],
        a.call("inspect_instance", query.clone())["value"]
    );
    a.call("restore_state", json!({"session":s,"name":"walk"}));
    assert_eq!(before["value"], a.call("inspect_instance", query)["value"]);
}

#[test]
fn agent_plays_fresh_session_and_replays_join() {
    let mut a = Agent::start();
    let s = a.call("start_server", json!({"players":0}))["session"].clone();
    a.call("execute_luau",json!({"session":s,"code":r#"
        local server=Instance.new("Script")
        server.Source="game.Players.PlayerAdded:Connect(function(p) p:SetAttribute('Ready',true) end)"
        server.Parent=game:GetService("ServerScriptService")
        local client=Instance.new("LocalScript")
        client.Source="_G.ready=game.Players.LocalPlayer:GetAttribute('Ready')"
        client.Parent=game:GetService("ReplicatedFirst")
    "#}));
    let play = a.call(
        "play_session",
        json!({"session":s,"players":2,"seconds":0.1}),
    );
    assert_eq!(play["value"]["players"], 2);
    // Each client's ReplicatedFirst script and its character's default Animate.
    assert_eq!(play["value"]["clientScripts"].as_array().unwrap().len(), 4);
    a.call("snapshot_state", json!({"session":s,"name":"live"}));
    a.call("spawn_player", json!({"session":s,"userId":9}));
    assert_eq!(
        a.call(
            "execute_luau",
            json!({"session":s,"userId":9,"code":"return _G.ready"})
        )["value"],
        true
    );
    a.call("restore_state", json!({"session":s,"name":"live"}));
    assert_eq!(
        a.call("simulation_status", json!({"session":s}))["value"]["players"],
        2
    );
}

#[test]
fn project_can_be_played_in_one_agent_call() {
    // Building and playing the project is slow on CI runners.
    let mut a = Agent::with_options(&["--timeout", "30", "-p", "examples/play"]);
    let result = a.call("start_server", json!({"play":true,"players":2,"seconds":1}));
    assert_eq!(result["value"]["messages"], 2);
    assert_eq!(result["value"]["players"], 2);
    let r = a.call(
        "execute_luau",
        json!({"session":result["session"],"userId":2,"code":"return _G.score"}),
    );
    assert_eq!(r["value"], 42);
}

#[test]
fn a_session_draws_its_players_screen() {
    let dir = tempfile::tempdir().unwrap();
    let mut a = Agent::with_options(&["--screenshots", dir.path().to_str().unwrap()]);
    let s = a.call("start_server", json!({}))["session"].clone();
    let before = a.call("snapshot_state", json!({"session":s,"name":"before"}));
    let shot = |a: &mut Agent, args: Value| {
        a.request(
            "tools/call",
            json!({"name":"take_screenshot","arguments":args}),
        )["result"]
            .clone()
    };
    let r = shot(&mut a, json!({"session":s,"scale":0.5,"world":false}));
    assert_eq!(r["content"][0]["type"], "image");
    assert_eq!(r["content"][0]["mimeType"], "image/png");
    assert!(
        r["content"][0]["data"]
            .as_str()
            .unwrap()
            .starts_with("iVBORw0KGgo")
    );
    assert_eq!(r["structuredContent"]["width"], 640);
    assert_eq!(dir.path().read_dir().unwrap().count(), 0);
    let r = shot(&mut a, json!({"session":s,"path":"menu","userId":1}));
    assert_eq!(r["isError"], false, "{r}");
    assert!(dir.path().join("menu.png").is_file());
    assert_eq!(
        shot(&mut a, json!({"session":s,"path":"../menu"}))["isError"],
        true
    );
    assert_eq!(
        shot(&mut a, json!({"session":s,"userId":99}))["isError"],
        true
    );
    // Without the interface nothing of it shows.
    let bare = json!({"session":s,"scale":0.1,"world":false,"interface":false});
    let empty = shot(&mut a, bare.clone())["content"][0]["data"].clone();
    let gui = "local p = headless.create('PlayerGui') p.Parent = game.Players:GetPlayers()[1] local g = Instance.new('ScreenGui') local f = Instance.new('Frame') f.Size = UDim2.fromScale(1, 1) f.Parent = g g.Parent = p";
    a.call("execute_luau", json!({"session":s,"code":gui}));
    let all = json!({"session":s,"scale":0.1,"world":false});
    assert_ne!(shot(&mut a, all)["content"][0]["data"], empty);
    assert_eq!(shot(&mut a, bare)["content"][0]["data"], empty);
    a.call("restore_state", json!({"session":s,"name":"before"}));
    // It is no step of the session.
    let r = a.call("snapshot_state", json!({"session":s,"name":"after"}));
    assert_eq!(r["steps"], before["steps"]);
}

#[test]
fn a_session_records_what_its_players_hear() {
    let dir = tempfile::tempdir().unwrap();
    let mut a = Agent::with_options(&["--recordings", dir.path().to_str().unwrap()]);
    let s = a.call("start_server", json!({}))["session"].clone();
    let code = "headless.soundLengths = { ['rbxassetid://1'] = 1 } headless.waveforms = { ['rbxassetid://1'] = function(t) return math.sin(2 * math.pi * 440 * t) end } local s = Instance.new('Sound') s.SoundId, s.Name, s.Volume, s.Parent = 'rbxassetid://1', 'Tone', 1, workspace";
    a.call("execute_luau", json!({"session":s,"code":code}));
    let record = |a: &mut Agent, args: Value| {
        a.request(
            "tools/call",
            json!({"name":"record_sound","arguments":args}),
        )["result"]
            .clone()
    };
    let r = record(&mut a, json!({"session":s,"seconds":1}));
    assert_eq!(r["structuredContent"]["value"]["loudness"], -120.0, "{r}");
    assert_eq!(r["content"].as_array().unwrap().len(), 1);
    a.call(
        "execute_luau",
        json!({"session":s,"code":"workspace.Tone:Play()"}),
    );
    let r = record(
        &mut a,
        json!({"session":s,"seconds":2,"path":"tone","audio":true}),
    );
    let heard = &r["structuredContent"];
    assert_eq!(heard["value"]["seconds"], 2.0, "{r}");
    let each: Vec<f64> = (0..2)
        .map(|i| heard["value"]["perSecond"][i].as_f64().unwrap())
        .collect();
    // A full sine is 3 dB below the loudest, and one channel 3 dB less on two. It ends after
    // the first second.
    assert!((each[0] + 6.0).abs() < 0.2 && each[1] == -120.0, "{each:?}");
    assert_eq!(r["content"][1]["type"], "audio");
    assert_eq!(r["content"][1]["mimeType"], "audio/wav");
    assert!(
        r["content"][1]["data"]
            .as_str()
            .unwrap()
            .starts_with("UklGR")
    );
    assert!(heard["sound"].is_null());
    let size = dir.path().join("tone.wav").metadata().unwrap().len();
    assert_eq!(size, 44 + 2 * 48000 * 4);
    assert_eq!(
        record(&mut a, json!({"session":s,"seconds":1,"path":"../tone"}))["isError"],
        true
    );
}
