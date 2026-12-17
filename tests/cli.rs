use serde_json::Value;
use std::{fs, path::Path, process::Command};

fn invoke(cwd: &Path, args: &[&str], code: i32) -> Value {
    let out = Command::new(env!("CARGO_BIN_EXE_rbx-headless"))
        .current_dir(cwd)
        .arg("--json")
        .args(args)
        .output()
        .unwrap();
    assert_eq!(out.status.code(), Some(code), "{out:?}");
    serde_json::from_slice(&out.stdout).unwrap()
}

fn run(args: &[&str], code: i32) -> Value {
    invoke(Path::new("."), args, code)
}

#[test]
fn parallel_workers_have_private_state_and_stable_reports() {
    let r = run(
        &[
            "--empty",
            "-j",
            "8",
            "--seed",
            "42",
            "--repeat",
            "20",
            "--players",
            "3",
            "-e",
            r#"
        local store = game:GetService("DataStoreService"):GetDataStore("Profile")
        assert(store:GetAsync("user") == nil)
        local data = {coins={10}}
        store:SetAsync("user", data)
        data.coins[1] = 0
        assert(store:GetAsync("user").coins[1] == 10)
        assert(not workspace:GetAttribute("seen"))
        workspace:SetAttribute("seen",true)
        assert(#game:GetService("Players"):GetPlayers() == 3)
        print(headless.seed)
    "#,
        ],
        0,
    );
    assert_eq!(r["passed"], 20);
    for (i, row) in r["results"].as_array().unwrap().iter().enumerate() {
        assert_eq!(row["seed"], 42 + i);
        assert_eq!(row["log"].as_str().unwrap().trim(), (42 + i).to_string());
    }
}

#[test]
fn events_players_and_virtual_time() {
    run(
        &[
            "--empty",
            "--players",
            "0",
            "-e",
            r#"
        local players = game:GetService("Players")
        local remote = Instance.new("RemoteEvent")
        local count = 0
        players.PlayerAdded:Once(function(p) count += 1 end)
        local p = headless.join(42, "Tester")
        assert(count==1 and players:GetPlayerByUserId(42) == p)
        local event = Instance.new("BindableEvent")
        remote.OnServerEvent:Connect(function(from,x)
            task.delay(30, function()
                remote:FireClient(from, x+1)
                event:Fire(x)
            end)
        end)
        headless.send(p, remote, 41)
        assert(event.Event:Wait()==41 and os.clock()==30)
        assert(headless.messages[1].player == p and headless.messages[1].args[1] == 42)
        local h = game:GetService("RunService").Heartbeat
        assert(h:Wait() > 0)
        headless.leave(p)
        assert(#players:GetPlayers()==0)
        local timer = task.delay(1, function() error("cancelled") end)
        task.cancel(timer)
        task.wait(2)
    "#,
        ],
        0,
    );
}

#[test]
fn datamodel_place_properties_have_defaults() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        assert(game.PlaceVersion == 0)
        assert(game.PrivateServerId == "")
        local p = game:GetService("Players").Player1
        headless.client(p, [[
            assert(game.PlaceVersion == 0)
            assert(game.PrivateServerId == "")
        ]])
    "#,
        ],
        0,
    );
}

#[test]
fn rejects_failures_and_stalls() {
    for (source, reason) in [
        (
            "task.spawn(function() task.wait(); error('delayed') end)",
            "delayed",
        ),
        ("task.defer(function() error('deferred') end)", "deferred"),
        ("task.delay(30,function() error('timer') end)", "timer"),
        ("return false", "Test must"),
        ("require('./absent')", "Cannot resolve"),
        ("Instance.new('BindableEvent').Event:Wait()", "stalled"),
        (
            "print('[AUTOTEST] SUMMARY passed=1 failed=1')",
            "AutoTest reported",
        ),
        ("print('[AUTOTEST] PASS money')", "Missing AutoTest"),
        ("workspace:WaitForChild('absent')", "Missing child"),
        ("local x = ", "syntax error"),
    ] {
        let r = run(&["--empty", "-e", source], 1);
        assert!(
            r["results"][0]["log"].as_str().unwrap().contains(reason),
            "{r}"
        );
    }
}

#[test]
fn hung_test_does_not_kill_its_neighbor() {
    let r = run(
        &[
            "--empty",
            "--timeout",
            "1",
            "--repeat",
            "2",
            "-e",
            "if headless.seed == 1 then while true do end end",
        ],
        1,
    );
    assert_eq!(r["passed"], 1);
    assert!(
        r["results"][0]["log"]
            .as_str()
            .unwrap()
            .contains("Timed out")
    );
}

#[test]
fn discovers_tests_and_relative_requires() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path();
    fs::create_dir_all(path.join("tests/headless/sub")).unwrap();
    invoke(path, &[], 2);
    fs::write(path.join("tests/headless/util.luau"), "return {}").unwrap();
    fs::write(
        path.join("tests/headless/sub/check.spec.luau"),
        "assert(require('../util') == require('../util'))",
    )
    .unwrap();
    fs::write(
        path.join("tests/headless/check_test.lua"),
        "return function() assert(true) end",
    )
    .unwrap();
    assert_eq!(invoke(path, &[], 0)["passed"], 2);
}

#[test]
fn loads_place_and_preserves_script_context() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path();
    fs::write(path.join("default.project.json"),r#"{"name":"Test","tree":{"$className":"DataModel","ReplicatedStorage":{"$className":"ReplicatedStorage","A":{"$path":"a.luau"},"B":{"$path":"b.luau"}}}}"#).unwrap();
    fs::write(
        path.join("a.luau"),
        "return {value=require(script.Parent.B)}",
    )
    .unwrap();
    fs::write(path.join("b.luau"), "return script.Name").unwrap();
    invoke(path, &["--check"], 0);
    invoke(
        path,
        &[
            "-e",
            r#"
        local root=game:GetService("ReplicatedStorage")
        local a=require(root:WaitForChild("A"))
        assert(a.value=="B" and a==require(root.A))
    "#,
        ],
        0,
    );
    fs::write(path.join("b.luau"), "local x =").unwrap();
    invoke(path, &["--check"], 1);
    fs::write(path.join("b.luau"), "return require(script.Parent.A)").unwrap();
    let r = invoke(path, &["-e", "require(game.ReplicatedStorage.A)"], 1);
    assert!(
        r["results"][0]["log"]
            .as_str()
            .unwrap()
            .contains("Circular require")
    );
}

#[test]
fn multiplayer_and_disaster_examples() {
    run(
        &[
            "--empty",
            "--clients",
            "12",
            "examples/multiplayer.test.luau",
            "examples/datastore.test.luau",
        ],
        0,
    );
}

#[test]
fn public_tree_and_client_lifetime() {
    run(
        &[
            "--empty",
            "--clients",
            "2",
            "-e",
            r#"
        local players=game:GetService("Players")
        local p=players.Player1
        local priv=Instance.new("Folder")
        priv.Name="Private"
        priv.Parent=game:GetService("ServerStorage")
        local rs=game:GetService("ReplicatedStorage")
        local val=Instance.new("IntValue")
        val.Name="Round"; val.Value=1; val.Parent=rs
        local script=Instance.new("LocalScript")
        script.Source="_G.ready=game.Players.LocalPlayer.UserId"
        script.Parent=game:GetService("StarterPlayer")
        headless.startClient(p,script)
        assert(headless.client(p,[[
            assert(not game:GetService("ServerStorage"):FindFirstChild("Private"))
            assert(not pcall(function() game:GetService("DataStoreService"):GetDataStore("test") end))
            assert(game.ReplicatedStorage.Round.Value==1)
            task.delay(1,function() error("stale client timer") end)
            return _G.ready
        ]])==1)
        val.Value=2
        workspace:SetAttribute("Round",2)
        headless.sync()
        assert(headless.client(p,[[return game.ReplicatedStorage.Round.Value+workspace:GetAttribute("Round")]])==4)
        headless.client(players.Player2, [[
            game.Players.PlayerRemoving:Connect(function(player) _G.left = player.UserId end)
            game.Players.PlayerAdded:Connect(function(player) _G.entered = player.UserId end)
        ]])
        headless.leave(p)
        assert(not pcall(headless.client,p,"return 1"))
        local p2=headless.join(1)
        headless.client(players.Player2,"assert(_G.left==1 and _G.entered==1)")
        headless.client(p2,"assert(_G.ready==nil)")
        task.wait(2)
    "#,
        ],
        0,
    );
}

#[test]
fn configurable_seeded_faults() {
    let options = [
        "--empty",
        "--seed",
        "17",
        "--simulate-outage",
        "1",
        "--datastore-latency",
        "5",
        "--datastore-error-rate",
        "0.25",
        "--datastore-budget",
        "20",
        "-e",
        r#"
        local db=game:GetService("DataStoreService"):GetDataStore("X")
        assert(not pcall(db.GetAsync,db,"a"))
        assert(math.abs(os.clock()-0.005)<1e-6)
        task.wait(1)
        for _=1,21 do print(pcall(db.IncrementAsync,db,"a")) end
        local s=headless.datastore.stats()
        assert(s.injected>0 and s.injected<20 and s.throttled==1 and s.outage==1)
        assert(s.succeeded+s.injected==20)
    "#,
    ];
    assert_eq!(
        run(&options, 0)["results"][0]["log"],
        run(&options, 0)["results"][0]["log"]
    );
    for p in ["NaN", "1.01", "infinity"] {
        assert!(
            !Command::new(env!("CARGO_BIN_EXE_rbx-headless"))
                .args(["--datastore-error-rate", p, "-e", "print(1)"])
                .output()
                .unwrap()
                .status
                .success()
        );
    }
}

#[test]
fn datastore_options_accept_experimental_features() {
    // ProfileStore configures DataStoreOptions before creating its store.
    run(
        &[
            "--empty",
            "-e",
            r#"
        local options = Instance.new("DataStoreOptions")
        options:SetExperimentalFeatures({v2 = true})
        local service = game:GetService("DataStoreService")
        local store = service:GetDataStore("S", nil, options)
        assert(store ~= nil)
        store:SetAsync("k", {coins = 10})
        assert(store:GetAsync("k").coins == 10)
        assert(service:GetDataStore("S", nil, options) == store)
        assert(not pcall(function() options:SetExperimentalFeatures("v2") end))
        assert(not pcall(function() service:GetDataStore("S", nil, {}) end))
    "#,
        ],
        0,
    );
}

#[test]
fn clients_run_concurrently_and_background_errors_fail() {
    run(
        &[
            "--empty",
            "--clients",
            "10",
            "-e",
            r#"
        headless.runClients("task.wait(5); assert(time()==5)")
    "#,
        ],
        0,
    );
    let report = run(
        &[
            "--empty",
            "--duration",
            "10",
            "-e",
            r#"
        headless.startClient(game.Players.Player1,"task.wait(5); error('background client failure')")
    "#,
        ],
        1,
    );
    assert!(
        report["results"][0]["log"]
            .as_str()
            .unwrap()
            .contains("background client failure")
    );
}

#[test]
fn bundled_shop_example() {
    let project = "examples/shop/default.project.json";
    run(&["--project", project, "--check"], 0);
    let result = run(
        &[
            "--project",
            project,
            "--clients",
            "4",
            "examples/shop/checkout.test.luau",
        ],
        0,
    );
    assert!(
        result["results"][0]["log"]
            .as_str()
            .unwrap()
            .contains("Checkout passed")
    );
}

#[test]
fn play_saved_places_and_rojo_with_isolated_clients() {
    let dir = tempfile::tempdir().unwrap();
    let test = Path::new("examples/play/round.test.luau")
        .canonicalize()
        .unwrap();
    for name in ["local.rbxl", "local.rbxlx"] {
        let path = dir.path().join(name);
        let built = Command::new("rojo")
            .args(["build", "examples/play", "-o"])
            .arg(&path)
            .output()
            .unwrap();
        assert!(built.status.success(), "{built:?}");
        let result = run(
            &[
                "--play",
                path.to_str().unwrap(),
                "--players",
                "3",
                test.to_str().unwrap(),
                "--fail-on-warn",
                "--repeat",
                "2",
            ],
            0,
        );
        for r in result["results"].as_array().unwrap() {
            assert_eq!(r["simulation"]["messages"], 3);
            assert_eq!(
                r["simulation"]["clientScripts"].as_array().unwrap().len(),
                13
            );
            assert_eq!(r["simulation"]["players"], 3);
        }
        if name == "local.rbxl" {
            let r = invoke(dir.path(), &["--play", "--duration", "1"], 0);
            assert_eq!(r["results"][0]["simulation"]["time"], 1);
        }
    }
    let result = invoke(dir.path(), &["--play"], 2);
    assert!(
        result["error"]
            .as_str()
            .unwrap()
            .contains("Multiple projects")
    );
    let r = run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--server-only",
            "--players",
            "2",
            "-e",
            "assert(game.Players.Player2:GetAttribute('Joined') and game.Players.Player2.Character)",
        ],
        0,
    );
    assert_eq!(r["results"][0]["simulation"]["messages"], 0);
}

#[test]
fn play_preserves_diagnostics_on_failures() {
    let r = run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "-e",
            "warn('[AUTOTEST] World module failed: missing dependency')",
        ],
        1,
    );
    assert_eq!(r["results"][0]["simulation"]["warnings"], 1);
    let r = run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "-e",
            "headless.client(game.Players.Player1,[[error('client error')]])",
        ],
        1,
    );
    assert!(
        r["results"][0]["log"]
            .as_str()
            .unwrap()
            .contains("client error")
    );
    assert_eq!(r["results"][0]["simulation"]["players"], 1);
}

#[test]
fn play_accepts_only_local_numeric_model_fixtures_and_reports_missing_ones() {
    let models = tempfile::tempdir().unwrap();
    fs::write(models.path().join("42.rbxmx"),r#"<roblox version="4"><Item class="Part" referent="RBX1"><Properties><string name="Name">Example</string></Properties></Item></roblox>"#).unwrap();
    let fixture = models.path().to_str().unwrap();
    let src = r#"local service=game:GetService("InsertService")
        local a=service:LoadAsset(42)
        assert(a.Example:IsA("Part"))
        a:Destroy()
        assert(service:LoadAsset(42).Example:IsA("Part"))"#;
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--strict",
            "--assets",
            fixture,
            "--duration",
            "1",
            "-e",
            src,
        ],
        0,
    );
    let r = run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--strict",
            "--assets",
            fixture,
            "-e",
            "assert(not pcall(function() game:GetService('InsertService'):LoadAsset(43) end))",
        ],
        1,
    );
    assert_eq!(r["results"][0]["simulation"]["limits"]["missingAsset"], 1);
    let r = run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--strict",
            "--duration",
            "0",
        ],
        1,
    );
    assert_eq!(
        r["results"][0]["simulation"]["waiting"][0],
        "Players.Player1.Score"
    );
}

#[test]
fn play_keyboard_and_character_are_local_to_the_recipient() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "2",
            "-e",
            r#"
        local p=game.Players.Player1
        local q=game.Players.Player2
        headless.client(p,[[game:GetService("UserInputService").InputBegan:Connect(function(input) _G.key=input.KeyCode end)]])
        headless.key(p,Enum.KeyCode.E,true)
        local check=[[return game:GetService("UserInputService"):IsKeyDown(Enum.KeyCode.E)]]
        assert(headless.client(p,check) and not headless.client(q,check))
        assert(headless.client(p,"return _G.key==Enum.KeyCode.E"))
        headless.key(p,Enum.KeyCode.E,false)
        assert(not headless.client(p,check))
    "#,
        ],
        0,
    );
}

#[test]
fn play_copies_binary_attribute_strings_to_clients() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path();
    // One String attribute "Data" holding the bytes FF 00 10.
    let blob = "AQAAAAQAAABEYXRhAgMAAAD/ABA=";
    fs::write(path.join("Blob.rbxmx"), format!(r#"<roblox version="4"><Item class="Folder" referent="RBX1"><Properties><string name="Name">Blob</string><BinaryString name="AttributesSerialize">{blob}</BinaryString></Properties></Item></roblox>"#)).unwrap();
    fs::write(path.join("Server.server.luau"), "").unwrap();
    fs::write(path.join("default.project.json"), format!(r#"{{"name":"Attr","tree":{{"$className":"DataModel","Lighting":{{"$className":"Lighting","$properties":{{"AttributesSerialize":{{"BinaryString":"{blob}"}}}}}},"ReplicatedStorage":{{"$className":"ReplicatedStorage","Blob":{{"$path":"Blob.rbxmx"}}}},"ServerScriptService":{{"$className":"ServerScriptService","Server":{{"$path":"Server.server.luau"}}}}}}}}"#)).unwrap();
    let r = invoke(
        path,
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        local p=game.Players.Player1
        local blob=game.ReplicatedStorage.Blob
        local read=[[return string.byte(%s:GetAttribute("Data"),1,-1)]]
        local function bytes(at)
            return table.concat({headless.client(p,string.format(read,at))},",")
        end
        assert(bytes("game.ReplicatedStorage.Blob")=="255,0,16")
        blob:SetAttribute("Other",1)
        task.wait()
        assert(headless.client(p,[[return game.ReplicatedStorage.Blob:GetAttribute("Other")]])==1)
        assert(bytes("game.ReplicatedStorage.Blob")=="255,0,16")
        local copy=blob:Clone()
        copy.Name="Copy"
        copy.Parent=workspace
        task.wait()
        headless.sync()
        assert(bytes("workspace.Copy")=="255,0,16")
        assert(headless.client(p,[[return game.Lighting:GetAttribute("Data")]])==nil)
        blob:SetAttribute("Data",nil)
        task.wait()
        assert(headless.client(p,[[return game.ReplicatedStorage.Blob:GetAttribute("Data")]])==nil)
    "#,
        ],
        0,
    );
    assert_eq!(
        r["results"][0]["simulation"]["limits"]["binaryAttribute"],
        1
    );
}

#[test]
fn play_client_events_humanoid_states_and_playing_tracks() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "-e",
            r#"
        local p=game.Players.Player1
        assert(headless.client(p,[[
            local input=game:GetService("UserInputService")
            local gui=game:GetService("GuiService")
            local box=Instance.new("TextBox")
            for _,e in {input.TextBoxFocused,input.TextBoxFocusReleased,input.TouchStarted,input.TouchEnded,input.TouchMoved,
                input.GamepadConnected,input.GamepadDisconnected,box.Focused,box.FocusLost,box.ReturnPressedFromOnScreenKeyboard,
                gui.MenuOpened,gui.MenuClosed} do
                e:Connect(function() end)
            end
            local h=game.Players.LocalPlayer.Character.Humanoid
            h:SetStateEnabled(Enum.HumanoidStateType.Climbing,false)
            return #h.Animator:GetPlayingAnimationTracks()==0 and not h:GetStateEnabled(Enum.HumanoidStateType.Climbing)
        ]]))
        local m=p.Character or p.CharacterAdded:Wait()
        local h,root=m.Humanoid,m.HumanoidRootPart
        local jumping=Enum.HumanoidStateType.Jumping
        local changes={}
        h.StateEnabledChanged:Connect(function(s,on) table.insert(changes,{s,on}) end)
        task.wait(0.5)
        local y=root.Position.Y
        h:SetStateEnabled(jumping,false)
        h:SetStateEnabled(jumping,false)
        assert(not h:GetStateEnabled(jumping) and h:GetStateEnabled(Enum.HumanoidStateType.Climbing))
        assert(#changes==1 and changes[1][1]==jumping and changes[1][2]==false)
        assert(headless.client(p,[[return game.Players.LocalPlayer.Character.Humanoid:GetStateEnabled(Enum.HumanoidStateType.Jumping)]]))
        h:ChangeState(jumping)
        assert(h:GetState()~=jumping)
        h.Jump=true
        task.wait(0.15)
        assert(math.abs(root.Position.Y-y)<0.1,tostring(root.Position))
        h:SetStateEnabled(jumping,true)
        h.Jump=true
        task.wait(0.15)
        assert(root.Position.Y>y+1,tostring(root.Position))
        local animator=h.Animator
        local a,b=animator:LoadAnimation(Instance.new("Animation")),animator:LoadAnimation(Instance.new("Animation"))
        assert(#animator:GetPlayingAnimationTracks()==0 and a.Speed==1)
        a:Play()
        b:Play(0.1,0.5,2)
        local list=animator:GetPlayingAnimationTracks()
        assert(#list==2 and list[1]==a and list[2]==b and b.Speed==2 and b.WeightCurrent==0.5)
        a:AdjustSpeed(0)
        a:AdjustWeight(0.25)
        assert(a.Speed==0 and a.WeightCurrent==0.25 and a.WeightTarget==0.25)
        a:Stop()
        b:Play()
        list=animator:GetPlayingAnimationTracks()
        assert(#list==1 and list[1]==b and b.Speed==1 and not a.IsPlaying and a.WeightCurrent==0)
    "#,
        ],
        0,
    );
}

#[test]
fn play_generated_avatars_report_r15() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "-e",
            r#"
        local p=game.Players.Player1
        local r15=Enum.HumanoidRigType.R15
        local m=p.Character or p.CharacterAdded:Wait()
        assert(m.Humanoid.RigType==r15 and m:FindFirstChild("UpperTorso"),tostring(m.Humanoid.RigType))
        assert(game.Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"),r15).Humanoid.RigType==r15)
        assert(headless.client(p,[[return game.Players.LocalPlayer.Character.Humanoid.RigType==Enum.HumanoidRigType.R15]]))
    "#,
        ],
        0,
    );
}

#[test]
fn play_maps_fresh_remote_references_and_keeps_server_storage_private() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "-e",
            r#"
        local p=game.Players.Player1
        local ready=game.ReplicatedStorage.Ready
        local remote=Instance.new("RemoteEvent")
        remote.Name="Check" remote.Parent=game.ReplicatedStorage
        task.wait(.1)
        headless.client(p,[[
            game.ReplicatedStorage.Check.OnClientEvent:Connect(function(data)
                assert(data.part.Parent==workspace.Build and data.part.Name=="Wheel")
                assert(data.secret==nil)
                _G.delivered=true
            end)
        ]])
        local m=Instance.new("Model") m.Name="Build" m.Parent=workspace
        local part=Instance.new("Part") part.Name="Wheel" part.Parent=m
        local private=Instance.new("Part") private.Parent=game:GetService("ServerStorage")
        remote:FireClient(p,{part=part,secret=private})
        assert(headless.client(p,"return _G.delivered"))
    "#,
        ],
        0,
    );
}

#[test]
fn play_handles_late_replication_and_distinguishes_unresolved_startup() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "-e",
            r#"
        task.delay(6,function()
            local v=Instance.new("Folder")
            v.Name="Late"
            v.Parent=workspace
        end)
        assert(headless.client(game.Players.Player1,[[return workspace:WaitForChild("Late").Name]])=="Late")
    "#,
        ],
        0,
    );
    let r = run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "-e",
            r#"
        headless.startClient(game.Players.Player1,[[workspace:WaitForChild("Never")]])
        task.wait(6)
    "#,
        ],
        1,
    );
    assert!(
        r["results"][0]["log"]
            .as_str()
            .unwrap()
            .contains("Workspace.Never")
    );
}

#[test]
fn play_control_adapter_tracks_pressed_keys() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "-e",
            r#"
        local p=game.Players.Player1
        headless.key(p,Enum.KeyCode.W,true)
        assert(headless.client(p,[[
            local ctl=require(game.Players.LocalPlayer.PlayerScripts.PlayerModule):GetControls()
            assert(ctl:GetMoveVector()==-Vector3.zAxis)
            ctl:Disable()
            return ctl:GetMoveVector()==Vector3.zero
        ]]))
        assert(headless.status().limits.keyboardControls==1)
    "#,
        ],
        0,
    );
}

#[test]
fn input_priority_and_local_product_data() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local p = game.Players.Player1
        headless.products={[17]={Name="Trial"}}
        headless.client(p,[[
            local m=game:GetService("MarketplaceService")
            assert(m:GetProductInfo(17).Name=="Trial")
            local c=game:GetService("ContextActionService")
            c:BindActionAtPriority("first",function() _G.winner=1 return Enum.ContextActionResult.Sink end,false,3000,Enum.KeyCode.E)
            c:BindAction("second",function() _G.winner=2 end,false,Enum.KeyCode.E)
        ]])
        headless.key(p,Enum.KeyCode.E,true)
        assert(headless.client(p,"return _G.winner")==1)
    "#,
        ],
        0,
    );
}

#[test]
fn play_clock_warmup_is_explicit_and_reported() {
    let report = run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--warmup",
            "3",
            "--duration",
            "1",
            "-e",
            "assert(os.clock()==3)",
        ],
        0,
    );
    assert_eq!(report["results"][0]["simulation"]["warmup"], 3);
    assert_eq!(report["results"][0]["simulation"]["time"], 4);
}
