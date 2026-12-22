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
fn parallel_luau_runs_actors_phases_messages_and_shared_tables() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local sss = game:GetService("ServerScriptService")
        local registry = game:GetService("SharedTableRegistry")
        local out = registry:GetSharedTable("out")
        assert(registry:GetSharedTable("out") == out)
        local module = Instance.new("ModuleScript")
        module.Source = "local n = 0 return { bump = function() n += 1 return n end }"
        module.Parent = game:GetService("ReplicatedStorage")
        assert(require(module).bump() == 1)
        _G.flag = true
        local actor = Instance.new("Actor")
        local folder = Instance.new("Folder")
        folder.Parent = actor
        actor.Parent = sss
        assert(folder:GetActor() == actor and actor:GetActor() == actor and workspace:GetActor() == nil)
        local ok, err = pcall(task.desynchronize)
        assert(not ok and err:find("descendant of an Actor"), err)
        assert(not pcall(function() actor:BindToMessage("hit", print) end))
        assert(not pcall(function() workspace.ChildAdded:ConnectParallel(function() end) end))
        local script = Instance.new("Script")
        script.Source = [=[
        	local out = game:GetService("SharedTableRegistry"):GetSharedTable("out")
        	-- Modules, _G and shared belong to the Actor.
        	out.bumped = require(game.ReplicatedStorage.ModuleScript).bump()
        	out.sawFlag = _G.flag == true
        	local actor = script:GetActor()
        	actor:BindToMessage("hit", function(data, part)
        		data.n += 1
        		out.hits = data.n
        		out.isPart = part == workspace.Target
        		out.hitParallel = not pcall(function() workspace.Name = "Workspace" end)
        	end)
        	actor:BindToMessageParallel("compute", function(n)
        		out.writeBlocked = not pcall(function() workspace.Name = "x" end)
        		out.destroyBlocked = not pcall(function() workspace.Target:Destroy() end)
        		local sum = 0
        		for i = 1, n do
        			sum += i
        		end
        		out.sum = sum
        		task.synchronize()
        		workspace:SetAttribute("sum", sum)
        	end)
        	workspace.ChildAdded:ConnectParallel(function(child)
        		out.child = child.Name
        		out.childWriteBlocked = not pcall(function() child.Name = "y" end)
        	end)
        	task.desynchronize()
        	out.desyncWriteBlocked = not pcall(function() workspace:SetAttribute("x", 1) end)
        	task.desynchronize()
        	task.synchronize()
        	workspace:SetAttribute("back", true)
        ]=]
        script.Parent = actor
        local target = Instance.new("Part")
        target.Name = "Target"
        target.Parent = workspace
        headless.start(script)
        assert(out.bumped == 1 and out.sawFlag == false and _G.flag == true)
        task.wait()
        assert(out.desyncWriteBlocked and workspace:GetAttribute("back") == true)
        local data = { n = 2 }
        actor:SendMessage("hit", data, target)
        assert(out.hits == nil, "messages arrive later")
        task.wait()
        assert(out.hits == 3 and data.n == 2 and out.isPart and not out.hitParallel)
        ok, err = pcall(function() actor:SendMessage("hit", { f = print }) end)
        assert(not ok and err:find("cannot be sent"), err)
        actor:SendMessage("compute", 10)
        task.wait()
        assert(out.writeBlocked and out.destroyBlocked and out.sum == 55 and workspace:GetAttribute("sum") == 55 and target.Parent)
        Instance.new("Folder").Parent = workspace
        task.wait()
        assert(out.child == "Folder" and out.childWriteBlocked)
        registry:SetSharedTable("out", nil)
        assert(registry:GetSharedTable("out") ~= out)
        assert(not pcall(function() registry:SetSharedTable("x", {}) end))
        -- A client's Actor scripts get a context of their own too.
        local localActor = Instance.new("Actor")
        local ls = Instance.new("LocalScript")
        ls.Source = [=[
        	local st = game:GetService("SharedTableRegistry"):GetSharedTable("c")
        	st.n = require(game.ReplicatedStorage.ModuleScript).bump()
        	st.actor = script:GetActor() ~= nil
        ]=]
        ls.Parent = localActor
        localActor.Parent = game:GetService("ReplicatedStorage")
        headless.sync()
        local p = game.Players.Player1
        headless.client(p, [=[require(game.ReplicatedStorage.ModuleScript).bump()]=])
        headless.startClient(p, ls)
        task.wait()
        assert(headless.client(p, [=[local st = game:GetService("SharedTableRegistry"):GetSharedTable("c") return st.n == 1 and st.actor]=]))
        -- SharedTable values follow Roblox's key, value and freezing rules.
        local st = SharedTable.new({ "a", "b", "c", x = { y = 1 } })
        assert(typeof(st) == "SharedTable" and st[1] == "a" and typeof(st.x) == "SharedTable" and st.x.y == 1)
        local keys = {}
        for k in st do
        	table.insert(keys, tostring(k))
        end
        assert(table.concat(keys, ",") == "1,2,3,x" and SharedTable.size(st) == 4)
        assert(not pcall(function() st[true] = 1 end) and not pcall(function() st.f = print end))
        assert(not pcall(function() st[-1] = 1 end) and not pcall(SharedTable.new, { [true] = 1 }))
        local frozen = SharedTable.cloneAndFreeze(st, true)
        assert(SharedTable.isFrozen(frozen) and SharedTable.isFrozen(frozen.x) and not SharedTable.isFrozen(st))
        assert(not pcall(function() frozen.z = 1 end) and not pcall(SharedTable.clear, frozen))
        st.n = 1
        assert(SharedTable.increment(st, "n", 2) == 1 and st.n == 3 and not pcall(SharedTable.increment, st, 1, 1))
        SharedTable.update(st, "n", function(v) return v * 2 end)
        assert(st.n == 6)
        assert(st ~= SharedTable.clone(st) and SharedTable.clone(st).x == st.x and SharedTable.clone(st, true).x ~= st.x)
        st[2] = nil
        assert(SharedTable.size(st) == 4)
        SharedTable.clear(st)
        assert(SharedTable.size(st) == 0 and not pcall(SharedTable.size, {}))
    "#,
        ],
        0,
    );
}

#[test]
fn thread_safety_and_simulation_access_follow_the_api_reference() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local registry = game:GetService("SharedTableRegistry")
        local out = registry:GetSharedTable("checks")
        local part = Instance.new("Part")
        part.Name, part.Anchored, part.Parent = "Target", true, workspace
        local gui = Instance.new("ScreenGui")
        Instance.new("Frame", gui).Name = "Box"
        gui.Parent = game:GetService("StarterGui")
        local actor = Instance.new("Actor")
        actor.Parent = game:GetService("ServerScriptService")
        local script = Instance.new("Script")
        script.Source = [=[
        	local out = game:GetService("SharedTableRegistry"):GetSharedTable("checks")
        	script:GetActor():BindToMessageParallel("check", function()
        		local part = workspace.Target
        		local function refused(fn)
        			local ok, err = pcall(fn)
        			return if ok then "" else err
        		end
        		-- Safe methods and ReadSafe properties work in parallel.
        		out.safe = refused(function()
        			return workspace:Raycast(Vector3.zero, Vector3.one), part:GetMass(), part.CFrame, part:FindFirstChild("x")
        		end) == ""
        		out.unsafeCall = refused(function() part:ApplyImpulse(Vector3.one) end)
        		out.unsafeRead = refused(function() return game.StarterGui.ScreenGui.Box.AbsoluteSize end)
        		out.write = refused(function() part.Name = "x" end)
        	end)
        ]=]
        script.Parent = actor
        headless.start(script)
        task.wait()
        actor:SendMessage("check")
        task.wait()
        assert(out.safe, "safe members")
        assert(out.unsafeCall:find("Function BasePart.ApplyImpulse is not safe to call in parallel"), out.unsafeCall)
        assert(out.unsafeRead:find("Property GuiBase2d.AbsoluteSize is not safe to read in parallel"), out.unsafeRead)
        assert(out.write:find("not safe to write in parallel"), out.write)

        -- A function bound with BindToSimulation uses only members with simulation
        -- access, though it may parent a new instance.
        local rs = game:GetService("RunService")
        local seen = {}
        local binding = rs:BindToSimulation(function()
        	local function try(name, fn)
        		local ok, err = pcall(fn)
        		seen[name] = if ok then true else err
        	end
        	try("cframe", function() part.CFrame = part.CFrame * CFrame.new(0, 1, 0) end)
        	try("name", function() return part.Name end)
        	try("destroy", function() part:Destroy() end)
        	local new = Instance.new("Part")
        	try("parentNew", function() new.Parent = workspace end)
        	try("reparent", function() new.Parent = nil end)
        end)
        task.wait(1 / 60)
        binding:Disconnect()
        assert(seen.cframe == true and part.Position.Y >= 1, tostring(seen.cframe))
        assert(seen.name:find("Instance.Name has no simulation access"), seen.name)
        assert(seen.destroy:find("Instance.Destroy has no simulation access") and part.Parent == workspace, seen.destroy)
        assert(seen.parentNew == true and seen.reparent:find("Instance.Parent has no simulation access"), tostring(seen.reparent))
        -- Outside the binding, everything works again.
        assert(part.Name == "Target")
        "#,
        ],
        0,
    );
}
#[test]
fn server_authority_bindings_step_at_their_frequency_and_report_prediction() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local rs = game:GetService("RunService")
        local log = {}
        local sim = rs:BindToSimulation(function(dt) table.insert(log, "sim:" .. dt) end)
        local first = rs:BindToSimulation(function() table.insert(log, "first") end, Enum.StepFrequency.Hz60, 1)
        local anim = rs:BindToAnimation(function() table.insert(log, "anim") end, nil, 3000)
        local slow = rs:BindToSimulation(function(dt) table.insert(log, "slow:" .. dt) end, "Hz30")
        assert(typeof(sim) == "RBXScriptConnection" and sim.Connected)
        task.wait(2 / 60)
        local sixtieth, thirtieth = tostring(1 / 60), tostring(2 / 60)
        local want = { "anim", "first", "sim:" .. sixtieth, "anim", "first", "sim:" .. sixtieth, "slow:" .. thirtieth }
        assert(table.concat(log, ",") == table.concat(want, ","), table.concat(log, ","))
        local hz1 = 0
        local once = rs:BindToAnimation(function(dt) hz1 += 1 assert(dt == 1) end, Enum.StepFrequency.Hz1)
        for _, c in { sim, first, anim, slow } do
        	c:Disconnect()
        end
        assert(not sim.Connected)
        table.clear(log)
        task.wait(1)
        assert(#log == 0 and hz1 == 1, hz1)
        once:Disconnect()
        assert(not pcall(rs.BindToSimulation, rs, "x"))
        assert(not pcall(rs.BindToSimulation, rs, print, Enum.KeyCode.A))
        assert(not pcall(rs.BindToSimulation, rs, print, nil, 1.5))
        local ok, err = pcall(rs.BindToSimulationParallel, rs, print)
        assert(not ok and err:find("Actor"), err)
        assert(not pcall(rs.BindToAnimationParallel, rs, print))
        -- Parallel bindings run desynchronized, after the serial ones.
        local out = game:GetService("SharedTableRegistry"):GetSharedTable("out")
        local actor = Instance.new("Actor")
        local script = Instance.new("Script")
        script.Source = [=[
        	local out = game:GetService("SharedTableRegistry"):GetSharedTable("out")
        	local rs = game:GetService("RunService")
        	local c
        	c = rs:BindToSimulationParallel(function(dt)
        		out.blocked = not pcall(function() workspace:SetAttribute("x", 1) end)
        		out.dt = dt
        		task.synchronize()
        		workspace:SetAttribute("steps", (workspace:GetAttribute("steps") or 0) + 1)
        		c:Disconnect()
        	end, Enum.StepFrequency.Hz15)
        	rs:BindToAnimationParallel(function() out.anim = true end)
        ]=]
        script.Parent = actor
        actor.Parent = game:GetService("ServerScriptService")
        headless.start(script)
        task.wait(8 / 60)
        assert(out.blocked and out.dt == 4 / 60 and out.anim and workspace:GetAttribute("steps") == 1)
        -- Nothing is ever resimulated, and the place's settings decide the rest.
        assert(rs:IsResimulating() == false)
        assert(typeof(rs.Rollback) == "RBXScriptSignal" and rs.Rollback.Connect)
        assert(rs:GetPredictionStatus(workspace) == Enum.PredictionStatus.None)
        workspace.UseFixedSimulation = Enum.RolloutState.Disabled
        local idle = rs:BindToAnimation(function() end)
        assert(not pcall(rs.BindToSimulation, rs, print) and idle.Connected)
        idle:Disconnect()
        workspace.UseFixedSimulation = Enum.RolloutState.Default
        workspace.AuthorityMode = Enum.AuthorityMode.Server
        assert(rs:GetPredictionStatus(workspace) == Enum.PredictionStatus.Authoritative)
        assert(not pcall(rs.SetPredictionMode, rs, workspace, Enum.PredictionMode.On))
        assert(not pcall(rs.GetPredictionStatus, rs, "x"))
        assert(workspace.PredictionMode == Enum.PredictionMode.Automatic)
        assert(not pcall(function() workspace.PredictionMode = Enum.PredictionMode.On end))
        local p = game.Players.Player1
        p:LoadCharacter()
        local root = p.Character.HumanoidRootPart
        local function part(name, offset)
        	local x = Instance.new("Part")
        	x.Name = name
        	x.Anchored = true
        	x.Position = root.Position + offset
        	x.Parent = workspace
        	return x
        end
        part("Near", Vector3.new(10, 0, 0))
        local far = part("Far", Vector3.new(200, 0, 0))
        local cart = Instance.new("Model")
        cart.Name = "Cart"
        local body = part("Body", Vector3.new(0, 0, 100))
        body.Parent = cart
        local wheel = part("Wheel", Vector3.new(0, 0, 60))
        wheel.Parent = cart
        local weld = Instance.new("WeldConstraint")
        weld.Part0, weld.Part1, weld.Parent = body, wheel, body
        Instance.new("Humanoid").Parent = cart
        cart.Parent = workspace
        headless.sync()
        assert(headless.client(p, [=[
        	local rs = game:GetService("RunService")
        	local S = Enum.PredictionStatus
        	local me = game.Players.LocalPlayer
        	local near, far = workspace.Near, workspace.Far
        	assert(rs:GetPredictionStatus(me.Character) == S.Predicted)
        	assert(rs:GetPredictionStatus(me.Character.Head) == S.Predicted)
        	assert(rs:GetPredictionStatus(me.Character.Humanoid) == S.Predicted)
        	assert(rs:GetPredictionStatus(near) == S.Predicted)
        	assert(rs:GetPredictionStatus(far) == S.None)
        	assert(rs:GetPredictionStatus(workspace.Cart.Body) == S.Predicted, "welded to a near part")
        	assert(rs:GetPredictionStatus(workspace.Cart) == S.Predicted)
        	assert(rs:GetPredictionStatus(workspace.Cart.Humanoid) == S.Predicted)
        	assert(rs:GetPredictionStatus(workspace) == S.None)
        	local changed = 0
        	far:GetPropertyChangedSignal("PredictionMode"):Connect(function() changed += 1 end)
        	rs:SetPredictionMode(far, Enum.PredictionMode.On)
        	rs:SetPredictionMode(far, "On")
        	assert(far.PredictionMode == Enum.PredictionMode.On and changed == 1)
        	assert(rs:GetPredictionStatus(far) == S.Predicted)
        	rs:SetPredictionMode(near, 2)
        	assert(rs:GetPredictionStatus(near) == S.None)
        	assert(not pcall(rs.SetPredictionMode, rs, near, Enum.PredictionStatus.None))
        	assert(not pcall(rs.SetPredictionMode, rs, near))
        	return rs:IsResimulating() == false
        ]=]))
        headless.predictionRadius = 500
        assert(headless.client(p, [=[return game:GetService("RunService"):GetPredictionStatus(workspace.Far) == Enum.PredictionStatus.Predicted]=]))
        assert(far.PredictionMode == Enum.PredictionMode.Automatic, "modes are per client")
        workspace.AuthorityMode = Enum.AuthorityMode.Automatic
        assert(headless.client(p, [=[return game:GetService("RunService"):GetPredictionStatus(workspace.Far) == Enum.PredictionStatus.None]=]))
        -- Clients bind too.
        assert(headless.client(p, [=[
        	local n = 0
        	game:GetService("RunService"):BindToSimulation(function() n += 1 end, Enum.StepFrequency.Hz10)
        	task.wait(12 / 60)
        	return n == 2
        ]=]))
    "#,
        ],
        0,
    );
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
fn teams_follow_player_team_neutral_and_team_color() {
    run(
        &[
            "--empty",
            "--players",
            "0",
            "-e",
            r#"
        local teams = game:GetService("Teams")
        local red, blue, spectators = Instance.new("Team"), Instance.new("Team"), Instance.new("Team")
        red.Name, red.TeamColor = "Red", BrickColor.new("Bright red")
        blue.Name, blue.TeamColor = "Blue", BrickColor.new("Bright blue")
        spectators.Name, spectators.TeamColor, spectators.AutoAssignable = "Spectators", BrickColor.new("Black"), false
        red.Parent, blue.Parent, spectators.Parent = teams, teams, teams
        local log = {}
        for _, t in teams:GetTeams() do
            t.PlayerAdded:Connect(function(p) table.insert(log, "+" .. t.Name .. ":" .. p.Name) end)
            t.PlayerRemoved:Connect(function(p) table.insert(log, "-" .. t.Name .. ":" .. p.Name) end)
        end
        assert(#teams:GetTeams() == 3)
        -- Joins fill the auto-assignable team with the fewest players.
        local a, b = headless.join(1, "A"), headless.join(2, "B")
        assert(a.Team == red and b.Team == blue and not a.Neutral and a.TeamColor == red.TeamColor)
        assert(#red:GetPlayers() == 1 and red:GetPlayers()[1] == a and #spectators:GetPlayers() == 0)
        a.TeamColor = BrickColor.new("Bright blue")
        assert(a.Team == blue and #blue:GetPlayers() == 2 and #red:GetPlayers() == 0)
        a.Neutral = true
        assert(a.Team == nil and #blue:GetPlayers() == 1)
        a.Neutral = false
        assert(a.Team == blue)
        b.Team = nil
        assert(b.Neutral and #blue:GetPlayers() == 1)
        b.Team = spectators
        assert(not b.Neutral and b.TeamColor == spectators.TeamColor)
        headless.sync()
        assert(headless.client(b, [[
            local me = game.Players.LocalPlayer
            local t = game:GetService("Teams").Spectators
            return me.Team == t and #t:GetPlayers() == 1 and #game:GetService("Teams"):GetTeams() == 3
        ]]))
        headless.leave(b)
        assert(#spectators:GetPlayers() == 0)
        local expected = "+Red:A +Blue:B -Red:A +Blue:A -Blue:A +Blue:A -Blue:B +Spectators:B -Spectators:B"
        assert(table.concat(log, " ") == expected, table.concat(log, " "))
        assert(Instance.new("Team").AutoAssignable and #Instance.new("Team"):GetPlayers() == 0)
    "#,
        ],
        0,
    );
}

#[test]
fn server_lifecycle_events_restarts_memory_services_and_graphics_requests() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local log = {}
        game.ServerRestartScheduled:Connect(function(at, source, attributes)
            table.insert(log, `restart {at.UnixTimestamp - DateTime.now().UnixTimestamp} {source.Name} {attributes.message}`)
        end)
        game.ServerLowMemoryWarning:Connect(function() table.insert(log, "low memory") end)
        headless.scheduleRestart(300, Enum.CloseReason.RobloxMaintenance, { message = "patch" })
        headless.scheduleRestart()
        headless.lowMemory()
        assert(table.concat(log, ", ") == "restart 300 RobloxMaintenance patch, restart 0 DeveloperUpdate nil, low memory", table.concat(log, ", "))
        assert(not pcall(headless.scheduleRestart, -1))
        -- Services created on first use fire ServiceAdded once.
        local added = {}
        game.ServiceAdded:Connect(function(service) table.insert(added, service.ClassName) end)
        assert(game:FindService("VRService") == nil)
        local vr = game:GetService("VRService")
        assert(game:GetService("VRService") == vr and game:GetService("Workspace") == workspace)
        assert(table.concat(added, ",") == "VRService", table.concat(added, ","))
        assert(not pcall(game.GetService, game, "NotAService"))
        -- F10 asks a client for better graphics, Shift+F10 for worse.
        headless.client(p, [[
            _G.quality = {}
            game.GraphicsQualityChangeRequest:Connect(function(better) table.insert(_G.quality, tostring(better)) end)
        ]])
        headless.key(p, Enum.KeyCode.F10, true)
        headless.key(p, Enum.KeyCode.F10, false)
        headless.key(p, Enum.KeyCode.LeftShift, true)
        headless.key(p, Enum.KeyCode.F10, true)
        local quality = headless.client(p, [[return table.concat(_G.quality, " ")]])
        assert(quality == "true false", quality)
        -- Closing waits for BindToClose callbacks, then the services go.
        local saved, removing = false, {}
        game:BindToClose(function()
            task.wait(2)
            saved = true
        end)
        game.ServiceRemoving:Connect(function(service)
            assert(saved)
            removing[service.ClassName] = true
        end)
        local before = os.clock()
        headless.close()
        assert(saved and os.clock() - before >= 2)
        assert(removing.Workspace and removing.Players and removing.VRService and not removing.Terrain)
    "#,
        ],
        0,
    );
}

#[test]
fn close_fires_after_bind_to_close_and_on_leaving_clients() {
    let r = run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local players = game:GetService("Players")
        local a, b = players:GetPlayers()[1], players:GetPlayers()[2]
        -- A leaving player's client fires Close; the other client's does not.
        for _, p in { a, b } do
            headless.client(p, [[
                game.Close:Connect(function()
                    print("client closing " .. game.Players.LocalPlayer.Name)
                end)
            ]])
        end
        headless.leave(a)
        task.wait()
        -- On the server, Close fires after the BindToClose callbacks return, and
        -- teardown waits for its handlers.
        local order = {}
        game:BindToClose(function()
            task.wait(1)
            table.insert(order, "bind")
        end)
        game.Close:Connect(function()
            task.wait(1)
            table.insert(order, "close")
        end)
        game.ServiceRemoving:Connect(function(service)
            if service.ClassName == "Workspace" then
                table.insert(order, "removing")
            end
        end)
        local before = os.clock()
        headless.close()
        assert(table.concat(order, ",") == "bind,close,removing", table.concat(order, ","))
        assert(os.clock() - before >= 2)
    "#,
        ],
        0,
    );
    let log = r["results"][0]["log"].as_str().unwrap();
    assert!(log.contains("client closing Player1"), "{log}");
    assert!(!log.contains("client closing Player2"), "{log}");
}

#[test]
fn characters_spawn_on_their_teams_spawn_locations() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local Teams = game:GetService("Teams")
        local function team(color)
            local t = Instance.new("Team")
            t.TeamColor, t.AutoAssignable, t.Parent = BrickColor.new(color), false, Teams
            return t
        end
        local red, blue = team("Bright red"), team("Bright blue")
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, Vector3.new(400, 2, 400), Vector3.new(0, -1, 0), workspace
        local function spawnAt(x, color, neutral)
            local s = Instance.new("SpawnLocation")
            s.Anchored, s.Size, s.Position = true, Vector3.new(6, 1, 6), Vector3.new(x, 0.5, 0)
            s.Neutral, s.TeamColor, s.Parent = neutral, BrickColor.new(color), workspace
            return s
        end
        local redSpawn, blueSpawn = spawnAt(-100, "Bright red", false), spawnAt(100, "Bright blue", false)
        local p = game.Players:GetPlayers()[1]
        local function spawnX()
            p:LoadCharacter()
            return p.Character.HumanoidRootPart.Position.X
        end
        -- Team spawns take only their team; a neutral player has none here.
        p.Team = red
        assert(spawnX() == -100)
        p.Team = blue
        assert(spawnX() == 100)
        p.Neutral = true
        assert(spawnX() == 0)
        -- A neutral spawn takes everyone, and players pick among open spawns at random.
        local neutral = spawnAt(0, "Medium stone grey", true)
        local seen = {}
        p.Team = blue
        for _ = 1, 20 do
            seen[spawnX()] = true
        end
        assert(seen[100] and seen[0] and not seen[-100])
        -- Disabled spawns take no one.
        neutral.Enabled, blueSpawn.Enabled = false, false
        assert(spawnX() == 0 and p.Character.HumanoidRootPart.Position.Y == 5)
        neutral.Enabled, blueSpawn.Enabled = true, true
        -- RespawnLocation wins when it is open to the player, and is ignored otherwise.
        p.RespawnLocation = neutral
        for _ = 1, 5 do
            assert(spawnX() == 0)
        end
        p.RespawnLocation = redSpawn
        assert(spawnX() ~= -100)
        p.RespawnLocation = nil
        -- Touching a spawn that allows it changes the player's team, unless it is disabled.
        redSpawn.AllowTeamChangeOnTouch = true
        p.Character:PivotTo(CFrame.new(-100, 4, 0))
        task.wait(0.2)
        assert(p.Team == red and p.TeamColor == red.TeamColor and not p.Neutral)
        blueSpawn.AllowTeamChangeOnTouch, blueSpawn.Enabled = true, false
        p.Character:PivotTo(CFrame.new(100, 4, 0))
        task.wait(0.2)
        assert(p.Team == red)
        neutral.AllowTeamChangeOnTouch = true
        p.Character:PivotTo(CFrame.new(0, 4, 0))
        task.wait(0.2)
        assert(p.Neutral and p.Team == nil)
    "#,
        ],
        0,
    );
}

#[test]
fn spawns_give_force_fields_that_stop_take_damage() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, Vector3.new(100, 2, 100), Vector3.new(0, -1, 0), workspace
        local spawn = Instance.new("SpawnLocation")
        spawn.Anchored, spawn.Size, spawn.Position, spawn.Parent = true, Vector3.new(6, 1, 6), Vector3.new(0, 0.5, 0), workspace
        assert(spawn.Duration == 10)
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        local c, h = p.Character, p.Character.Humanoid
        local field = c:FindFirstChildOfClass("ForceField")
        assert(field)
        -- TakeDamage leaves a protected humanoid alone, healing included; Health writes still apply.
        h:TakeDamage(30)
        h:TakeDamage(-5)
        assert(h.Health == 100)
        h.Health = 90
        assert(h.Health == 90)
        task.wait(9.9)
        assert(field.Parent == c)
        task.wait(0.2)
        assert(field.Parent == nil and not c:FindFirstChildOfClass("ForceField"))
        h:TakeDamage(30)
        assert(h.Health == 60)
        -- A ForceField in the RootPart or a containing model protects; one in the Workspace does not.
        local other = Instance.new("ForceField")
        other.Parent = h.RootPart
        h:TakeDamage(10)
        assert(h.Health == 60)
        other.Parent = workspace
        h:TakeDamage(10)
        assert(h.Health == 50)
        local outer = Instance.new("Model")
        outer.Parent = workspace
        c.Parent = outer
        other.Parent = outer
        h:TakeDamage(10)
        assert(h.Health == 50)
        -- A Duration of 0 gives no ForceField.
        spawn.Duration = 0
        p:LoadCharacter()
        assert(not p.Character:FindFirstChildOfClass("ForceField"))
        p.Character.Humanoid:TakeDamage(25)
        assert(p.Character.Humanoid.Health == 75)
    "#,
        ],
        0,
    );
}

#[test]
fn kicked_players_leave_and_the_message_is_recorded() {
    run(
        &[
            "--empty",
            "--players",
            "3",
            "-e",
            r#"
        local players = game:GetService("Players")
        local a, b, c = players.Player1, players.Player2, players.Player3
        local left = {}
        players.PlayerRemoving:Connect(function(p) table.insert(left, p.Name) end)
        a:Kick("cheating")
        a:Kick("again")
        -- The disconnect happens on the next resumption point.
        assert(a.Parent == players and #left == 0)
        task.wait()
        assert(a.Parent == nil and left[1] == "Player1")
        a:Kick("gone")
        -- Over 500 bytes from the server, Roblox shows its default notice instead.
        b:Kick(string.rep("x", 501))
        local ok, err = pcall(headless.client, c, [[game.Players.Player2:Kick()]])
        assert(not ok and err:find("Cannot kick a non-local Player from a LocalScript", 1, true), err)
        headless.client(c, [[game.Players.LocalPlayer:Kick("bye")]])
        task.wait()
        assert(#players:GetPlayers() == 0 and table.concat(left, ",") == "Player1,Player2,Player3")
        local kicks = headless.kicks
        assert(#kicks == 3 and kicks[1].player == a and kicks[1].message == "cheating")
        assert(kicks[2].userId == 2 and kicks[2].message == nil and kicks[3].message == "bye")
    "#,
        ],
        0,
    );
}

#[test]
fn idle_players_fire_idled_and_are_disconnected_after_20_minutes() {
    // Twenty idle minutes step a client's frames, which takes seconds on a slow runner.
    run(
        &[
            "--empty",
            "--players",
            "1",
            "--timeout",
            "60",
            "-e",
            r#"
        local players = game:GetService("Players")
        local a = players.Player1
        headless.client(a, [[
            _G.idled = {}
            game.Players.LocalPlayer.Idled:Connect(function(t) table.insert(_G.idled, t) end)
        ]])
        -- Idled fires only on the client.
        a.Idled:Connect(function() error("Idled fired on the server") end)
        local function idled()
            return headless.client(a, "return #_G.idled, _G.idled[#_G.idled]")
        end
        task.wait(119.9)
        assert(idled() == 0)
        task.wait(0.2)
        local n, t = idled()
        assert(n == 1 and math.abs(t - 120) < 0.05, `{n} {t}`)
        task.wait(30)
        n, t = idled()
        assert(n == 2 and math.abs(t - 150) < 0.05, `{n} {t}`)
        -- Input makes the player active again, and the count starts over.
        headless.key(a, Enum.KeyCode.W, true)
        headless.key(a, Enum.KeyCode.W, false)
        task.wait(119.9)
        assert(idled() == 2)
        task.wait(0.2)
        n, t = idled()
        assert(n == 3 and math.abs(t - 120) < 0.05, `{n} {t}`)
        -- With disconnectIdle false the player stays past 20 minutes, and Idled keeps
        -- firing every 30 seconds.
        headless.disconnectIdle = false
        task.wait(1230 - 120)
        n, t = idled()
        assert(a.Parent == players and n == 3 + 37 and math.abs(t - 1230) < 0.05, `{n} {t}`)
        -- Otherwise a player idle for 20 minutes is disconnected.
        headless.disconnectIdle = nil
        local left = {}
        players.PlayerRemoving:Connect(function(p) table.insert(left, p.Name) end)
        task.wait(29.8)
        assert(a.Parent == players)
        task.wait(0.2)
        assert(a.Parent == nil and left[1] == "Player1")
        local record = headless.idleDisconnects
        assert(#record == 1 and record[1].player == a and record[1].userId == 1)
    "#,
        ],
        0,
    );
}

#[test]
fn bans_evict_players_refuse_joins_and_keep_history() {
    run(
        &[
            "--empty",
            "--players",
            "3",
            "-e",
            r#"
        local P = game:GetService("Players")
        local left = {}
        P.PlayerRemoving:Connect(function(p) table.insert(left, p.UserId) end)
        local function ban(config)
            local base = { UserIds = { 2 }, Duration = 60, DisplayReason = "Cheating", PrivateReason = "speed" }
            for k, v in config or {} do base[k] = v end
            return pcall(P.BanAsync, P, base)
        end
        -- Arguments are checked before anything happens.
        for _, bad in { { UserIds = {} }, { UserIds = { 0 } }, { Duration = 0 }, { Duration = -2 }, { Duration = 1.5 },
            { DisplayReason = string.rep("x", 401) }, { PrivateReason = 5 }, { ApplyToUniverse = "yes" } } do
            assert(not ban(bad))
        end
        local many = {}
        for i = 1, 51 do many[i] = i end
        assert(not ban({ UserIds = many }) and #left == 0 and next(headless.banHistory) == nil)
        local start = os.clock()
        assert(ban() and os.clock() > start, "BanAsync yields")
        task.wait()
        assert(left[1] == 2 and #P:GetPlayers() == 2 and P:GetPlayerByUserId(2) == nil)
        assert(headless.join(2) == nil and #P:GetPlayers() == 2, "a banned user cannot join")
        local item = headless.banHistory[2][1]
        assert(item.Ban and item.Duration == 60 and item.PlaceId == -1 and item.DisplayReason == "Cheating")
        assert(math.abs(DateTime.fromIsoDate(item.StartTime).UnixTimestamp - os.time()) <= 1)
        task.wait(61)
        assert(headless.join(2) ~= nil, "the ban ran out")
        -- A permanent place ban, lifted only by a place unban.
        assert(ban({ Duration = -1, ApplyToUniverse = false }))
        task.wait()
        assert(not P:GetPlayerByUserId(2))
        P:UnbanAsync({ UserIds = { 2 } })
        assert(headless.join(2) == nil, "a universe unban leaves a place ban")
        P:UnbanAsync({ UserIds = { 2 }, ApplyToUniverse = false })
        assert(headless.join(2) ~= nil)
        -- Bans from other servers can be seeded.
        headless.banHistory[7] = { { Ban = true, Duration = -1, PlaceId = -1, StartTime = "2020-01-01T00:00:00Z", DisplayReason = "", PrivateReason = "" } }
        assert(headless.join(7) == nil)
        -- History needs a live server, and the API is server only.
        assert(not pcall(P.GetBanHistoryAsync, P, 2))
        headless.studio = false
        local pages = P:GetBanHistoryAsync(2)
        local list = pages:GetCurrentPage()
        assert(pages.IsFinished and #list == 4 and list[2].Duration == -1 and list[2].PlaceId == game.PlaceId)
        assert(list[3].Ban == false and list[3].PlaceId == -1 and list[4].PlaceId == game.PlaceId)
        assert(not pcall(pages.AdvanceToNextPageAsync, pages) and #P:GetBanHistoryAsync(99):GetCurrentPage() == 0)
        assert(headless.client(P.Player1, [[
            local P = game:GetService("Players")
            return not pcall(P.BanAsync, P, { UserIds = { 3 }, Duration = 5, DisplayReason = "", PrivateReason = "" })
                and not pcall(P.GetBanHistoryAsync, P, 3)
        ]]))
        P.BanningEnabled = false
        assert(not ban() and not pcall(P.UnbanAsync, P, { UserIds = { 2 } }))
    "#,
        ],
        0,
    );
}

#[test]
fn user_lookups_come_from_players_and_fixtures() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local players = game:GetService("Players")
        local me = players.Player1
        local function fails(pattern, f, ...)
            local ok, err = pcall(f, ...)
            assert(not ok and tostring(err):find(pattern, 1, true), tostring(err))
        end
        headless.users = { [42] = { Name = "River", DisplayName = "Riv" }, [43] = { Name = "Sky" } }
        -- A list of friend IDs, or the older "userId:friendId" form; either side counts.
        headless.friends = { [1] = { 42, 99 }, ["43:1"] = true }
        local start = os.clock()
        assert(players:GetUserIdFromNameAsync("river") == 42 and os.clock() > start)
        assert(players:GetUserIdFromNameAsync("PLAYER1") == 1)
        assert(players:GetNameFromUserIdAsync(42) == "River" and players:GetNameFromUserIdAsync(1) == "Player1")
        fails("Unknown user", players.GetUserIdFromNameAsync, players, "Nobody")
        fails("Players:GetNameFromUserIdAsync() failed: Unknown user", players.GetNameFromUserIdAsync, players, 7)
        fails("Unable to cast string to User", players.GetNameFromUserIdAsync, players, "abc")

        local url, ready = players:GetUserThumbnailAsync(42, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size420x420)
        assert(url == "rbxthumb://type=AvatarHeadShot&id=42&w=420&h=420" and ready)
        url, ready = players:GetUserThumbnailAsync(7, Enum.ThumbnailType.AvatarThumbnail, Enum.ThumbnailSize.Size48x48)
        assert(url == "rbxthumb://type=Avatar&id=0&w=48&h=48" and not ready)
        fails("Unable to cast string to ThumbnailType", players.GetUserThumbnailAsync, players, 1, "x", Enum.ThumbnailSize.Size48x48)

        local pages = players:GetFriendsAsync(1)
        assert(pages.ClassName == "FriendPages" and pages.IsFinished)
        local page = pages:GetCurrentPage()
        -- 99 is not a user, so it is left out like a deleted account.
        assert(#page == 2 and page[1].Id == 42 and page[1].Username == "River" and page[1].DisplayName == "Riv")
        assert(page[2].Id == 43 and page[2].DisplayName == "Sky" and page[1].IsOnline == nil)
        assert(#headless.create("FriendPages"):GetCurrentPage() == 0)
        url = players:GetUserThumbnailAsync(42, Enum.ThumbnailType.HeadShot.Value, Enum.ThumbnailSize.Size48x48.Value)
        assert(url == "rbxthumb://type=AvatarHeadShot&id=42&w=48&h=48", url)
        assert(players:GetFriendsAsync(43):GetCurrentPage()[1].Id == 1)
        fails("No pages to advance to", pages.AdvanceToNextPageAsync, pages)
        fails("Request Failed because HTTP 400", players.GetFriendsAsync, players, 7)
        local many = {}
        for id = 100, 159 do
            headless.users[id] = { Name = "U" .. id }
            table.insert(many, id)
        end
        headless.friends[42] = many
        local big = players:GetFriendsAsync(42)
        assert(not big.IsFinished and #big:GetCurrentPage() == 50 and big:GetCurrentPage()[1].Id == 1)
        big:AdvanceToNextPageAsync()
        assert(big.IsFinished and #big:GetCurrentPage() == 11 and big:GetCurrentPage()[11].Id == 159)

        -- The friendship fixture alone decides, even for a friend with no user entry.
        assert(me:IsFriendsWithAsync(42) and me:IsFriendsWithAsync(43) and me:IsFriendsWithAsync(99))
        assert(not me:IsFriendsWithAsync(7))
        assert(me:IsFriendsWith(42))
        -- Answers are cached per player and user, as in Roblox.
        headless.friends = {}
        assert(me:IsFriendsWithAsync(42))
        local count = 0
        for _, entry in headless.userLookups do
            if entry.method == "IsFriendsWithAsync" then
                count += 1
            end
        end
        assert(count == 4 and headless.userLookups[1].method == "GetUserIdFromNameAsync")
        headless.friends = { [1] = { 43 } }
        headless.client(me, [[
            local players = game:GetService("Players")
            assert(players:GetNameFromUserIdAsync(43) == "Sky")
            assert(players.LocalPlayer:IsFriendsWithAsync(43) and not players.LocalPlayer:IsFriendsWithAsync(42))
        ]])
    "#,
        ],
        0,
    );
}

#[test]
fn parties_and_experience_events_come_from_fixtures() {
    run(
        &[
            "--empty",
            "--players",
            "0",
            "-e",
            r#"
        local Players, social = game:GetService("Players"), game:GetService("SocialService")
        local a, b, c = headless.join(1, "Ann"), headless.join(2, "Bo"), headless.join(3, "Cy")
        headless.parties = {
            p1 = { 2, { UserId = 9, PlaceId = 77, JobId = "elsewhere" }, 1 },
            p2 = { 3, 42 },
        }
        assert(a.PartyId == "p1" and c.PartyId == "p2" and headless.join(4, "Di").PartyId == "")
        local party = social:GetPartyAsync("p1")
        assert(#party == 3 and party[1].UserId == 2 and party[1].JobId == game.JobId and party[2].PlaceId == 77
            and party[2].JobId == "elsewhere" and party[2].PrivateServerId == "" and party[3].UserId == 1)
        -- A member who is not in the experience is left out.
        assert(#social:GetPartyAsync("p2") == 1 and #social:GetPartyAsync("none") == 0)
        local members = social:GetPlayersByPartyId("p1")
        assert(#members == 2 and table.find(members, a) and table.find(members, b))
        assert(#social:GetPlayersByPartyId("") == 0)
        assert(not pcall(social.GetPartyAsync, social, 5))
        -- Experience events, with RSVPs from the client.
        local now = DateTime.now().UnixTimestamp
        headless.experienceEvents = {
            { Id = "late", Title = "Finale", StartTime = DateTime.fromUnixTimestamp(now + 7200), EndTime = DateTime.fromUnixTimestamp(now + 9000) },
            { Id = "soon", Title = "Launch", ThumbnailIds = { 5 }, StartTime = DateTime.fromUnixTimestamp(now + 60), EndTime = DateTime.fromUnixTimestamp(now + 3600) },
            { Id = "live", Title = "Now", StartTime = DateTime.fromUnixTimestamp(now - 60), EndTime = DateTime.fromUnixTimestamp(now + 60) },
            { Id = "past", StartTime = DateTime.fromUnixTimestamp(now - 7200), EndTime = DateTime.fromUnixTimestamp(now - 3600) },
            { Id = "gone", StartTime = DateTime.fromUnixTimestamp(now + 60), Status = Enum.ExperienceEventStatus.Cancelled },
        }
        local soon = social:GetExperienceEventAsync("soon")
        assert(soon.Title == "Launch" and soon.DisplayTitle == "Launch" and soon.ThumbnailIds[1] == 5 and not soon.HasStarted
            and soon.Status == Enum.ExperienceEventStatus.Active and soon.UserRsvpStatus == nil)
        assert(soon.StartTime.Year == DateTime.fromUnixTimestamp(now + 60):ToUniversalTime().Year)
        assert(social:GetExperienceEventAsync("missing") == nil)
        local upcoming = social:GetUpcomingExperienceEventsAsync()
        assert(#upcoming == 3 and upcoming[1].Id == "live" and upcoming[1].HasStarted and upcoming[2].Id == "soon" and upcoming[3].Id == "late")
        assert(not pcall(social.GetEventRsvpStatusAsync, social, "soon"))
        headless.rsvps[1] = { late = Enum.RsvpStatus.NotGoing }
        headless.rsvp = Enum.RsvpStatus.Going
        assert(headless.client(a, [[
            local social = game:GetService("SocialService")
            assert(social:GetEventRsvpStatusAsync("soon") == Enum.RsvpStatus.None)
            assert(social:GetEventRsvpStatusAsync("late") == Enum.RsvpStatus.NotGoing)
            assert(not pcall(social.GetEventRsvpStatusAsync, social, "live"))
            assert(not pcall(social.PromptRsvpToEventAsync, social, "missing"))
            assert(social:PromptRsvpToEventAsync("soon") == Enum.RsvpStatus.Going)
            assert(social:GetExperienceEventAsync("soon").UserRsvpStatus == Enum.RsvpStatus.Going)
            return true
        ]]))
        assert(#headless.rsvpPrompts == 1 and headless.rsvpPrompts[1].player == a and headless.rsvpPrompts[1].eventId == "soon")
        headless.rsvp = nil
        assert(headless.client(a, [[return game:GetService("SocialService"):PromptRsvpToEventAsync("late")]]) == Enum.RsvpStatus.NotGoing)
        headless.rsvp = function(player, id, current)
            assert(player == a and id == "late" and current == Enum.RsvpStatus.NotGoing)
            return Enum.RsvpStatus.Going
        end
        assert(headless.client(a, [[return game:GetService("SocialService"):PromptRsvpToEventAsync("late")]]) == Enum.RsvpStatus.Going)
        assert(headless.rsvps[1].late == Enum.RsvpStatus.Going)
    "#,
        ],
        0,
    );
}

#[test]
fn user_service_lookups_come_from_players_and_fixtures() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local UserService = game:GetService("UserService")
        local p = game.Players:GetPlayers()[1]
        headless.users = { [156] = { Name = "builderman", HasVerifiedBadge = true }, [7] = { Name = "seven", DisplayName = "Seven" } }
        local start = time()
        local infos = UserService:GetUserInfosByUserIdsAsync({ 156, -1, 999, 7, p.UserId, p.User })
        assert(time() > start and #infos == 4, #infos)
        local byId = {}
        for _, info in infos do byId[info.Id] = info end
        assert(byId[156].Username == "builderman" and byId[156].DisplayName == "builderman" and byId[156].HasVerifiedBadge)
        assert(byId[7].DisplayName == "Seven" and not byId[7].HasVerifiedBadge and byId[p.UserId].Username == p.Name)
        assert(headless.userLookups[#headless.userLookups].method == "GetUserInfosByUserIdsAsync")
        assert(not pcall(UserService.GetUserInfosByUserIdsAsync, UserService, 156))
        -- Results are limited to 250 a minute.
        local many = {}
        for i = 1, 250 do many[i] = 156 end
        assert(not pcall(UserService.GetUserInfosByUserIdsAsync, UserService, many))
        task.wait(60)
        assert(#UserService:GetUserInfosByUserIdsAsync(many) == 250)
        -- A global user ID resolves to the experience's User, as Player.User does.
        assert(UserService:GetUserFromGlobalUserIdAsync(p.UserId) == p.User)
        assert(UserService:GetUserFromGlobalUserIdAsync(156).DomainType == p.User.DomainType)
        assert(not pcall(UserService.GetUserFromGlobalUserIdAsync, UserService, -5))
        assert(not headless.client(p, "return (pcall(function() return game:GetService('UserService'):GetUserFromGlobalUserIdAsync(1) end))"))
    "#,
        ],
        0,
    );
}

#[test]
fn friends_presence_and_game_invites_come_from_fixtures() {
    run(
        &[
            "--empty",
            "--players",
            "0",
            "-e",
            r#"
        local a = headless.join(1, "Ann")
        local b = headless.join(2, "Ben")
        local c = headless.join(3, "Cat")
        headless.users = { [4] = { Name = "Dee" }, [5] = { Name = "Eve", DisplayName = "Evie" }, [6] = { Name = "Fay" } }
        headless.friends = { [1] = { 2, 4, 5, 6 } }
        headless.presence = { [4] = { LastLocation = "Other Game", PlaceId = 99, GameId = "job-9", LocationType = 4 } }
        headless.pastPlayers = { 6 }
        local t = os.clock()
        local here = a:GetFriendsInServerAsync()
        assert(os.clock() > t and #here == 1 and here[1] == b)
        assert(#b:GetFriendsInServerAsync() == 1 and #c:GetFriendsInServerAsync() == 0)
        local online = a:GetFriendsOnlineAsync()
        assert(#online == 2, #online)
        assert(online[1].VisitorId == 2 and online[1].UserName == "Ben" and online[1].IsOnline and online[1].PlaceId == game.PlaceId and online[1].GameId == game.JobId and online[1].LocationType == 4)
        assert(online[2].VisitorId == 4 and online[2].LastLocation == "Other Game" and online[2].PlaceId == 99 and type(online[2].LastOnline) == "string")
        assert(#a:GetFriendsOnlineAsync(1) == 1)
        -- Answers are cached for 30 seconds.
        headless.presence[5] = { LastLocation = "Lobby" }
        assert(#a:GetFriendsOnlineAsync() == 2)
        task.wait(30)
        assert(#a:GetFriendsOnlineAsync() == 3)
        local playedIds = a:GetFriendsWhoPlayedAsync()
        assert(table.concat(playedIds, ",") == "2,6", table.concat(playedIds, ","))
        -- Clients ask about their own player's friends.
        assert(headless.client(a, [[
            local list = game.Players.LocalPlayer:GetFriendsInServerAsync()
            return #list == 1 and list[1].Name == "Ben" and list[1].Parent == game.Players
        ]]))
        -- Invites.
        local social = game:GetService("SocialService")
        assert(social:CanSendGameInviteAsync(a) and social:CanSendGameInviteAsync(a, 2) and not social:CanSendGameInviteAsync(a, 3))
        headless.canInvite = false
        assert(not social:CanSendGameInviteAsync(a))
        headless.canInvite = function(player, id) return player == b and id == nil end
        assert(social:CanSendGameInviteAsync(b) and not social:CanSendGameInviteAsync(a))
        assert(not pcall(social.CanSendGameInviteAsync, social, workspace))
        headless.client(a, [[
            _G.closed = {}
            game:GetService("SocialService").GameInvitePromptClosed:Connect(function(player, ids)
                table.insert(_G.closed, player == game.Players.LocalPlayer and #ids == 0)
            end)
            local options = Instance.new("ExperienceInviteOptions")
            options.PromptMessage = "Join me"
            game:GetService("SocialService"):PromptGameInvite(game.Players.LocalPlayer, options)
        ]])
        social:PromptGameInvite(a)
        task.wait()
        assert(#headless.invitePrompts == 2 and headless.invitePrompts[1].player == a and headless.invitePrompts[1].options.PromptMessage == "Join me")
        assert(headless.client(a, "return #_G.closed == 2 and _G.closed[1] and _G.closed[2]"))
        assert(not pcall(social.PromptGameInvite, social, a, workspace))
    "#,
        ],
        0,
    );
}

#[test]
fn user_values_identify_players_and_stand_in_for_user_ids() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local Players = game:GetService("Players")
        local a, b = Players.Player1, Players.Player2
        game.GameId = 777
        local user = a.User
        assert(typeof(user) == "User" and user.DomainType == Enum.DomainType.Experience and user.DomainId == 777)
        assert(user.Id ~= a.UserId and user.Id > 2 ^ 32, "domain user IDs do not collide with global ones")
        local text = user:ToString()
        assert(type(text) == "string" and not text:find("[^%w%.%-_~]"), "URL-safe")
        assert(User.fromString(text) == user and User.fromString(text).Id == user.Id and a.User == user)
        assert(b.User ~= user and tostring(user) == text)
        assert(not pcall(User.fromString, "nope") and not pcall(User.fromString, 5))
        local made = User.fromId(42)
        assert(made.Id == 42 and made.DomainType == Enum.DomainType.Experience and made.DomainId == 777)
        assert(not pcall(User.fromId, -1) and not pcall(User.fromId, 1.5))
        assert(not pcall(function() return user.Name end) and not pcall(function() user.Id = 1 end))
        -- A fixture can give the domain user ID.
        headless.domainUserIds = { [2] = 9007199254 }
        assert(b.User.Id == 9007199254 and b.User == User.fromId(9007199254))
        -- Methods that take a user ID take a User.
        assert(Players:GetPlayerByUserId(a.User) == a and Players:GetPlayerByUserId(b.User) == b)
        assert(Players:GetNameFromUserIdAsync(b.User) == "Player2")
        headless.badges = { [5] = { IsEnabled = true } }
        game:GetService("BadgeService"):AwardBadgeAsync(a.User, 5)
        assert(game:GetService("BadgeService"):UserHasBadgeAsync(a.UserId, 5))
        assert(game:GetService("TextChatService"):CanUsersChatAsync(a.User, b.User))
        assert(headless.client(a, [[return game.Players.LocalPlayer.User == User.fromString(...)]], text))
        -- Friends in this experience come back as User values.
        headless.friends = { [1] = { 2, 3, 4 } }
        headless.users = { [3] = { Name = "Three" }, [4] = { Name = "Four" } }
        headless.places = { { Name = "Lobby", PlaceId = 0 }, { Name = "Arena", PlaceId = 55 } }
        headless.presence = { [3] = { PlaceId = 55, GameId = "arena-job" }, [4] = { PlaceId = 999, GameId = "elsewhere" } }
        local friends = a:GetFriendsInUniverseAsync()
        assert(#friends == 2 and friends[1].User == b.User and friends[1].GameId == game.JobId)
        assert(friends[2].User.Id == 3 + 2 ^ 52 and friends[2].PlaceId == 55 and friends[2].GameId == "arena-job")
        assert(Players:GetNameFromUserIdAsync(friends[2].User) == "Three")
    "#,
        ],
        0,
    );
}

#[test]
fn text_filtering_masks_fixture_words_and_records_requests() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local text, chat = game:GetService("TextService"), game:GetService("Chat")
        local a, b = game.Players.Player1, game.Players.Player2
        local function hidden(n) return string.rep("\35", n) end
        local result = text:FilterStringAsync("Hello Bad World", 1)
        assert(os.clock() > 0, "FilterStringAsync yields")
        -- With no fixture, text passes through.
        assert(result:GetNonChatStringForBroadcastAsync() == "Hello Bad World")
        headless.filter = { "bad", "ünï" }
        assert(result:GetNonChatStringForBroadcastAsync() == "Hello " .. hidden(3) .. " World")
        assert(result:GetNonChatStringForUserAsync(2) == "Hello " .. hidden(3) .. " World")
        assert(result:GetChatForUserAsync(2) == "")
        assert(chat:FilterStringForBroadcast("BADbad ünïcode", a) == hidden(6) .. " " .. hidden(3) .. "code")
        assert(chat:FilterStringAsync("so bad", a, b) == "so " .. hidden(3))
        headless.filter = function(s, from, to)
            return if to then s else string.upper(s)
        end
        assert(result:GetNonChatStringForBroadcastAsync() == "HELLO BAD WORLD")
        assert(result:GetNonChatStringForUserAsync(2) == "Hello Bad World")
        local ok, err = pcall(text.FilterStringAsync, text, "pet", 99)
        assert(not ok and err:find("not on this server"), err)
        assert(headless.client(a, [[
            return game:GetService("Chat"):FilterStringForBroadcast("hi", game.Players.LocalPlayer)
        ]]) == "HI")
        local log = headless.filtered
        assert(#log == 4 and log[1].text == "Hello Bad World" and log[1].fromUserId == 1)
        assert(log[1].context == Enum.TextFilterContext.PrivateChat and log[3].toUserId == 2)
    "#,
        ],
        0,
    );
}

#[test]
fn translated_filtering_and_table_entries_come_from_fixtures() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players.Player1
        local text = game:GetService("TextService")
        headless.filter = { "darn" }
        headless.textTranslations = { es = { ["darn it"] = "darn eso" }, fr = { ["darn it"] = "zut" } }
        local before = os.clock()
        local result = text:FilterAndTranslateStringAsync("darn it", p.UserId, { "es-mx", "fr", "de-de", "en-gb" })
        assert(os.clock() > before, "yields")
        assert(result.SourceLanguage == "en" and result.SourceText:GetNonChatStringForBroadcastAsync() == "\35\35\35\35 it")
        assert(result:GetTranslationForLocale("es-es"):GetNonChatStringForUserAsync(p.UserId) == "\35\35\35\35 eso")
        assert(result:GetTranslationForLocale("FR"):GetNonChatStringForBroadcastAsync() == "zut")
        assert(result:GetTranslationForLocale("de") == nil and result:GetTranslationForLocale("en") == nil)
        local all = result:GetTranslations()
        assert(all.es and all.fr and all.de == nil and all.en == nil)
        local last = headless.filtered[#headless.filtered]
        assert(last.method == "FilterAndTranslateStringAsync" and last.targetLocales[1] == "es-mx" and last.context == Enum.TextFilterContext.PrivateChat)
        headless.textTranslations = function(source, language) return if language == "ja" then "やった" else nil end
        assert(text:FilterAndTranslateStringAsync("yay", p.UserId, { "ja-jp" }, Enum.TextFilterContext.PublicChat):GetTranslations().ja)
        assert(not pcall(text.FilterAndTranslateStringAsync, text, "x", 999, { "es" }), "the sender must be here")
        assert(not pcall(text.FilterAndTranslateStringAsync, text, "x", p.UserId, "es"))
        assert(not pcall(text.FilterAndTranslateStringAsync, text, 1, p.UserId, { "es" }))
        -- Table entries in search order: the GUI's root table and its table ancestors,
        -- then the service's tables from the deepest up, then the cloud table.
        local service = game:GetService("LocalizationService")
        local function tbl(name, parent, key)
        	local t = Instance.new("LocalizationTable")
        	t.Name = name
        	t:SetEntryValue(key, "", "", "es", key .. "-es")
        	t.Parent = parent
        	return t
        end
        local outer = tbl("Outer", service, "outer")
        local inner = tbl("Inner", outer, "inner")
        tbl("Innermost", inner, "innermost")
        tbl("Second", service, "second")
        local guiTables = tbl("GuiParent", nil, "guiparent")
        local root = tbl("Root", guiTables, "root")
        local gui = Instance.new("ScreenGui")
        gui.RootLocalizationTable = root
        local label = Instance.new("TextLabel")
        label.Parent = gui
        headless.translations = { { Key = "cloud", Source = "", Context = "", Example = "", Values = { es = "nube" } } }
        local function keys(list)
        	local out = {}
        	for _, entries in list do
        		table.insert(out, entries[1].Key)
        	end
        	return table.concat(out, ",")
        end
        assert(keys(service:GetTableEntries(label)) == "root,guiparent,innermost,inner,outer,second,cloud", keys(service:GetTableEntries(label)))
        assert(keys(service:GetTableEntries()) == "innermost,inner,outer,second,cloud")
        assert(service:GetTableEntries(label)[1][1].Values.es == "root-es")
        headless.translations = nil
        assert(keys(service:GetTableEntries(workspace)) == "innermost,inner,outer,second")
        assert(not pcall(service.GetTableEntries, service, "x"))
        -- Core script tables come from a fixture.
        assert(#service:GetCorescriptLocalizations() == 0)
        headless.corescriptTables = { { { Key = "Menu", Source = "Menu", Context = "", Example = "", Values = { es = "Menú" } } } }
        local core = service:GetCorescriptLocalizations()
        assert(#core == 1 and core[1]:IsA("LocalizationTable") and core[1]:GetEntries()[1].Values.es == "Menú")
        assert(service:GetCorescriptLocalizations()[1] == core[1])
    "#,
        ],
        0,
    );
}

#[test]
fn text_chat_sends_filters_and_delivers_through_channels() {
    run(
        &[
            "--empty",
            "--players",
            "3",
            "-e",
            r#"
        local chat = game:GetService("TextChatService")
        local Status = Enum.TextChatMessageStatus
        local general = chat.TextChannels.RBXGeneral
        local a, b, c = game.Players.Player1, game.Players.Player2, game.Players.Player3
        assert(chat.TextChannels:FindFirstChild("RBXSystem") and #general:GetChildren() == 3)
        local source = general:GetChildren()[1]
        assert(source:IsA("TextSource") and source.Name == "Player1" and source.UserId == 1 and source.CanSend)
        local chatted = {}
        a.Chatted:Connect(function(text) table.insert(chatted, text) end)
        headless.runClients([[
            local chat = game:GetService("TextChatService")
            local me = game.Players.LocalPlayer
            _G.got, _G.sending = {}, {}
            chat.SendingMessage:Connect(function(m) table.insert(_G.sending, m.Status) end)
            chat.MessageReceived:Connect(function(m)
                table.insert(_G.got, { text = m.Text, prefix = m.PrefixText, from = m.TextSource and m.TextSource.UserId, status = m.Status, channel = m.TextChannel })
            end)
            chat.OnIncomingMessage = function(m)
                local props = Instance.new("TextChatMessageProperties")
                props.PrefixText = "[VIP] " .. m.PrefixText
                return props
            end
            chat.TextChannels.RBXGeneral.OnIncomingMessage = function(m)
                assert(string.sub(m.PrefixText, 1, 6) == "[VIP] ", "TextChatService's callback runs first")
            end
        ]])
        headless.filter = function(text, from, to) return if to == 2 then string.upper(text) else text end
        local sent = headless.chat(a, "hello there")
        assert(sent.Status == Status.Success and sent.Text == "hello there" and sent.PrefixText == "[VIP] Player1")
        assert(#sent.MessageId > 0 and sent.Timestamp.UnixTimestamp == os.time())
        local function got(p) return headless.client(p, "return _G.got") end
        local mine, theirs = got(a), got(b)
        assert(#mine == 1 and mine[1].from == 1 and mine[1].status == Status.Success and mine[1].prefix == "[VIP] Player1")
        -- Instances come back from a client as the server's own.
        assert(theirs[1].text == "HELLO THERE" and theirs[1].channel == general)
        assert(#got(c) == 1 and headless.client(a, "return _G.sending[1]") == Status.Sending)
        assert(chatted[1] == "hello there" and #headless.chatMessages == 1 and headless.chatMessages[1].channel == general)
        -- A server callback decides delivery to everyone but the sender.
        general.ShouldDeliverCallback = function(m, target) return target.UserId ~= 3 and m.TextSource == source end
        headless.chat(a, "secret")
        assert(#got(a) == 2 and #got(b) == 2 and #got(c) == 1)
        general.ShouldDeliverCallback = nil
        -- Commands run on the sending client and the server, and sink the message.
        local cmd = Instance.new("TextChatCommand")
        cmd.PrimaryAlias, cmd.SecondaryAlias = "/give", "/g"
        cmd.Parent = chat
        local triggered = {}
        cmd.Triggered:Connect(function(from, text) table.insert(triggered, from.UserId .. ":" .. text) end)
        headless.sync()
        headless.client(a, [[game:GetService("TextChatService"):WaitForChild("TextChatCommand").Triggered:Connect(function(_, t) _G.cmd = t end)]])
        assert(headless.chat(a, "/G sword").Status == Status.Success and triggered[1] == "1:/G sword")
        assert(headless.client(a, "return _G.cmd") == "/G sword" and #got(b) == 2)
        headless.chat(a, "/gift")
        assert(#triggered == 1 and #got(b) == 3, "an alias must end the message or be followed by a space")
        -- Permissions and privacy.
        source.CanSend = false
        assert(headless.chat(a, "muted").Status == Status.InvalidTextChannelPermissions and #got(b) == 3)
        source.CanSend = true
        headless.chatDisabled[1] = true
        assert(headless.chat(a, "hi").Status == Status.InvalidPrivacySettings)
        assert(not chat:CanUserChatAsync(1) and chat:CanUserChatAsync(2) and not chat:CanUsersChatAsync(1, 2))
        local direct = chat:CanUsersDirectChatAsync(2, { 1, 3, 99 })
        assert(#direct == 1 and direct[1] == 3)
        assert(not pcall(chat.CanUserChatAsync, chat, 99))
        assert(headless.client(b, [[
            local chat = game:GetService("TextChatService")
            return chat:CanUserChatAsync(2) and not pcall(chat.CanUserChatAsync, chat, 3) and not pcall(chat.CanUsersChatAsync, chat, 2, 3)
        ]]))
        headless.chatDisabled[1] = nil
        local long = headless.chat(a, "x")
        assert(long.Status == Status.Success)
        local status, text, metadata = headless.client(a, [[
            local m = game:GetService("TextChatService").TextChannels.RBXGeneral:SendAsync("x", string.rep("m", 201))
            return m.Status, m.Text, m.Metadata
        ]])
        assert(status == Status.Unknown and text == "" and metadata == "")
        -- Channels made by the server.
        local team = Instance.new("TextChannel")
        team.Name = "Team"
        team:SetDirectChatRequester(a)
        assert(#team:GetChildren() == 1 and team.DirectChatRequester == a)
        local added, new = team:AddUserAsync(2)
        assert(added.UserId == 2 and new and select(2, team:AddUserAsync(2)) == false)
        assert(team:AddUserAsync(99) == nil and not pcall(general.SendAsync, general, "server"))
        team.Parent = chat
        headless.sync()
        assert(headless.client(c, [[return not pcall(function() return game:GetService("TextChatService").Team:AddUserAsync(3) end)]]))
        assert(headless.chat(c, "nope", team).Status == Status.InvalidTextChannelPermissions)
        assert(headless.chat(a, "pair", team).Status == Status.Success and got(b)[#got(b)].text == "PAIR" and #got(c) == 3)
        -- System messages and bubbles stay on the client.
        assert(headless.client(c, [[
            local chat = game:GetService("TextChatService")
            local bubble
            chat.BubbleDisplayed:Connect(function(part, m) bubble = m.Text end)
            chat:DisplayBubble(workspace, "npc")
            local m = chat.TextChannels.RBXSystem:DisplaySystemMessage("Welcome", "Info")
            return m.Status == Enum.TextChatMessageStatus.Success and m.TextSource == nil and _G.got[#_G.got].text == "Welcome" and bubble == "npc"
        ]]))
        assert(not pcall(general.DisplaySystemMessage, general, "x") and #got(a) == 5)
        headless.leave(b)
        assert(#general:GetChildren() == 2 and #team:GetChildren() == 1)
    "#,
        ],
        0,
    );
}

#[test]
fn chat_style_translation_setting_and_chat_groups_come_from_fixtures() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local Players = game:GetService("Players")
        local chat = game:GetService("TextChatService")
        local a, b = Players:GetPlayers()[1], Players:GetPlayers()[2]
        assert(Players.ClassicChat and not Players.BubbleChat)
        headless.chatStyle = Enum.ChatStyle.ClassicAndBubble
        assert(Players.ClassicChat and Players.BubbleChat)
        headless.chatStyle = "Bubble"
        assert(Players.BubbleChat and not Players.ClassicChat)
        assert(headless.client(a, [[return game:GetService("Players").BubbleChat]]) == true)
        Players.BubbleChat = false
        assert(not Players.BubbleChat)

        assert(chat.ChatTranslationEnabled == false)
        headless.chatTranslation[b.UserId] = false
        local read = [[return game:GetService("TextChatService").ChatTranslationEnabled]]
        assert(headless.client(a, read) == true and headless.client(b, read) == false)
        chat.ChatTranslationEnabled = true
        assert(chat.ChatTranslationEnabled)

        local groups = chat:GetChatGroupsAsync({ a, b })
        assert(#groups == 2 and groups[1][1] == "default" and groups[2][1] == "default")
        headless.chatDisabled[b.UserId] = true
        headless.chatGroups[a.UserId] = { "us-13", "all" }
        groups = chat:GetChatGroupsAsync({ a, b })
        assert(table.concat(groups[1], ",") == "all,us-13" and #groups[2] == 0)
        local left = headless.create("Player")
        assert(not pcall(chat.GetChatGroupsAsync, chat, { left }))
        assert(not pcall(chat.GetChatGroupsAsync, chat, { workspace }))
        local ok, err = pcall(headless.client, a, [[
            return game:GetService("TextChatService"):GetChatGroupsAsync({})
        ]])
        assert(not ok and err:find("server"), err)
    "#,
        ],
        0,
    );
}

#[test]
fn legacy_chat_fires_chatted_and_runs_chat_callbacks() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local chat = game:GetService("Chat")
        local a, b = game.Players.Player1, game.Players.Player2
        local part = Instance.new("Part")
        part.Parent = workspace
        headless.sync()
        headless.runClients([[
            _G.chatted = {}
            game:GetService("Chat").Chatted:Connect(function(p, text, color)
                table.insert(_G.chatted, { part = p, text = text, color = color })
            end)
        ]])
        local seen = {}
        chat.Chatted:Connect(function(p, text, color) table.insert(seen, { p, text, color }) end)
        chat:Chat(part, "Blame John!", Enum.ChatColor.Red)
        assert(#seen == 1 and seen[1][1] == part and seen[1][2] == "Blame John!" and seen[1][3] == Enum.ChatColor.Red)
        chat:Chat(part, "hi")
        assert(seen[2][3] == Enum.ChatColor.Blue, "Blue is the default color")
        task.wait()
        -- The server's call reaches every client with its own copy of the part.
        local got = headless.client(a, "return _G.chatted")
        assert(#got == 2 and got[1].part == part and got[1].text == "Blame John!" and got[1].color == Enum.ChatColor.Red)
        assert(#headless.client(b, "return _G.chatted") == 2)
        -- A client's call stays on that client.
        headless.client(a, [[game:GetService("Chat"):Chat(workspace.Part, "local", "Green")]])
        task.wait()
        assert(#seen == 2 and #headless.client(a, "return _G.chatted") == 3 and #headless.client(b, "return _G.chatted") == 2)
        assert(not pcall(chat.Chat, chat, part, "x", Enum.KeyCode.A))
        -- Callbacks belong to the side that registered them.
        chat:RegisterChatCallback(Enum.ChatCallbackType.OnServerReceivingMessage, function(m)
            m.ShouldDeliver = m.Message ~= "spam"
            return m
        end)
        local m = chat:InvokeChatCallback(Enum.ChatCallbackType.OnServerReceivingMessage, { Message = "spam" })
        assert(m.ShouldDeliver == false)
        local ok, err = pcall(chat.RegisterChatCallback, chat, Enum.ChatCallbackType.OnCreatingChatWindow, function() end)
        assert(not ok and err:find("client"), err)
        ok, err = pcall(chat.InvokeChatCallback, chat, Enum.ChatCallbackType.OnClientFormattingMessage)
        assert(not ok and err:find("No callback"), err)
        assert(headless.client(a, [[
            local chat = game:GetService("Chat")
            assert(not pcall(chat.RegisterChatCallback, chat, Enum.ChatCallbackType.OnServerReceivingMessage, print))
            assert(not pcall(chat.InvokeChatCallback, chat, Enum.ChatCallbackType.OnServerReceivingMessage, {}))
            chat:RegisterChatCallback(Enum.ChatCallbackType.OnCreatingChatWindow, function() return { WindowDraggable = true } end)
            chat:SetBubbleChatSettings({ TextSize = 20 })
            return chat:InvokeChatCallback(Enum.ChatCallbackType.OnCreatingChatWindow).WindowDraggable
                and chat:CanUserChatAsync(1) and not pcall(chat.CanUserChatAsync, chat, 2)
                and not pcall(chat.CanUsersChatAsync, chat, 1, 2)
        ]]))
        assert(headless.bubbleChatSettings[1].TextSize == 20 and not pcall(chat.SetBubbleChatSettings, chat, {}))
        -- Chat permissions follow headless.chatDisabled and yield.
        local start = os.clock()
        assert(chat:CanUserChatAsync(1) and chat:CanUsersChatAsync(1, 2) and os.clock() > start)
        headless.chatDisabled[2] = true
        assert(not chat:CanUserChatAsync(2) and not chat:CanUsersChatAsync(1, 2))
        ok, err = pcall(chat.CanUsersChatAsync, chat, 1, 99)
        assert(not ok and err:find("not in this server"), err)
    "#,
        ],
        0,
    );
}

#[test]
fn text_chat_display_callbacks_run_for_the_window_and_bubbles() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local a, b = game.Players.Player1, game.Players.Player2
        a:LoadCharacter()
        headless.sync()
        headless.runClients([[
            local chat = game:GetService("TextChatService")
            _G.window, _G.bubbles = {}, {}
            chat.OnChatWindowAdded = function(m)
                table.insert(_G.window, m.Text .. ":" .. m.Status.Name)
                local props = Instance.new("TextChatMessageProperties")
                props.PrefixText = "[x]"
                return props
            end
            chat.OnBubbleAdded = function(m, adornee)
                assert(adornee == nil and m.TextSource)
                table.insert(_G.bubbles, m.TextSource.UserId .. ":" .. m.Text)
            end
        ]])
        local function list(p, name) return table.concat(headless.client(p, "return _G." .. name), ",") end
        -- The sender's callbacks run twice, as the message is sent and once it is filtered.
        headless.chat(a, "hi")
        assert(list(a, "window") == "hi:Sending,hi:Success", list(a, "window"))
        assert(list(b, "window") == "hi:Success", list(b, "window"))
        assert(list(a, "bubbles") == "1:hi,1:hi" and list(b, "bubbles") == "1:hi", list(b, "bubbles"))
        -- No character, no bubble.
        headless.chat(b, "yo")
        assert(list(a, "window") == "hi:Sending,hi:Success,yo:Success" and list(a, "bubbles") == "1:hi,1:hi")
        -- System messages show in the window only; DisplayBubble passes its adornee.
        headless.client(a, [[
            local chat = game:GetService("TextChatService")
            chat.TextChannels.RBXSystem:DisplaySystemMessage("welcome")
            chat.OnBubbleAdded = function(m, adornee)
                local at = if adornee then adornee.Name else "nil"
                table.insert(_G.bubbles, at .. ":" .. m.Text .. ":" .. tostring(m.TextSource))
            end
            local part = Instance.new("Part")
            part.Name = "Sign"
            part.Parent = workspace
            chat:DisplayBubble(part, "hello")
        ]])
        assert(string.find(list(a, "window"), "welcome:Success", 1, true))
        assert(list(a, "bubbles") == "1:hi,1:hi,Sign:hello:nil", list(a, "bubbles"))
        -- A disabled configuration hides the window or the bubbles.
        headless.create("ChatWindowConfiguration", headless.clientGame(b):GetService("TextChatService")).Enabled = false
        headless.chat(a, "again")
        assert(list(b, "window") == "hi:Success,yo:Sending,yo:Success" and list(b, "bubbles") == "1:hi,1:again", list(b, "window"))
        headless.create("BubbleChatConfiguration", headless.clientGame(b):GetService("TextChatService")).Enabled = false
        headless.chat(a, "last")
        assert(list(b, "bubbles") == "1:hi,1:again", list(b, "bubbles"))
    "#,
        ],
        0,
    );
}

#[test]
fn chat_input_bar_focus_and_window_message_properties() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local tcs = game:GetService("TextChatService")
        local bar = headless.create("ChatInputBarConfiguration")
        bar.Parent = tcs
        local window = headless.create("ChatWindowConfiguration")
        window.TextSize, window.TextColor3 = 18, Color3.new(1, 0, 0)
        window.Parent = tcs
        local p = game.Players:GetPlayers()[1]
        task.wait()
        -- New message properties take the window's text settings.
        local props = window:DeriveNewMessageProperties()
        assert(props.ClassName == "ChatWindowMessageProperties" and props.Parent == nil)
        assert(props.TextSize == 18 and props.TextColor3 == Color3.new(1, 0, 0) and props.TextStrokeTransparency == 0.5 and props.PrefixText == "")
        assert(window:DeriveNewMessageProperties() ~= props)
        headless.client(p, [[
            local bar = game:GetService("TextChatService").ChatInputBarConfiguration
            _G.log = {}
            bar:GetPropertyChangedSignal("IsFocused"):Connect(function() table.insert(_G.log, tostring(bar.IsFocused)) end)
            game:GetService("UserInputService").InputBegan:Connect(function(io, processed)
                table.insert(_G.log, io.KeyCode.Name .. ":" .. tostring(processed))
            end)
        ]])
        local function press(key)
            headless.key(p, key, true)
            headless.key(p, key, false)
        end
        -- / focuses the bar; keys typed into it are processed; Return releases it.
        press(Enum.KeyCode.W)
        press(Enum.KeyCode.Slash)
        assert(headless.client(p, "return game:GetService('TextChatService').ChatInputBarConfiguration.IsFocused"))
        press(Enum.KeyCode.W)
        press(Enum.KeyCode.Return)
        press(Enum.KeyCode.W)
        local log = headless.client(p, "return table.concat(_G.log, ' ')")
        assert(log == "W:false true Slash:true W:true false Return:true W:false", log)
        -- KeyboardKeyCode also focuses it, and a disabled bar takes no focus.
        bar.KeyboardKeyCode = Enum.KeyCode.F
        task.wait()
        press(Enum.KeyCode.F)
        assert(headless.client(p, "return game:GetService('TextChatService').ChatInputBarConfiguration.IsFocused"))
        press(Enum.KeyCode.Escape)
        bar.Enabled = false
        task.wait()
        press(Enum.KeyCode.Slash)
        assert(not headless.client(p, "return game:GetService('TextChatService').ChatInputBarConfiguration.IsFocused"))
        assert(not bar.IsFocused, "the server's bar keeps its own state")
    "#,
        ],
        0,
    );
}

#[test]
fn text_chat_default_commands_team_and_whisper_channels() {
    run(
        &[
            "--empty",
            "--players",
            "3",
            "-e",
            r#"
        local chat = game:GetService("TextChatService")
        local Status = Enum.TextChatMessageStatus
        local channels = chat.TextChannels
        local a, b, c = game.Players.Player1, game.Players.Player2, game.Players.Player3
        -- Default commands live in TextChatCommands and sink their messages.
        local cmds = chat.TextChatCommands
        assert(#cmds:GetChildren() == 9 and cmds.RBXWhisperCommand.PrimaryAlias == "/whisper" and cmds.RBXWhisperCommand.SecondaryAlias == "/w")
        assert(cmds.RBXTeamCommand.DeliverMessage == false and cmds.RBXEmoteCommand.SecondaryAlias == "/e")
        -- Team channels follow the team colors in use.
        local function team(color)
            local t = Instance.new("Team")
            t.TeamColor, t.AutoAssignable = BrickColor.new(color), false
            t.Parent = game:GetService("Teams")
            return t
        end
        local red, blue = team("Bright red"), team("Bright blue")
        a.Team, b.Team, c.Team = red, red, blue
        task.wait()
        local redChannel = channels:FindFirstChild("RBXTeamBright red")
        assert(redChannel and #redChannel:GetChildren() == 2 and redChannel:GetChildren()[1].UserId == 1)
        assert(#channels["RBXTeamBright blue"]:GetChildren() == 1)
        headless.runClients([[
            _G.got = {}
            game:GetService("TextChatService").MessageReceived:Connect(function(m)
                table.insert(_G.got, m.TextChannel.Name .. ":" .. m.Text)
            end)
        ]])
        local function got(p) return headless.client(p, "return table.concat(_G.got, '|')") end
        -- /t moves the chat bar to the team channel.
        local triggered = {}
        cmds.RBXTeamCommand.Triggered:Connect(function(source, text) table.insert(triggered, text) end)
        assert(headless.chat(a, "/t").Status == Status.Success and triggered[1] == "/t")
        headless.chat(a, "attack")
        assert(got(b) == "RBXTeamBright red:attack" and got(c) == "")
        -- /w creates a whisper channel for the two players.
        headless.chat(a, "/w @Player3")
        local whisper = channels:FindFirstChild("RBXWhisper:1_3")
        assert(whisper and #whisper:GetChildren() == 2)
        headless.chat(a, "psst")
        assert(got(c) == "RBXWhisper:1_3:psst" and got(b) == "RBXTeamBright red:attack")
        -- /mute stops delivery to the muting client until /unmute.
        headless.chat(b, "/m Player1")
        headless.chat(a, "hello", channels.RBXGeneral)
        assert(not got(b):find("hello") and got(c):find("RBXGeneral:hello"))
        headless.chat(b, "/unmute player1")
        headless.chat(a, "again", channels.RBXGeneral)
        assert(got(b):find("RBXGeneral:again"))
        -- The chat bar target goes to ChatInputBarConfiguration when it exists.
        headless.create("ChatInputBarConfiguration").Parent = chat
        headless.sync()
        headless.chat(b, "/team")
        assert(headless.client(b, [[return game:GetService("TextChatService").ChatInputBarConfiguration.TargetTextChannel.Name]]) == "RBXTeamBright red")
        headless.chat(b, "go")
        assert(got(a):find("RBXTeamBright red:go"))
        -- Team changes move sources, and unused colors lose their channel.
        c.Team = red
        task.wait()
        assert(#redChannel:GetChildren() == 3 and #channels["RBXTeamBright blue"]:GetChildren() == 0)
        blue:Destroy()
        c.Neutral = true
        task.wait()
        assert(not channels:FindFirstChild("RBXTeamBright blue") and redChannel.Parent and #redChannel:GetChildren() == 2)
        -- A whisper channel goes when either player leaves.
        headless.leave(c)
        assert(not whisper.Parent)
        -- A delivering command triggers with its alias and the message goes on.
        local roll = Instance.new("TextChatCommand")
        roll.PrimaryAlias, roll.DeliverMessage = "/Roll", true
        roll.Parent = chat
        local rolled
        roll.Triggered:Connect(function(_, text) rolled = text end)
        headless.sync()
        assert(headless.chat(a, "/roll 20", channels.RBXGeneral).Status == Status.Success)
        assert(rolled == "/Roll" and got(b):find("RBXGeneral:/roll 20"))
            "#,
        ],
        0,
    );
}

#[test]
fn text_chat_commands_match_by_match_mode() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local chat = game:GetService("TextChatService")
        local Mode = Enum.TextChatCommandMatchMode
        local general = chat.TextChannels.RBXGeneral
        -- The instance model knows Roblox's current members and enum items.
        assert(Enum.DomainType.Experience.Value == 1 and Enum.DomainType.OAuth.Value == 3)
        assert(Instance.new("TeleportOptions").ForcePublicServer == false)
        local function command(alias, mode)
            local cmd = Instance.new("TextChatCommand")
            cmd.PrimaryAlias = alias
            if mode then
                cmd.MatchMode = mode
            end
            cmd.Parent = chat
            local seen = {}
            cmd.Triggered:Connect(function(_, text) table.insert(seen, text) end)
            return cmd, seen
        end
        local starts, startsSeen = command("/wave")
        local exact, exactSeen = command("hi", Mode.Exact)
        local word, wordSeen = command("gg", Mode.WholeWord)
        local short, shortSeen = command("x", Mode.Exact)
        assert(starts.MatchMode == Mode.StartsWith and starts.DeliverMessage == false)
        headless.sync()
        local a = game.Players.Player1
        for _, text in { "/wave", "/WAVE hi", "/waves", "say /wave", "hi", "HI", "hi there", "good gg!", "ggs", "gg wp", "egg", "x" } do
            headless.chat(a, text, general)
        end
        assert(table.concat(startsSeen, ",") == "/wave,/WAVE hi")
        assert(table.concat(exactSeen, ",") == "hi,HI")
        assert(table.concat(wordSeen, ",") == "good gg!,gg wp")
        assert(#shortSeen == 0, "Exact skips one-byte aliases")
        assert(not pcall(function() word.MatchMode = "Nope" end))
    "#,
        ],
        0,
    );
}

#[test]
fn localization_tables_translators_and_country_regions() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local ls = game:GetService("LocalizationService")
        assert(ls.RobloxLocaleId == "en-us" and game.Players.Player1.LocaleId == "en-us")
        local t = Instance.new("LocalizationTable")
        t:SetEntries({
            { Key = "Prize", Source = "${Cash:fixed} cash and {Gems:int} jewels", Values = { es = "${Cash:num} dinero y {Gems:int} joyas" } },
            { Source = "Screen", Values = { es = "Pantalla" } },
            { Source = "Screen", Context = "workspace.WindowScreen.SurfaceGui.TextLabel", Values = { es = "Mosquitero" } },
            { Key = "Place", Source = "I am from {1:translate}.", Values = { es = "Soy de {1:translate}." } },
            { Source = "Brazil", Values = { es = "Brasil", ["es-mx"] = "Brasil!" } },
            { Key = "Stamp", Source = "{1:datetime}|{1:iso8601}|{1:shorttime}|{1:shortdatetime}|{1:shortdate}|{2:HEX}|{2:hex}|{3:hex}" },
        })
        assert(#t:GetEntries() == 6 and t:GetEntries()[2].Context == "" and t:GetEntries()[5].Values["es-mx"] == "Brasil!")
        assert(not pcall(t.SetEntries, t, { { Key = "a" }, { Key = "a" } }), "keys are unique")
        t.Parent = ls
        local es = ls:GetTranslatorForLocaleAsync("es")
        assert(es.LocaleId == "es" and es:Translate(game, "Screen") == "Pantalla" and es:Translate(game, "Unknown") == "Unknown")
        local screen = Instance.new("Model")
        screen.Name = "WindowScreen"
        local gui = Instance.new("SurfaceGui")
        gui.Parent = screen
        local label = Instance.new("TextLabel")
        label.Parent = gui
        screen.Parent = workspace
        assert(es:Translate(label, "Screen") == "Mosquitero")
        -- The closest context from the right wins over one sharing fewer names.
        t:SetEntryValue("", "Screen", "PlayerGui.ScreenGui.TextButton", "es", "Pantalla2")
        local otherLabel = Instance.new("TextLabel")
        otherLabel.Parent = Instance.new("ScreenGui")
        assert(es:Translate(otherLabel, "Screen") == "Mosquitero")
        assert(es:FormatByKey("Prize", { Cash = 2500.5, Gems = 99.8 }) == "$2,500.50 dinero y 100 joyas")
        assert(ls:GetTranslatorForLocaleAsync("fr"):FormatByKey("Prize", { Cash = -75.202844, Gems = 3 }) == "$-75.20 cash and 3 jewels")
        assert(es:FormatByKey("Place", { "Brazil" }) == "Soy de Brasil.")
        assert(ls:GetTranslatorForLocaleAsync("es-MX"):Translate(game, "Brazil") == "Brasil!")
        assert(ls:GetTranslatorForLocaleAsync("es-es"):Translate(game, "Brazil") == "Brasil", "falls back to the language")
        local stamp = es:FormatByKey("Stamp", { 1507642690, 1023, -1 })
        assert(stamp == "2017-10-10 13:38:10|2017-10-10T13:38:10Z|1:38 PM|10/10/2017 1:38 PM|10/10/2017|3FF|3ff|ffffffffffffffff", stamp)
        assert(not pcall(es.FormatByKey, es, "Missing") and not pcall(es.FormatByKey, es, "Prize", { Cash = 1 }))
        assert(not pcall(ls.GetTranslatorForLocaleAsync, ls, "not a locale"))
        -- Editing entries by key, or by source and context.
        t:SetEntryValue("Prize", "", "", "ES", "")
        assert(es:FormatByKey("Prize", { Cash = 1, Gems = 2 }) == "$1.00 cash and 2 jewels")
        t:SetEntryKey("", "Brazil", "", "Country")
        assert(not pcall(t.SetEntryKey, t, "Country", "", "", "Prize"))
        t:SetEntrySource("Country", "", "", "Brasil")
        t:SetEntryExample("Country", "", "", "a place")
        t:SetEntryContext("Country", "", "", "Workspace")
        local e = t:GetEntries()[5]
        assert(e.Key == "Country" and e.Source == "Brasil" and e.Example == "a place" and e.Context == "Workspace")
        t:RemoveTargetLocale("es")
        assert(es:Translate(game, "Screen") == "Screen")
        t:RemoveEntry("", "Screen", "")
        t:RemoveEntryValue("Country", "", "", "es-mx")
        assert(#t:GetEntries() == 6 and next(t:GetEntries()[4].Values) == nil)
        assert(#t:Clone():GetEntries() == 6, "entries are kept in Contents")
        -- A table's translator searches it, then its ancestor tables.
        local inner = Instance.new("LocalizationTable")
        inner.Parent = t
        inner:SetEntries({ { Source = "Hi", Values = { de = "Hallo" } } })
        t:SetEntryValue("", "Bye", "", "de", "Tschüss")
        local de = inner:GetTranslator("de")
        assert(de:Translate(game, "Hi") == "Hallo" and de:Translate(game, "Bye") == "Tschüss")
        assert(t:GetTranslator("de"):Translate(game, "Hi") == "Hi")
        -- The cloud table fixture, and a player's translator following the locale.
        headless.translations = { { Source = "Play", Values = { pt = "Jogar" } } }
        local p = game.Players.Player1
        local mine = ls:GetTranslatorForPlayerAsync(p)
        assert(mine.LocaleId == "en-us" and mine:Translate(game, "Play") == "Play")
        local changed = 0
        mine:GetPropertyChangedSignal("LocaleId"):Connect(function() changed += 1 end)
        p.LocaleId = "pt-br"
        task.wait()
        assert(mine.LocaleId == "pt-br" and mine:Translate(game, "Play") == "Jogar" and changed == 1)
        assert(headless.client(p, [[
            local p = game.Players.LocalPlayer
            p.LocaleId = "pt-br"
            return game:GetService("LocalizationService"):GetTranslatorForPlayerAsync(p):Translate(game, "Play")
        ]]) == "Jogar")
        headless.countryRegions[2] = "CA"
        local start = os.clock()
        assert(ls:GetCountryRegionForPlayerAsync(p) == "US" and os.clock() > start)
        assert(ls:GetCountryRegionForPlayerAsync(game.Players.Player2) == "CA")
        assert(not pcall(ls.GetCountryRegionForPlayerAsync, ls, workspace))
    "#,
        ],
        0,
    );
}

#[test]
fn badges_are_awarded_from_fixtures_on_the_server() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local badges = game:GetService("BadgeService")
        headless.badges = { [100] = { Name = "Welcome", AwardCount = 7 }, [200] = { Name = "Retired", IsEnabled = false } }
        headless.ownedBadges[2] = { [100] = true }
        local info = badges:GetBadgeInfoAsync(100)
        assert(info.Name == "Welcome" and info.IsEnabled and info.AwardCount == 7 and info.Description == "")
        assert(not badges:GetBadgeInfoAsync(200).IsEnabled)
        local ok, err = pcall(badges.GetBadgeInfoAsync, badges, 5)
        assert(not ok and err:find("Missing badge fixture 5") and headless.status().limits.missingBadge == 1, err)
        local start = os.clock()
        assert(badges:AwardBadgeAsync(1, 100) and os.clock() > start, "awards yield")
        -- Already owned, disabled, or not on this server: nothing is awarded.
        assert(not badges:AwardBadgeAsync(1, 100) and not badges:AwardBadgeAsync(2, 100))
        assert(not badges:AwardBadgeAsync(1, 200) and not badges:AwardBadgeAsync(3, 100))
        assert(badges:GetBadgeInfoAsync(100).AwardCount == 8)
        assert(badges:UserHasBadgeAsync(1, 100) and badges:UserHasBadgeAsync(2, 100) and not badges:UserHasBadgeAsync(1, 200))
        local owned = badges:GetUserBadgesAsync(1, { 200, 100 })
        assert(#owned == 1 and owned[1].BadgeId == 100 and owned[1].AwardedDate.UnixTimestamp <= os.time())
        assert(not pcall(badges.GetUserBadgesAsync, badges, 1, table.create(101, 100)))
        local awards = headless.badgeAwards
        assert(#awards == 5 and awards[1].userId == 1 and awards[1].badgeId == 100 and awards[1].awarded and not awards[2].awarded)
        -- A client checks only its own badges and cannot award any.
        local p = game.Players.Player1
        assert(headless.client(p, "return game:GetService('BadgeService'):UserHasBadgeAsync(1, 100)"))
        assert(not pcall(headless.client, p, "return game:GetService('BadgeService'):UserHasBadgeAsync(2, 100)"))
        ok, err = pcall(headless.client, p, "return game:GetService('BadgeService'):AwardBadgeAsync(1, 200)")
        assert(not ok and err:find("server script") and #headless.badgeAwards == 5, err)
    "#,
        ],
        0,
    );
}

#[test]
fn receipt_handlers_route_product_and_transfer_receipts() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local market = game:GetService("MarketplaceService")
        local Players = game:GetService("Players")
        local RT, RD = Enum.ReceiptType, Enum.ReceiptDecision
        local a, b = Players.Player1, Players.Player2
        headless.products = { [10] = { PriceInRobux = 25 }, [11] = { PriceInRobux = 5 }, [12] = { PriceInRobux = 1 } }
        headless.purchase = true
        local coins, gems, legacy = {}, {}, {}
        market.ProcessReceipt = function(info)
        	table.insert(legacy, info.ProductId)
        	assert(info.ReceiptType == nil, "ProcessReceipt gets the legacy dictionary")
        	return Enum.ProductPurchaseDecision.PurchaseGranted
        end
        -- A filtered handler takes its products, the catch-all the rest, ProcessReceipt what is left.
        local filtered = market:BindReceiptHandler(RT.DeveloperProduct, function(info)
        	assert(info.ReceiptType == RT.DeveloperProduct and info.CurrencySpent == 25 and info.PlayerId == 1)
        	table.insert(coins, info.PurchaseId)
        	return RD.Processed
        end, { 10 })
        assert(typeof(filtered.Disconnect) == "function" and filtered.Connected)
        local ok, err = pcall(market.BindReceiptHandler, market, RT.DeveloperProduct, print, { 10 })
        assert(not ok and err:find("already bound"), err)
        assert(not pcall(market.BindReceiptHandler, market, RT.RobuxTransferSender, print, { 1 }))
        assert(not pcall(market.BindReceiptHandler, market, "DeveloperProduct", print))
        market:PromptProductPurchase(a, 10)
        task.wait()
        assert(#coins == 1 and #legacy == 0)
        market:PromptProductPurchase(a, 11)
        task.wait()
        assert(legacy[1] == 11, "no catch-all yet, so ProcessReceipt")
        local tries = 0
        local catchAll = market:BindReceiptHandler(RT.DeveloperProduct, function(info)
        	tries += 1
        	table.insert(gems, info.ProductId)
        	return if tries == 1 then RD.NotProcessedYet else RD.Processed
        end)
        assert(not pcall(market.BindReceiptHandler, market, RT.DeveloperProduct, print))
        market:PromptProductPurchase(a, 12)
        task.wait()
        assert(#gems == 1 and #legacy == 1)
        -- NotProcessedYet leaves the receipt unresolved; it comes back on the next purchase.
        market:PromptProductPurchase(a, 10)
        task.wait()
        assert(#gems == 2 and gems[2] == 12 and #coins == 2)
        filtered:Disconnect()
        assert(not filtered.Connected)
        market:PromptProductPurchase(a, 10)
        task.wait()
        assert(gems[3] == 10, "a disconnected handler gives way to the catch-all")
        catchAll:Disconnect()
        -- Robux transfers settle by fixture and send receipts to both sides.
        local sent, received = {}, {}
        market:BindReceiptHandler(RT.RobuxTransferSender, function(info)
        	table.insert(sent, info)
        	return RD.Processed
        end)
        local id = market:PromptRobuxTransferAsync(a, 2, 50)
        assert(type(id) == "string" and #sent == 0, "declined without a fixture")
        assert(headless.robuxTransfers[1].settled == false and headless.robuxTransfers[1].receiverUserId == 2)
        headless.robuxTransfer = true
        id = market:PromptRobuxTransferAsync(a, b.User, 30)
        task.wait()
        assert(#sent == 1 and sent[1].TransferRequestId == id and sent[1].CurrencySpent == 30 and sent[1].PlayerId == 1)
        -- The receiver's receipt waits until a receiver handler is bound and the user returns.
        market:BindReceiptHandler(RT.RobuxTransferReceiver, function(info)
        	table.insert(received, info)
        	return RD.Processed
        end)
        headless.leave(b)
        headless.join(2)
        task.wait()
        assert(#received == 1 and received[1].TransferRequestId == id and received[1].ReceiptType == RT.RobuxTransferReceiver)
        headless.robuxTransfer = function(sender, receiver, amount) return amount < 100 end
        market:PromptRobuxTransferAsync(a, 99, 500)
        assert(headless.robuxTransfers[3].settled == false)
        assert(not pcall(market.PromptRobuxTransferAsync, market, a, 2, 0))
        assert(not pcall(market.PromptRobuxTransferAsync, market, a, -2, 5))
        assert(not pcall(market.PromptRobuxTransferAsync, market, workspace, 2, 5))
        assert(not headless.client(a, [[return pcall(function()
        	game:GetService("MarketplaceService"):PromptRobuxTransferAsync(game.Players.LocalPlayer, 2, 5)
        end)]]))
    "#,
        ],
        0,
    );
}

#[test]
fn rewarded_ads_and_ad_integrations_follow_fixtures() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        -- Tests outside Play give players no PlayerGui.
        headless.create("PlayerGui").Parent = p
        local ads = game:GetService("AdService")
        local receipts = {}
        game:GetService("MarketplaceService").ProcessReceipt = function(info)
            table.insert(receipts, info)
            return Enum.ProductPurchaseDecision.PurchaseGranted
        end
        local reward = ads:CreateAdRewardFromDevProductId(77)
        assert(typeof(reward) == "AdReward" and reward == ads:CreateAdRewardFromDevProductId(77))
        assert(not pcall(ads.CreateAdRewardFromDevProductId, ads, "x"))
        -- Availability is checked on the client; without an ad ready, nothing plays.
        assert(not pcall(ads.GetAdAvailabilityNowAsync, ads, Enum.AdFormat.RewardedVideo))
        local check = [[
            local r = game:GetService("AdService"):GetAdAvailabilityNowAsync(Enum.AdFormat.RewardedVideo)
            return r.AdAvailabilityResult
        ]]
        assert(headless.client(p, check) == Enum.AdAvailabilityResult.NoFill)
        assert(ads:ShowRewardedVideoAdAsync(p, reward) == Enum.ShowAdResult.AdNotReady)
        -- An available ad plays once, then grants the product with the AdReward channel.
        headless.adAvailability = "IsAvailable"
        assert(headless.client(p, check) == Enum.AdAvailabilityResult.IsAvailable)
        local started = os.clock()
        local second
        task.delay(1, function()
            second = ads:ShowRewardedVideoAdAsync(p, reward)
        end)
        assert(ads:ShowRewardedVideoAdAsync(p, reward, 123) == Enum.ShowAdResult.ShowCompleted)
        assert(os.clock() - started >= 30 and second == Enum.ShowAdResult.AdAlreadyShowing)
        task.wait()
        assert(#receipts == 1 and receipts[1].ProductId == 77 and receipts[1].CurrencySpent == 0)
        assert(receipts[1].ProductPurchaseChannel == Enum.ProductPurchaseChannel.AdReward)
        assert(ads:ShowRewardedVideoAdAsync(p, reward) == Enum.ShowAdResult.AdNotReady, "one play per availability")
        headless.adResults = { [p.UserId] = "ShowInterrupted" }
        headless.adLength = 1
        headless.client(p, check)
        assert(ads:ShowRewardedVideoAdAsync(p, reward) == Enum.ShowAdResult.ShowInterrupted)
        task.wait()
        assert(#receipts == 1 and #headless.adsShown == 5 and headless.adsShown[2].placementId == 123)
        -- Ad integrations need an eligible campaign before their placements register.
        headless.adCampaigns = { summer = { p.UserId } }
        headless.adPlacements = { billboard = "summer", banner = "winter" }
        assert(ads:GetCampaignEligibilityAsync("summer", p).IsEligible)
        assert(not pcall(ads.GetCampaignEligibilityAsync, ads, "summer"))
        local r = headless.client(p, [[
            local ads = game:GetService("AdService")
            local gui = Instance.new("ScreenGui", game.Players.LocalPlayer.PlayerGui)
            local button = Instance.new("TextButton", gui)
            local part = Instance.new("Part", workspace)
            local early = pcall(ads.RegisterDisclosureButton, ads, button, "billboard")
            local eligible = ads:GetCampaignEligibilityAsync("summer").IsEligible
            ads:RegisterDisclosureButton(button, "billboard")
            ads:RegisterImpressionSource(part, "billboard")
            ads:RegisterImpressionSource(part, "billboard")
            local ball = Instance.new("Part", workspace)
            ball.Shape = Enum.PartType.Ball
            ads:RegisterAdOpportunityAsync(button, 99)
            local loose = Instance.new("TextButton")
            return { early, eligible, pcall(ads.RegisterDisclosureButton, ads, button, "banner"),
                pcall(ads.RegisterImpressionSource, ads, ball, "billboard"),
                pcall(ads.RegisterAdOpportunityAsync, ads, loose) }
        ]])
        assert(r[1] == false and r[2] == true and r[3] == false and r[4] == false and r[5] == false)
        assert(#headless.adDisclosures == 1 and #headless.adImpressionSources == 1 and #headless.adOpportunities == 1)
        assert(headless.adOpportunities[1].placementId == 99)
        headless.client(p, [[
            local ads = game:GetService("AdService")
            ads:UnregisterAdOpportunity(game.Players.LocalPlayer.PlayerGui.ScreenGui.TextButton)
        ]])
        assert(#headless.adOpportunities == 0)
    "#,
        ],
        0,
    );
}
#[test]
fn purchase_prompts_follow_the_test_outcome_and_process_receipts() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local market = game:GetService("MarketplaceService")
        local a = game.Players.Player1
        headless.products = { [7] = { Name = "Coins", PriceInRobux = 25 }, [3] = { Name = "Gems" } }
        local log = {}
        market.PromptProductPurchaseFinished:Connect(function(userId, id, bought)
            table.insert(log, "product " .. userId .. " " .. id .. " " .. tostring(bought))
        end)
        market.PromptGamePassPurchaseFinished:Connect(function(player, id, bought)
            table.insert(log, "pass " .. player.Name .. " " .. id .. " " .. tostring(bought))
        end)
        market.PromptPurchaseFinished:Connect(function(player, id, bought)
            table.insert(log, "asset " .. player.Name .. " " .. id .. " " .. tostring(bought))
        end)
        -- With no outcome set, the player closes the prompt.
        market:PromptProductPurchase(a, 7)
        assert(#log == 0, "prompts answer later")
        task.wait()
        assert(log[1] == "product 1 7 false" and #headless.receipts == 0)

        headless.purchase = true
        local calls = 0
        market.ProcessReceipt = function(receipt)
            calls += 1
            assert(receipt.PlayerId == 1 and receipt.CurrencyType == Enum.CurrencyType.Robux)
            return if calls == 1 then Enum.ProductPurchaseDecision.NotProcessedYet else Enum.ProductPurchaseDecision.PurchaseGranted
        end
        market:PromptProductPurchase(a, 7)
        task.wait()
        local first = headless.receipts[1]
        assert(first.decision == Enum.ProductPurchaseDecision.NotProcessedYet and first.receipt.CurrencySpent == 25)
        -- An unresolved receipt is offered again with the next purchase.
        market:PromptProductPurchase(a, 3)
        task.wait()
        assert(calls == 3 and headless.receipts[2].receipt.PurchaseId == first.receipt.PurchaseId)
        assert(headless.receipts[3].receipt.ProductId == 3 and headless.receipts[3].decision == Enum.ProductPurchaseDecision.PurchaseGranted)

        market:PromptGamePassPurchase(a, 55)
        market:PromptPurchase(a, 99)
        task.wait()
        assert(market:UserOwnsGamePassAsync(1, 55) and not market:UserOwnsGamePassAsync(2, 55))
        assert(market:PlayerOwnsAssetAsync(a, 99) and headless.ownedAssets[1][99])
        market:PromptGamePassPurchase(a, 55) -- already owned
        headless.purchase = function(player, kind, id) return kind == "GamePass" and id == 66 end
        market:PromptPurchase(a, 98)
        task.wait()
        local expected = "product 1 7 false|product 1 7 true|product 1 3 true|pass Player1 55 true|asset Player1 99 true|pass Player1 55 false|asset Player1 98 false"
        assert(table.concat(log, "|") == expected, table.concat(log, "|"))
        assert(#headless.purchasePrompts == 7 and headless.purchasePrompts[4].kind == "GamePass")

        local pages = market:GetDeveloperProductsAsync()
        local page = pages:GetCurrentPage()
        assert(pages.IsFinished and #page == 2 and page[1].ProductId == 3 and page[2].Name == "Coins")

        -- A client prompt reaches the server and finishes on both sides.
        assert(headless.client(a, [[
            local market = game:GetService("MarketplaceService")
            market.PromptGamePassPurchaseFinished:Connect(function(player, id, bought)
                _G.done = player == game.Players.LocalPlayer and id == 66 and bought
            end)
            market:PromptGamePassPurchase(game.Players.LocalPlayer, 66)
            task.wait()
            return _G.done and market:UserOwnsGamePassAsync(1, 66)
        ]]))
        assert(log[#log] == "pass Player1 66 true")
    "#,
        ],
        0,
    );
}
#[test]
fn prompt_results_reach_only_the_prompted_players_client() {
    run(
        &[
            "--empty",
            "--clients",
            "3",
            "-e",
            r#"
        local players = game.Players:GetPlayers()
        headless.products = { [1] = { PriceInRobux = 5 } }
        headless.purchase = true
        for _, p in players do
            headless.client(p, [[
                _G.hits = {}
                local market = game:GetService("MarketplaceService")
                market.PromptProductPurchaseFinished:Connect(function(userId) table.insert(_G.hits, "product " .. userId) end)
                market.PromptPremiumPurchaseFinished:Connect(function() table.insert(_G.hits, "premium") end)
                game:GetService("SocialService").GameInvitePromptClosed:Connect(function(who) table.insert(_G.hits, "invite " .. who.UserId) end)
            ]])
        end
        local buyer = players[2]
        game:GetService("MarketplaceService"):PromptProductPurchase(buyer, 1)
        game:GetService("MarketplaceService"):PromptPremiumPurchase(buyer)
        game:GetService("SocialService"):PromptGameInvite(buyer)
        task.wait(0.1)
        for _, p in players do
            local hits = headless.client(p, "return table.concat(_G.hits, ',')")
            if p == buyer then
                assert(hits:find("product " .. buyer.UserId) and hits:find("premium") and hits:find("invite " .. buyer.UserId), hits)
            else
                assert(hits == "", p.UserId .. ": " .. hits)
            end
        end
        "#,
        ],
        0,
    );
}

#[test]
fn product_ranking_bulk_premium_and_vip_prompts() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local market, Players = game:GetService("MarketplaceService"), game:GetService("Players")
        local p = Players:GetPlayers()[1]
        headless.products = { [1] = { Name = "Sword", PriceInRobux = 10 }, [2] = { Name = "VIP", PriceInRobux = 99 }, [500] = { PriceInRobux = 25 } }
        local items = { { InfoType = Enum.InfoType.Product, Id = 1 }, { InfoType = Enum.InfoType.GamePass, Id = 2 }, { InfoType = Enum.InfoType.Product, Id = 3 } }
        local ranked = market:RankProductsAsync(items)
        assert(#ranked == 2 and ranked[1].ProductIdentifier.Id == 1 and ranked[2].ProductInfo.Name == "VIP")
        headless.rankProducts = function(player, list)
            assert(player == nil)
            return { list[2], list[1] }
        end
        assert(market:RankProductsAsync(items)[1].ProductIdentifier.Id == 2)
        assert(not pcall(market.RankProductsAsync, market, { { InfoType = Enum.InfoType.Asset, Id = 1 } }))
        for _ = 1, 8 do
            market:RankProductsAsync({})
        end
        local ok, err = pcall(market.RankProductsAsync, market, {})
        assert(not ok and err:find("throttled"), err)
        task.wait(60)
        market:RankProductsAsync({})
        assert(#market:RecommendTopProductsAsync({ Enum.InfoType.GamePass, Enum.InfoType.Product }) == 0)
        headless.recommendedProducts = { { InfoType = Enum.InfoType.GamePass, Id = 2 }, { InfoType = Enum.InfoType.Product, Id = 1 } }
        local top = market:RecommendTopProductsAsync({ Enum.InfoType.Product })
        assert(#top == 1 and top[1].ProductIdentifier.Id == 1)
        -- Bulk purchases of avatar items.
        local finished = {}
        market.PromptBulkPurchaseFinished:Connect(function(player, status, results)
            table.insert(finished, { player = player, status = status, results = results })
        end)
        headless.ownedAssets[p.UserId] = { [501] = true }
        local line = {
            { Type = Enum.MarketplaceProductType.AvatarAsset, Id = "500" },
            { Type = Enum.MarketplaceProductType.AvatarAsset, Id = "501" },
            { Type = Enum.MarketplaceProductType.AvatarBundle, Id = "182", PurchaseOptions = { { Type = Enum.PurchaseOption.Permanent } } },
        }
        market:PromptBulkPurchase(p, line, {})
        task.wait()
        assert(finished[1].status == Enum.MarketplaceBulkPurchasePromptStatus.Aborted and #finished[1].results.Items == 0)
        headless.purchase = true
        market:PromptBulkPurchase(p, line, {})
        task.wait()
        local result = finished[2].results
        assert(finished[2].player == p and finished[2].status == Enum.MarketplaceBulkPurchasePromptStatus.Completed and result.RobuxSpent == 25)
        assert(result.Items[1].status == Enum.MarketplaceItemPurchaseStatus.Success and result.Items[2].status == Enum.MarketplaceItemPurchaseStatus.AlreadyOwned
            and result.Items[3].type == Enum.MarketplaceProductType.AvatarBundle and result.Items[3].id == "182")
        assert(market:PlayerOwnsAssetAsync(p, 500) and market:PlayerOwnsBundleAsync(p, 182))
        assert(not pcall(market.PromptBulkPurchase, market, p, { { Type = Enum.MarketplaceProductType.AvatarAsset, Id = "1", PurchaseOptions = { { Type = Enum.PurchaseOption.TimedOption, Value = 3 } } } }, {}))
        assert(headless.purchasePrompts[1].kind == "Bulk" and headless.purchasePrompts[1].id[1].Id == "500")
        -- Premium.
        assert(p.MembershipType == Enum.MembershipType.None)
        local changed = 0
        Players.PlayerMembershipChanged:Connect(function(player) assert(player == p) changed += 1 end)
        headless.client(p, [[
            _G.premiumClosed = 0
            game:GetService("MarketplaceService").PromptPremiumPurchaseFinished:Connect(function() _G.premiumClosed += 1 end)
        ]])
        market:PromptPremiumPurchase(p)
        task.wait()
        assert(p.MembershipType == Enum.MembershipType.Premium and changed == 1)
        assert(headless.client(p, "return _G.premiumClosed") == 1)
        -- VIP server prompts and the shop are recorded; a client prompts only its own player.
        market:PromptVIPServerPurchase(p)
        market:PromptVIPServerPurchase(p)
        local vip = 0
        for _, item in headless.purchasePrompts do
            if item.kind == "VIPServer" then vip += 1 end
        end
        assert(vip == 1)
        market:OpenShop(p)
        assert(headless.client(p, [[
            local market = game:GetService("MarketplaceService")
            market:OpenShop(game.Players.LocalPlayer)
            return not pcall(market.PromptBulkPurchase, market, game.Players.LocalPlayer, {}, {})
        ]]))
        assert(#headless.openedShops == 2 and headless.openedShops[2].player == p)
        -- The Roblox subscription.
        local details = market:GetRobloxSubscriptionDetailsAsync(p)
        assert(details.IsSubscribed == false and details.IsOriginExperience == false and details.StartTime == nil)
        local since = DateTime.fromUnixTimestamp(1700000000)
        headless.robloxSubscriptions = { [p.UserId] = { IsSubscribed = true, IsOriginExperience = true, StartTime = since } }
        details = market:GetRobloxSubscriptionDetailsAsync(p)
        assert(details.IsSubscribed and details.StartTime == since)
        headless.robloxSubscriptions[p.UserId].IsOriginExperience = false
        assert(market:GetRobloxSubscriptionDetailsAsync(p).StartTime == nil)
    "#,
        ],
        0,
    );
}

#[test]
fn roblox_subscription_and_cancel_prompts_follow_the_test_outcome() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local market = game:GetService("MarketplaceService")
        local players = game:GetService("Players")
        local a, b = players.Player1, players.Player2
        assert(a.HasRobloxSubscription == false)
        assert(not pcall(function() a.HasRobloxSubscription = true end))
        local finished, changed = {}, 0
        market.PromptRobloxSubscriptionPurchaseFinished:Connect(function(p, tried) table.insert(finished, `{p.Name}:{tried}`) end)
        a:GetPropertyChangedSignal("HasRobloxSubscription"):Connect(function() changed += 1 end)
        headless.client(a, [[
            local market = game:GetService("MarketplaceService")
            market.PromptRobloxSubscriptionPurchaseFinished:Connect(function(p, tried)
                _G.seen = p == game.Players.LocalPlayer and tried
            end)
            game.Players.LocalPlayer:GetPropertyChangedSignal("HasRobloxSubscription"):Connect(function() _G.changed = true end)
        ]])
        market:PromptRobloxSubscriptionPurchase(b)
        task.wait()
        assert(finished[1] == "Player2:false" and not b.HasRobloxSubscription, "declined by default")
        headless.purchase = function(player, kind) return kind == "RobloxSubscription" and player == a end
        market:PromptRobloxSubscriptionPurchase(a)
        task.wait()
        assert(finished[2] == "Player1:true" and a.HasRobloxSubscription and changed == 1)
        local prompt = headless.purchasePrompts[#headless.purchasePrompts]
        assert(prompt.kind == "RobloxSubscription" and prompt.player == a)
        local details = market:GetRobloxSubscriptionDetailsAsync(a)
        assert(details.IsSubscribed and details.IsOriginExperience and details.StartTime)
        assert(headless.client(a, "return _G.seen == true and _G.changed == true and game.Players.LocalPlayer.HasRobloxSubscription"))
        market:PromptRobloxSubscriptionPurchase(a)
        task.wait()
        assert(finished[3] == "Player1:false" and changed == 1, "already subscribed")
        headless.robloxSubscriptions[b.UserId] = { IsSubscribed = true }
        assert(b.HasRobloxSubscription)
        -- Cancelling a renewing subscription lets it run out.
        headless.subscriptions = { ["EXP-1"] = { Name = "VIP" } }
        headless.purchase = true
        market:PromptSubscriptionPurchase(a, "EXP-1")
        task.wait()
        local status = {}
        players.UserSubscriptionStatusChanged:Connect(function(p, id) table.insert(status, `{p.Name}:{id}`) end)
        local renew = headless.userSubscriptions[a.UserId]["EXP-1"].NextRenewTime
        headless.purchase = false
        market:PromptCancelSubscription(a, "EXP-1")
        task.wait()
        assert(#status == 0 and market:GetUserSubscriptionStatusAsync(a, "EXP-1").IsRenewing, "kept")
        headless.purchase = true
        market:PromptCancelSubscription(a, "EXP-1")
        task.wait()
        assert(status[1] == "Player1:EXP-1" and headless.purchasePrompts[#headless.purchasePrompts].kind == "CancelSubscription")
        local after = market:GetUserSubscriptionStatusAsync(a, "EXP-1")
        assert(after.IsSubscribed and not after.IsRenewing)
        local d = market:GetUserSubscriptionDetailsAsync(a, "EXP-1")
        assert(d.SubscriptionState == Enum.SubscriptionState.SubscribedWillNotRenew and d.ExpireTime == renew and d.NextRenewTime == nil)
        market:PromptCancelSubscription(b, "EXP-1")
        task.wait()
        assert(#status == 1, "nothing to cancel")
        assert(not pcall(market.PromptCancelSubscription, market, a, 5))
        assert(not pcall(market.PromptRobloxSubscriptionPurchase, market, workspace))
    "#,
        ],
        0,
    );
}

#[test]
fn subscriptions_bundles_and_price_levels_come_from_fixtures() {
    run(
        &[
            "--empty",
            "--players",
            "0",
            "-e",
            r#"
        local market = game:GetService("MarketplaceService")
        local players = game:GetService("Players")
        local p = headless.join(1, "Ann")
        headless.subscriptions = { ["EXP-1"] = { Name = "VIP", PriceTier = 499, IsForSale = true, SubscriptionPeriod = Enum.SubscriptionPeriod.Month } }
        -- Product info is client-only.
        assert(not pcall(market.GetSubscriptionProductInfoAsync, market, "EXP-1"))
        assert(headless.client(p, [[
            local info = game:GetService("MarketplaceService"):GetSubscriptionProductInfoAsync("EXP-1")
            return info.Name == "VIP" and info.PriceTier == 499
                and not pcall(game:GetService("MarketplaceService").GetSubscriptionProductInfoAsync, game:GetService("MarketplaceService"), "EXP-9")
        ]]))
        local status = market:GetUserSubscriptionStatusAsync(p, "EXP-1")
        assert(status.IsSubscribed == false and status.IsRenewing == false)
        assert(market:GetUserSubscriptionDetailsAsync(p, "EXP-1").SubscriptionState == Enum.SubscriptionState.NeverSubscribed)
        assert(#market:GetUserSubscriptionPaymentHistoryAsync(p, "EXP-1") == 0)
        assert(headless.client(p, [[
            local m = game:GetService("MarketplaceService")
            return not pcall(m.GetUserSubscriptionDetailsAsync, m, game.Players.LocalPlayer, "EXP-1")
                and not pcall(m.GetUserSubscriptionPaymentHistoryAsync, m, game.Players.LocalPlayer, "EXP-1")
        ]]))
        -- A declined prompt changes nothing; a purchase subscribes for a month.
        local log = {}
        market.PromptSubscriptionPurchaseFinished:Connect(function(user, id, tried) table.insert(log, `finished {user.Name} {id} {tried}`) end)
        players.UserSubscriptionStatusChanged:Connect(function(user, id) table.insert(log, `changed {user.Name} {id}`) end)
        market:PromptSubscriptionPurchase(p, "EXP-1")
        task.wait()
        headless.purchase = true
        headless.client(p, [[game:GetService("MarketplaceService"):PromptSubscriptionPurchase(game.Players.LocalPlayer, "EXP-1")]])
        task.wait()
        task.wait()
        assert(table.concat(log, ", ") == "finished Ann EXP-1 false, finished Ann EXP-1 true, changed Ann EXP-1", table.concat(log, ", "))
        assert(headless.purchasePrompts[2].kind == "Subscription" and headless.purchasePrompts[2].id == "EXP-1")
        status = market:GetUserSubscriptionStatusAsync(p, "EXP-1")
        assert(status.IsSubscribed and status.IsRenewing)
        local details = market:GetUserSubscriptionDetailsAsync(p, "EXP-1")
        local now = DateTime.now():ToUniversalTime()
        local renew = details.NextRenewTime:ToUniversalTime()
        assert(details.SubscriptionState == Enum.SubscriptionState.SubscribedWillRenew and renew.Month == now.Month % 12 + 1 and details.ExpireTime == nil)
        local history = market:GetUserSubscriptionPaymentHistoryAsync(p, "EXP-1")
        assert(#history == 1 and history[1].PaymentStatus == Enum.SubscriptionPaymentStatus.Paid and history[1].CycleEndTime == details.NextRenewTime)
        -- Prompting again while subscribed buys nothing.
        market:PromptSubscriptionPurchase(p, "EXP-1")
        task.wait()
        assert(log[4] == "finished Ann EXP-1 false" and #log == 4)
        -- Fixture states.
        headless.userSubscriptions[1]["EXP-2"] = { SubscriptionState = Enum.SubscriptionState.SubscribedWillNotRenew }
        status = market:GetUserSubscriptionStatusAsync(p, "EXP-2")
        assert(status.IsSubscribed and not status.IsRenewing)
        -- Bundles.
        assert(not market:PlayerOwnsBundleAsync(p, 42))
        local bought
        market.PromptBundlePurchaseFinished:Connect(function(user, id, ok) bought = { user, id, ok } end)
        market:PromptBundlePurchase(p, 42)
        task.wait()
        assert(bought[1] == p and bought[2] == 42 and bought[3] == true and market:PlayerOwnsBundleAsync(p, 42))
        market:PromptBundlePurchase(p, 42)
        task.wait()
        assert(bought[3] == false)
        -- Price levels.
        headless.priceLevels = { [2] = 250 }
        local levels = market:GetUsersPriceLevelsAsync({ 1, 2 })
        assert(levels[1].UserId == 1 and levels[1].PriceLevel == 100 and levels[2].UserId == 2 and levels[2].PriceLevel == 250)
        assert(not pcall(market.GetUsersPriceLevelsAsync, market, 1))
    "#,
        ],
        0,
    );
}

#[test]
fn free_assets_mesh_parts_asset_loads_and_audio_search_use_fixtures() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local InsertService, AssetService = game:GetService("InsertService"), game:GetService("AssetService")
        headless.freeModels = {}
        for i = 1, 30 do
            table.insert(headless.freeModels, { Name = "Tree " .. i, AssetId = i, AssetVersionId = 100 + i, CreatorName = "Roblox" })
        end
        table.insert(headless.freeModels, { Name = "Rock", AssetId = 99 })
        local first = InsertService:GetFreeModelsAsync("TREE", 0)
        assert(#first == 1 and first[1].CurrentStartIndex == 1 and first[1].TotalCount == 21 and #first[1].Results == 21)
        local second = InsertService:GetFreeModelsAsync("tree", 1)[1]
        assert(second.CurrentStartIndex == 22 and #second.Results == 9 and second.Results[1].AssetVersionId == 122)
        assert(#InsertService:GetFreeModelsAsync("", 0)[1].Results == 21 and #InsertService:GetFreeDecalsAsync("", 0)[1].Results == 0)
        assert(not pcall(InsertService.GetFreeModelsAsync, InsertService, 5, 0))

        headless.meshes = { [42] = { MeshSize = Vector3.new(2, 3, 4) } }
        local mesh = InsertService:CreateMeshPartAsync("rbxassetid://42", Enum.CollisionFidelity.Box, Enum.RenderFidelity.Precise)
        assert(mesh.MeshId == "rbxassetid://42" and mesh.MeshSize == Vector3.new(2, 3, 4) and mesh.Size == mesh.MeshSize)
        assert(mesh.CollisionFidelity == Enum.CollisionFidelity.Box and mesh.RenderFidelity == Enum.RenderFidelity.Precise)
        local other = AssetService:CreateMeshPartAsync(Content.fromAssetId(42), { FluidFidelity = Enum.FluidFidelity.UseCollisionGeometry })
        assert(other.FluidFidelity == Enum.FluidFidelity.UseCollisionGeometry and other.CollisionFidelity == Enum.CollisionFidelity.Default)
        assert(not pcall(InsertService.CreateMeshPartAsync, InsertService, "rbxassetid://7"))
        assert(headless.missingAssets["rbxassetid://7"])
        local blank = Instance.new("MeshPart")
        assert(blank.MeshSize == Vector3.zero and blank.FluidFidelity == Enum.FluidFidelity.Automatic)
        blank:ApplyMesh(mesh)
        assert(blank.MeshId == mesh.MeshId and blank.MeshSize == mesh.MeshSize and blank.CollisionFidelity == Enum.CollisionFidelity.Box)
        assert(not pcall(blank.ApplyMesh, blank, Instance.new("Part")))

        local crate = Instance.new("Model")
        Instance.new("Part", crate).Name = "Crate"
        headless.assets = { [5] = crate }
        local loaded = AssetService:LoadAssetAsync(5)
        assert(loaded ~= crate and loaded.Sandboxed and loaded:FindFirstChild("Crate"))
        assert(not loaded.Capabilities:Contains(Enum.SecurityCapability.RunServerScript))
        assert(not pcall(AssetService.LoadAssetAsync, AssetService, 6))

        headless.audio = {
            [10] = { Title = "Happy Day", Artist = "A", Album = "Sun", Duration = 120, Tags = { "upbeat" } },
            [11] = { Title = "Door", Artist = "B", Duration = 2, AudioType = "SoundEffect" },
            [12] = { Title = "Calm", Artist = "A", Duration = 300 },
        }
        local params = Instance.new("AudioSearchParams")
        assert(params.SearchKeyword == "" and params.AudioSubType == Enum.AudioSubType.Music and params.MaxPageSize == 0)
        params.SearchKeyword = "UPBEAT"
        local found = AssetService:SearchAudioAsync(params):GetCurrentPage()
        assert(#found == 1 and found[1].Id == 10 and found[1].Album == "Sun" and found[1].Description == nil)
        params.SearchKeyword, params.Artist, params.MaxDuration = "", "A", 200
        found = AssetService:SearchAudioAsync(params):GetCurrentPage()
        assert(#found == 1 and found[1].Title == "Happy Day")
        params.Artist, params.MaxDuration, params.AudioSubType = "", 0, Enum.AudioSubType.SoundEffect
        assert(AssetService:SearchAudioAsync(params):GetCurrentPage()[1].Title == "Door")
        params.AudioSubType, params.MaxPageSize = Enum.AudioSubType.Music, 1
        local pages = AssetService:SearchAudioAsync(params)
        assert(#pages:GetCurrentPage() == 1 and not pages.IsFinished)
        params.MaxDuration = "long"
        assert(params.MaxDuration == 0)
    "#,
        ],
        0,
    );
}

#[test]
fn editable_images_draw_blend_and_round_trip_pixels() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local AssetService = game:GetService("AssetService")
        local function px(img, x, y)
            local b = img:ReadPixelsBuffer(Vector2.new(x, y), Vector2.one)
            return table.concat({ buffer.readu8(b, 0), buffer.readu8(b, 1), buffer.readu8(b, 2), buffer.readu8(b, 3) }, ",")
        end
        assert(AssetService:CreateEditableImage().Size == Vector2.new(512, 512))
        local img = AssetService:CreateEditableImage({ Size = Vector2.new(8, 4) })
        assert(img.ClassName == "EditableImage" and img.Size == Vector2.new(8, 4) and px(img, 0, 0) == "0,0,0,0")
        assert(not pcall(function() img.Size = Vector2.one end))
        img:DrawRectangle(Vector2.new(1, 1), Vector2.new(3, 2), Color3.new(1, 0, 0))
        assert(px(img, 1, 1) == "255,0,0,255" and px(img, 3, 2) == "255,0,0,255" and px(img, 4, 1) == "0,0,0,0")
        img:DrawRectangle(Vector2.zero, Vector2.new(8, 4), Color3.new(0, 0, 1), 0.5, Enum.ImageCombineType.AlphaBlend)
        assert(px(img, 1, 1) == "128,0,128,255" and px(img, 6, 3) == "0,0,128,128", px(img, 1, 1) .. " " .. px(img, 6, 3))
        img:DrawRectangle(Vector2.zero, Vector2.one, Color3.new(1, 1, 1), 0, Enum.ImageCombineType.Overwrite, Enum.ImageAlphaType.LockCanvasAlpha)
        assert(px(img, 0, 0) == "255,255,255,128")
        assert(not pcall(img.DrawRectangle, img, Vector2.new(-1, 0), Vector2.one, Color3.new()))

        local canvas = AssetService:CreateEditableImage({ Size = Vector2.new(16, 16) })
        canvas:DrawCircle(Vector2.new(8, 8), 4, Color3.new(0, 1, 0), 0, nil, Enum.AntiAliasing.Disabled)
        assert(px(canvas, 8, 12) == "0,255,0,255" and px(canvas, 8, 13) == "0,0,0,0" and px(canvas, 11, 11) == "0,0,0,0")
        canvas:DrawCircle(Vector2.new(2, 2), 1, Color3.new(1, 1, 1))
        local edge = canvas:ReadPixelsBuffer(Vector2.new(3, 3), Vector2.one)
        assert(buffer.readu8(edge, 3) > 0 and buffer.readu8(edge, 3) < 255)
        canvas:DrawLine(Vector2.new(0, 15), Vector2.new(15, 15), Color3.new(1, 1, 1), 0, nil, Enum.AntiAliasing.Disabled)
        assert(px(canvas, 7, 15) == "255,255,255,255" and px(canvas, 7, 14) == "0,0,0,0")

        local small = AssetService:CreateEditableImage({ Size = Vector2.new(4, 4) })
        small:DrawImage(Vector2.new(-6, -6), canvas)
        assert(px(small, 2, 2) == "0,255,0,255")
        local big = AssetService:CreateEditableImage({ Size = Vector2.new(32, 32) })
        big:DrawImageTransformed(Vector2.new(16, 16), Vector2.new(2, 2), 0, canvas, { SamplingMode = Enum.ResamplerMode.Pixelated })
        assert(px(big, 16, 16) == "0,255,0,255" and px(big, 16, 31) == "255,255,255,255")
        local turned = AssetService:CreateEditableImage({ Size = Vector2.new(16, 16) })
        turned:DrawImageTransformed(Vector2.new(8, 8), Vector2.one, 90, canvas, { SamplingMode = Enum.ResamplerMode.Pixelated })
        assert(px(turned, 0, 7) == "255,255,255,255", px(turned, 0, 7))

        local pixels = img:ReadPixelsBuffer(Vector2.zero, img.Size)
        assert(buffer.len(pixels) == 8 * 4 * 4)
        buffer.writeu8(pixels, 0, 7)
        img:WritePixelsBuffer(Vector2.zero, img.Size, pixels)
        assert(px(img, 0, 0) == "7,255,255,128")
        assert(not pcall(img.ReadPixelsBuffer, img, Vector2.new(7, 0), Vector2.new(2, 1)))
        assert(not pcall(img.WritePixelsBuffer, img, Vector2.zero, Vector2.new(2, 2), buffer.create(3)))
        assert(not pcall(AssetService.CreateEditableImage, AssetService, { Size = Vector2.new(2000, 2) }))

        headless.images = { [9] = { Size = Vector2.new(2, 2), Color = Color3.new(1, 1, 0) } }
        local loaded = AssetService:CreateEditableImageAsync(Content.fromAssetId(9))
        assert(loaded.Size == Vector2.new(2, 2) and px(loaded, 1, 1) == "255,255,0,255")
        local copy = AssetService:CreateEditableImageAsync(Content.fromObject(img))
        assert(copy.Size == img.Size and px(copy, 1, 1) == px(img, 1, 1))
        assert(not pcall(AssetService.CreateEditableImageAsync, AssetService, Content.fromAssetId(10)))
        img:Destroy()
        assert(not pcall(function() img:DrawRectangle(Vector2.zero, Vector2.one, Color3.new()) end))
    "#,
        ],
        0,
    );
}

#[test]
fn calls_link_sharing_feedback_and_self_view() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local SocialService = game:GetService("SocialService")
        local player = game:GetService("Players").Player1
        assert(SocialService:CanSendCallInviteAsync(player))
        headless.canCall = false
        assert(not SocialService:CanSendCallInviteAsync(player))
        headless.canCall = nil
        local states, invoked = {}, nil
        SocialService.CallInviteStateChanged:Connect(function(p, state)
            assert(p == player)
            table.insert(states, state)
        end)
        SocialService.OnCallInviteInvoked = function(tag, ids)
            invoked = { tag, ids }
            return { PlaceId = 42, ReservedServerAccessCode = "code" }
        end
        headless.phoneBook = { UserIds = { 7 }, Answer = Enum.InviteState.Accepted }
        headless.client(player, [[
            local SocialService = game:GetService("SocialService")
            local closed, placed = false, false
            SocialService.PhoneBookPromptClosed:Connect(function() closed = true end)
            SocialService.CallInviteStateChanged:Connect(function(_, s) placed = placed or s == Enum.InviteState.Placed end)
            SocialService:PromptPhoneBook(game:GetService("Players").LocalPlayer, "lobby")
            task.wait(0.1)
            assert(closed and placed)
            assert(not pcall(SocialService.PromptLinkSharingAsync, SocialService, game:GetService("Players").LocalPlayer))
            SocialService:PromptFeedbackSubmissionAsync()
            SocialService:PromptFeedbackSubmissionAsync({ FeedbackType = Enum.FeedbackType.PlayerSupport })
            SocialService:PromptFeedbackSubmissionAsync()
            SocialService:ShowSelfView(Enum.SelfViewPosition.TopRight)
            SocialService:HideSelfView()
            SocialService:ShowSelfView()
        ]])
        task.wait(0.2)
        assert(invoked[1] == "lobby" and invoked[2][1] == player.UserId and invoked[2][2] == 7)
        local call = headless.calls[1]
        assert(call.PlaceId == 42 and call.ReservedServerAccessCode == "code" and call.State == Enum.InviteState.Accepted)
        assert(states[1] == Enum.InviteState.Placed and states[2] == Enum.InviteState.Accepted)
        assert(headless.phoneBookPrompts[1].Tag == "lobby")

        local closed = nil
        SocialService.ShareSheetClosed:Connect(function(p) closed = p end)
        local R = Enum.PromptLinkSharingResult
        assert(SocialService:PromptLinkSharingAsync(player, { PreviewTitle = "Join", LaunchData = "room=4", ExpirationSeconds = 60.7 }) == R.Success)
        local link = headless.sharedLinks[1]
        assert(link.Player == player and link.PreviewTitle == "Join" and link.ExpirationSeconds == 60)
        task.wait()
        assert(closed == player)
        assert(SocialService:PromptLinkSharingAsync(player, { LaunchData = string.rep("x", 201) }) == R.InvalidLaunchData)
        assert(not pcall(SocialService.PromptLinkSharingAsync, SocialService, player, { Unknown = 1 }))

        local f = headless.feedbackPrompts
        assert(#f == 3 and f[1].Eligible and f[2].FeedbackType == Enum.FeedbackType.PlayerSupport and not f[3].Eligible)
        local view = headless.selfViews[player.UserId]
        assert(view.Visible and view.Position == Enum.SelfViewPosition.TopRight)
        assert(not pcall(SocialService.ShowSelfView, SocialService))
    "#,
        ],
        0,
    );
}

#[test]
fn asset_and_place_creation_is_recorded_offline() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local AssetService = game:GetService("AssetService")
        local model = Instance.new("Model")
        model.Name = "Crate"
        Instance.new("Part", model)
        local result, id = AssetService:CreateAssetAsync(model, Enum.AssetType.Model, { Description = "A crate" })
        assert(result == Enum.CreateAssetResult.Success and type(id) == "number")
        local record = headless.createdAssets[1]
        assert(record.AssetId == id and record.Name == "Crate" and record.Description == "A crate" and record.IsPackage == true)
        local loaded = game:GetService("InsertService"):LoadAsset(id)
        assert(loaded:FindFirstChildWhichIsA("Part"))
        local result2, version = AssetService:CreateAssetVersionAsync(model, Enum.AssetType.Model, id)
        assert(result2 == Enum.CreateAssetResult.Success and version == 2)

        local mesh = AssetService:CreateEditableMesh()
        assert(not pcall(AssetService.CreateAssetAsync, AssetService, mesh, Enum.AssetType.Mesh))
        mesh:AddTriangle(mesh:AddVertex(Vector3.zero), mesh:AddVertex(Vector3.xAxis), mesh:AddVertex(Vector3.yAxis))
        local _, meshId = AssetService:CreateAssetAsync(mesh, Enum.AssetType.Mesh)
        local back = AssetService:CreateEditableMeshAsync(Content.fromAssetId(meshId))
        assert(#back:GetFaces() == 1 and back:GetSize() == Vector3.new(1, 1, 0))
        local img = AssetService:CreateEditableImage({ Size = Vector2.new(2, 2) })
        img:DrawRectangle(Vector2.zero, Vector2.new(2, 2), Color3.new(1, 0, 0))
        local _, imageId = AssetService:CreateAssetAsync(img, Enum.AssetType.Image)
        assert(AssetService:CreateEditableImageAsync(Content.fromAssetId(imageId)).Size == Vector2.new(2, 2))
        assert(not pcall(AssetService.CreateAssetAsync, AssetService, img, Enum.AssetType.Model))
        assert(AssetService:CreateAssetVersionAsync(img, Enum.AssetType.Image, id) == Enum.CreateAssetResult.PermissionDenied)
        headless.uploadResult = Enum.CreateAssetResult.UploadFailed
        local failed, message = AssetService:CreateAssetAsync(model, Enum.AssetType.Model)
        assert(failed == Enum.CreateAssetResult.UploadFailed and type(message) == "string")
        headless.uploadResult = nil

        local ok, err = pcall(AssetService.CreatePlatformContentAsync, AssetService, model, Enum.AssetType.Model)
        assert(not ok and type(err) == "table" and err.Code == "UnsupportedContext", tostring(err))

        local placeId = AssetService:CreatePlaceAsync("Arena", 123, "A copy")
        assert(headless.createdPlaces[1].PlaceId == placeId and headless.createdPlaces[1].TemplatePlaceId == 123)
        AssetService:SavePlaceAsync({ PlaceId = placeId, SaveWithoutPublish = true })
        assert(headless.savedPlaces[1].PlaceId == placeId and headless.savedPlaces[1].SaveWithoutPublish)
        assert(not pcall(AssetService.SavePlaceAsync, AssetService))
        headless.savePlaceEnabled = true
        AssetService:SavePlaceAsync()
        assert(headless.savedPlaces[2].PlaceId == game.PlaceId)
        assert(not pcall(AssetService.CreatePlaceInPlayerInventoryAsync, AssetService, nil, "x", 1, "y"))

        local status, content = AssetService:CreateDataModelContentAsync(Content.fromObject(mesh))
        assert(status == Enum.CreateContentResult.Success and AssetService:CreateEditableMeshAsync(content):GetSize() == Vector3.new(1, 1, 0))
        local decal = AssetService:CreateDecalAsync({ TextureContent = Content.fromObject(img) })
        assert(decal:IsA("Decal") and decal.Parent == nil and decal.TextureContent.SourceType == Enum.ContentSourceType.Object)
        assert(not pcall(AssetService.CreateDecalAsync, AssetService, {}))
        assert(not pcall(AssetService.CreateDecalAsync, AssetService, { TextureContent = Content.fromAssetId(1) }))
        local appearance = AssetService:CreateSurfaceAppearanceAsync({ ColorMap = Content.fromAssetId(5) })
        assert(appearance:IsA("SurfaceAppearance") and appearance.ColorMapContent.Uri == "rbxassetid://5")

        local player = game:GetService("Players"):GetPlayers()[1]
        local r, none = AssetService:PromptCreatePlatformContentAsync(player, img, Enum.AssetType.Image)
        assert(r == Enum.PromptCreatePlatformContentResult.NoUserInput and none == nil and headless.createPrompts[1].Player == player)
        headless.createContent = true
        local r2, published = AssetService:PromptCreatePlatformContentAsync(player, img, Enum.AssetType.Image)
        assert(r2 == Enum.PromptCreatePlatformContentResult.Success and headless.images[published])
        assert(AssetService:PromptImportAnimationClipFromVideoAsync(player, function() end) == Enum.AnimationClipFromVideoStatus.Cancelled)
        local clip = Instance.new("CurveAnimation")
        headless.videoAnimations = { [player.UserId] = clip }
        local seen = {}
        local s, got = AssetService:PromptImportAnimationClipFromVideoAsync(player, function(st) table.insert(seen, st) end)
        assert(s == Enum.AnimationClipFromVideoStatus.Success and got.ClassName == "CurveAnimation" and #seen == 3)
        headless.client(player, [[
            local service = game:GetService("AssetService")
            assert(not pcall(service.CreatePlaceAsync, service, "x", 1, "y"))
        ]])
    "#,
        ],
        0,
    );
}

#[test]
fn wrap_targets_transfer_textures_between_mesh_and_cage_space() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local AssetService = game:GetService("AssetService")
        local function row(img, y)
            local b = img:ReadPixelsBuffer(Vector2.new(0, y), Vector2.new(img.Size.X, 1))
            local out = {}
            for x = 0, img.Size.X - 1 do
                out[x + 1] = table.concat({ buffer.readu8(b, x * 4), buffer.readu8(b, x * 4 + 2), buffer.readu8(b, x * 4 + 3) }, ",")
            end
            return table.concat(out, " ")
        end
        -- A quad mesh and a cage just in front of it whose UVs run the other way.
        local function quad(z, uvs)
            return {
                Vertices = { Vector3.new(-1, -1, z), Vector3.new(1, -1, z), Vector3.new(1, 1, z), Vector3.new(-1, 1, z) },
                Faces = { { 1, 2, 3, 4 } },
                UVs = uvs,
            }
        end
        headless.meshes = {
            [10] = quad(0, { Vector2.new(0, 1), Vector2.new(1, 1), Vector2.new(1, 0), Vector2.new(0, 0) }),
            [11] = quad(0.1, { Vector2.new(1, 1), Vector2.new(0, 1), Vector2.new(0, 0), Vector2.new(1, 0) }),
            [12] = quad(0, { Vector2.new(0, 0), Vector2.new(0.5, 0), Vector2.new(0.5, 0.5), Vector2.new(0, 0.5) }),
        }
        local part = AssetService:CreateMeshPartAsync(Content.fromUri("rbxassetid://10"))
        local wrap = Instance.new("WrapTarget")
        wrap.CageMeshContent = Content.fromUri("rbxassetid://11")
        -- Red on the left half of the mesh's texture, blue on the right.
        local tex = AssetService:CreateEditableImage({ Size = Vector2.new(4, 4) })
        tex:DrawRectangle(Vector2.zero, Vector2.new(2, 4), Color3.new(1, 0, 0), 0, Enum.ImageCombineType.Overwrite)
        tex:DrawRectangle(Vector2.new(2, 0), Vector2.new(2, 4), Color3.new(0, 0, 1), 0, Enum.ImageCombineType.Overwrite)
        local ok, err = pcall(wrap.CreateTextureInCageSpaceAsync, wrap, tex)
        assert(not ok and string.find(err, "MeshPart"), err)
        wrap.Parent = part
        -- Into cage space the halves swap, and back into the mesh's space they return.
        local t = time()
        local cage = wrap:CreateTextureInCageSpaceAsync(tex)
        assert(time() > t and cage ~= tex and cage.Size == tex.Size)
        assert(row(cage, 1) == "0,255,255 0,255,255 255,0,255 255,0,255", row(cage, 1))
        assert(row(tex, 1) == "255,0,255 255,0,255 0,255,255 0,255,255")
        local decal = Instance.new("Decal")
        local wtt = Instance.new("WrapTextureTransfer")
        wtt.Parent = decal
        ok, err = pcall(wrap.CreateTextureInTargetSpaceAsync, wrap, cage, wtt)
        assert(not ok and string.find(err, "Decal"), err)
        decal.Parent = part
        assert(row(wrap:CreateTextureInTargetSpaceAsync(cage, wtt), 2) == row(tex, 2))
        -- Bounds pick a region of cage UV space, scaled across the image.
        local half = wrap:CreateTextureInCageSpaceAsync(tex, { MinUVBounds = Vector2.zero, MaxUVBounds = Vector2.new(0.5, 1) })
        assert(row(half, 0) == "0,255,255 0,255,255 0,255,255 64,191,255", row(half, 0))
        wtt.UVMinBound, wtt.UVMaxBound = Vector2.new(0.5, 0), Vector2.new(1, 1)
        local wide = wrap:CreateTextureInTargetSpaceAsync(cage, wtt)
        -- The whole texture now covers the cage's right half, which is the mesh's
        -- left half; the rest of the cage is left out.
        assert(row(wide, 0) == "255,0,255 0,255,255 0,0,0 0,0,0", row(wide, 0))
        -- A reference cage keeps only the faces whose UVs it shares.
        wtt.ReferenceCageMeshContent = Content.fromUri("rbxassetid://12")
        ok, err = pcall(wrap.CreateTextureInTargetSpaceAsync, wrap, cage, wtt)
        assert(not ok and string.find(err, "shares no UVs"), err)
        -- Bad arguments and missing meshes raise errors.
        for _, case in {
            { tex, { Foo = 1 }, "Unrecognized option" },
            { tex, { MinUVBounds = Vector2.new(1, 0) }, "greater than" },
            { tex, { MaxUVBounds = Vector2.new(math.huge, 1) }, "finite" },
            { part, nil, "EditableImage expected" },
        } do
            ok, err = pcall(wrap.CreateTextureInCageSpaceAsync, wrap, case[1], case[2])
            assert(not ok and string.find(err, case[3]), err)
        end
        wrap.CageMeshContent = Content.fromUri("rbxassetid://99")
        ok, err = pcall(wrap.CreateTextureInCageSpaceAsync, wrap, tex)
        assert(not ok and string.find(err, "cage mesh") and headless.missingAssets["rbxassetid://99"], err)
        "#,
        ],
        0,
    );
}
#[test]
fn wrap_texture_transfers_prepare_projected_images() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local AssetService, V = game:GetService("AssetService"), Vector3.new
        local function near(a, b)
            assert((a - b).Magnitude < 1e-3, `{a} is not {b}`)
        end
        local function refuses(want, fn, ...)
            local ok, err = pcall(fn, ...)
            assert(not ok and string.find(err, want, 1, true), err)
        end

        local function quad(z, uvs)
            return {
                MeshSize = V(2, 2, 0.1),
                Vertices = { V(-1, -1, z), V(1, -1, z), V(1, 1, z), V(-1, 1, z) },
                Faces = { { 1, 2, 3, 4 } },
                UVs = uvs,
            }
        end
        local U = Vector2.new
        headless.meshes = {
            [10] = quad(0, { U(0, 1), U(1, 1), U(1, 0), U(0, 0) }),
            -- The cage's UVs run the other way across.
            [11] = quad(0.1, { U(1, 1), U(0, 1), U(0, 0), U(1, 0) }),
        }
        local part = AssetService:CreateMeshPartAsync(Content.fromUri("rbxassetid://10"))
        local target, decal, wtt = Instance.new("WrapTarget"), Instance.new("Decal"), Instance.new("WrapTextureTransfer")
        target.CageMeshContent = Content.fromUri("rbxassetid://11")
        local expected = "Expected a Decal on a MeshPart with mesh content and a valid WrapTarget in a DataModel."
        refuses(expected, wtt.PrepareProjectionMeshDataAsync, wtt)
        wtt.Parent, decal.Parent, target.Parent = decal, part, part
        refuses(expected, wtt.PrepareProjectionMeshDataAsync, wtt)
        part.Anchored, part.Parent = true, workspace
        local image = AssetService:CreateEditableImage({ Size = U(4, 4) })
        local brush = AssetService:CreateEditableImage({ Size = U(2, 2) })
        brush:DrawRectangle(U(0, 0), U(2, 2), Color3.new(1, 0, 0), 0, Enum.ImageCombineType.Overwrite)
        -- The projector faces the mesh's left half.
        local projection = { Position = V(-0.5, 0, 3), Direction = V(0, 0, -1), Up = V(0, 1, 0), Size = V(1, 2, 5) }
        local config = { Decal = brush, FadeAngle = 90, BlendIntensity = 1, ColorBlendType = Enum.ImageCombineType.Overwrite, AlphaBlendType = Enum.ImageAlphaType.Default }
        local function paint()
            image:DrawImageProjected(wtt, projection, config)
        end
        local function row()
            local b, out = image:ReadPixelsBuffer(U(0, 1), U(4, 1)), {}
            for x = 0, 3 do
                table.insert(out, buffer.readu8(b, x * 4))
            end
            return table.concat(out, " ")
        end
        refuses("Call PrepareProjectionMeshDataAsync first", paint)
        local t = time()
        assert(select("\35", wtt:PrepareProjectionMeshDataAsync()) == 0 and time() > t)
        paint()
        -- The mesh's left half is the right half of the cage's texture.
        assert(row() == "0 0 255 255", row())
        local seen = AssetService:CreateEditableImage({ Size = U(2, 2) })
        seen:SampleImageProjected(wtt, image, projection, { FadeAngle = 90, ColorBlendType = Enum.ImageCombineType.Overwrite, AlphaBlendType = Enum.ImageAlphaType.Default })
        assert(buffer.readu8(seen:ReadPixelsBuffer(U(1, 1), U(1, 1)), 0) > 200)
        -- A change to the size, bounds or hierarchy needs a new preparation, which
        -- follows the part's Size.
        part.Size = V(4, 2, 0.1)
        refuses("Call PrepareProjectionMeshDataAsync first", paint)
        wtt:PrepareProjectionMeshDataAsync()
        image:DrawRectangle(U(0, 0), U(4, 4), Color3.new(), 0, Enum.ImageCombineType.Overwrite)
        paint()
        assert(row() == "0 0 255 0", row())
        wtt.UVMaxBound = U(1, 1)
        refuses("Call PrepareProjectionMeshDataAsync first", paint)
        wtt:PrepareProjectionMeshDataAsync()
        paint()
        -- A change while it prepares fails it.
        task.defer(function() target.CageOrigin = CFrame.new(0, 0, 0.1) end)
        refuses("changed during preparation", wtt.PrepareProjectionMeshDataAsync, wtt)
        refuses("Call PrepareProjectionMeshDataAsync first", paint)
        refuses("needs an EditableMesh or a WrapTextureTransfer", function()
            image:DrawImageProjected(part, projection, config)
        end)
        "#,
        ],
        0,
    );
}
#[test]
fn wrap_deformers_move_their_mesh_by_the_gap_between_cages() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local AssetService, V = game:GetService("AssetService"), Vector3.new
        local function near(a, b)
            assert((a - b).Magnitude < 1e-3, `{a} is not {b}`)
        end
        local function refuses(want, fn, ...)
            local ok, err = pcall(fn, ...)
            assert(not ok and string.find(err, want, 1, true), err)
        end
        local function box(scale, offset, u)
            local points, uvs = {}, {}
            for i, p in { V(-1, -1, -1), V(1, -1, -1), V(1, -1, 1), V(-1, -1, 1), V(-1, 1, -1), V(1, 1, -1), V(1, 1, 1), V(-1, 1, 1) } do
                points[i] = p * scale + offset
                uvs[i] = Vector2.new((i - 1) % 4 / 4 + (u or 0), if i > 4 then 0.8 else 0.2)
            end
            return {
                MeshSize = V(2, 2, 2) * scale,
                Vertices = points,
                UVs = uvs,
                Faces = { { 1, 2, 3, 4 }, { 5, 8, 7, 6 }, { 1, 5, 6, 2 }, { 2, 6, 7, 3 }, { 3, 7, 8, 4 }, { 4, 8, 5, 1 } },
            }
        end
        headless.meshes = { [1] = box(1, V()), [2] = box(1.2, V()), [3] = box(1.2, V(0, 3, 0)), [4] = box(1.2, V(), 0.1) }

        local part = AssetService:CreateMeshPartAsync(Content.fromUri("rbxassetid://1"))
        local target, d = Instance.new("WrapTarget"), Instance.new("WrapDeformer")
        -- Cage frames in world space, read-only.
        target.CageOrigin, target.ImportOrigin = CFrame.new(0, 1, 0), CFrame.new(0, 0, 5)
        near(target.CageOriginWorld.Position, V(0, 1, 0))
        part.CFrame, target.Parent = CFrame.new(1, 2, 3), part
        near(target.CageOriginWorld.Position, V(1, 3, 3))
        near(target.ImportOriginWorld.Position, V(1, 2, 8))
        refuses("read only", function() target.CageOriginWorld = CFrame.identity end)
        target.CageOrigin = CFrame.identity
        target.CageMeshContent = Content.fromUri("rbxassetid://2")
        -- Studio's errors, in its order.
        refuses("WrapDeformer has no WrapTarget", d.GetDeformedCFrameAsync, d, CFrame.identity)
        d.Parent = part
        refuses("WrapDeformer has no cage mesh set.", d.CreateEditableMeshAsync, d)
        refuses("Argument 1 missing or nil", d.SetCageMeshContent, d)
        d:SetCageMeshContent(Content.fromUri("rbxassetid://3"))
        refuses("must be a child of the DataModel", d.CreateEditableMeshAsync, d)
        refuses("Failed to fetch assets", d.GetDeformedCFrameAsync, d, CFrame.identity)
        part.Parent = workspace
        -- A cage moved 3 studs moves the mesh with it, and rotation stays.
        local t, turned = time(), CFrame.new(0, 1, 0) * CFrame.Angles(0, 1, 0)
        local moved = d:GetDeformedCFrameAsync(turned)
        assert(time() > t)
        near(moved.Position, V(0, 4, 0))
        near(moved.LookVector, turned.LookVector)
        local mesh = d:CreateEditableMeshAsync()
        assert(mesh.FixedSize)
        near(mesh:GetSize(), V(2, 2, 2))
        near(mesh:GetCenter(), V(0, 3, 0))
        -- Frames are in the part's space, so they scale with its Size.
        part.Size = V(4, 4, 4)
        near(d:GetDeformedCFrameAsync(CFrame.new(0, 1, 0)).Position, V(0, 7, 0))
        part.Size = V(2, 2, 2)
        -- The cage can be an EditableMesh, whose later edits count, and be placed.
        local cage = AssetService:CreateEditableMeshAsync(Content.fromUri("rbxassetid://2"))
        d:SetCageMeshContent(Content.fromObject(cage), CFrame.new(0, 0, 2))
        near(d.CageOrigin.Position, V(0, 0, 2))
        near(d:GetDeformedCFrameAsync(CFrame.new(0, 1, 0)).Position, V(0, 1, 2))
        for _, id in cage:GetVertices() do
            local p = cage:GetPosition(id)
            if p.Y > 0 then
                cage:SetPosition(id, p + V(0, 1, 0))
            end
        end
        -- Only the top of the cage rose, so points between go part of the way.
        near(d:GetDeformedCFrameAsync(CFrame.new(0.5, 1.1, 0)).Position, V(0.5, 2.1, 2))
        near(d:GetDeformedCFrameAsync(CFrame.new(1, 0, 0)).Position - V(1, 0, 2), V(0, 0.5, 0))
        -- Cages that share no UVs cannot pair, and a missing one is recorded.
        d:SetCageMeshContent(Content.fromUri("rbxassetid://4"))
        refuses("share no UVs", d.GetDeformedCFrameAsync, d, CFrame.identity)
        d:SetCageMeshContent(Content.fromUri("rbxassetid://99"))
        refuses("Failed to fetch assets", d.GetDeformedCFrameAsync, d, CFrame.identity)
        assert(headless.missingAssets["rbxassetid://99"])
        "#,
        ],
        0,
    );
}
#[test]
fn avatar_previews_move_attachments_with_their_wrap_deformers() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local AssetService, V = game:GetService("AssetService"), Vector3.new
        local function near(a, b)
            assert((a - b).Magnitude < 1e-3, `{a} is not {b}`)
        end
        local function refuses(want, fn, ...)
            local ok, err = pcall(fn, ...)
            assert(not ok and string.find(err, want, 1, true), err)
        end
        local function box(scale, offset, u)
            local points, uvs = {}, {}
            for i, p in { V(-1, -1, -1), V(1, -1, -1), V(1, -1, 1), V(-1, -1, 1), V(-1, 1, -1), V(1, 1, -1), V(1, 1, 1), V(-1, 1, 1) } do
                points[i] = p * scale + offset
                uvs[i] = Vector2.new((i - 1) % 4 / 4 + (u or 0), if i > 4 then 0.8 else 0.2)
            end
            return {
                MeshSize = V(2, 2, 2) * scale,
                Vertices = points,
                UVs = uvs,
                Faces = { { 1, 2, 3, 4 }, { 5, 8, 7, 6 }, { 1, 5, 6, 2 }, { 2, 6, 7, 3 }, { 3, 7, 8, 4 }, { 4, 8, 5, 1 } },
            }
        end
        headless.meshes = { [1] = box(1, V()), [2] = box(1.2, V()), [3] = box(1.2, V(0, 3, 0)), [4] = box(1.2, V(), 0.1) }

        local service = game:GetService("AvatarCreationService")
        local model = Instance.new("Model")
        refuses("Argument 1 missing or nil", service.PrepareAvatarForPreviewAsync, service)
        refuses("expected 'Model' instance type", service.PrepareAvatarForPreviewAsync, service, Instance.new("Part"))
        refuses("Humanoid not found in model.", service.PrepareAvatarForPreviewAsync, service, model)
        Instance.new("Humanoid").Parent = model
        local function limb(cage)
            local part = AssetService:CreateMeshPartAsync(Content.fromUri("rbxassetid://1"))
            local target, a = Instance.new("WrapTarget"), Instance.new("Attachment")
            target.CageMeshContent, target.Parent = Content.fromUri("rbxassetid://2"), part
            a.Position, a.Parent = V(0, 1, 0), part
            local d = cage and Instance.new("WrapDeformer")
            if d then
                d.Parent = part
                d:SetCageMeshContent(Content.fromUri(cage))
            end
            part.Anchored, part.Parent = true, model
            return a, d
        end
        local a, d = limb("rbxassetid://3")
        local still = limb()
        model.Parent = workspace
        local t = time()
        service:PrepareAvatarForPreviewAsync(model)
        assert(time() > t)
        near(a.Position, V(0, 4, 0))
        near(still.Position, V(0, 1, 0))
        -- Preparing again does not move it twice, and follows a new cage.
        service:PrepareAvatarForPreviewAsync(model)
        near(a.Position, V(0, 4, 0))
        d:SetCageMeshContent(Content.fromUri("rbxassetid://3"), CFrame.new(1, 0, 0))
        service:PrepareAvatarForPreviewAsync(model)
        near(a.Position, V(1, 4, 0))
        "#,
        ],
        0,
    );
}
#[test]
fn makeup_descriptions_give_the_head_one_decal() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local AssetService, V = game:GetService("AssetService"), Vector3.new
        local function near(a, b)
            assert((a - b).Magnitude < 1e-3, `{a} is not {b}`)
        end
        local function refuses(want, fn, ...)
            local ok, err = pcall(fn, ...)
            assert(not ok and string.find(err, want, 1, true), err)
        end

        local function look(name, texture)
            local decal = Instance.new("Decal")
            decal.Name, decal.Texture = name, texture
            Instance.new("WrapTextureTransfer").Parent = decal
            return decal
        end
        headless.assets = { [800] = look("Asset", "rbxassetid://81") }
        local desc = Instance.new("HumanoidDescription")
        local function makeup(order, source)
            local item = Instance.new("MakeupDescription")
            item.Order = order
            if type(source) == "number" then
                item.AssetId = source
            else
                item.Instance = source
            end
            item.Parent = desc
            return item
        end
        local first = makeup(2, look("Lips", "rbxassetid://80"))
        refuses("is not parented to a Humanoid.", first.GetAppliedInstance, first)
        local loose = Instance.new("MakeupDescription")
        refuses("is not parented to a HumanoidDescription.", loose.GetAppliedInstance, loose)
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        local h, head = p.Character.Humanoid, p.Character.Head
        h:ApplyDescriptionAsync(desc)
        local decal = head:FindFirstChild("MakeupDecal")
        assert(decal and decal.Texture == "rbxassetid://80" and decal:FindFirstChildOfClass("WrapTextureTransfer"))
        assert(decal ~= first.Instance)
        assert(h.HumanoidDescription:FindFirstChildOfClass("MakeupDescription"):GetAppliedInstance() == decal)
        -- Several are composed into one, lowest Order first.
        makeup(1, 800)
        h:ApplyDescriptionAsync(desc)
        local both = {}
        for _, child in head:GetChildren() do
            if child:IsA("Decal") and child.Name == "MakeupDecal" then
                table.insert(both, child)
            end
        end
        assert(#both == 1 and both[1] ~= decal)
        local layers = headless.composedDecals[both[1]]
        assert(#layers == 2 and layers[1].ColorMap.Uri == "rbxassetid://81" and layers[2].ColorMap.Uri == "rbxassetid://80")
        for _, item in h.HumanoidDescription:GetChildren() do
            assert(item:GetAppliedInstance() == both[1])
        end
        -- A description without makeup takes it off.
        h:ApplyDescriptionAsync(Instance.new("HumanoidDescription"))
        assert(not head:FindFirstChild("MakeupDecal"))
        local manual = Instance.new("MakeupDescription")
        manual.Parent = h.HumanoidDescription
        refuses("does not contain a MakeupDecal", manual.GetAppliedInstance, manual)
        "#,
        ],
        0,
    );
}
#[test]
fn ad_and_mesh_part_settings_read_as_in_studio() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local ad = Instance.new("AdGui")
        assert(ad.AdShape == Enum.AdShape.HorizontalRectangle and ad.EnableVideoAds == true)
        assert(ad.FallbackImage == "" and ad.FallbackImageContent == Content.none)
        local changes = 0
        ad:GetPropertyChangedSignal("FallbackImageContent"):Connect(function() changes += 1 end)
        ad.FallbackImage = "rbxassetid://5"
        assert(ad.FallbackImageContent.Uri == "rbxassetid://5")
        ad.FallbackImageContent = Content.fromUri("rbxassetid://6")
        assert(ad.FallbackImage == "rbxassetid://6")
        task.wait()
        assert(changes == 2, changes)
        ad.EnableVideoAds = false
        assert(ad:Clone().EnableVideoAds == false and ad:Clone().FallbackImage == "rbxassetid://6")
        assert(not pcall(function() ad.AdShape = 3 end))
        -- CollisionPrecision reads 0 whatever is written.
        local part = Instance.new("MeshPart")
        part.CollisionPrecision = 0.5
        assert(part.CollisionPrecision == 0)
        "#,
        ],
        0,
    );
}
#[test]
fn projected_images_paint_and_sample_the_visible_surface() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local AssetService = game:GetService("AssetService")
        local function px(img, x, y)
            local b = img:ReadPixelsBuffer(Vector2.new(x, y), Vector2.one)
            return table.concat({ buffer.readu8(b, 0), buffer.readu8(b, 1), buffer.readu8(b, 2), buffer.readu8(b, 3) }, ",")
        end
        -- Two unit quads facing +Z, the front one on the top half of the texture
        -- and the hidden one behind it on the bottom half.
        local m = AssetService:CreateEditableMesh()
        local function quad(z, top, bottom)
            local a = m:AddVertex(Vector3.new(0, 0, z))
            local b = m:AddVertex(Vector3.new(1, 0, z))
            local c = m:AddVertex(Vector3.new(1, 1, z))
            local d = m:AddVertex(Vector3.new(0, 1, z))
            local f = m:AddFace(a, b, c, d)
            m:SetUV(m:GetVertexFaceUV(a, f), Vector2.new(0, bottom))
            m:SetUV(m:GetVertexFaceUV(b, f), Vector2.new(1, bottom))
            m:SetUV(m:GetVertexFaceUV(c, f), Vector2.new(1, top))
            m:SetUV(m:GetVertexFaceUV(d, f), Vector2.new(0, top))
        end
        quad(0, 0, 0.5)
        quad(-1, 0.5, 1)
        local decal = AssetService:CreateEditableImage({ Size = Vector2.new(16, 16) })
        decal:DrawRectangle(Vector2.zero, Vector2.new(8, 16), Color3.new(1, 0, 0))
        decal:DrawRectangle(Vector2.new(8, 0), Vector2.new(8, 16), Color3.new(0, 1, 0))
        local proj = { Position = Vector3.new(0.5, 0.5, 5), Direction = -Vector3.zAxis, Up = Vector3.yAxis, Size = Vector3.new(1, 1, 10) }
        local tex = AssetService:CreateEditableImage({ Size = Vector2.new(8, 8) })
        tex:DrawImageProjected(m, proj, { Decal = decal, FadeAngle = 90, BlendIntensity = 1 })
        assert(px(tex, 0, 0) == "255,0,0,255" and px(tex, 7, 3) == "0,255,0,255" and px(tex, 2, 6) == "0,0,0,0")
        local behind = AssetService:CreateEditableImage({ Size = Vector2.new(8, 8) })
        behind:DrawImageProjected(m, { Position = Vector3.new(0.5, 0.5, -5), Direction = Vector3.zAxis, Up = Vector3.yAxis, Size = Vector3.new(1, 1, 10) }, { Decal = decal, FadeAngle = 90, BlendIntensity = 1 })
        assert(px(behind, 0, 0) == "0,0,0,0" and px(behind, 0, 6) == "0,0,0,0")
        local faint = AssetService:CreateEditableImage({ Size = Vector2.new(8, 8) })
        faint:DrawImageProjected(m, proj, { Decal = decal, FadeAngle = 90, BlendIntensity = 0.5 })
        assert(px(faint, 0, 0) == "128,0,0,128")

        local brush = AssetService:CreateEditableImage({ Size = Vector2.new(2, 2) })
        local sampling = { FadeAngle = 180, ColorBlendType = Enum.ImageCombineType.Overwrite, AlphaBlendType = Enum.ImageAlphaType.Default }
        brush:SampleImageProjected(m, tex, proj, sampling)
        assert(px(brush, 0, 0) == "255,0,0,255" and px(brush, 1, 1) == "0,255,0,255")
        -- Settings Studio requires, in its words.
        local painting = { Decal = decal, FadeAngle = 90, BlendIntensity = 1 }
        assert(not pcall(tex.DrawImageProjected, tex, Instance.new("Part"), proj, painting))
        local function missing(kind, key, method, ...)
            local ok, err = pcall(method, ...)
            assert(not ok and string.find(err, `EditableImage::DrawImageProjected Param {kind}, is missing {key}`, 1, true), err)
        end
        local function without(t, key)
            local copy = table.clone(t)
            copy[key] = nil
            return copy
        end
        for key in painting do
            missing("BrushConfig", key, tex.DrawImageProjected, tex, m, proj, without(painting, key))
        end
        for key in sampling do
            missing("SampleImageProjectedBrushConfig", key, brush.SampleImageProjected, brush, m, tex, proj, without(sampling, key))
        end
        for key in proj do
            missing("ProjectionParams", key, tex.DrawImageProjected, tex, m, without(proj, key), painting)
            missing("ProjectionParams", key, brush.SampleImageProjected, brush, m, tex, without(proj, key), sampling)
        end
        local ok, err = pcall(brush.SampleImageProjected, brush, m, tex, proj)
        assert(not ok and string.find(err, "Argument 4 missing or nil", 1, true), err)
    "#,
        ],
        0,
    );
}

#[test]
fn compose_decal_records_layers_and_clears_maps() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local AssetService = game:GetService("AssetService")
        local decal = Instance.new("Decal")
        decal.ColorMapContent = Content.fromAssetId(5)
        AssetService:ComposeDecalAsync(decal, {
            { ColorMap = Content.fromAssetId(1), NormalMap = Content.fromAssetId(2) },
            { ColorMap = Content.fromAssetId(3), RoughnessMap = Content.none },
        })
        assert(decal.ColorMapContent == Content.none)
        local layers = headless.composedDecals[decal]
        assert(#layers == 2 and layers[1].NormalMap.Uri == "rbxassetid://2" and layers[2].RoughnessMap == nil)
        assert(not pcall(AssetService.ComposeDecalAsync, AssetService, decal, { { NormalMap = Content.fromAssetId(2) } }))
        assert(not pcall(AssetService.ComposeDecalAsync, AssetService, decal, {}))
        assert(not pcall(AssetService.ComposeDecalAsync, AssetService, Instance.new("Part"), { { ColorMap = Content.fromAssetId(1) } }))
        local nine = {}
        for i = 1, 9 do
            nine[i] = { ColorMap = Content.fromAssetId(i) }
        end
        assert(not pcall(AssetService.ComposeDecalAsync, AssetService, decal, nine))
        task.spawn(AssetService.ComposeDecalAsync, AssetService, decal, { { ColorMap = Content.fromAssetId(1) } })
        local ok, err = pcall(AssetService.ComposeDecalAsync, AssetService, decal, { { ColorMap = Content.fromAssetId(1) } })
        assert(not ok and string.find(err, "already"), err)
        task.wait()
        headless.missingImages = { ["rbxassetid://4"] = true }
        assert(not pcall(AssetService.ComposeDecalAsync, AssetService, decal, { { ColorMap = Content.fromAssetId(4) } }))
    "#,
        ],
        0,
    );
}

#[test]
fn editable_meshes_keep_stable_ids_attributes_and_bones() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local AssetService = game:GetService("AssetService")
        local m = AssetService:CreateEditableMesh()
        assert(m.ClassName == "EditableMesh" and m.FixedSize == false)
        local v1 = m:AddVertex(Vector3.new(0, 0, 0))
        local v2 = m:AddVertex(Vector3.new(1, 0, 0))
        local v3 = m:AddVertex(Vector3.new(0, 1, 0))
        local v4 = m:AddVertex(Vector3.new(1, 1, 0))
        local f1 = m:AddTriangle(v1, v2, v3)
        local f2 = m:AddFace(v2, v4, v3)
        assert(m:IdDebugString(v1) == "v1" and m:IdDebugString(f2) == "f2")
        assert(#m:GetVertices() == 4 and #m:GetFaces() == 2 and #m:GetNormals() == 4)
        -- A shared vertex reuses its corner's attributes, with defaults for new ones.
        assert(m:GetVertexFaceNormal(v2, f1) == m:GetVertexFaceNormal(v2, f2))
        assert(m:GetNormal(m:GetVertexFaceNormal(v1, f1)):FuzzyEq(Vector3.new(0, 0, 1)))
        local c = m:GetVertexFaceColor(v1, f1)
        assert(m:GetColor(c) == Color3.new(1, 1, 1) and m:GetColorAlpha(c) == 1)
        assert(m:GetUV(m:GetVertexFaceUV(v1, f1)) == Vector2.zero and m:GetUV(v1) == nil)
        local adj = m:GetAdjacentFaces(f1)
        assert(#adj == 1 and adj[1] == f2 and #m:GetAdjacentVertices(v2) == 3)
        assert(m:GetSize() == Vector3.new(1, 1, 0) and m:GetCenter() == Vector3.new(0.5, 0.5, 0))

        local fid, p, bary, a, b, c3 = m:RaycastLocal(Vector3.new(0.25, 0.25, 5), Vector3.new(0, 0, -10))
        assert(fid == f1 and p:FuzzyEq(Vector3.new(0.25, 0.25, 0)) and bary:FuzzyEq(Vector3.new(0.5, 0.25, 0.25)))
        assert(a == v1 and b == v2 and c3 == v3)
        assert(m:RaycastLocal(Vector3.new(0.25, 0.25, 5), Vector3.new(0, 0, -1)) == nil)
        local _, closest = m:FindClosestPointOnSurface(Vector3.new(2, 0.5, 1))
        assert(closest:FuzzyEq(Vector3.new(1, 0.5, 0)))
        assert(m:FindClosestVertex(Vector3.new(0.9, 0.9, 0)) == v4 and #m:FindVerticesWithinSphere(Vector3.zero, 1.01) == 3)

        -- A seam: a new normal on one face splits the shared vertex.
        local n = m:AddNormal()
        m:SetFaceNormals(f2, { n, n, n })
        assert(m:GetVertexFaceNormal(v2, f1) ~= m:GetVertexFaceNormal(v2, f2) and #m:GetVertexNormals(v2) == 2)
        m:SetNormal(n, Vector3.new(1, 0, 0))
        assert(m:GetNormal(n) == Vector3.new(1, 0, 0))
        m:ResetNormal(n)
        assert(m:GetNormal(n):FuzzyEq(Vector3.new(0, 0, 1)))
        assert(#m:RemoveUnused() == 1)
        m:RemoveFace(f2)
        assert(#m:GetFaces() == 1 and #m:RemoveUnused() == 4)
        assert(not pcall(m.GetPosition, m, v4) and not pcall(m.SetFaceNormals, m, f1, { n }))

        local q = AssetService:CreateEditableMesh()
        local ids = q:BatchAdd(Enum.MeshAttribute.Vertex, { Vector3.zero, Vector3.xAxis, Vector3.new(1, 1, 0), Vector3.yAxis })
        local quad = q:AddFace(ids[1], ids[2], ids[3], ids[4])
        assert(#q:GetFaceVertices(quad) == 4 and not pcall(q.AddFace, q, ids[1], ids[2]))
        q:Triangulate()
        assert(#q:GetFaces() == 2 and #q:GetFaceVertices(quad) == 3)
        assert(q:BatchGetValues(ids)[3] == Vector3.new(1, 1, 0))
        local colors = q:BatchAdd(Enum.MeshAttribute.Color, { Color3.new(1, 0, 0) }, { 0.5 })
        local cs, alphas = q:BatchGetValues(colors)
        assert(cs[1] == Color3.new(1, 0, 0) and alphas[1] == 0.5)
        assert(not pcall(q.BatchGetValues, q, { ids[1], colors[1] }))
        q:BatchSetValues(ids, { Vector3.one, Vector3.one, Vector3.one, Vector3.one })
        assert(#q:MergeVertices(0.01) == 0 and #q:GetVertices() == 1)

        local root = q:AddBone({ Name = "Root" })
        local jaw = q:AddBone({ Name = "Jaw", ParentId = root, Virtual = true, CFrame = CFrame.new(0, 1, 0) })
        assert(q:GetBoneParent(jaw) == root and q:GetBoneParent(root) == 0 and q:GetBoneByName("Jaw") == jaw)
        assert(not pcall(q.AddBone, q, { Name = "Root" }) and not pcall(q.SetBoneParent, q, root, jaw))
        q:SetVertexBones(ids[1], { root, jaw })
        q:SetVertexBoneWeights(ids[1], { 0.25, 0.75 })
        assert(q:GetVertexBoneWeights(ids[1])[2] == 0.75)
        q:SetFacsPose(Enum.FacsActionUnit.JawDrop, { jaw }, { CFrame.new(0, -1, 0) })
        local bones, frames = q:GetFacsPose(Enum.FacsActionUnit.JawDrop)
        assert(bones[1] == jaw and frames[1] == CFrame.new(0, -1, 0) and q:GetFacsPoses()[1] == Enum.FacsActionUnit.JawDrop)
        assert(not pcall(q.SetFacsPose, q, Enum.FacsActionUnit.JawDrop, { root }, { CFrame.new() }))
        q:SetFacsCorrectivePose({ Enum.FacsActionUnit.JawDrop, Enum.FacsActionUnit.Funneler }, { jaw }, { CFrame.new() })
        assert(#q:GetFacsCorrectivePoses() == 1)
        q:RemoveBone(root)
        assert(q:GetBoneParent(jaw) == 0 and #q:GetVertexBones(ids[1]) == 1)

        headless.meshes = { [77] = { MeshSize = Vector3.new(2, 4, 2) } }
        local box = AssetService:CreateEditableMeshAsync(Content.fromAssetId(77))
        assert(box.FixedSize and box:GetSize() == Vector3.new(2, 4, 2) and #box:GetFaces() == 6)
        assert(not pcall(box.AddVertex, box, Vector3.zero) and not pcall(box.Triangulate, box))
        local first = box:GetVertices()[1]
        box:SetPosition(first, Vector3.new(-3, -2, -1))
        local open = AssetService:CreateEditableMeshAsync(Content.fromObject(box), { FixedSize = false })
        assert(not open.FixedSize and open:GetPosition(first) == Vector3.new(-3, -2, -1))
        local part = AssetService:CreateMeshPartAsync(Content.fromObject(open))
        assert(part.Size == Vector3.new(4, 4, 2) and part.MeshContent.SourceType == Enum.ContentSourceType.Object)
        local shown = Instance.new("MeshPart")
        shown:ApplyMesh(part)
        assert(AssetService:CreateEditableMeshAsync(shown.MeshContent):GetPosition(first) == Vector3.new(-3, -2, -1))
        assert(not pcall(AssetService.CreateEditableMeshAsync, AssetService, Content.fromAssetId(78)))
        open:Destroy()
        assert(not pcall(function() return open:GetVertices() end))
    "#,
        ],
        0,
    );
}

#[test]
fn place_bundle_audio_package_and_asset_version_lookups() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local assets = game:GetService("AssetService")
        local insert = game:GetService("InsertService")
        local pages = assets:GetGamePlacesAsync()
        local only = pages:GetCurrentPage()
        assert(pages.IsFinished and #only == 1 and only[1].PlaceId == game.PlaceId and only[1].Name == game.Name)
        headless.places = {}
        for i = 1, 60 do
            table.insert(headless.places, { Name = "Place" .. i, PlaceId = 1000 + i })
        end
        pages = assets:GetGamePlacesAsync()
        assert(not pages.IsFinished and #pages:GetCurrentPage() == 50)
        pages:AdvanceToNextPageAsync()
        assert(pages.IsFinished and pages:GetCurrentPage()[10].PlaceId == 1060)
        -- Bundles.
        headless.bundles = { [7] = { Name = "Robot", BundleType = "BodyParts", Items = { { Id = 1, Name = "Robot Head", Type = "Asset", AssetType = "Head" } } } }
        local bundle = assets:GetBundleDetailsAsync(7)
        assert(bundle.Id == 7 and bundle.Name == "Robot" and bundle.Description == "" and bundle.Items[1].Name == "Robot Head")
        assert(select(2, pcall(assets.GetBundleDetailsAsync, assets, 8)) == "HTTP 400 (Bad Request)")
        assert(select(2, pcall(assets.GetBundleDetailsAsync, assets, "seven")) == "Unable to cast string to int64")
        -- Audio.
        headless.audio = { [55] = { Title = "Theme", Artist = "Band", Duration = 90, AudioType = Enum.AudioSubType.Music } }
        local meta = assets:GetAudioMetadataAsync({ "rbxassetid://55", 56 })
        assert(meta[1].AssetId == "55" and meta[1].Title == "Theme" and meta[1].Duration == 90 and meta[1].AudioType == Enum.AudioSubType.Music)
        assert(meta[2].AssetId == "56" and meta[2].Title == nil)
        local many = {}
        for i = 1, 31 do table.insert(many, i) end
        assert(not pcall(assets.GetAudioMetadataAsync, assets, many))
        -- Packages.
        headless.packages = { [9] = { 101, 102 } }
        assert(table.concat(assets:GetAssetIdsForPackageAsync(9), ",") == "101,102")
        assert(not pcall(assets.GetAssetIdsForPackageAsync, assets, 10))
        -- Asset versions.
        local old, new = Instance.new("Model"), Instance.new("Model")
        old.Name, new.Name = "Old", "New"
        headless.assets = { [500] = new }
        headless.assetVersions = { [500] = { { Id = 1, Model = old }, 2 } }
        assert(insert:GetLatestAssetVersionAsync(500) == 2)
        assert(insert:LoadAssetVersion(1).Name == "Old" and insert:LoadAssetVersion(2).Name == "New")
        assert(insert:LoadAssetVersion(2) ~= new)
        assert(not pcall(insert.LoadAssetVersion, insert, 3))
        assert(not pcall(insert.GetLatestAssetVersionAsync, insert, 501))
    "#,
        ],
        0,
    );
}

#[test]
fn group_membership_and_roles_come_from_fixtures() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local groups = game:GetService("GroupService")
        headless.groups = {
            [7] = {
                Name = "Builders",
                Owner = { Name = "Ada", Id = 1 },
                EmblemId = 55,
                primary = 1,
                Roles = {
                    { Name = "Guest", Rank = 0 },
                    { Name = "Owner", Rank = 255 },
                    { Name = "Member", Rank = 1 },
                    { Name = "Moderator", Rank = 100, Id = 9001 },
                },
                members = { [1] = 255, [2] = { 1, 100 } },
            },
        }
        headless.ranks = { ["1:9"] = 3 }
        local a, b = game.Players.Player1, game.Players.Player2
        local start = os.clock()
        assert(a:IsInGroupAsync(7) and os.clock() > start, "lookups yield")
        assert(a:GetRankInGroupAsync(7) == 255 and a:GetRoleInGroupAsync(7) == "Owner")
        assert(b:GetRankInGroupAsync(7) == 100 and b:GetRoleInGroupAsync(7) == "Moderator")
        assert(not a:IsInGroupAsync(8) and a:GetRoleInGroupAsync(8) == "Guest" and a:GetRankInGroupAsync(8) == 0)
        assert(a:IsInGroupAsync(9) and a:GetRankInGroup(9) == 3 and a:IsInGroup(7))
        local info = groups:GetGroupInfoAsync(7)
        assert(info.Name == "Builders" and info.Id == 7 and info.Owner.Id == 1 and info.Description == "")
        assert(#info.Roles == 4 and info.Roles[1].Rank == 0 and info.Roles[4].Name == "Owner")
        assert(info.EmblemUrl == "http://www.roblox.com/asset/?id=55")
        local ok, err = pcall(groups.GetGroupInfoAsync, groups, 99)
        assert(not ok and err:find("Missing group fixture 99") and headless.status().limits.missingGroup == 1, err)
        local list = groups:GetGroupsAsync(1)
        assert(#list == 1 and list[1].Id == 7 and list[1].Role == "Owner" and list[1].IsPrimary and not list[1].IsInClan)
        assert(not groups:GetGroupsAsync(2)[1].IsPrimary and #groups:GetGroupsAsync(3) == 0)
        local roles = groups:GetRolesInGroupAsync(2, 7)
        assert(roles.IsMember and #roles.Roles == 2 and roles.Roles[1].Id == 9001 and roles.Roles[2].Name == "Member")
        roles = groups:GetRolesInGroupAsync(3, 7)
        assert(not roles.IsMember and #roles.Roles == 0)
        assert(headless.client(b, "return game.Players.LocalPlayer:IsInGroupAsync(7)"))
    "#,
        ],
        0,
    );
}

#[test]
fn verified_players_and_profile_configurations_come_from_fixtures() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local players = game:GetService("Players")
        local a, b = players:GetPlayers()[1], players:GetPlayers()[2]
        headless.verified = { [a.UserId] = Enum.VerifiedLevel.High, [b.UserId] = Enum.VerifiedLevel.Low }
        assert(not a:IsVerified(), "always false in Studio")
        headless.studio = false
        assert(a:IsVerified() and a:IsVerified(Enum.VerifiedLevel.High) and a:IsVerified("Low"))
        assert(b:IsVerified() and not b:IsVerified(Enum.VerifiedLevel.High) and not b:IsVerified(1))
        headless.verified[b.UserId] = nil
        assert(not b:IsVerified())
        assert(not pcall(a.IsVerified, a, Enum.KeyCode.A) and not pcall(a.IsVerified, a, "Medium"))
        assert(not headless.client(a, [[local me = game.Players.LocalPlayer return pcall(me.IsVerified, me)]]))
        headless.profiles = { [7] = { BackgroundAssetId = 123, FrameAssetId = 456, Other = 1 } }
        local before = os.clock()
        local profile = players:GetProfileConfigurationFromUserIdAsync(7)
        assert(os.clock() > before and profile.BackgroundAssetId == 123 and profile.FrameAssetId == 456 and profile.Other == nil)
        profile.BackgroundAssetId = 0
        assert(players:GetProfileConfigurationFromUserIdAsync(7).BackgroundAssetId == 123)
        assert(next(players:GetProfileConfigurationFromUserIdAsync(a.UserId)) == nil)
        assert(players:GetProfileConfigurationFromUserIdAsync(a.User) ~= nil)
        assert(not pcall(players.GetProfileConfigurationFromUserIdAsync, players, "x"))
        assert(not headless.client(a, [[local p = game.Players return pcall(p.GetProfileConfigurationFromUserIdAsync, p, 7)]]))
    "#,
        ],
        0,
    );
}

#[test]
fn player_camera_and_movement_settings_come_from_starter_player() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local players = game:GetService("Players")
        local starter = game:GetService("StarterPlayer")
        local p = players:GetPlayers()[1]
        assert(p.CameraMode == starter.CameraMode and p.CameraMaxZoomDistance == starter.CameraMaxZoomDistance)
        assert(p.CameraMinZoomDistance == starter.CameraMinZoomDistance)
        assert(p.DevComputerCameraMode == starter.DevComputerCameraMovementMode)
        assert(p.DevTouchCameraMode == starter.DevTouchCameraMovementMode)
        assert(p.DevComputerMovementMode == starter.DevComputerMovementMode and p.DevTouchMovementMode == starter.DevTouchMovementMode)
        assert(p.DevCameraOcclusionMode == starter.DevCameraOcclusionMode and p.DevEnableMouseLock == starter.EnableMouseLockOption)
        assert(p.AutoJumpEnabled == starter.AutoJumpEnabled and p.HealthDisplayDistance == starter.HealthDisplayDistance)
        assert(p.NameDisplayDistance == starter.NameDisplayDistance and p.CanLoadCharacterAppearance == starter.LoadCharacterAppearance)
        assert(p.CharacterAppearanceId == p.UserId)

        -- StarterPlayer gives the values a player starts with when joining.
        starter.CameraMaxZoomDistance = 50
        starter.CameraMode = Enum.CameraMode.LockFirstPerson
        local late = headless.join(9)
        assert(late.CameraMaxZoomDistance == 50 and late.CameraMode == Enum.CameraMode.LockFirstPerson)
        assert(p.CameraMaxZoomDistance == 400 and p.CameraMode == Enum.CameraMode.Classic)

        -- A zoom limit set past the other takes the other's value.
        p.CameraMaxZoomDistance = 0.1
        assert(p.CameraMaxZoomDistance == p.CameraMinZoomDistance)
        p.CameraMaxZoomDistance = 30
        p.CameraMinZoomDistance = 40
        assert(p.CameraMinZoomDistance == 30)
        p.CameraMode = "LockFirstPerson"
        assert(p.CameraMode == Enum.CameraMode.LockFirstPerson)
        p.DevComputerMovementMode = 1
        assert(p.DevComputerMovementMode == Enum.DevComputerMovementMode.KeyboardMouse)
        local ok, err = pcall(function() p.CameraMode = "Sideways" end)
        assert(not ok and err:find('Invalid value "Sideways" for enum CameraMode'), err)
        p.DevEnableMouseLock = 0
        assert(p.DevEnableMouseLock == true)
        local changes = 0
        p:GetPropertyChangedSignal("HealthDisplayDistance"):Connect(function() changes += 1 end)
        p.HealthDisplayDistance = 0
        assert(changes == 1)

        -- Server values reach the player's client.
        headless.sync()
        assert(headless.client(p, [[
            local me = game.Players.LocalPlayer
            return me.CameraMode == Enum.CameraMode.LockFirstPerson and me.CameraMaxZoomDistance == 30 and me.HealthDisplayDistance == 0
        ]]))

        -- Characters take CharacterAppearanceId's avatar unless appearance loading is off.
        headless.avatars = { [42] = { Shirt = 7 } }
        p.CharacterAppearanceId = 42
        p:LoadCharacter()
        assert(p.Character.Humanoid:GetAppliedDescription().Shirt == 7)
        p.CanLoadCharacterAppearance = false
        p:LoadCharacter()
        assert(p.Character.Humanoid:GetAppliedDescription().Shirt == 0)
    "#,
        ],
        0,
    );
}

#[test]
fn the_default_camera_follows_the_local_character() {
    let root = tempfile::tempdir().unwrap();
    let project = r#"{"name":"camera","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[200,1,200],"Position":[0,-0.5,0]}}}}}"#;
    fs::write(root.path().join("default.project.json"), project).unwrap();
    fs::write(
        root.path().join("Server.server.luau"),
        "workspace.CurrentCamera.Name = 'ServerCamera'",
    )
    .unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        -- The engine makes the client's own camera Custom and points it at the
        -- character's Humanoid; the camera starts 12.5 studs behind, 15 degrees down.
        assert(headless.client(p, [[
            local cam = workspace.CurrentCamera
            local humanoid = game.Players.LocalPlayer.Character.Humanoid
            local root = humanoid.RootPart
            assert(cam.CameraType == Enum.CameraType.Custom and cam.CameraSubject == humanoid)
            assert(cam.Name == "Camera" and workspace:FindFirstChild("ServerCamera") == nil)
            local focus = root.Position + Vector3.new(0, 1.5, 0)
            assert((cam.Focus.Position - focus).Magnitude < 1e-3)
            local look = (root.CFrame * CFrame.fromOrientation(math.rad(-15), 0, 0)).LookVector
            assert((cam.CFrame.LookVector - look).Magnitude < 1e-3)
            assert(math.abs((cam.CFrame.Position - focus).Magnitude - 12.5) < 1e-3)
            local mouse = game.Players.LocalPlayer:GetMouse()
            assert((mouse.Origin.Position - cam.CFrame.Position).Magnitude < 1e-3)
            cam.CameraSubject = nil
            assert(cam.CameraSubject == humanoid)
            -- Render step bindings run by priority, around the camera's.
            _G.seen, _G.look = {}, cam.CFrame.LookVector
            local run = game:GetService("RunService")
            run:BindToRenderStep("late", Enum.RenderPriority.Camera.Value + 1, function()
                table.insert(_G.seen, (cam.Focus.Position - root.Position).Magnitude)
            end)
            run:BindToRenderStep("early", Enum.RenderPriority.First.Value, function()
                table.insert(_G.seen, "early")
            end)
            return true
        ]]))
        -- It follows the subject, keeping its heading, and takes the zoom limits.
        p.Character:PivotTo(p.Character:GetPivot() + Vector3.new(30, 0, 0))
        task.wait(0.2)
        assert(headless.client(p, [[
            local cam = workspace.CurrentCamera
            local root = game.Players.LocalPlayer.Character.HumanoidRootPart
            assert(_G.seen[1] == "early" and math.abs(_G.seen[2] - 1.5) < 1e-3, tostring(_G.seen[2]))
            assert(math.abs((cam.Focus.Position - root.Position).Magnitude - 1.5) < 1e-3)
            assert((cam.CFrame.LookVector - _G.look).Magnitude < 1e-3)
            return true
        ]]))
        p.CameraMaxZoomDistance = 8
        task.wait(0.2)
        assert(headless.client(p, [[
            local cam = workspace.CurrentCamera
            return math.abs((cam.CFrame.Position - cam.Focus.Position).Magnitude - 8) < 1e-3
        ]]))
        -- First person eases in on the zoom spring.
        p.CameraMode = Enum.CameraMode.LockFirstPerson
        task.wait(0.5)
        assert(headless.client(p, [[
            local cam = workspace.CurrentCamera
            return math.abs((cam.CFrame.Position - cam.Focus.Position).Magnitude - 0.5) < 1e-3
        ]]))
        p.CameraMode = Enum.CameraMode.Classic
        p.CameraMaxZoomDistance = 400
        -- A respawn points the camera at the new Humanoid and resets the angle.
        p:LoadCharacter()
        p.Character:PivotTo(CFrame.new(0, 3, 50) * CFrame.Angles(0, math.rad(90), 0))
        task.wait(0.2)
        assert(headless.client(p, [[
            local cam = workspace.CurrentCamera
            local humanoid = game.Players.LocalPlayer.Character.Humanoid
            assert(cam.CameraSubject == humanoid)
            local look = (humanoid.RootPart.CFrame * CFrame.fromOrientation(math.rad(-15), 0, 0)).LookVector
            assert((cam.CFrame.LookVector - look).Magnitude < 0.05, tostring(cam.CFrame.LookVector))
            -- A Scriptable camera stays where scripts put it.
            cam.CameraType = Enum.CameraType.Scriptable
            cam.CFrame = CFrame.new(1, 2, 3)
            task.wait(0.1)
            return cam.CFrame == CFrame.new(1, 2, 3)
        ]]))
    "#,
        ],
        0,
    );
    // A game's own CameraScript replaces the default camera; the engine still sets
    // the camera's type and subject.
    let scripts = root.path().join("StarterPlayerScripts");
    fs::create_dir(&scripts).unwrap();
    fs::write(scripts.join("CameraScript.client.luau"), "").unwrap();
    fs::write(
        root.path().join("default.project.json"),
        project.replace(
            r#""ServerScriptService""#,
            r#""StarterPlayer":{"StarterPlayerScripts":{"$path":"StarterPlayerScripts"}},"ServerScriptService""#,
        ),
    )
    .unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        assert(headless.client(p, [[
            local cam = workspace.CurrentCamera
            assert(cam.CameraType == Enum.CameraType.Custom and cam.CameraSubject == game.Players.LocalPlayer.Character.Humanoid)
            local start = cam.CFrame
            task.wait(0.1)
            return cam.CFrame == start and start.Position == Vector3.new(0, 20, 20)
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn clients_set_their_own_characters_movement_properties() {
    run(
        &[
            "--empty",
            "--clients",
            "2",
            "-e",
            r#"
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position = true, Vector3.new(400, 1, 400), Vector3.new(0, -0.5, 0)
        floor.Parent = workspace
        local p1, p2 = game.Players.Player1, game.Players.Player2
        p1:LoadCharacter() p2:LoadCharacter()
        p1.Character:PivotTo(CFrame.new(0, 3, 0)) p2.Character:PivotTo(CFrame.new(40, 3, 0))
        task.wait(0.5)
        local h1, r1 = p1.Character.Humanoid, p1.Character.HumanoidRootPart
        local function walked(h, root)
            local start = root.Position
            h:Move(Vector3.new(0, 0, -1))
            task.wait(1)
            h:Move(Vector3.zero)
            task.wait(0.3)
            return ((root.Position - start) * Vector3.new(1, 0, 1)).Magnitude
        end
        -- A LocalScript's sprint changes how fast its own character walks; the server
        -- still reads its own value.
        headless.client(p1, [[game.Players.LocalPlayer.Character.Humanoid.WalkSpeed = 32]])
        task.wait(0.1)
        local fast = walked(h1, r1)
        assert(fast > 29 and fast < 34, fast)
        assert(h1.WalkSpeed == 16)
        -- Another client's write to that character changes nothing.
        headless.client(p2, [[game.Players.Player1.Character.Humanoid.WalkSpeed = 2]])
        task.wait(0.1)
        fast = walked(h1, r1)
        assert(fast > 29, fast)
        -- A server write replicates to the owner, which then moves by it.
        h1.WalkSpeed = 8
        task.wait(0.1)
        local slow = walked(h1, r1)
        assert(slow > 6 and slow < 9, slow)
        -- The owner's jump settings and AutoRotate apply too.
        headless.client(p1, [[
            local h = game.Players.LocalPlayer.Character.Humanoid
            h.UseJumpPower, h.JumpHeight, h.AutoRotate = false, 15, false
        ]])
        task.wait(0.1)
        local ground, peak = r1.Position.Y, r1.Position.Y
        local watch = game:GetService("RunService").Heartbeat:Connect(function() peak = math.max(peak, r1.Position.Y) end)
        h1.Jump = true
        task.wait(1.5)
        watch:Disconnect()
        assert(math.abs(peak - ground - 15) < 0.2, peak - ground)
        local facing = r1.CFrame.LookVector
        h1:Move(Vector3.new(1, 0, 0))
        task.wait(0.5)
        h1:Move(Vector3.zero)
        assert((r1.CFrame.LookVector - facing).Magnitude < 1e-3)
        -- Under Server Authority the server's values move it.
        workspace.AuthorityMode = Enum.AuthorityMode.Server
        task.wait(0.1)
        slow = walked(h1, r1)
        assert(slow > 6 and slow < 9, slow)
    "#,
        ],
        0,
    );
}

#[test]
fn owning_clients_move_their_characters() {
    run(
        &[
            "--empty",
            "--clients",
            "2",
            "-e",
            r#"
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position = true, Vector3.new(400, 1, 400), Vector3.new(0, -0.5, 0)
        floor.Parent = workspace
        local p1, p2 = game.Players.Player1, game.Players.Player2
        p1:LoadCharacter() p2:LoadCharacter()
        p1.Character:PivotTo(CFrame.new(0, 3, 0)) p2.Character:PivotTo(CFrame.new(40, 3, 0))
        task.wait(0.5)
        local r1, r2 = p1.Character.HumanoidRootPart, p2.Character.HumanoidRootPart
        local start = r1.Position
        -- The owning client walks its character, relative to its own camera.
        headless.client(p1, [[
            local cam = workspace.CurrentCamera
            cam.CameraType = Enum.CameraType.Scriptable
            cam.CFrame = CFrame.lookAt(Vector3.new(0, 5, 0), Vector3.new(10, 5, 0))
            game.Players.LocalPlayer.Character.Humanoid:Move(Vector3.new(0, 0, -1), true)
        ]])
        task.wait(1)
        assert(r1.Position.X - start.X > 10 and math.abs(r1.Position.Z - start.Z) < 0.5, tostring(r1.Position))
        assert(headless.client(p1, [[
            local h = game.Players.LocalPlayer.Character.Humanoid
            return h.MoveDirection.X > 0.99 and h:GetState() == Enum.HumanoidStateType.Running
        ]]))
        headless.client(p1, [[game.Players.LocalPlayer:Move(Vector3.zero)]])
        task.wait(0.5)
        local stopped = r1.Position
        task.wait(0.2)
        assert((r1.Position - stopped).Magnitude < 0.05, tostring(r1.Position))
        -- MoveTo walks it to a point, and Jump jumps.
        local finished
        p1.Character.Humanoid.MoveToFinished:Connect(function(reached) finished = reached end)
        headless.client(p1, [[game.Players.LocalPlayer.Character.Humanoid:MoveTo(Vector3.new(0, 3, 10))]])
        task.wait(2)
        assert(finished == true and math.abs(r1.Position.Z - 10) < 1 and math.abs(r1.Position.X) < 1, tostring(r1.Position))
        local ground = r1.Position.Y
        headless.client(p1, [[game.Players.LocalPlayer.Character.Humanoid.Jump = true]])
        task.wait(0.2)
        assert(r1.Position.Y > ground + 2, tostring(r1.Position))
        assert(headless.client(p1, [[return game.Players.LocalPlayer.Character.Humanoid:GetState() ~= Enum.HumanoidStateType.Running]]))
        task.wait(1)
        -- A client cannot move another player's character.
        local at = r2.Position
        headless.client(p1, [[
            local h = game.Players.Player2.Character.Humanoid
            h:Move(Vector3.new(1, 0, 0))
            h:MoveTo(Vector3.new(60, 3, 0))
            h.Jump = true
        ]])
        task.wait(0.5)
        assert((r2.Position - at).Magnitude < 0.05, tostring(r2.Position))
    "#,
        ],
        0,
    );
}

#[test]
fn the_left_thumbstick_walks_the_local_character() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"controls","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[400,1,400],"Position":[0,-0.5,0]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        local root = p.Character.HumanoidRootPart
        local K = Enum.KeyCode
        local function preferred()
            return headless.client(p, [[return game:GetService("UserInputService").PreferredInput]])
        end
        local function tilt(at, seconds, pad)
            local start = root.Position
            headless.thumbstick(p, K.Thumbstick1, at, pad)
            task.wait(seconds or 0.5)
            headless.thumbstick(p, K.Thumbstick1, Vector2.zero, pad)
            task.wait(0.4)
            return (root.Position - start) * Vector3.new(1, 0, 1)
        end
        assert(preferred() == Enum.PreferredInput.KeyboardAndMouse)
        -- Using a gamepad makes it the preferred input, and the gamepad controls
        -- walk the character relative to the camera, at the stick's tilt.
        local moved = tilt(Vector2.new(0, 1))
        assert(preferred() == Enum.PreferredInput.Gamepad)
        assert(moved.Z < -6 and math.abs(moved.X) < 0.1, tostring(moved))
        local full = moved.Magnitude
        moved = tilt(Vector2.new(0.5, 0))
        assert(moved.X > 0 and math.abs(moved.Magnitude - full / 2) < 1, tostring(moved))
        assert(tilt(Vector2.new(0.15, 0)).Magnitude < 0.05)
        assert(headless.client(p, [[
            local cas = game:GetService("ContextActionService")
            return cas:GetBoundActionInfo("moveThumbstick").priorityLevel == 2000
                and cas:GetBoundActionInfo("jumpAction").priorityLevel == 2000
        ]]))
        -- ButtonA jumps while held.
        local ground = root.Position.Y
        headless.key(p, K.ButtonA, true)
        task.wait(0.15)
        headless.key(p, K.ButtonA, false)
        assert(root.Position.Y > ground + 2, tostring(root.Position))
        task.wait(1)
        -- Only the lowest-numbered connected gamepad walks it.
        assert(tilt(Vector2.new(0, 1), 0.5, Enum.UserInputType.Gamepad2).Magnitude < 0.05)
        -- The keyboard takes over once it is used, and the gamepad actions go.
        headless.key(p, K.W, true)
        task.wait(0.3)
        headless.key(p, K.W, false)
        task.wait(0.5)
        assert(preferred() == Enum.PreferredInput.KeyboardAndMouse)
        assert(headless.client(p, [[
            return next(game:GetService("ContextActionService"):GetBoundActionInfo("moveThumbstick")) == nil
        ]]))
        -- A developer movement mode other than UserChoice keeps the keyboard controls.
        p.DevComputerMovementMode = Enum.DevComputerMovementMode.KeyboardMouse
        task.wait(0.1)
        assert(tilt(Vector2.new(0, 1)).Magnitude < 0.05)
        assert(preferred() == Enum.PreferredInput.Gamepad)
    "#,
        ],
        0,
    );
}

#[test]
fn the_default_camera_turns_and_zooms_with_input() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"camera","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[200,1,200],"Position":[0,-0.5,0]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        local K, M = Enum.KeyCode, Enum.UserInputType.MouseButton2
        local function view()
            return headless.client(p, [[
                local cam = workspace.CurrentCamera
                local look = cam.CFrame.LookVector
                local input = game:GetService("UserInputService")
                return math.deg(math.atan2(-look.X, -look.Z)), math.deg(math.asin(look.Y)),
                    (cam.CFrame.Position - cam.Focus.Position).Magnitude, input.MouseBehavior,
                    UserSettings():GetService("UserGameSettings").RotationType
            ]])
        end
        local function near(a, b, eps)
            return math.abs(a - b) < (eps or 0.5)
        end
        local yaw, pitch, zoom = view()
        assert(near(yaw, 0) and near(pitch, -15) and near(zoom, 12.5, 1e-3))
        -- Left and Right turn the camera at 120 degrees a second.
        headless.key(p, K.Left, true)
        task.wait(0.5)
        headless.key(p, K.Left, false)
        task.wait(0.1)
        yaw = view()
        assert(near(yaw, 60, 3), yaw)
        headless.key(p, K.Right, true)
        task.wait(0.5)
        headless.key(p, K.Right, false)
        task.wait(0.1)
        yaw = view()
        assert(near(yaw, 0, 3), yaw)
        -- A free cursor's movement turns nothing and reports no delta.
        headless.moveMouse(p, Vector2.new(400, 300))
        task.wait(0.1)
        yaw, pitch = view()
        assert(near(yaw, 0, 3) and near(pitch, -15))
        -- Holding the right button locks the cursor in place; its movement turns the
        -- camera half a degree a pixel across and 0.385 down.
        headless.key(p, M, true)
        task.wait(0.05)
        local _, _, _, behavior = view()
        assert(behavior == Enum.MouseBehavior.LockCurrentPosition, tostring(behavior))
        local before = yaw
        headless.moveMouse(p, Vector2.new(440, 320))
        assert(headless.mouseLocation == Vector2.new(400, 300))
        assert(headless.client(p, [[return game:GetService("UserInputService"):GetMouseDelta()]]) == Vector2.new(40, 20))
        task.wait(0.05)
        yaw, pitch = view()
        assert(near(yaw, before - 20) and near(pitch, -15 - 7.7), `{yaw} {pitch}`)
        -- Pitch stays within 80 degrees.
        headless.moveMouse(p, Vector2.new(400, 600))
        task.wait(0.05)
        yaw, pitch = view()
        assert(near(pitch, -80, 0.01), pitch)
        headless.key(p, M, false)
        task.wait(0.05)
        _, _, _, behavior = view()
        assert(behavior == Enum.MouseBehavior.Default)
        -- The wheel zooms a stud a notch, scaled with the distance, easing on a spring.
        headless.wheel(p, 1)
        task.wait(0.05)
        _, _, zoom = view()
        assert(zoom > 7.8 and zoom < 12.4, zoom)
        task.wait(1)
        _, _, zoom = view()
        assert(near(zoom, 11.5 / 1.5, 1e-3), zoom)
        headless.wheel(p, -1)
        task.wait(1)
        _, _, zoom = view()
        assert(near(zoom, 12.5, 1e-3), zoom)
        -- O zooms out and I in, every frame they are held, within the zoom limits.
        p.CameraMaxZoomDistance = 30
        headless.key(p, K.O, true)
        task.wait(1)
        headless.key(p, K.O, false)
        task.wait(1)
        _, _, zoom = view()
        assert(near(zoom, 30, 1e-3), zoom)
        headless.key(p, K.I, true)
        task.wait(2)
        headless.key(p, K.I, false)
        task.wait(1)
        -- Below a stud is first person: the cursor locks at the center and the
        -- character turns with the camera.
        local _, _, closest, centered, rotation = view()
        assert(near(closest, 0.5, 1e-3), closest)
        assert(centered == Enum.MouseBehavior.LockCenter and rotation == Enum.RotationType.CameraRelative)
        headless.wheel(p, -3)
        task.wait(1)
        _, _, zoom, behavior, rotation = view()
        assert(zoom > 1 and behavior == Enum.MouseBehavior.Default and rotation == Enum.RotationType.MovementRelative, zoom)
        -- The right thumbstick turns the camera past its dead zone, at up to 240 degrees
        -- a second, and ButtonR3 steps the zoom through 20, 10 and 0 studs.
        before = view()
        headless.thumbstick(p, K.Thumbstick2, Vector2.new(0.05, 0))
        task.wait(0.5)
        yaw = view()
        assert(near(yaw, before, 0.01), yaw)
        headless.thumbstick(p, K.Thumbstick2, Vector2.new(1, 0))
        task.wait(0.5)
        headless.thumbstick(p, K.Thumbstick2, Vector2.zero)
        task.wait(0.05)
        yaw = view()
        assert(near((before - yaw) % 360, 120, 5), `{before} {yaw}`)
        p.CameraMaxZoomDistance = 400
        headless.key(p, K.ButtonR3, true)
        headless.key(p, K.ButtonR3, false)
        task.wait(1)
        _, _, zoom = view()
        assert(near(zoom, 20, 1e-3), zoom)
        headless.key(p, K.ButtonR3, true)
        headless.key(p, K.ButtonR3, false)
        task.wait(1)
        _, _, zoom = view()
        assert(near(zoom, 10, 1e-3), zoom)
        -- A trackpad pan turns the camera 7 degrees a pixel.
        before = view()
        headless.trackpad(p, Vector2.new(2, 0), 0)
        task.wait(0.05)
        yaw = view()
        assert(near((before - yaw) % 360, 14), `{before} {yaw}`)
        -- A game action above Medium priority that sinks Left keeps it from the camera,
        -- and a Scriptable camera unbinds the camera's actions.
        assert(headless.client(p, [[
            local cas = game:GetService("ContextActionService")
            cas:BindActionAtPriority("Block", function() return Enum.ContextActionResult.Sink end, false, 3000, Enum.KeyCode.Left)
            return cas:GetBoundActionInfo("RbxCameraKeypress").priorityLevel == 2000
        ]]))
        before = view()
        headless.key(p, K.Left, true)
        task.wait(0.3)
        headless.key(p, K.Left, false)
        yaw = view()
        assert(near(yaw, before, 0.01), yaw)
        assert(headless.client(p, [[
            local cas = game:GetService("ContextActionService")
            workspace.CurrentCamera.CameraType = Enum.CameraType.Scriptable
            task.wait(0.05)
            return next(cas:GetBoundActionInfo("RbxCameraKeypress")) == nil
        ]]))
        assert(not pcall(headless.thumbstick, p, K.ButtonA, Vector2.zero))
        assert(not pcall(headless.thumbstick, p, K.Thumbstick1, Vector2.new(2, 0)))
    "#,
        ],
        0,
    );
}

#[test]
fn touch_drags_and_pinches_turn_and_zoom_the_default_camera() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"camera","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[200,1,200],"Position":[0,-0.5,0]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        local function view()
            return headless.client(p, [[
                local cam = workspace.CurrentCamera
                local look = cam.CFrame.LookVector
                return math.deg(math.atan2(-look.X, -look.Z)), math.deg(math.asin(look.Y)),
                    (cam.CFrame.Position - cam.Focus.Position).Magnitude
            ]])
        end
        local function touch(id, state, x, y)
            headless.client(p, `_G.touch:SendTouch({id}, Enum.UserInputState.{state}, Vector2.new({x}, {y}))`)
            task.wait(0.05)
        end
        headless.client(p, [[_G.touch = game:GetService("UserInputService"):CreateVirtualInput()]])
        -- One finger dragged 60 pixels across turns the camera 60 degrees.
        touch(1, "Begin", 600, 300)
        touch(1, "Change", 660, 300)
        touch(1, "End", 660, 300)
        local yaw, pitch = view()
        assert(math.abs(yaw + 60) < 0.5 and math.abs(pitch + 15) < 0.01, `{yaw} {pitch}`)
        -- Dragging down turns it less as it looks further down: 40 pixels give 21
        -- degrees here, rather than 26.
        touch(1, "Begin", 600, 300)
        touch(1, "Change", 600, 340)
        touch(1, "End", 600, 340)
        local _, lower = view()
        assert(math.abs(lower - pitch + 21.2) < 0.3, lower)
        -- Two fingers spreading apart zoom it in, 0.04 a pixel scaled with the distance,
        -- and do not turn it.
        yaw = view()
        touch(1, "Begin", 500, 300)
        touch(2, "Begin", 700, 300)
        touch(2, "Change", 800, 300)
        touch(2, "Change", 900, 300)
        touch(1, "End", 500, 300)
        touch(2, "End", 900, 300)
        task.wait(1)
        local after, _, zoom = view()
        assert(math.abs(zoom - 8.5 / 3) < 0.01 and math.abs(after - yaw) < 0.01, `{zoom} {after}`)
        -- A finger that lands on a GUI button does not turn the camera.
        headless.client(p, [[
            local gui = Instance.new("ScreenGui")
            local button = Instance.new("TextButton")
            button.Size, button.Position = UDim2.fromOffset(200, 200), UDim2.fromOffset(0, 0)
            button.Parent = gui
            gui.Parent = game.Players.LocalPlayer.PlayerGui
        ]])
        yaw = view()
        touch(3, "Begin", 100, 120)
        touch(3, "Change", 160, 120)
        touch(3, "End", 160, 120)
        assert(math.abs(view() - yaw) < 0.01)
    "#,
        ],
        0,
    );
}

#[test]
fn the_default_camera_keeps_parts_from_hiding_the_character() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"camera","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[200,1,200],"Position":[0,-0.5,0]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        local root = p.Character.HumanoidRootPart
        local function distance()
            return headless.client(p, [[
                local cam = workspace.CurrentCamera
                return (cam.CFrame.Position - cam.Focus.Position).Magnitude, cam.CFrame.Position
            ]])
        end
        local function part(size, offset)
            local new = Instance.new("Part")
            new.Anchored, new.Size, new.Position = true, size, root.Position + offset
            new.Parent = workspace
            return new
        end
        assert(math.abs(distance() - 12.5) < 1e-3)
        -- With Zoom, a wall between the camera and the character brings the camera in
        -- front of it at once, its near plane at the wall.
        local wall = part(Vector3.new(40, 40, 1), Vector3.new(0, 0, 6))
        task.wait(0.1)
        local close, at = distance()
        assert(close > 5.5 and close < 6.5 and at.Z < root.Position.Z + 6.5, close)
        -- See-through and non-colliding walls do not.
        wall.Transparency = 0.5
        task.wait(1)
        assert(math.abs(distance() - 12.5) < 1e-3)
        wall.Transparency, wall.CanCollide = 0, false
        task.wait(1)
        assert(math.abs(distance() - 12.5) < 1e-3)
        -- Once the wall goes the camera eases back out.
        wall.CanCollide = true
        task.wait(0.1)
        assert(distance() < 6.5)
        wall.Parent = nil
        task.wait(0.05)
        local easing = distance()
        assert(easing > 7 and easing < 12, easing)
        task.wait(1)
        local _, behind = distance()
        assert(math.abs(distance() - 12.5) < 1e-3)
        -- The camera never sits inside a part, even one that hides nothing.
        local box = part(Vector3.new(4, 4, 4), behind - root.Position)
        task.wait(0.1)
        local inBox = distance()
        assert(inBox > 9 and inBox < 11.5, inBox)
        box:Destroy()
        task.wait(1)
        -- A pole too thin to hide the view leaves the camera where it is.
        local pole = part(Vector3.new(0.3, 40, 0.3), Vector3.new(0, 0, 6))
        task.wait(0.2)
        assert(math.abs(distance() - 12.5) < 1e-3)
        pole:Destroy()
        -- With Invisicam the camera stays put and the wall and its decal fade, each to
        -- 0.794 as one of three layers (glass included) in front of the character;
        -- glass already that clear is left alone.
        p.DevCameraOcclusionMode = Enum.DevCameraOcclusionMode.Invisicam
        wall.Name, wall.Parent = "Wall", workspace
        Instance.new("Decal").Parent = wall
        local glass = part(Vector3.new(40, 40, 1), Vector3.new(0, 0, 8))
        glass.Name, glass.Transparency = "Glass", 0.9
        task.wait(0.2)
        assert(math.abs(distance() - 12.5) < 1e-3)
        assert(headless.client(p, [[
            local wall, glass = workspace.Wall, workspace.Glass
            local layer = (0.375 + 0.375 / 3) ^ (1 / 3)
            assert(math.abs(wall.LocalTransparencyModifier - layer) < 1e-3, wall.LocalTransparencyModifier)
            assert(math.abs(wall.Decal.LocalTransparencyModifier - layer) < 1e-3)
            return glass.LocalTransparencyModifier == 0
        ]]))
        -- Out of the way, each gets its own modifier back.
        wall.Position += Vector3.new(0, 0, 40)
        task.wait(0.2)
        assert(headless.client(p, [[
            return workspace.Wall.LocalTransparencyModifier == 0 and workspace.Wall.Decal.LocalTransparencyModifier == 0
        ]]))
        -- Leaving Invisicam restores what it faded.
        wall.Position -= Vector3.new(0, 0, 40)
        task.wait(0.2)
        assert(headless.client(p, [[return workspace.Wall.LocalTransparencyModifier > 0.7]]))
        p.DevCameraOcclusionMode = Enum.DevCameraOcclusionMode.Zoom
        task.wait(0.1)
        assert(headless.client(p, [[return workspace.Wall.LocalTransparencyModifier == 0]]))
        assert(distance() < 6.5)
    "#,
        ],
        0,
    );
}

#[test]
fn mouse_lock_puts_the_camera_over_the_shoulder() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"camera","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[200,1,200],"Position":[0,-0.5,0]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        local root = p.Character.HumanoidRootPart
        local function view()
            return headless.client(p, [[
                local cam = workspace.CurrentCamera
                local settings = UserSettings():GetService("UserGameSettings")
                return cam.Focus.Position, cam.CFrame, game:GetService("UserInputService").MouseBehavior,
                    settings.RotationType, game.Players.LocalPlayer:GetMouse().Icon
            ]])
        end
        local function shift()
            headless.key(p, Enum.KeyCode.LeftShift, true)
            headless.key(p, Enum.KeyCode.LeftShift, false)
            task.wait(0.1)
        end
        local focus, _, behavior = view()
        local centre = focus
        -- The user's ControlMode starts Classic, so Shift does nothing.
        shift()
        focus, _, behavior = view()
        assert((focus - centre).Magnitude < 1e-3 and behavior == Enum.MouseBehavior.Default)
        assert(headless.client(p, [[
            _G.processed = {}
            game:GetService("UserInputService").InputBegan:Connect(function(io, processed)
                if io.KeyCode == Enum.KeyCode.LeftShift then table.insert(_G.processed, processed) end
            end)
            UserSettings():GetService("UserGameSettings").ControlMode = Enum.ControlMode.MouseLockSwitch
            return next(game:GetService("ContextActionService"):GetBoundActionInfo("MouseLockSwitchAction")) == nil
        ]]))
        task.wait(0.05)
        -- With MouseLockSwitch, Shift locks the mouse at the center and moves the camera
        -- 1.75 studs to the right, and the character turns with the camera.
        shift()
        local cf, icon
        focus, cf, behavior, _, icon = view()
        assert(((focus - centre) - cf.RightVector * 1.75).Magnitude < 1e-3, tostring(focus - centre))
        assert(behavior == Enum.MouseBehavior.LockCenter and icon == "rbxasset://textures/MouseLockedCursor.png")
        assert(headless.client(p, [[
            local info = game:GetService("ContextActionService"):GetBoundActionInfo("MouseLockSwitchAction")
            return info.priorityLevel == 2000 and _G.processed[1] == true
        ]]))
        headless.moveMouse(p, Vector2.new(90, 0))
        task.wait(0.2)
        _, cf = view()
        local heading = cf.LookVector * Vector3.new(1, 0, 1)
        assert((heading.Unit - Vector3.new(1, 0, -1).Unit).Magnitude < 0.01, tostring(cf.LookVector))
        assert((root.CFrame.LookVector - heading.Unit).Magnitude < 0.01, tostring(root.CFrame.LookVector))
        -- The Humanoid's CameraOffset turns with the camera too.
        p.Character.Humanoid.CameraOffset = Vector3.new(0, 1, 0)
        task.wait(0.1)
        focus, cf = view()
        local base = root.Position + Vector3.new(0, 1.5, 0)
        assert(((focus - base) - cf.RightVector * 1.75 - cf.UpVector).Magnitude < 0.01, tostring(focus - base))
        p.Character.Humanoid.CameraOffset = Vector3.zero
        -- Shift again unlocks it.
        shift()
        local _, _, unlocked, rotation, plain = view()
        assert(unlocked == Enum.MouseBehavior.Default and rotation == Enum.RotationType.MovementRelative and plain == "")
        -- DevEnableMouseLock false unbinds the switch and releases a lock.
        shift()
        p.DevEnableMouseLock = false
        task.wait(0.1)
        _, _, behavior, rotation, icon = view()
        assert(behavior == Enum.MouseBehavior.Default and rotation == Enum.RotationType.MovementRelative and icon == "")
        assert(headless.client(p, [[
            return next(game:GetService("ContextActionService"):GetBoundActionInfo("MouseLockSwitchAction")) == nil
        ]]))
        -- A script's own CameraRelative also turns the character to the camera.
        headless.client(p, [[UserSettings():GetService("UserGameSettings").RotationType = Enum.RotationType.CameraRelative]])
        headless.key(p, Enum.KeyCode.Left, true)
        task.wait(0.375)
        headless.key(p, Enum.KeyCode.Left, false)
        task.wait(0.1)
        _, cf = view()
        heading = (cf.LookVector * Vector3.new(1, 0, 1)).Unit
        assert((root.CFrame.LookVector - heading).Magnitude < 0.01, tostring(root.CFrame.LookVector))
    "#,
        ],
        0,
    );
}

#[test]
fn other_camera_types_follow_roblox_camera_scripts() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"camera","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[400,1,400],"Position":[0,-0.5,0]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        local character = p.Character
        local root = character.HumanoidRootPart
        local function view()
            return headless.client(p, [[
                local cam = workspace.CurrentCamera
                return cam.CFrame, cam.Focus.Position
            ]])
        end
        local function setType(kind)
            headless.client(p, `workspace.CurrentCamera.CameraType = Enum.CameraType.{kind}`)
            task.wait(0.1)
        end
        local function yaw(cf)
            local look = cf.LookVector
            return math.deg(math.atan2(-look.X, -look.Z))
        end
        local function move(offset, turn)
            character:PivotTo(CFrame.new(root.Position + offset) * CFrame.Angles(0, math.rad(turn or 0), 0))
        end
        local function head()
            return root.Position + Vector3.new(0, 1.5, 0)
        end
        -- Track follows the subject like Custom, keeping the camera's heading.
        setType("Track")
        move(Vector3.new(10, 0, 0))
        task.wait(0.2)
        local cf, focus = view()
        assert((focus - head()).Magnitude < 1e-3 and math.abs(yaw(cf)) < 0.5, yaw(cf))
        -- Follow turns the camera toward the subject from where the camera was, once
        -- the user has not turned it for 2 seconds.
        setType("Follow")
        task.wait(2)
        move(Vector3.new(10, 0, 0))
        task.wait(0.5)
        cf = view()
        assert(yaw(cf) < -20, yaw(cf))
        -- So does Custom with the Follow movement mode; Classic keeps its heading.
        setType("Custom")
        p.DevComputerCameraMode = Enum.DevComputerCameraMovementMode.Classic
        task.wait(0.1)
        local before = yaw(view())
        move(Vector3.new(10, 0, 0))
        task.wait(0.5)
        assert(math.abs(yaw(view()) - before) < 0.5)
        p.DevComputerCameraMode = Enum.DevComputerCameraMovementMode.Follow
        task.wait(2.1)
        move(Vector3.new(10, 0, 0))
        task.wait(0.5)
        assert(yaw(view()) < before - 10, yaw(view()))
        -- Orbital keeps the camera 35 degrees up, starting with the camera to the -X
        -- and +Z of the subject; the keys turn it around, but never up or down.
        p.DevComputerCameraMode = Enum.DevComputerCameraMovementMode.UserChoice
        setType("Orbital")
        task.wait(0.5)
        cf, focus = view()
        local offset = cf.Position - focus
        assert(math.abs(offset.Magnitude - 12.5) < 0.01, offset.Magnitude)
        assert(math.abs(math.deg(math.asin(offset.Unit.Y)) - 35) < 0.1 and math.abs(offset.X + offset.Z) < 0.01, tostring(offset))
        assert(offset.X < 0)
        headless.key(p, Enum.KeyCode.Left, true)
        task.wait(0.25)
        headless.key(p, Enum.KeyCode.Left, false)
        task.wait(0.5)
        cf, focus = view()
        offset = cf.Position - focus
        assert(math.abs(math.deg(math.asin(offset.Unit.Y)) - 35) < 0.1 and math.abs(offset.X + offset.Z) > 3, tostring(offset))
        -- Custom with the Orbital movement mode uses the same camera.
        setType("Custom")
        p.DevComputerCameraMode = Enum.DevComputerCameraMovementMode.Orbital
        task.wait(0.5)
        cf, focus = view()
        assert(math.abs(math.deg(math.asin((cf.Position - focus).Unit.Y)) - 35) < 0.1)
        p.DevComputerCameraMode = Enum.DevComputerCameraMovementMode.UserChoice
        -- Attach keeps the camera behind the subject's heading.
        setType("Attach")
        move(Vector3.zero, 90)
        task.wait(0.5)
        cf, focus = view()
        assert(math.abs(yaw(cf) - 90) < 0.5 and math.abs((cf.Position - focus).Magnitude - 12.5) < 0.01, yaw(cf))
        assert((focus - head()).Magnitude < 1e-3)
        -- Watch keeps the camera where it is, looking at the subject. With Zoom the
        -- zoom spring then eases the distance, so check it with Invisicam, which leaves
        -- the camera where the camera type puts it.
        p.DevCameraOcclusionMode = Enum.DevCameraOcclusionMode.Invisicam
        setType("Watch")
        local still = view().Position
        move(Vector3.new(0, 0, -20))
        task.wait(0.5)
        cf, focus = view()
        assert((cf.Position - still).Magnitude < 0.05, tostring(cf.Position - still))
        assert((cf.LookVector - (head() - cf.Position).Unit).Magnitude < 1e-3)
        -- Fixed keeps the camera where it is and its focus, and the keys turn it.
        setType("Fixed")
        still = view().Position
        move(Vector3.new(30, 0, 0))
        task.wait(0.3)
        cf = view()
        assert((cf.Position - still).Magnitude < 0.05)
        before = yaw(cf)
        headless.key(p, Enum.KeyCode.Left, true)
        task.wait(0.25)
        headless.key(p, Enum.KeyCode.Left, false)
        task.wait(0.1)
        assert(math.abs(yaw(view()) - before - 30) < 2, yaw(view()))
    "#,
        ],
        0,
    );
}

#[test]
fn vehicle_seats_get_the_vehicle_camera() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"camera","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[400,1,400],"Position":[0,-0.5,0]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        p.Character:PivotTo(CFrame.new(60, 4, 60))
        -- A car 20 studs long: its bounding sphere has a radius of 10 around (0, 2, 0).
        local car = Instance.new("Model")
        car.Name = "Car"
        local seat = Instance.new("VehicleSeat")
        seat.Anchored, seat.Position, seat.Parent = true, Vector3.new(0, 3, 0), car
        for _, z in { 10, -10 } do
            local body = Instance.new("Part")
            body.Anchored, body.Size, body.Position, body.Parent = true, Vector3.new(2, 1, 2), Vector3.new(0, 2, z), car
            local weld = Instance.new("WeldConstraint")
            weld.Part0, weld.Part1, weld.Parent = seat, body, seat
        end
        car.Parent = workspace
        task.wait(0.1)
        local function view()
            return headless.client(p, [[
                local cam = workspace.CurrentCamera
                return cam.CFrame, cam.Focus.Position
            ]])
        end
        local function yaw(cf)
            local look = cf.LookVector
            return math.deg(math.atan2(-look.X, -look.Z))
        end
        headless.client(p, [[workspace.CurrentCamera.CameraSubject = workspace.Car.VehicleSeat]])
        task.wait(1.5)
        -- The camera sits 3 radii behind, 18 degrees down, focused 0.33 radii above
        -- the sphere's center.
        local cf, focus = view()
        assert((focus - Vector3.new(0, 5.3, 0)).Magnitude < 1e-3, tostring(focus))
        assert(math.abs((cf.Position - focus).Magnitude - 30) < 0.05, (cf.Position - focus).Magnitude)
        assert(math.abs(math.deg(math.asin(-cf.LookVector.Y)) - 18) < 0.1 and math.abs(yaw(cf)) < 0.1, tostring(cf.LookVector))
        -- The camera swings round behind the seat as it turns.
        seat.CFrame = CFrame.new(0, 3, 0) * CFrame.Angles(0, math.rad(90), 0)
        task.wait(0.2)
        local partway = yaw(view())
        assert(partway > 1 and partway < 80, partway)
        task.wait(4)
        assert(math.abs(yaw(view()) - 90) < 0.5, yaw(view()))
        -- Turning the camera keeps it turned while the car stands still.
        headless.key(p, Enum.KeyCode.Left, true)
        task.wait(0.25)
        headless.key(p, Enum.KeyCode.Left, false)
        task.wait(2)
        assert(math.abs(yaw(view()) - 120) < 1, yaw(view()))
        -- Driving forward faster than 32 studs a second brings it back behind the seat.
        -- The driver's client simulates its vehicle, so the speed is set there.
        headless.client(p, [[
            local seat = workspace.Car.VehicleSeat
            seat.AssemblyLinearVelocity = seat.CFrame.LookVector * 40
        ]])
        task.wait(4)
        assert(math.abs(yaw(view()) - 90) < 1, yaw(view()))
        -- ButtonR3 steps through 30, 15 and 0 studs.
        headless.key(p, Enum.KeyCode.ButtonR3, true)
        headless.key(p, Enum.KeyCode.ButtonR3, false)
        task.wait(1.5)
        cf, focus = view()
        assert(math.abs((cf.Position - focus).Magnitude - 15) < 0.05, (cf.Position - focus).Magnitude)
        -- With Invisicam the Classic camera follows the seat 5 studs up instead.
        p.DevCameraOcclusionMode = Enum.DevCameraOcclusionMode.Invisicam
        task.wait(0.2)
        cf, focus = view()
        assert((focus - Vector3.new(0, 8, 0)).Magnitude < 1e-3, tostring(focus))
    "#,
        ],
        0,
    );
}

#[test]
fn camera_toggle_mode_locks_rotation_with_a_right_click() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"camera","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[200,1,200],"Position":[0,-0.5,0]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        local root = p.Character.HumanoidRootPart
        local function view()
            return headless.client(p, [[
                local cam = workspace.CurrentCamera
                local settings = UserSettings():GetService("UserGameSettings")
                return cam.Focus.Position, cam.CFrame, game:GetService("UserInputService").MouseBehavior,
                    settings.RotationType, game.Players.LocalPlayer:GetMouse().Icon
            ]])
        end
        local function click(hold)
            headless.key(p, Enum.UserInputType.MouseButton2, true)
            task.wait(hold or 0)
            headless.key(p, Enum.UserInputType.MouseButton2, false)
            task.wait(0.1)
        end
        local CROSS = "rbxasset://textures/Cursors/CrossMouseIcon.png"
        local base = root.Position + Vector3.new(0, 1.5, 0)
        -- In the Classic mode a right-click does nothing.
        click()
        local focus, cf, behavior = view()
        assert(behavior == Enum.MouseBehavior.Default and (focus - base).Magnitude < 1e-3)
        p.DevComputerCameraMode = Enum.DevComputerCameraMovementMode.CameraToggle
        task.wait(0.1)
        -- A tap locks the rotation: the cursor centers with the cross icon, the camera
        -- rises 1 to 2 studs by its zoom, and the character keeps facing its way.
        click()
        task.wait(1)
        local rotation, icon
        focus, cf, behavior, rotation, icon = view()
        assert(behavior == Enum.MouseBehavior.LockCenter and icon == CROSS, tostring(behavior))
        assert(rotation == Enum.RotationType.MovementRelative)
        local lift = 1 + 12 / 63.5
        assert(math.abs(focus.Y - base.Y - lift) < 0.01, focus.Y - base.Y)
        assert(math.abs((cf.Position - focus).Magnitude - 12.5) < 0.01)
        -- The mouse turns the camera without a button held.
        local facing = root.CFrame.LookVector
        headless.moveMouse(p, Vector2.new(90, 0))
        task.wait(0.2)
        _, cf = view()
        local heading = (cf.LookVector * Vector3.new(1, 0, 1)).Unit
        assert((heading - Vector3.new(1, 0, -1).Unit).Magnitude < 0.01, tostring(cf.LookVector))
        assert((root.CFrame.LookVector - facing).Magnitude < 1e-3)
        -- Another tap frees it and the camera settles back.
        click()
        task.wait(1)
        focus, _, behavior, rotation, icon = view()
        assert(behavior == Enum.MouseBehavior.Default and icon == "" and rotation == Enum.RotationType.MovementRelative)
        assert(math.abs(focus.Y - base.Y) < 0.01, focus.Y - base.Y)
        -- Holding the button turns the camera while held but toggles nothing.
        headless.key(p, Enum.UserInputType.MouseButton2, true)
        task.wait(0.5)
        _, _, behavior = view()
        assert(behavior == Enum.MouseBehavior.LockCurrentPosition, tostring(behavior))
        headless.key(p, Enum.UserInputType.MouseButton2, false)
        task.wait(0.1)
        _, _, behavior = view()
        assert(behavior == Enum.MouseBehavior.Default, tostring(behavior))
        -- Zooming into first person locks it and turns the character with the camera;
        -- zooming out frees it again.
        p.CameraMaxZoomDistance = 0.5
        task.wait(0.2)
        _, _, behavior, rotation, icon = view()
        assert(behavior == Enum.MouseBehavior.LockCenter and rotation == Enum.RotationType.CameraRelative and icon == CROSS)
        p.CameraMaxZoomDistance = 128
        p.CameraMinZoomDistance = 8
        task.wait(0.2)
        _, _, behavior, rotation = view()
        assert(behavior == Enum.MouseBehavior.Default and rotation == Enum.RotationType.MovementRelative, tostring(behavior))
        -- The user's own CameraToggle mode works under UserChoice, unless the user moves
        -- by clicking.
        p.DevComputerCameraMode = Enum.DevComputerCameraMovementMode.UserChoice
        headless.client(p, [[
            UserSettings():GetService("UserGameSettings").ComputerCameraMovementMode = Enum.ComputerCameraMovementMode.CameraToggle
        ]])
        task.wait(0.1)
        click()
        _, _, behavior = view()
        assert(behavior == Enum.MouseBehavior.LockCenter, tostring(behavior))
        click()
        headless.client(p, [[
            UserSettings():GetService("UserGameSettings").ComputerMovementMode = Enum.ComputerMovementMode.ClickToMove
        ]])
        task.wait(0.1)
        click()
        _, _, behavior = view()
        assert(behavior == Enum.MouseBehavior.Default, tostring(behavior))
    "#,
        ],
        0,
    );
}

#[test]
fn click_to_move_walks_the_local_character_to_a_clicked_point() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"controls","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[300,1,300]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        local root = p.Character.HumanoidRootPart
        local function flat(v)
            return Vector3.new(v.X, 0, v.Z)
        end
        -- Right-clicks the point on the screen over a spot in the world.
        local function click(spot, hold)
            local at = headless.client(p, `local s = workspace.CurrentCamera:WorldToScreenPoint(Vector3.new({spot.X}, {spot.Y}, {spot.Z})) return Vector2.new(s.X, s.Y)`)
            headless.moveMouse(p, at)
            headless.key(p, Enum.UserInputType.MouseButton2, true)
            task.wait(hold or 0)
            headless.key(p, Enum.UserInputType.MouseButton2, false)
        end
        local function hold(key, seconds)
            headless.key(p, key, true)
            task.wait(seconds)
            headless.key(p, key, false)
        end
        local wall = Instance.new("Part")
        wall.Anchored, wall.Size, wall.Position, wall.Parent = true, Vector3.new(30, 12, 2), Vector3.new(10, 6, -12), workspace
        p.DevComputerMovementMode = Enum.DevComputerMovementMode.ClickToMove
        headless.client(p, [[
            local cam = workspace.CurrentCamera
            cam.CameraType = Enum.CameraType.Scriptable
            cam.CFrame = CFrame.lookAt(Vector3.new(0, 80, 40), Vector3.new(0, 0, -10))
        ]])
        task.wait(0.2)
        -- The developer's ClickToMove leaves the keyboard only Space.
        local start = root.Position
        hold(Enum.KeyCode.W, 0.5)
        assert((flat(root.Position - start)).Magnitude < 0.1)
        -- A right-click walks the character to the point, around the wall in the way.
        local goal = Vector3.new(10, 0.5, -30)
        click(goal)
        task.wait(1)
        assert((flat(root.Position - start)).Magnitude > 3, "the character walks")
        task.wait(6)
        assert((flat(root.Position - goal)).Magnitude < 2, tostring(root.Position))
        assert(root.AssemblyLinearVelocity.Magnitude < 0.5, "the character stops at the end")
        -- A right-click held longer than a quarter second only turns the camera.
        start = root.Position
        click(Vector3.new(-20, 0.5, 0), 0.4)
        task.wait(1)
        assert((flat(root.Position - start)).Magnitude < 0.1)
        -- With the user's own ClickToMove, keys still walk the character and cancel a path.
        p.DevComputerMovementMode = Enum.DevComputerMovementMode.UserChoice
        headless.client(p, [[
            UserSettings():GetService("UserGameSettings").ComputerMovementMode = Enum.ComputerMovementMode.ClickToMove
        ]])
        task.wait(0.1)
        click(Vector3.new(-20, 0.5, -30))
        task.wait(0.5)
        local moving = root.Position
        assert((flat(moving - start)).Magnitude > 2)
        hold(Enum.KeyCode.S, 0.3)
        task.wait(1)
        local stopped = root.Position
        task.wait(0.5)
        assert((flat(root.Position - stopped)).Magnitude < 0.1, "a movement key cancels the path")
        -- With KeyboardMouse a right-click does nothing.
        headless.client(p, [[
            UserSettings():GetService("UserGameSettings").ComputerMovementMode = Enum.ComputerMovementMode.KeyboardMouse
        ]])
        task.wait(0.1)
        click(Vector3.new(0, 0.5, 0))
        task.wait(1)
        assert((flat(root.Position - stopped)).Magnitude < 0.1)
        -- On a phone, TouchMovementMode ClickToMove walks to a tapped point.
        headless.client(p, [[
            local input = game:GetService("UserInputService")
            input.TouchEnabled, input.KeyboardEnabled, input.MouseEnabled = true, false, false
            UserSettings():GetService("UserGameSettings").TouchMovementMode = Enum.TouchMovementMode.ClickToMove
        ]])
        goal = Vector3.new(-10, 0.5, -20)
        local at = headless.client(p, `local s = workspace.CurrentCamera:WorldToScreenPoint(Vector3.new({goal.X}, {goal.Y}, {goal.Z})) return Vector2.new(s.X, s.Y)`)
        headless.tap(p, at)
        task.wait(0.1)
        assert(headless.client(p, [[return game:GetService("UserInputService").PreferredInput]]) == Enum.PreferredInput.Touch)
        task.wait(4)
        assert((flat(root.Position - goal)).Magnitude < 2, tostring(root.Position))
    "#,
        ],
        0,
    );
}

#[test]
fn preferred_input_follows_the_devices_a_client_has() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        assert(headless.client(p, [[
            local input = game:GetService("UserInputService")
            local P = Enum.PreferredInput
            local seen = {}
            input:GetPropertyChangedSignal("PreferredInput"):Connect(function() table.insert(seen, input.PreferredInput.Name) end)
            -- A phone: touch and nothing else.
            input.TouchEnabled = true
            assert(input.PreferredInput == P.KeyboardAndMouse)
            input.KeyboardEnabled, input.MouseEnabled = false, false
            assert(input.PreferredInput == P.Touch)
            -- Pairing a keyboard prefers it again.
            input.KeyboardEnabled = true
            assert(input.PreferredInput == P.KeyboardAndMouse)
            input.KeyboardEnabled = false
            assert(input.PreferredInput == P.Touch)
            -- A tablet with a gamepad and no keyboard or mouse prefers the gamepad.
            input.GamepadEnabled = true
            assert(input.PreferredInput == P.Gamepad)
            input.GamepadEnabled = false
            assert(input.PreferredInput == P.Touch)
            task.wait()
            return table.concat(seen, ",") == "Touch,KeyboardAndMouse,Touch,Gamepad,Touch"
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn touch_controls_walk_and_jump_the_local_character() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"controls","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[300,1,300]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        local root = p.Character.HumanoidRootPart
        local function flat(v)
            return Vector3.new(v.X, 0, v.Z)
        end
        local function touch(id, state, at)
            headless.client(p, `_G.touch:SendTouch({id}, Enum.UserInputState.{state}, Vector2.new({at.X}, {at.Y}))`)
            task.wait(0.05)
        end
        -- Without touch there is no TouchGui.
        assert(headless.client(p, [[return game.Players.LocalPlayer.PlayerGui:FindFirstChild("TouchGui") == nil]]))
        headless.client(p, [[
            local input = game:GetService("UserInputService")
            input.TouchEnabled, input.KeyboardEnabled, input.MouseEnabled = true, false, false
            _G.touch = input:CreateVirtualInput()
        ]])
        task.wait(0.1)
        local size, stick, stickSize, jump, jumpSize, facing = headless.client(p, [[
            local gui = game.Players.LocalPlayer.PlayerGui.TouchGui
            local frame = gui.TouchControlFrame
            local stick, jump = frame.DynamicThumbstickFrame, frame.JumpButton
            assert(gui.Enabled and not gui.ResetOnSpawn and stick.Visible and jump.Visible and jump:IsA("ImageButton"))
            return frame.AbsoluteSize, stick.AbsolutePosition, stick.AbsoluteSize, jump.AbsolutePosition,
                jump.AbsoluteSize, workspace.CurrentCamera.CFrame.LookVector
        ]])
        -- The thumbstick covers the lower left, and the jump button is 120 pixels square.
        assert(math.abs(stick.Y - size.Y / 3) < 1 and math.abs(stickSize.X - (size.X * 0.4 + 100)) < 1, tostring(stickSize))
        assert(jumpSize == Vector2.new(120, 120) and math.abs(jump.X - (size.X - 170)) < 1, tostring(jump))
        -- A finger dragged 40 pixels up from where it lands walks forward at full speed,
        -- and the camera does not turn.
        local start = Vector2.new(150, size.Y * 0.75)
        local from = root.Position
        touch(1, "Begin", start)
        touch(1, "Change", start - Vector2.new(0, 40))
        task.wait(0.5)
        local speed = flat(root.AssemblyLinearVelocity)
        assert(math.abs(speed.Magnitude - 16) < 0.5, speed.Magnitude)
        local ahead = flat(facing).Unit
        assert(speed.Unit:Dot(ahead) > 0.99, tostring(speed))
        local look = headless.client(p, [[return workspace.CurrentCamera.CFrame.LookVector]])
        assert((flat(look).Unit - ahead).Magnitude < 1e-3, "the camera ignores the thumbstick finger")
        -- Half as far out walks at half speed, and inside the dead zone not at all.
        touch(1, "Change", start - Vector2.new(0, 20))
        task.wait(0.5)
        assert(math.abs(flat(root.AssemblyLinearVelocity).Magnitude - 8) < 0.5, flat(root.AssemblyLinearVelocity).Magnitude)
        touch(1, "Change", start - Vector2.new(0, 3))
        task.wait(0.5)
        assert(flat(root.AssemblyLinearVelocity).Magnitude < 0.1)
        touch(1, "End", start - Vector2.new(0, 3))
        assert((flat(root.Position - from)).Magnitude > 5)
        -- Holding the jump button jumps.
        local centre = jump + jumpSize / 2
        local base = root.Position.Y
        touch(2, "Begin", centre)
        task.wait(0.2)
        assert(root.Position.Y > base + 1, root.Position.Y - base)
        touch(2, "End", centre)
        task.wait(1)
        -- The button hides when the character cannot jump.
        p.Character.Humanoid.JumpPower, p.Character.Humanoid.JumpHeight = 0, 0
        task.wait(0.1)
        assert(headless.client(p, [[return not game.Players.LocalPlayer.PlayerGui.TouchGui.TouchControlFrame.JumpButton.Visible]]))
        -- A Scriptable touch mode hides the thumbstick, and TouchControlsEnabled false the whole gui.
        p.DevTouchMovementMode = Enum.DevTouchMovementMode.Scriptable
        task.wait(0.1)
        assert(headless.client(p, [[return not game.Players.LocalPlayer.PlayerGui.TouchGui.TouchControlFrame.DynamicThumbstickFrame.Visible]]))
        from = root.Position
        touch(1, "Begin", start)
        touch(1, "Change", start - Vector2.new(0, 40))
        task.wait(0.3)
        touch(1, "End", start - Vector2.new(0, 40))
        assert((flat(root.Position - from)).Magnitude < 0.1)
        headless.client(p, [[game:GetService("GuiService").TouchControlsEnabled = false]])
        task.wait(0.1)
        assert(headless.client(p, [[return not game.Players.LocalPlayer.PlayerGui.TouchGui.Enabled]]))
    "#,
        ],
        0,
    );
}

#[test]
fn vehicle_seat_occupants_drive_throttle_and_steer() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"controls","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[300,1,300]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        local h = p.Character.Humanoid
        local seat = Instance.new("VehicleSeat")
        seat.Anchored, seat.Position, seat.Parent = true, Vector3.new(30, 0.5, -10), workspace
        local changes = 0
        seat:GetPropertyChangedSignal("Throttle"):Connect(function() changes += 1 end)
        task.wait(0.1)
        seat:Sit(h)
        task.wait(0.2)
        -- The client sees the seat's occupant.
        assert(headless.client(p, [[
            local s, me = workspace.VehicleSeat, game.Players.LocalPlayer.Character.Humanoid
            return s.Occupant == me and me.SeatPart == s and me.Sit
        ]]))
        local function hold(...)
            for _, key in { ... } do headless.key(p, key, true) end
            task.wait(0.1)
        end
        local function release(...)
            for _, key in { ... } do headless.key(p, key, false) end
            task.wait(0.1)
        end
        local function state()
            return seat.ThrottleFloat, seat.Throttle, seat.SteerFloat, seat.Steer
        end
        -- W drives forward and D steers right, on the server and the client.
        hold(Enum.KeyCode.W, Enum.KeyCode.D)
        local tf, t, sf, st = state()
        assert(tf == 1 and t == 1 and sf == 1 and st == 1, `{tf} {t} {sf} {st}`)
        assert(headless.client(p, [[local s = workspace.VehicleSeat return s.ThrottleFloat == 1 and s.SteerFloat == 1]]))
        assert(changes == 1)
        release(Enum.KeyCode.W, Enum.KeyCode.D)
        hold(Enum.KeyCode.S, Enum.KeyCode.A)
        tf, t, sf, st = state()
        assert(tf == -1 and t == -1 and sf == -1 and st == -1, `{tf} {t} {sf} {st}`)
        release(Enum.KeyCode.S, Enum.KeyCode.A)
        tf, t, sf, st = state()
        assert(tf == 0 and t == 0 and sf == 0 and st == 0)
        -- The character stays seated while driving, and Space gets it up, leaving the
        -- seat at rest.
        hold(Enum.KeyCode.W)
        assert(seat.Occupant == h)
        headless.key(p, Enum.KeyCode.Space, true)
        task.wait(0.1)
        headless.key(p, Enum.KeyCode.Space, false)
        task.wait(0.1)
        assert(seat.Occupant == nil)
        tf, t = state()
        assert(tf == 0 and t == 0, `{tf} {t}`)
        release(Enum.KeyCode.W)
        -- A plain Seat takes no driving input.
        local chair = Instance.new("Seat")
        chair.Anchored, chair.Position, chair.Parent = true, Vector3.new(-30, 0.5, -10), workspace
        task.wait(0.1)
        chair:Sit(h)
        hold(Enum.KeyCode.W)
        release(Enum.KeyCode.W)
        assert(chair.Occupant == h)
    "#,
        ],
        0,
    );
}

#[test]
fn classic_thumbstick_walks_the_local_character() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"controls","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[300,1,300]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        local root = p.Character.HumanoidRootPart
        local function flat(v)
            return Vector3.new(v.X, 0, v.Z)
        end
        local function touch(id, state, at)
            headless.client(p, `_G.touch:SendTouch({id}, Enum.UserInputState.{state}, Vector2.new({at.X}, {at.Y}))`)
            task.wait(0.05)
        end
        p.DevTouchMovementMode = Enum.DevTouchMovementMode.Thumbstick
        headless.client(p, [[
            local input = game:GetService("UserInputService")
            input.TouchEnabled, input.KeyboardEnabled, input.MouseEnabled = true, false, false
            _G.touch = input:CreateVirtualInput()
        ]])
        task.wait(0.1)
        local size, at, edge, home = headless.client(p, [[
            local frame = game.Players.LocalPlayer.PlayerGui.TouchGui.TouchControlFrame
            local stick = frame.ThumbstickFrame
            assert(stick.Visible and stick.Active and not frame.DynamicThumbstickFrame.Visible and frame.JumpButton.Visible)
            return frame.AbsoluteSize, stick.AbsolutePosition, stick.AbsoluteSize, stick.Position
        ]])
        -- A 120-pixel frame 60 pixels in from the left and 210 up from the bottom.
        assert(edge == Vector2.new(120, 120) and at.X == 60 and math.abs(at.Y - (size.Y - 210)) < 1e-3, tostring(at))
        -- A finger on it recenters the frame; dragged half the frame's width up it walks
        -- forward at full speed, and a quarter of the way at about half. VirtualInput
        -- takes screen positions, which count the top bar above GUI positions.
        local inset = headless.client(p, [[return select(1, game:GetService("GuiService"):GetGuiInset())]])
        local start = at + inset + Vector2.new(30, 80)
        local facing = flat(headless.client(p, [[return workspace.CurrentCamera.CFrame.LookVector]])).Unit
        touch(1, "Begin", start)
        local moved = headless.client(p, [[return game.Players.LocalPlayer.PlayerGui.TouchGui.TouchControlFrame.ThumbstickFrame.AbsolutePosition]])
        assert((moved - (start - inset - Vector2.new(60, 60))).Magnitude < 1e-3, tostring(moved))
        touch(1, "Change", start - Vector2.new(0, 60))
        task.wait(0.5)
        local speed = flat(root.AssemblyLinearVelocity)
        assert(math.abs(speed.Magnitude - 16) < 0.5 and speed.Unit:Dot(facing) > 0.99, tostring(speed))
        touch(1, "Change", start - Vector2.new(0, 30))
        task.wait(0.5)
        local half = 16 * (0.5 - 0.05) / 0.95
        assert(math.abs(flat(root.AssemblyLinearVelocity).Magnitude - half) < 0.5, flat(root.AssemblyLinearVelocity).Magnitude)
        -- Lifting the finger stops it and sends the frame home.
        touch(1, "End", start - Vector2.new(0, 30))
        task.wait(0.5)
        assert(flat(root.AssemblyLinearVelocity).Magnitude < 0.1)
        assert(headless.client(p, [[return game.Players.LocalPlayer.PlayerGui.TouchGui.TouchControlFrame.ThumbstickFrame.Position]]) == home)
        -- A finger elsewhere does not walk it.
        local from = root.Position
        touch(1, "Begin", Vector2.new(size.X / 2, size.Y / 2))
        touch(1, "Change", Vector2.new(size.X / 2, size.Y / 2 - 60))
        task.wait(0.3)
        touch(1, "End", Vector2.new(size.X / 2, size.Y / 2 - 60))
        assert((flat(root.Position - from)).Magnitude < 0.1)
    "#,
        ],
        0,
    );
}

#[test]
fn default_controls_walk_and_jump_the_local_character() {
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"controls","tree":{"$className":"DataModel",
        "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
        "Workspace":{"Floor":{"$className":"Part","$properties":{"Anchored":true,"Size":[400,1,400],"Position":[0,-0.5,0]}}}}}"#,
    )
    .unwrap();
    fs::write(root.path().join("Server.server.luau"), "").unwrap();
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
        task.wait(0.5)
        local p = game.Players:GetPlayers()[1]
        local root = p.Character.HumanoidRootPart
        local K = Enum.KeyCode
        local function hold(key, seconds)
            local start = root.Position
            headless.key(p, key, true)
            task.wait(seconds or 0.5)
            headless.key(p, key, false)
            task.wait(0.5)
            return root.Position - start
        end
        -- The camera starts behind the character, so W walks along its facing, -Z.
        local moved = hold(K.W)
        assert(moved.Z < -6 and math.abs(moved.X) < 0.1, tostring(moved))
        local still = root.Position
        task.wait(0.3)
        assert((root.Position - still).Magnitude < 0.05)
        moved = hold(K.Up)
        assert(moved.Z < -6, tostring(moved))
        moved = hold(K.S)
        assert(moved.Z > 6, tostring(moved))
        moved = hold(K.A)
        assert(moved.X < -6 and math.abs(moved.Z) < 0.1, tostring(moved))
        moved = hold(K.D)
        assert(moved.X > 6, tostring(moved))
        -- Space jumps.
        local ground = root.Position.Y
        headless.key(p, K.Space, true)
        task.wait(0.15)
        headless.key(p, K.Space, false)
        assert(root.Position.Y > ground + 2, tostring(root.Position))
        task.wait(1)
        -- Server MoveTo calls still walk the character while no key is held.
        local target = root.Position + Vector3.new(10, 0, 0)
        p.Character.Humanoid:MoveTo(target)
        p.Character.Humanoid.MoveToFinished:Wait()
        assert(((root.Position - target) * Vector3.new(1, 0, 1)).Magnitude < 1, tostring(root.Position))
        task.wait(1)
        -- Disabled controls, a Scriptable movement mode and a focused TextBox ignore keys.
        headless.client(p, [[require(game.Players.LocalPlayer.PlayerScripts.PlayerModule):GetControls():Disable()]])
        assert(hold(K.W).Magnitude < 0.05)
        headless.client(p, [[require(game.Players.LocalPlayer.PlayerScripts.PlayerModule):GetControls():Enable()]])
        assert(hold(K.W).Magnitude > 6)
        p.DevComputerMovementMode = Enum.DevComputerMovementMode.Scriptable
        task.wait()
        assert(hold(K.W).Magnitude < 0.05)
        p.DevComputerMovementMode = Enum.DevComputerMovementMode.UserChoice
        task.wait()
        headless.client(p, [[
            local gui = Instance.new("ScreenGui")
            local box = Instance.new("TextBox")
            box.Parent = gui
            gui.Parent = game.Players.LocalPlayer.PlayerGui
            box:CaptureFocus()
        ]])
        assert(hold(K.W).Magnitude < 0.05)
    "#,
        ],
        0,
    );
}

#[test]
fn camera_state_and_age_check_prompts() {
    run(
        &[
            "--empty",
            "--clients",
            "2",
            "-e",
            r#"
        local a, b = game.Players.Player1, game.Players.Player2
        -- GetCameraState needs Server Authority.
        local ok, err = pcall(a.GetCameraState, a)
        assert(not ok and err:find("Server Authority"), err)
        workspace.AuthorityMode = Enum.AuthorityMode.Server
        headless.client(a, [[
            local cam = workspace.CurrentCamera
            cam.CFrame, cam.FieldOfView = CFrame.new(1, 2, 3), 50
        ]])
        -- The server reads the player's client camera.
        local state = a:GetCameraState()
        assert(state.CFrame == CFrame.new(1, 2, 3) and state.FieldOfView == 50 and state.ViewportSize == Vector2.new(1280, 720))
        assert(headless.client(a, [[
            local s = game.Players.LocalPlayer:GetCameraState()
            local ok, err = pcall(function() return game.Players.Player2:GetCameraState() end)
            return s.CFrame == CFrame.new(1, 2, 3) and s.FieldOfView == 50 and not ok and err:find("LocalPlayer") ~= nil
        ]]))
        -- An age check prompt passes when the fixture says the player passes.
        headless.ageChecks = { [a.UserId] = true }
        local changes = 0
        a:GetPropertyChangedSignal("AgeChecked"):Connect(function() changes += 1 end)
        a:PromptAgeCheck()
        a:PromptAgeCheck()
        assert(a.AgeChecked == Enum.AgeCheckStatus.Unchecked and #headless.ageCheckPrompts == 1)
        task.wait()
        assert(a.AgeChecked == Enum.AgeCheckStatus.Checked and changes == 1)
        assert(headless.client(a, [[return game.Players.LocalPlayer.AgeChecked == Enum.AgeCheckStatus.Checked]]))
        a:PromptAgeCheck()
        assert(#headless.ageCheckPrompts == 1)
        -- Otherwise the player stays unchecked. A client may only prompt its own player.
        assert(headless.client(b, [[
            local ok, err = pcall(function() game.Players.Player1:PromptAgeCheck() end)
            assert(not ok and err:find("LocalPlayer"), err)
            game.Players.LocalPlayer:PromptAgeCheck()
            task.wait()
            return game.Players.LocalPlayer.AgeChecked == Enum.AgeCheckStatus.Unchecked
        ]]))
        assert(b.AgeChecked == Enum.AgeCheckStatus.Unchecked and headless.ageCheckPrompts[2] == b.UserId)
    "#,
        ],
        0,
    );
}

#[test]
fn player_presence_and_account_details() {
    let root = tempfile::tempdir().unwrap();
    for (name, source) in [
        (
            "Presence.server.luau",
            r#"game.Players.PlayerAdded:Connect(function(p)
                local log = { p.Presence.Name }
                p:GetPropertyChangedSignal("Presence"):Connect(function()
                    table.insert(log, p.Presence.Name)
                    p:SetAttribute("presence", table.concat(log, ","))
                end)
            end)"#,
        ),
        (
            "default.project.json",
            r#"{"name":"presence","tree":{"$className":"DataModel",
                "ServerScriptService":{"Presence":{"$path":"Presence.server.luau"}}}}"#,
        ),
    ] {
        fs::write(root.path().join(name), source).unwrap();
    }
    // A player is Loading until the client has loaded, then Connected.
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "-e",
            r#"
            task.wait(0.5)
            local p = game.Players:GetPlayers()[1]
            assert(p:GetAttribute("presence") == "Loading,Connected", p:GetAttribute("presence"))
            assert(p.Presence == Enum.PlayerPresence.Connected)
            assert(headless.client(p, "return game.Players.LocalPlayer.Presence == Enum.PlayerPresence.Connected"))
        "#,
        ],
        0,
    );
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local players = game:GetService("Players")
        local a = players:GetPlayers()[1]
        assert(a.Presence == Enum.PlayerPresence.Connected and a.AccountAge == 0 and a.FollowUserId == 0)
        assert(a.HasVerifiedBadge == false and a.AgeChecked == Enum.AgeCheckStatus.Unchecked)
        assert(a.DeviceTrustLevel == Enum.PlayerDeviceTrustLevel.Pending and a.GameplayPaused == false)
        assert(a.FrustumStreaming == Enum.FrustumStreamingMode.Default)
        headless.users = { [9] = { AccountAge = 30, FollowUserId = a.UserId, HasVerifiedBadge = true, AgeChecked = true, DeviceTrustLevel = Enum.PlayerDeviceTrustLevel.Full } }
        -- Without a client, a player is Connected on the next frame.
        local seen
        players.PlayerAdded:Connect(function(p) seen = p.Presence end)
        local b = headless.join(9)
        assert(seen == Enum.PlayerPresence.Loading and b.Presence == Enum.PlayerPresence.Loading)
        local changed = 0
        b:GetPropertyChangedSignal("Presence"):Connect(function() changed += 1 end)
        task.wait()
        assert(b.Presence == Enum.PlayerPresence.Connected and changed == 1)
        assert(b.AccountAge == 30 and b.FollowUserId == a.UserId and b.HasVerifiedBadge and b.AgeChecked == Enum.AgeCheckStatus.Checked)
        -- Device trust stays Pending in Studio and for other players' clients.
        assert(b.DeviceTrustLevel == Enum.PlayerDeviceTrustLevel.Pending)
        headless.studio = false
        assert(b.DeviceTrustLevel == Enum.PlayerDeviceTrustLevel.Full)
        headless.sync()
        assert(headless.client(b, "return game.Players.LocalPlayer.DeviceTrustLevel == Enum.PlayerDeviceTrustLevel.Full"))
        assert(headless.client(a, "return game.Players:GetPlayerByUserId(9).DeviceTrustLevel == Enum.PlayerDeviceTrustLevel.Pending"))
        for _, key in { "Presence", "AccountAge", "FollowUserId", "AgeChecked", "DeviceTrustLevel", "GameplayPaused" } do
            local ok, err = pcall(function() b[key] = b[key] end)
            assert(not ok and err:find(`Unable to assign property {key}. Property is read only`), err)
        end
        b.FrustumStreaming = "Enabled"
        assert(b.FrustumStreaming == Enum.FrustumStreamingMode.Enabled)
    "#,
        ],
        0,
    );
}

#[test]
fn live_configs_snapshot_refresh_and_test_values() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local ConfigService = game:GetService("ConfigService")
        local p = game.Players:GetPlayers()[1]
        headless.configs = { bossHealth = 100, title = "Hi", shop = { price = 5 } }
        headless.playerConfigs = { [p.UserId] = { bossHealth = 150 } }
        local snap = ConfigService:GetConfigAsync()
        assert(snap.ClassName == "ConfigSnapshot" and snap:GetValue("bossHealth") == 100 and snap:GetValue("missing") == nil)
        assert(snap:GetValue("shop").price == 5 and snap.Error == Enum.ConfigSnapshotErrorState.None and not snap.Outdated)
        snap:GetValue("shop").price = 9
        assert(snap:GetValue("shop").price == 5)
        local mine = ConfigService:GetConfigForPlayerAsync(p)
        assert(mine:GetValue("bossHealth") == 150 and mine:GetValue("title") == "Hi")
        -- A new version is announced, and a snapshot changes only when refreshed.
        local updates, seen = 0, {}
        snap.UpdateAvailable:Connect(function() updates += 1 end)
        snap:GetValueChangedSignal("bossHealth"):Connect(function(v) table.insert(seen, v) end)
        headless.configs.bossHealth = 120
        headless.publishConfigs()
        assert(updates == 1 and snap.Outdated and snap:GetValue("bossHealth") == 100)
        snap:Refresh()
        assert(not snap.Outdated and snap:GetValue("bossHealth") == 120 and seen[1] == 120)
        -- Testing values make a version of their own until cleared.
        ConfigService:SetTestingValue("bossHealth", 200)
        assert(updates == 2 and ConfigService:GetConfigAsync():GetValue("bossHealth") == 200)
        snap:Refresh()
        assert(snap:GetValue("bossHealth") == 200 and seen[2] == 200)
        ConfigService:ClearTestingValue("bossHealth")
        snap:Refresh()
        assert(snap:GetValue("bossHealth") == 120 and #seen == 3)
        -- An unavailable service fails until a version has loaded, then serves LoadFailed snapshots.
        headless.configsUnavailable = true
        local failed = ConfigService:GetConfigAsync()
        assert(failed.Error == Enum.ConfigSnapshotErrorState.LoadFailed and failed:GetValue("title") == "Hi")
        headless.configsUnavailable = false
        failed:Refresh()
        assert(failed.Error == Enum.ConfigSnapshotErrorState.None)
        -- Configs are server-only.
        assert(not pcall(ConfigService.GetConfigForPlayerAsync, ConfigService, "Player1"))
        assert(not headless.client(p, "return (pcall(function() return game:GetService('ConfigService'):GetConfigAsync() end))"))
    "#,
        ],
        0,
    );
    // Before any version has loaded, an unavailable service raises an error.
    run(
        &[
            "--empty",
            "-e",
            r#"
        headless.configsUnavailable = true
        assert(not pcall(function() return game:GetService("ConfigService"):GetConfigAsync() end))
    "#,
        ],
        0,
    );
}

#[test]
fn content_provider_preloads_assets_and_reports_fetch_status() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local ContentProvider = game:GetService("ContentProvider")
        local S = Enum.AssetFetchStatus
        headless.preloaded = { ["rbxassetid://1"] = true, ["rbxassetid://3"] = S.TimedOut }
        headless.soundLengths = { ["rbxassetid://2"] = 1 }
        local gui = Instance.new("ScreenGui")
        local image = Instance.new("ImageLabel")
        image.Image, image.Parent = "rbxassetid://1", gui
        local sound = Instance.new("Sound")
        sound.SoundId = "rbxassetid://2"
        assert(ContentProvider:GetAssetFetchStatus("rbxassetid://1") == S.None and ContentProvider.BaseUrl == "https://www.roblox.com/")
        local changes, failed, results = {}, {}, {}
        ContentProvider:GetAssetFetchStatusChangedSignal("rbxassetid://1"):Connect(function(s) table.insert(changes, s.Name) end)
        ContentProvider.AssetFetchFailed:Connect(function(id) table.insert(failed, id) end)
        local queued
        task.spawn(function()
        	queued = ContentProvider.RequestQueueSize
        end)
        task.defer(function()
        	queued = ContentProvider.RequestQueueSize
        end)
        -- Instances give their asset properties' IDs; each ID loads once per call.
        ContentProvider:PreloadAsync({ gui, sound, "rbxassetid://1", "rbxassetid://3", "rbxassetid://4" }, function(id, status)
        	table.insert(results, `{id}={status.Name}`)
        end)
        assert(queued == 4 and ContentProvider.RequestQueueSize == 0, queued)
        assert(table.concat(results, " ") == "rbxassetid://1=Success rbxassetid://2=Success rbxassetid://3=TimedOut rbxassetid://4=Failure", table.concat(results, " "))
        assert(table.concat(changes, ",") == "Loading,Success" and table.concat(failed, ",") == "rbxassetid://3,rbxassetid://4")
        assert(ContentProvider:GetAssetFetchStatus("rbxassetid://4") == S.Failure)
        local errors = 0
        for _, entry in game:GetService("LogService"):GetLogHistory() do
        	if entry.messageType == Enum.MessageType.MessageError and entry.message:find("rbxassetid://4") then errors += 1 end
        end
        assert(errors == 1)
        -- Encrypted asset keys are kept per ContentProvider.
        ContentProvider:RegisterEncryptedAsset("rbxassetid://9", "key")
        ContentProvider:RegisterSessionEncryptedAsset("rbxassetid://8", "session")
        ContentProvider:RegisterDefaultEncryptionKey("fallback")
        assert(table.concat(ContentProvider:ListEncryptedAssets(), ",") == "rbxassetid://9,rbxassetid://8")
        ContentProvider:UnregisterEncryptedAsset("rbxassetid://9")
        ContentProvider:UnregisterDefaultEncryptionKey()
        assert(table.concat(ContentProvider:ListEncryptedAssets(), ",") == "rbxassetid://8")
        assert(not pcall(ContentProvider.RegisterEncryptedAsset, ContentProvider, "not an asset", "key"))
        -- A client keeps its own statuses.
        assert(headless.client(game.Players:GetPlayers()[1], [[
        	return game:GetService("ContentProvider"):GetAssetFetchStatus("rbxassetid://1") == Enum.AssetFetchStatus.None
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn group_relations_join_prompts_segments_and_brand_projects() {
    run(
        &[
            "--empty",
            "--players",
            "0",
            "-e",
            r#"
        local groups = game:GetService("GroupService")
        local p = headless.join(1, "Ann")
        headless.groups = {
            [10] = { Name = "Knights", Allies = { 20, 99 }, Enemies = { 30 }, Roles = { { Name = "Guest", Rank = 0 }, { Name = "Squire", Rank = 5 }, { Name = "Lord", Rank = 255 } } },
            [20] = { Name = "Archers" },
            [30] = { Name = "Raiders" },
            [40] = { Name = "Mages", Allies = { 10 } },
        }
        local allies = groups:GetAlliesAsync(10)
        local page = allies:GetCurrentPage()
        assert(allies.IsFinished and #page == 2 and page[1].Name == "Archers" and page[1].Id == 20 and page[2].Name == "Mages")
        assert(not pcall(allies.AdvanceToNextPageAsync, allies))
        assert(groups:GetEnemiesAsync(30):GetCurrentPage()[1].Id == 10)
        assert(#groups:GetEnemiesAsync(20):GetCurrentPage() == 0)
        assert(not pcall(groups.GetAlliesAsync, groups, 77))
        -- Join prompts run on clients and follow headless.groupJoin.
        assert(not pcall(groups.PromptJoinAsync, groups, 10))
        local function prompt(id)
            return headless.client(p, `return game:GetService("GroupService"):PromptJoinAsync({id}).Name`)
        end
        assert(prompt(10) == "None" and not p:IsInGroupAsync(10))
        headless.groupJoin = function(player, id) return if id == 20 then Enum.GroupMembershipStatus.JoinRequestPending else true end
        assert(prompt(20) == "JoinRequestPending" and not p:IsInGroupAsync(20))
        assert(prompt(10) == "Joined" and p:GetRankInGroupAsync(10) == 5)
        assert(prompt(10) == "AlreadyMember")
        assert(#headless.groupPrompts == 4 and headless.groupPrompts[1].player == p and headless.groupPrompts[1].groupId == 10)
        -- Segments.
        local analytics = game:GetService("AnalyticsService")
        local blank = analytics:GetPlayerSegmentsAsync(p)
        assert(blank.HasData == false and blank.ActivePayerStatus == Enum.ActivePayerStatus.Unknown and blank.UserAcquisitionSource == Enum.UserAcquisitionSource.Unknown)
        headless.playerSegments = { [1] = { ActivePayerStatus = Enum.ActivePayerStatus.Top15Percent, EngagementLevel = Enum.EngagementLevel.High } }
        local seg = analytics:GetPlayerSegmentsAsync(p)
        assert(seg.HasData and seg.ActivePayerStatus == Enum.ActivePayerStatus.Top15Percent and seg.EngagementLevel == Enum.EngagementLevel.High and seg.WhenUserFirstPlayed == Enum.WhenUserFirstPlayed.Unknown)
        headless.playerSegments[1].EngagementLevel = Enum.EngagementLevel.Low
        local t = os.clock()
        assert(analytics:GetPlayerSegmentsAsync(p).EngagementLevel == Enum.EngagementLevel.High and os.clock() == t)
        assert(not pcall(analytics.GetPlayerSegmentsAsync, analytics, workspace))
        assert(headless.client(p, [[return not pcall(game:GetService("AnalyticsService").GetPlayerSegmentsAsync, game:GetService("AnalyticsService"), game.Players.LocalPlayer)]]))
        -- Brand projects.
        local policy = game:GetService("PolicyService")
        assert(not pcall(policy.CanViewBrandProjectAsync, policy, p, "brand-1"))
        headless.brandProjects = { ["brand-1"] = true, ["brand-2"] = function(player) return player.UserId == 2 end }
        assert(policy:CanViewBrandProjectAsync(p, "brand-1") and not policy:CanViewBrandProjectAsync(p, "brand-2"))
        assert(headless.client(p, [[return not pcall(game:GetService("PolicyService").CanViewBrandProjectAsync, game:GetService("PolicyService"), game.Players.LocalPlayer, "brand-1")]]))
    "#,
        ],
        0,
    );
}

#[test]
fn arriving_teleport_guis_and_experience_details_prompts() {
    run(
        &[
            "--empty",
            "--players",
            "3",
            "-e",
            r#"
        local a, b, c = game.Players.Player1, game.Players.Player2, game.Players.Player3
        local service = game:GetService("TeleportService")
        assert(not pcall(service.GetArrivingTeleportGui, service), "client only")
        local gui = Instance.new("ScreenGui")
        gui.Name = "Loading"
        Instance.new("Frame").Parent = gui
        headless.teleportGuis = { [a.UserId] = gui, [b.UserId] = gui }
        headless.joinData = { [b.UserId] = { SourceGameId = 999, TeleportData = {} } }
        assert(headless.client(a, [[
            local service = game:GetService("TeleportService")
            local arrived = service:GetArrivingTeleportGui()
            return arrived and arrived.Name == "Loading" and arrived.Parent == nil and arrived:FindFirstChildOfClass("Frame") ~= nil
                and service:GetArrivingTeleportGui() == arrived
        ]]))
        assert(headless.client(b, "return game:GetService('TeleportService'):GetArrivingTeleportGui() == nil"), "from another experience")
        assert(headless.client(c, "return game:GetService('TeleportService'):GetArrivingTeleportGui() == nil"))
        -- Experience details: closed in Studio, where Join is disabled.
        headless.experienceJoin = true
        assert(headless.client(a, [[
            local service = game:GetService("TeleportService")
            local before = os.clock()
            local result = service:PromptExperienceDetailsAsync(game.Players.LocalPlayer, 8357232245)
            assert(not pcall(service.PromptExperienceDetailsAsync, service, game.Players.Player2, 1))
            assert(not pcall(service.PromptExperienceDetailsAsync, service, game.Players.LocalPlayer, "x"))
            return os.clock() > before and result == Enum.PromptExperienceDetailsResult.PromptClosed
        ]]))
        assert(headless.experiencePrompts[1].player == a and headless.experiencePrompts[1].universeId == 8357232245)
        assert(not pcall(service.PromptExperienceDetailsAsync, service, a, 1), "client only")
        headless.studio = false
        headless.experienceJoin = function(player, universeId) return player == a end
        assert(headless.client(b, [[
            return game:GetService("TeleportService"):PromptExperienceDetailsAsync(game.Players.LocalPlayer, 5) == Enum.PromptExperienceDetailsResult.PromptClosed
        ]]))
        assert(b.Parent ~= nil and #headless.teleports == 0)
        assert(headless.client(a, [[
            return game:GetService("TeleportService"):PromptExperienceDetailsAsync(game.Players.LocalPlayer, 5) == Enum.PromptExperienceDetailsResult.TeleportAttempted
        ]]))
        local t = headless.teleports[1]
        assert(t.method == "PromptExperienceDetailsAsync" and t.player == a and t.universeId == 5 and t.result == Enum.TeleportResult.Success)
        task.wait()
        assert(a.Parent == nil, "the player teleported")
        -- A failed join fires TeleportInitFailed.
        headless.teleport = false
        headless.experienceJoin = true
        local failed
        service.TeleportInitFailed:Connect(function(player, result) failed = result end)
        headless.client(c, [[game:GetService("TeleportService"):PromptExperienceDetailsAsync(game.Players.LocalPlayer, 6)]])
        task.wait()
        assert(failed == Enum.TeleportResult.Failure and c.Parent ~= nil)
    "#,
        ],
        0,
    );
}

#[test]
fn teleports_are_recorded_and_teleported_players_leave() {
    run(
        &[
            "--empty",
            "--players",
            "4",
            "-e",
            r#"
        local tp = game:GetService("TeleportService")
        local Players = game:GetService("Players")
        local a, b, c, d = Players.Player1, Players.Player2, Players.Player3, Players.Player4
        local states, fails, left = {}, {}, {}
        a.OnTeleport:Connect(function(state, id) table.insert(states, state.Name .. id) end)
        tp.TeleportInitFailed:Connect(function(...) table.insert(fails, table.pack(...)) end)
        Players.PlayerRemoving:Connect(function(p) table.insert(left, p.Name) end)
        -- Arguments are checked before anything is recorded.
        local both = Instance.new("TeleportOptions")
        both.ReservedServerId, both.ForcePublicServer = "r", true
        for _, case in {
            { "Invalid placeId", -1, { a } },
            { "Players empty", 5, {} },
            { "List of players instances is incorrect", 5, { workspace } },
            { "TeleportOptions not of correct type", 5, { a }, workspace },
            { "Incompatible Parameters", 5, { a }, both },
        } do
            local ok, err = pcall(tp.TeleportAsync, tp, case[2], case[3], case[4])
            assert(not ok and err:find(case[1], 1, true), err)
        end
        local ok, err = pcall(headless.client, c, "return game:GetService('TeleportService'):TeleportAsync(5, {game.Players.LocalPlayer})")
        assert(not ok and err:find("TeleportAsync called from Client"), err)
        assert(#headless.teleports == 0)
        -- Client-only data: arrival teleport data and settings.
        ok, err = pcall(tp.GetLocalPlayerTeleportData, tp)
        assert(not ok and err:find("client"), err)
        headless.joinData = { [3] = { TeleportData = { level = 4 } } }
        assert(headless.client(c, "return game:GetService('TeleportService'):GetLocalPlayerTeleportData().level") == 4)
        assert(headless.client(d, "return game:GetService('TeleportService'):GetLocalPlayerTeleportData()") == nil)
        headless.client(c, "game:GetService('TeleportService'):SetTeleportSetting('crouch', true)")
        assert(headless.client(c, "return game:GetService('TeleportService'):GetTeleportSetting('crouch')") == true)
        assert(headless.teleportSettings[3].crouch == true and tp:GetTeleportSetting("crouch") == nil)
        -- A reserved-server group: one player goes, one fails and stays.
        local options = Instance.new("TeleportOptions")
        options.ReservedServerId = "match-1"
        options:SetTeleportData({ map = "Arena", owner = a })
        assert(options:GetTeleportData().map == "Arena" and options:GetTeleportData().owner == nil)
        headless.teleport = function(p)
            return if p == b then Enum.TeleportResult.GameFull else true
        end
        headless.client(b, [[
            game:GetService("TeleportService").TeleportInitFailed:Connect(function(p, r)
                _G.failed = p == game.Players.LocalPlayer and r
            end)
        ]])
        local start = os.clock()
        local result = tp:TeleportAsync(77, { a, b, a }, options)
        assert(os.clock() > start, "TeleportAsync yields")
        assert(result.ClassName == "TeleportAsyncResult" and result.PrivateServerId == "match-1" and result.ReservedServerAccessCode == "")
        assert(#headless.teleports == 2 and headless.teleports[1].teleportData.map == "Arena" and headless.teleports[2].result == Enum.TeleportResult.GameFull)
        task.wait()
        assert(a.Parent == nil and b.Parent == Players and left[1] == "Player1" and #left == 1)
        assert(states[1] == "Started77" and states[2] == "InProgress77", table.concat(states, ","))
        local f = fails[1]
        assert(#fails == 1 and f[1] == b and f[2] == Enum.TeleportResult.GameFull and f[3] == "Teleport failed: GameFull" and f[4] == 77)
        assert(f[5].ReservedServerId == "match-1" and f[5]:GetTeleportData().map == "Arena")
        assert(headless.client(b, "return _G.failed") == Enum.TeleportResult.GameFull)
        -- A player already teleporting fails again; a plain group retries to one shared server.
        headless.teleport = function(p) return p ~= d, "full" end
        task.spawn(tp.TeleportAsync, tp, 8, { b })
        assert(tp:TeleportAsync(8, { b, d }) == nil)
        task.wait()
        assert(fails[2][1] == b and fails[2][2] == Enum.TeleportResult.IsTeleporting and b.Parent == nil)
        assert(fails[3][1] == d and fails[3][3] == "full" and fails[3][5].ServerInstanceId ~= "")
        -- Legacy reserved access codes map to one private server.
        headless.teleport = nil
        local reserve = Instance.new("TeleportOptions")
        reserve.ShouldReserveServer = true
        local first = tp:TeleportAsync(9, { d }, reserve)
        assert(first.ReservedServerAccessCode ~= "" and first.PrivateServerId ~= "")
        headless.teleport = function(p, placeId, o)
            error("HTTP 500")
        end
        ok, err = pcall(tp.TeleportAsync, tp, 9, { c })
        assert(not ok and err:find("HTTP 500") and c.Parent == Players, err)
        -- The legacy Teleport: a client moves only its own player.
        headless.join(5)
        ok, err = pcall(headless.client, c, "game:GetService('TeleportService'):Teleport(9, game.Players.Player5)")
        assert(not ok and err:find("local player"), err)
        assert(not pcall(tp.Teleport, tp, 9))
        headless.teleport = nil
        headless.client(c, "game:GetService('TeleportService'):Teleport(9, nil, {x = 1})")
        task.wait()
        local last = headless.teleports[#headless.teleports]
        assert(c.Parent == nil and last.method == "Teleport" and last.teleportData.x == 1 and last.userId == 3)
        -- Server lookups: this server, a fixture, or an error.
        local here, message, place, job = tp:GetPlayerPlaceInstanceAsync(5)
        assert(here and message == "" and place == game.PlaceId and job == game.JobId)
        headless.userServers = { [10] = { PlaceId = 5, JobId = "j" } }
        assert(select(4, tp:GetPlayerPlaceInstanceAsync(10)) == "j" and not pcall(tp.GetPlayerPlaceInstanceAsync, tp, 11))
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
fn places_start_with_the_services_studio_creates() {
    // A new place has Studio's services, Teams included, and clients hold the
    // replicated ones.
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local names = { "Workspace", "Players", "Lighting", "MaterialService", "ReplicatedFirst", "ReplicatedStorage", "ServerScriptService", "ServerStorage", "StarterGui", "StarterPack", "StarterPlayer", "SoundService", "Chat", "TextChatService", "LocalizationService", "TestService", "Teams" }
        for _, name in names do
            local service = game:FindFirstChild(name)
            assert(service and service.ClassName == name and game:FindService(name) == service, name)
        end
        assert(game.Lighting == game:GetService("Lighting") and game.ServerStorage.Parent == game)
        assert(workspace:FindFirstChildOfClass("Terrain") == workspace.Terrain)
        assert(workspace:FindFirstChildOfClass("Camera") == workspace.CurrentCamera)
        assert(game.StarterPlayer.StarterPlayerScripts.ClassName == "StarterPlayerScripts")
        assert(game.StarterPlayer.StarterCharacterScripts.ClassName == "StarterCharacterScripts")
        local p = game:GetService("Players").Player1
        local seen = headless.client(p, [[
            local seen = {}
            for _, name in { "Lighting", "ReplicatedStorage", "Chat", "MaterialService", "LocalizationService", "Teams", "ServerStorage", "ServerScriptService" } do
                table.insert(seen, tostring(game:FindFirstChild(name) ~= nil))
            end
            return table.concat(seen, " ")
        ]])
        assert(seen == "true true true true true true false false", seen)
    "#,
        ],
        0,
    );
    // A saved place gets the services it lacks, but not Teams.
    let root = tempfile::tempdir().unwrap();
    fs::write(
        root.path().join("default.project.json"),
        r#"{"name":"bare","tree":{"$className":"DataModel","ServerScriptService":{"$className":"ServerScriptService"}}}"#,
    )
    .unwrap();
    invoke(
        root.path(),
        &[
            "-e",
            r#"
        assert(game.Lighting.ClassName == "Lighting" and game.ReplicatedStorage and game.StarterPlayer.StarterPlayerScripts)
        assert(workspace:FindFirstChildOfClass("Terrain") and game:FindFirstChild("Teams") == nil)
    "#,
        ],
        0,
    );
}

#[test]
fn distributed_game_time_counts_from_start_and_connection() {
    run(
        &[
            "--empty",
            "--players",
            "0",
            "-e",
            r#"
        assert(workspace.DistributedGameTime == 0)
        task.wait(2)
        assert(workspace.DistributedGameTime == 2, workspace.DistributedGameTime)
        -- A client counts from when it connected.
        local p = headless.join(7, "Late")
        assert(headless.client(p, "return workspace.DistributedGameTime") == 0)
        task.wait(1)
        assert(headless.client(p, "return workspace.DistributedGameTime") == 1)
        assert(workspace.DistributedGameTime == 3)
        -- A written value counts on from there.
        workspace.DistributedGameTime = 100
        task.wait(0.5)
        assert(workspace.DistributedGameTime == 100.5 and headless.client(p, "return workspace.DistributedGameTime") == 1.5)
        workspace.DistributedGameTime = "soon"
        assert(workspace.DistributedGameTime == 0)
    "#,
        ],
        0,
    );
}

#[test]
fn server_details_come_from_the_fixture() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local p = game:GetService("Players").Player1
        -- Server details come from headless.server.
        assert(game.PrivateServerOwnerId == 0 and game.ServerRegion == "" and game.MatchmakingType == Enum.MatchmakingType.Default)
        headless.server = { PrivateServerOwnerId = p.UserId, ServerRegion = "LHR", MatchmakingType = Enum.MatchmakingType.XboxOnly }
        assert(game.PrivateServerOwnerId == p.UserId and game.ServerRegion == "LHR" and game.MatchmakingType == Enum.MatchmakingType.XboxOnly)
        assert(headless.client(p, [[
            return game.PrivateServerOwnerId == game.Players.LocalPlayer.UserId and game.ServerRegion == ""
                and game.MatchmakingType == Enum.MatchmakingType.Default
                and game.RunService == game:GetService("RunService") and game.RunService:IsClient()
        ]]))
        -- RunService always points at the RunService.
        assert(game.RunService == game:GetService("RunService") and game.RunService:IsServer())
        for _, key in { "PrivateServerOwnerId", "ServerRegion", "MatchmakingType", "RunService" } do
            local ok, err = pcall(function() game[key] = game[key] end)
            assert(not ok and err:find(`Unable to assign property {key}. Property is read only`), err)
        end
    "#,
        ],
        0,
    );
}

#[test]
fn dates_and_missing_globals_follow_roblox() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local function fails(pattern, f, ...)
            local ok, err = pcall(f, ...)
            assert(not ok and tostring(err):find(pattern, 1, true), tostring(err))
        end
        local moment = DateTime.fromUnixTimestamp(1000000000)
        assert(typeof(moment) == "DateTime" and tostring(moment) == "1000000000000")
        assert(moment:ToIsoDate() == "2001-09-09T01:46:40Z")
        assert(moment:FormatUniversalTime("LL", "en-us") == "September 9, 2001")
        assert(moment:FormatUniversalTime("dddd [at] h:mm A", "en-us") == "Sunday at 1:46 AM")
        local parts = moment:ToUniversalTime()
        assert(parts.Year == 2001 and parts.Month == 9 and parts.Day == 9 and parts.Hour == 1)
        assert(parts.Minute == 46 and parts.Second == 40 and parts.Millisecond == 0)
        local exact = DateTime.fromUniversalTime(2020, 1, 2, 10, 30, 45, 500)
        assert(exact.UnixTimestampMillis == 1577961045500 and exact.UnixTimestamp == 1577961045)
        assert(exact == DateTime.fromUnixTimestampMillis(1577961045500) and exact ~= moment)
        assert(DateTime.fromUniversalTime(2020, 1, 1, 0, 90).UnixTimestampMillis == 1577842200000)
        assert(DateTime.fromLocalTime(2020, 1, 2, 10, 30):ToLocalTime().Hour == 10)
        assert(DateTime.fromUnixTimestampMillis(-1).UnixTimestamp == 0)
        assert(DateTime.fromUnixTimestampMillis(-1):ToIsoDate() == "1969-12-31T23:59:59Z")
        assert(DateTime.fromUnixTimestamp(1.7).UnixTimestampMillis == 1000)
        assert(DateTime.fromIsoDate("2020-01-02T10:30:45.123Z").UnixTimestampMillis == 1577961045123)
        assert(DateTime.fromIsoDate("2020-01-02T10:30:45+01:00").UnixTimestampMillis == 1577957445000)
        assert(DateTime.fromIsoDate("2020-01-02").UnixTimestampMillis == 1577923200000)
        assert(DateTime.fromIsoDate("2020-02-30T10:30:45Z") == nil and DateTime.fromIsoDate() == nil)
        assert(DateTime.now().UnixTimestamp == os.time())
        local before = DateTime.now().UnixTimestampMillis
        task.wait(2)
        assert(DateTime.now().UnixTimestampMillis - before >= 2000)
        fails("Fields out of range", DateTime.fromUniversalTime, 2021, 2, 29)
        fails("UnixTimestamp should be between", DateTime.fromUnixTimestamp, 1e15)
        fails("is read-only", function() moment.UnixTimestamp = 1 end)
        fails("Foo is not a valid member of DateTime", function() return moment.Foo end)
        local ok, err = pcall(function() return moment.Foo end)
        assert(err == "Foo is not a valid member of DateTime", tostring(err))
        ok, err = pcall(function() moment.UnixTimestamp = 1 end)
        assert(err == "UnixTimestamp member of DateTime is read-only and cannot be assigned to", tostring(err))
        fails("Fields out of range", DateTime.fromUnixTimestampMillis, 0 / 0)
        fails("Fields out of range", DateTime.fromUniversalTime, 2020, 1, 1, 0 / 0)
        fails("attempt to compare", function() return moment < exact end)
        fails("invalid argument #3", function() return moment:FormatUniversalTime("LL") end)

        local jump = PathWaypoint.new(Vector3.new(0, 5, 0), Enum.PathWaypointAction.Jump, "Ledge")
        assert(typeof(jump) == "PathWaypoint" and jump.Position == Vector3.new(0, 5, 0))
        assert(jump.Action == Enum.PathWaypointAction.Jump and jump.Label == "Ledge")
        local walk = PathWaypoint.new()
        assert(walk.Action == Enum.PathWaypointAction.Walk and walk.Label == "" and walk == PathWaypoint.new())
        fails("must be PathWaypointAction", PathWaypoint.new, Vector3.zero, Enum.KeyCode.A)
        ok, err = pcall(function() return walk.Foo end)
        assert(err == "Foo is not a valid member of PathWaypoint", tostring(err))

        local source = Instance.new("Part")
        source.Name, source.Archivable = "Source", false
        source:SetAttribute("Hp", 5)
        Instance.new("Folder").Parent = source
        local copy = Instance.fromExisting(source)
        assert(copy.ClassName == "Part" and copy.Name == "Source" and not copy.Archivable)
        assert(copy:GetAttribute("Hp") == 5 and #copy:GetChildren() == 0 and #source:GetChildren() == 1)
        fails("Unable to create an Instance", Instance.fromExisting, workspace)
        local holder = Instance.new("ObjectValue")
        local inner = Instance.new("Folder")
        inner.Parent = holder
        holder.Value = inner
        local changes = 0
        holder.Changed:Connect(function() changes += 1 end)
        local twin = Instance.fromExisting(holder)
        task.wait()
        assert(twin.Value == inner and #twin:GetChildren() == 0 and changes == 0 and holder.Archivable)

        local gameSettings = UserSettings():GetService("UserGameSettings")
        assert(gameSettings == UserSettings().GameSettings and UserSettings().Name == "GlobalBasicSettings")
        assert(gameSettings.RotationType == Enum.RotationType.MovementRelative and gameSettings.MouseSensitivity == 1)
        gameSettings.RotationType = Enum.RotationType.CameraRelative
        UserSettings():Reset()
        assert(gameSettings.RotationType == Enum.RotationType.MovementRelative)
        assert(gameSettings:InStudioMode() and gameSettings:GetCameraYInvertValue() == 1)
        assert(not gameSettings:GetOnboardingCompleted("DynamicThumbstick"))
        gameSettings:SetOnboardingCompleted("DynamicThumbstick")
        assert(gameSettings:GetOnboardingCompleted("DynamicThumbstick"))
        fails("not a valid onboarding ID", gameSettings.SetOnboardingCompleted, gameSettings, "Other")
        fails("not a valid onboarding ID", gameSettings.GetOnboardingCompleted, gameSettings, "Other")
        fails("Flag UserFoo does not exist", function() return UserSettings():IsUserFeatureEnabled("UserFoo") end)
        headless.userFeatures = { UserFoo = true }
        assert(UserSettings():IsUserFeatureEnabled("UserFoo"))
        assert(settings().Rendering.ClassName == "RenderSettings")
        assert(settings():GetService("NetworkSettings") == settings().Network)
        assert(UserSettings():FindService("Workspace") == nil)
        fails("'Workspace' is not a valid Service name", function() return settings():GetService("Workspace") end)
        assert(settings():GetService("Part") == nil)
        fails("'Bogus' is not a valid Service name", function() return settings():FindService("Bogus") end)
        fails("'Bogus' is not a valid Service name", function() return UserSettings():GetService("Bogus") end)
        fails("isn't defined in C++ code", function() return settings():GetFFlag("Missing") end)
        headless.fastFlags = { Enabled = true, Count = 3 }
        assert(settings():GetFFlag("Enabled") and settings():GetFVariable("Count") == "3")
        assert(game:GetService("Workspace") == workspace)

        local p = game:GetService("Players").Player1
        headless.client(p, [[
            local mine = UserSettings():GetService("UserGameSettings")
            assert(mine.RotationType == Enum.RotationType.MovementRelative)
            mine.RotationType = Enum.RotationType.CameraRelative
            assert(not pcall(function() UserSettings():Reset() end))
            assert(DateTime.fromIsoDate("2001-09-09T01:46:40Z").UnixTimestamp == 1000000000)
            assert(PathWaypoint.new().Label == "" and Instance.fromExisting(Instance.new("Folder")))
            assert(settings().Physics.ClassName == "PhysicsSettings")
        ]])
        assert(gameSettings.RotationType == Enum.RotationType.MovementRelative)
    "#,
        ],
        0,
    );
}

#[test]
fn instance_new_sets_the_parent_argument() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local added
        workspace.ChildAdded:Connect(function(child) added = child end)
        local part = Instance.new("Part", workspace)
        assert(part.Parent == workspace and added == part)
        local folder = Instance.new("Folder", nil)
        assert(folder.Parent == nil and Instance.new("Model", folder).Parent == folder)
        assert(not pcall(Instance.new, "Part", "workspace"))
        assert(headless.client(game.Players.Player1, [[
            local gui = Instance.new("ScreenGui", game.Players.LocalPlayer:WaitForChild("PlayerGui", 1) or workspace)
            return gui.Parent ~= nil
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn properties_report_and_reset_their_defaults() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local label = Instance.new("TextLabel")
        for _, name in { "Rotation", "BackgroundColor3", "Text", "Size", "Name" } do
        	assert(not label:IsPropertyModified(name), name)
        end
        local changed = 0
        label:GetPropertyChangedSignal("Rotation"):Connect(function() changed += 1 end)
        label.Rotation, label.Text, label.Name = 15, "Score", "Title"
        assert(label:IsPropertyModified("Rotation") and label:IsPropertyModified("Text") and label:IsPropertyModified("Name"))
        label:ResetPropertyToDefault("Rotation")
        label:ResetPropertyToDefault("Text")
        assert(label.Rotation == 0 and label.Text == "Label" and not label:IsPropertyModified("Rotation"))
        label:ResetPropertyToDefault("Rotation")
        task.wait()
        assert(changed == 2, "a reset is a change; resetting a default is not")
        -- Setting a property back to its default leaves it unmodified.
        label.Rotation = 0
        assert(not label:IsPropertyModified("Rotation"))
        -- Defaults are the simulator's own for a fresh instance, services included.
        local h = Instance.new("Humanoid")
        h.WalkSpeed = 30
        assert(h:IsPropertyModified("WalkSpeed") and not h:IsPropertyModified("Health"))
        h:ResetPropertyToDefault("WalkSpeed")
        assert(h.WalkSpeed == 16)
        local lighting = game:GetService("Lighting")
        lighting.ClockTime = 6
        assert(lighting:IsPropertyModified("ClockTime"))
        lighting:ResetPropertyToDefault("ClockTime")
        assert(lighting.ClockTime == 14 and not lighting:IsPropertyModified("Brightness"))
        local part = Instance.new("Part")
        part.Size = Vector3.new(1, 2, 3)
        part:ResetPropertyToDefault("Size")
        assert((part.Size - Vector3.new(4, 1.2, 2)).Magnitude < 1e-4 and not part:IsPropertyModified("Size"))
        part.CFrame = CFrame.new(1, 2, 3) * CFrame.Angles(0, 1, 0)
        assert(part:IsPropertyModified("CFrame"))
        part.CFrame = CFrame.identity
        assert(not part:IsPropertyModified("CFrame"))
        -- Only properties can be asked about.
        local ok, err = pcall(label.IsPropertyModified, label, "Destroy")
        assert(not ok and err:find("not a valid property"), err)
        assert(not pcall(label.IsPropertyModified, label, "Nope"))
        assert(not pcall(label.ResetPropertyToDefault, label, 1))
        assert(headless.client(game.Players.Player1, [[
            local f = Instance.new("Frame")
            f.Visible = false
            return f:IsPropertyModified("Visible")
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn curve_keys_and_path_control_points_are_values() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local Mode = Enum.KeyInterpolationMode
        local k = FloatCurveKey.new(1, 10, Mode.Linear)
        assert(typeof(k) == "FloatCurveKey" and k.Time == 1 and k.Value == 10 and k.Interpolation == Mode.Linear)
        assert(k.LeftTangent == nil and k.RightTangent == nil and FloatCurveKey.new(1, 10).Interpolation == Mode.Cubic)
        assert(k == FloatCurveKey.new(1, 10, Mode.Linear) and k ~= FloatCurveKey.new(1, 11, Mode.Linear))
        k.LeftTangent = 0.5
        assert(k.LeftTangent == 0.5 and not pcall(function() k.RightTangent = 1 end))
        k.Interpolation = Mode.Cubic
        k.RightTangent = 2
        k.Time, k.Value = 3, 4
        assert(k.RightTangent == 2 and k.Time == 3 and k.Value == 4)
        k.Interpolation = Mode.Constant
        assert(k.RightTangent == nil, "a non-cubic key drops its right tangent")
        assert(not pcall(function() k.Value = "x" end) and not pcall(function() k.Interpolation = 1 end) and not pcall(function() return k.Foo end))
        assert(not pcall(FloatCurveKey.new, "a", 1) and not pcall(FloatCurveKey.new, 0, CFrame.new()) and not pcall(FloatCurveKey.new, 0, 1, Enum.Material.Air))
        local turn = CFrame.Angles(0, math.rad(90), 0)
        local r = RotationCurveKey.new(1, turn, Mode.Linear)
        assert(typeof(r) == "RotationCurveKey" and r.Value == turn and RotationCurveKey.new(0, turn).Interpolation == Mode.Cubic)
        assert(not pcall(RotationCurveKey.new, 0, 1))
        local v = ValueCurveKey.new(0, "label")
        assert(typeof(v) == "ValueCurveKey" and v.Value == "label" and v.Interpolation == Mode.Constant)
        v.Value = Vector3.one
        assert(v.Value == Vector3.one and ValueCurveKey.new(0, nil).Value == nil)
        local empty = Path2DControlPoint.new()
        assert(typeof(empty) == "Path2DControlPoint" and empty.Position == UDim2.new() and empty.RightTangent == UDim2.new())
        local p = Path2DControlPoint.new(UDim2.fromScale(0.5, 0.5))
        assert(p.Position == UDim2.fromScale(0.5, 0.5) and p.LeftTangent == UDim2.new())
        local q = Path2DControlPoint.new(UDim2.new(), UDim2.fromOffset(-10, 0), UDim2.fromOffset(10, 0))
        assert(q.LeftTangent == UDim2.fromOffset(-10, 0) and q.RightTangent.X.Offset == 10)
        assert(q == Path2DControlPoint.new(UDim2.new(), UDim2.fromOffset(-10, 0), UDim2.fromOffset(10, 0)) and q ~= p)
        assert(not pcall(function() p.Position = UDim2.new() end) and not pcall(Path2DControlPoint.new, Vector2.one))
        assert(headless.client(game.Players.Player1, "return FloatCurveKey.new(0, 1).Value + Path2DControlPoint.new().Position.X.Scale") == 1)
    "#,
        ],
        0,
    );
}

#[test]
fn security_capabilities_catalog_search_params_and_random_clone() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local S = Enum.SecurityCapability
        local caps = SecurityCapabilities.new(S.Players, S.Animation)
        assert(typeof(caps) == "SecurityCapabilities" and caps:Contains(S.Players) and caps:Contains(S.Players, S.Animation))
        assert(not caps:Contains(S.Players, S.Basic) and caps:Contains() and SecurityCapabilities.new():Contains())
        local more = caps:Add(S.Basic, S.Players)
        assert(more:Contains(caps) and more:Contains(S.Basic) and not caps:Contains(S.Basic), "sets are immutable")
        assert(more:Remove(caps) == SecurityCapabilities.new(S.Basic) and caps:Remove(S.Basic) == caps)
        assert(caps:Add(SecurityCapabilities.new(S.Basic)) == more and caps == SecurityCapabilities.new(S.Animation, S.Players))
        assert(SecurityCapabilities.fromCurrent():Contains(more) and #Enum.SecurityCapability:GetEnumItems() > 3)
        assert(not pcall(SecurityCapabilities.new, "Players") and not pcall(caps.Add, caps, 1) and not pcall(function() caps.x = 1 end))
        local script = Instance.new("Script")
        assert(script.Capabilities == SecurityCapabilities.new())
        script.Capabilities = caps
        assert(script.Capabilities == caps and not pcall(function() script.Capabilities = 1 end))
        local params = CatalogSearchParams.new()
        assert(typeof(params) == "CatalogSearchParams" and params.SearchKeyword == "" and params.MinPrice == 0 and params.MaxPrice == 2147483647)
        assert(params.SortType == Enum.CatalogSortType.Relevance and params.SortAggregation == Enum.CatalogSortAggregation.AllTime)
        assert(params.CategoryFilter == Enum.CatalogCategoryFilter.None and params.SalesTypeFilter == Enum.SalesTypeFilter.All)
        assert(params.CreatorType == Enum.CreatorTypeFilter.All and params.CreatorId == 0 and params.CreatorName == "")
        assert(#params.BundleTypes == 0 and #params.AssetTypes == 0 and params.IncludeOffSale == false and params.Limit == 30)
        params.SearchKeyword, params.MinPrice, params.Limit = "Test", 5000, 60
        params.BundleTypes = { Enum.BundleType.Animations, Enum.BundleType.BodyParts }
        local types = params.BundleTypes
        assert(params.SearchKeyword == "Test" and params.MinPrice == 5000 and params.Limit == 60 and #types == 2)
        assert(not pcall(table.insert, types, Enum.BundleType.Animations), "the returned array is read-only")
        assert(not pcall(function() params.BundleTypes = { Enum.AvatarAssetType.Hat } end) and not pcall(function() params.MinPrice = "1" end))
        assert(not pcall(function() params.SortType = Enum.CatalogSortAggregation.AllTime end) and not pcall(function() return params.Nope end))
        assert(CatalogSearchParams.new() ~= CatalogSearchParams.new())
        local r = Random.new(7)
        r:NextNumber()
        local copy = r:Clone()
        for _ = 1, 5 do
            assert(r:NextInteger(1, 1000000) == copy:NextInteger(1, 1000000) and r:NextNumber() == copy:NextNumber())
        end
        copy:NextNumber()
        assert(r:NextNumber() ~= copy:NextNumber(), "a clone advances on its own")
        assert(headless.client(game.Players.Player1, [[
            local r = Random.new(3)
            return r:Clone():NextNumber() == r:NextNumber() and SecurityCapabilities.new():Contains() and CatalogSearchParams.new().Limit == 30
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn older_datatype_spellings_and_functions_match_roblox() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local cf = CFrame.new(1, 2, 3) * CFrame.Angles(0, math.pi / 2, 0)
        local other = CFrame.new(1, 0, 0)
        assert(cf:inverse() == cf:Inverse())
        assert(cf:toWorldSpace(other) == cf:ToWorldSpace(other))
        assert(cf:toObjectSpace(other) == cf:ToObjectSpace(other))
        assert(cf:pointToObjectSpace(Vector3.one) == cf:PointToObjectSpace(Vector3.one))
        assert(cf:vectorToWorldSpace(Vector3.xAxis) == cf:VectorToWorldSpace(Vector3.xAxis))
        assert(select("\35", cf:components()) == 12)
        assert(cf:lerp(CFrame.new(), 0.5) == cf:Lerp(CFrame.new(), 0.5))
        local _, y = cf:toEulerAnglesYXZ()
        assert(math.abs(y - math.pi / 2) < 1e-5)

        local a, b = Vector3.new(-1.5, 2.25, 0), Vector3.new(0, 5, -1)
        assert(Vector3.max(a, b) == Vector3.new(0, 5, 0))
        assert(Vector3.min(a, b, Vector3.new(-3, 0, 0)) == Vector3.new(-3, 0, -1))
        assert(Vector3.max(a) == a)
        assert(Vector3.FromNormalId(Enum.NormalId.Front) == Vector3.new(0, 0, -1))
        assert(Vector3.FromAxis(Enum.Axis.Y) == Vector3.yAxis)
        assert(Vector3.new(1.000001, 2, 3):isClose(Vector3.new(1, 2, 3)))
        assert(not Vector3.new(1.001, 2, 3):isClose(Vector3.new(1, 2, 3)))
        assert(Vector3.new(1.001, 2, 3):isClose(Vector3.new(1, 2, 3), 0.01))
        assert(a:lerp(b, 1) == b)
        assert(Vector2.max(Vector2.new(1, 5), Vector2.new(3, 2)) == Vector2.new(3, 5))
        assert(Vector2.min(Vector2.new(1, 5), Vector2.new(3, 2)) == Vector2.new(1, 2))
        assert(Vector2.zero:lerp(Vector2.new(2, 4), 0.5) == Vector2.new(1, 2))

        local h, s, v = Color3.toHSV(Color3.new(0, 0, 1))
        assert(math.abs(h - 2 / 3) < 1e-6 and s == 1 and v == 1)
        assert(Color3.new(0, 0, 0):lerp(Color3.new(1, 1, 1), 0.5) == Color3.new(0.5, 0.5, 0.5))
        assert(UDim2.new():lerp(UDim2.new(1, 10, 1, 20), 0.5) == UDim2.new(0.5, 5, 0.5, 10))
        assert(BrickColor.New("Bright red") == BrickColor.new("Bright red"))
        assert(BrickColor.New(21).name == "Bright red" and BrickColor.new("Bright red").number == 21)
        assert(typeof(BrickColor.Random()) == "BrickColor")
        assert(Vector2int16.new(3, 4).x == 3 and Vector2int16.new(3, 4).y == 4)
        assert(Vector3int16.new(1, 2, 5).z == 5)

        local ok, err = pcall(Vector3.max)
        assert(not ok and err:find("invalid argument #1 to 'max' %(Vector3 expected, got nil%)"), err)
        ok, err = pcall(Color3.toHSV, 5)
        assert(not ok and err:find("Color3 expected, got number"), err)
        assert(headless.client(game.Players:GetPlayers()[1], [[
            return Vector3.max(Vector3.one, Vector3.zero) == Vector3.one
                and Vector2.min(Vector2.one, Vector2.zero) == Vector2.zero
                and BrickColor.New(1).number == 1
                and select(3, Color3.toHSV(Color3.new(1, 1, 1))) == 1
        ]]))
    "#,
        ],
        0,
    );
}

// EncodingService encodes Base64, hashes with each HashAlgorithm and compresses
// with Zstandard, as Roblox documents.
#[test]
fn encoding_service_base64_hashes_and_compression() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local E = game:GetService("EncodingService")
        local H = Enum.HashAlgorithm
        local function hex(s)
            return (string.gsub(s, ".", function(c)
                return string.format("%02x", string.byte(c))
            end))
        end
        local function fails(fn, text)
            local ok, err = pcall(fn)
            assert(not ok and string.find(tostring(err), text, 1, true), tostring(err))
        end
        -- Base64 with the standard alphabet and padding.
        local encoded = E:Base64Encode(buffer.fromstring("hello world!?"))
        assert(type(encoded) == "buffer" and buffer.tostring(encoded) == "aGVsbG8gd29ybGQhPw==")
        assert(buffer.tostring(E:Base64Encode(buffer.create(0))) == "")
        assert(buffer.tostring(E:Base64Decode(encoded)) == "hello world!?")
        assert(buffer.tostring(E:Base64Decode(buffer.fromstring("+/8="))) == "\251\255")
        fails(function() E:Base64Decode(buffer.fromstring("a$b=")) end, "Failed to decode Base64 data")
        fails(function() E:Base64Decode(buffer.fromstring("aGVsbG8")) end, "Failed to decode Base64 data")
        fails(function() E:Base64Encode("text") end, "Unable to cast string to buffer")
        -- Digests of "abc" from each algorithm's published test vectors.
        local digests = {
            [H.Md5] = "900150983cd24fb0d6963f7d28e17f72",
            [H.Sha1] = "a9993e364706816aba3e25717850c26c9cd0d89d",
            [H.Sha256] = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            [H.Blake2b] = "bddd813c634239723171ef3fee98579b94964e3bb1cb3e427262c8c068d52319",
            [H.Blake3] = "6437b3ac38465133ffb63b75273a8db548c558465d79db03fd359c6cd5bd9d85",
        }
        for algorithm, digest in digests do
            assert(hex(E:ComputeStringHash("abc", algorithm)) == digest, algorithm.Name)
            local out = E:ComputeBufferHash(buffer.fromstring("abc"), algorithm)
            assert(type(out) == "buffer" and hex(buffer.tostring(out)) == digest, algorithm.Name)
        end
        assert(E:ComputeStringHash("abc", "Md5") == E:ComputeStringHash("abc", H.Md5))
        fails(function() E:ComputeStringHash("abc", Enum.Material.Plastic) end, "Unable to cast EnumItem to token")
        -- Zstandard frames record their size, which decompression checks.
        local Z = Enum.CompressionAlgorithm.Zstd
        local text = string.rep("abcdef", 1000)
        local packed = E:CompressBuffer(buffer.fromstring(text), Z)
        assert(buffer.len(packed) < 100 and buffer.readu32(packed, 0) == 0xFD2FB528, buffer.len(packed))
        assert(E:GetDecompressedBufferSize(packed, Z) == #text)
        assert(buffer.tostring(E:DecompressBuffer(packed, Z)) == text)
        local best = E:CompressBuffer(buffer.fromstring(text), Z, 22)
        assert(buffer.tostring(E:DecompressBuffer(best, "Zstd")) == text)
        assert(buffer.len(E:DecompressBuffer(E:CompressBuffer(buffer.create(0), Z), Z)) == 0)
        fails(function() E:CompressBuffer(buffer.fromstring(text), Z, 23) end, "out of range")
        fails(function() E:CompressBuffer(buffer.fromstring(text), Z, -8) end, "out of range")
        local junk = buffer.fromstring("not a zstd frame")
        assert(E:GetDecompressedBufferSize(junk, Z) == nil)
        fails(function() E:DecompressBuffer(junk, Z) end, "Failed to decompress buffer")
        "#,
        ],
        0,
    );
}
#[test]
fn http_requests_go_through_the_fixture() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local http = game:GetService("HttpService")
        local function fails(pattern, f)
            local ok, err = pcall(f)
            assert(not ok and tostring(err):find(pattern, 1, true), tostring(err))
        end
        assert(http:UrlEncode("https://www.roblox.com/discover#/") == "https%3A%2F%2Fwww%2Eroblox%2Ecom%2Fdiscover%23%2F")
        assert(http:UrlEncode("allé -_.~") == "all%C3%A9%20%2D%5F%2E%7E" and http:UrlEncode(5) == "5")
        fails("No headless.http fixture", function() http:RequestAsync({ Url = "https://example.invalid" }) end)
        headless.http = function(method, url, body, headers)
            if url:find("missing") then
                return { StatusCode = 404, StatusMessage = "Not Found", Body = "gone" }
            elseif url:find("forbidden") then
                return { StatusCode = 403 }
            elseif url:find("down") then
                error("HttpError: ConnectFail")
            end
            return { StatusCode = 201, Headers = { ["x-echo"] = headers["x-key"] }, Body = method .. ":" .. (body or "") }
        end
        local started = time()
        local reply = http:RequestAsync({
            Url = "https://example.invalid/items",
            Method = "PATCH",
            Headers = { ["x-key"] = "abc", ["Content-Type"] = "application/json" },
            Body = "{}",
        })
        assert(time() > started, "RequestAsync yields")
        assert(reply.Success and reply.StatusCode == 201 and reply.Headers["x-echo"] == "abc")
        assert(reply.Body == "PATCH:{}" and reply.StatusMessage == "Created")
        local missing = http:RequestAsync({ Url = "http://example.invalid/missing" })
        assert(not missing.Success and missing.StatusCode == 404 and missing.Body == "gone")
        fails("HTTP 404 (Not Found)", function() http:GetAsync("https://example.invalid/missing") end)
        fails("ConnectFail", function() http:RequestAsync({ Url = "https://example.invalid/down" }) end)
        local log = headless.httpRequests
        assert(#log == 4 and log[1].method == "PATCH" and log[1].headers["x-key"] == "abc")
        fails("HTTP 403 (Forbidden)", function() http:GetAsync("https://example.invalid/forbidden") end)
        fails("Body should be empty", function() http:RequestAsync({ Url = "https://e.invalid", Method = "get", Body = "x" }) end)
        fails("Unable to cast table to string", function() http:UrlEncode({}) end)
        headless.http = function(method, url, body, headers)
            return headers["Content-Type"]
        end
        assert(http:PostAsync("https://example.invalid", "a=1", Enum.HttpContentType.ApplicationUrlEncoded) == "application/x-www-form-urlencoded")
        assert(http:PostAsync("https://example.invalid", "{}") == "application/json")
        fails("Invalid request options", function() http:RequestAsync({}) end)
        fails("Unable to cast string to Dictionary", function() http:RequestAsync("x") end)
        fails("URL must be http", function() http:RequestAsync({ Url = "ftp://example.invalid" }) end)
        fails("Body should be empty", function() http:RequestAsync({ Url = "https://e.invalid", Body = "x" }) end)
        fails('Header "User-Agent" is not allowed!', function()
            http:RequestAsync({ Url = "https://e.invalid", Headers = { ["User-Agent"] = "x" } })
        end)
        fails("Timeout value must be greater than 0", function() http:RequestAsync({ Url = "https://e.invalid", Timeout = 0 }) end)
        fails("Unrecognized request option Foo", function() http:RequestAsync({ Url = "https://e.invalid", Foo = 1 }) end)
        for i = 1, 500 - #log do
            http:GetAsync("https://example.invalid")
        end
        fails("Number of requests exceeded limit", function() http:GetAsync("https://example.invalid") end)
        fails("Number of requests exceeded limit", function() http:GetAsync("https://apis.roblox.com.evil.test/x") end)
        assert(http:GetAsync("https://apis.roblox.com/cloud") == "")
        fails("must use HTTPS", function() http:GetAsync("http://apis.roblox.com/cloud") end)
        fails("cannot contain '..'", function() http:GetAsync("https://apis.roblox.com/a/../b") end)
        fails('Header "x-other" is not allowed for Open Cloud requests', function()
            http:GetAsync("https://apis.roblox.com/cloud", false, { ["x-other"] = "1" })
        end)
        assert(http:GetAsync("https://apis.roblox.com/cloud", false, { ["X-Api-Key"] = "k" }) == "")
        task.wait(60)
        http:GetAsync("https://example.invalid")
        for i = 1, 2500 do
            http:GetAsync("https://apis.roblox.com/cloud")
        end
        fails("Number of Open Cloud requests exceeded limit", function() http:GetAsync("https://apis.roblox.com/cloud") end)
        local p = game:GetService("Players").Player1
        headless.client(p, [[
            local http = game:GetService("HttpService")
            local ok, err = pcall(function() http:RequestAsync({ Url = "https://example.invalid" }) end)
            assert(not ok and err:find("can only be executed by game server"), err)
            assert(http:UrlEncode("a b") == "a%20b")
        ]])
    "#,
        ],
        0,
    );
}

#[test]
fn web_stream_clients_open_receive_and_close_through_the_fixture() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local Http = game:GetService("HttpService")
        local Type = Enum.WebStreamClientType
        local State = Enum.WebStreamClientState
        assert(not pcall(Http.CreateWebStreamClient, Http, Type.SSE, { Url = "https://a.test/" }))
        local requests = {}
        headless.webStream = function(kind, request)
            table.insert(requests, kind .. " " .. request.Method .. " " .. request.Url)
            if request.Url:find("missing") then
                return { StatusCode = 404 }
            elseif request.Url:find("broken") then
                error("refused")
            end
            return { Headers = "content-type: text/event-stream", Messages = { "data: one", "data: two" }, Close = request.Url:find("short") ~= nil }
        end
        local log = {}
        local sse = Http:CreateWebStreamClient(Type.SSE, { Url = "https://a.test/short", Method = "POST", Body = "{}" })
        assert(sse.ClassName == "WebStreamClient" and sse.ConnectionState == State.Connecting)
        assert(not pcall(function() sse.ConnectionState = State.Open end))
        sse.Opened:Connect(function(code, headers) table.insert(log, code .. " " .. headers) end)
        sse.MessageReceived:Connect(function(m) table.insert(log, m) end)
        sse.Closed:Connect(function() table.insert(log, "closed") end)
        task.wait(0.2)
        assert(table.concat(log, "|") == "200 content-type: text/event-stream|data: one|data: two|closed", table.concat(log, "|"))
        assert(sse.ConnectionState == State.Closed and requests[1] == "SSE POST https://a.test/short")
        assert(headless.webStreams[1].body == "{}" and headless.webStreams[1].state == "Closed")

        local errors = {}
        for _, url in { "https://a.test/missing", "https://a.test/broken" } do
            local c = Http:CreateWebStreamClient(Type.RawStream, { Url = url })
            c.Error:Connect(function(code, message) table.insert(errors, code .. " " .. message) end)
        end
        task.wait(0.1)
        assert(errors[1] == "404 Not Found" and errors[2]:find("^0 .*refused"), table.concat(errors, "|"))

        -- A WebSocket sends; the test plays the server.
        local ws = Http:CreateWebStreamClient(Type.WebSocket, { Url = "https://a.test/ws" })
        local got = {}
        ws.MessageReceived:Connect(function(m) table.insert(got, m) end)
        ws:Send("hello")
        task.wait(0.1)
        headless.streamMessage(ws, "pushed")
        task.wait()
        assert(table.concat(got, ",") == "data: one,data: two,pushed" and headless.webStreams[4].sent[1] == "hello")
        local open = {}
        for i = 1, 3 do
            table.insert(open, Http:CreateWebStreamClient(Type.SSE, { Url = "https://a.test/" .. i }))
        end
        assert(not pcall(Http.CreateWebStreamClient, Http, Type.SSE, { Url = "https://a.test/5" }))
        open[1]:Close()
        assert(open[1].ConnectionState == State.Closed)
        Http:CreateWebStreamClient(Type.SSE, { Url = "https://a.test/5" })
        headless.failStream(ws, 500, "gone")
        assert(ws.ConnectionState == State.Error)
        assert(not pcall(Http.CreateWebStreamClient, Http, Type.SSE, { Url = "ftp://a.test/" }))
        assert(not pcall(Http.CreateWebStreamClient, Http, "SSE", { Url = "https://a.test/" }))
        local ok, err = pcall(headless.client, game.Players:GetPlayers()[1], [[
            game:GetService("HttpService"):CreateWebStreamClient(Enum.WebStreamClientType.SSE, { Url = "https://a.test/" })
        ]])
        assert(not ok and err:find("server"), err)
        headless.studio = false
        assert(not pcall(Http.CreateWebStreamClient, Http, Type.SSE, { Url = "https://a.test/6" }))
    "#,
        ],
        0,
    );
}

#[test]
fn secrets_reach_http_fixtures_without_showing_their_value() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local http = game:GetService("HttpService")
        headless.secrets = { api = "k3y" }
        local seen = {}
        headless.http = function(method, url, body, headers)
            table.insert(seen, { url = url, auth = headers and headers.Authorization })
            return "ok"
        end
        local secret = http:GetSecret("api")
        assert(typeof(secret) == "Secret" and tostring(secret) == "Secret" and not string.find(tostring(secret:AddSuffix("x")), "k3y"))
        assert(not pcall(function() return secret .. "x" end) and not pcall(http.JSONEncode, http, { secret }))
        assert(not pcall(function() return secret.Value end) and not pcall(function() secret.x = 1 end))
        local ok, err = pcall(http.GetSecret, http, "missing")
        assert(not ok and string.find(err, "Can't find secret with given key"), err)
        local header = secret:AddPrefix("Bearer ")
        assert(http:RequestAsync({ Url = "https://api.example.com/v1", Headers = { Authorization = header } }).Body == "ok")
        assert(seen[1].url == "https://api.example.com/v1" and seen[1].auth == "Bearer k3y")
        local url = secret:addPrefix("https://maps.example.com/?key="):addSuffix("&q=1")
        http:GetAsync(url)
        http:PostAsync(secret:AddPrefix("https://example.com/"), "{}", Enum.HttpContentType.ApplicationJson, false, { Authorization = secret })
        assert(seen[2].url == "https://maps.example.com/?key=k3y&q=1" and seen[3].url == "https://example.com/k3y" and seen[3].auth == "k3y")
        assert(headless.httpRequests[2].url == seen[2].url)
        assert(not pcall(http.RequestAsync, http, { Url = secret }), "the revealed URL must still be http")
        assert(headless.client(game.Players.Player1, [[
            local http = game:GetService("HttpService")
            return not pcall(http.GetSecret, http, "api")
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn remote_events_wait_for_a_listener() {
    run(
        &[
            "--empty",
            "--clients",
            "2",
            "-e",
            r#"
        local remote = Instance.new("RemoteEvent")
        remote.Name = "Early"
        remote.Parent = game:GetService("ReplicatedStorage")
        local p, other = game.Players.Player1, game.Players.Player2
        local payload = {coins=1}
        remote:FireClient(p, payload, nil, p)
        payload.coins = 99
        headless.client(p, "return")
        remote:FireClient(p, {coins=2}, nil, p)
        local listen = [[
            local remote, log = game.ReplicatedStorage.Early, {}
            remote.OnClientEvent:Connect(function(data, empty, who)
                assert(empty == nil and who == game.Players.LocalPlayer)
                table.insert(log, data.coins)
            end)
            assert(#log == 0, "delivery ran before Connect returned")
            task.wait()
            return table.concat(log, ",")
        ]]
        assert(headless.client(p, listen) == "1,2")
        assert(headless.client(p, listen) == "", "queued events were delivered twice")
        assert(headless.client(other, listen) == "", "another player received the events")

        headless.client(p, "game.ReplicatedStorage.Early:FireServer(1)")
        headless.send(other, remote, 2)
        local first, value = remote.OnServerEvent:Wait()
        assert(first == p and value == 1)
        local log = {}
        remote.OnServerEvent:Connect(function(player, n) table.insert(log, player.Name .. n) end)
        headless.send(p, remote, 3)
        task.wait()
        assert(table.concat(log, ",") == "Player22,Player13", table.concat(log, ","))
    "#,
        ],
        0,
    );
    for (count, code) in [("256", 0), ("257", 1)] {
        let source = r#"
            local remote = Instance.new("RemoteEvent")
            remote.Parent = game:GetService("ReplicatedStorage")
            for i = 1, COUNT do headless.send(game.Players.Player1, remote, i) end
            local total = 0
            remote.OnServerEvent:Connect(function(_, i) total += 1 assert(i == total) end)
            task.wait()
            assert(total == 256)
        "#
        .replace("COUNT", count);
        let report = run(&["--empty", "--fail-on-warn", "-e", &source], code);
        if code == 1 {
            let log = report["results"][0]["log"].as_str().unwrap();
            assert!(log.contains("invocation queue exhausted"), "{log}");
        }
    }
}

#[test]
fn queued_remote_events_go_to_the_first_listener() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local p = game.Players.Player1
        local function remote(name)
            local r = Instance.new("RemoteEvent")
            r.Name = name
            r.Parent = game:GetService("ReplicatedStorage")
            return r
        end
        local function listen(r)
            local first, second = {}, {}
            local a = r.OnServerEvent:Connect(function(_, n) table.insert(first, n) end)
            local b = r.OnServerEvent:Connect(function(_, n) table.insert(second, n) end)
            return first, second, a, b
        end

        -- Two listeners connect before the deferred delivery runs.
        local both = remote("Both")
        headless.send(p, both, 1)
        headless.send(p, both, 2)
        local first, second = listen(both)
        headless.send(p, both, 3)
        task.wait()
        assert(table.concat(first, ",") == "1,2,3", "first: " .. table.concat(first, ","))
        assert(table.concat(second, ",") == "3", "second: " .. table.concat(second, ","))
        headless.send(p, both, 4)
        assert(first[4] == 4 and second[2] == 4)

        -- The first listener leaves before delivery, so the next one gets the queue.
        local left = remote("Left")
        headless.send(p, left, 1)
        local gone, kept, a = listen(left)
        a:Disconnect()
        task.wait()
        assert(#gone == 0 and table.concat(kept, ",") == "1", table.concat(kept, ","))

        -- Once takes one queued message, then the next listener takes the rest.
        local once = remote("Once")
        for i = 1, 3 do headless.send(p, once, i) end
        local took, rest = {}, {}
        once.OnServerEvent:Once(function(_, n) table.insert(took, n) end)
        once.OnServerEvent:Connect(function(_, n) table.insert(rest, n) end)
        task.wait()
        assert(table.concat(took, ",") == "1" and table.concat(rest, ",") == "2,3", table.concat(rest, ","))

        -- The same holds on a client.
        local toClient = remote("ToClient")
        headless.sync()
        toClient:FireClient(p, 1)
        toClient:FireClient(p, 2)
        assert(headless.client(p, [[
            local r, first, second = game.ReplicatedStorage.ToClient, {}, {}
            r.OnClientEvent:Connect(function(n) table.insert(first, n) end)
            r.OnClientEvent:Connect(function(n) table.insert(second, n) end)
            task.wait()
            return table.concat(first, ",") .. "|" .. table.concat(second, ",")
        ]]) == "1,2|")
    "#,
        ],
        0,
    );
}

#[test]
fn remote_buffers_are_copied() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local p = game.Players.Player1
        local remote = Instance.new("RemoteEvent")
        remote.Name = "Buf"
        remote.Parent = game:GetService("ReplicatedStorage")
        local function filled(n)
            local b = buffer.create(1)
            buffer.writeu8(b, 0, n)
            return b
        end

        -- Queued before the client exists, then before it connects.
        local sent = filled(1)
        remote:FireClient(p, sent, {nested = sent})
        buffer.writeu8(sent, 0, 2)
        local seen = headless.client(p, [[
            local got, nested
            game.ReplicatedStorage.Buf.OnClientEvent:Once(function(b, t) got, nested = b, t.nested end)
            task.wait()
            local values = buffer.readu8(got, 0) .. "," .. buffer.readu8(nested, 0)
            buffer.writeu8(got, 0, 9)
            buffer.writeu8(nested, 0, 9)
            return values
        ]])
        assert(seen == "1,1", "the client saw the sender's later write: " .. seen)
        assert(buffer.readu8(sent, 0) == 2, "the client changed the sender's buffer")

        -- Delivered at once to a connected client.
        headless.client(p, [[
            game.ReplicatedStorage.Buf.OnClientEvent:Connect(function(b) _G.last = b end)
        ]])
        local direct = filled(5)
        remote:FireClient(p, direct)
        buffer.writeu8(direct, 0, 6)
        assert(headless.client(p, "return buffer.readu8(_G.last, 0)") == 5)

        -- Queued on the server before anything listens.
        headless.client(p, [[
            local b = buffer.create(1)
            buffer.writeu8(b, 0, 7)
            game.ReplicatedStorage.Buf:FireServer(b)
            buffer.writeu8(b, 0, 8)
            _G.mine = b
        ]])
        local _, got = remote.OnServerEvent:Wait()
        assert(buffer.readu8(got, 0) == 7, "the server saw the client's later write")
        buffer.writeu8(got, 0, 0)
        assert(headless.client(p, "return buffer.readu8(_G.mine, 0)") == 8, "the server changed the client's buffer")
    "#,
        ],
        0,
    );
}

#[test]
fn play_delivers_events_sent_from_player_added() {
    let root = tempfile::tempdir().unwrap();
    for (name, source) in [
        (
            "Server.server.luau",
            r#"game.Players.PlayerAdded:Connect(function(player)
                game.ReplicatedStorage.Welcome:FireClient(player, "coins", 10)
            end)"#,
        ),
        (
            "Client.client.luau",
            r#"game.ReplicatedStorage.Welcome.OnClientEvent:Connect(function(kind, amount)
                game.ReplicatedStorage.Ready:FireServer(kind, amount)
            end)"#,
        ),
        (
            "default.project.json",
            r#"{"name":"welcome","tree":{"$className":"DataModel",
                "ReplicatedStorage":{"Welcome":{"$className":"RemoteEvent"},"Ready":{"$className":"RemoteEvent"}},
                "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
                "StarterPlayer":{"StarterPlayerScripts":{"Client":{"$path":"Client.client.luau"}}}}}"#,
        ),
    ] {
        fs::write(root.path().join(name), source).unwrap();
    }
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "2",
            "--strict",
            "-e",
            r#"
            local seen = {}
            game.ReplicatedStorage.Ready.OnServerEvent:Connect(function(player, kind, amount)
                assert(kind == "coins" and amount == 10)
                seen[player.Name] = (seen[player.Name] or 0) + 1
            end)
            task.wait(1)
            assert(seen.Player1 == 1 and seen.Player2 == 1, "client missed its welcome event")
        "#,
        ],
        0,
    );
}

#[test]
fn play_clients_load_after_replicated_first_and_frames_step() {
    let root = tempfile::tempdir().unwrap();
    for (name, source) in [
        (
            "Boot.client.luau",
            r#"local before = game:IsLoaded()
            if not before then game.Loaded:Wait() end
            game.ReplicatedStorage:SetAttribute("boot", tostring(before) .. "/" .. tostring(game:IsLoaded()))"#,
        ),
        (
            "Main.client.luau",
            r#"game.ReplicatedStorage:SetAttribute("main", game:IsLoaded())
            local frames = 0
            game:GetService("RunService").PreAnimation:Connect(function(dt)
                frames += 1
                game.ReplicatedStorage:SetAttribute("frames", frames)
                game.ReplicatedStorage:SetAttribute("dt", dt)
            end)"#,
        ),
        (
            "default.project.json",
            r#"{"name":"load","tree":{"$className":"DataModel",
                "ReplicatedFirst":{"Boot":{"$path":"Boot.client.luau"}},
                "StarterPlayer":{"StarterPlayerScripts":{"Main":{"$path":"Main.client.luau"}}}}}"#,
        ),
    ] {
        fs::write(root.path().join(name), source).unwrap();
    }
    invoke(
        root.path(),
        &[
            "--play",
            "--players",
            "1",
            "--strict",
            "-e",
            r#"
            local run = game:GetService("RunService")
            local steps = 0
            run.PreAnimation:Connect(function(dt) assert(dt > 0) steps += 1 end)
            task.wait(1)
            local p = game.Players:GetPlayers()[1]
            local rs = headless.clientGame(p).ReplicatedStorage
            assert(rs:GetAttribute("boot") == "false/true", rs:GetAttribute("boot"))
            assert(rs:GetAttribute("main") == true and rs:GetAttribute("frames") > 30 and rs:GetAttribute("dt") > 0)
            assert(game:IsLoaded() and steps > 30)
            -- A player's appearance loads with each character.
            local seen
            p.CharacterAppearanceLoaded:Connect(function() seen = p:HasAppearanceLoaded() end)
            assert(p:HasAppearanceLoaded())
            p.Character:Destroy()
            p.Character = nil
            assert(not p:HasAppearanceLoaded())
            p:LoadCharacter()
            assert(seen == true and p:HasAppearanceLoaded())
            assert(headless.client(p, "return game.Players.LocalPlayer:HasAppearanceLoaded()"))
            assert(not run:IsRunMode())
            headless.runMode = true
            assert(run:IsRunMode())
            headless.studio = false
            assert(not run:IsRunMode())
        "#,
        ],
        0,
    );
    // Clients started outside Play are loaded from the start.
    run(
        &[
            "--empty",
            "-e",
            r#"
            local loaded = headless.client(game.Players.Player1, "return game:IsLoaded()")
            assert(loaded and game:IsLoaded())
            local fired = false
            game.Loaded:Connect(function() fired = true end)
            task.wait()
            assert(not fired, "Loaded fires only on clients")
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
fn requires_by_string_inside_a_place() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path();
    for (file, source) in [
        (
            "default.project.json",
            r#"{"name":"Strings","tree":{"$className":"DataModel","ReplicatedStorage":{"$className":"ReplicatedStorage","Shared":{"$path":"src/Shared"}},"ServerScriptService":{"$className":"ServerScriptService","Server":{"$path":"src/Server.server.luau"}}}}"#,
        ),
        ("src/Shared/A.luau", r#"return require("./B")"#),
        (
            "src/Shared/B.luau",
            r#"return { place = script:FindFirstAncestorOfClass("DataModel") }"#,
        ),
        ("src/Shared/Sub/C.luau", r#"return require("../B")"#),
        (
            "src/Shared/Sub/Deep/D.luau",
            r#"return { up = require("../../B"), mid = require("./../C"), root = require("@game/ReplicatedStorage/Shared/Sub/C") }"#,
        ),
        ("src/Shared/E.luau", r#"return require("./Sub/C")"#),
        (
            "src/Shared/Pkg/init.luau",
            r#"return require("@self/Child")"#,
        ),
        ("src/Shared/Pkg/Child.luau", r#"return "child""#),
        ("src/Shared/Broken.luau", r#"return require("./Nope/C")"#),
        ("src/Shared/Plain.luau", r#"return require("B")"#),
        (
            "src/Server.server.luau",
            r#"workspace:SetAttribute("Booted", require("../ReplicatedStorage/Shared/A") ~= nil)"#,
        ),
        ("tests/helper.luau", "return 7"),
        (
            "tests/strings.test.luau",
            r#"
        assert(require("./helper") == 7, "file-based relative require")
        local Shared = game:GetService("ReplicatedStorage").Shared
        local b = require(Shared.B)
        assert(b.place == game and require(Shared.A) == b, "./ shares the Instance cache")
        assert(require(Shared.Sub.C) == b and require(Shared.E) == b, "../ and ./Sub/C")
        local d = require(Shared.Sub.Deep.D)
        assert(d.up == b and d.mid == b and d.root == b, "../../, ./../ and @game/")
        assert(require(Shared.Pkg) == "child", "@self/")
        local ok, err = pcall(require, Shared.Broken)
        assert(not ok and err:find('Cannot require "./Nope/C" from ReplicatedStorage.Shared.Broken: ReplicatedStorage.Shared has no child "Nope"', 1, true), err)
        ok, err = pcall(require, Shared.Plain)
        assert(not ok and err:find('"B" from ReplicatedStorage.Shared.Plain: expected a path starting with "./"', 1, true), err)
        headless.start(game:GetService("ServerScriptService").Server)
        assert(workspace:GetAttribute("Booted"), "a Script requires by string")
        assert(headless.client(game:GetService("Players"):GetPlayers()[1], [[
            local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
            local b, d = require(Shared.B), require(Shared.Sub.Deep.D)
            return b.place == game and require(Shared.A) == b and d.up == b and d.root == b and require(Shared.Pkg) == "child"
        ]]), "a client resolves in its own tree")
    "#,
        ),
    ] {
        let file = path.join(file);
        fs::create_dir_all(file.parent().unwrap()).unwrap();
        fs::write(file, source).unwrap();
    }
    let r = invoke(path, &["--clients", "1", "tests/strings.test.luau"], 0);
    assert_eq!(r["passed"], 1, "{r}");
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
fn network_ping_is_the_round_trip_of_the_latency() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "--network-latency",
            "100",
            "-e",
            r#"
        local a, b = unpack(game.Players:GetPlayers())
        assert(a:GetNetworkPing() == 0.2 and b:GetNetworkPing() == 0.2)
        assert(headless.client(a, "return game.Players.LocalPlayer:GetNetworkPing()") == 0.2)
        -- A client may ask only about its own player.
        local ok, err = headless.client(a, [[
            local other = game.Players:GetPlayers()[2]
            return pcall(other.GetNetworkPing, other)
        ]])
        assert(not ok and err:find("LocalPlayer"), err)
        headless.latency = 0.03
        assert(a:GetNetworkPing() == 0.06)
        -- A fixture value for a user wins.
        headless.ping = { [b.UserId] = 0.5 }
        assert(b:GetNetworkPing() == 0.5 and a:GetNetworkPing() == 0.06)
        headless.latency, headless.ping = 0, nil
        assert(a:GetNetworkPing() == 0)
    "#,
        ],
        0,
    );
}

#[test]
fn network_latency_delays_remotes_invocations_and_replication() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "--network-latency",
            "100",
            "-e",
            r#"
        local p = game.Players.Player1
        local RS = game:GetService("ReplicatedStorage")
        local remote = Instance.new("RemoteEvent", RS)
        local fn = Instance.new("RemoteFunction", RS)
        fn.OnServerInvoke = function(_, x) return x * 2 end
        local arrived
        remote.OnServerEvent:Connect(function() arrived = os.clock() end)
        headless.client(p, [[ _G.seen = nil
            game.ReplicatedStorage.RemoteEvent.OnClientEvent:Connect(function() _G.seen = os.clock() end) ]])
        local sent = os.clock()
        headless.client(p, [[ game.ReplicatedStorage.RemoteEvent:FireServer() ]])
        assert(arrived == nil)
        task.wait(0.15)
        assert(arrived and math.abs(arrived - sent - 0.1) < 0.02, tostring(arrived and arrived - sent))
        sent = os.clock()
        remote:FireClient(p)
        task.wait(0.15)
        local seen = headless.client(p, "return _G.seen")
        assert(seen and math.abs(seen - sent - 0.1) < 0.02)
        local result, took = headless.client(p, [[
            local t = os.clock()
            local r = game.ReplicatedStorage.RemoteFunction:InvokeServer(21)
            return r, os.clock() - t
        ]])
        assert(result == 42 and math.abs(took - 0.2) < 0.02, tostring(took))
        local part = Instance.new("Part", workspace)
        task.wait(0.2)
        part.Transparency = 0.5
        task.wait()
        assert(headless.client(p, "return workspace.Part.Transparency") == 0)
        task.wait(0.15)
        assert(headless.client(p, "return workspace.Part.Transparency") == 0.5)
        headless.latency = 0
        part.Transparency = 0.25
        task.wait()
        assert(headless.client(p, "return workspace.Part.Transparency") == 0.25)
    "#,
        ],
        0,
    );
}

#[test]
fn remote_payload_limits_drops_and_throttling() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local p = game.Players.Player1
        local RS = game:GetService("ReplicatedStorage")
        local fast = Instance.new("UnreliableRemoteEvent")
        fast.Name = "Fast"
        fast.Parent = RS
        local sure = Instance.new("RemoteEvent")
        sure.Name = "Sure"
        sure.Parent = RS
        local unreliableGot, reliableGot = 0, {}
        fast.OnServerEvent:Connect(function(_, n) unreliableGot += 1 end)
        sure.OnServerEvent:Connect(function(_, n) table.insert(reliableGot, n) end)
        task.wait()
        -- Past 1000 bytes an unreliable message is dropped with a warning.
        headless.client(p, [[
            game.ReplicatedStorage.Fast:FireServer(string.rep("x", 1000))
            game.ReplicatedStorage.Fast:FireServer(string.rep("x", 900))
        ]])
        assert(unreliableGot == 1 and headless.droppedMessages[1].reason == "Size")
        -- A client sends about 500 messages a second per remote type.
        headless.client(p, [[
            for i = 1, 600 do
                game.ReplicatedStorage.Fast:FireServer(i)
                game.ReplicatedStorage.Sure:FireServer(i)
            end
        ]])
        local throttled = 0
        for _, d in headless.droppedMessages do
            if d.reason == "Throttled" then
                throttled += 1
            end
        end
        assert(unreliableGot < 501 and throttled == 601 - unreliableGot, unreliableGot .. " " .. throttled)
        assert(#reliableGot < 600)
        task.wait(1)
        assert(#reliableGot == 600 and reliableGot[1] == 1 and reliableGot[600] == 600)
        for i = 2, 600 do
            assert(reliableGot[i] == reliableGot[i - 1] + 1)
        end
        -- A seeded loss rate drops unreliable messages only.
        headless.unreliableLoss = 1
        local before = unreliableGot
        headless.client(p, [[
            game.ReplicatedStorage.Fast:FireServer(1)
            game.ReplicatedStorage.Sure:FireServer(601)
        ]])
        assert(unreliableGot == before and reliableGot[601] == 601)
        assert(headless.droppedMessages[#headless.droppedMessages].reason == "Lost")
        headless.unreliableLoss = 0
        -- Functions arrive as nil and instance keys as strings.
        local got
        sure.OnServerEvent:Connect(function(_, value) got = value end)
        headless.client(p, [[
            game.ReplicatedStorage.Sure:FireServer({ fn = print, [workspace] = true, n = 1 })
        ]])
        task.wait()
        assert(got.fn == nil and got.n == 1 and got.Workspace == true)
    "#,
        ],
        0,
    );
}

#[test]
fn unreliable_remote_events_share_the_remote_event_api() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local p = game.Players.Player1
        local remote = Instance.new("UnreliableRemoteEvent")
        remote.Name = "U"
        remote.Parent = game:GetService("ReplicatedStorage")
        -- Sent before anything listens, so it is discarded rather than queued.
        headless.send(p, remote, 0)
        assert(headless.droppedMessages[1].reason == "NoListener")
        local got = {}
        remote.OnServerEvent:Connect(function(player, n) table.insert(got, player.Name .. ":" .. n) end)
        headless.client(p, [[
            game:GetService("ReplicatedStorage"):WaitForChild("U"):FireServer(7)
        ]])
        task.wait()
        assert(table.concat(got, ",") == "Player1:7", "server got " .. table.concat(got, ","))
        headless.client(p, [[
            _G.seen = {}
            game.ReplicatedStorage.U.OnClientEvent:Connect(function(n, t) table.insert(_G.seen, n .. t.k) end)
        ]])
        remote:FireClient(p, 1, {k = "a"})
        remote:FireAllClients(2, {k = "b"})
        assert(headless.client(p, "return table.concat(_G.seen, ',')") == "1a,2b")
        assert(headless.messages[#headless.messages].remote == remote)
        assert(not pcall(function() remote:FireServer(1) end), "the server fired FireServer")
        assert(not pcall(headless.client, p, "game.ReplicatedStorage.U:FireAllClients(1)"))
    "#,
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
fn remote_function_results_return_only_through_the_scheduler() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local rs = game:GetService("ReplicatedStorage")
        local p = game.Players.Player1
        local remote = Instance.new("RemoteFunction")
        remote.Name = "Resume"
        remote.Parent = rs
        remote.OnServerInvoke = function(_, mode)
            local thread = coroutine.running()
            task.delay(0.05, function()
                if mode == "coroutine.resume" then
                    task.spawn(coroutine.resume, thread)
                else
                    task.spawn(thread)
                end
            end)
            coroutine.yield()
            if mode == "fail" then
                error("handler failed")
            end
            return "done"
        end
        headless.sync()
        local got = headless.client(p, [[
            local remote, out = game.ReplicatedStorage.Resume, {}
            for _, mode in {"coroutine.resume", "task.spawn", "fail"} do
                local result
                task.spawn(function()
                    local ok, value = pcall(remote.InvokeServer, remote, mode)
                    result = if ok then value else "error: " .. tostring(value)
                end)
                local deadline = os.clock() + 2
                while result == nil and os.clock() < deadline do task.wait() end
                table.insert(out, mode .. "=" .. tostring(result))
            end
            return table.concat(out, ",")
        ]])
        assert(string.find(got, "coroutine.resume=nil,task.spawn=done,fail=error: ", 1, true), got)
        assert(string.find(got, "handler failed", 1, true), got)

        -- The same holds for a client callback invoked by the server.
        local ask = Instance.new("RemoteFunction")
        ask.Name = "Ask"
        ask.Parent = rs
        headless.sync()
        headless.client(p, [[
            game.ReplicatedStorage.Ask.OnClientInvoke = function(mode)
                local thread = coroutine.running()
                task.defer(if mode == "coroutine.resume" then coroutine.resume else task.spawn, thread)
                coroutine.yield()
                return "answered"
            end
        ]])
        assert(ask:InvokeClient(p, "task.spawn") == "answered")
        local answer
        local waiting = task.spawn(function() answer = ask:InvokeClient(p, "coroutine.resume") end)
        task.wait(2)
        assert(answer == nil, "a callback resumed by coroutine.resume answered")
        -- That invocation never returns, as in Roblox; stop waiting for it.
        task.cancel(waiting)
    "#,
        ],
        0,
    );
}

#[test]
fn remote_function_invocations_wait_for_a_callback() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local rs = game:GetService("ReplicatedStorage")
        local p = game.Players.Player1
        local late = Instance.new("RemoteFunction")
        late.Name = "Late"
        late.Parent = rs
        local ask = Instance.new("RemoteFunction")
        ask.Name = "Ask"
        ask.Parent = rs
        headless.sync()

        -- The issue's example: the callback arrives one virtual second later.
        task.delay(1, function()
            late.OnServerInvoke = function(_, n) return "late" .. n end
        end)
        local start = os.clock()
        local got = headless.client(p, [[
            local remote, results = game.ReplicatedStorage.Late, {}
            task.spawn(function() results[1] = remote:InvokeServer(1) end)
            results[2] = remote:InvokeServer(2)
            task.wait()
            return results[1] .. "," .. results[2]
        ]])
        assert(got == "late1,late2", got)
        assert(os.clock() - start >= 1, "the invocation did not wait for the callback")

        -- InvokeClient waits for OnClientInvoke the same way.
        headless.startClient(p, [[
            task.wait(1)
            game.ReplicatedStorage.Ask.OnClientInvoke = function(n) return n * 2 end
        ]])
        assert(ask:InvokeClient(p, 21) == 42)
    "#,
        ],
        0,
    );
    for (count, code) in [("256", 0), ("257", 1)] {
        let source = r#"
            local remote = Instance.new("RemoteFunction")
            remote.Name = "Busy"
            remote.Parent = game:GetService("ReplicatedStorage")
            headless.sync()
            local p = game.Players.Player1
            for i = 1, COUNT do
                headless.startClient(p, [[
                    local i = ...
                    _G.got = _G.got or {}
                    _G.got[i] = game.ReplicatedStorage.Busy:InvokeServer(i)
                ]], i)
            end
            remote.OnServerInvoke = function(_, i) return i end
            task.wait()
            assert(headless.client(p, "local n = 0 for i, v in _G.got do assert(i == v) n += 1 end return n") == 256)
        "#
        .replace("COUNT", count);
        let report = run(
            &["--empty", "--clients", "1", "--fail-on-warn", "-e", &source],
            code,
        );
        if code == 1 {
            let log = report["results"][0]["log"].as_str().unwrap();
            assert!(log.contains("invocation queue exhausted"), "{log}");
        }
    }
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
fn ordered_datastore_sorts_pages_and_shares_faults() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local service = game:GetService("DataStoreService")
        local wins = service:GetOrderedDataStore("Wins")
        assert(service:GetOrderedDataStore("Wins") == wins)
        assert(service:GetOrderedDataStore("Wins", "other") ~= wins)
        local standard = service:GetDataStore("Wins")
        standard:SetAsync("a", "text")
        assert(wins:GetAsync("a") == nil, "ordered and standard stores share values")
        for key, value in {a = 5, b = 9, c = 5, d = 1, e = 7} do
            wins:SetAsync(key, value)
        end
        assert(standard:GetAsync("a") == "text")
        local function show(pages)
            local out = {}
            for _, entry in pages:GetCurrentPage() do
                table.insert(out, entry.key .. "=" .. entry.value)
            end
            return table.concat(out, " ")
        end
        local function rejects(expected, fn, ...)
            local ok, err = pcall(fn, ...)
            assert(not ok and string.find(tostring(err), expected, 1, true), tostring(err))
        end

        -- Descending pages; equal values sort by key.
        local pages = wins:GetSortedAsync(false, 2)
        assert(show(pages) == "b=9 e=7" and not pages.IsFinished, show(pages))
        pages:AdvanceToNextPageAsync()
        assert(show(pages) == "a=5 c=5" and not pages.IsFinished, show(pages))
        pages:AdvanceToNextPageAsync()
        assert(show(pages) == "d=1" and pages.IsFinished, show(pages))
        rejects("No pages to advance to.", pages.AdvanceToNextPageAsync, pages)
        assert(show(pages) == "d=1")
        assert(show(wins:GetSortedAsync(true, 3)) == "d=1 a=5 c=5")
        local exact = wins:GetSortedAsync(true, 5)
        assert(show(exact) == "d=1 a=5 c=5 e=7 b=9" and exact.IsFinished)
        local filtered = wins:GetSortedAsync(true, 100, 5, 7)
        assert(show(filtered) == "a=5 c=5 e=7" and filtered.IsFinished, show(filtered))
        assert(show(wins:GetSortedAsync(false, 10, 6)) == "b=9 e=7")
        assert(show(wins:GetSortedAsync(false, 10, nil, 5)) == "a=5 c=5 d=1")
        local empty = wins:GetSortedAsync(true, 10, 100)
        assert(#empty:GetCurrentPage() == 0 and empty.IsFinished)

        -- Pages are a snapshot, and each page is a fresh table.
        local snapshot = wins:GetSortedAsync(false, 10)
        wins:SetAsync("top", 100)
        snapshot:GetCurrentPage()[1].value = 0
        assert(show(snapshot) == "b=9 e=7 a=5 c=5 d=1", show(snapshot))
        assert(show(wins:GetSortedAsync(false, 1)) == "top=100")

        rejects("106: PageSize must be within a predefined range.", wins.GetSortedAsync, wins, true, 0)
        rejects("106: PageSize must be within a predefined range.", wins.GetSortedAsync, wins, true, 101)
        rejects("106: MinValue must be an integer.", wins.GetSortedAsync, wins, true, 10, 1.5)
        rejects("106: MaxValue must be an integer.", wins.GetSortedAsync, wins, true, 10, nil, "9")
        rejects("107: MaxValue must be greater than or equal to MinValue.", wins.GetSortedAsync, wins, true, 10, 9, 1)
        rejects("OrderedDataStore value must be an integer, got 1.5", wins.SetAsync, wins, "a", 1.5)
        rejects("OrderedDataStore value must be an integer, got string", wins.SetAsync, wins, "a", "10")
        rejects("OrderedDataStore value must be an integer, got nil", wins.SetAsync, wins, "a", nil)
        rejects("OrderedDataStore value must be an integer, got inf", wins.SetAsync, wins, "a", math.huge)
        rejects("IncrementAsync delta must be an integer, got 0.5", wins.IncrementAsync, wins, "a", 0.5)
        rejects("OrderedDataStore value must be an integer, got 6.5", wins.UpdateAsync, wins, "a", function(old)
            return old + 1.5
        end)
        rejects("UpdateAsync transform cannot yield", wins.UpdateAsync, wins, "a", function()
            task.wait()
            return 1
        end)
        assert(wins:GetAsync("a") == 5, "a rejected write changed the value")

        wins:SetAsync(42, 3)
        assert(wins:GetAsync("42") == 3, "a number key was not stored as a string")
        rejects("101: Key name can't be empty.", wins.SetAsync, wins, "", 1)
        rejects("102: Key name exceeds the 50 character limit.", wins.GetAsync, wins, string.rep("k", 51))
        assert(wins:RemoveAsync(42) == 3)
        assert(wins:IncrementAsync("d") == 2 and wins:IncrementAsync("new", -4) == -4)
        assert(wins:UpdateAsync("d", function(old) return old * 10 end) == 20)
        assert(wins:UpdateAsync("d", function() return nil end) == nil and wins:GetAsync("d") == 20)
        assert(wins:RemoveAsync("d") == 20 and wins:GetAsync("d") == nil and wins:RemoveAsync("d") == nil)
        assert(show(wins:GetSortedAsync(true, 2)) == "new=-4 a=5")

        assert(headless.client(game.Players.Player1, [[
            return pcall(function() game:GetService("DataStoreService"):GetOrderedDataStore("Wins") end)
        ]]) == false)
    "#,
        ],
        0,
    );
    // Ordered calls use the shared budget and injected faults. A further page
    // is another GetSortedAsync request; a rejected argument uses no budget.
    run(
        &[
            "--empty",
            "--datastore-budget",
            "10",
            "-e",
            r#"
        local service = game:GetService("DataStoreService")
        local store = service:GetOrderedDataStore("Wins")
        local faults = headless.datastore
        local function budget()
            return service:GetRequestBudgetForRequestType(Enum.DataStoreRequestType.GetSortedAsync)
        end
        for i = 1, 3 do
            store:SetAsync("p" .. i, i)
        end
        assert(not pcall(store.GetSortedAsync, store, true, 0))
        assert(not pcall(store.SetAsync, store, "p1", 0.5))
        assert(budget() == 7, "a rejected argument used the budget")
        faults.failNext("GetSortedAsync")
        local ok, err = pcall(store.GetSortedAsync, store, false, 1)
        assert(not ok and string.find(tostring(err), "DataStore GetSortedAsync failed: injected", 1, true), tostring(err))
        local pages = store:GetSortedAsync(false, 1)
        faults.failNext("GetSortedAsync")
        assert(not pcall(pages.AdvanceToNextPageAsync, pages))
        assert(pages:GetCurrentPage()[1].key == "p3", "a failed advance moved the page")
        pages:AdvanceToNextPageAsync()
        assert(pages:GetCurrentPage()[1].key == "p2" and budget() == 3)
        pages:AdvanceToNextPageAsync()
        assert(pages.IsFinished and store:GetAsync("p1") == 1 and budget() == 1)
        store:GetSortedAsync(true, 1)
        local throttled, why = pcall(store.GetSortedAsync, store, true, 1)
        assert(not throttled and string.find(tostring(why), "throttled", 1, true), tostring(why))
        local s = faults.stats()
        assert(s.injected == 2 and s.throttled == 1 and s.succeeded == 8, `{s.injected} {s.throttled} {s.succeeded}`)
    "#,
        ],
        0,
    );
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
fn datastore_keys_and_values_follow_roblox_serialization() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local store = game:GetService("DataStoreService"):GetDataStore("S")
        local function rejects(expected, method, ...)
            local ok, err = pcall(store[method], store, ...)
            assert(not ok and string.find(tostring(err), expected, 1, true), tostring(err))
        end
        rejects("104: Cannot store Vector3", "SetAsync", "k", Vector3.one)
        rejects("104: Cannot store Instance", "SetAsync", "k", workspace)
        rejects("104: Cannot store Function", "SetAsync", "k", print)
        rejects("104: Cannot store string", "SetAsync", "k", "\255")
        rejects("104: Cannot store Dictionary", "SetAsync", "k", {coins = 5, pos = Vector3.one})
        rejects("104: Cannot store Dictionary", "SetAsync", "k", {list = {Vector3.one}})
        rejects("104: Cannot store Array", "SetAsync", "k", {{pos = Vector3.one}})
        rejects("Invalid table key type used", "SetAsync", "k", {[true] = 1})
        rejects("Argument 2 missing or nil", "SetAsync", "k", nil)
        rejects("101: Key name can't be empty.", "SetAsync", "", 1)
        rejects("102: Key name exceeds the 50 character limit.", "GetAsync", string.rep("k", 51))
        rejects("102: Key name exceeds the 50 character limit.", "IncrementAsync", string.rep("k", 51), 1)
        assert(store:GetAsync("k") == nil, "a rejected write changed the store")
        assert(headless.datastore.stats().attempts == 1, "a rejected call used the request budget")

        store:SetAsync(4242, "number key")
        assert(store:GetAsync("4242") == "number key")
        store:SetAsync("ids", {[5] = "a", [10] = "b"})
        local ids = store:GetAsync("ids")
        assert(ids["5"] == "a" and ids["10"] == "b" and ids[5] == nil)
        store:SetAsync("mixed", {1, 2, x = 3})
        local mixed = store:GetAsync("mixed")
        assert(#mixed == 2 and mixed.x == nil)
        store:SetAsync("sparse", {[1] = "a", [3] = "c"})
        assert(store:GetAsync("sparse")[3] == nil)
        store:SetAsync("odd", {score = 0 / 0, best = math.huge})
        local odd = store:GetAsync("odd")
        assert(odd.score ~= odd.score and odd.best == math.huge)

        rejects("104: Cannot store Vector3", "UpdateAsync", "u", function() return Vector3.one end)
        assert(store:GetAsync("u") == nil)
    "#,
        ],
        0,
    );
}

#[test]
fn datastore_versions_key_info_and_listings() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local DataStoreService = game:GetService("DataStoreService")
        local store = DataStoreService:GetDataStore("Profiles")
        local options = Instance.new("DataStoreSetOptions")
        options:SetMetadata({ tier = "gold" })
        assert(options:GetMetadata().tier == "gold")
        local start = DateTime.now().UnixTimestampMillis
        local v1 = store:SetAsync("user_1", { coins = 1 }, { 1 }, options)
        task.wait(1)
        local v2 = store:SetAsync("user_1", { coins = 2 })
        assert(type(v1) == "string" and v1 < v2)
        local value, info = store:GetAsync("user_1")
        assert(value.coins == 2 and info.Version == v2 and info.CreatedTime == start and info.UpdatedTime == start + 1000)
        assert(#info:GetUserIds() == 0 and next(info:GetMetadata()) == nil)
        local old, oldInfo = store:GetVersionAsync("user_1", v1)
        assert(old.coins == 1 and oldInfo:GetUserIds()[1] == 1 and oldInfo:GetMetadata().tier == "gold")
        assert(select("\35", store:GetVersionAsync("user_1", "missing")) == 2 and store:GetVersionAsync("user_1", "missing") == nil)
        assert(store:GetVersionAtTimeAsync("user_1", start + 500).coins == 1)
        assert(store:GetVersionAtTimeAsync("user_1", start - 1) == nil)
        local ok, err = pcall(store.GetVersionAtTimeAsync, store, "user_1", start + 3600000)
        assert(not ok and err:find("ten minutes"), err)

        -- RemoveAsync returns the last value and leaves a deleted version.
        local removed, removedInfo = store:RemoveAsync("user_1")
        assert(removed.coins == 2 and removedInfo.Version == v2)
        assert(store:GetAsync("user_1") == nil and store:RemoveAsync("user_1") == nil)
        local versions = store:ListVersionsAsync("user_1", Enum.SortDirection.Descending):GetCurrentPage()
        assert(#versions == 3 and versions[1].IsDeleted and versions[3].Version == v1 and not versions[3].IsDeleted)
        assert(#store:ListVersionsAsync("user_1", nil, start + 1, start + 1000):GetCurrentPage() == 2)

        -- UpdateAsync passes key info and stores the UserIds and metadata it returns.
        store:SetAsync("user_2", 5)
        local seen
        local result, resultInfo = store:UpdateAsync("user_2", function(current, keyInfo)
            seen = keyInfo.Version
            return current + 1, { 2 }, { note = "bonus" }
        end)
        assert(result == 6 and seen ~= resultInfo.Version and resultInfo:GetUserIds()[1] == 2)
        assert(resultInfo:GetMetadata().note == "bonus")
        store:SetAsync("other", true)

        -- Keys list in order, page by page, with a cursor to resume from.
        local keys = store:ListKeysAsync("user", 1)
        assert(keys:GetCurrentPage()[1].KeyName == "user_1" and not keys.IsFinished and keys.Cursor == "user_2")
        keys:AdvanceToNextPageAsync()
        assert(keys:GetCurrentPage()[1].KeyName == "user_2" and keys.IsFinished and keys.Cursor == "")
        local live = store:ListKeysAsync("", 0, "", true):GetCurrentPage()
        assert(#live == 2 and live[1].KeyName == "other" and live[2].KeyName == "user_2")
        assert(store:ListKeysAsync(nil, nil, "user_2"):GetCurrentPage()[1].KeyName == "user_2")

        -- Data stores with keys are listed by name, across scopes.
        DataStoreService:GetDataStore("Empty")
        DataStoreService:GetDataStore("Profiles", "beta"):SetAsync("k", 1)
        local stores = DataStoreService:ListDataStoresAsync():GetCurrentPage()
        assert(#stores == 1 and stores[1].DataStoreName == "Profiles" and stores[1].CreatedTime == start)
        assert(#DataStoreService:ListDataStoresAsync("Nope"):GetCurrentPage() == 0)

        -- The global store is its own store.
        local global = DataStoreService:GetGlobalDataStore()
        assert(global == DataStoreService:GetGlobalDataStore() and global:GetAsync("other") == nil)
        global:SetAsync("other", 3)
        assert(global:GetAsync("other") == 3 and store:GetAsync("other") == true)

        -- BatchGetAsync is for ordered stores only, and takes a budget slot per key.
        local board = DataStoreService:GetOrderedDataStore("Board")
        board:SetAsync("a", 3)
        local batch = board:BatchGetAsync({ "a", "b" })
        assert(batch.a.value == 3 and batch.b == nil)
        ok, err = pcall(store.BatchGetAsync, store, { "a" })
        assert(not ok and err:find("only supported on OrderedDataStore"), err)
        headless.datastore.configure({ budget = 2 })
        ok, err = pcall(board.BatchGetAsync, board, { "a", "b", "c" })
        assert(not ok and err:find("throttled"), err)
        headless.datastore.configure({ budget = 0 })
        headless.datastore.failNext("ListKeysAsync")
        assert(not pcall(store.ListKeysAsync, store))
    "#,
        ],
        0,
    );
}

#[test]
fn datastore_all_scopes_and_per_type_rate_limits() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local DataStoreService = game:GetService("DataStoreService")
        local options = Instance.new("DataStoreOptions")
        assert(options.AllScopes == false)
        options.AllScopes = true
        local houses = DataStoreService:GetDataStore("Data", "houses")
        houses:SetAsync("house3", 1)
        DataStoreService:GetDataStore("Data"):SetAsync("player_1", 2)
        local all = DataStoreService:GetDataStore("Data", "", options)
        assert(all == DataStoreService:GetDataStore("Data", nil, options))
        assert(not pcall(DataStoreService.GetDataStore, DataStoreService, "Data", "houses", options))
        assert(all:GetAsync("houses/house3") == 1 and all:GetAsync("global/player_1") == 2)
        assert(not pcall(all.GetAsync, all, "house3"))
        all:SetAsync("houses/house4", 9)
        all:IncrementAsync("pets/cat", 3)
        assert(houses:GetAsync("house4") == 9)
        assert(DataStoreService:GetDataStore("Data", "pets"):GetAsync("cat") == 3)
        local keys = {}
        for _, item in all:ListKeysAsync():GetCurrentPage() do
            table.insert(keys, item.KeyName)
        end
        assert(table.concat(keys, ",") == "global/player_1,houses/house3,houses/house4,pets/cat", table.concat(keys, ","))
        keys = {}
        for _, item in all:ListKeysAsync("houses/"):GetCurrentPage() do
            table.insert(keys, item.KeyName)
        end
        assert(table.concat(keys, ",") == "houses/house3,houses/house4")

        local T = Enum.DataStoreRequestType
        -- Reads skip the 4-second cache so that each one makes a request.
        local fresh = Instance.new("DataStoreGetOptions")
        fresh.UseCache = false
        -- Requests count against the default limits from the start; a minute frees them.
        local n = #game:GetService("Players"):GetPlayers()
        assert(DataStoreService:GetRequestBudgetForRequestType(T.StandardRead) < 60 + 40 * n)
        task.wait(61)
        assert(DataStoreService:GetRequestBudgetForRequestType(T.StandardRead) == 60 + 40 * n)
        DataStoreService:SetRateLimitForRequestType(T.StandardRead, 1, 1)
        assert(DataStoreService:GetRequestBudgetForRequestType(T.StandardRead) == 1 + n)
        houses:GetAsync("house3", fresh)
        houses:UpdateAsync("house3", function(v) return v + 1 end)
        assert(DataStoreService:GetRequestBudgetForRequestType(T.StandardRead) == n - 1)
        assert(DataStoreService:GetRequestBudgetForRequestType(T.StandardWrite) == 60 + 40 * n - 1)
        for _ = 1, n - 1 do
            houses:GetAsync("house3", fresh)
        end
        -- Past the limit a request waits in the queue for the window to free.
        local queuedAt = os.clock()
        houses:GetAsync("house3", fresh)
        assert(os.clock() - queuedAt > 50, os.clock() - queuedAt)
        houses:SetAsync("house3", 5)
        local ordered = DataStoreService:GetOrderedDataStore("Scores")
        ordered:SetAsync("a", 1)
        assert(ordered:GetAsync("a") == 1)
        task.wait(61)
        assert(DataStoreService:GetRequestBudgetForRequestType(T.StandardRead) == 3)
        assert(not pcall(DataStoreService.SetRateLimitForRequestType, DataStoreService, T.UpdateAsync, 1, 1))
        assert(not pcall(DataStoreService.SetRateLimitForRequestType, DataStoreService, T.ListAsync, 6, 0))
        assert(not pcall(DataStoreService.SetRateLimitForRequestType, DataStoreService, T.StandardList, 1.5, 0))
        DataStoreService:SetRateLimitForRequestType(T.OrderedRead, 1, 0)
        ordered:GetAsync("a")
        queuedAt = os.clock()
        ordered:GetAsync("a")
        assert(os.clock() - queuedAt > 50)
        assert(houses:GetAsync("house3") == 5)
    "#,
        ],
        0,
    );
}

#[test]
fn datastore_default_limits_queue_and_drop_requests() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local DataStoreService = game:GetService("DataStoreService")
        local T = Enum.DataStoreRequestType
        local n = #game:GetService("Players"):GetPlayers()
        -- Roblox's default limits per minute apply to each request type.
        local expected = {
            StandardRead = 60 + 40 * n, StandardWrite = 60 + 40 * n, StandardList = 5 + 2 * n,
            StandardRemove = 60 + 40 * n, OrderedRead = 60 + 40 * n, OrderedWrite = 30 + 5 * n,
            OrderedList = 5 + 2 * n, OrderedRemove = 30 + 5 * n,
        }
        for name, budget in expected do
            assert(DataStoreService:GetRequestBudgetForRequestType(T[name]) == budget, name)
        end
        assert(DataStoreService:GetRequestBudgetForRequestType(T.GetAsync) == math.huge)
        -- Ordered writes run out first; the next ones queue, up to 30, and the rest drop.
        local scores = DataStoreService:GetOrderedDataStore("Scores")
        local limit = expected.OrderedWrite
        local done, dropped, errors = 0, 0, {}
        for i = 1, limit + 35 do
            task.spawn(function()
                local ok, err = pcall(scores.SetAsync, scores, "k" .. i, i)
                if ok then
                    done += 1
                else
                    dropped += 1
                    table.insert(errors, err)
                end
            end)
        end
        task.wait(1)
        assert(done == limit and dropped == 5, done .. " " .. dropped)
        assert(errors[1]:find("OrderedWrite request was throttled by game server limits or the request queue was full.", 1, true), errors[1])
        assert(headless.datastore.stats().queued == 30)
        task.wait(65)
        assert(done == limit + 30, done)
        -- Reads keep their own budget meanwhile, and the limits can be turned off.
        assert(scores:GetAsync("k1") == 1)
        headless.datastore.configure({ defaultLimits = 0 })
        assert(DataStoreService:GetRequestBudgetForRequestType(T.OrderedWrite) == math.huge)
        for i = 1, limit + 5 do
            scores:SetAsync("again" .. i, i)
        end
        assert(not pcall(headless.datastore.configure, { defaultLimits = 2 }))
    "#,
        ],
        0,
    );
}

#[test]
fn get_async_caches_keys_for_four_seconds() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local DataStoreService = game:GetService("DataStoreService")
        local scoped = DataStoreService:GetDataStore("Cache")
        local options = Instance.new("DataStoreOptions")
        options.AllScopes = true
        local all = DataStoreService:GetDataStore("Cache", "", options)
        local fresh = Instance.new("DataStoreGetOptions")
        assert(fresh.UseCache == true)
        fresh.UseCache = false
        fresh.UseCache = 1
        assert(fresh.UseCache == true)
        fresh.UseCache = false
        all:SetAsync("global/coins", 1)
        assert(scoped:GetAsync("coins") == 1)
        local attempts = headless.datastore.stats().attempts
        -- Another store object writes the key: this one keeps its cached copy.
        all:SetAsync("global/coins", 2)
        assert(scoped:GetAsync("coins") == 1)
        assert(headless.datastore.stats().attempts == attempts + 1)
        assert(scoped:GetAsync("coins", fresh) == 2)
        all:SetAsync("global/coins", 3)
        assert(scoped:GetAsync("coins") == 2)
        task.wait(4)
        assert(scoped:GetAsync("coins") == 3)
        -- Its own writes reach its cache at once.
        scoped:SetAsync("coins", 4)
        all:SetAsync("global/coins", 5)
        assert(scoped:GetAsync("coins") == 4)
        scoped:IncrementAsync("coins", 1)
        assert(scoped:GetAsync("coins") == 6)
        scoped:RemoveAsync("coins")
        assert(scoped:GetAsync("coins") == nil)
        assert(not pcall(scoped.GetAsync, scoped, "coins", Instance.new("Part")))
    "#,
        ],
        0,
    );
}

#[test]
fn datastore_update_async_returns_the_stored_value_and_charges_its_read() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local store = game:GetService("DataStoreService"):GetDataStore("S")
        local given = {[5] = "a", list = {1, 2, x = 3}}
        local returned = store:UpdateAsync("ids", function() return given end)
        assert(returned ~= given, "UpdateAsync returned the transform's own table")
        assert(returned["5"] == "a" and returned[5] == nil, "UpdateAsync kept a number key")
        assert(#returned.list == 2 and returned.list.x == nil, "UpdateAsync kept a non-sequence key")
        returned["5"] = "changed"
        assert(store:GetAsync("ids")["5"] == "a", "changing the returned table changed the store")
        assert(store:UpdateAsync("ids", function() return nil end) == nil)
        assert(store:GetAsync("ids")["5"] == "a")
    "#,
        ],
        0,
    );
    // UpdateAsync reads before it calls the transform, and Roblox charges that
    // read even when the transform's value cannot be stored.
    run(
        &[
            "--empty",
            "--datastore-budget",
            "1",
            "-e",
            r#"
        local service = game:GetService("DataStoreService")
        local store = service:GetDataStore("S")
        local function budget()
            return service:GetRequestBudgetForRequestType(Enum.DataStoreRequestType.UpdateAsync)
        end
        assert(not pcall(store.SetAsync, store, "k", Vector3.one))
        assert(not pcall(store.UpdateAsync, store, "", function() return 1 end))
        assert(budget() == 1, "a key or value rejected before the request used the budget")
        local ok, err = pcall(store.UpdateAsync, store, "k", function() return Vector3.one end)
        assert(not ok and string.find(tostring(err), "104: Cannot store Vector3", 1, true), tostring(err))
        assert(budget() == 0, "the read of a rejected UpdateAsync was not charged")
        -- The simulator has one budget, so the next call waits for that slot.
        local throttled, why = pcall(store.SetAsync, store, "k", 1)
        assert(not throttled and string.find(tostring(why), "throttled", 1, true), tostring(why))
    "#,
        ],
        0,
    );
}

#[test]
fn datastore_keys_have_throughput_limits() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local store = game:GetService("DataStoreService"):GetDataStore("Big")
        local fresh = Instance.new("DataStoreGetOptions")
        fresh.UseCache = false
        local function throttled(ok, err)
            return not ok and string.find(tostring(err), "KeyThrottled", 1, true) ~= nil
        end
        -- A value of 1048574 characters serializes to exactly 1024 KB, so four
        -- writes reach the 4 MB a minute and the next write of any size fails.
        local mb = string.rep("x", 1048574)
        for _ = 1, 4 do
            store:SetAsync("save", mb)
        end
        local ok, err = pcall(store.SetAsync, store, "save", 1)
        assert(throttled(ok, err), tostring(err))
        assert(throttled(pcall(store.RemoveAsync, store, "save")))
        assert(store:GetAsync("save", fresh) == mb, "a throttled write changed the key")
        -- Other keys keep their own limit.
        store:SetAsync("other", mb)
        -- One byte more rounds each request up to 1025 KB, so the fourth write fails.
        task.wait(60)
        local over = mb .. "x"
        for _ = 1, 3 do
            store:SetAsync("save", over)
        end
        assert(throttled(pcall(store.SetAsync, store, "save", over)))
        assert(throttled(pcall(store.UpdateAsync, store, "save", function() return over end)))
        -- Reads have 25 MB a minute, UpdateAsync's included; cached reads are free.
        task.wait(60)
        for _ = 1, 24 do
            assert(store:GetAsync("save", fresh) == over)
        end
        assert(throttled(pcall(store.GetAsync, store, "save", fresh)))
        assert(throttled(pcall(store.UpdateAsync, store, "save", function() return 1 end)))
        assert(store:GetAsync("other") == mb)
        task.wait(60)
        assert(store:UpdateAsync("save", function(old) return #old end) == #over)
        assert(headless.datastore.stats().throttled == 6, headless.datastore.stats().throttled)
        -- Values longer than 4,194,304 characters fail before the request.
        local attempts = headless.datastore.stats().attempts
        local most = string.rep("y", 4194302)
        local tooBig, why = pcall(store.SetAsync, store, "max", most .. "y")
        assert(not tooBig and string.find(tostring(why), "105: Serialized value exceeds 4MB limit.", 1, true), tostring(why))
        assert(headless.datastore.stats().attempts == attempts)
        store:SetAsync("max", most)
        assert(not pcall(store.UpdateAsync, store, "max2", function() return most .. "y" end))
    "#,
        ],
        0,
    );
}

#[test]
fn other_servers_delay_messages_and_conflict_with_updates() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local messaging = game:GetService("MessagingService")
        -- Other servers receive this server's messages, and both wait out the delay.
        local log = {}
        local start = os.clock()
        local function note(who)
            return function(m)
                table.insert(log, string.format("%s:%s@%.1f", who, tostring(m.Data), os.clock() - start))
            end
        end
        local other = headless.messaging.subscribe("chat", note("other"))
        messaging:SubscribeAsync("chat", note("here"))
        headless.messaging.delay = 1.5
        start = os.clock()
        messaging:PublishAsync("chat", "hi")
        assert(#log == 0 and os.clock() - start < 0.1)
        headless.messaging.publish("chat", "yo")
        task.wait(1)
        assert(#log == 0)
        task.wait(1)
        assert(table.concat(log, " ") == "here:hi@1.5 other:hi@1.5 here:yo@1.5", table.concat(log, " "))
        other:Disconnect()
        headless.messaging.delay = 0
        messaging:PublishAsync("chat", "again")
        assert(#log == 4 and log[4]:find("here:again"))
        local ok, err = pcall(headless.messaging.subscribe, "chat", 5)
        assert(not ok and err:find("callback"), err)
        -- An update whose key changes between its read and its write runs again.
        local stores = game:GetService("MemoryStoreService")
        for _, kind in { "sorted", "hash" } do
            local map = if kind == "sorted" then stores:GetSortedMap("Board") else stores:GetHashMap("Board")
            map:SetAsync("score", 1, 60)
            local seen, result = {}, nil
            task.spawn(function()
                result = map:UpdateAsync("score", function(old)
                    table.insert(seen, old)
                    return old + 10
                end, 60)
            end)
            map:SetAsync("score", 100, 60)
            task.wait(0.1)
            assert(table.concat(seen, ",") == "1,100" and result == 110 and map:GetAsync("score") == 110, kind .. " " .. table.concat(seen, ","))
            -- Without a competing write it runs once, and returning nil cancels.
            table.clear(seen)
            assert(map:UpdateAsync("score", function(old) table.insert(seen, old) return nil end, 60) == nil)
            assert(#seen == 1 and map:GetAsync("score") == 110)
        end
        assert(headless.memoryStore.stats().conflicts == 2)
    "#,
        ],
        0,
    );
}

#[test]
fn messaging_delivers_within_the_worker_and_applies_limits() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local messaging = game:GetService("MessagingService")
        local got = {}
        local connection = messaging:SubscribeAsync("news", function(message)
            table.insert(got, message)
        end)
        assert(connection.Connected)
        local start = os.clock()
        messaging:PublishAsync("news", { n = 1, [5] = "x", list = { 1, 2 } })
        assert(os.clock() > start, "PublishAsync yields")
        task.wait()
        assert(#got == 1, #got)
        local m = got[1]
        assert(m.Data.n == 1 and m.Data["5"] == "x" and m.Data[5] == nil and #m.Data.list == 2)
        assert(type(m.Sent) == "number" and math.abs(m.Sent - workspace:GetServerTimeNow()) < 1, m.Sent)
        messaging:PublishAsync("other", 1)
        headless.messaging.publish("news", "from another server")
        task.wait()
        assert(#got == 2 and got[2].Data == "from another server")
        local published = headless.messaging.published
        assert(#published == 2 and published[1].topic == "news" and published[1].data.n == 1 and published[2].topic == "other")
        connection:Disconnect()
        messaging:PublishAsync("news", 2)
        task.wait()
        assert(#got == 2, "a disconnected subscription still received messages")
        local function fails(pattern, f, ...)
            local ok, err = pcall(f, ...)
            assert(not ok and tostring(err):find(pattern, 1, true), tostring(err))
        end
        fails("1 to 80 characters", messaging.PublishAsync, messaging, "", 1)
        fails("1 to 80 characters", messaging.SubscribeAsync, messaging, string.rep("t", 81), print)
        fails("1 kB", messaging.PublishAsync, messaging, "news", string.rep("a", 1100))
        fails("cannot send", messaging.PublishAsync, messaging, "news", Vector3.one)
        fails("callback", messaging.SubscribeAsync, messaging, "news", nil)
        -- One player allows 20 + 8 subscriptions.
        local held = {}
        for i = 1, 28 do
            table.insert(held, messaging:SubscribeAsync("t" .. i, print))
        end
        fails("subscriptions per server", messaging.SubscribeAsync, messaging, "t29", print)
        held[1]:Disconnect()
        held[2]:Disconnect()
        messaging:SubscribeAsync("t29", print)
        -- One server receives 40 + 80 messages a minute on a topic; the rest are dropped.
        local count = 0
        messaging:SubscribeAsync("busy", function()
            count += 1
        end)
        for _ = 1, 121 do
            headless.messaging.publish("busy", true)
        end
        task.wait()
        assert(count == 120 and headless.messaging.dropped == 1, count)
        task.wait(60)
        headless.messaging.publish("busy", true)
        task.wait()
        assert(count == 121)
        -- A topic named "all" has its own limit, apart from the game-wide one.
        held[3]:Disconnect()
        local everyone = 0
        messaging:SubscribeAsync("all", function()
            everyone += 1
        end)
        for _ = 1, 120 do
            headless.messaging.publish("all", true)
        end
        task.wait()
        assert(everyone == 120, everyone)
        -- Clients cannot use MessagingService.
        local p = game.Players.Player1
        local ok, err = pcall(headless.client, p, "game:GetService('MessagingService'):PublishAsync('news', 1)")
        assert(not ok and err:find("from the server"), err)
    "#,
        ],
        0,
    );
}

#[test]
fn data_limits_expire_versions_and_throttle_partitions_and_keys() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        -- A version expires 30 days after a later write replaces it; the latest stays.
        local ds = game:GetService("DataStoreService"):GetDataStore("Saves")
        ds:SetAsync("k", 1)
        task.wait(1)
        ds:SetAsync("k", 2)
        local first = ds:ListVersionsAsync("k"):GetCurrentPage()
        assert(#first == 2)
        task.wait(29 * 86400)
        assert(#ds:ListVersionsAsync("k"):GetCurrentPage() == 2 and ds:GetVersionAsync("k", first[1].Version) == 1)
        task.wait(2 * 86400)
        local left = ds:ListVersionsAsync("k"):GetCurrentPage()
        assert(#left == 1 and left[1].Version == first[2].Version and ds:GetAsync("k") == 2)
        assert(ds:GetVersionAsync("k", first[1].Version) == nil)

        -- Concurrent users on other servers raise the experience's quotas, so a sorted
        -- map's partition limit of about 30,000 units a minute is what throttles it.
        local MS = game:GetService("MemoryStoreService")
        headless.memoryStore.users = 1000
        local map = MS:GetSortedMap("Board")
        for i = 1, 200 do
            task.spawn(map.SetAsync, map, "k" .. i, i, 600, i)
        end
        task.wait(0.1)
        local reads, err = 0, nil
        while reads < 200 do
            local ok, e = pcall(map.GetRangeAsync, map, Enum.SortDirection.Ascending, 200)
            if not ok then
                err = e
                break
            end
            reads += 1
        end
        assert(reads == 149 and err:find("Code: PartitionRequestsOverLimit"), err)
        local other = MS:GetSortedMap("Other")
        assert(pcall(other.SetAsync, other, "a", 1, 60))
        task.wait(61)
        assert(pcall(map.GetAsync, map, "k1"))

        -- A hash map key takes about 5,000 write units a minute; other keys and reads
        -- of the key go on.
        local hash = MS:GetHashMap("Hot")
        local failed, message = 0, nil
        for i = 1, 5100 do
            task.spawn(function()
                local ok, e = pcall(hash.SetAsync, hash, "hot", i, 60)
                if not ok then
                    failed += 1
                    message = e
                end
            end)
        end
        task.wait(0.2)
        assert(failed == 100 and message:find("PartitionRequestsOverLimit"), failed)
        assert(pcall(hash.SetAsync, hash, "cold", 1, 60) and hash:GetAsync("hot") == 5000)
        assert(not pcall(hash.UpdateAsync, hash, "hot", function(v) return v end, 60))
        "#,
        ],
        0,
    );
}
#[test]
fn memory_stores_sort_queue_and_expire_on_the_virtual_clock() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local service = game:GetService("MemoryStoreService")
        local function fails(pattern, f, ...)
            local ok, err = pcall(f, ...)
            assert(not ok and tostring(err):find(pattern, 1, true), tostring(err))
        end
        -- Sorted maps order numeric sort keys, then string sort keys, then none, then by key.
        local map = service:GetSortedMap("Leaderboard")
        assert(typeof(map) == "Instance" and map:IsA("MemoryStoreSortedMap") and service:GetSortedMap("Leaderboard") == map)
        local start = os.clock()
        assert(map:SetAsync("player1", { score = 1 }, 30, -1) == false and os.clock() > start, "SetAsync yields")
        map:SetAsync("player2", 2, 30, 0)
        map:SetAsync("player5", 5, 30, 1)
        map:SetAsync("player4", 4, 30, 1)
        map:SetAsync("player3", 3, 30, 3.14)
        map:SetAsync("player6", 6, 30, "someString")
        map:SetAsync("player0", 0, 30)
        assert(map:SetAsync(7, 7, 60) == false and map:SetAsync("7", 7, 60) == true, "number keys become strings")
        local function keys(items)
            local list = {}
            for _, item in items do
                table.insert(list, item.key)
            end
            return table.concat(list, ",")
        end
        local all = map:GetRangeAsync(Enum.SortDirection.Ascending, 200)
        assert(keys(all) == "player1,player2,player4,player5,player3,player6,7,player0", keys(all))
        assert(all[1].value.score == 1 and all[1].sortKey == -1 and all[8].sortKey == nil)
        assert(keys(map:GetRangeAsync(Enum.SortDirection.Descending, 2)) == "player0,7")
        -- Bounds are exclusive; a bound with only a sort key excludes that sort key.
        local page = map:GetRangeAsync(Enum.SortDirection.Ascending, 2, { key = "player2", sortKey = 0 })
        assert(keys(page) == "player4,player5", keys(page))
        assert(keys(map:GetRangeAsync(Enum.SortDirection.Ascending, 10, { sortKey = 0 }, { sortKey = 3.14 })) == "player4,player5")
        assert(keys(map:GetRangeAsync(Enum.SortDirection.Ascending, 10, { key = "7" })) == "player0")
        local value, sortKey = map:GetAsync("player3")
        assert(value == 3 and sortKey == 3.14)
        assert(map:GetSizeAsync() == 8)
        local newValue, newSort = map:UpdateAsync("player0", function(old, oldSort)
            assert(old == 0 and oldSort == nil)
            return { kills = 2 }, 10
        end, 30)
        assert(newValue.kills == 2 and newSort == 10 and select(2, map:GetAsync("player0")) == 10)
        assert(map:UpdateAsync("player0", function() return nil end, 30) == nil and map:GetAsync("player0").kills == 2)
        fails("TransformCallbackFailed", map.UpdateAsync, map, "player0", function() task.wait() return 1 end, 30)
        fails("TransformCallbackFailed", map.UpdateAsync, map, "player0", function() error("boom") end, 30)
        map:RemoveAsync("player0")
        assert(map:GetAsync("player0") == nil and map:GetSizeAsync() == 7)
        -- Items expire on the virtual clock.
        task.wait(31)
        assert(map:GetSizeAsync() == 1 and map:GetAsync("player1") == nil and map:GetAsync("7") == 7)
        fails("InvalidExpirationTime", map.SetAsync, map, "k", 1, 3888001)
        fails("InvalidRequest", map.SetAsync, map, string.rep("k", 129), 1, 30)
        fails("InvalidRequest", map.SetAsync, map, "k", Vector3.one, 30)
        fails("Unable to convert sortKey", map.SetAsync, map, "k", 1, 30, true)
        fails("ItemValueSizeTooLarge", map.SetAsync, map, "k", string.rep("v", 33 * 1024), 30)
        fails("InvalidRequest", map.GetRangeAsync, map, Enum.SortDirection.Ascending, 201)
        -- Hash maps.
        local hash = service:GetHashMap("Inventory")
        assert(hash:IsA("MemoryStoreHashMap") and hash:SetAsync("wood", 1, 60) == false and hash:SetAsync("wood", 2, 60) == true)
        assert(hash:GetAsync("wood") == 2 and hash:GetAsync("stone") == nil)
        assert(hash:UpdateAsync("wood", function(old) return old + 3 end, 60) == 5 and hash:GetAsync("wood") == 5)
        for i = 1, 5 do
            hash:SetAsync("item" .. i, i, 60)
        end
        hash:RemoveAsync("wood")
        local pages = hash:ListItemsAsync(2)
        assert(pages:IsA("MemoryStoreHashMapPages") and not pages.IsFinished)
        local seen = {}
        while true do
            for _, entry in pages:GetCurrentPage() do
                seen[entry.key] = entry.value
            end
            if pages.IsFinished then
                break
            end
            pages:AdvanceToNextPageAsync()
        end
        assert(seen.item1 == 1 and seen.item5 == 5 and seen.wood == nil)
        fails("No pages", pages.AdvanceToNextPageAsync, pages)
        fails("InvalidRequest", hash.ListItemsAsync, hash, 0)
        -- Queues return higher priority first, then in order of addition.
        local queue = service:GetQueue("Matchmaking", 5)
        assert(queue:IsA("MemoryStoreQueue"))
        queue:AddAsync("a", 60)
        queue:AddAsync("b", 60)
        queue:AddAsync("vip", 60, 10)
        local items, id = queue:ReadAsync(2)
        assert(#items == 2 and items[1] == "vip" and items[2] == "a" and type(id) == "string")
        assert(queue:GetSizeAsync() == 3 and queue:GetSizeAsync(true) == 1)
        -- Another queue object of the same name shares the items, with its own timeout.
        local other = service:GetQueue("Matchmaking")
        local rest = other:ReadAsync(5, false, 0)
        assert(#rest == 1 and rest[1] == "b")
        local none, noId = other:ReadAsync(1, false, 0)
        assert(#none == 0 and noId == nil)
        queue:RemoveAsync(id)
        assert(queue:GetSizeAsync() == 1)
        -- allOrNothing waits for enough items, polling every two seconds.
        local t = os.clock()
        local got = queue:ReadAsync(2, true, 3)
        assert(#got == 0 and os.clock() - t >= 2, os.clock() - t)
        -- Unremoved items become visible again after the invisibility timeout.
        task.wait(30)
        local again = queue:ReadAsync(1, false, 0)
        assert(#again == 1 and again[1] == "b")
        -- A waiting read returns once an item arrives.
        task.delay(3, function()
            queue:AddAsync("late", 60)
        end)
        local late = queue:ReadAsync(1)
        assert(late[1] == "late")
        fails("InvalidRequest", queue.ReadAsync, queue, 101)
        -- Planned faults, the request quota and the memory quota.
        headless.memoryStore.failNext("GetAsync")
        fails("Code: InternalError", hash.GetAsync, hash, "item1")
        assert(hash:GetAsync("item1") == 1)
        local stats = headless.memoryStore.stats()
        assert(stats.injected == 1 and stats.units > 0 and stats.memory > 0 and stats.quota > 64 * 1024, stats.units)
        local big = string.rep("x", 30 * 1024)
        hash:SetAsync("big1", big, 60)
        hash:SetAsync("big2", big, 60)
        fails("TotalMemoryOverLimit", hash.SetAsync, hash, "big3", big, 60)
        hash:SetAsync("big2", "small", 60)
        hash:SetAsync("big3", big, 60)
        task.wait(60)
        for _ = 1, 1120 - headless.memoryStore.stats().units do
            hash:GetAsync("x")
        end
        fails("RequestThrottled", hash.GetAsync, hash, "x")
        assert(headless.memoryStore.stats().throttled == 1)
        task.wait(60)
        assert(hash:GetAsync("x") == nil)
        -- Clients cannot use memory stores.
        local ok, err = pcall(headless.client, game.Players.Player1, "game:GetService('MemoryStoreService'):GetHashMap('Inventory')")
        assert(not ok and err:find("InvalidClientAccess"), err)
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
fn script_errors_and_logs_reach_script_context_and_log_service() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local LogService = game:GetService("LogService")
        local seen = {}
        LogService.MessageOut:Connect(function(m, kind, context) table.insert(seen, { m, kind, context }) end)
        print("hello", 1, true)
        warn("careful")
        LogService:Info("User {name} has {count} items {{x}} {missing}", { name = "Alice", count = 42 })
        LogService:Output("Touched {part}", { part = workspace, 7 })
        assert(seen[1][1] == "hello 1 true" and seen[1][2] == Enum.MessageType.MessageOutput and seen[1][3] == nil)
        assert(seen[2][1] == "careful" and seen[2][2] == Enum.MessageType.MessageWarning)
        assert(seen[3][1] == "User Alice has 42 items {x} {missing}" and seen[3][2] == Enum.MessageType.MessageInfo, seen[3][1])
        assert(seen[4][1] == "Touched Workspace" and seen[4][3].part == "Workspace" and seen[4][3]["1"] == 7)
        local ok, err = pcall(function() LogService:Error("Failed: {reason}", { reason = "timeout" }) end)
        assert(not ok and err.message == "Failed: timeout" and err.template == "Failed: {reason}")
        assert(err.context.reason == "timeout" and tostring(err) == "Failed: timeout" and type(err.stack) == "string")
        assert(not pcall(function() LogService:Log(Enum.MessageType.MessageError, "x") end))
        LogService:Log(Enum.MessageType.MessageWarning, "low {hp}", { hp = 5 })
        assert(seen[5][1] == "Failed: timeout" and seen[5][2] == Enum.MessageType.MessageError and seen[7][1] == "low 5")
        local history = LogService:GetLogHistory()
        assert(#history == 7 and history[1].message == "hello 1 true" and history[3].context.count == 42)
        assert(history[2].messageType == Enum.MessageType.MessageWarning and type(history[1].timestamp) == "number")
        LogService:ClearOutput()
        assert(#LogService:GetLogHistory() == 0)
        for i = 1, 600 do LogService:Output(tostring(i)) end
        history = LogService:GetLogHistory()
        assert(#history == 512 and history[1].message == "89")
        assert(not pcall(function() return LogService:GetLogHistoryAsync(User.fromId(0)) end))
        -- Loggers fire MessageOut on themselves and each ancestor, and never throw.
        local combat = LogService:GetLogger("Combat")
        local damage = combat:GetLogger("Damage")
        assert(damage.Name == "Damage" and damage.FullPath == "Combat.Damage" and combat.FullPath == "Combat")
        assert(LogService:GetLogger("Combat") == combat and combat:GetLogger("Damage") == damage)
        local heard = {}
        combat.MessageOut:Connect(function(m, kind) table.insert(heard, m) end)
        damage:Error("Hit for {amount}", { amount = 10 })
        damage:Log(Enum.MessageType.MessageError, "again")
        assert(table.concat(heard, ",") == "Hit for 10,again" and seen[#seen][1] == "again")
        for _, bad in { "", "a.b", "a\nb" } do
            assert(not pcall(function() LogService:GetLogger(bad) end))
        end
        -- Each client has its own log.
        local p = game.Players.Player1
        local before = #seen
        headless.client(p, [[
            _G.out = {}
            game:GetService("LogService").MessageOut:Connect(function(m) table.insert(_G.out, m) end)
            print("from client")
        ]])
        assert(#seen == before and headless.client(p, "return _G.out[1]") == "from client")
        -- Errors that end a script's thread fire ScriptContext.Error where they ran.
        local errors = {}
        game:GetService("ScriptContext").Error:Connect(function(m, trace, s) table.insert(errors, { m, trace, s }) end)
        headless.allowScriptErrors = true
        local s = Instance.new("Script")
        s.Name = "Broken"
        s.Source = "local function boom() error('kaboom') end\nboom()"
        s.Parent = game:GetService("ServerScriptService")
        headless.start(s)
        assert(#errors == 1 and errors[1][1] == "ServerScriptService.Broken:1: kaboom" and errors[1][3] == s, errors[1] and errors[1][1])
        assert(errors[1][2]:find("ServerScriptService.Broken:1 function boom", 1, true), errors[1][2])
        assert(headless.scriptErrors[1].script == s and LogService:GetLogHistory()[#LogService:GetLogHistory()].messageType == Enum.MessageType.MessageError)
        headless.client(p, [[
            game:GetService("ScriptContext").Error:Connect(function(m) _G.clientError = m end)
        ]])
        headless.startClient(p, "task.wait(1) error('client broke', 0)")
        task.wait(2)
        assert(#errors == 1 and headless.client(p, "return _G.clientError") == "client broke")
    "#,
        ],
        0,
    );
    // By default an uncaught error fails the run, after ScriptContext.Error fires.
    let report = run(
        &[
            "--empty",
            "-e",
            r#"
        game:GetService("ScriptContext").Error:Connect(function(m) print("reported", m) end)
        local s = Instance.new("Script")
        s.Source = "task.wait(1) error('late', 0)"
        s.Parent = game:GetService("ServerScriptService")
        headless.start(s)
        task.wait(2)
    "#,
        ],
        1,
    );
    let log = report["results"][0]["log"].as_str().unwrap();
    assert!(log.contains("reported\tlate"), "{log}");
    // The test's own tasks fail it even when script errors are allowed.
    run(
        &[
            "--empty",
            "-e",
            r#"
        headless.allowScriptErrors = true
        task.spawn(function() error("own task") end)
        task.wait(1)
    "#,
        ],
        1,
    );
}

#[test]
fn instance_state_survives_garbage_collection() {
    // Lune drops an instance's userdata once Lua holds no reference. State keyed
    // by that userdata must outlive it while the instance is still in the tree.
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local p = game.Players.Player1
        local function churn()
            local keep
            for i = 1, 2e6 do keep = {i} end
            return keep
        end
        headless.client(p, [[
            game:GetService("UserInputService").InputBegan:Connect(function(input) _G.key = input.KeyCode end)
        ]])
        do
            local part = Instance.new("Part")
            part.Name = "Owned"
            part.Parent = workspace
            part:SetNetworkOwner(p)
        end
        churn()
        headless.client(p, "local t for i = 1, 2e6 do t = {i} end")
        churn()
        headless.key(p, Enum.KeyCode.E, true)
        assert(headless.client(p, "return _G.key") == Enum.KeyCode.E, "an input listener was lost")
        assert(workspace.Owned:GetNetworkOwner() == p, "a network owner was lost")
    "#,
        ],
        0,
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
            // Five scripts a client, two in its character with Roblox's default Animate,
            // and two more for a respawn.
            assert_eq!(
                r["simulation"]["clientScripts"].as_array().unwrap().len(),
                17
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
            -- Only the default Animate script's animations play.
            for _,t in h.Animator:GetPlayingAnimationTracks() do
                assert(t.Animation:IsDescendantOf(h.Parent.Animate))
            end
            return not h:GetStateEnabled(Enum.HumanoidStateType.Climbing)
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
fn animation_tracks_take_their_priority_from_the_fixture() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        headless.animations = { [21] = { length = 1, priority = Enum.AnimationPriority.Action2 } }
        local animator = Instance.new("Animator")
        animator.Parent = Instance.new("AnimationController")
        local function load(id)
            local a = Instance.new("Animation")
            a.AnimationId = id
            return animator:LoadAnimation(a)
        end
        -- A track starts at its animation's saved priority, or Core.
        local saved, plain = load("rbxassetid://21"), load("rbxassetid://22")
        assert(saved.Priority == Enum.AnimationPriority.Action2 and plain.Priority == Enum.AnimationPriority.Core)
        plain.Priority = Enum.AnimationPriority.Action
        assert(plain.Priority == Enum.AnimationPriority.Action and load("rbxassetid://22").Priority == Enum.AnimationPriority.Core)
        -- No animator is throttled, and scripts cannot say otherwise.
        assert(animator.EvaluationThrottled == false)
        local ok, err = pcall(function() animator.EvaluationThrottled = true end)
        assert(not ok and err:find("read only"), err)
    "#,
        ],
        0,
    );
}

#[test]
fn animation_tracks_report_keyframe_times_and_graph_parameters() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        headless.animations = {
            ["rbxassetid://11"] = {
                length = 2,
                keyframes = { { name = "Swing", time = 1.2 }, { name = "Swing", time = 0.4 }, { name = "End", time = 2 } },
            },
            [12] = { length = 1, parameters = { Blend = 0.5, Mode = "Walk" } },
        }
        local animator = Instance.new("Animator")
        animator.Parent = Instance.new("AnimationController")
        local function load(id)
            local a = Instance.new("Animation")
            a.AnimationId = id
            return animator:LoadAnimation(a)
        end
        local track = load("rbxassetid://11")
        assert(track:GetTimeOfKeyframe("Swing") == 0.4 and track:GetTimeOfKeyframe("End") == 2)
        local ok, err = pcall(track.GetTimeOfKeyframe, track, "Missing")
        assert(not ok and err:find("Could not find a keyframe"), err)
        local unloaded = load("rbxassetid://99")
        ok, err = pcall(unloaded.GetTimeOfKeyframe, unloaded, "Swing")
        assert(not ok and err:find("not loaded"), err)
        -- Parameters of an animation graph.
        assert(next(track:GetParameterDefaults()) == nil)
        local graph = load("rbxassetid://12")
        local defaults = graph:GetParameterDefaults()
        assert(defaults.Blend == 0.5 and defaults.Mode == "Walk")
        defaults.Blend = 1
        assert(graph:GetParameterDefaults().Blend == 0.5)
        assert(graph:GetParameter("Blend") == nil)
        graph:SetParameter("Blend", 0.75)
        graph:SetParameter("Mode", "Run")
        assert(graph:GetParameter("Blend") == 0.75 and graph:GetParameter("Mode") == "Run")
        graph:SetParameter("Blend", 0 / 0)
        assert(graph:GetParameter("Blend") == 0)
        graph:SetParameter("Blend", math.huge)
        assert(graph:GetParameter("Blend") == 0)
        assert(not pcall(graph.SetParameter, graph, 5, 1) and not pcall(graph.GetParameter, graph))
        assert(load("rbxassetid://12"):GetParameter("Mode") == nil)
    "#,
        ],
        0,
    );
}

#[test]
fn animation_poses_move_limbs_through_joints() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local V = Vector3.new
        local up = CFrame.Angles(0, 0, math.rad(90))
        headless.animations = {
            [1] = {
                length = 1,
                priority = Enum.AnimationPriority.Action,
                keyframes = {
                    { name = "Start", time = 0, poses = { RightUpperArm = CFrame.identity } },
                    { name = "Up", time = 0.5, poses = { RightUpperArm = up } },
                },
            },
            [2] = { length = 2, looped = true, keyframes = { { name = "Rest", time = 0, poses = { RightUpperArm = CFrame.Angles(0, 0, math.rad(-30)) } } } },
            [3] = { length = 2, looped = true, priority = Enum.AnimationPriority.Idle, keyframes = { { name = "A", time = 0, poses = { Head = CFrame.identity } } } },
            [4] = { length = 2, looped = true, priority = Enum.AnimationPriority.Idle, keyframes = { { name = "B", time = 0, poses = { Head = CFrame.Angles(0, math.rad(80), 0) } } } },
            [5] = {
                length = 1,
                keyframes = {
                    { name = "Hold", time = 0, poses = { LeftUpperArm = { CFrame = up, EasingStyle = Enum.PoseEasingStyle.Constant } } },
                    { name = "Drop", time = 0.5, poses = { LeftUpperArm = CFrame.identity } },
                },
            },
            [6] = { length = 1, keyframes = { { name = "Bad", time = 0, poses = { Head = 5 } } } },
        }
        local function animation(id)
            local a = Instance.new("Animation")
            a.AnimationId = "rbxassetid://" .. id
            return a
        end
        local function angle(cf)
            local _, a = cf:ToAxisAngle()
            return math.deg(a)
        end
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, V(100, 1, 100), V(0, -0.5, 0), workspace
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        local c = p.Character
        local animator = Instance.new("Animator")
        animator.Parent = c.Humanoid
        task.wait(0.5)
        local shoulder, hand = c.RightUpperArm.RightShoulder, c.RightHand
        local rest = c.HumanoidRootPart.CFrame:ToObjectSpace(hand.CFrame)
        -- A pose eases between keyframes and moves the limbs below its joint.
        local raise = animator:LoadAnimation(animation(1))
        raise:Play()
        task.wait(0.25)
        assert(math.abs(angle(shoulder.Transform) - 45) < 5, angle(shoulder.Transform))
        task.wait(0.3)
        assert(math.abs(angle(shoulder.Transform) - 90) < 0.1)
        local root = c.HumanoidRootPart.CFrame
        local link = shoulder.Attachment0.WorldCFrame * shoulder.Transform
        assert((link.Position - shoulder.Attachment1.WorldPosition).Magnitude < 1e-3)
        assert(hand.Position.Y > c.HumanoidRootPart.Position.Y + 0.5, tostring(hand.Position))
        -- Queries see the posed limbs.
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Include
        params.FilterDescendantsInstances = { hand }
        assert(workspace:Raycast(hand.Position + V(0, 5, 0), V(0, -10, 0), params).Instance == hand)
        -- A lower priority track does not show; stopping returns the joint to rest.
        local low = animator:LoadAnimation(animation(2))
        low:Play()
        task.wait(0.1)
        assert(math.abs(angle(shoulder.Transform) - 90) < 0.1)
        raise:Stop()
        task.wait(0.1)
        assert(math.abs(angle(shoulder.Transform) - 30) < 0.1)
        low:Stop()
        task.wait()
        assert(shoulder.Transform == CFrame.identity)
        local back = c.HumanoidRootPart.CFrame:ToObjectSpace(hand.CFrame)
        assert((back.Position - rest.Position).Magnitude < 1e-3)
        -- Tracks at one priority blend by weight.
        local a, b = animator:LoadAnimation(animation(3)), animator:LoadAnimation(animation(4))
        a:Play(0, 1)
        b:Play(0, 3)
        task.wait(0.1)
        local neck = c.Head.Neck
        assert(math.abs(angle(neck.Transform) - 60) < 0.1, angle(neck.Transform))
        b:AdjustWeight(0)
        task.wait(0.1)
        assert(angle(neck.Transform) < 0.1)
        a:Stop() b:Stop()
        -- Constant holds a pose until the next keyframe.
        local hold = animator:LoadAnimation(animation(5))
        hold:Play()
        task.wait(0.4)
        assert(math.abs(angle(c.LeftUpperArm.LeftShoulder.Transform) - 90) < 0.1)
        hold:Stop()
        local ok, err = pcall(animator.LoadAnimation, animator, animation(6))
        assert(not ok and err:find("needs a CFrame"), err)
        -- A client's tracks on its own character pose the server's copy.
        assert(headless.client(p, [=[
            local c = game.Players.LocalPlayer.Character
            local a = Instance.new("Animation")
            a.AnimationId = "rbxassetid://1"
            c.Humanoid.Animator:LoadAnimation(a):Play()
            return true
        ]=]))
        task.wait(0.6)
        assert(math.abs(angle(shoulder.Transform) - 90) < 0.1)
        -- A script's Transform moves an anchored rig's parts, and parts welded on.
        local rig = Instance.new("Model")
        local base, arm, blade = Instance.new("Part"), Instance.new("Part"), Instance.new("Part")
        base.Anchored, base.CFrame, base.Parent = true, CFrame.new(50, 5, 0), rig
        arm.CFrame, arm.Parent = CFrame.new(50, 7, 0), rig
        blade.CFrame, blade.Parent = CFrame.new(50, 9, 0), rig
        rig.PrimaryPart = base
        Instance.new("AnimationController").Parent = rig
        local motor = Instance.new("Motor6D")
        motor.Part0, motor.Part1, motor.C0, motor.Parent = base, arm, CFrame.new(0, 2, 0), base
        local weld = Instance.new("WeldConstraint")
        weld.Part0, weld.Part1, weld.Parent = arm, blade, arm
        rig.Parent = workspace
        motor.Transform = CFrame.Angles(0, 0, math.rad(90))
        task.wait()
        assert((arm.Position - V(50, 7, 0)).Magnitude < 1e-3 and math.abs(arm.CFrame.UpVector.X + 1) < 1e-3, tostring(arm.CFrame.UpVector))
        assert((blade.Position - V(48, 7, 0)).Magnitude < 1e-3, tostring(blade.Position))
    "#,
        ],
        0,
    );
}
#[test]
fn ik_controls_pose_chains_toward_their_targets() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local V = Vector3.new
        local function near(a, b, tolerance)
            return (a - b).Magnitude < (tolerance or 1e-3)
        end
        local rig = game.Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15)
        rig.HumanoidRootPart.Anchored = true
        rig:PivotTo(CFrame.new(0, 5, 0))
        rig.Parent = workspace
        Instance.new("Animator").Parent = rig.Humanoid
        local upper, lower, hand = rig.LeftUpperArm, rig.LeftLowerArm, rig.LeftHand
        local shoulder, elbow = upper.LeftShoulder, lower.LeftElbow
        local rest = hand.Position
        local length = (upper.Position - lower.Position).Magnitude + (lower.Position - hand.Position).Magnitude
        local target = Instance.new("Attachment")
        target.CFrame = CFrame.new(-1, 0, -1)
        target.Parent = rig.HumanoidRootPart
        local ik = Instance.new("IKControl")
        ik.Type = Enum.IKControlType.Position
        ik.EndEffector, ik.ChainRoot, ik.Target, ik.SmoothTime = hand, upper, target, 0
        -- Until it is under an animator in the world, the chain is invalid.
        assert(ik:GetChainCount() == 0 and ik:GetChainLength() == 0)
        assert(ik:GetRawFinalTarget() == CFrame.identity and ik:GetNodeWorldCFrame(1) == CFrame.identity)
        assert(not pcall(ik.GetNodeWorldCFrame, ik, "one"))
        ik.Parent = rig.Humanoid
        assert(ik:GetChainCount() == 2 and math.abs(ik:GetChainLength() - length) < 1e-4, ik:GetChainLength())
        task.wait(0.1)
        -- The hand reaches the target; the nodes are the chain's parts.
        assert(near(hand.Position, target.WorldPosition), tostring(hand.Position))
        assert(near(ik:GetRawFinalTarget().Position, target.WorldPosition) and ik:GetSmoothedFinalTarget() == ik:GetRawFinalTarget())
        assert(near(ik:GetNodeWorldCFrame(1).Position, upper.Position) and near(ik:GetNodeWorldCFrame(3).Position, hand.Position))
        assert(near(ik:GetNodeLocalCFrame(2).Position, upper.CFrame:ToObjectSpace(lower.CFrame).Position))
        assert(ik:GetNodeWorldCFrame(4) == CFrame.identity and ik:GetNodeLocalCFrame(0) == CFrame.identity)
        -- Arms bend their elbows back by default, or toward the pole.
        local pivot = shoulder.Attachment0.WorldPosition
        local function bend()
            local line = (hand.Position - pivot).Unit
            local e = elbow.Attachment0.WorldPosition - pivot
            return e - line * e:Dot(line)
        end
        assert(bend().Z > 0.05, tostring(bend()))
        local pole = Instance.new("Part")
        pole.Anchored, pole.Position, pole.Parent = true, V(-1, 20, 0), workspace
        ik.Pole = pole
        task.wait(0.1)
        assert(near(hand.Position, target.WorldPosition) and bend().Y > 0.05, tostring(bend()))
        ik.Pole = nil
        -- A target out of reach straightens the arm toward it.
        target.CFrame = CFrame.new(-1, 0, -20)
        task.wait(0.1)
        local toward = (target.WorldPosition - pivot).Unit
        assert((hand.Position - pivot).Unit:Dot(toward) > 0.9999)
        -- Weight blends the target from the animated pose.
        target.CFrame = CFrame.new(-1, 0, -1)
        ik.Weight = 0.5
        task.wait(0.1)
        assert(near(ik:GetRawFinalTarget().Position, rest:Lerp(target.WorldPosition, 0.5)) and near(hand.Position, ik:GetRawFinalTarget().Position))
        ik.Weight = 1
        -- SmoothTime eases toward a moving target with a critically damped spring.
        ik.SmoothTime = 0.05
        task.wait(0.5)
        target.CFrame = CFrame.new(-1.3, 0.4, -0.9)
        task.wait()
        local raw, smoothed = ik:GetRawFinalTarget(), ik:GetSmoothedFinalTarget()
        assert(near(raw.Position, target.WorldPosition) and not near(smoothed.Position, raw.Position, 0.05))
        assert((smoothed.Position - raw.Position).Magnitude < 1)
        task.wait(0.5)
        assert(near(ik:GetSmoothedFinalTarget().Position, target.WorldPosition) and near(hand.Position, target.WorldPosition))
        -- Disabling puts the animated pose back.
        ik.Enabled = false
        task.wait(0.1)
        assert(near(hand.Position, rest) and shoulder.Transform == CFrame.identity)
        -- Transform matches the target's rotation as well.
        ik.Type, ik.SmoothTime, ik.Enabled = Enum.IKControlType.Transform, 0, true
        target.CFrame = CFrame.new(-1, 0, -1) * CFrame.Angles(0, math.rad(30), math.rad(20))
        task.wait(0.1)
        assert(near(hand.Position, target.WorldPosition, 1e-2), tostring(hand.Position))
        local _, off = (hand.CFrame.Rotation:Inverse() * target.WorldCFrame.Rotation):ToAxisAngle()
        assert(off < 0.01, off)
        ik:Destroy()
        task.wait(0.1)
        assert(near(hand.Position, rest))
        -- LookAt turns the chain from the waist so the head faces the point.
        local look = Instance.new("IKControl")
        local point = Instance.new("Part")
        point.Anchored, point.Position, point.Parent = true, V(-10, 8, -10), workspace
        look.Type, look.EndEffector, look.ChainRoot, look.Target, look.SmoothTime = Enum.IKControlType.LookAt, rig.Head, rig.UpperTorso, point, 0
        look.Parent = rig.Humanoid
        task.wait(0.1)
        local head = rig.Head.CFrame
        assert(head.LookVector:Dot((point.Position - head.Position).Unit) > 0.9999)
        assert(near(look:GetRawFinalTarget().Position, point.Position) and rig.UpperTorso.Waist.Transform ~= CFrame.identity)
    "#,
        ],
        0,
    );
}

#[test]
fn animation_controllers_pose_bones() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        headless.animations = {
            [1] = {
                length = 1,
                keyframes = {
                    { time = 0, poses = { Tail = CFrame.identity } },
                    { time = 1, poses = { Tail = CFrame.new(0, 0, 2) } },
                },
            },
        }
        local V = Vector3.new
        local model = Instance.new("Model")
        local body = Instance.new("MeshPart")
        body.Anchored, body.CFrame, body.Parent = true, CFrame.new(0, 10, 0), model
        local root = Instance.new("Bone")
        root.Name, root.CFrame, root.Parent = "Root", CFrame.new(0, 1, 0), body
        local tail = Instance.new("Bone")
        tail.Name, tail.CFrame, tail.Parent = "Tail", CFrame.new(0, 2, 0), root
        local tip = Instance.new("Attachment")
        tip.CFrame, tip.Parent = CFrame.new(0, 1, 0), tail
        local controller = Instance.new("AnimationController")
        controller.Parent = model
        model.Parent = workspace
        assert(#controller:GetPlayingAnimationTracks() == 0)
        local animator = Instance.new("Animator")
        animator.Parent = controller
        -- Bones start at rest; their Transform and the derived frames follow Studio.
        assert(tail.Transform == CFrame.identity and tail.TransformedWorldCFrame == tail.WorldCFrame)
        local changes = 0
        root.Changed:Connect(function() changes += 1 end)
        root.Transform = CFrame.new(1, 0, 0)
        assert(root.TransformedCFrame == CFrame.new(1, 1, 0) and root.TransformedWorldCFrame == CFrame.new(1, 11, 0))
        assert(root.WorldCFrame == CFrame.new(0, 11, 0), "a bone's own world frame leaves out its Transform")
        assert(tail.WorldCFrame == CFrame.new(1, 13, 0), "a child bone follows the transformed parent")
        assert(tip.WorldPosition == V(1, 14, 0))
        local ok, err = pcall(function() root.TransformedWorldCFrame = CFrame.new() end)
        assert(not ok and err:find("read only"), err)
        ok, err = pcall(function() root.Transform = 5 end)
        assert(not ok and err:find("CoordinateFrame expected, got number"), err)
        task.wait()
        assert(changes == 0, "Transform writes fire no change signals")
        root.Transform = CFrame.identity
        -- Tracks on the controller's Animator pose bones by name.
        local played = {}
        controller.AnimationPlayed:Connect(function(t) table.insert(played, t) end)
        local a = Instance.new("Animation")
        a.AnimationId = "rbxassetid://1"
        local track = animator:LoadAnimation(a)
        track:Play()
        assert(played[1] == track and controller:GetPlayingAnimationTracks()[1] == track)
        task.wait(0.5)
        local z = tail.Transform.Position.Z
        assert(math.abs(z - 1) < 0.1, z)
        assert(math.abs(tip.WorldPosition.Z - z) < 1e-4 and math.abs(tail.TransformedWorldCFrame.Z - z) < 1e-4)
        track:Stop()
        task.wait()
        assert(tail.Transform == CFrame.identity and #controller:GetPlayingAnimationTracks() == 0)
    "#,
        ],
        0,
    );
}

#[test]
fn keyframe_sequences_list_register_and_load() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local ksp = game:GetService("KeyframeSequenceProvider")
        -- The list methods parent and unparent as Studio does.
        local seq = Instance.new("KeyframeSequence")
        local k, other = Instance.new("Keyframe"), Instance.new("Folder")
        seq:AddKeyframe(k)
        other.Parent = seq
        seq:AddKeyframe(nil)
        assert(k.Parent == seq and #seq:GetKeyframes() == 1 and seq:GetKeyframes()[1] == k)
        local root, arm, face, marker = Instance.new("Pose"), Instance.new("Pose"), Instance.new("NumberPose"), Instance.new("KeyframeMarker")
        root.Name, arm.Name = "HumanoidRootPart", "Arm"
        k:AddPose(root)
        k:AddPose(face)
        root:AddSubPose(arm)
        Instance.new("Folder").Parent = root
        k:AddMarker(marker)
        assert(#k:GetPoses() == 1 and k:GetPoses()[1] == root, "GetPoses lists Poses only")
        assert(#root:GetSubPoses() == 1 and root:GetSubPoses()[1] == arm and k:GetMarkers()[1] == marker)
        local loose = Instance.new("Keyframe")
        loose.Parent = other
        seq:RemoveKeyframe(loose)
        assert(loose.Parent == other, "removing leaves another parent's child alone")
        root:RemoveSubPose(arm)
        assert(arm.Parent == nil)
        root:AddSubPose(arm)
        local ok, err = pcall(function() seq:AddKeyframe(5) end)
        assert(not ok and err:find("Unable to cast double to Instance"), err)

        -- A registered sequence plays: its poses move the joint and its markers fire.
        k.Time, k.Name = 0, "Start"
        local hit = Instance.new("Keyframe")
        hit.Name, hit.Time = "Hit", 0.5
        local hitArm = Instance.new("Pose")
        hitArm.Name, hitArm.CFrame, hitArm.Parent = "Arm", CFrame.Angles(0, 0, math.rad(90)), hit
        marker.Name, marker.Value = "Spark", "big"
        marker.Parent = hit
        hit.Parent = seq
        assert(seq.Loop, "sequences loop by default")
        seq.Loop = false
        local id = ksp:RegisterKeyframeSequence(seq)
        assert(#id == 32 and id:match("^%x+$") and ksp:RegisterKeyframeSequence(seq) == id, id)
        local rig = Instance.new("Model")
        local base, limb = Instance.new("Part"), Instance.new("Part")
        base.Name, base.Anchored, base.Parent = "Base", true, rig
        limb.Name, limb.Parent = "Arm", rig
        rig.PrimaryPart = base
        local motor = Instance.new("Motor6D")
        motor.Part0, motor.Part1, motor.Parent = base, limb, base
        local controller = Instance.new("AnimationController")
        controller.Parent = rig
        local animator = Instance.new("Animator")
        animator.Parent = controller
        rig.Parent = workspace
        local animation = Instance.new("Animation")
        animation.AnimationId = id
        local track = animator:LoadAnimation(animation)
        assert(track.Length == 0.5, track.Length)
        local reached, spark = {}, nil
        track.KeyframeReached:Connect(function(name) table.insert(reached, name) end)
        track:GetMarkerReachedSignal("Spark"):Connect(function(value) spark = value end)
        track:Play()
        task.wait(0.25)
        local _, angle = motor.Transform:ToAxisAngle()
        assert(math.abs(math.deg(angle) - 45) < 5, math.deg(angle))
        track.Stopped:Wait()
        assert(table.concat(reached, ",") == "Start,Hit" and spark == "big", table.concat(reached, ","))
        -- The hash holds the sequence as registered; active IDs follow edits.
        local active = ksp:RegisterActiveKeyframeSequence(seq)
        assert(active == "active://0" and ksp:RegisterActiveKeyframeSequence(seq) == "active://1")
        hit.Time = 1
        animation.AnimationId = id
        assert(animator:LoadAnimation(animation).Length == 0.5)
        animation.AnimationId = active
        assert(animator:LoadAnimation(animation).Length == 1)
        assert(ksp:GetKeyframeSequenceAsync(active):GetKeyframes()[2].Time == 1)

        -- Fixtures load as sequences, and users' animations come from a fixture.
        headless.animations = {
            [5] = {
                length = 1, looped = true, priority = Enum.AnimationPriority.Action,
                keyframes = { { name = "Swing", time = 0.25, poses = { RightUpperArm = { CFrame = CFrame.Angles(0, 0, 1), EasingStyle = Enum.PoseEasingStyle.Cubic } } } },
                markers = { { name = "Hit", time = 0.5, value = "heavy" } },
            },
        }
        local loaded = ksp:GetKeyframeSequenceAsync("rbxassetid://5")
        assert(loaded.Loop and loaded.Priority == Enum.AnimationPriority.Action)
        local frames = loaded:GetKeyframes()
        table.sort(frames, function(a, b) return a.Time < b.Time end)
        assert(#frames == 2 and frames[1].Name == "Swing" and frames[1]:GetPoses()[1].EasingStyle == Enum.PoseEasingStyle.Cubic)
        assert(frames[2]:GetMarkers()[1].Name == "Hit" and frames[2]:GetMarkers()[1].Value == "heavy")
        ok, err = pcall(ksp.GetKeyframeSequenceAsync, ksp, "rbxassetid://6")
        assert(not ok and err:find("failed to load") and headless.limits.missingAnimation == 1, err)
        headless.userAnimations = { [7] = { { AssetId = 5, Name = "Swing" } } }
        local pages = ksp:GetAnimationsAsync(7)
        assert(pages.IsFinished and pages:GetCurrentPage()[1].Name == "Swing" and #ksp:GetAnimationsAsync(8):GetCurrentPage() == 0)
    "#,
        ],
        0,
    );
}

#[test]
fn animation_tracks_fire_events_on_the_virtual_clock() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        headless.animations = {
            ["rbxassetid://10"] = {
                length = 1,
                keyframes = { { name = "Keyframe", time = 0 }, { name = "Swing", time = 0.2 } },
                markers = { { name = "Hit", time = 0.5, value = "heavy" } },
            },
            [11] = { length = 0.5, looped = true, markers = { { name = "Step", time = 0 } } },
        }
        local model, humanoid, animator = Instance.new("Model"), Instance.new("Humanoid"), Instance.new("Animator")
        humanoid.Parent, animator.Parent, model.Parent = model, humanoid, workspace
        local function animation(id)
            local a = Instance.new("Animation")
            a.AnimationId = id
            return a
        end
        local log = {}
        local function note(text) table.insert(log, string.format("%s@%.1f", text, os.clock())) end
        humanoid.AnimationPlayed:Connect(function() note("humanoid") end)
        animator.AnimationPlayed:Connect(function() note("animator") end)
        local swing = animator:LoadAnimation(animation("rbxassetid://10"))
        assert(swing.Length == 1 and not swing.Looped and swing.TimePosition == 0)
        swing.KeyframeReached:Connect(function(name) note("keyframe:" .. name) end)
        swing:GetMarkerReachedSignal("Hit"):Connect(function(value) note("hit:" .. value) end)
        swing.Stopped:Connect(function() note("stopped") end)
        swing.Ended:Connect(function() note("ended") end)
        swing:Play()
        assert(humanoid:GetPlayingAnimationTracks()[1] == swing)
        task.wait(0.6)
        assert(swing.IsPlaying and math.abs(swing.TimePosition - 0.6) < 0.02)
        swing.Stopped:Wait()
        assert(not swing.IsPlaying and swing.TimePosition == 1 and #humanoid:GetPlayingAnimationTracks() == 0)
        swing:Stop()
        assert(table.concat(log, " ") == "animator@0.0 humanoid@0.0 keyframe:Swing@0.2 hit:heavy@0.5 stopped@1.0 ended@1.0", table.concat(log, " "))

        -- A looped track wraps, fires DidLoop and replays its cues until stopped.
        local walk = animator:LoadAnimation(animation("rbxassetid://11"))
        local loops, steps, stops = 0, 0, 0
        walk.DidLoop:Connect(function() loops += 1 end)
        walk:GetMarkerReachedSignal("Step"):Connect(function() steps += 1 end)
        walk.Stopped:Connect(function() stops += 1 end)
        walk:Play(0.1, 1, 2)
        task.wait(0.9)
        assert(loops == 3 and steps == 4 and stops == 0 and walk.IsPlaying, loops .. " " .. steps)
        walk:Stop()
        assert(stops == 1 and not walk.IsPlaying)

        -- Without a fixture a track keeps playing and the gap is reported.
        local idle = animator:LoadAnimation(animation("rbxassetid://99"))
        idle:Play()
        task.wait(5)
        assert(idle.IsPlaying and idle.Length == 0 and headless.status().limits.missingAnimation == 1)
    "#,
        ],
        0,
    );
}

#[test]
fn play_tools_equip_unequip_and_activate() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players.Player1
        local character = p.Character or p.CharacterAdded:Wait()
        local humanoid = character.Humanoid
        local sword, magic, broken = Instance.new("Tool"), Instance.new("Tool"), Instance.new("Tool")
        sword.Name, magic.Name, broken.Name = "Sword", "Magic", "Broken"
        local handle = Instance.new("Part")
        handle.Name, handle.Parent = "Handle", sword
        magic.RequiresHandle = false
        local log = {}
        for _, tool in { sword, magic, broken } do
            for _, name in { "Equipped", "Unequipped", "Activated", "Deactivated" } do
                tool[name]:Connect(function() table.insert(log, tool.Name .. "." .. name) end)
            end
            tool.Parent = p.Backpack
        end
        sword:Activate() -- not equipped
        humanoid:EquipTool(sword)
        assert(sword.Parent == character)
        sword:Activate()
        sword:Deactivate()
        sword.Enabled = false
        sword:Activate()
        task.wait(0.1)
        headless.client(p, [[
            game.Players.LocalPlayer.Backpack.Magic.Equipped:Connect(function(mouse) _G.mouse = mouse.ClassName end)
        ]])
        humanoid:EquipTool(magic)
        assert(sword.Parent == p.Backpack and magic.Parent == character)
        task.wait(0.1)
        assert(headless.client(p, "return _G.mouse") == "PlayerMouse")
        -- The client sees its own equip with the mouse, and its activation reaches the server.
        assert(headless.client(p, [[
            local tool = game.Players.LocalPlayer.Character.Magic
            tool.Activated:Connect(function() _G.activated = true end)
            tool:Activate()
            return _G.activated
        ]]))
        humanoid:UnequipTools()
        assert(magic.Parent == p.Backpack)
        -- A tool that requires a missing handle equips silently and does nothing.
        broken.Parent = character
        broken:Activate()
        broken.Parent = p.Backpack
        local expected = "Sword.Equipped Sword.Activated Sword.Deactivated Sword.Unequipped Magic.Equipped Magic.Activated Magic.Unequipped"
        assert(table.concat(log, " ") == expected, table.concat(log, " "))
        -- An NPC has no backpack, so equipping drops its other tool.
        local npc = game.Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15)
        npc.Parent = workspace
        humanoid = npc.Humanoid
        humanoid:EquipTool(sword)
        humanoid:EquipTool(magic)
        humanoid:UnequipTools()
        assert(sword.Parent == nil and magic.Parent == npc)
    "#,
        ],
        0,
    );
}

#[test]
fn characters_pick_up_tools_they_touch() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, Vector3.new(200, 2, 200), Vector3.new(0, -1, 0), workspace
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        local c, h = p.Character, p.Character.Humanoid
        local log = {}
        local function tool(name, x, parent, anchored)
            local t = Instance.new("Tool")
            t.Name = name
            local handle = Instance.new("Part")
            handle.Name, handle.Size, handle.Anchored = "Handle", Vector3.new(1, 1, 1), anchored
            handle.Position = Vector3.new(x, 1, 0)
            handle.Parent = t
            t.Equipped:Connect(function() table.insert(log, name) end)
            t.Parent = parent or workspace
            return t
        end
        local function visit(x)
            c:PivotTo(CFrame.new(x, 3, 0))
            task.wait(0.2)
        end
        -- Walking into a loose handle equips its tool, even inside a folder: the
        -- character picks it up before it pushes the handle away.
        local folder = Instance.new("Folder")
        folder.Parent = workspace
        local bow = tool("Bow", 10, folder, false)
        task.wait(0.5)
        assert(bow.Parent == folder)
        h:MoveTo(Vector3.new(15, 0, 0))
        h.MoveToFinished:Wait()
        assert(bow.Parent == c and table.concat(log, " ") == "Bow", table.concat(log, " "))
        -- With a tool in hand, the next one goes to the backpack. A collectible tool
        -- may be anchored, as the tools guide allows.
        local sword = tool("Sword", 20, nil, true)
        visit(20)
        assert(sword.Parent == p.Backpack and bow.Parent == c and #log == 1)
        task.wait(0.1)
        assert(headless.client(p, "return game.Players.LocalPlayer.Backpack:FindFirstChild('Sword') ~= nil"))
        -- A tool without a handle has nothing to touch.
        local staff = Instance.new("Tool")
        staff.RequiresHandle, staff.Parent = false, workspace
        -- An NPC picks up nothing, and neither does a dead character.
        local npc = game.Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15)
        npc.Parent = workspace
        local axe = tool("Axe", 30, nil, true)
        npc:PivotTo(CFrame.new(30, 3, 0))
        task.wait(0.2)
        assert(axe.Parent == workspace)
        h:UnequipTools()
        h.Health = 0
        visit(30)
        assert(axe.Parent == workspace and staff.Parent == workspace)
        -- A handle added later makes a tool collectible.
        p:LoadCharacter()
        c, h = p.Character, p.Character.Humanoid
        local late = Instance.new("Tool")
        late.Parent = workspace
        local handle = Instance.new("Part")
        handle.Anchored, handle.Position, handle.Name = true, Vector3.new(40, 1, 0), "Handle"
        handle.Parent = late
        visit(40)
        assert(late.Parent == c)
    "#,
        ],
        0,
    );
}

#[test]
fn equipped_tools_are_welded_to_the_right_hand() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local V = Vector3.new
        local function near(a, b) return (a.Position - b.Position).Magnitude < 1e-3 and a.LookVector:Dot(b.LookVector) > 0.9999 end
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, V(200, 2, 200), V(0, -1, 0), workspace
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        local c, h = p.Character, p.Character.Humanoid
        local hand = c.RightHand
        -- The rig has Roblox's grip attachments at the bottom of each hand, where
        -- Studio puts them on the default body at BodyTypeScale 0.3.
        local att = hand.RightGripAttachment
        assert((att.Position - V(0, -0.1578, 0)).Magnitude < 1e-4 and (att.Orientation - V(-90, 0, 0)).Magnitude < 1e-3)
        assert((c.LeftHand.LeftGripAttachment.Position - V(0, -0.1578, 0)).Magnitude < 1e-4)
        local sword = Instance.new("Tool")
        sword.Grip = CFrame.new(0, -1, 0)
        local handle = Instance.new("Part")
        handle.Name, handle.Size, handle.Position, handle.Parent = "Handle", V(1, 4, 1), V(30, 2, 30), sword
        local guard = Instance.new("Part")
        guard.Size, guard.Position, guard.Parent = V(2, 0.2, 0.2), V(30, 3, 30), sword
        local weld = Instance.new("WeldConstraint")
        weld.Part0, weld.Part1, weld.Parent = handle, guard, guard
        sword.Parent = workspace
        local seen
        sword.Equipped:Connect(function() seen = hand:FindFirstChild("RightGrip") end)
        h:EquipTool(sword)
        -- Equipping welds the Handle to the hand, in place before Equipped fires.
        local grip = hand:FindFirstChild("RightGrip")
        assert(grip and grip.ClassName == "Weld" and seen == grip)
        assert(grip.Part0 == hand and grip.Part1 == handle and grip.C0 == att.CFrame and grip.C1 == sword.Grip)
        assert(near(handle.CFrame, hand.CFrame * grip.C0 * grip.C1:Inverse()))
        assert((guard.Position - handle.Position).Magnitude < 1.5)
        -- The tool follows the hand as the character walks.
        h:MoveTo(V(10, 0, 0))
        assert(h.MoveToFinished:Wait())
        assert(near(handle.CFrame, hand.CFrame * grip.C0 * grip.C1:Inverse()))
        assert(math.abs(c.HumanoidRootPart.Position.Y - 3.1924) < 0.01)
        -- Writing Grip, or a grip vector, moves the tool in the hand.
        sword.Grip = CFrame.new(0, -1.5, 0) * CFrame.Angles(0, 0, math.rad(30))
        assert(grip.C1 == sword.Grip and near(handle.CFrame, hand.CFrame * grip.C0 * grip.C1:Inverse()))
        sword.GripPos = V(0, -2, 0)
        assert(grip.C1 == sword.Grip and near(handle.CFrame, hand.CFrame * grip.C0 * grip.C1:Inverse()))
        task.wait(0.1)
        -- The client gets the server's weld, and only that one.
        assert(headless.client(p, [[
            local hand = game.Players.LocalPlayer.Character.RightHand
            local count = 0
            for _, child in hand:GetChildren() do
                if child.Name == "RightGrip" then count += 1 end
            end
            return count == 1 and hand.RightGrip.Part1 == hand.Parent.Tool.Handle
        ]]))
        -- Unequipping removes the weld and leaves the tool where it was.
        local at = handle.Position
        h:UnequipTools()
        assert(grip.Parent == nil and not hand:FindFirstChild("RightGrip") and handle.Position == at)
        -- An R6 rig holds it in its Right Arm; a tool without a Handle gets no weld.
        local npc = game.Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R6)
        npc:PivotTo(CFrame.new(-20, 3, 0))
        npc.Parent = workspace
        npc.Humanoid:EquipTool(sword)
        local arm = npc["Right Arm"]
        grip = arm:FindFirstChild("RightGrip")
        assert(grip and grip.C0 == arm.RightGripAttachment.CFrame and (arm.RightGripAttachment.Position - V(0, -1, 0)).Magnitude < 1e-4)
        assert(near(handle.CFrame, arm.CFrame * grip.C0 * grip.C1:Inverse()))
        local wand = Instance.new("Tool")
        wand.RequiresHandle, wand.Parent = false, workspace
        h:EquipTool(wand)
        assert(not hand:FindFirstChild("RightGrip"))
    "#,
        ],
        0,
    );
}

#[test]
fn tool_grip_vectors_match_roblox() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local V = Vector3.new
        local function near(a, b) return (a - b).Magnitude < 2e-3 end
        local tool = Instance.new("Tool")
        assert(tool.GripPos == V(0, 0, 0) and near(tool.GripForward, V(0, 0, -1)))
        assert(tool.GripRight == V(1, 0, 0) and tool.GripUp == V(0, 1, 0))
        tool.Grip = CFrame.new(1, 2, 3) * CFrame.Angles(0, math.rad(90), 0)
        assert(tool.GripPos == V(1, 2, 3) and near(tool.GripForward, V(-1, 0, 0)) and near(tool.GripRight, V(0, 0, -1)))
        -- Grips from Roblox Studio, after setting each vector on the same grip.
        local base = CFrame.new(1, 2, 3) * CFrame.fromOrientation(math.rad(10), math.rad(20), math.rad(30))
        local cases = {
            { "GripRight", V(1, 2, 0), { 0.4472, -0.8266, 0.3416, 0.8944, 0.4133, -0.1708, 0, 0.3820, 0.9242 } },
            { "GripRight", V(0, 0, 1), { 0, -0.4404, -0.8978, 0, 0.8978, -0.4404, 1, 0, 0 } },
            { "GripUp", V(1, 2, 0), { 0.8300, 0.4472, 0.3334, -0.4150, 0.8944, -0.1667, -0.3728, 0, 0.9279 } },
            { "GripUp", V(0, 0, 1), { 0.8636, 0, 0.5042, 0.5042, 0, -0.8636, 0, 1, 0 } },
            { "GripForward", V(1, 2, 0), { 0.3416, -0.8266, -0.4472, -0.1708, 0.4133, -0.8944, 0.9242, 0.3820, 0 } },
            { "GripForward", V(0, 3, 0), { 0.5982, -0.8014, 0, 0, 0, -1, 0.8014, 0.5982, 0 } },
        }
        for _, case in cases do
            local key, value, want = case[1], case[2], case[3]
            tool.Grip = base
            local changed = 0
            local connection = tool:GetPropertyChangedSignal("Grip"):Connect(function() changed += 1 end)
            tool[key] = value
            connection:Disconnect()
            local got = { select(4, tool.Grip:GetComponents()) }
            for i = 1, 9 do
                assert(math.abs(got[i] - want[i]) < 2e-3, `{key} {value}: {tool.Grip}`)
            end
            assert(tool.Grip.Position == V(1, 2, 3) and changed == 1)
            assert(near(tool[key], value.Unit))
        end
        tool.GripPos = V(5, 5, 5)
        assert(tool.Grip.Position == V(5, 5, 5) and near(tool.GripForward, V(0, 1, 0)))
        tool.GripUp = V(0, 0, 0)
        assert(tool.Grip.Position == V(5, 5, 5) and near(tool.GripForward, V(0, 1, 0)))
        local ok, err = pcall(function() tool.GripPos = 1 end)
        assert(not ok and err:find("Unable to assign property GripPos. Vector3 expected, got number"), err)
    "#,
        ],
        0,
    );
}

#[test]
fn play_local_tool_events_follow_the_local_character() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players.Player1
        local character = p.Character or p.CharacterAdded:Wait()
        local humanoid = character.Humanoid
        local sword, flag = Instance.new("Tool"), Instance.new("Tool")
        sword.Name, sword.TextureId, sword.RequiresHandle = "Sword", "rbxassetid://77", false
        flag.Name = "Flag"
        sword.Parent, flag.Parent = p.Backpack, p.Backpack
        task.wait(0.1)
        headless.client(p, [[
            local cas = game:GetService("ContextActionService")
            _G.log = {}
            cas.LocalToolEquipped:Connect(function(tool) table.insert(_G.log, "+" .. tool.Name) end)
            cas.LocalToolUnequipped:Connect(function(tool) table.insert(_G.log, "-" .. tool.Name) end)
            assert(cas:GetCurrentLocalToolIcon() == nil)
        ]])
        humanoid:EquipTool(sword)
        task.wait(0.1)
        assert(headless.client(p, [[return game:GetService("ContextActionService"):GetCurrentLocalToolIcon()]]) == "rbxassetid://77")
        -- A tool that requires a missing handle is still a Tool child of the character.
        humanoid:UnequipTools()
        task.wait(0.1)
        humanoid:EquipTool(flag)
        task.wait(0.1)
        humanoid:UnequipTools()
        task.wait(0.1)
        -- Other children of the character are not tools.
        Instance.new("Folder").Parent = character
        task.wait(0.1)
        local log = headless.client(p, [[
            assert(game:GetService("ContextActionService"):GetCurrentLocalToolIcon() == nil)
            return table.concat(_G.log, " ")
        ]])
        assert(log == "+Sword -Sword +Flag -Flag", log)
        -- The server has no local player.
        local cas = game:GetService("ContextActionService")
        cas.LocalToolEquipped:Connect(function() error("fired on the server") end)
        humanoid:EquipTool(sword)
        assert(cas:GetCurrentLocalToolIcon() == nil)
    "#,
        ],
        0,
    );
}

#[test]
fn play_backpack_hotkeys_equip_and_drop_tools() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players.Player1
        local character = p.Character or p.CharacterAdded:Wait()
        local log = {}
        local function tool(name, droppable)
            local t = Instance.new("Tool")
            t.Name, t.CanBeDropped = name, droppable
            local handle = Instance.new("Part")
            handle.Name, handle.Anchored, handle.Parent = "Handle", true, t
            t.Equipped:Connect(function() table.insert(log, "+" .. name) end)
            t.Unequipped:Connect(function() table.insert(log, "-" .. name) end)
            t.Parent = p.Backpack
            return t
        end
        local a, b, c = tool("A", true), tool("B", false), tool("C", true)
        task.wait(0.1)
        local function press(key)
            headless.key(p, key, true)
            headless.key(p, key, false)
            task.wait(0.1)
        end
        local K = Enum.KeyCode
        -- Slots follow the order tools reached the backpack; the server sees each equip.
        press(K.Two)
        assert(b.Parent == character)
        press(K.One)
        assert(a.Parent == character and b.Parent == p.Backpack)
        press(K.One)
        assert(a.Parent == p.Backpack and not character:FindFirstChildOfClass("Tool"))
        press(K.Four)
        assert(not character:FindFirstChildOfClass("Tool"))
        assert(table.concat(log, " ") == "+B -B +A -A", table.concat(log, " "))
        -- Backspace drops an equipped tool only when CanBeDropped is true. The dropped
        -- tool stays down while the character still touches it.
        press(K.Two)
        press(K.Backspace)
        assert(b.Parent == character)
        press(K.One)
        press(K.Backspace)
        assert(a.Parent == workspace and log[#log] == "-A")
        task.wait(0.5)
        assert(a.Parent == workspace)
        -- The dropped tool gave up its slot, so C moved to the second.
        press(K.Two)
        assert(c.Parent == character)
        -- Keys typed into a TextBox do nothing.
        headless.client(p, [[
            local box = Instance.new("TextBox")
            box.Parent = Instance.new("ScreenGui", game.Players.LocalPlayer.PlayerGui)
            box:CaptureFocus()
            _G.box = box
        ]])
        press(K.One)
        assert(c.Parent == character)
        headless.client(p, "_G.box:ReleaseFocus()")
        -- With the Backpack CoreGui off, the number keys do nothing but Backspace drops.
        headless.client(p, [[
            local sg = game:GetService("StarterGui")
            sg:SetCoreGuiEnabled(Enum.CoreGuiType.All, false)
            assert(not sg:GetCoreGuiEnabled(Enum.CoreGuiType.Backpack))
        ]])
        press(K.One)
        assert(c.Parent == character)
        press(K.Backspace)
        assert(c.Parent == workspace)
        -- A client cannot move a tool anywhere else on the server.
        headless.client(p, [[
            game.Players.LocalPlayer.Backpack.B.Parent = game:GetService("ReplicatedStorage")
        ]])
        task.wait(0.1)
        assert(b.Parent == p.Backpack)
    "#,
        ],
        0,
    );
}

#[test]
fn play_characters_get_default_animate_and_health_scripts() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "--seed",
            "3",
            "-e",
            r#"
        local p = game.Players.Player1
        local character = p.Character or p.CharacterAdded:Wait()
        local h = character.Humanoid
        -- Roblox's default Animate values, as the animation guide lists them.
        local animate = character:WaitForChild("Animate")
        assert(animate:IsA("LocalScript"))
        assert(animate.run.RunAnim.AnimationId == "http://www.roblox.com/asset/?id=913376220")
        assert(animate.walk.WalkAnim.AnimationId == "http://www.roblox.com/asset/?id=913402848")
        assert(animate.idle.Animation1.Weight.Value == 9 and animate.idle.Animation2.Weight.Value == 1)
        assert(animate.PlayEmote:IsA("BindableFunction") and animate.ScaleDampeningPercent.Value == 1)
        assert(character:FindFirstChild("Health"):IsA("Script"))
        -- A game swaps the run animation at spawn, as the guide shows.
        animate.run.RunAnim.AnimationId = "rbxassetid://656118852"
        task.wait(0.5)
        local function tracks()
            return headless.client(p, [[
                local list = {}
                for _, t in game.Players.LocalPlayer.Character.Humanoid.Animator:GetPlayingAnimationTracks() do
                    list[t.Animation.Parent.Name .. "." .. t.Animation.Name] = string.format("%.2f %.2f", t.WeightTarget, t.Speed)
                end
                return list
            ]])
        end
        local now = tracks()
        assert(now["idle.Animation1"] or now["idle.Animation2"], "idle")
        -- Walking at 16 studs a second plays walk and run, run at full weight.
        headless.key(p, Enum.KeyCode.W, true)
        task.wait(0.3)
        now = tracks()
        -- The tracks run 1.25 times faster at a height scale of 1, divided by the
        -- default body's height scale, 1 + (2.1924 - 2) / 2 from its HipHeight.
        assert(now["run.RunAnim"] == "1.00 1.14", now["run.RunAnim"])
        assert(now["walk.WalkAnim"] == "0.00 1.14", now["walk.WalkAnim"])
        assert(not now["idle.Animation1"] and not now["idle.Animation2"])
        assert(headless.client(p, [[
            for _, t in game.Players.LocalPlayer.Character.Humanoid.Animator:GetPlayingAnimationTracks() do
                if t.Animation.Name == "RunAnim" then return t.Animation.AnimationId end
            end
        ]]) == "rbxassetid://656118852")
        headless.key(p, Enum.KeyCode.W, false)
        -- A jump plays jump, as the Jumping event fires, then fall, then idles on landing.
        task.wait(0.5)
        headless.key(p, Enum.KeyCode.Space, true)
        task.wait(0.1)
        headless.key(p, Enum.KeyCode.Space, false)
        now = tracks()
        assert(now["jump.JumpAnim"], "jump")
        task.wait(0.35)
        now = tracks()
        assert(now["fall.FallAnim"], "fall")
        task.wait(2)
        now = tracks()
        assert(now["idle.Animation1"] or now["idle.Animation2"], "idle after landing")
        -- Emotes play while standing.
        assert(headless.client(p, [[return (game.Players.LocalPlayer.Character.Animate.PlayEmote:Invoke("wave"))]]) == true)
        assert(tracks()["wave.WaveAnim"])
        assert(headless.client(p, [[return (game.Players.LocalPlayer.Character.Animate.PlayEmote:Invoke("nope"))]]) == false)
        -- Health regenerates 1% of MaxHealth a second, in one-second steps, up to MaxHealth.
        h.Health = 50
        task.wait(0.5)
        assert(h.Health == 50, h.Health)
        task.wait(4.6)
        assert(math.abs(h.Health - 55) < 0.1, h.Health)
        h.Health = 99.5
        task.wait(1.1)
        assert(h.Health == 100)
        -- StarterCharacterScripts replaces the defaults by name.
        local starter = game.StarterPlayer.StarterCharacterScripts
        local own = Instance.new("LocalScript")
        own.Name, own.Parent = "Animate", starter
        local health = Instance.new("Script")
        health.Name, health.Disabled, health.Parent = "Health", true, starter
        p:LoadCharacter()
        character = p.Character
        assert(#character.Animate:GetChildren() == 0 and character.Health.Disabled)
        local count = 0
        for _, child in character:GetChildren() do
            if child.Name == "Animate" or child.Name == "Health" then
                count += 1
            end
        end
        assert(count == 2)
    "#,
        ],
        0,
    );
}

#[test]
fn stats_report_counts_timings_traffic_and_memory_from_the_simulation() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local stats = game:GetService("Stats")
        local p = game.Players:GetPlayers()[1]
        -- Counts follow the DataModel.
        assert(stats.InstanceCount == #game:GetDescendants() + 1)
        local before = stats.InstanceCount
        Instance.new("Folder", workspace)
        assert(stats.InstanceCount == before + 1)
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Parent = true, Vector3.new(50, 1, 50), workspace
        local crate = Instance.new("Part")
        crate.Position, crate.Parent = Vector3.new(0, 1, 0), workspace
        assert(stats.PrimitivesCount == 2 and stats.ContactsCount == 1)
        crate:ApplyImpulse(Vector3.new(0, 0, crate:GetMass()))
        assert(stats.MovingPrimitivesCount == workspace:GetNumAwakeParts() and stats.MovingPrimitivesCount == 1)
        -- Timings are the real seconds the latest frame took; FrameTime is client-only.
        task.wait(0.1)
        local beat = stats.HeartbeatTime
        assert(beat > 0 and beat < 1 and stats.HeartbeatTimeMs == beat * 1000)
        assert(stats.PhysicsStepTime > 0 and stats.PhysicsStepTimeMs == stats.PhysicsStepTime * 1000)
        assert(stats.FrameTime == 0)
        assert(headless.client(p, [[
            local s = game:GetService("Stats")
            return s.FrameTime == 1 / 60 and s.InstanceCount == #game:GetDescendants() + 1
        ]]))
        -- Nothing is drawn and physics data is not sized.
        for _, k in { "RenderCPUFrameTime", "SceneDrawcallCount", "UI2DTriangleCount", "PhysicsSendKbps" } do
            assert(stats[k] == 0, k)
        end
        -- Data rates are a second of remote traffic and replicated values.
        local remote = Instance.new("RemoteEvent")
        remote.Parent = game.ReplicatedStorage
        remote.OnServerEvent:Connect(function() end)
        task.wait(1.5)
        assert(stats.DataReceiveKbps == 0)
        headless.client(p, [[
            game.ReplicatedStorage.RemoteEvent:FireServer(string.rep("x", 2000))
        ]])
        assert(stats.DataReceiveKbps > 2 and stats.DataReceiveKbps < 2.1, stats.DataReceiveKbps)
        assert(headless.client(p, [[return game:GetService("Stats").DataSendKbps > 2]]))
        task.wait(1.1)
        assert(stats.DataReceiveKbps == 0)
        floor:SetAttribute("Load", string.rep("y", 3000))
        task.wait(0.1)
        assert(stats.DataSendKbps > 3, stats.DataSendKbps)
        -- Memory is the Luau heap unless headless.memory gives figures.
        assert(stats.MemoryTrackingEnabled and stats:GetTotalMemoryUsageMb() > 0)
        assert(stats:GetMemoryUsageMbForTag(Enum.DeveloperMemoryTag.LuaHeap) > 0)
        assert(stats:GetMemoryUsageMbForTag(Enum.DeveloperMemoryTag.Sounds) == 0)
        headless.memory = { Total = 512, Instances = 40 }
        assert(stats:GetTotalMemoryUsageMb() == 512 and stats:GetMemoryUsageMbForTag("Instances") == 40)
        assert(not pcall(stats.GetMemoryUsageMbForTag, stats, Vector3.zero))
        headless.memoryTracking = false
        assert(not stats.MemoryTrackingEnabled and stats:GetMemoryUsageMbForTag(Enum.DeveloperMemoryTag.Instances) == 0)
        assert(not pcall(function() stats.InstanceCount = 1 end))
    "#,
        ],
        0,
    );
}
#[test]
fn workspace_physics_stats_count_awake_parts() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        assert(workspace:GetRealPhysicsFPS() == 60 and workspace:GetPhysicsThrottling() == 100 and workspace:PGSIsEnabled())
        assert(workspace:GetNumAwakeParts() == 0)
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Parent = true, Vector3.new(50, 1, 50), workspace
        -- A loose part at rest sleeps until something moves it.
        local loose = Instance.new("Part")
        loose.Position, loose.Parent = Vector3.new(0, 5, 0), workspace
        assert(workspace:GetNumAwakeParts() == 0)
        loose:ApplyImpulse(Vector3.new(0, 0, loose:GetMass()))
        assert(workspace:GetNumAwakeParts() == 1)
        floor:ApplyImpulse(Vector3.new(0, 0, 100))
        assert(workspace:GetNumAwakeParts() == 1)
        -- A character's Humanoid keeps its parts awake.
        p:LoadCharacter()
        local n = 0
        for _, part in p.Character:GetChildren() do
            if part:IsA("BasePart") and not part.Anchored then n += 1 end
        end
        assert(n > 1 and workspace:GetNumAwakeParts() == n + 1, workspace:GetNumAwakeParts())
        p.Character.HumanoidRootPart.Anchored = true
        assert(workspace:GetNumAwakeParts() == 1)
        assert(headless.client(p, [[return workspace:GetRealPhysicsFPS() == 60]]))
    "#,
        ],
        0,
    );
}

#[test]
fn torque_conversions_follow_the_assembly_inertia_and_ownership_mode() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local part = Instance.new("Part")
        part.Size = Vector3.new(2, 4, 6)
        local alpha = Vector3.new(1, 2, 3)
        -- Outside a Workspace there is no assembly to turn.
        assert(part:AngularAccelerationToTorque(alpha) == Vector3.one * math.huge)
        assert(part:TorqueToAngularAcceleration(alpha) == Vector3.zero)
        part.Parent = workspace
        local m = part:GetMass()
        local torque = part:AngularAccelerationToTorque(alpha)
        assert((torque - Vector3.new(52, 80, 60) * m / 12).Magnitude < 1e-3, tostring(torque))
        assert((part:TorqueToAngularAcceleration(torque) - alpha).Magnitude < 1e-4)
        -- A torque applied for a second as an impulse gives that angular velocity.
        part:ApplyAngularImpulse(torque)
        assert((part.AssemblyAngularVelocity - alpha).Magnitude < 1e-3, tostring(part.AssemblyAngularVelocity))
        -- Rotated, with gyroscopic effects, the two stay inverses.
        part.CFrame = CFrame.Angles(0.3, 1.1, -0.4)
        local w = Vector3.new(0.5, -1, 2)
        local spun = part:AngularAccelerationToTorque(alpha, w)
        assert((spun - part:AngularAccelerationToTorque(alpha)).Magnitude > 1)
        assert((part:TorqueToAngularAcceleration(spun, w) - alpha).Magnitude < 1e-3)
        assert(not pcall(part.AngularAccelerationToTorque, part, 1))
        assert(not pcall(part.TorqueToAngularAcceleration, part, alpha, "x"))
        part.Anchored = true
        assert(part:AngularAccelerationToTorque(alpha) == Vector3.one * math.huge)
        assert(part:TorqueToAngularAcceleration(alpha) == Vector3.zero)
        -- The engine owns a part until a script picks an owner.
        part.Anchored = false
        local p = game.Players:GetPlayers()[1]
        assert(part:GetNetworkOwnershipAuto())
        part:SetNetworkOwner(p)
        assert(not part:GetNetworkOwnershipAuto() and part:GetNetworkOwner() == p)
        part:SetNetworkOwner(nil)
        assert(not part:GetNetworkOwnershipAuto())
        part:SetNetworkOwnershipAuto()
        assert(part:GetNetworkOwnershipAuto() and part:GetNetworkOwner() == nil)
    "#,
        ],
        0,
    );
}

#[test]
fn play_impulses_mass_and_touching_parts() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players.Player1
        local character = p.Character or p.CharacterAdded:Wait()
        task.wait(0.5)
        local root = character.HumanoidRootPart
        assert(character.Head:GetRootPart() == root and not character.Head:IsGrounded())
        local mass = 0
        for _, part in character:GetChildren() do
            if part:IsA("BasePart") then mass += part:GetMass() end
        end
        -- Knockback: the whole character assembly takes the impulse and moves.
        local start = root.Position
        character.UpperTorso:ApplyImpulse(Vector3.new(mass * 60, 0, 0))
        assert(math.abs(root.AssemblyLinearVelocity.X - 60) < 0.01, tostring(root.AssemblyLinearVelocity))
        task.wait(0.3)
        assert(root.Position.X - start.X > 3, tostring(root.Position - start))

        local function block(x, anchored)
            local part = Instance.new("Part")
            part.Size, part.Position, part.Anchored, part.Parent = Vector3.new(4, 4, 4), Vector3.new(x, 50, 0), anchored, workspace
            return part
        end
        local a, b, c = block(0, true), block(2, true), block(6, true)
        local touching = a:GetTouchingParts()
        assert(#touching == 1 and touching[1] == b and #b:GetTouchingParts() == 1)
        assert(#c:GetTouchingParts() == 0, "parts that only share a face do not touch")
        b.CanCollide = false
        assert(#a:GetTouchingParts() == 0 and #b:GetTouchingParts() == 0)
        a:ApplyImpulse(Vector3.new(100, 0, 0))
        assert(a:IsGrounded() and a.AssemblyLinearVelocity == Vector3.zero and a:GetRootPart() == a)

        -- A loose part high up falls freely; gravity changes only its vertical velocity.
        local loose = Instance.new("Part")
        loose.Size, loose.Name, loose.Position, loose.Parent = Vector3.new(2, 1, 4), "Loose", Vector3.new(0, 300, 0), workspace
        local m = loose:GetMass()
        loose:ApplyImpulse(Vector3.new(0, 0, m))
        assert((loose.AssemblyLinearVelocity - Vector3.zAxis).Magnitude < 1e-4)
        loose:ApplyAngularImpulse(Vector3.new(0, m * 20 / 12, 0))
        assert((loose.AssemblyAngularVelocity - Vector3.yAxis).Magnitude < 1e-4, tostring(loose.AssemblyAngularVelocity))
        loose:ApplyImpulseAtPosition(Vector3.new(0, 0, m), loose.Position + Vector3.new(1, 0, 0))
        assert((loose.AssemblyLinearVelocity - Vector3.zAxis * 2).Magnitude < 1e-4)
        assert(loose.AssemblyAngularVelocity.Y < 1, "an off-center push spins the part")

        -- A client moves its own character but not a part the server owns.
        task.wait(0.1)
        local y = root.AssemblyLinearVelocity.Y
        headless.client(p, [[
            workspace.Loose:ApplyImpulse(Vector3.new(0, 0, 1000))
            local root = game.Players.LocalPlayer.Character.HumanoidRootPart
            root:ApplyImpulse(Vector3.new(0, root:GetMass() * 40, 0))
        ]])
        assert((loose.AssemblyLinearVelocity * Vector3.new(1, 0, 1) - Vector3.zAxis * 2).Magnitude < 1e-3, tostring(loose.AssemblyLinearVelocity))
        assert(loose.AssemblyLinearVelocity.Y < -10, "the loose part falls")
        assert(root.AssemblyLinearVelocity.Y > y + 1, tostring(root.AssemblyLinearVelocity))
    "#,
        ],
        0,
    );
}

#[test]
fn block_and_shape_casts_touching_checks_and_world_collision_groups() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local function part(position, size, shape)
            local p = Instance.new("Part")
            p.Anchored, p.Size, p.Position = true, size or Vector3.new(4, 4, 4), position
            if shape then p.Shape = shape end
            p.Parent = workspace
            return p
        end
        local wall = part(Vector3.new(10, 0, 0), Vector3.new(2, 10, 10))
        wall.Name = "Wall"
        local hit = workspace:Blockcast(CFrame.new(), Vector3.new(2, 2, 2), Vector3.new(20, 0, 0))
        assert(hit.Instance == wall and math.abs(hit.Distance - 8) < 1e-3, tostring(hit.Distance))
        assert(hit.Normal == -Vector3.xAxis and math.abs(hit.Position.X - 9) < 1e-3, tostring(hit.Position))
        assert(workspace:Blockcast(CFrame.new(), Vector3.new(2, 2, 2), Vector3.new(5, 0, 0)) == nil, "out of reach")
        -- A shape that starts inside a part does not hit it.
        assert(workspace:Blockcast(CFrame.new(9, 0, 0), Vector3.one, Vector3.new(5, 0, 0)) == nil)
        local ball = part(Vector3.new(0, 0, 0), Vector3.new(2, 2, 2), Enum.PartType.Ball)
        hit = workspace:Shapecast(ball, Vector3.new(20, 0, 0))
        assert(hit.Instance == wall and math.abs(hit.Distance - 8) < 1e-3)
        hit = workspace:Shapecast(ball, Vector3.new(20, 0, 0), nil, CFrame.new(0, 20, 0))
        assert(hit == nil, "the CFrame override moves the cast above the wall")
        local params = RaycastParams.new()
        params.FilterDescendantsInstances = { wall }
        assert(workspace:Blockcast(CFrame.new(), Vector3.new(2, 2, 2), Vector3.new(20, 0, 0), params) == nil)
        assert(not pcall(workspace.Blockcast, workspace, CFrame.new(), Vector3.new(600, 1, 1), Vector3.xAxis))
        assert(not pcall(workspace.Blockcast, workspace, CFrame.new(), Vector3.one, Vector3.xAxis * 2000))
        headless.sync()
        assert(headless.client(game.Players.Player1, [[
            local hit = workspace:Blockcast(CFrame.new(), Vector3.new(2, 2, 2), Vector3.new(20, 0, 0))
            return hit.Instance == workspace.Wall
        ]]))

        local a, b = part(Vector3.new(0, 30, 0)), part(Vector3.new(3, 30, 0))
        assert(workspace:ArePartsTouchingOthers({ a }) and workspace:ArePartsTouchingOthers({ a }, 0.5))
        assert(not workspace:ArePartsTouchingOthers({ a }, 1.5), "a 1 stud overlap is ignored")
        assert(not workspace:ArePartsTouchingOthers({ a, b }) and not workspace:ArePartsTouchingOthers({}))

        local physics = game:GetService("PhysicsService")
        workspace:RegisterCollisionGroup("Players")
        physics:RegisterCollisionGroup("Doors")
        workspace:CollisionGroupSetCollidable("Players", "Doors", false)
        assert(not physics:CollisionGroupsAreCollidable("Players", "Doors") and workspace:GetMaxCollisionGroups() == 32)
        local groups = workspace:GetRegisteredCollisionGroups()
        assert(#groups == 3 and groups[1].name == "Default" and groups[2].name == "Players" and groups[2].mask == 3)
        workspace:RenameCollisionGroup("Players", "Heroes")
        assert(not workspace:IsCollisionGroupRegistered("Players") and not workspace:CollisionGroupsAreCollidable("Heroes", "Doors"))
        physics:UnregisterCollisionGroup("Heroes")
        workspace:UnregisterCollisionGroup("Missing")
        assert(not physics:IsCollisionGroupRegistered("Heroes") and physics:GetMaxCollisionGroups() == 32)
        assert(not pcall(workspace.UnregisterCollisionGroup, workspace, "Default"))
        assert(not pcall(headless.client, game.Players.Player1, [[workspace:RenameCollisionGroup("Doors", "Gates")]]))
    "#,
        ],
        0,
    );
}

#[test]
fn starter_player_settings_start_each_character() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position = true, Vector3.new(200, 1, 200), Vector3.new(0, -0.5, 0)
        floor.Parent = workspace
        local starter = game:GetService("StarterPlayer")
        starter.CharacterWalkSpeed, starter.CharacterJumpPower, starter.CharacterJumpHeight = 24, 60, 10
        starter.CharacterUseJumpPower, starter.CharacterMaxSlopeAngle = false, 45
        starter.AutoJumpEnabled = false
        -- A character spawns with StarterPlayer's settings, and its player's
        -- AutoJumpEnabled, copied from StarterPlayer when the player joined.
        local p = headless.join(7)
        p:LoadCharacter()
        local h = p.Character.Humanoid
        assert(h.WalkSpeed == 24 and h.JumpPower == 60 and math.abs(h.JumpHeight - 10) < 1e-4)
        assert(h.UseJumpPower == false and h.MaxSlopeAngle == 45 and h.AutoJumpEnabled == false)
        -- It walks at that speed.
        task.wait(0.5)
        local root = p.Character.HumanoidRootPart
        local start = root.Position
        h:Move(Vector3.new(0, 0, -1))
        task.wait(1)
        h:Move(Vector3.zero)
        local walked = ((root.Position - start) * Vector3.new(1, 0, 1)).Magnitude
        assert(walked > 21 and walked < 25, walked)
        -- Changing the settings changes only characters that spawn later.
        starter.CharacterWalkSpeed = 10
        assert(h.WalkSpeed == 24)
        p.AutoJumpEnabled = true
        p:LoadCharacter()
        assert(p.Character.Humanoid.WalkSpeed == 10 and p.Character.Humanoid.AutoJumpEnabled == true)
    "#,
        ],
        0,
    );
}

#[test]
fn r6_rigs_follow_the_game_avatar_type() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local Players = game:GetService("Players")
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position = true, Vector3.new(80, 1, 80), Vector3.new(0, -0.5, 0)
        floor.Parent = workspace
        local r6 = Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R6)
        assert(r6.Humanoid.RigType == Enum.HumanoidRigType.R6 and r6.Humanoid.HipHeight == 0)
        for _, name in { "HumanoidRootPart", "Head", "Torso", "Left Arm", "Right Arm", "Left Leg", "Right Leg" } do
            assert(r6:FindFirstChild(name), name)
        end
        assert(r6["Left Leg"].Size == Vector3.new(1, 2, 1) and r6.Humanoid:GetLimb(r6["Right Arm"]) == Enum.Limb.RightArm)
        assert(not pcall(Players.CreateHumanoidModelFromDescription, Players, Instance.new("HumanoidDescription"), "R6"))

        -- The place's avatar type decides spawned characters; the fixture overrides it.
        game:GetService("StarterPlayer").GameSettingsAvatar = Enum.GameAvatarType.R6
        local a = headless.join(5)
        a:LoadCharacter()
        assert(a.Character.Humanoid.RigType == Enum.HumanoidRigType.R6 and a.Character:FindFirstChild("UpperTorso") == nil)
        a.Character:PivotTo(CFrame.new(0, 6, 0))
        task.wait(1)
        assert(math.abs(a.Character.HumanoidRootPart.Position.Y - 3) < 0.05)
        a.Character.Humanoid:MoveTo(Vector3.new(12, 0, 0))
        a.Character.Humanoid.MoveToFinished:Wait()
        assert((a.Character.Torso.Position - Vector3.new(12, 3, 0)).Magnitude < 1)
        headless.avatarType = Enum.GameAvatarType.R15
        a:LoadCharacter()
        assert(a.Character.Humanoid.RigType == Enum.HumanoidRigType.R15)

        -- With PlayerChoice each user's avatar decides.
        headless.avatarType = Enum.GameAvatarType.PlayerChoice
        headless.avatars = { [6] = { RigType = "R6" } }
        local b = headless.join(6)
        b:LoadCharacter()
        a:LoadCharacter()
        assert(b.Character.Humanoid.RigType == Enum.HumanoidRigType.R6 and a.Character.Humanoid.RigType == Enum.HumanoidRigType.R15)
        assert(Players:CreateHumanoidModelFromUserIdAsync(6).Humanoid.RigType == Enum.HumanoidRigType.R6)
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
fn streaming_sends_parts_and_models_around_each_focus() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local V = Vector3.new
        workspace.StreamingEnabled = true
        workspace.StreamingTargetRadius = 100
        local function part(name, at, parent)
            local q = Instance.new("Part")
            q.Name, q.Anchored, q.Position, q.Parent = name, true, at, parent or workspace
            return q
        end
        local function model(name, mode, at)
            local m = Instance.new("Model")
            m.Name, m.ModelStreamingMode = name, mode
            part("A", at, m)
            part("B", at + V(300, 0, 0), m)
            Instance.new("StringValue", m).Name = "Tag"
            m.Parent = workspace
            return m
        end
        part("Floor", V(0, -0.5, 0)).Size = V(50, 1, 50)
        part("Near", V(20, 1, 0))
        local far = part("Far", V(500, 1, 0))
        Instance.new("Folder", workspace).Name = "Stuff"
        local M = Enum.ModelStreamingMode
        model("Atomic", M.Atomic, V(30, 1, 0))
        model("Distant", M.Atomic, V(600, 1, 0))
        model("Kept", M.Persistent, V(900, 1, 0))
        local mine = model("Mine", M.PersistentPerPlayer, V(900, 1, 50))
        model("Theirs", M.PersistentPerPlayer, V(900, 1, 90))
        model("Loose", M.Nonatomic, V(30, 1, 30))
        local p = game.Players:GetPlayers()[1]
        mine:AddPersistentPlayer(p)
        p:LoadCharacter()
        task.wait(0.5)

        -- Parts and atomic models near the character stream in; far ones do not. Other
        -- instances, persistent models and a nonatomic model's container are always held.
        local held = headless.client(p, [[
            local w = workspace
            local loose = w:FindFirstChild("Loose")
            return {
                near = w:FindFirstChild("Near") ~= nil, far = w:FindFirstChild("Far") ~= nil,
                folder = w:FindFirstChild("Stuff") ~= nil,
                atomic = w:FindFirstChild("Atomic") ~= nil and w.Atomic:FindFirstChild("B") ~= nil,
                distant = w:FindFirstChild("Distant") ~= nil,
                kept = w:FindFirstChild("Kept") ~= nil and w.Kept:FindFirstChild("B") ~= nil,
                mine = w:FindFirstChild("Mine") ~= nil, theirs = w:FindFirstChild("Theirs") ~= nil,
                loose = loose ~= nil and loose:FindFirstChild("A") ~= nil and loose:FindFirstChild("B") == nil and loose:FindFirstChild("Tag") ~= nil,
            }
        ]])
        assert(held.near and not held.far and held.folder and held.atomic and not held.distant, "streamed")
        assert(held.kept and held.mine and not held.theirs and held.loose, "persistent")

        -- A part moved into range streams in, and so does an area asked for.
        far.Position = V(50, 1, 0)
        task.wait(0.2)
        part("Away", V(0, 1, 800))
        p:RequestStreamAroundAsync(V(0, 1, 800))
        assert(headless.client(p, [[return workspace:FindFirstChild("Far") ~= nil and workspace:FindFirstChild("Away") ~= nil]]))

        -- Units stay with the default StreamOutBehavior; Opportunistic streams out what
        -- lies beyond the target radius, keeping the copy for when it streams back in.
        headless.client(p, [[
            _G.atomic, _G.removed = workspace.Atomic, 0
            workspace.ChildRemoved:Connect(function(c) if c == _G.atomic then _G.removed += 1 end end)
        ]])
        p.Character:PivotTo(CFrame.new(2000, 5, 0))
        task.wait(0.3)
        assert(headless.client(p, [[return workspace:FindFirstChild("Atomic") == _G.atomic]]))
        workspace.StreamOutBehavior = Enum.StreamOutBehavior.Opportunistic
        p.Character:PivotTo(CFrame.new(2000, 5, 1))
        task.wait(0.3)
        assert(headless.client(p, [[return workspace:FindFirstChild("Atomic") == nil and _G.removed == 1 and _G.atomic.Parent == nil]]))
        p.Character:PivotTo(CFrame.new(0, 5, 0))
        task.wait(0.3)
        assert(headless.client(p, [[return workspace:FindFirstChild("Atomic") == _G.atomic]]))

        -- A ReplicationFocus streams around itself instead of the character.
        local focus = part("Focus", V(0, 1, -3000))
        part("Outpost", V(30, 1, -3000))
        p.ReplicationFocus = focus
        focus.Position = V(0, 2, -3000)
        task.wait(0.3)
        assert(headless.client(p, [[return workspace:FindFirstChild("Outpost") ~= nil]]))
        "#,
        ],
        0,
    );
}
#[test]
fn low_memory_streams_out_content_beyond_the_minimum_radius() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local V = Vector3.new
        workspace.StreamingEnabled = true
        workspace.StreamingTargetRadius = 300
        workspace.StreamingMinRadius = 64
        local function part(name, at)
            local q = Instance.new("Part")
            q.Name, q.Anchored, q.Position = name, true, at
            q.Parent = workspace
            return q
        end
        part("Floor", V(0, -0.5, 0)).Size = V(1000, 1, 1000)
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        task.wait(0.5)
        part("Near", V(30, 1, 0))
        part("Far", V(150, 1, 0))
        local keep = Instance.new("Model")
        keep.Name, keep.ModelStreamingMode = "Keep", Enum.ModelStreamingMode.Persistent
        local kept = Instance.new("Part")
        kept.Anchored, kept.Position, kept.Parent = true, V(200, 1, 0), keep
        keep.Parent = workspace
        task.wait(0.1)
        local held = [[
            local names = {}
            for _, name in { "Near", "Far", "Later", "Keep" } do
                if workspace:FindFirstChild(name) then table.insert(names, name) end
            end
            return table.concat(names, ",")
        ]]
        assert(headless.client(p, held) == "Near,Far,Keep")
        -- The default LowMemory behavior keeps what streamed in until memory runs low.
        assert(workspace.StreamOutBehavior == Enum.StreamOutBehavior.Default)
        headless.setMemoryLow(p, true)
        assert(headless.lowMemoryClients[p.UserId] == true)
        assert(headless.client(p, held) == "Near,Keep", headless.client(p, held))
        -- While low, content beyond StreamingMinRadius stays out.
        part("Later", V(100, 1, 0))
        task.wait(0.1)
        assert(headless.client(p, held) == "Near,Keep")
        headless.setMemoryLow(p, false)
        assert(headless.lowMemoryClients[p.UserId] == nil)
        task.wait(0.1)
        assert(headless.client(p, held) == "Near,Far,Later,Keep", headless.client(p, held))
        assert(not pcall(headless.setMemoryLow, "Player1", true))
    "#,
        ],
        0,
    );
}
#[test]
fn streaming_takes_time_at_a_rate_and_integrity_pauses_gameplay() {
    // About 25 virtual seconds of a walking character and streaming clients, which
    // takes more than the default 15 wall seconds on a slow runner.
    run(
        &[
            "--empty",
            "--timeout",
            "60",
            "-e",
            r#"
        local V = Vector3.new
        workspace.StreamingEnabled = true
        workspace.StreamingTargetRadius = 300
        workspace.StreamingMinRadius = 64
        local function part(name, at, size)
            local q = Instance.new("Part")
            q.Name, q.Anchored, q.Position, q.Size = name, true, at, size or V(2, 1, 2)
            q.Parent = workspace
            return q
        end
        part("Floor", V(0, -0.5, 0), V(4000, 1, 4000))
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        task.wait(0.5)
        local count = [[
            local n = 0
            for _, c in workspace:GetChildren() do
                if c.Name == "Crate" then n += 1 end
            end
            return n
        ]]
        -- Without a rate, content streams at once.
        for i = 1, 5 do
            part("Crate", V(10 * i, 1, 20))
        end
        task.wait(0.1)
        assert(headless.client(p, count) == 5)

        -- At 10 parts a second, the nearest arrive first. Default acts as Disabled, so
        -- nothing pauses.
        headless.streamingRate = 10
        for i = 1, 20 do
            part("Crate", V(100 + 5 * i, 1, 20))
        end
        task.wait(0.55)
        local n = headless.client(p, count)
        assert(n > 5 and n < 25, n)
        assert(headless.client(p, [[return workspace:FindFirstChild("Crate") ~= nil]]))
        assert(p.GameplayPaused == false)
        task.wait(2.5)
        assert(headless.client(p, count) == 25)

        -- MinimumRadiusPause pauses while content within StreamingMinRadius waits,
        -- on the server and the client, and holds the character still.
        workspace.StreamingIntegrityMode = Enum.StreamingIntegrityMode.MinimumRadiusPause
        local changes = 0
        p:GetPropertyChangedSignal("GameplayPaused"):Connect(function()
            changes += 1
        end)
        headless.client(p, [[
            _G.paused = {}
            local me = game.Players.LocalPlayer
            me:GetPropertyChangedSignal("GameplayPaused"):Connect(function()
                table.insert(_G.paused, me.GameplayPaused)
            end)
        ]])
        local root = p.Character.HumanoidRootPart
        local start = root.Position
        p.Character.Humanoid:MoveTo(V(0, 3, -100))
        for i = 1, 20 do
            part("Rock", start + V(-20, 0, 2 * i))
        end
        task.wait(0.5)
        assert(p.GameplayPaused and changes == 1)
        assert(headless.client(p, [[return game.Players.LocalPlayer.GameplayPaused]]))
        local held = root.Position
        task.wait(0.3)
        assert(p.GameplayPaused and (root.Position - held).Magnitude < 0.01, tostring(root.Position - held))
        task.wait(1.7)
        assert(not p.GameplayPaused and changes == 2)
        assert(headless.client(p, [[return _G.paused[1] == true and _G.paused[2] == false]]))
        task.wait(0.5)
        assert((root.Position - start).Magnitude > 4, "walks again")
        p.Character.Humanoid:MoveTo(root.Position)
        task.wait(0.2)

        -- Content waiting beyond the minimum radius does not pause.
        for i = 1, 20 do
            part("Far", root.Position + V(150, 0, 2 * i))
        end
        task.wait(0.3)
        assert(not p.GameplayPaused)
        task.wait(2)

        -- PauseOutsideLoadedArea pauses only while waiting content touches the
        -- character's bounding box, such as floor under its feet.
        workspace.StreamingIntegrityMode = Enum.StreamingIntegrityMode.PauseOutsideLoadedArea
        for i = 1, 20 do
            part("Pebble", root.Position + V(30, 0, 2 * i))
        end
        task.wait(0.3)
        assert(not p.GameplayPaused)
        task.wait(2)
        for i = 1, 40 do
            part("Tile", V(root.Position.X, -0.5, root.Position.Z + 0.01 * i), V(4, 1, 4))
        end
        task.wait(0.3)
        assert(p.GameplayPaused)
        task.wait(4)
        assert(not p.GameplayPaused)

        -- A request stays a focus until its area has streamed in, or its timeout passes.
        local outposts = [[
            local n = 0
            for _, c in workspace:GetChildren() do
                if c.Name == "Outpost" then n += 1 end
            end
            return n
        ]]
        for i = 1, 30 do
            part("Outpost", V(2 * i, 1, 2000))
        end
        p:RequestStreamAroundAsync(V(0, 1, 2000))
        task.wait(3.5)
        assert(headless.client(p, outposts) == 30)
        for i = 1, 30 do
            part("Outpost", V(2 * i, 1, 3000))
        end
        p:RequestStreamAroundAsync(V(0, 1, 3000), 0.5)
        task.wait(3.5)
        n = headless.client(p, outposts)
        assert(n > 30 and n < 50, n)

        -- Turning streaming off ends a pause.
        for i = 1, 40 do
            part("Tile", V(root.Position.X, -0.5, root.Position.Z + 0.01 * i), V(4, 1, 4))
        end
        task.wait(0.3)
        assert(p.GameplayPaused)
        workspace.StreamingEnabled = false
        part("Last", V(0, 1, 900))
        task.wait(0.2)
        assert(not p.GameplayPaused)
        "#,
        ],
        0,
    );
}
#[test]
fn play_streaming_requests_and_persistent_models() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "0",
            "-e",
            r#"
        local players = game:GetService("Players")
        local loaded = {}
        workspace.PersistentLoaded:Connect(function(player) table.insert(loaded, player) end)
        local p = headless.join(7, "Seven")
        local model = Instance.new("Model")
        model.Name, model.Parent = "Vault", workspace
        local part = Instance.new("Part")
        part.Parent = model
        task.wait(0.2)
        assert(#loaded == 1 and loaded[1] == p)
        -- Persistence is kept on the server and visible to the player's own client.
        assert(#model:GetPersistentPlayers() == 0)
        model:AddPersistentPlayer(p)
        model:AddPersistentPlayer(p)
        assert(#model:GetPersistentPlayers() == 1 and model:GetPersistentPlayers()[1] == p)
        assert(select(2, pcall(model.AddPersistentPlayer, model)) == "PersistentPerPlayer player not specified.")
        assert(not pcall(model.RemovePersistentPlayer, model, part))
        task.wait(0.1)
        assert(headless.client(p, [[
            local m = workspace.Vault
            local list = m:GetPersistentPlayers()
            m:RemovePersistentPlayer(game.Players.LocalPlayer)
            return #list == 1 and list[1] == game.Players.LocalPlayer
        ]]))
        assert(#model:GetPersistentPlayers() == 1)
        model:RemovePersistentPlayer(p)
        assert(#model:GetPersistentPlayers() == 0)
        -- Streaming requests yield one frame and are recorded.
        local t = os.clock()
        p:RequestStreamAroundAsync(Vector3.new(1, 2, 3), 5)
        assert(os.clock() > t)
        local r = headless.streamRequests[1]
        assert(r.player == p and r.position == Vector3.new(1, 2, 3) and r.timeOut == 5)
        assert(not pcall(p.RequestStreamAroundAsync, p, "here"))
        headless.client(p, [[game.Players.LocalPlayer:RequestStreamAroundAsync(Vector3.zero)]])
        assert(headless.streamRequests[2].player == p and headless.streamRequests[2].timeOut == 0)
        p:AddReplicationFocus(part)
        p:AddReplicationFocus(part)
        assert(#headless.replicationFoci[p] == 1 and headless.replicationFoci[p][1] == part)
        headless.client(p, [[game.Players.LocalPlayer:RemoveReplicationFocus(workspace.Vault.Part)]])
        assert(#headless.replicationFoci[p] == 1)
        p:RemoveReplicationFocus(part)
        assert(#headless.replicationFoci[p] == 0)
        assert(not pcall(p.AddReplicationFocus, p, model))
    "#,
        ],
        0,
    );
}

#[test]
fn server_property_writes_replicate_to_running_clients() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local Players = game:GetService("Players")
        local player = Players.Player1
        workspace.Gravity = 80
        Players.RespawnTime = 9
        local part = Instance.new("Part")
        part.Name = "Crate"
        part.Parent = workspace
        local gui = Instance.new("ScreenGui")
        local label = Instance.new("TextLabel", gui)
        gui.Parent = game:GetService("ReplicatedStorage")
        headless.client(player, [[
            assert(workspace.Gravity == 80 and game:GetService("Players").RespawnTime == 9)
            assert(workspace.Crate.Transparency == 0)
        ]])
        part.Transparency = 0.5
        part.Color = Color3.new(1, 0, 0)
        part.Material = Enum.Material.Neon
        label.Text = "Round 2"
        workspace.Gravity = 50
        game:GetService("StarterPlayer").CharacterWalkSpeed = 24
        local folder = Instance.new("Folder")
        folder.Name = "Later"
        folder.Parent = workspace
        local pointer = Instance.new("ObjectValue", game:GetService("ReplicatedStorage"))
        pointer.Value = part
        headless.client(player, [[
            -- Nothing arrives before the next heartbeat.
            assert(workspace.Crate.Transparency == 0 and workspace:FindFirstChild("Later") == nil)
        ]])
        task.wait()
        headless.client(player, [[
            local crate = workspace.Crate
            assert(crate.Transparency == 0.5 and crate.Color == Color3.new(1, 0, 0) and crate.Material == Enum.Material.Neon)
            assert(game:GetService("ReplicatedStorage").ScreenGui.TextLabel.Text == "Round 2")
            assert(workspace.Gravity == 50 and game:GetService("StarterPlayer").CharacterWalkSpeed == 24)
            assert(workspace:FindFirstChild("Later") and game:GetService("ReplicatedStorage").ObjectValue.Value == crate)
            crate.Transparency = 1
        ]])
        task.wait()
        assert(part.Transparency == 0.5)
    "#,
        ],
        0,
    );
}

#[test]
fn humanoid_events_and_velocity_reach_clients() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, Vector3.new(200, 2, 200), Vector3.new(0, -1, 0), workspace
        local a, b = game.Players.Player1, game.Players.Player2
        a:LoadCharacter()
        task.wait(0.5)
        local listen = [[
            local h = workspace:WaitForChild("Player1"):WaitForChild("Humanoid")
            _G.log, _G.speed = {}, nil
            h.StateChanged:Connect(function(_, new) table.insert(_G.log, new.Name) end)
            h.Running:Connect(function(speed) _G.speed = speed end)
            h.Jumping:Connect(function(on) table.insert(_G.log, "jumping:" .. tostring(on)) end)
            h.FreeFalling:Connect(function(on) table.insert(_G.log, "falling:" .. tostring(on)) end)
        ]]
        headless.client(a, listen)
        headless.client(b, listen)
        local h = a.Character.Humanoid
        h:Move(Vector3.new(1, 0, 0))
        task.wait(0.5)
        -- The owning client and the other client hear Running and read the root's velocity.
        for _, p in { a, b } do
            local speed, vx = headless.client(p, [[
                return _G.speed, workspace.Player1.HumanoidRootPart.AssemblyLinearVelocity.X
            ]])
            assert(math.abs(speed - 16) < 0.1 and math.abs(vx - 16) < 0.1, `{speed} {vx}`)
        end
        h:Move(Vector3.zero)
        task.wait(0.5)
        h.Jump = true
        task.wait(1.5)
        for _, p in { a, b } do
            local log = headless.client(p, "return table.concat(_G.log, ' ')")
            assert(log == "Jumping jumping:true Freefall jumping:false falling:true Landed falling:false Running", log)
            assert(headless.client(p, "return _G.speed") < 0.1)
        end
        -- A state a script sets reaches the clients too.
        h:ChangeState(Enum.HumanoidStateType.Physics)
        task.wait()
        assert(headless.client(a, "return _G.log[#_G.log]") == "Physics")
    "#,
        ],
        0,
    );
}

#[test]
fn jumps_pass_through_jumping_and_landed_and_double_jumps_work() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, Vector3.new(200, 2, 200), Vector3.new(0, -1, 0), workspace
        local ledge = Instance.new("Part")
        ledge.Anchored, ledge.Size, ledge.Position, ledge.Parent = true, Vector3.new(10, 4, 10), Vector3.new(40, 2, 0), workspace
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        task.wait(0.5)
        local h, root = p.Character.Humanoid, p.Character.HumanoidRootPart
        local states, jumping = {}, {}
        h.StateChanged:Connect(function(_, s) table.insert(states, s.Name) end)
        h.Jumping:Connect(function(on) table.insert(jumping, on) end)
        -- A jump enters Jumping, then Freefall, and lands through Landed.
        h.Jump = true
        task.wait(1.5)
        assert(table.concat(states, " ") == "Jumping Freefall Landed Running", table.concat(states, " "))
        assert(#jumping == 2 and jumping[1] == true and jumping[2] == false)
        -- Walking off a ledge falls and lands the same way.
        root.CFrame = CFrame.new(40, 7, 0)
        task.wait(0.5)
        table.clear(states)
        h:MoveTo(Vector3.new(55, 0, 0))
        h.MoveToFinished:Wait()
        assert(table.concat(states, " ") == "Freefall Landed Running", table.concat(states, " "))
        -- Landed disabled, a landing goes straight to Running.
        h:SetStateEnabled(Enum.HumanoidStateType.Landed, false)
        table.clear(states)
        h.Jump = true
        task.wait(1.5)
        assert(table.concat(states, " ") == "Jumping Freefall Running", table.concat(states, " "))
        h:SetStateEnabled(Enum.HumanoidStateType.Landed, true)
        local function peak()
            local start, best = root.Position.Y, root.Position.Y
            for _ = 1, 90 do
                task.wait()
                best = math.max(best, root.Position.Y)
            end
            return best - start
        end
        h.Jump = true
        local single = peak()
        -- Roblox's Double Jump example for ChangeState, run on the client as written.
        headless.client(p, [[
            local UserInputService = game:GetService("UserInputService")
            local character = workspace.Player1
            local humanoid = character:WaitForChild("Humanoid")
            local doubleJumpEnabled = false
            humanoid.StateChanged:Connect(function(_oldState, newState)
                if newState == Enum.HumanoidStateType.Jumping then
                    if not doubleJumpEnabled then
                        task.wait(0.2)
                        if humanoid:GetState() == Enum.HumanoidStateType.Freefall then
                            doubleJumpEnabled = true
                        end
                    end
                elseif newState == Enum.HumanoidStateType.Landed then
                    doubleJumpEnabled = false
                end
            end)
            UserInputService.InputBegan:Connect(function(inputObject)
                if inputObject.KeyCode == Enum.KeyCode.Space then
                    if doubleJumpEnabled then
                        if humanoid:GetState() ~= Enum.HumanoidStateType.Jumping then
                            humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
                            task.spawn(function()
                                doubleJumpEnabled = false
                            end)
                        end
                    end
                end
            end)
        ]])
        h.Jump = true
        task.delay(0.3, function()
            headless.key(p, Enum.KeyCode.Space, true)
            headless.key(p, Enum.KeyCode.Space, false)
        end)
        local double = peak()
        assert(single > 5.5 and single < 6.5 and double > 1.8 * single, `{single} {double}`)
    "#,
        ],
        0,
    );
}

#[test]
fn seat_references_to_a_respawned_character_reach_its_client() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        headless.client(p, "return 1")
        local seat = Instance.new("Seat")
        seat.Anchored, seat.Size, seat.Position, seat.Parent = true, Vector3.new(2, 1, 2), Vector3.new(0, 0.5, -10), workspace
        -- The seat reaches the client in the same frame as the new character and its rider.
        p:LoadCharacter()
        seat:Sit(p.Character.Humanoid)
        task.wait(0.2)
        assert(headless.client(p, [[
            local h = workspace.Player1:FindFirstChildOfClass("Humanoid")
            local seat = workspace.Seat
            return seat.Occupant == h and h.SeatPart == seat and seat.Occupant:IsDescendantOf(game)
        ]]))
        p:LoadCharacter()
        seat:Sit(p.Character.Humanoid)
        task.wait(0.2)
        assert(headless.client(p, [[
            local h = workspace.Player1:FindFirstChildOfClass("Humanoid")
            return workspace.Seat.Occupant == h and h.SeatPart == workspace.Seat
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn new_instances_reach_clients_in_the_order_the_server_added_them() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local player = game:GetService("Players").Player1
        local folder = Instance.new("Folder")
        folder.Name = "Items"
        folder.Parent = workspace
        task.wait()
        headless.client(player, [[
            _G.added = {}
            workspace.Items.ChildAdded:Connect(function(child) table.insert(_G.added, child.Name) end)
        ]])
        local names = {}
        for i = 1, 12 do
            local item = Instance.new("Folder")
            item.Name = "Item" .. i
            item.Parent = folder
            table.insert(names, item.Name)
        end
        task.wait()
        local got = headless.client(player, [[
            local list = {}
            for _, child in workspace.Items:GetChildren() do
                table.insert(list, child.Name)
            end
            return table.concat(list, " ") .. "|" .. table.concat(_G.added, " ")
        ]])
        local expected = table.concat(names, " ")
        assert(got == expected .. "|" .. expected, got)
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
fn input_queries_report_held_keys_buttons_and_gamepads() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        headless.client(p, [[
            local input = game:GetService("UserInputService")
            _G.events = {}
            input.GamepadConnected:Connect(function(pad) table.insert(_G.events, "+" .. pad.Name) end)
            input.GamepadDisconnected:Connect(function(pad) table.insert(_G.events, "-" .. pad.Name) end)
            input.InputBegan:Connect(function(io) table.insert(_G.events, io.UserInputType.Name .. ":" .. io.KeyCode.Value) end)
            game:GetService("ContextActionService"):BindAction("aim", function(_, state)
                _G.aim = state.Name
            end, false, Enum.UserInputType.MouseButton2)
        ]])
        local function client(code) return headless.client(p, code) end
        assert(client([[
            local input = game:GetService("UserInputService")
            return #input:GetKeysPressed() == 0 and #input:GetMouseButtonsPressed() == 0
                and #input:GetConnectedGamepads() == 0 and not input.GamepadEnabled
                and #input:GetGamepadState(Enum.UserInputType.Gamepad1) == 0
        ]]))
        headless.key(p, Enum.KeyCode.W, true)
        headless.key(p, Enum.KeyCode.LeftShift, true)
        headless.mouseLocation = Vector2.new(40, 50)
        headless.key(p, Enum.UserInputType.MouseButton2, true)
        assert(client([[
            local input = game:GetService("UserInputService")
            local keys = input:GetKeysPressed()
            local buttons = input:GetMouseButtonsPressed()
            return #keys == 2 and keys[1].KeyCode == Enum.KeyCode.W and keys[2].KeyCode == Enum.KeyCode.LeftShift
                and input:IsKeyDown(Enum.KeyCode.LeftShift) and input:IsKeyDown("W")
                and #buttons == 1 and buttons[1].UserInputType == Enum.UserInputType.MouseButton2
                and buttons[1].KeyCode.Value == 0 and buttons[1].Position == Vector3.new(40, 50, 0)
                and input:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
                and not input:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
                and _G.aim == "Begin"
        ]]))
        headless.key(p, Enum.KeyCode.W, false)
        headless.key(p, Enum.UserInputType.MouseButton2, false)
        assert(client([[
            local input = game:GetService("UserInputService")
            local keys = input:GetKeysPressed()
            return #keys == 1 and keys[1].KeyCode == Enum.KeyCode.LeftShift and not input:IsKeyDown(Enum.KeyCode.W)
                and #input:GetMouseButtonsPressed() == 0 and _G.aim == "End"
        ]]))
        -- Gamepads connect on first use; their buttons are not keyboard keys.
        assert(client([[return game:GetService("UserInputService"):GetStringForKeyCode(Enum.KeyCode.ButtonR1)]]) == "ButtonR1")
        headless.key(p, Enum.KeyCode.ButtonA, true)
        headless.key(p, Enum.KeyCode.ButtonX, true, Enum.UserInputType.Gamepad2)
        headless.key(p, Enum.KeyCode.ButtonX, false, Enum.UserInputType.Gamepad2)
        assert(client([[
            local input = game:GetService("UserInputService")
            local pads = input:GetConnectedGamepads()
            local state = {}
            for _, io in input:GetGamepadState(Enum.UserInputType.Gamepad2) do
                state[io.KeyCode] = io.UserInputState
            end
            return #pads == 2 and pads[1] == Enum.UserInputType.Gamepad1 and pads[2] == Enum.UserInputType.Gamepad2
                and input.GamepadEnabled and input:GetGamepadConnected(Enum.UserInputType.Gamepad2)
                and not input:GetGamepadConnected(Enum.UserInputType.Gamepad3)
                and input:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonA)
                and not input:IsGamepadButtonDown(Enum.UserInputType.Gamepad2, Enum.KeyCode.ButtonX)
                and not input:IsKeyDown(Enum.KeyCode.ButtonA) and #input:GetKeysPressed() == 1
                and #input:GetGamepadState(Enum.UserInputType.Gamepad2) == 18
                and state[Enum.KeyCode.ButtonX] == Enum.UserInputState.End
                and state[Enum.KeyCode.ButtonA] == Enum.UserInputState.None
                and input:GetStringForKeyCode(Enum.KeyCode.ButtonR1) == "ButtonRB"
                and input:GetStringForKeyCode(Enum.KeyCode.ButtonA) == "ButtonA"
        ]]))
        headless.gamepad(p, Enum.UserInputType.Gamepad2, false)
        assert(client([[
            local events = table.concat(_G.events, " ")
            return events == `Keyboard:{Enum.KeyCode.W.Value} Keyboard:{Enum.KeyCode.LeftShift.Value} MouseButton2:0 +Gamepad1 Gamepad1:{Enum.KeyCode.ButtonA.Value} +Gamepad2 Gamepad2:{Enum.KeyCode.ButtonX.Value} -Gamepad2`, events
        ]]))
        -- Key strings follow a US QWERTY layout.
        assert(client([[
            local input = game:GetService("UserInputService")
            local function str(key, format) return input:GetStringForKeyCode(key, format) end
            local ok, err = pcall(input.IsMouseButtonPressed, input, nil)
            return str(Enum.KeyCode.Q) == "Q" and str(Enum.KeyCode.Equals) == "=" and str(Enum.KeyCode.At) == "2"
                and str(Enum.KeyCode.Seven) == "7" and str(Enum.KeyCode.LeftControl) == "LeftControl"
                and str(Enum.KeyCode.LeftControl, Enum.KeyCodeStringFormat.Abbreviated) == "LCtrl"
                and str(Enum.KeyCode.Escape, Enum.KeyCodeStringFormat.Abbreviated) == "Esc"
                and str(Enum.KeyCode.Tab, Enum.KeyCodeStringFormat.Abbreviated) == "Tab"
                and not ok and err:find("Argument 1 missing or nil")
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn text_bounds_size_offsets_and_font_families() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local TS = game:GetService("TextService")
        local p = Instance.new("GetTextBoundsParams")
        assert(p.Text == "" and p.Size == 20 and p.Width == 0 and p.RichText == false)
        assert(p.Font.Family == "rbxasset://fonts/families/SourceSansPro.json" and p.Font.Weight == Enum.FontWeight.Regular)
        p.Text = "Hello world!"
        assert(p.Text == "Hello world!")
        local b = TS:GetTextBoundsAsync(p)
        assert(b == TS:GetTextSize("Hello world!", 20, Enum.Font.SourceSans, Vector2.new(1e6, 1e6)), tostring(b))
        p.Width = 50
        local wrapped = TS:GetTextBoundsAsync(p)
        assert(wrapped.X == 50 and wrapped.Y > 20, tostring(wrapped))
        p.Width, p.RichText, p.Text = 0, true, "<b>Hi</b> &amp;"
        assert(TS:GetTextBoundsAsync(p) == TS:GetTextSize("Hi &", 20, Enum.Font.SourceSans, Vector2.new(1e6, 1e6)))
        assert(select(2, pcall(TS.GetTextBoundsAsync, TS)) == "Argument 1 missing or nil")
        assert(TS:GetTextSizeOffsetAsync(20, p.Font) == 0)
        headless.textSizeOffset = 4
        assert(TS:GetTextSizeOffsetAsync(20, p.Font) == 4)
        local ok, e = pcall(TS.GetFamilyInfoAsync, TS, "rbxasset://fonts/families/Arimo.json")
        assert(not ok and e == "Request asset was not found", e)
        headless.fontFamilies = { ["rbxasset://fonts/families/Arimo.json"] = { Name = "Arimo", Faces = {
            { Name = "Regular" }, { Name = "Bold", Weight = Enum.FontWeight.Bold },
        } } }
        local t = os.clock()
        local info = TS:GetFamilyInfoAsync("rbxasset://fonts/families/Arimo.json")
        assert(os.clock() > t)
        assert(info.Name == "Arimo" and #info.Faces == 2 and info.Faces[2].Weight == Enum.FontWeight.Bold and info.Faces[1].Style == Enum.FontStyle.Normal)
        t = os.clock()
        TS:GetFamilyInfoAsync("rbxasset://fonts/families/Arimo.json")
        assert(os.clock() == t)
    "#,
        ],
        0,
    );
}

#[test]
fn the_mouse_wheel_scrolls_scrolling_frames() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        headless.create("PlayerGui").Parent = p
        task.wait()
        local function client(code) return headless.client(p, code) end
        client([[
            local gui = Instance.new("ScreenGui")
            gui.IgnoreGuiInset = true
            gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            _G.frames = {}
            local function frame(name, x, y, w, h, canvas, props, parent)
                local sf = Instance.new("ScrollingFrame")
                sf.Name, sf.Position, sf.Size, sf.CanvasSize = name, UDim2.fromOffset(x, y), UDim2.fromOffset(w, h), canvas
                for k, v in props or {} do sf[k] = v end
                sf.Parent = parent or gui
                _G.frames[name] = sf
                return sf
            end
            frame("Tall", 20, 20, 200, 200, UDim2.fromOffset(200, 2000))
            frame("Sideways", 250, 20, 200, 200, UDim2.fromOffset(2000, 200), { ScrollingDirection = Enum.ScrollingDirection.X })
            frame("Flat", 480, 20, 200, 200, UDim2.fromOffset(2000, 100))
            frame("Wide", 710, 20, 200, 200, UDim2.fromOffset(2000, 300))
            frame("Off", 940, 20, 200, 200, UDim2.fromOffset(200, 2000), { ScrollingEnabled = false })
            local outer = frame("Outer", 20, 300, 400, 400, UDim2.fromOffset(400, 2000))
            frame("Inner", 0, 0, 200, 200, UDim2.fromOffset(200, 450), nil, outer)
            frame("Disabled", 200, 0, 200, 200, UDim2.fromOffset(200, 2000), { ScrollingEnabled = false }, outer)
            local outer2 = frame("Outer2", 500, 300, 400, 400, UDim2.fromOffset(400, 2000))
            frame("Across", 0, 0, 200, 200, UDim2.fromOffset(2000, 100), { ScrollingDirection = Enum.ScrollingDirection.X }, outer2)
            _G.changes = 0
            _G.frames.Tall:GetPropertyChangedSignal("CanvasPosition"):Connect(function() _G.changes += 1 end)
            _G.at = function(name) local c = _G.frames[name].CanvasPosition return c.X, c.Y end
        ]])
        local function at(name) return client(`return _G.at("{name}")`) end
        local function wheel(pos, delta, n)
            headless.moveMouse(p, pos)
            for _ = 1, n or 1 do headless.wheel(p, delta) end
        end
        -- A notch backward moves the canvas 100 pixels down, easing there on a spring.
        wheel(Vector2.new(120, 120), -1)
        task.wait(0.05)
        local x, y = at("Tall")
        assert(x == 0 and y > 30 and y < 95, y)
        task.wait(1)
        x, y = at("Tall")
        assert(x == 0 and y == 100 and client("return _G.changes") > 5, y)
        -- Notches add to the target; forward scrolls back toward the start.
        wheel(Vector2.new(120, 120), -1, 3)
        task.wait(1)
        assert(select(2, at("Tall")) == 400)
        wheel(Vector2.new(120, 120), 1)
        task.wait(1)
        assert(select(2, at("Tall")) == 300)
        -- It stops at the end of the canvas.
        wheel(Vector2.new(120, 120), -1, 30)
        task.wait(1)
        local bottom = client("local sf = _G.frames.Tall return sf.AbsoluteCanvasSize.Y - sf.AbsoluteWindowSize.Y")
        assert(select(2, at("Tall")) == bottom, bottom)
        -- A write to CanvasPosition stops the motion.
        wheel(Vector2.new(120, 120), 1)
        task.wait()
        client("_G.frames.Tall.CanvasPosition = Vector2.new(0, 50)")
        task.wait(1)
        assert(select(2, at("Tall")) == 50)
        -- Frames that scroll only across take the wheel across; a frame that scrolls
        -- down keeps it down, even at its end. Disabled frames stay.
        wheel(Vector2.new(350, 120), -1)
        wheel(Vector2.new(580, 120), -1)
        wheel(Vector2.new(810, 120), -1, 3)
        wheel(Vector2.new(1040, 120), -1)
        task.wait(1)
        assert(at("Sideways") == 100 and at("Flat") == 100)
        x, y = at("Wide")
        assert(x == 0 and y > 0 and y < 300, `{x} {y}`)
        assert(select(2, at("Off")) == 0)
        -- An inner frame takes the wheel until its end, then its parent does; a frame
        -- that cannot scroll passes it on.
        wheel(Vector2.new(120, 400), -1, 3)
        task.wait(1)
        local innerEnd = client("local sf = _G.frames.Inner return sf.AbsoluteCanvasSize.Y - sf.AbsoluteWindowSize.Y")
        assert(select(2, at("Inner")) == innerEnd and select(2, at("Outer")) == 0, innerEnd)
        wheel(Vector2.new(120, 400), -1)
        task.wait(1)
        assert(select(2, at("Outer")) == 100)
        wheel(Vector2.new(320, 400), -1)
        task.wait(1)
        assert(select(2, at("Outer")) == 200 and select(2, at("Disabled")) == 0)
        -- A frame that scrolls only across leaves the wheel to a parent that scrolls down.
        wheel(Vector2.new(600, 400), -1)
        task.wait(1)
        assert(at("Across") == 0 and select(2, at("Outer2")) == 100)
    "#,
        ],
        0,
    );
}

#[test]
fn pointer_actions_and_device_sensors_reach_the_client() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        headless.client(p, [[
            local input = game:GetService("UserInputService")
            _G.log = {}
            input.PointerAction:Connect(function(wheel, pan, pinch, processed)
                table.insert(_G.log, `pointer {wheel} {pan.X},{pan.Y} {pinch} {processed}`)
            end)
            input.DeviceAccelerationChanged:Connect(function(io) table.insert(_G.log, `accel {io.UserInputType.Name} {io.Position}`) end)
            input.DeviceGravityChanged:Connect(function(io) table.insert(_G.log, `gravity {io.Position}`) end)
            input.DeviceRotationChanged:Connect(function(io, cf)
                table.insert(_G.log, `rotation {io.UserInputType.Name} {math.round(math.deg(io.Delta.Y))} {math.round(math.deg(select(2, cf:ToEulerAnglesXYZ())))}`)
            end)
        ]])
        headless.wheel(p, 1)
        headless.trackpad(p, Vector2.new(3, -4), 0.5)
        assert(not pcall(headless.motion, p, { acceleration = Vector3.new(0, 1, 0) }))
        assert(not pcall(headless.motion, p, { rotation = Vector3.zero }))
        headless.client(p, [[
            local input = game:GetService("UserInputService")
            input.AccelerometerEnabled = true
            input.GyroscopeEnabled = true
            assert(input:GetDeviceAcceleration().Position == Vector3.zero)
            local io, cf = input:GetDeviceRotation()
            assert(cf == CFrame.identity and io.UserInputType == Enum.UserInputType.Gyro)
        ]])
        headless.motion(p, { acceleration = Vector3.new(0, 1, 0), gravity = Vector3.new(0, 0, -1), rotation = CFrame.Angles(0, math.rad(30), 0) })
        headless.motion(p, { rotation = CFrame.Angles(0, math.rad(45), 0) })
        local got = headless.client(p, [[
            local input = game:GetService("UserInputService")
            local io, cf = input:GetDeviceRotation()
            return table.concat(_G.log, "|") .. "|" .. tostring(input:GetDeviceAcceleration().Position) .. "|" .. tostring(input:GetDeviceGravity().Position) .. "|" .. math.round(math.deg(io.Position.Y))
        ]])
        assert(got == "pointer 1 0,0 0 false|pointer 0 3,-4 0.5 false|accel Accelerometer 0, 1, 0|gravity 0, 0, -1|rotation Gyro 30 30|rotation Gyro 15 45|0, 1, 0|0, 0, -1|45", got)
    "#,
        ],
        0,
    );
}

#[test]
fn styles_reach_the_layout_animate_and_follow_style_queries() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local sheet = Instance.new("StyleSheet")
        sheet.Parent = game:GetService("ReplicatedStorage")
        local sized = Instance.new("StyleRule")
        sized.Selector = "Frame"
        sized:SetProperties({ Size = UDim2.fromOffset(300, 100), BackgroundTransparency = 0 })
        sized:SetPropertyTransition("BackgroundTransparency", TweenInfo.new(1, Enum.EasingStyle.Linear))
        local narrow = Instance.new("StyleRule")
        narrow.Selector = "@Narrow"
        narrow:SetProperty("BackgroundColor3", Color3.new(1, 0, 0))
        sheet:SetStyleRules({ sized, narrow })
        local gui = Instance.new("ScreenGui")
        local link = Instance.new("StyleLink")
        link.StyleSheet, link.Parent = sheet, gui
        local frame = Instance.new("Frame")
        frame.Parent = gui
        gui.Parent = game:GetService("StarterGui")
        task.wait()

        -- Styled values place GUI objects in the estimated layout; set ones win.
        assert(frame.AbsoluteSize == Vector2.new(300, 100), tostring(frame.AbsoluteSize))
        frame.Size = UDim2.fromOffset(50, 40)
        assert(frame.AbsoluteSize == Vector2.new(50, 40))

        -- A styled value moves to a new one by its rule's transition.
        assert(frame:GetStyled("BackgroundTransparency") == 0)
        sized:SetProperty("BackgroundTransparency", 1)
        task.wait(0.5)
        local mid = frame:GetStyled("BackgroundTransparency")
        assert(mid > 0.4 and mid < 0.6, mid)
        task.wait(0.6)
        assert(frame:GetStyled("BackgroundTransparency") == 1)

        -- A StyleQuery holds while its conditions do, and its parent then matches @Name.
        local query = Instance.new("StyleQuery")
        query.Name = "Narrow"
        query:SetConditions({ MaxSize = Vector2.new(400, math.huge), Size = 3, PreferredInput = "Touch" })
        assert(query:GetCondition("MaxSize") == Vector2.new(400, math.huge))
        assert(query:GetCondition("Size") == nil and query:GetCondition("PreferredInput") == nil)
        -- The ScreenGui fills the 1280 by 720 viewport, too wide for this query.
        query.Parent = gui
        assert(not query.IsActive)
        local inner = query:Clone()
        inner.Parent = frame
        assert(inner.IsActive and frame:GetStyled("BackgroundColor3") == Color3.new(1, 0, 0))
        inner:SetCondition("MinSize", Vector2.new(100, 0))
        assert(not inner.IsActive and frame:GetStyled("BackgroundColor3") ~= Color3.new(1, 0, 0))
        inner:SetConditions({ MinSize = Vector2.zero, AspectRatioRange = NumberRange.new(1, 2) })
        assert(inner.IsActive and inner:GetConditions().AspectRatioRange.Max == 2)
        "#,
        ],
        0,
    );
}
#[test]
fn style_sheets_style_linked_gui_through_rules_tokens_and_states() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local tokens = Instance.new("StyleSheet")
        tokens:SetAttribute("Magenta", Color3.new(1, 0, 0.6))
        tokens:SetAttribute("Radius", UDim.new(0, 20))
        tokens.Parent = ReplicatedStorage
        local theme = Instance.new("StyleSheet")
        theme:SetAttribute("FrameColor", "$Magenta")
        theme.Parent = ReplicatedStorage
        theme:SetDerives({ tokens })
        local sheet = Instance.new("StyleSheet")
        sheet.Parent = ReplicatedStorage
        sheet:SetDerives({ theme })
        assert(sheet:GetDerives()[1] == theme and #sheet:GetChildren() == 1)

        local frameRule = Instance.new("StyleRule")
        frameRule.Selector = "Frame"
        frameRule:SetProperties({ BackgroundColor3 = "$FrameColor", Size = UDim2.fromOffset(300, 160), AnchorPt = 1 })
        assert(frameRule:GetProperty("AnchorPt") == nil and frameRule:GetProperty("BackgroundColor3") == "$FrameColor")
        local cornerRule = Instance.new("StyleRule")
        cornerRule.Selector = "::UICorner"
        cornerRule:SetProperty("CornerRadius", "$Radius")
        cornerRule.Parent = frameRule
        local hotRule = Instance.new("StyleRule")
        hotRule.Selector = "Frame.Hot > TextLabel"
        hotRule:SetProperty("TextSize", 30)
        local rulesChanged = 0
        sheet.StyleRulesChanged:Connect(function() rulesChanged += 1 end)
        sheet:SetStyleRules({ frameRule, hotRule })
        assert(sheet:GetStyleRules()[1] == frameRule and hotRule.Priority == 1)
        task.wait()
        assert(rulesChanged == 2, rulesChanged)
        frameRule:SetPropertyTransition("BackgroundColor3", TweenInfo.new(1))
        frameRule:SetDefaultPropertyTransition("$Fast")
        assert(frameRule:GetPropertyTransitions().BackgroundColor3.Time == 1 and frameRule:GetDefaultPropertyTransition() == "$Fast")
        assert(not pcall(frameRule.SetPropertyTransition, frameRule, "Size", 5))

        local gui = Instance.new("ScreenGui")
        local frame = Instance.new("Frame")
        frame.Parent = gui
        local label = Instance.new("TextLabel")
        label.Parent = frame
        gui.Parent = workspace
        -- Nothing is styled until a StyleLink links the sheet.
        assert(frame:GetStyled("Size") == UDim2.new())
        local link = Instance.new("StyleLink")
        link.StyleSheet = sheet
        link.Parent = gui
        assert(frame:GetStyled("BackgroundColor3") == Color3.new(1, 0, 0.6))
        assert(frame.BackgroundColor3 ~= Color3.new(1, 0, 0.6))
        assert(frame:GetStyled("CornerRadius", "::UICorner") == UDim.new(0, 20))
        assert(label:GetStyled("CornerRadius", "::UICorner") == Instance.new("UICorner").CornerRadius)
        assert(label:GetStyled("TextSize") == label.TextSize)
        frame.Size = UDim2.fromOffset(10, 10)
        assert(frame:GetStyled("Size") == UDim2.fromOffset(10, 10))

        local changes, sizes = 0, 0
        label.StyledPropertiesChanged:Connect(function() changes += 1 end)
        label:GetStyledPropertyChangedSignal("TextSize"):Connect(function() sizes += 1 end)
        frame:AddTag("Hot")
        task.wait()
        assert(label:GetStyled("TextSize") == 30 and changes == 1 and sizes == 1)
        hotRule.Priority = -1
        hotRule:SetProperty("TextSize", nil)
        task.wait()
        assert(label:GetStyled("TextSize") == label.TextSize and changes == 2 and sizes == 2)
        tokens:SetAttribute("Magenta", Color3.new(0, 0, 1))
        assert(frame:GetStyled("BackgroundColor3") == Color3.new(0, 0, 1))

        local bad = Instance.new("StyleRule")
        bad.Selector = "Frame:Hovr"
        assert(bad.SelectorError ~= "" and frameRule.SelectorError == "")

        -- State selectors follow GuiState on a client.
        local p = game.Players:GetPlayers()[1]
        headless.client(p, [[
            local sheet = Instance.new("StyleSheet")
            local rule = Instance.new("StyleRule")
            rule.Selector = "TextButton:Hover"
            rule:SetProperty("BackgroundTransparency", 0.5)
            rule.Parent = sheet
            sheet.Parent = game:GetService("ReplicatedStorage")
            local gui = Instance.new("ScreenGui")
            local link = Instance.new("StyleLink")
            link.StyleSheet, link.Parent = sheet, gui
            local button = Instance.new("TextButton")
            button.Size, button.Parent = UDim2.fromOffset(100, 100), gui
            gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            _G.button = button
        ]])
        assert(headless.client(p, [[return _G.button:GetStyled("BackgroundTransparency")]]) == 0)
        headless.moveMouse(p, Vector2.new(50, 50))
        assert(headless.client(p, [[return _G.button:GetStyled("BackgroundTransparency")]]) == 0.5)
    "#,
        ],
        0,
    );
}

#[test]
fn virtual_input_drives_client_input_and_vr_recenters_the_head() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local function client(code) return headless.client(p, code) end
        assert(not pcall(function() return game:GetService("UserInputService"):CreateVirtualInput() end))
        client([[
            local gui = Instance.new("ScreenGui")
            gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            local button = Instance.new("TextButton")
            button.Size, button.Position, button.Parent = UDim2.fromOffset(100, 100), UDim2.fromOffset(200, 200), gui
            local box = Instance.new("TextBox")
            box.Size, box.Position, box.Parent = UDim2.fromOffset(100, 30), UDim2.fromOffset(400, 200), gui
            _G.button, _G.box, _G.log, _G.wheel = button, box, {}, 0
            button.Activated:Connect(function() table.insert(_G.log, "activated") end)
            local UIS = game:GetService("UserInputService")
            UIS.InputBegan:Connect(function(io) table.insert(_G.log, io.UserInputType.Name .. " " .. io.KeyCode.Name) end)
            UIS.TouchStarted:Connect(function(io) table.insert(_G.log, "touch " .. io.Position.X .. "," .. io.Position.Y) end)
            UIS.PointerAction:Connect(function(wheel) _G.wheel += wheel end)
            _G.vi = UIS:CreateVirtualInput()
            assert(_G.vi.ScreenInsets == Enum.ScreenInsets.None)
        ]])
        local log = client([[
            local vi = _G.vi
            vi:SendKey(true, Enum.KeyCode.W)
            vi:SendKey(false, Enum.KeyCode.W)
            assert(not pcall(vi.SendKey, vi, true, Enum.KeyCode.Escape))
            assert(not pcall(vi.SendKey, vi, true, Enum.KeyCode.W, true))
            vi:SendKey(true, Enum.KeyCode.Backspace, true)
            vi.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
            vi:SendMouseButton(Vector2.new(250, 250), Enum.UserInputType.MouseButton1, true)
            assert(not pcall(vi.SendMouseButton, vi, Vector2.new(250, 250), Enum.UserInputType.MouseButton1, true))
            vi:SendMouseButton(Vector2.new(250, 250), Enum.UserInputType.MouseButton1, false)
            assert(not pcall(vi.SendMouseButton, vi, Vector2.new(250, 250), Enum.UserInputType.Touch, true))
            vi:SendPointerAction(Vector2.new(250, 250), { Wheel = 2 })
            vi:SendPointerAction(Vector2.new(250, 250), {})
            assert(not pcall(vi.SendMouseDelta, vi, Vector2.new(5, 0)))
            _G.box:CaptureFocus()
            vi:SendTextInput("hi")
            vi:SendTextInput(" there")
            vi:SendTouch(1, Enum.UserInputState.Begin, Vector2.new(250, 250))
            assert(not pcall(vi.SendTouch, vi, 1, Enum.UserInputState.Begin, Vector2.new(250, 250)))
            assert(not pcall(vi.SendTouch, vi, 2, Enum.UserInputState.End, Vector2.new(250, 250)))
            vi:SendTouch(1, Enum.UserInputState.End, Vector2.new(250, 250))
            task.wait()
            task.wait()
            vi.ScreenInsets = Enum.ScreenInsets.None
            assert(not pcall(vi.SendMousePosition, vi, Vector2.new(20, 20)))
            assert(not pcall(vi.SendMousePosition, vi, Vector2.new(0 / 0, 20)))
            assert(_G.box.Text == "hi there" and _G.wheel == 2)
            return table.concat(_G.log, ",")
        ]])
        assert(log == "Keyboard W,Keyboard Backspace,MouseButton1 None,activated,touch 250,250,Touch None,activated", log)
        assert(headless.mouseLocation == Vector2.new(250, 250))

        -- VR readings come from headless.vr on a client with VREnabled.
        local head = client([[
            local UIS = game:GetService("UserInputService")
            UIS.VREnabled = true
            _G.changes = 0
            game:GetService("VRService").UserCFrameChanged:Connect(function() _G.changes += 1 end)
            return UIS:GetUserCFrame(Enum.UserCFrame.Head) == CFrame.identity
        ]])
        assert(head)
        headless.vr(p, { Head = CFrame.new(1, 5, 0) * CFrame.Angles(0, 1, 0), LeftHand = CFrame.new(1, 4, -1) })
        assert(client([[
            local VR = game:GetService("VRService")
            local before = VR:GetUserCFrame(Enum.UserCFrame.Head)
            game:GetService("UserInputService"):RecenterUserHeadCFrame()
            local after = VR:GetUserCFrame(Enum.UserCFrame.Head)
            local hand = VR:GetUserCFrame(Enum.UserCFrame.LeftHand)
            return before.Position == Vector3.new(1, 5, 0) and after.Position.Magnitude < 1e-5
                and after.LookVector:FuzzyEq(Vector3.new(0, 0, -1), 1e-5) and math.abs(hand.Position.Y + 1) < 1e-5
                and VR:GetUserCFrameEnabled(Enum.UserCFrame.LeftHand) and not VR:GetUserCFrameEnabled(Enum.UserCFrame.RightHand)
                and _G.changes == 4
        ]]))
    "#,
        ],
        0,
    );
}
#[test]
fn device_cameras_view_characters_on_touch_clients() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local view = game:GetService("PlayerViewService")
        local a, b = unpack(game.Players:GetPlayers())
        a:LoadCharacter()
        b:LoadCharacter()
        task.wait(0.5)
        local offset = CFrame.new(0, 0.5, -2) * CFrame.Angles(0, math.pi, 0)
        -- Without a camera reading, or off a touch device, it is the identity.
        assert(view:GetDeviceCameraCFrame(a) == CFrame.identity and view:GetDeviceCameraCFrame() == CFrame.identity)
        headless.deviceCamera(a, offset)
        assert(view:GetDeviceCameraCFrame(a) == CFrame.identity)
        headless.clientGame(a):GetService("UserInputService").TouchEnabled = true
        local want = a.Character.Head.CFrame * offset
        assert(view:GetDeviceCameraCFrame(a):FuzzyEq(want, 1e-4))
        assert(view:GetDeviceCameraCFrame(b) == CFrame.identity and view:GetDeviceCameraCFrame() == CFrame.identity)
        -- A client reads its own copy of the character, for the local player by default.
        headless.sync()
        assert(headless.client(a, [[
            local view = game:GetService("PlayerViewService")
            local me = game.Players.LocalPlayer
            local want = me.Character.Head.CFrame * ...
            return view:GetDeviceCameraCFrame():FuzzyEq(want, 1e-4) and view:GetDeviceCameraCFrame(me) == view:GetDeviceCameraCFrame()
        ]], offset))
        assert(headless.client(b, "return game:GetService('PlayerViewService'):GetDeviceCameraCFrame() == CFrame.identity"))
        assert(headless.client(b, "local p = game.Players[...] return p.Character.Head.CFrame * select(2, ...) == game:GetService('PlayerViewService'):GetDeviceCameraCFrame(p)", a.Name, offset))
        -- It follows the head, and nil turns the camera off.
        a.Character:PivotTo(a.Character:GetPivot() * CFrame.new(5, 0, 0))
        assert(view:GetDeviceCameraCFrame(a):FuzzyEq(a.Character.Head.CFrame * offset, 1e-4))
        a.Character.Head:Destroy()
        assert(view:GetDeviceCameraCFrame(a) == CFrame.identity)
        a:LoadCharacter()
        assert(view:GetDeviceCameraCFrame(a) ~= CFrame.identity)
        headless.deviceCamera(a, nil)
        assert(view:GetDeviceCameraCFrame(a) == CFrame.identity)
        assert(not pcall(view.GetDeviceCameraCFrame, view, workspace) and not pcall(view.GetDeviceCameraCFrame, view, "x"))
        assert(not pcall(headless.deviceCamera, a, 5))
    "#,
        ],
        0,
    );
}
#[test]
fn vr_settings_touchpads_and_navigation_requests() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local vr = game:GetService("VRService")
        -- The server has no VR device, and its calls change nothing.
        assert(vr.VREnabled == false and vr.GuiInputUserCFrame == Enum.UserCFrame.Head and vr.ThirdPersonFollowCamEnabled == false)
        vr:SetTouchpadMode(Enum.VRTouchpad.Left, Enum.VRTouchpadMode.ABXY)
        assert(vr:GetTouchpadMode(Enum.VRTouchpad.Left) == Enum.VRTouchpadMode.Touch)
        local r = headless.client(p, [[
            local vr = game:GetService("VRService")
            local before = vr.VREnabled
            game:GetService("UserInputService").VREnabled = true
            local out = { enabled = not before and vr.VREnabled, left = vr:GetTouchpadMode(Enum.VRTouchpad.Left) }
            local changes, nav = {}, nil
            vr.TouchpadModeChanged:Connect(function(pad, mode) table.insert(changes, pad.Name .. "=" .. mode.Name) end)
            vr.NavigationRequested:Connect(function(cframe, from) nav = { cframe, from } end)
            vr:SetTouchpadMode(Enum.VRTouchpad.Left, Enum.VRTouchpadMode.VirtualThumbstick)
            vr:SetTouchpadMode(Enum.VRTouchpad.Left, Enum.VRTouchpadMode.VirtualThumbstick)
            vr:SetTouchpadMode(Enum.VRTouchpad.Right, Enum.VRTouchpadMode.ABXY)
            out.changes = table.concat(changes, ",")
            out.right = vr:GetTouchpadMode(Enum.VRTouchpad.Right)
            vr:RequestNavigation(CFrame.new(1, 2, 3), Enum.UserCFrame.RightHand)
            out.nav = nav[1].Position == Vector3.new(1, 2, 3) and nav[2] == Enum.UserCFrame.RightHand
            out.badOrder = not pcall(vr.RequestNavigation, vr, Enum.UserCFrame.Head, CFrame.new())
            out.badPad = not pcall(vr.GetTouchpadMode, vr, 1)
            local seen = {}
            vr:GetPropertyChangedSignal("ThirdPersonFollowCamEnabled"):Connect(function() table.insert(seen, "follow") end)
            vr:GetPropertyChangedSignal("GuiInputUserCFrame"):Connect(function() table.insert(seen, "gui") end)
            _G.seen = seen
            return out
        ]])
        assert(r.enabled and r.left == Enum.VRTouchpadMode.Touch and r.right == Enum.VRTouchpadMode.ABXY)
        assert(r.changes == "Left=VirtualThumbstick,Right=ABXY" and r.nav and r.badOrder and r.badPad, r.changes)
        -- The user's comfort setting and input device come from the fixture.
        headless.vrSettings(p, { ThirdPersonFollowCamEnabled = true, GuiInputUserCFrame = Enum.UserCFrame.RightHand })
        local after = headless.client(p, [[
            local vr = game:GetService("VRService")
            return { vr.ThirdPersonFollowCamEnabled, vr.GuiInputUserCFrame, table.concat(_G.seen, ",") }
        ]])
        assert(after[1] == true and after[2] == Enum.UserCFrame.RightHand and after[3] == "gui,follow", after[3])
        assert(vr.ThirdPersonFollowCamEnabled == false, "the server keeps its own")
        assert(not pcall(headless.vrSettings, p, { ThirdPersonFollowCamEnabled = 1 }))
        "#,
        ],
        0,
    );
}

#[test]
fn gui_state_input_sink_and_rotation_follow_input() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local function client(code) return headless.client(p, code) end
        client([[
            local gui = Instance.new("ScreenGui")
            gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            local frame = Instance.new("Frame")
            frame.Size, frame.Rotation, frame.Parent = UDim2.fromOffset(300, 300), 30, gui
            local button = Instance.new("TextButton")
            button.Size, button.Rotation, button.Parent = UDim2.fromOffset(100, 100), -45, frame
            local cover = Instance.new("Frame")
            cover.Size, cover.Position, cover.ZIndex, cover.Parent = UDim2.fromOffset(50, 50), UDim2.fromOffset(150, 150), 5, gui
            _G.button, _G.frame, _G.cover, _G.states, _G.clicks, _G.processed = button, frame, cover, {}, 0, {}
            button:GetPropertyChangedSignal("GuiState"):Connect(function() table.insert(_G.states, button.GuiState.Name) end)
            button.Activated:Connect(function() _G.clicks += 1 end)
            game:GetService("UserInputService").InputBegan:Connect(function(io, processed) table.insert(_G.processed, processed) end)
        ]])
        -- AbsoluteRotation adds up Rotation through the GuiObject ancestors.
        assert(client([[return _G.frame.AbsoluteRotation == 30 and _G.button.AbsoluteRotation == -15 and _G.frame.Parent.AbsoluteRotation == 0]]))
        assert(client([[return not pcall(function() _G.button.AbsoluteRotation = 1 end) and not pcall(function() _G.button.GuiState = Enum.GuiState.Press end)]]))
        -- GuiState follows the mouse: Hover over the button, Press while held, Idle away.
        headless.moveMouse(p, Vector2.new(50, 50))
        headless.key(p, Enum.UserInputType.MouseButton1, true)
        assert(client([[return _G.button.GuiState == Enum.GuiState.Press]]))
        headless.key(p, Enum.UserInputType.MouseButton1, false)
        headless.moveMouse(p, Vector2.new(250, 250))
        client([[_G.button.Interactable = false]])
        client([[_G.button.Interactable = true]])
        local states = client([[return table.concat(_G.states, ",")]])
        assert(states == "Hover,Press,Hover,Idle,NonInteractable,Idle", states)
        -- InputSink starts as Activate on buttons and None elsewhere.
        assert(client([[return _G.button.InputSink == Enum.InputSink.Activate and _G.frame.InputSink == Enum.InputSink.None]]))
        assert(client([[return not pcall(function() _G.frame.InputSink = "Some" end)]]))
        -- A frame that sinks activation keeps a press from the button below it.
        client([[
            _G.cover.Position = UDim2.fromOffset(0, 0)
            _G.cover.InputSink = "Activate"
            table.clear(_G.processed)
        ]])
        headless.moveMouse(p, Vector2.new(20, 20))
        headless.key(p, Enum.UserInputType.MouseButton1, true)
        headless.key(p, Enum.UserInputType.MouseButton1, false)
        assert(client([[return _G.clicks == 1 and _G.processed[1] == true]]))
        -- Without Active or InputSink, the cover passes the press through.
        client([[_G.cover.InputSink = Enum.InputSink.None]])
        headless.key(p, Enum.UserInputType.MouseButton1, true)
        headless.key(p, Enum.UserInputType.MouseButton1, false)
        assert(client([[return _G.clicks == 2]]))
        -- A button that neither is Active nor sinks takes the press without processing it.
        client([[
            _G.cover.Visible = false
            _G.button.Active, _G.button.InputSink = false, Enum.InputSink.None
            table.clear(_G.processed)
        ]])
        headless.key(p, Enum.UserInputType.MouseButton1, true)
        headless.key(p, Enum.UserInputType.MouseButton1, false)
        assert(client([[return _G.clicks == 3 and _G.processed[1] == false]]))
    "#,
        ],
        0,
    );
}

#[test]
fn moving_the_mouse_after_a_hovered_gui_object_is_destroyed() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        -- Tests outside Play give players no PlayerGui.
        headless.create("PlayerGui").Parent = p
        task.wait()
        headless.client(p, [[
            local gui = Instance.new("ScreenGui")
            gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            local frame = Instance.new("Frame")
            frame.Size, frame.Parent = UDim2.fromOffset(100, 100), gui
            _G.frame, _G.left = frame, 0
            frame.MouseLeave:Connect(function() _G.left += 1 end)
        ]])
        headless.moveMouse(p, Vector2.new(50, 50))
        headless.client(p, "_G.frame:Destroy()")
        headless.moveMouse(p, Vector2.new(300, 300))
        headless.key(p, Enum.UserInputType.MouseButton1, true)
        headless.key(p, Enum.UserInputType.MouseButton1, false)
        assert(headless.client(p, "return _G.left") == 0, "a destroyed object hears no MouseLeave")
    "#,
        ],
        0,
    );
}

#[test]
fn player_scripts_register_settings_menu_modes() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local function names(list)
            local out = {}
            for _, item in list do table.insert(out, item.Name) end
            return table.concat(out, ",")
        end
        local modes = headless.movementModes(p)
        assert(names(modes.ComputerMovement) == "Default,KeyboardMouse,ClickToMove")
        assert(names(modes.ComputerCameraMovement) == "Default,Classic,Follow")
        assert(names(modes.TouchMovement) == "Default,Thumbstick,ClickToMove,DynamicThumbstick")
        assert(names(modes.TouchCameraMovement) == "Default,Classic,Follow")
        headless.client(p, [[
            local scripts = game.Players.LocalPlayer:WaitForChild("PlayerScripts")
            -- The first registration replaces the defaults; later ones add.
            scripts:RegisterComputerMovementMode(Enum.ComputerMovementMode.KeyboardMouse)
            scripts:RegisterComputerMovementMode("ClickToMove")
            scripts:RegisterComputerMovementMode(Enum.ComputerMovementMode.KeyboardMouse)
            scripts:RegisterTouchCameraMovementMode(Enum.TouchCameraMovementMode.Orbital)
            scripts:ClearComputerCameraMovementModes()
            scripts:ClearTouchMovementModes()
            scripts:RegisterTouchMovementMode(Enum.TouchMovementMode.Thumbstick)
            local ok, err = pcall(function() scripts:RegisterComputerCameraMovementMode(true) end)
            assert(not ok and err:find("Unable to cast boolean to ComputerCameraMovementMode"), err)
        ]])
        modes = headless.movementModes(p)
        assert(names(modes.ComputerMovement) == "KeyboardMouse,ClickToMove", names(modes.ComputerMovement))
        assert(names(modes.ComputerCameraMovement) == "" and names(modes.TouchMovement) == "Thumbstick")
        assert(names(modes.TouchCameraMovement) == "Orbital")
    "#,
        ],
        0,
    );
}

#[test]
fn dialogs_follow_the_choices_a_test_makes() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local V = Vector3.new
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, V(200, 1, 200), V(0, -0.5, 0), workspace
        local a, b = game.Players:GetPlayers()[1], game.Players:GetPlayers()[2]
        a:LoadCharacter()
        b:LoadCharacter()
        task.wait(0.5)
        local head = Instance.new("Part")
        head.Name, head.Anchored, head.Position, head.Parent = "NPCHead", true, V(5, 3, 0), workspace
        local dialog = Instance.new("Dialog")
        dialog.InitialPrompt, dialog.Parent = "Hello", head
        assert(not dialog.InUse and dialog.ConversationDistance == 25 and dialog.GoodbyeChoiceActive)
        dialog.TriggerDistance = 500
        assert(dialog.TriggerDistance == 400)
        local shop = Instance.new("DialogChoice")
        shop.Name, shop.UserDialog, shop.Parent = "Shop", "What do you sell?", dialog
        local sword = Instance.new("DialogChoice")
        sword.Name, sword.UserDialog, sword.GoodbyeChoiceActive, sword.Parent = "Sword", "A sword, please", false, shop
        local quest = Instance.new("DialogChoice")
        quest.Name, quest.Parent = "Quest", dialog
        task.wait()
        headless.client(a, [[
            local dialog = workspace.NPCHead.Dialog
            _G.said = {}
            dialog.DialogChoiceSelected:Connect(function(player, choice)
                table.insert(_G.said, player.Name .. ":" .. choice.Name)
            end)
        ]])
        -- One player talks at a time to a SinglePlayer dialog.
        assert(headless.dialog(a, dialog))
        assert(dialog.InUse and dialog:GetCurrentPlayers()[1] == a and #dialog:GetCurrentPlayers() == 1)
        assert(not headless.dialog(b, dialog), "a SinglePlayer dialog is busy")
        local ok, err = pcall(headless.dialog, a, dialog, sword)
        assert(not ok and err:find("not offered"), err)
        assert(headless.dialog(a, dialog, shop))
        assert(dialog.InUse, "a choice with choices under it goes on")
        assert(headless.dialog(a, dialog, sword))
        assert(not dialog.InUse and #dialog:GetCurrentPlayers() == 0, "a last choice without goodbye ends it")
        assert(headless.client(a, "return table.concat(_G.said, ',')") == "Player1:Shop,Player1:Sword")
        -- MultiplePlayers dialogs take everyone; goodbye and walking away end a talk.
        dialog.BehaviorType = Enum.DialogBehaviorType.MultiplePlayers
        assert(headless.dialog(a, dialog) and headless.dialog(b, dialog) and #dialog:GetCurrentPlayers() == 2)
        task.wait()
        assert(headless.client(b, "return #workspace.NPCHead.Dialog:GetCurrentPlayers() == 2 and workspace.NPCHead.Dialog.InUse"))
        headless.dialog(b, dialog, quest)
        headless.dialog(b, dialog, false)
        assert(dialog:GetCurrentPlayers()[1] == a and dialog.InUse)
        a.Character:PivotTo(CFrame.new(60, 3, 0))
        task.wait(0.1)
        assert(not dialog.InUse and #dialog:GetCurrentPlayers() == 0)
        assert(not headless.dialog(a, dialog), "out of ConversationDistance")
    "#,
        ],
        0,
    );
}

#[test]
fn mouse_input_reaches_gui_buttons_under_the_mouse() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local function client(code) return headless.client(p, code) end
        client([[
            local gui = Instance.new("ScreenGui")
            gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
            gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            _G.log = {}
            local function log(text) table.insert(_G.log, text) end
            local panel = Instance.new("Frame")
            panel.Name, panel.Size, panel.Position, panel.Parent = "Panel", UDim2.fromOffset(400, 300), UDim2.fromOffset(100, 100), gui
            local button = Instance.new("TextButton")
            button.Name, button.Size, button.Position, button.Parent = "Button", UDim2.fromOffset(100, 50), UDim2.fromOffset(20, 20), panel
            local cover = Instance.new("Frame")
            cover.Name, cover.Size, cover.Position, cover.Parent = "Cover", UDim2.fromOffset(50, 50), UDim2.fromOffset(200, 100), panel
            cover.ZIndex = 2
            local hidden = Instance.new("TextButton")
            hidden.Name, hidden.Visible, hidden.Size, hidden.Parent = "Hidden", false, UDim2.fromOffset(1000, 1000), gui
            local overlay = Instance.new("ScreenGui")
            overlay.DisplayOrder, overlay.Parent = 5, gui.Parent
            local badge = Instance.new("TextButton")
            badge.Name, badge.Size, badge.Position, badge.Parent = "Badge", UDim2.fromOffset(10, 10), UDim2.fromOffset(320, 220), overlay
            for _, name in { "MouseButton1Down", "MouseButton1Up", "MouseButton1Click", "MouseButton2Down", "MouseButton2Up", "MouseButton2Click" } do
                button[name]:Connect(function(...) log(name .. " " .. table.concat({...}, ",")) end)
            end
            button.Activated:Connect(function(io, count) log(`Activated {io.UserInputType.Name} {count}`) end)
            button.SecondaryActivated:Connect(function(io) log(`SecondaryActivated {io.UserInputType.Name}`) end)
            for _, obj in { panel, button } do
                for _, name in { "MouseEnter", "MouseLeave", "MouseMoved", "MouseWheelForward", "MouseWheelBackward" } do
                    obj[name]:Connect(function(x, y) log(`{obj.Name}.{name} {x},{y}`) end)
                end
            end
            local input = game:GetService("UserInputService")
            input.InputBegan:Connect(function(io, processed) log(`began {io.UserInputType.Name} {processed}`) end)
            input.InputChanged:Connect(function(io, processed) log(`changed {io.UserInputType.Name} {io.Position.Z} {processed}`) end)
            _G.names = function(x, y)
                local out = {}
                for _, o in game.Players.LocalPlayer.PlayerGui:GetGuiObjectsAtPosition(x, y) do table.insert(out, o.Name) end
                return table.concat(out, ",")
            end
        ]])
        assert(client("return _G.names(130, 130)") == "Button,Panel")
        assert(client("return _G.names(325, 225)") == "Badge,Cover,Panel")
        assert(client("return _G.names(5, 5)") == "")
        local function drain()
            return client("local l = table.concat(_G.log, ' | ') table.clear(_G.log) return l")
        end
        headless.moveMouse(p, Vector2.new(130, 130))
        task.wait()
        local moved = drain()
        assert(moved == "Button.MouseEnter 130,130 | Button.MouseMoved 130,130 | Panel.MouseEnter 130,130 | Panel.MouseMoved 130,130 | changed MouseMovement 0 true", moved)
        headless.key(p, Enum.UserInputType.MouseButton2, true)
        headless.key(p, Enum.UserInputType.MouseButton2, false)
        headless.key(p, Enum.UserInputType.MouseButton1, true)
        headless.key(p, Enum.UserInputType.MouseButton1, false)
        headless.key(p, Enum.UserInputType.MouseButton1, true)
        headless.key(p, Enum.UserInputType.MouseButton1, false)
        task.wait()
        local clicks = drain()
        assert(clicks == "MouseButton2Down 130,130 | began MouseButton2 true | MouseButton2Up 130,130 | MouseButton2Click  | SecondaryActivated MouseButton2"
            .. " | MouseButton1Down 130,130 | began MouseButton1 true | MouseButton1Up 130,130 | MouseButton1Click  | Activated MouseButton1 0"
            .. " | MouseButton1Down 130,130 | began MouseButton1 true | MouseButton1Up 130,130 | MouseButton1Click  | Activated MouseButton1 1", clicks)
        headless.wheel(p, 1)
        headless.wheel(p, -1)
        task.wait()
        local wheel = drain()
        assert(wheel:find("Button.MouseWheelForward 130,130") and wheel:find("Panel.MouseWheelBackward 130,130") and wheel:find("changed MouseWheel %-1 true"), wheel)
        -- Pressing on the button and releasing elsewhere is not a click.
        headless.key(p, Enum.UserInputType.MouseButton1, true)
        headless.moveMouse(p, Vector2.new(400, 350))
        headless.key(p, Enum.UserInputType.MouseButton1, false)
        task.wait()
        local away = drain()
        assert(away == "MouseButton1Down 130,130 | began MouseButton1 true | Button.MouseLeave 400,350 | Panel.MouseMoved 400,350 | changed MouseMovement 0 false", away)
        -- Outside the GUI, input is not processed.
        headless.moveMouse(p, Vector2.new(5, 5))
        headless.key(p, Enum.UserInputType.MouseButton1, true)
        task.wait()
        assert(drain() == "Panel.MouseLeave 5,5 | changed MouseMovement 0 false | began MouseButton1 false")
    "#,
        ],
        0,
    );
}

#[test]
fn drag_detectors_move_parts_from_mouse_and_touch_drags() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local V = Vector3.new
        local MB1 = Enum.UserInputType.MouseButton1
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, V(200, 1, 200), V(0, -0.5, 0), workspace
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        task.wait(0.5)
        headless.client(p, [[
            local cam = workspace.CurrentCamera
            cam.CameraType = Enum.CameraType.Scriptable
            cam.CFrame = CFrame.lookAt(Vector3.new(10, 20, 0.01), Vector3.new(10, 0, 0))
        ]])
        local function screen(at)
            return headless.client(p, [[
                local s = workspace.CurrentCamera:WorldToScreenPoint(...)
                return Vector2.new(s.X, s.Y)
            ]], at)
        end
        local function grab(at)
            headless.moveMouse(p, screen(at))
            headless.key(p, MB1, true)
            task.wait()
        end
        local function to(at)
            headless.moveMouse(p, screen(at))
            task.wait()
        end
        local function release()
            headless.key(p, MB1, false)
            task.wait()
        end
        local function near(a, b)
            return (a - b).Magnitude < 1e-3
        end
        local function newBox(x)
            local box = Instance.new("Part")
            box.Name, box.Anchored, box.Size, box.CFrame, box.Parent = "Box", true, V(2, 2, 2), CFrame.new(x or 10, 1, 0), workspace
            local d = Instance.new("DragDetector")
            d.Parent = box
            task.wait()
            return box, d
        end

        -- Properties follow Studio: Axis and SecondaryAxis are Orientation's X and Y axes.
        local d0 = Instance.new("DragDetector")
        assert(d0.Axis == V(0, 1, 0) and d0.SecondaryAxis == V(1, 0, 0) and d0.WorldAxis == V(0, 1, 0))
        assert(d0.DragStyle == Enum.DragDetectorDragStyle.TranslatePlane and d0.ResponseStyle == Enum.DragDetectorResponseStyle.Physical)
        d0.Axis = V(1, 0, 0)
        assert(near(d0.SecondaryAxis, V(0, -1, 0)), tostring(d0.SecondaryAxis))
        d0.SecondaryAxis = V(0, 0, 1)
        assert(near(d0.Orientation, V(90, 0, 0)), tostring(d0.Orientation))
        d0.SecondaryAxis = V(2, 0, 0)
        assert(near(d0.SecondaryAxis, V(0, 0, 1)), "a secondary axis along Axis changes nothing")
        d0.Axis = Vector3.zero
        assert(near(d0.Axis, V(1, 0, 0)))
        d0.MaxDragAngle, d0.MinDragAngle, d0.MaxForce, d0.TrackballRollFactor = 400, -400, -1, 5
        assert(d0.MaxDragAngle == 180 and d0.MinDragAngle == -180 and d0.MaxForce == 0 and d0.TrackballRollFactor == 1)
        local ok, err = pcall(function() d0:AddConstraintFunction("x", print) end)
        assert(not ok and err:find("Unable to cast string to int"), err)
        ok, err = pcall(function() d0:SetDragStyleFunction(5) end)
        assert(not ok and err:find("Unable to cast double to Function"), err)

        -- A default drag moves an anchored part in the XZ plane through the grabbed point.
        local box, d = newBox()
        assert(d:GetReferenceFrame() == CFrame.new(10, 1, 0))
        local log = {}
        d.DragStart:Connect(function(player, ray, view, hitFrame, part, vr, mode)
            assert(typeof(ray) == "Ray" and typeof(view) == "CFrame" and near(hitFrame.Position, V(10, 2, 0)) and vr == nil and mode == false)
            table.insert(log, "start:" .. player.Name .. ":" .. part.Name)
        end)
        d.DragContinue:Connect(function(player, ray) table.insert(log, "continue") end)
        d.DragEnd:Connect(function(player) table.insert(log, "end:" .. player.Name) end)
        local frames = 0
        d:GetPropertyChangedSignal("DragFrame"):Connect(function() frames += 1 end)
        task.wait()
        grab(V(10, 2, 0))
        to(V(14, 2, 3))
        assert(near(box.Position, V(14, 1, 3)) and near(d.DragFrame.Position, V(4, 0, 3)), tostring(box.Position))
        assert(d:GetReferenceFrame() == CFrame.new(10, 1, 0), "the reference frame stays put while the drag lasts")
        release()
        assert(table.concat(log, " ") == "start:Player1:Box continue end:Player1", table.concat(log, " "))
        assert(frames == 1)
        assert(headless.client(p, "return workspace.Box.Position") == V(14, 1, 3), "the server's move replicates")
        box:Destroy()

        -- Limits clamp DragFrame in the reference frame; constraint functions run by priority.
        local origin = Instance.new("Part")
        origin.Anchored, origin.CFrame, origin.Parent = true, CFrame.new(10, 1, 0), workspace
        box, d = newBox()
        d.ReferenceInstance = origin
        d.MinDragTranslation, d.MaxDragTranslation = V(0, 0, 0), V(5, 0, 2)
        local order = {}
        d:AddConstraintFunction(1, function(cf) table.insert(order, 1) return cf end)
        local snap = d:AddConstraintFunction(5, function(cf)
            table.insert(order, 5)
            return CFrame.new(math.round(cf.X), cf.Y, cf.Z) * cf.Rotation
        end)
        grab(V(10, 2, 0))
        to(V(13.4, 2, 6))
        assert(near(d.DragFrame.Position, V(3, 0, 2)) and near(box.Position, V(13, 1, 2)), tostring(d.DragFrame.Position))
        assert(table.concat(order, ",") == "5,1", table.concat(order, ","))
        snap:Disconnect()
        to(V(13.4, 2, 1))
        assert(near(box.Position, V(13.4, 1, 1)), "a disconnected constraint function stops")
        release()
        box:Destroy()
        origin:Destroy()

        -- TranslateLine follows the axis; RotateAxis turns about it within the angle limits.
        box, d = newBox()
        d.DragStyle, d.Axis = Enum.DragDetectorDragStyle.TranslateLine, V(1, 0, 0)
        grab(V(10, 2, 0))
        to(V(12, 2, 5))
        assert(box.Position.Y == 1 and box.Position.Z == 0 and math.abs(box.Position.X - 12) < 0.2, tostring(box.Position))
        to(V(12, 2, 0))
        assert(near(box.Position, V(12, 1, 0)), tostring(box.Position))
        release()
        d.DragStyle, d.Axis = Enum.DragDetectorDragStyle.RotateAxis, V(0, 1, 0)
        d.MinDragAngle, d.MaxDragAngle = 0, 45
        grab(V(12.9, 2, 0))
        to(V(12, 2, -0.9))
        local _, angle = box.CFrame:ToAxisAngle()
        assert(math.abs(math.deg(angle) - 45) < 0.01 and near(box.Position, V(12, 1, 0)), math.deg(angle))
        release()
        box:Destroy()

        -- A scriptable style places the pivot; Custom moves nothing but DragFrame.
        box, d = newBox()
        d.DragStyle = Enum.DragDetectorDragStyle.Scriptable
        d:SetDragStyleFunction(function(ray)
            assert(ray.Direction.Magnitude > 100, "the cursor ray reaches into the scene")
            return CFrame.new(ray.Origin + ray.Direction * ((2 - ray.Origin.Y) / ray.Direction.Y))
        end)
        grab(V(10, 2, 0))
        to(V(11, 2, 0))
        assert(near(box.Position, V(11, 2, 0)), tostring(box.Position))
        release()
        d.DragStyle, d.ResponseStyle = Enum.DragDetectorDragStyle.TranslatePlane, Enum.DragDetectorResponseStyle.Custom
        grab(V(11, 3, 0))
        to(V(13, 3, 0))
        assert(near(box.Position, V(11, 2, 0)) and near(d.DragFrame.Position, V(2, 0, 0)), tostring(d.DragFrame))
        release()
        box:Destroy()

        -- Permissions, Enabled and MaxActivationDistance refuse drags.
        box, d = newBox()
        local started = 0
        d.DragStart:Connect(function() started += 1 end)
        d.PermissionPolicy = Enum.DragDetectorPermissionPolicy.Nobody
        grab(V(10, 2, 0)) release()
        d.PermissionPolicy = Enum.DragDetectorPermissionPolicy.Scriptable
        grab(V(10, 2, 0)) release()
        local asked
        d:SetPermissionPolicyFunction(function(player, part) asked = { player, part } return true end)
        grab(V(10, 2, 0)) release()
        assert(started == 1 and asked[1] == p and asked[2] == box, started)
        d.Enabled = false
        grab(V(10, 2, 0)) release()
        d.Enabled, d.MaxActivationDistance = true, 5
        task.wait()
        grab(V(10, 2, 0)) release()
        assert(started == 1)
        box:Destroy()

        -- Geometric drags hold an unanchored part anchored; Physical ones pull it.
        box, d = newBox()
        box.Anchored, d.ResponseStyle = false, Enum.DragDetectorResponseStyle.Geometric
        task.wait(0.5)
        grab(V(10, 2, 0))
        assert(box.Anchored)
        to(V(12, 2, 0))
        release()
        assert(not box.Anchored and (box.Position - V(12, 1, 0)).Magnitude < 0.05, tostring(box.Position))
        d.ResponseStyle = Enum.DragDetectorResponseStyle.Physical
        task.wait(0.5)
        grab(V(12, 2, 0))
        to(V(15, 2, 0))
        assert(not box.Anchored)
        task.wait(1)
        assert((box.Position - V(15, 1, 0)).Magnitude < 0.5, tostring(box.Position))
        release()
        box:Destroy()

        -- RunLocally drags run on the client alone.
        box, d = newBox()
        d.RunLocally = true
        local serverStarts = 0
        d.DragStart:Connect(function() serverStarts += 1 end)
        task.wait()
        headless.client(p, [[
            local d = workspace.Box.DragDetector
            _G.starts = {}
            d.DragStart:Connect(function(player) table.insert(_G.starts, player == game.Players.LocalPlayer) end)
        ]])
        grab(V(10, 2, 0))
        to(V(11, 2, 0))
        release()
        assert(serverStarts == 0 and box.Position == V(10, 1, 0))
        assert(headless.client(p, "return _G.starts[1] == true and workspace.Box.Position == Vector3.new(11, 1, 0)"))
        box:Destroy()

        -- A touch drag on a touch client drags in the plane.
        box, d = newBox()
        task.wait()
        headless.clientGame(p):GetService("UserInputService").TouchEnabled = true
        headless.gesture(p, "Pan", { position = screen(V(10, 2, 0)), translation = screen(V(12, 2, 1)) - screen(V(10, 2, 0)), duration = 0.1 })
        task.wait()
        assert(near(box.Position, V(12, 1, 1)), tostring(box.Position))
    "#,
        ],
        0,
    );
}

#[test]
fn path2d_curves_match_studio() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        -- Tests outside Play give players no PlayerGui.
        headless.create("PlayerGui").Parent = p
        task.wait()
        assert(headless.client(p, [[
            local P, off = Path2DControlPoint.new, UDim2.fromOffset
            local function near(a, b, e)
                if typeof(a) == "UDim2" then
                    return math.abs(a.X.Scale - b.X.Scale) + math.abs(a.Y.Scale - b.Y.Scale) + math.abs(a.X.Offset - b.X.Offset) + math.abs(a.Y.Offset - b.Y.Offset) < (e or 1e-4)
                elseif typeof(a) == "Vector2" then
                    return (a - b).Magnitude < (e or 1e-3)
                end
                return math.abs(a - b) < (e or 1e-3)
            end
            local gui = Instance.new("ScreenGui")
            gui.Parent = game.Players.LocalPlayer.PlayerGui
            local frame = Instance.new("Frame")
            frame.Size, frame.Parent = UDim2.fromOffset(400, 200), gui
            local path = Instance.new("Path2D")
            local ok, err = pcall(path.GetLength, path)
            assert(not ok and err:find("invalid parent"), err)
            path.Parent = frame
            local changed = 0
            path.ControlPointChanged:Connect(function() changed += 1 end)
            assert(path:GetMaxControlPoints() == 100 and path:GetLength() == 0)
            local r = path:GetBoundingRect()
            assert(r.Min.X < -1e38 and r.Max.Y > 1e38, "no points give the widest Rect")
            ok, err = pcall(path.GetPositionOnCurve, path, 0.5)
            assert(not ok and err:find("zero segments"), err)
            -- Values measured in Studio: a cubic segment, in scale of the parent's size.
            path:SetControlPoints({ P(off(0, 0), off(0, 0), off(50, 0)), P(off(100, 100), off(0, -50), off(0, 0)) })
            assert(changed == 1)
            assert(near(path:GetPositionOnCurve(0.25), UDim2.fromScale(0.091796875, 0.04296875)))
            assert(near(path:GetTangentOnCurve(0), Vector2.new(150, 0)) and near(path:GetTangentOnCurve(0.25), Vector2.new(140.625, 65.625)))
            assert(near(path:GetPositionOnCurveArcLength(0.25), UDim2.fromScale(0.0934021398, 0.0444805734)))
            assert(near(path:GetTangentOnCurveArcLength(0.25), Vector2.new(140.278992, 66.6504974), 0.02))
            assert(near(path:GetLength(), 154.8865509, 1e-3), path:GetLength())
            assert(path:GetBoundingRect() == Rect.new(-1, -1, 101, 101))
            assert(path:GetPositionOnCurve(2) == path:GetPositionOnCurve(1) and path:GetPositionOnCurve(-1) == UDim2.new())
            -- Editing by index; out of range raises Studio's errors.
            ok, err = pcall(path.GetControlPoint, path, 5)
            assert(not ok and err:find("Path2D:GetControlPoint%(%) at index 5 access out of bounds"), err)
            ok, err = pcall(path.InsertControlPoint, path, 9, P(off(1, 1)))
            assert(not ok and err:find("at index 9 access out of bounds") and #path:GetControlPoints() == 2, err)
            path:InsertControlPoint(3, P(off(200, 0)))
            path:InsertControlPoint(1, P(off(-10, 0)))
            path:UpdateControlPoint(1, P(off(-20, 0)))
            assert(path:GetControlPoint(1).Position == off(-20, 0) and changed == 4)
            assert(near(path:GetLength(), 316.3079224, 0.01), path:GetLength())
            path.Closed = true
            assert(near(path:GetLength(), 536.3079224, 0.01) and near(path:GetPositionOnCurve(1), UDim2.fromScale(-0.05, 0)) and changed == 4)
            path.Thickness = 10
            assert(path:GetBoundingRect() == Rect.new(-25.5, -5.5, 205.5, 105.5))
            path.Thickness = 500
            assert(path.Thickness == 100)
            path:RemoveControlPoint(1)
            assert(#path:GetControlPoints() == 3 and changed == 5)
            -- One tangent makes a quadratic segment and none a straight one, as in Studio.
            path.Closed = false
            path:SetControlPoints({ P(off(0, 0), UDim2.new(), off(0, 50)), P(off(100, 0)) })
            assert(near(path:GetPositionOnCurve(0.25), UDim2.fromScale(0.015625, 0.09375)) and near(path:GetTangentOnCurve(0), Vector2.new(0, 100)))
            assert(near(path:GetLength(), 120.2156372, 1e-3))
            path:SetControlPoints({ P(off(0, 0)), P(off(100, 0)), P(off(100, 100)) })
            assert(near(path:GetPositionOnCurve(0.75), UDim2.fromScale(0.25, 0.25)) and near(path:GetTangentOnCurve(0.75), Vector2.new(0, 100)) and near(path:GetLength(), 200))
            -- The limit, and clones keeping their points.
            local many = {}
            for i = 1, 120 do many[i] = P(off(i, 0)) end
            ok, err = pcall(path.SetControlPoints, path, many)
            assert(not ok and err:find("only supports 100 control points") and #path:GetControlPoints() == 100, err)
            assert(#path:Clone():GetControlPoints() == 100)
            return true
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn click_detectors_fire_from_mouse_and_touch_input() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local V = Vector3.new
        local MB1, MB2 = Enum.UserInputType.MouseButton1, Enum.UserInputType.MouseButton2
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, V(200, 1, 200), V(0, -0.5, 0), workspace
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        task.wait(0.5)
        headless.client(p, [[
            local cam = workspace.CurrentCamera
            cam.CameraType = Enum.CameraType.Scriptable
            cam.CFrame = CFrame.lookAt(Vector3.new(10, 20, 0.01), Vector3.new(10, 0, 0))
        ]])
        local function screen(at)
            return headless.client(p, [[
                local s = workspace.CurrentCamera:WorldToScreenPoint(...)
                return Vector2.new(s.X, s.Y)
            ]], at)
        end
        local function button(name, x, parent)
            local part = Instance.new("Part")
            part.Name, part.Anchored, part.Size, part.Position = name, true, V(2, 2, 2), V(x, 1, 0)
            part.Parent = parent or workspace
            return part
        end
        local log = {}
        local function watch(d, tag)
            for _, name in { "MouseClick", "RightMouseClick", "MouseHoverEnter", "MouseHoverLeave" } do
                d[name]:Connect(function(who)
                    assert(who == p)
                    table.insert(log, tag .. " " .. name)
                end)
            end
        end
        local function take()
            local out = table.concat(log, ",")
            table.clear(log)
            return out
        end
        local box = button("Box", 10)
        local detector = Instance.new("ClickDetector")
        detector.Parent = box
        watch(detector, "box")
        task.wait()
        headless.client(p, [[
            _G.log = {}
            for _, name in { "MouseClick", "RightMouseClick", "MouseHoverEnter", "MouseHoverLeave" } do
                workspace.Box.ClickDetector[name]:Connect(function(who)
                    table.insert(_G.log, (who == game.Players.LocalPlayer and "me " or "other ") .. name)
                end)
            end
        ]])
        local function click(at, kind)
            headless.moveMouse(p, screen(at))
            headless.key(p, kind or MB1, true)
            headless.key(p, kind or MB1, false)
            task.wait()
        end

        -- Hovering, clicking and right-clicking fire on the server and the client.
        headless.moveMouse(p, screen(V(10, 2, 0)))
        task.wait()
        assert(take() == "box MouseHoverEnter")
        click(V(10, 2, 0))
        click(V(10, 2, 0), MB2)
        assert(take() == "box MouseClick,box RightMouseClick")
        headless.moveMouse(p, screen(V(14, 0, 0)))
        task.wait()
        assert(take() == "box MouseHoverLeave")
        assert(headless.client(p, "return table.concat(_G.log, ',')") == "me MouseHoverEnter,me MouseClick,me RightMouseClick,me MouseHoverLeave")
        -- A release off the detector is no click, nor is a click out of range.
        headless.moveMouse(p, screen(V(10, 2, 0)))
        headless.key(p, MB1, true)
        headless.moveMouse(p, screen(V(14, 0, 0)))
        headless.key(p, MB1, false)
        task.wait()
        assert(take() == "box MouseHoverEnter,box MouseHoverLeave")
        detector.MaxActivationDistance = 5
        task.wait()
        click(V(10, 2, 0))
        assert(take() == "")
        detector.MaxActivationDistance = 32
        task.wait()

        -- The deepest detector wins: a part's own, else its model's.
        local model = Instance.new("Model")
        model.Parent = workspace
        local outer = Instance.new("ClickDetector")
        outer.Parent = model
        watch(outer, "model")
        local inner = button("Inner", 6, model)
        local own = Instance.new("ClickDetector")
        own.Parent = inner
        watch(own, "inner")
        button("Plain", 14, model)
        task.wait()
        click(V(6, 2, 0))
        click(V(14, 2, 0))
        assert(take() == "inner MouseHoverEnter,inner MouseClick,inner MouseHoverLeave,model MouseHoverEnter,model MouseClick", take())

        -- Disabled DragDetectors take no clicks; enabled ones do.
        local drag = Instance.new("DragDetector")
        drag.Enabled = false
        drag.Parent = button("Drag", 12)
        watch(drag, "drag")
        task.wait()
        click(V(12, 2, 0))
        assert(not take():find("drag"))
        drag.Enabled = true
        task.wait()
        click(V(12, 2, 0))
        assert(take():find("drag MouseClick"))
        -- A GUI button over the part sinks the click.
        headless.create("PlayerGui").Parent = p
        task.wait()
        headless.client(p, [[
            local gui = Instance.new("ScreenGui")
            gui.Name = "Cover"
            gui.Parent = game.Players.LocalPlayer.PlayerGui
            local b = Instance.new("TextButton")
            b.Size, b.Parent = UDim2.fromScale(1, 1), gui
        ]])
        task.wait()
        click(V(10, 2, 0))
        assert(not take():find("MouseClick"))
        headless.client(p, "game.Players.LocalPlayer.PlayerGui.Cover:Destroy()")

        -- A tap on a touch client clicks.
        headless.moveMouse(p, screen(V(30, 0, 0)))
        task.wait()
        take()
        headless.clientGame(p):GetService("UserInputService").TouchEnabled = true
        headless.tap(p, screen(V(10, 2, 0)))
        task.wait()
        assert(take() == "box MouseClick")
        -- A detector the client made fires only there.
        headless.client(p, [[
            local d = Instance.new("ClickDetector")
            d.Parent = workspace.Box
            _G.mine = 0
            d.MouseClick:Connect(function() _G.mine += 1 end)
            workspace.Box.ClickDetector:Destroy()
        ]])
        headless.tap(p, screen(V(10, 2, 0)))
        task.wait()
        assert(take() == "" and headless.client(p, "return _G.mine") == 1)
    "#,
        ],
        0,
    );
}
// Sizes, places, event order and drags as Studio gave them on 2026-12-22.
#[test]
fn handles_fire_mouse_events_and_drags_from_the_pointer() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local V = Vector3.new
        local MB1 = Enum.UserInputType.MouseButton1
        local p = game.Players:GetPlayers()[1]
        local gui = headless.create("PlayerGui")
        gui.Parent = p
        local t = Instance.new("Part")
        t.Name, t.Anchored, t.Size, t.Position, t.Parent = "Target", true, V(4, 2, 6), V(0, 100, 0), workspace
        task.wait()
        headless.client(p, [[
            local V = Vector3.new
            local cam = workspace.CurrentCamera
            cam.CameraType, cam.FieldOfView = Enum.CameraType.Scriptable, 70
            cam.CFrame = CFrame.lookAt(V(0, 100, 30), V(0, 100, 0))
            _G.log = {}
            for _, class in { "Handles", "ArcHandles" } do
                local h = Instance.new(class)
                for _, event in { "MouseEnter", "MouseLeave", "MouseButton1Down", "MouseButton1Up", "MouseDrag" } do
                    h[event]:Connect(function(which, a, b)
                        if event == "MouseDrag" then
                            _G.drag = { a, b }
                        end
                        table.insert(_G.log, `{string.gsub(string.gsub(event, "Button1", ""), "Mouse", "")} {which.Name}`)
                    end)
                end
                h.Parent = game.Players.LocalPlayer.PlayerGui
                _G[class] = h
            end
            _G.Handles.Adornee = workspace.Target
        ]])
        -- Moves the mouse onto a world point and returns the events it fired.
        local function screen(at)
            return headless.client(p, [[
                local s = workspace.CurrentCamera:WorldToScreenPoint(...)
                return Vector2.new(s.X, s.Y)
            ]], at)
        end
        local function take()
            return (headless.client(p, [[
                local out = table.concat(_G.log, ",")
                table.clear(_G.log)
                return out
            ]]))
        end
        local function at(point)
            headless.moveMouse(p, screen(point))
            task.wait()
            return take()
        end
        local function button(down)
            headless.key(p, MB1, down)
            task.wait()
            return take()
        end
        local function drag(i, want)
            local got = headless.client(p, "return _G.drag[...]", i)
            assert(math.abs(got - want) < 2e-3, `{got}, not {want}`)
        end
        local function eq(got, want)
            assert(got == want, `{got}, not {want}`)
        end
        -- Resize handles are half-stud balls 2 studs off the faces.
        eq(at(V(0, 106, 0)), "")
        eq(at(V(4, 100, 0)), "Enter Right")
        eq(at(V(4.45, 100, 0)), "Enter Right")
        eq(at(V(4.6, 100, 0)), "Leave Right")
        eq(at(V(0, 103, 0)), "Enter Top")
        eq(at(V(-4, 100, 0)), "Leave Top,Enter Left")
        eq(at(V(0, 100, 0)), "Leave Left,Enter Back")
        -- A drag runs along the axis at the depth of the point grabbed on the ball.
        eq(at(V(4, 100, 0)), "Leave Back,Enter Right")
        eq(button(true), "Down Right")
        eq(at(V(5, 100, 0)), "Drag Right,Leave Right")
        drag(1, 0.983)
        eq(at(V(7, 98, 0)), "Drag Right")
        -- The script moving the part does not feed back into the drag.
        t.Position += V(1, 0, 0)
        task.wait(0.1)
        eq(at(V(5, 100, 0)), "Drag Right,Enter Right")
        drag(1, 0.983)
        eq(at(V(20, 100, 0)), "Drag Right,Leave Right")
        eq(button(false), "Up Right")
        eq(at(V(19, 100, 0)), "")
        t.Position -= V(1, 0, 0)
        task.wait(0.1)
        -- Far balls grow with the distance.
        headless.client(p, "workspace.CurrentCamera.CFrame += Vector3.new(0, 0, 60)")
        eq(at(V(5.45, 100, 0)), "Enter Right")
        eq(at(V(5.7, 100, 0)), "Leave Right")
        headless.client(p, "workspace.CurrentCamera.CFrame -= Vector3.new(0, 0, 60)")
        -- Movement handles are arrows; parts do not hide them, and Faces picks them.
        headless.client(p, "_G.Handles.Style = Enum.HandlesStyle.Movement")
        eq(at(V(8.5, 100, 0)), "Enter Right")
        eq(at(V(8.8, 100, 0)), "Leave Right")
        eq(at(V(4, 100.6, 0)), "Enter Right")
        eq(at(V(4, 100.75, 0)), "Leave Right")
        headless.client(p, "_G.Handles.Faces = Faces.new(Enum.NormalId.Front)")
        eq(at(V(4, 100, 0)), "")
        eq(at(V(0, 100, 0)), "Enter Front")
        headless.client(p, "_G.Handles.Visible = false")
        eq(at(V(0, 100.1, 0)), "Leave Front")
        -- Arc handles: two balls an axis past the part's half diagonal. The ring between
        -- them takes no input, and entering counts once.
        headless.client(p, "_G.ArcHandles.Adornee = workspace.Target")
        local R = V(4, 2, 6).Magnitude / 2 + 2
        eq(at(V(0, 100 + R, 0)), "Enter Z")
        eq(at(V(0.1, 100 + R, 0)), "")
        eq(at(V(R * math.sqrt(0.5), 100 + R * math.sqrt(0.5), 0)), "Leave Z")
        eq(at(V(-R, 100, 0)), "Enter Y")
        eq(at(V(0, 100, 0)), "Leave Y,Enter X")
        eq(at(V(0, 100 + R, 0)), "Leave X,Enter Z")
        eq(button(true), "Down Z")
        eq(at(V(8, 100, 0)), "Drag Z,Leave Z")
        drag(1, -math.pi / 2)
        drag(2, 8 - R)
        eq(at(V(-3, 104, 0)), "Drag Z")
        drag(1, math.atan2(3, 4))
        drag(2, 5 - R)
        eq(button(false), "Up Z")
        -- Out of the PlayerGui, nothing fires.
        headless.client(p, "_G.ArcHandles.Parent = workspace")
        eq(at(V(0, 100 + R, 0)), "")
        "#,
        ],
        0,
    );
}
#[test]
fn handle_adornments_fire_mouse_events_from_the_pointer() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local V = Vector3.new
        local MB1 = Enum.UserInputType.MouseButton1
        local p = game.Players:GetPlayers()[1]
        local gui = headless.create("PlayerGui")
        gui.Parent = p
        local function part(name, at, size)
            local x = Instance.new("Part")
            x.Name, x.Anchored, x.Size, x.Position, x.Parent = name, true, size or V(2, 2, 2), at, workspace
            return x
        end
        part("Box", V(10, 1, 0))
        part("Wall", V(20, 1, 0), V(3, 3, 3))
        task.wait()
        headless.client(p, [[
            local V = Vector3.new
            local cam = workspace.CurrentCamera
            cam.CameraType = Enum.CameraType.Scriptable
            cam.CFrame = CFrame.lookAt(V(20, 20, 0.01), V(20, 0, 0))
            local gui = game.Players.LocalPlayer.PlayerGui
            _G.log = {}
            local function make(class, name, props)
                local a = Instance.new(class)
                a.Name = name
                for k, v in props do
                    a[k] = v
                end
                for _, event in { "MouseEnter", "MouseLeave", "MouseButton1Down", "MouseButton1Up" } do
                    a[event]:Connect(function(...)
                        assert(select("\35", ...) == 0)
                        table.insert(_G.log, name .. " " .. event)
                    end)
                end
                a.Parent = props.Parent or gui
                return a
            end
            local terrain = workspace.Terrain
            make("BoxHandleAdornment", "box", { Adornee = workspace.Box, Size = V(2, 2, 2), AlwaysOnTop = true })
            make("BoxHandleAdornment", "side", { Adornee = workspace.Box, Size = V(0.5, 0.5, 0.5), SizeRelativeOffset = V(2, 0, 0), AlwaysOnTop = true })
            make("SphereHandleAdornment", "hidden", { Adornee = workspace.Wall, Radius = 1 })
            make("CylinderHandleAdornment", "pipe", { Adornee = terrain, CFrame = CFrame.new(30, 1, 0), Height = 4, Radius = 0.5 })
            make("ConeHandleAdornment", "cone", { Adornee = terrain, CFrame = CFrame.new(10, 1, 10), Height = 4, Radius = 1 })
            make("LineHandleAdornment", "line", { Adornee = terrain, CFrame = CFrame.new(30, 1, 10), Length = 4, Thickness = 4 })
            make("SphereHandleAdornment", "low", { Adornee = terrain, CFrame = CFrame.new(20, 1, 10), Radius = 1, AlwaysOnTop = true, ZIndex = 1 })
            make("SphereHandleAdornment", "high", { Adornee = terrain, CFrame = CFrame.new(20, 0, 10), Radius = 1, AlwaysOnTop = true, ZIndex = 5 })
            make("SphereHandleAdornment", "loose", { Adornee = terrain, CFrame = CFrame.new(10, 1, -10), Radius = 1, Parent = workspace })
        ]])
        local function screen(at)
            return headless.client(p, [[
                local s = workspace.CurrentCamera:WorldToScreenPoint(...)
                return Vector2.new(s.X, s.Y)
            ]], at)
        end
        local function take()
            return headless.client(p, [[
                local out = table.concat(_G.log, ",")
                table.clear(_G.log)
                return out
            ]])
        end
        local function at(point)
            headless.moveMouse(p, screen(point))
            task.wait()
            return take()
        end
        -- Moving onto, pressing, releasing and leaving a box.
        assert(at(V(10, 2, 0)) == "box MouseEnter")
        headless.key(p, MB1, true)
        headless.key(p, MB1, false)
        task.wait()
        assert(take() == "box MouseButton1Down,box MouseButton1Up")
        -- SizeRelativeOffset moves an adornment by half the adornee's size per unit.
        assert(at(V(12, 1.25, 0)) == "box MouseLeave,side MouseEnter")
        assert(at(V(25, 0, 0)) == "side MouseLeave")
        -- Parts hide adornments that are not on top.
        assert(at(V(20, 2, 0)) == "")
        headless.client(p, "game.Players.LocalPlayer.PlayerGui.hidden.Shading = Enum.AdornShading.XRay")
        assert(at(V(20, 2.01, 0.01)) == "hidden MouseEnter")
        -- A cylinder runs along Z, a cone from its base toward its look direction.
        assert(at(V(30, 1, 1.8)) == "hidden MouseLeave,pipe MouseEnter")
        assert(at(V(30, 1, 2.3)) == "pipe MouseLeave")
        assert(at(V(10, 1, 6.5)) == "cone MouseEnter")
        assert(at(V(10.8, 1, 7)) == "cone MouseLeave")
        assert(at(V(10.8, 1, 9.5)) == "cone MouseEnter")
        assert(at(V(10, 1, 11)) == "cone MouseLeave")
        -- A line is as thick as its Thickness in pixels.
        assert(at(V(30, 1, 8)) == "line MouseEnter")
        assert(at(V(30.5, 1, 8)) == "line MouseLeave")
        -- A higher ZIndex wins among adornments on top; one outside a PlayerGui never fires.
        assert(at(V(20, 1, 10)) == "high MouseEnter")
        assert(at(V(10, 1, -10)) == "high MouseLeave")
        headless.key(p, MB1, true)
        headless.key(p, MB1, false)
        task.wait()
        assert(take() == "")
        -- A hidden adornment does nothing.
        headless.client(p, "game.Players.LocalPlayer.PlayerGui.box.Visible = false")
        assert(at(V(10, 2, 0)) == "")
        -- A pyramid's tip is Height along its look direction and its base Size tall along
        -- Y, with a level edge at the bottom. This one is low, so a slanted ray meets
        -- its outline.
        headless.client(p, [[
            local a = Instance.new("PyramidHandleAdornment")
            a.Adornee, a.CFrame = workspace.Terrain, CFrame.new(30, 1, -10) * CFrame.Angles(math.pi / 2, 0, 0)
            a.Height, a.Size, a.Sides, a.AlwaysOnTop = 0.2, 2, 4, true
            for _, event in { "MouseEnter", "MouseLeave" } do
                a[event]:Connect(function() table.insert(_G.log, event) end)
            end
            a.Parent = game.Players.LocalPlayer.PlayerGui
            _G.pyramid = a
        ]])
        -- Points on the base, by local X and Y.
        local function base(x, y)
            return at((CFrame.new(30, 1, -10) * CFrame.Angles(math.pi / 2, 0, 0)):PointToWorldSpace(V(x, y, 0)))
        end
        assert(base(0.95, 0.95) == "MouseEnter" and base(-0.95, -0.95) == "")
        assert(base(1.05, 0) == "MouseLeave" and base(0, -1.05) == "")
        -- Three sides: a corner at the top, 4/3 from the center, and an edge at -2/3.
        headless.client(p, "_G.pyramid.Sides = 3")
        assert(base(0, 1.28) == "MouseEnter" and base(0, 1.4) == "MouseLeave")
        assert(base(0, -0.6) == "MouseEnter" and base(0, -0.72) == "MouseLeave" and base(1, 1) == "")
        -- Its tip narrows to a point along the look direction.
        headless.client(p, "_G.pyramid.Height = 4 _G.pyramid.CFrame = CFrame.new(30, 1, -10)")
        assert(at(V(30, 1, -13.8)) == "MouseEnter" and at(V(30, 1, -14.2)) == "MouseLeave")
        assert(at(V(30, 1, -9)) == "")
    "#,
        ],
        0,
    );
}
#[test]
fn ui_drag_detectors_move_gui_objects() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        -- Tests outside Play give players no PlayerGui.
        headless.create("PlayerGui").Parent = p
        task.wait()
        local MB1 = Enum.UserInputType.MouseButton1
        local function client(code, ...) return headless.client(p, code, ...) end
        local function drag(from, to)
            headless.moveMouse(p, from)
            headless.key(p, MB1, true)
            headless.moveMouse(p, to)
            headless.key(p, MB1, false)
        end
        client([[
            local gui = Instance.new("ScreenGui")
            gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            local panel = Instance.new("Frame")
            panel.Name, panel.Size, panel.Position, panel.Parent = "Panel", UDim2.fromOffset(400, 200), UDim2.fromOffset(0, 0), gui
            local knob = Instance.new("Frame")
            knob.Name, knob.Size, knob.Position, knob.Parent = "Knob", UDim2.fromOffset(100, 100), UDim2.fromOffset(100, 50), panel
            local d = Instance.new("UIDragDetector")
            d.Parent = knob
            _G.knob, _G.d, _G.panel, _G.log = knob, d, panel, {}
            d.DragStart:Connect(function(at) table.insert(_G.log, "start " .. tostring(at)) end)
            d.DragContinue:Connect(function(at) table.insert(_G.log, "continue " .. tostring(at)) end)
            d.DragEnd:Connect(function(at) table.insert(_G.log, "end " .. tostring(at)) end)
            -- Defaults, clamps and the reference element follow Studio.
            assert(d.DragStyle == Enum.UIDragDetectorDragStyle.TranslatePlane and d.ResponseStyle == Enum.UIDragDetectorResponseStyle.Offset)
            assert(d.DragAxis == Vector2.new(1, 0) and d.SelectionModeDragSpeed == UDim2.fromOffset(300, 300))
            d.SelectionModeRotateSpeed, d.DragAxis = -5, Vector2.new(3, 4)
            assert(d.SelectionModeRotateSpeed == 0 and (d.DragAxis - Vector2.new(0.6, 0.8)).Magnitude < 1e-6)
            d.DragAxis = Vector2.new(1, 0)
            assert(d:GetReferencePosition() == panel.Position and d:GetReferenceRotation() == 0)
            local ok, err = pcall(function() d:AddConstraintFunction(1, 2) end)
            assert(not ok and err:find("Unable to cast double to Function"), err)
            -- Writing DragUDim2 or DragRotation outside a drag moves by the value.
            d.DragUDim2 = UDim2.fromOffset(10, 0)
            d.DragRotation = 30
            assert(knob.Position == UDim2.fromOffset(110, 50) and knob.Rotation == 30)
            knob.Position, knob.Rotation = UDim2.fromOffset(100, 50), 0
        ]])
        local function state()
            return client("return _G.knob.Position, _G.knob.Rotation, _G.d.DragUDim2, _G.d.DragRotation")
        end

        -- A plane drag moves the object by the input's travel, firing the events.
        drag(Vector2.new(150, 100), Vector2.new(180, 120))
        local pos, _, du = state()
        assert(pos == UDim2.fromOffset(130, 70) and du == UDim2.fromOffset(30, 20), tostring(pos))
        assert(client("return table.concat(_G.log, ';')") == "start 150, 100;continue 180, 120;end 180, 120", client("return table.concat(_G.log, ';')"))

        -- Scale moves by fractions of the parent; TranslateLine keeps to DragAxis.
        client([[ _G.knob.Position = UDim2.fromOffset(100, 50) _G.d.ResponseStyle = Enum.UIDragDetectorResponseStyle.Scale ]])
        drag(Vector2.new(150, 100), Vector2.new(190, 120))
        pos, _, du = state()
        assert(pos == UDim2.new(0.1, 100, 0.1, 50) and du == UDim2.fromScale(0.1, 0.1), tostring(pos))
        client([[ _G.knob.Position = UDim2.fromOffset(100, 50) _G.d.ResponseStyle = Enum.UIDragDetectorResponseStyle.Offset
            _G.d.DragStyle = Enum.UIDragDetectorDragStyle.TranslateLine ]])
        drag(Vector2.new(150, 100), Vector2.new(190, 130))
        pos = state()
        assert(pos == UDim2.fromOffset(140, 50), tostring(pos))

        -- Rotate turns about the object's center, clockwise positive, within the limits.
        client([[ _G.knob.Position = UDim2.fromOffset(100, 50) _G.d.DragStyle = Enum.UIDragDetectorDragStyle.Rotate ]])
        drag(Vector2.new(190, 100), Vector2.new(150, 140))
        local _, rot, _, dr = state()
        assert(math.abs(rot - 90) < 1e-3 and math.abs(dr - 90) < 1e-3, rot)
        client([[ _G.knob.Rotation = 0 _G.d.MinDragAngle, _G.d.MaxDragAngle = 0, 45 ]])
        drag(Vector2.new(190, 100), Vector2.new(150, 140))
        _, rot = state()
        assert(math.abs(rot - 45) < 1e-3, rot)

        -- Translation limits, constraint functions and BoundingUI.
        client([[ local d = _G.d
            _G.knob.Rotation = 0
            d.DragStyle = Enum.UIDragDetectorDragStyle.TranslatePlane
            d.MaxDragTranslation = UDim2.fromOffset(50, 0)
            _G.snap = d:AddConstraintFunction(1, function(position, rotation)
                return UDim2.fromOffset(math.round(position.X.Offset / 25) * 25, position.Y.Offset), rotation
            end) ]])
        drag(Vector2.new(150, 100), Vector2.new(240, 130))
        pos = state()
        assert(pos == UDim2.fromOffset(150, 80), tostring(pos))
        client([[ _G.snap:Disconnect() _G.knob.Position = UDim2.fromOffset(100, 50)
            _G.d.MaxDragTranslation = UDim2.new()
            _G.d.BoundingUI = _G.panel ]])
        drag(Vector2.new(150, 100), Vector2.new(500, 400))
        pos = state()
        assert(pos == UDim2.fromOffset(300, 100), tostring(pos))

        -- A scripted style places the object; custom styles move only DragUDim2.
        client([[ local d = _G.d
            d.BoundingUI = nil
            _G.knob.Position = UDim2.fromOffset(100, 50)
            d.DragStyle = Enum.UIDragDetectorDragStyle.Scriptable
            d:SetDragStyleFunction(function(at) return UDim2.fromOffset(at.X, 0), 0 end) ]])
        drag(Vector2.new(150, 100), Vector2.new(170, 120))
        pos = state()
        assert(pos == UDim2.fromOffset(170, 0), tostring(pos))
        client([[ _G.knob.Position = UDim2.fromOffset(100, 50)
            _G.d.DragStyle = Enum.UIDragDetectorDragStyle.TranslatePlane
            _G.d.ResponseStyle = Enum.UIDragDetectorResponseStyle.CustomOffset ]])
        drag(Vector2.new(150, 100), Vector2.new(160, 100))
        pos, _, du = state()
        assert(pos == UDim2.fromOffset(100, 50) and du == UDim2.fromOffset(10, 0), tostring(du))

        -- An Active object above the knob takes the input; a disabled detector ignores it.
        client([[ _G.d.ResponseStyle = Enum.UIDragDetectorResponseStyle.Offset
            local cover = Instance.new("Frame")
            cover.Active, cover.Size, cover.ZIndex, cover.Parent = true, UDim2.fromOffset(400, 200), 5, _G.panel.Parent
            _G.cover = cover ]])
        drag(Vector2.new(150, 100), Vector2.new(170, 100))
        pos = state()
        assert(pos == UDim2.fromOffset(100, 50), tostring(pos))
        client([[ _G.cover:Destroy() _G.d.Enabled = false ]])
        drag(Vector2.new(150, 100), Vector2.new(170, 100))
        pos = state()
        assert(pos == UDim2.fromOffset(100, 50), tostring(pos))
    "#,
        ],
        0,
    );
}

#[test]
fn player_mouse_reads_the_camera_ray_and_fires_its_events() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Name = true, Vector3.new(400, 1, 400), Vector3.new(0, -0.5, 0), "Floor"
        floor.Parent = workspace
        local p = game.Players:GetPlayers()[1]
        local function client(code) return headless.client(p, code) end
        client([[
            local m = game.Players.LocalPlayer:GetMouse()
            assert(game.Players.LocalPlayer:GetMouse() == m)
            _G.counts = {}
            for _, e in { "Button1Down", "Button1Up", "Button2Down", "Button2Up", "Move", "WheelForward", "WheelBackward", "Idle" } do
                _G.counts[e] = 0
                m[e]:Connect(function() _G.counts[e] += 1 end)
            end
        ]])
        headless.moveMouse(p, Vector2.new(640, 300))
        task.wait(0.1)
        assert(client([[
            local m = game.Players.LocalPlayer:GetMouse()
            local camera = workspace.CurrentCamera
            local inset = game:GetService("GuiService"):GetGuiInset()
            -- X and Y sit under the top bar, as do ViewSizeX and ViewSizeY.
            assert(m.X == 640 and m.Y == 300, m.X .. " " .. m.Y)
            assert(m.ViewSizeX == camera.ViewportSize.X and m.ViewSizeY == camera.ViewportSize.Y - inset.Y)
            -- The camera's ray through the mouse meets the floor.
            local ray = camera:ScreenPointToRay(640, 300)
            assert(m.UnitRay.Origin == ray.Origin and (m.UnitRay.Direction - ray.Direction).Magnitude < 1e-6)
            assert(m.Origin.Position == ray.Origin and (m.Origin.LookVector - ray.Direction).Magnitude < 1e-5)
            local hit = workspace:Raycast(ray.Origin, ray.Direction * 1000)
            assert(m.Target == workspace.Floor and m.TargetSurface == Enum.NormalId.Top)
            assert((m.Hit.Position - hit.Position).Magnitude < 1e-4 and (m.Hit.LookVector - ray.Direction).Magnitude < 1e-5)
            -- TargetFilter and its descendants are ignored; past 1000 studs is the sky.
            m.TargetFilter = workspace
            assert(m.Target == nil and m.TargetSurface == Enum.NormalId.Right)
            assert((m.Hit.Position - (ray.Origin + ray.Direction * 1000)).Magnitude < 1e-3)
            m.TargetFilter = nil
            m.Icon = "rbxassetid://5"
            assert(m.Icon == "rbxassetid://5" and not pcall(function() m.X = 1 end))
            return true
        ]]))
        -- Buttons, the wheel and movement fire their events; Idle fires on other frames.
        headless.key(p, Enum.UserInputType.MouseButton1, true)
        headless.key(p, Enum.UserInputType.MouseButton1, false)
        headless.key(p, Enum.UserInputType.MouseButton2, true)
        headless.key(p, Enum.UserInputType.MouseButton2, false)
        headless.key(p, Enum.UserInputType.MouseButton3, true)
        headless.wheel(p, 1)
        headless.wheel(p, -2)
        headless.moveMouse(p, Vector2.new(10, 10))
        task.wait(0.5)
        assert(client([[
            local c = _G.counts
            assert(c.Button1Down == 1 and c.Button1Up == 1 and c.Button2Down == 1 and c.Button2Up == 1)
            assert(c.WheelForward == 1 and c.WheelBackward == 1 and c.Move == 2, c.Move)
            assert(c.Idle > 30 and c.Idle <= 36, c.Idle)
            return game.Players.LocalPlayer:GetMouse().X == 10
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn gui_insets_place_screen_guis_below_the_top_bar() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local gs = game:GetService("GuiService")
        local A = Enum.ScreenInsets
        local top, bottom = gs:GetGuiInset()
        assert(top == Vector2.new(0, 58) and bottom == Vector2.zero, tostring(top))
        assert(gs:GetInsetArea(A.CoreUISafeInsets) == Rect.new(0, 0, 1280, 662))
        assert(gs:GetInsetArea(A.None) == Rect.new(0, -58, 1280, 662))
        assert(gs:GetInsetArea(A.DeviceSafeInsets) == Rect.new(0, -58, 1280, 662))
        assert(gs:GetInsetArea("TopbarSafeInsets") == Rect.new(164, -58, 1280, 0))
        assert(gs.TopbarInset == Rect.new(164, 0, 1280, 58))
        assert(not pcall(gs.GetInsetArea, gs) and not pcall(gs.GetInsetArea, gs, Enum.KeyCode.A))
        -- Roblox's example phone: cutouts at the sides and bottom.
        headless.viewport = Vector2.new(851, 392)
        headless.guiInsets = { Device = Rect.new(59, 0, 59, 21) }
        assert(gs:GetInsetArea(A.None) == Rect.new(-59, -58, 792, 334))
        assert(gs:GetInsetArea(A.DeviceSafeInsets) == Rect.new(0, -58, 733, 313))
        assert(gs:GetInsetArea(A.CoreUISafeInsets) == Rect.new(0, 0, 733, 313))
        assert(gs:GetInsetArea(A.TopbarSafeInsets) == Rect.new(164, -58, 733, 0))
        top, bottom = gs:GetGuiInset()
        assert(top == Vector2.new(59, 58) and bottom == Vector2.new(59, 21))
        headless.viewport, headless.guiInsets = nil, { Topbar = 36, Controls = 100 }
        assert(gs.TopbarInset == Rect.new(100, 0, 1280, 36))
        headless.guiInsets = nil
        local p = game.Players:GetPlayers()[1]
        assert(headless.client(p, [=[
        	local gui = Instance.new("ScreenGui")
        	assert(gui.ScreenInsets == Enum.ScreenInsets.CoreUISafeInsets and not gui.IgnoreGuiInset)
        	local hud = Instance.new("Frame")
        	hud.Name, hud.Size, hud.Parent = "Hud", UDim2.fromScale(1, 0.5), gui
        	gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
        	assert(gui.AbsolutePosition == Vector2.zero and gui.AbsoluteSize == Vector2.new(1280, 662))
        	assert(hud.AbsolutePosition == Vector2.zero and hud.AbsoluteSize == Vector2.new(1280, 331))
        	gui.IgnoreGuiInset = true
        	assert(gui.ScreenInsets == Enum.ScreenInsets.DeviceSafeInsets)
        	assert(hud.AbsolutePosition == Vector2.new(0, -58) and hud.AbsoluteSize == Vector2.new(1280, 360))
        	gui.ScreenInsets = Enum.ScreenInsets.TopbarSafeInsets
        	assert(hud.AbsolutePosition == Vector2.new(164, -58) and hud.AbsoluteSize == Vector2.new(1116, 29))
        	assert(gui.IgnoreGuiInset)
        	gui.IgnoreGuiInset = true
        	assert(gui.ScreenInsets == Enum.ScreenInsets.TopbarSafeInsets)
        	local changed = 0
        	gui:GetPropertyChangedSignal("IgnoreGuiInset"):Connect(function() changed += 1 end)
        	gui.IgnoreGuiInset = false
        	assert(gui.ScreenInsets == Enum.ScreenInsets.CoreUISafeInsets and not gui.IgnoreGuiInset)
        	task.wait()
        	assert(changed == 1)
        	gui.IgnoreGuiInset = 0
        	assert(gui.IgnoreGuiInset == true)
        	gui.ScreenInsets = Enum.ScreenInsets.None
        	local names = {}
        	for _, o in game.Players.LocalPlayer.PlayerGui:GetGuiObjectsAtPosition(5, -50) do
        		table.insert(names, o.Name)
        	end
        	return names[1] == "Hud"
        ]=]))
        -- Input positions count from below the top bar; GetMouseLocation from the screen's corner.
        headless.moveMouse(p, Vector2.new(100, 20))
        assert(headless.client(p, [=[
        	local input = game:GetService("UserInputService")
        	assert(input:GetMouseLocation() == Vector2.new(100, 78))
        	local cam = workspace.CurrentCamera
        	local point = cam.CFrame * Vector3.new(0, 0, -10)
        	local screen, viewport = cam:WorldToScreenPoint(point), cam:WorldToViewportPoint(point)
        	local function near(v, x, y) return math.abs(v.X - x) < 1e-3 and math.abs(v.Y - y) < 1e-3 end
        	assert(near(viewport, 640, 360) and near(screen, 640, 302))
        	local a, b = cam:ScreenPointToRay(640, 302), cam:ViewportPointToRay(640, 360)
        	return (a.Direction - b.Direction).Magnitude < 1e-6
        ]=]))
    "#,
        ],
        0,
    );
}

#[test]
fn ui_sizing_rules_shape_the_estimated_layout() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local V = Vector2.new
        local function near(a, b)
            return (a - b).Magnitude < 1e-3
        end
        local gui = Instance.new("ScreenGui")
        gui.Parent = game:GetService("StarterGui")
        local function frame(parent, size, pos, name)
            local f = Instance.new("Frame")
            f.Size, f.Position = size or UDim2.fromOffset(0, 0), pos or UDim2.fromOffset(0, 0)
            f.Name = name or "Frame"
            f.Parent = parent
            return f
        end
        local function add(class, parent, props)
            local o = Instance.new(class)
            for k, v in props or {} do o[k] = v end
            o.Parent = parent
            return o
        end
        -- UIPadding insets the area children and layouts use.
        local box = frame(gui, UDim2.fromOffset(200, 100))
        add("UIPadding", box, { PaddingLeft = UDim.new(0, 10), PaddingTop = UDim.new(0.1, 0), PaddingRight = UDim.new(0, 20) })
        local fill = frame(box, UDim2.fromScale(1, 1))
        assert(fill.AbsoluteSize == V(170, 90) and fill.AbsolutePosition == V(10, 10), tostring(fill.AbsoluteSize))
        -- UISizeConstraint limits the size, even under a layout.
        local wide = frame(gui, UDim2.fromOffset(1000, 5))
        add("UISizeConstraint", wide, { MinSize = V(0, 20), MaxSize = V(150, math.huge) })
        assert(wide.AbsoluteSize == V(150, 20))
        -- UIAspectRatioConstraint fits within its size or, with ScaleWithParentSize,
        -- keeps the dominant axis within the parent.
        local square = frame(gui, UDim2.fromOffset(200, 200))
        local ratio = add("UIAspectRatioConstraint", square, { AspectRatio = 2 })
        assert(square.AbsoluteSize == V(200, 100))
        local host = frame(gui, UDim2.fromOffset(300, 100), UDim2.fromOffset(0, 300))
        local tall = frame(host, UDim2.fromOffset(40, 80))
        local r2 = add("UIAspectRatioConstraint", tall, { AspectRatio = 2, AspectType = Enum.AspectType.ScaleWithParentSize, DominantAxis = Enum.DominantAxis.Height })
        assert(tall.AbsoluteSize == V(160, 80))
        r2.DominantAxis = Enum.DominantAxis.Width
        assert(tall.AbsoluteSize == V(40, 20))
        r2.DominantAxis = Enum.DominantAxis.Height
        tall.Size = UDim2.fromOffset(40, 200)
        assert(tall.AbsoluteSize == V(200, 100), "fits the parent")
        tall.AnchorPoint, tall.Position = V(0.5, 0.5), UDim2.fromScale(0.5, 0.5)
        assert(tall.AbsolutePosition == V(50, 300))
        ratio:Destroy()
        assert(square.AbsoluteSize == V(200, 200))
        -- UIScale scales an object about its anchor point, with what it holds.
        local scaledFrame = frame(gui, UDim2.fromOffset(200, 100), UDim2.fromOffset(100, 100))
        local scale = add("UIScale", scaledFrame, { Scale = 0.5 })
        local inner = frame(scaledFrame, UDim2.new(1, 0, 0, 40), UDim2.fromOffset(20, 0))
        assert(scaledFrame.AbsoluteSize == V(100, 50) and scaledFrame.AbsolutePosition == V(100, 100))
        assert(inner.AbsoluteSize == V(100, 20) and inner.AbsolutePosition == V(110, 100), tostring(inner.AbsolutePosition))
        scaledFrame.AnchorPoint, scaledFrame.Position = V(0.5, 0.5), UDim2.fromOffset(300, 300)
        assert(scaledFrame.AbsolutePosition == V(250, 275))
        scale.Scale = 2
        assert(scaledFrame.AbsoluteSize == V(400, 200) and inner.AbsoluteSize == V(400, 80))
        local zoomed = Instance.new("ScreenGui")
        add("UIScale", zoomed, { Scale = 2 })
        local half = frame(zoomed, UDim2.new(0.25, 0, 0, 10), UDim2.fromOffset(5, 0))
        zoomed.Parent = game:GetService("StarterGui")
        assert(half.AbsoluteSize == V(640, 20) and half.AbsolutePosition == V(10, 0), tostring(half.AbsoluteSize))
        -- AutomaticSize grows an object to hold its layout's content, or its children,
        -- with its padding, from Size as the least size.
        local auto = frame(gui, UDim2.fromOffset(25, 50), UDim2.fromOffset(0, 500))
        auto.AutomaticSize = Enum.AutomaticSize.XY
        add("UIListLayout", auto, { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder })
        add("UIPadding", auto, { PaddingLeft = UDim.new(0, 5), PaddingTop = UDim.new(0, 5), PaddingRight = UDim.new(0, 5), PaddingBottom = UDim.new(0, 5) })
        for i, size in { V(75, 15), V(100, 30), V(50, 10) } do
            frame(auto, UDim2.fromOffset(size.X, size.Y), nil, "Item" .. i).LayoutOrder = i
        end
        assert(auto.AbsoluteSize == V(110, 75), tostring(auto.AbsoluteSize))
        assert(auto.Item2.AbsolutePosition == V(5, 525), tostring(auto.Item2.AbsolutePosition))
        auto.AutomaticSize = Enum.AutomaticSize.Y
        assert(auto.AbsoluteSize == V(25, 75))
        auto.Size = UDim2.fromOffset(25, 90)
        assert(auto.AbsoluteSize == V(25, 90), "Size is the least size")
        local loose = frame(gui)
        loose.AutomaticSize = Enum.AutomaticSize.XY
        frame(loose, UDim2.fromOffset(30, 40), UDim2.fromOffset(10, 20))
        assert(loose.AbsoluteSize == V(40, 60))
        add("UISizeConstraint", loose, { MaxSize = V(35, 1000) })
        assert(loose.AbsoluteSize == V(35, 60))
        -- Text: AutomaticSize fits the text, and UITextSizeConstraint limits its size.
        headless.create("PlayerGui").Parent = p
        task.wait()
        assert(headless.client(p, [[
            local V = Vector2.new
            local screen = Instance.new("ScreenGui")
            screen.Parent = game.Players.LocalPlayer.PlayerGui
            local function label(props)
                local t = Instance.new("TextLabel")
                t.Text, t.TextSize, t.Size = "Hello there", 20, UDim2.fromOffset(0, 0)
                for k, v in props or {} do t[k] = v end
                t.Parent = screen
                return t
            end
            local function pad(o, n)
                local u = Instance.new("UIPadding")
                u.PaddingLeft, u.PaddingRight, u.PaddingTop, u.PaddingBottom = UDim.new(0, n), UDim.new(0, n), UDim.new(0, n), UDim.new(0, n)
                u.Parent = o
            end
            local function limit(o, props)
                local c = Instance.new("UITextSizeConstraint")
                for k, v in props do c[k] = v end
                c.Parent = o
            end
            local fit = label({ AutomaticSize = Enum.AutomaticSize.XY })
            assert(fit.AbsoluteSize == fit.TextBounds and fit.TextBounds.X > 0, tostring(fit.AbsoluteSize))
            pad(fit, 4)
            assert(fit.AbsoluteSize == fit.TextBounds + V(8, 8))
            local small = label({ Size = UDim2.fromOffset(500, 200) })
            local big = label({ TextSize = 50, Size = UDim2.fromOffset(500, 200) })
            limit(big, { MaxTextSize = 20 })
            assert(big.TextBounds == small.TextBounds)
            local scaledText = label({ TextScaled = true, Size = UDim2.fromOffset(500, 200) })
            local free = scaledText.TextBounds
            limit(scaledText, { MaxTextSize = 20 })
            assert(scaledText.TextBounds == small.TextBounds and free.Y > small.TextBounds.Y)
            local tiny = label({ TextScaled = true, Size = UDim2.fromOffset(5, 5) })
            local unlimited = tiny.TextBounds
            limit(tiny, { MinTextSize = 20 })
            assert(tiny.TextBounds.Y > unlimited.Y and tiny.TextBounds.Y >= small.TextBounds.Y, "the least size when nothing fits")
            return true
        ]]))
        -- Flex fills or spreads a list's free space.
        local row = frame(gui, UDim2.fromOffset(300, 50), UDim2.fromOffset(0, 600))
        local list = add("UIListLayout", row, { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder, HorizontalFlex = Enum.UIFlexAlignment.Fill })
        local cells = {}
        for i = 1, 3 do
            cells[i] = frame(row, UDim2.fromOffset(50, 20), nil, "C" .. i)
            cells[i].LayoutOrder = i
        end
        local function xs()
            local t = {}
            for i, c in cells do t[i] = c.AbsolutePosition.X end
            return t
        end
        assert(cells[2].AbsoluteSize == V(100, 20) and xs()[3] == 200 and list.AbsoluteContentSize == V(300, 20))
        list.HorizontalFlex = Enum.UIFlexAlignment.SpaceBetween
        assert(xs()[2] == 125 and xs()[3] == 250 and cells[2].AbsoluteSize == V(50, 20))
        list.HorizontalFlex = Enum.UIFlexAlignment.SpaceAround
        assert(xs()[1] == 25 and xs()[2] == 125 and xs()[3] == 225)
        list.HorizontalFlex = Enum.UIFlexAlignment.SpaceEvenly
        assert(xs()[1] == 37.5 and xs()[3] == 212.5)
        list.HorizontalFlex = Enum.UIFlexAlignment.None
        local item = add("UIFlexItem", cells[2], { FlexMode = Enum.UIFlexMode.Fill })
        assert(cells[2].AbsoluteSize.X == 200 and xs()[3] == 250)
        item.FlexMode = Enum.UIFlexMode.Custom
        item.GrowRatio = 1
        add("UIFlexItem", cells[3], { FlexMode = Enum.UIFlexMode.Custom, GrowRatio = 2 })
        assert(cells[2].AbsoluteSize.X == 100 and cells[3].AbsoluteSize.X == 150)
        add("UISizeConstraint", cells[3], { MaxSize = V(60, 1000) })
        assert(cells[3].AbsoluteSize.X == 60, "constraints hold flexed items")
        -- Without Wraps, overflow shrinks members by their size.
        row.Size = UDim2.fromOffset(100, 50)
        item:Destroy()
        cells[3].UIFlexItem:Destroy()
        cells[3].UISizeConstraint:Destroy()
        list.HorizontalFlex = Enum.UIFlexAlignment.Fill
        assert(near(cells[1].AbsoluteSize, V(100 / 3, 20)) and near(V(xs()[3], 0), V(200 / 3, 0)))
        -- Cross-axis Fill stretches members across the row; Stretch stretches them across their line.
        list.VerticalFlex = Enum.UIFlexAlignment.Fill
        assert(cells[1].AbsoluteSize.Y == 50)
        list.VerticalFlex, list.HorizontalFlex = Enum.UIFlexAlignment.None, Enum.UIFlexAlignment.None
        row.Size = UDim2.fromOffset(120, 100)
        list.Wraps, list.ItemLineAlignment = true, Enum.ItemLineAlignment.Stretch
        cells[2].Size = UDim2.fromOffset(50, 40)
        cells[3].Size = UDim2.fromOffset(50, 10)
        assert(cells[1].AbsoluteSize == V(50, 40) and cells[3].AbsoluteSize == V(50, 10) and cells[3].AbsolutePosition == V(0, 640))
        list.ItemLineAlignment = Enum.ItemLineAlignment.Start
        add("UIFlexItem", cells[1], { ItemLineAlignment = Enum.ItemLineAlignment.End })
        assert(cells[1].AbsoluteSize == V(50, 20) and cells[1].AbsolutePosition == V(0, 620))
    "#,
        ],
        0,
    );
}
#[test]
fn table_layouts_place_rows_and_cells() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local V = Vector2.new
        local gui = Instance.new("ScreenGui")
        gui.Parent = game:GetService("StarterGui")
        local frame = Instance.new("Frame")
        frame.Size, frame.Position = UDim2.fromOffset(0, 40), UDim2.fromOffset(100, 100)
        frame.Parent = gui
        local t = Instance.new("UITableLayout")
        t.Padding, t.SortOrder = UDim2.fromOffset(5, 5), Enum.SortOrder.LayoutOrder
        t.Parent = frame
        local rows = {}
        for r = 1, 3 do
            local row = Instance.new("Frame")
            row.Name, row.LayoutOrder, row.Parent = "Row" .. r, r, frame
            rows[r] = row
            for j = 1, 3 do
                local cell = Instance.new("TextLabel")
                cell.Name, cell.LayoutOrder, cell.Size, cell.Parent = "C" .. j, j, UDim2.fromOffset(999, 999), row
                if r == 1 then
                    local c = Instance.new("UISizeConstraint")
                    c.MinSize = V(({ 50, 100, 30 })[j], 0)
                    c.Parent = cell
                end
            end
        end
        -- Cells start at the parent's size; header MinSizes set the column widths.
        assert(rows[1].AbsolutePosition == V(100, 100) and rows[1].AbsoluteSize == V(190, 40))
        assert(rows[2].AbsolutePosition == V(100, 145))
        assert(rows[2].C2.AbsolutePosition == V(155, 145) and rows[2].C2.AbsoluteSize == V(100, 40))
        assert(rows[3].C3.AbsolutePosition == V(260, 190) and rows[3].C3.AbsoluteSize == V(30, 40))
        assert(t.AbsoluteContentSize == V(190, 130))
        -- A MaxSize that keeps a cell smaller leaves it at the top left of its place.
        local small = Instance.new("UISizeConstraint")
        small.MaxSize = V(20, 10)
        small.Parent = rows[2].C2
        assert(rows[2].C2.AbsoluteSize == V(20, 10) and rows[2].C2.AbsolutePosition == V(155, 145))
        small:Destroy()
        -- FillEmptySpaceColumns and FillEmptySpaceRows share the parent's size.
        frame.Size = UDim2.fromOffset(300, 120)
        for _, c in rows[1]:GetChildren() do c.UISizeConstraint:Destroy() end
        t.Padding = UDim2.new()
        t.FillEmptySpaceColumns, t.FillEmptySpaceRows = true, true
        assert(rows[2].C3.AbsoluteSize == V(100, 40) and rows[2].C3.AbsolutePosition == V(300, 140))
        t.FillEmptySpaceColumns = false
        assert(rows[1].AbsoluteSize == V(900, 40), "each column as wide as the parent")
        -- ColumnMajor makes the siblings columns.
        t.MajorAxis, t.FillEmptySpaceColumns = Enum.TableMajorAxis.ColumnMajor, true
        t.FillEmptySpaceRows = true
        assert(rows[2].AbsolutePosition == V(200, 100) and rows[2].AbsoluteSize == V(100, 120))
        assert(rows[2].C3.AbsolutePosition == V(200, 180) and rows[2].C3.AbsoluteSize == V(100, 40))
        -- The table aligns in the parent.
        t.MajorAxis = Enum.TableMajorAxis.RowMajor
        rows[3].Visible = false
        t.FillEmptySpaceRows = false
        frame.Size = UDim2.fromOffset(300, 60)
        t.FillEmptySpaceColumns = true
        t.VerticalAlignment = Enum.VerticalAlignment.Bottom
        assert(t.AbsoluteContentSize == V(300, 120) and rows[1].AbsolutePosition == V(100, 40))
    "#,
        ],
        0,
    );
}
#[test]
fn page_layouts_turn_pages_on_the_virtual_clock() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local gui = Instance.new("ScreenGui")
        local frame = Instance.new("Frame")
        frame.Size = UDim2.fromOffset(200, 100)
        frame.Parent = gui
        local l = Instance.new("UIPageLayout")
        assert(l.CurrentPage == nil)
        l:Next()
        l.SortOrder = Enum.SortOrder.LayoutOrder
        l.Padding = UDim.new(0, 10)
        l.Parent = frame
        local pages = {}
        for i = 1, 3 do
            local f = Instance.new("Frame")
            f.Name, f.LayoutOrder, f.Size, f.Parent = "P" .. i, i, UDim2.fromScale(1, 1), frame
            pages[i] = f
        end
        gui.Parent = game:GetService("StarterGui")
        local log = {}
        l.PageEnter:Connect(function(p) table.insert(log, "enter " .. p.Name) end)
        l.PageLeave:Connect(function(p) table.insert(log, "leave " .. p.Name) end)
        l.Stopped:Connect(function(p) table.insert(log, "stopped " .. p.Name) end)
        local changes = 0
        l:GetPropertyChangedSignal("CurrentPage"):Connect(function() changes += 1 end)
        -- Pages sit side by side with Padding between them, the first in view.
        assert(l.CurrentPage == pages[1] and pages[1].AbsolutePosition.X == 0 and pages[2].AbsolutePosition.X == 210)
        assert(l.AbsoluteContentSize == Vector2.new(620, 100))
        assert(not pcall(function() l.CurrentPage = pages[2] end))
        -- Next animates over TweenTime with the easing style; CurrentPage is the target at once.
        l.TweenTime, l.EasingStyle = 0.5, Enum.EasingStyle.Linear
        l:Next()
        assert(l.CurrentPage == pages[2] and changes == 1)
        task.wait(0.25)
        local x = pages[2].AbsolutePosition.X
        assert(x > 50 and x < 160, x)
        assert(table.concat(log, ",") == "enter P2", table.concat(log, ","))
        task.wait(0.35)
        assert(pages[2].AbsolutePosition.X == 0 and pages[1].AbsolutePosition.X == -210)
        assert(table.concat(log, ",") == "enter P2,leave P1,stopped P2", table.concat(log, ","))
        -- At the last page Next does nothing unless Circular; a jump without animation
        -- snaps, with no Stopped.
        table.clear(log)
        l.Animated = false
        l:JumpToIndex(2)
        l:Next()
        assert(l.CurrentPage == pages[3] and table.concat(log, ",") == "leave P2,enter P3")
        l.Circular = true
        l:Next()
        assert(l.CurrentPage == pages[1] and pages[1].AbsolutePosition.X == 0 and pages[3].AbsolutePosition.X == -210)
        l:Previous()
        assert(l.CurrentPage == pages[3])
        l:JumpToIndex(-1)
        assert(l.CurrentPage == pages[3])
        l:JumpTo(pages[2])
        assert(l.CurrentPage == pages[2] and pages[2].AbsolutePosition.X == 0)
        assert(not pcall(l.JumpTo, l, frame) and not pcall(l.JumpTo, l, nil))
        -- Circular animation takes the shorter way round.
        l.Animated = true
        l:JumpTo(pages[3])
        task.wait(0.6)
        l:Next()
        task.wait(0.25)
        x = pages[1].AbsolutePosition.X
        assert(x > 50 and x < 160, x)
    "#,
        ],
        0,
    );
}
#[test]
fn ui_layouts_place_siblings_and_report_content_sizes() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local gui = Instance.new("ScreenGui")
        gui.Parent = game:GetService("StarterGui")
        local frame = Instance.new("Frame")
        frame.Size, frame.Position, frame.Parent = UDim2.fromOffset(300, 200), UDim2.fromOffset(10, 20), gui
        local list = Instance.new("UIListLayout")
        list.Padding, list.SortOrder, list.Parent = UDim.new(0, 5), Enum.SortOrder.LayoutOrder, frame
        for i = 1, 3 do
        	local b = Instance.new("TextButton")
        	b.Name, b.LayoutOrder, b.Size, b.Parent = "B" .. i, -i, UDim2.fromOffset(100 + i * 10, 40), frame
        end
        local hidden = Instance.new("Frame")
        hidden.Visible, hidden.Size, hidden.Parent = false, UDim2.fromOffset(500, 500), frame
        -- Vertical, in LayoutOrder, with Padding; hidden siblings take no space.
        assert(list.AbsoluteContentSize == Vector2.new(130, 130), tostring(list.AbsoluteContentSize))
        assert(frame.B3.AbsolutePosition == Vector2.new(10, 20) and frame.B2.AbsolutePosition == Vector2.new(10, 65))
        assert(frame.B1.AbsolutePosition == Vector2.new(10, 110) and frame.B1.AbsoluteSize == Vector2.new(110, 40))
        list.SortOrder = Enum.SortOrder.Name
        assert(frame.B1.AbsolutePosition == Vector2.new(10, 20))
        list.HorizontalAlignment, list.VerticalAlignment = Enum.HorizontalAlignment.Center, Enum.VerticalAlignment.Bottom
        assert(frame.B1.AbsolutePosition == Vector2.new(105, 90) and frame.B3.AbsolutePosition == Vector2.new(95, 180))
        list.FillDirection, list.HorizontalAlignment = Enum.FillDirection.Horizontal, Enum.HorizontalAlignment.Left
        assert(list.AbsoluteContentSize == Vector2.new(370, 40) and frame.B2.AbsolutePosition == Vector2.new(125, 180))
        -- Wraps starts a line where a member would pass the parent's edge.
        list.Wraps, list.VerticalAlignment = true, Enum.VerticalAlignment.Top
        assert(list.AbsoluteContentSize == Vector2.new(235, 85) and frame.B3.AbsolutePosition == Vector2.new(10, 65))
        list:ApplyLayout()
        -- A grid fills rows of CellSize up to the parent's width or FillDirectionMaxCells.
        local grid = Instance.new("UIGridLayout")
        local cells = Instance.new("Frame")
        cells.Size, cells.Parent = UDim2.fromOffset(330, 400), gui
        grid.Parent = cells
        for i = 1, 7 do
        	local item = Instance.new("ImageLabel")
        	item.Name, item.Parent = string.format("I%d", i), cells
        end
        assert(grid.AbsoluteCellSize == Vector2.new(100, 100) and grid.AbsoluteCellCount == Vector2.new(3, 3))
        assert(grid.AbsoluteContentSize == Vector2.new(310, 310) and cells.I5.AbsolutePosition == Vector2.new(105, 105))
        assert(cells.I5.AbsoluteSize == Vector2.new(100, 100))
        grid.FillDirectionMaxCells, grid.CellSize, grid.StartCorner = 2, UDim2.new(0.5, -5, 0, 50), Enum.StartCorner.TopRight
        assert(grid.AbsoluteCellSize == Vector2.new(160, 50) and grid.AbsoluteCellCount == Vector2.new(2, 4))
        assert(cells.I1.AbsolutePosition == Vector2.new(165, 0) and cells.I2.AbsolutePosition == Vector2.new(0, 0))
        -- A ScrollingFrame's canvas follows CanvasSize, AutomaticCanvasSize and its insets.
        local scroll = Instance.new("ScrollingFrame")
        scroll.Size, scroll.CanvasSize, scroll.Parent = UDim2.fromOffset(200, 100), UDim2.fromScale(0, 2), gui
        assert(scroll.AbsoluteCanvasSize == Vector2.new(0, 200) and scroll.AbsoluteWindowSize == Vector2.new(200, 100))
        scroll.VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar
        assert(scroll.AbsoluteWindowSize == Vector2.new(188, 100) and scroll.AbsoluteCanvasSize == Vector2.new(0, 200))
        scroll.CanvasSize, scroll.AutomaticCanvasSize = UDim2.new(), Enum.AutomaticSize.Y
        local rows = Instance.new("UIListLayout")
        rows.SortOrder, rows.Parent = Enum.SortOrder.LayoutOrder, scroll
        for i = 1, 5 do
        	local row = Instance.new("Frame")
        	row.Name, row.LayoutOrder, row.Size, row.Parent = "R" .. i, i, UDim2.new(1, 0, 0, 50), scroll
        end
        assert(scroll.AbsoluteCanvasSize == Vector2.new(0, 250) and rows.AbsoluteContentSize == Vector2.new(188, 250))
        scroll.CanvasPosition = Vector2.new(0, 60)
        assert(scroll.R2.AbsolutePosition == Vector2.new(0, -10) and scroll.R2.AbsoluteSize == Vector2.new(188, 50))
        assert(not pcall(function() list.AbsoluteContentSize = Vector2.zero end))
        -- On a client, the content size fires its changed signal on the next frame.
        local p = game.Players.Player1
        headless.create("PlayerGui").Parent = p
        headless.sync()
        assert(headless.client(p, [=[
        	local gui = Instance.new("ScreenGui")
        	local f = Instance.new("Frame")
        	f.Size, f.Parent = UDim2.fromOffset(100, 100), gui
        	local l = Instance.new("UIListLayout")
        	l.Parent = f
        	gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
        	local sizes = {}
        	l:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function() table.insert(sizes, l.AbsoluteContentSize.Y) end)
        	local item = Instance.new("Frame")
        	item.Size, item.Parent = UDim2.fromOffset(50, 30), f
        	task.wait()
        	item:Clone().Parent = f
        	task.wait()
        	task.wait()
        	return table.concat(sizes, ",") == "30,60"
        ]=]))
    "#,
        ],
        0,
    );
}

#[test]
fn touch_taps_and_gestures_reach_touch_enabled_clients() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        assert(not pcall(headless.tap, p, Vector2.new(10, 10)))
        headless.clientGame(p):GetService("UserInputService").TouchEnabled = true
        headless.client(p, [[
            local input = game:GetService("UserInputService")
            _G.log = {}
            local function log(text) table.insert(_G.log, text) end
            local gui = Instance.new("ScreenGui")
            gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            local button = Instance.new("TextButton")
            button.Size, button.Parent = UDim2.fromOffset(100, 100), gui
            button.Activated:Connect(function() log("activated") end)
            button.TouchTap:Connect(function(positions) log("button tap " .. #positions) end)
            button.TouchPan:Connect(function(_, moved, _, state) log(`button pan {state.Name} {moved.X}`) end)
            input.TouchStarted:Connect(function(io, processed) log(`start {io.UserInputType.Name} {io.Position.X} {processed}`) end)
            input.TouchMoved:Connect(function(io) log(`move {io.Position.X} {io.Delta.X}`) end)
            input.TouchEnded:Connect(function(io) log("end " .. io.Position.X) end)
            input.TouchTap:Connect(function(positions, processed) log(`tap {#positions} {processed}`) end)
            input.TouchTapInWorld:Connect(function(at, ui) log(`world {at.X} {ui}`) end)
            input.TouchPan:Connect(function(_, moved, velocity, state, processed) log(`pan {state.Name} {moved.X} {velocity.X} {processed}`) end)
            input.TouchPinch:Connect(function(positions, scale, _, state) log(`pinch {state.Name} {scale} {positions[2].X}`) end)
            input.TouchRotate:Connect(function(_, rotation, _, state) log(`rotate {state.Name} {rotation}`) end)
            input.TouchLongPress:Connect(function(_, state) log("long " .. state.Name) end)
            input.TouchSwipe:Connect(function(direction, count, processed) log(`swipe {direction.Name} {count} {processed}`) end)
            input.TouchDrag:Connect(function(direction, count) log(`drag {direction.Name} {count}`) end)
        ]])
        local function take()
            return headless.client(p, [[local s = table.concat(_G.log, ", ") table.clear(_G.log) return s]])
        end
        -- A tap in the world, then on the button.
        headless.tap(p, Vector2.new(300, 300))
        local l = take()
        assert(l == "start Touch 300 false, end 300, tap 1 false, world 300 false", l)
        headless.tap(p, Vector2.new(50, 50))
        l = take()
        assert(l == "start Touch 50 true, end 50, activated, button tap 1, tap 1 true, world 50 true", l)
        -- A pan over the button is processed, as the button listens for pans.
        headless.gesture(p, "Pan", { position = Vector2.new(50, 50), translation = Vector2.new(40, 0), duration = 0.5 })
        l = take()
        assert(l == "start Touch 50 true, pan Begin 0 0 true, button pan Begin 0, move 90 40, pan Change 40 80 true, button pan Change 40, "
            .. "end 90, pan End 40 80 true, button pan End 40", l)
        headless.gesture(p, "Pinch", { positions = { Vector2.new(200, 300), Vector2.new(300, 300) }, scale = 2 })
        l = take()
        assert(l:find("pinch Begin 1 300") and l:find("pinch Change 2 350") and l:find("pinch End 2 350"), l)
        headless.gesture(p, "Rotate", { positions = { Vector2.new(200, 300), Vector2.new(300, 300) }, rotation = 90 })
        assert(take():find("rotate Begin 0.*rotate Change 90.*rotate End 90"))
        headless.gesture(p, "LongPress", { position = Vector2.new(400, 300), duration = 1 })
        assert(take() == "start Touch 400 false, long Begin, end 400, long End")
        -- A swipe fires once the finger lifts; a drag while it moves. The button does not listen for swipes.
        headless.gesture(p, "Swipe", { position = Vector2.new(50, 50), direction = Enum.SwipeDirection.Right })
        l = take()
        assert(l == "start Touch 50 true, move 150 100, end 150, swipe Right 1 false", l)
        headless.gesture(p, "Drag", { position = Vector2.new(300, 300), direction = Enum.SwipeDirection.Left })
        assert(take() == "start Touch 300 false, move 200 -100, drag Left 1, end 200")
        assert(not pcall(headless.gesture, p, "Pan", {}))
        assert(not pcall(headless.gesture, p, "Wave", {}))
    "#,
        ],
        0,
    );
}

#[test]
fn notifications_show_dismiss_and_press_buttons() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local a, b = game.Players.Player1, game.Players.Player2
        local id = headless.client(a, [[
            _G.log = {}
            local function log(text) return function() table.insert(_G.log, text) end end
            local gs = game:GetService("GuiService")
            local id = gs:SendNotification({
                Title = "Trade", Text = "Accept the trade?", Icon = "rbxassetid://1",
                Buttons = {
                    { Text = "Yes", ButtonType = Enum.NotificationButtonType.Primary, OnActivated = log("yes") },
                    { Text = "No", ButtonType = Enum.NotificationButtonType.Secondary, OnActivated = log("no") },
                },
                OnDisplay = log("display"), OnDismiss = log("dismiss"),
            })
            assert(type(id) == "string" and #id > 0 and #_G.log == 0, "shows later")
            local other = gs:SendNotification({ Text = "Saved" })
            assert(other ~= id)
            task.wait()
            assert(table.concat(_G.log, ",") == "display")
            assert(gs:DismissNotification(other) and not gs:DismissNotification(other) and not gs:DismissNotification("x"))
            assert(not pcall(gs.SendNotification, gs, "x"))
            assert(not pcall(gs.SendNotification, gs, { Title = 1 }))
            assert(not pcall(gs.SendNotification, gs, { Buttons = { { Text = "x", ButtonType = Enum.KeyCode.A } } }))
            assert(not pcall(gs.SendNotification, gs, { OnDisplay = 1 }))
            assert(not pcall(gs.DismissNotification, gs, 1))
            return id
        ]])
        local shown = headless.notifications(a)
        assert(#shown == 1 and shown[1].id == id and shown[1].Title == "Trade" and shown[1].Text == "Accept the trade?")
        assert(shown[1].Icon == "rbxassetid://1" and table.concat(shown[1].Buttons, ",") == "Yes,No")
        assert(#headless.notifications(b) == 0, "each client has its own")
        assert(not pcall(headless.pressNotification, a, id, "Maybe"))
        assert(not pcall(headless.pressNotification, b, id, 1))
        headless.pressNotification(a, id, "No")
        assert(#headless.notifications(a) == 0)
        assert(headless.client(a, "return table.concat(_G.log, ',')") == "display,no,dismiss")
        -- Dismissing runs OnDismiss without a button; a dismissed notification never shows.
        assert(headless.client(b, [[
            local gs = game:GetService("GuiService")
            local log = {}
            local id = gs:SendNotification({ OnDisplay = function() table.insert(log, "display") end, OnDismiss = function() table.insert(log, "dismiss") end })
            assert(gs:DismissNotification(id))
            task.wait()
            local kept = gs:SendNotification({ Buttons = { { Text = "Ok", OnActivated = function() table.insert(log, "ok") end } } })
            _G.kept = kept
            return table.concat(log, ",") == "dismiss"
        ]]))
        headless.pressNotification(b, headless.notifications(b)[1].id, 1)
        assert(#headless.notifications(b) == 0)
    "#,
        ],
        0,
    );
}

#[test]
fn core_ui_menus_keep_their_state_per_client() {
    run(
        &[
            "--empty",
            "--players",
            "2",
            "-e",
            r#"
        local a, b = game.Players.Player1, game.Players.Player2
        local defaults = headless.client(a, [[
            local gs = game:GetService("GuiService")
            return gs:GetInspectMenuEnabled() and not gs:GetEmotesMenuOpen() and gs:GetGameplayPausedNotificationEnabled()
        ]])
        assert(defaults)
        -- The inspect menu shows a user or a description until it closes.
        headless.client(a, [[game:GetService("GuiService"):InspectPlayerFromUserId(772462)]])
        assert(headless.inspectMenu(a).userId == 772462 and headless.inspectMenu(b) == nil)
        headless.client(a, [[
            local d = Instance.new("HumanoidDescription")
            d.HatAccessory = "3339374070"
            game:GetService("GuiService"):InspectPlayerFromHumanoidDescription(d, "MyPlayer")
        ]])
        local shown = headless.inspectMenu(a)
        assert(shown.name == "MyPlayer" and shown.description.HatAccessory == "3339374070" and shown.userId == nil)
        headless.client(a, [[game:GetService("GuiService"):CloseInspectMenu()]])
        assert(headless.inspectMenu(a) == nil)
        -- A disabled menu does not open.
        headless.client(b, [[
            local gs = game:GetService("GuiService")
            gs:SetInspectMenuEnabled(false)
            assert(not gs:GetInspectMenuEnabled())
            gs:InspectPlayerFromUserId(1)
            assert(not pcall(gs.InspectPlayerFromUserId, gs, "x"))
            assert(not pcall(gs.InspectPlayerFromHumanoidDescription, gs, workspace, "x"))
            gs:SetEmotesMenuOpen(true)
            gs:SetGameplayPausedNotificationEnabled(false)
        ]])
        assert(headless.inspectMenu(b) == nil)
        assert(headless.client(b, [[
            local gs = game:GetService("GuiService")
            return gs:GetEmotesMenuOpen() and not gs:GetGameplayPausedNotificationEnabled()
        ]]))
        assert(headless.client(a, [[return not game:GetService("GuiService"):GetEmotesMenuOpen()]]))
    "#,
        ],
        0,
    );
}

#[test]
fn topbar_transparency_is_clamped_and_signals_changes_on_clients() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local gui = p:FindFirstChildOfClass("PlayerGui") or headless.create("PlayerGui", p)
        assert(not pcall(gui.GetTopbarTransparency, gui) and not pcall(gui.SetTopbarTransparency, gui, 0))
        local got = headless.client(p, [[
            local gui = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            local changes = {}
            gui.TopbarTransparencyChangedSignal:Connect(function(t) table.insert(changes, t) end)
            local before = gui:GetTopbarTransparency()
            gui:SetTopbarTransparency(0)
            gui:SetTopbarTransparency(-1)
            gui:SetTopbarTransparency(2)
            gui:SetTopbarTransparency(1)
            assert(not pcall(gui.SetTopbarTransparency, gui, "x"))
            task.wait()
            return before .. ":" .. table.concat(changes, ",") .. ":" .. gui:GetTopbarTransparency()
        ]])
        assert(got == "0.5:0,1:1", got)
    "#,
        ],
        0,
    );
}

#[test]
fn haptics_drive_gamepad_motors_on_clients() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local G, M = Enum.UserInputType.Gamepad1, Enum.VibrationMotor
        -- The server has no devices.
        local haptics = game:GetService("HapticService")
        assert(not haptics:IsVibrationSupported(G) and not haptics:IsMotorSupported(G, M.Large))
        haptics:SetMotor(G, M.Large, 1)
        assert(haptics:GetMotor(G, M.Large) == nil and #headless.motors == 0)
        -- A client supports the Large and Small motors of a connected gamepad.
        local probe = [[
            local h = game:GetService("HapticService")
            local G, M = Enum.UserInputType.Gamepad1, Enum.VibrationMotor
            return { h:IsVibrationSupported(G), h:IsMotorSupported(G, M.Large), h:IsMotorSupported(G, M.Small),
                h:IsMotorSupported(G, M.LeftTrigger), h:IsVibrationSupported(Enum.UserInputType.Touch) }
        ]]
        local r = headless.client(p, probe)
        assert(not r[1] and not r[2], "no gamepad yet")
        headless.gamepad(p, G, true)
        r = headless.client(p, probe)
        assert(r[1] and r[2] and r[3] and not r[4] and not r[5])
        -- SetMotor keeps the first value for GetMotor and records it.
        r = headless.client(p, [[
            local h = game:GetService("HapticService")
            local G, M = Enum.UserInputType.Gamepad1, Enum.VibrationMotor
            local before = h:GetMotor(G, M.Small)
            h:SetMotor(G, M.Small, 0.5, 0.9)
            h:SetMotor("Gamepad1", "Large", 0.25)
            return { before, h:GetMotor(G, M.Small), h:GetMotor(G, M.Large), pcall(h.SetMotor, h, G, M.Small, "loud") }
        ]])
        assert(r[1] == nil and r[2] == 0.5 and r[3] == 0.25 and r[4] == false)
        assert(#headless.motors == 2 and headless.motors[1].player == p and headless.motors[1].motor == M.Small and headless.motors[1].value == 0.5)
        assert(not pcall(haptics.IsMotorSupported, haptics, G, "Huge"))
        -- A fixture lists what a player's devices support.
        headless.haptics = { [p.UserId] = { Touch = { "Large" }, Gamepad1 = {} } }
        r = headless.client(p, probe)
        assert(not r[1] and not r[2] and r[5])
    "#,
        ],
        0,
    );
}
#[test]
fn captures_take_save_share_read_and_upload_from_fixtures() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        -- CaptureService works only on clients.
        assert(not pcall(function() game:GetService("CaptureService"):StopVideoCapture() end))
        headless.captures = {
            gallery = { [p.UserId] = {
                { CaptureType = "Screenshot", CaptureTime = DateTime.fromUnixTimestamp(100) },
                { CaptureType = Enum.CaptureType.Video, CaptureTime = DateTime.fromUnixTimestamp(200), TimeLength = 12 },
                { CaptureType = "Screenshot", SourceUniverseId = 999, CaptureTime = DateTime.fromUnixTimestamp(300) },
                { CaptureType = "Screenshot", Eligible = false, CaptureTime = DateTime.fromUnixTimestamp(50) },
            } },
            save = function(_, capture) return typeof(capture) == "Instance" end,
            share = true,
            uploadTime = 2,
        }
        local r = headless.client(p, [[
            local cs = game:GetService("CaptureService")
            local out, events = {}, {}
            cs.CaptureBegan:Connect(function(kind) table.insert(events, "began " .. kind.Name) end)
            cs.CaptureEnded:Connect(function(kind) table.insert(events, "ended " .. kind.Name) end)
            -- A screenshot gives a temporary contentId on the next frame.
            local id
            cs:CaptureScreenshot(function(contentId) id = contentId end)
            out.pending = id == nil
            task.wait()
            out.id = id
            -- TakeScreenshotCaptureAsync gives a ScreenshotCapture.
            local shot
            cs:TakeScreenshotCaptureAsync(function(result, capture) shot = { result, capture } end, { UICaptureMode = Enum.UICaptureMode.All })
            task.wait()
            out.shot = shot[1] == Enum.ScreenshotCaptureResult.Success and shot[2]:IsA("ScreenshotCapture")
                and shot[2].CaptureType == Enum.CaptureType.Screenshot and shot[2].LocalId == ""
            out.badParams = not pcall(cs.TakeScreenshotCaptureAsync, cs, function() end, { UICaptureMode = 1 })
            -- A video records until StopVideoCapture, or 30 seconds.
            local video
            out.started = cs:StartVideoCaptureAsync(function(result, capture) video = { result, capture } end)
            out.again = cs:StartVideoCaptureAsync(function() end)
            task.wait(2)
            cs:StopVideoCapture()
            task.wait()
            out.video = video[1] == Enum.VideoCaptureResult.Success and math.abs(video[2].TimeLength - 2) < 0.1
            cs:StartVideoCaptureAsync(function(result, capture) video = { result, capture } end)
            task.wait(31)
            out.limit = video[1] == Enum.VideoCaptureResult.TimeLimitReached and video[2].TimeLength == 30
            out.events = table.concat(events, ",")
            -- The gallery needs permission.
            out.denied = cs:ReadCapturesFromGalleryAsync() == Enum.ReadCapturesFromGalleryResult.NeedPermission
            out.upload0 = cs:UploadCaptureAsync(shot[2]) == Enum.UploadCaptureResult.NeedPermission
            out.permission = cs:PromptCaptureGalleryPermissionAsync(Enum.CaptureGalleryPermission.ReadAndUpload)
            return out, shot[2]
        ]])
        assert(r.pending and r.id:match("^rbxtemp://"), r.id)
        assert(r.shot and r.badParams and r.started == Enum.VideoCaptureStartedResult.Success)
        assert(r.again == Enum.VideoCaptureStartedResult.CapturingAlready and r.video and r.limit)
        assert(r.events == "began Screenshot,ended Screenshot,began Screenshot,ended Screenshot,began Video,ended Video,began Video,ended Video", r.events)
        assert(r.denied and r.upload0 and r.permission == false, "declined by default")
        headless.captures.permission = true
        r = headless.client(p, [[
            local cs = game:GetService("CaptureService")
            local out = {}
            out.granted = cs:PromptCaptureGalleryPermissionAsync(Enum.CaptureGalleryPermission.ReadAndUpload)
            -- The current experience's captures, newest first, filtered by type.
            local result, pages = cs:ReadCapturesFromGalleryAsync()
            local page = pages:GetCurrentPage()
            out.read = result == Enum.ReadCapturesFromGalleryResult.Success and #page == 3 and pages.IsFinished
            out.order = page[1].CaptureType == Enum.CaptureType.Video and page[1].CaptureTime.UnixTimestamp == 200 and page[1].TimeLength == 12
            local _, all = cs:ReadCapturesFromGalleryAsync({}, true)
            out.all = #all:GetCurrentPage() == 4 and all:GetCurrentPage()[1].SourceUniverseId == 999
            local _, videos = cs:ReadCapturesFromGalleryAsync({ Enum.CaptureType.Video })
            out.videos = #videos:GetCurrentPage() == 1
            -- Saving: the fixture keeps Capture objects and declines contentIds.
            local shot
            cs:TakeScreenshotCaptureAsync(function(_, capture) shot = capture end)
            task.wait()
            local saved
            cs:PromptSaveCapturesToGallery({ shot, "rbxtemp://other" }, function(results) saved = results end)
            task.wait()
            out.saved = saved[shot] == true and saved["rbxtemp://other"] == false and shot.LocalId:match("^rbxtemp://") ~= nil
            local _, after = cs:ReadCapturesFromGalleryAsync()
            out.inGallery = table.find(after:GetCurrentPage(), shot) ~= nil
            -- Sharing calls the accepted callback.
            local shared
            cs:PromptShareCapture(Content.fromUri("rbxtemp://x"), "invite", function() shared = "yes" end, function() shared = "no" end)
            task.wait()
            out.shared = shared
            -- Uploads: gallery captures only, eligible ones, after uploadTime.
            local t0 = os.clock()
            local res, asset = cs:UploadCaptureAsync(shot)
            out.upload = res == Enum.UploadCaptureResult.Success and asset > 0 and os.clock() - t0 >= 2
            local loose = Instance.fromExisting(shot)
            out.notInGallery = cs:UploadCaptureAsync(loose) == Enum.UploadCaptureResult.CaptureNotInGallery
            out.ineligible = cs:UploadCaptureAsync(page[3]) == Enum.UploadCaptureResult.IneligibleCapture
            local started, token = cs:StartUploadCaptureAsync(page[1])
            local pending, zero = cs:CheckUploadCaptureStatusAsync(token)
            task.wait(2.1)
            local done, id = cs:CheckUploadCaptureStatusAsync(token)
            out.async = started == Enum.UploadCaptureResult.Success and pending == Enum.UploadCaptureResult.UploadPending
                and zero == 0 and done == Enum.UploadCaptureResult.Success and id > asset
            out.badToken = cs:CheckUploadCaptureStatusAsync("nope") == Enum.UploadCaptureResult.UploadFailed
            out.readOnly = not pcall(function() shot.LocalId = "x" end)
            local seen
            cs.UserCaptureSaved:Connect(function(contentId) seen = contentId end)
            return out
        ]])
        for k, v in r do
            assert(v == true or k == "shared", k)
        end
        assert(r.shared == "yes")
        -- Video uploads are limited to 20 a day, and headless.captures.upload decides results.
        headless.captures.upload = Enum.UploadCaptureResult.CaptureModerated
        headless.captures.uploadTime = 0
        local moderated = headless.client(p, [[
            local cs = game:GetService("CaptureService")
            local _, pages = cs:ReadCapturesFromGalleryAsync({ Enum.CaptureType.Video })
            return (cs:UploadCaptureAsync(pages:GetCurrentPage()[1]))
        ]])
        assert(moderated == Enum.UploadCaptureResult.CaptureModerated)
        headless.captures.upload = nil
        local quota = headless.client(p, [[
            local cs = game:GetService("CaptureService")
            local _, pages = cs:ReadCapturesFromGalleryAsync({ Enum.CaptureType.Video })
            local video, last = pages:GetCurrentPage()[1], nil
            -- Two video uploads came before.
            for i = 1, 18 do last = cs:UploadCaptureAsync(video) end
            return { last, (cs:UploadCaptureAsync(video)) }
        ]])
        assert(quota[1] == Enum.UploadCaptureResult.Success and quota[2] == Enum.UploadCaptureResult.UploadQuotaReached)
        local kinds = {}
        for _, e in headless.captureLog do
            kinds[e.kind] = (kinds[e.kind] or 0) + 1
            assert(e.player == p)
        end
        assert(kinds.screenshot == 3 and kinds.save == 1 and kinds.share == 1 and kinds.permission == 2 and kinds.video >= 2)
        -- A screenshot saved with Roblox's UI fires UserCaptureSaved.
        headless.client(p, [[
            game:GetService("CaptureService").UserCaptureSaved:Connect(function(id) _G.saved = id end)
        ]])
        local id = headless.saveCapture(p)
        assert(headless.client(p, "return _G.saved") == id)
        "#,
        ],
        0,
    );
}
#[test]
fn commerce_products_report_prompt_and_grant_from_fixtures() {
    run(
        &[
            "--empty",
            "--clients",
            "2",
            "-e",
            r#"
        local players = game.Players:GetPlayers()
        local p, other = players[1], players[2]
        local commerce = game:GetService("CommerceService")
        headless.commerceProducts = {
            ["123"] = { Item = { Name = "Plush", DisplayPrice = "$19.99", IconImageAssetId = 9 }, AvatarAssetId = 555, DeveloperProductId = 77, Benefits = { { Type = "DeveloperProduct", Id = 77 } } },
            ["COM-456"] = { IsForSale = false, Item = { Name = "Mug" } },
        }
        -- Product info needs a signed-in user: the server gets HTTP 401.
        local ok, err = pcall(commerce.GetCommerceProductInfoAsync, commerce, "123")
        assert(not ok and err:find("401"), err)
        local info = headless.client(p, [[
            local cs = game:GetService("CommerceService")
            local a = cs:GetCommerceProductInfoAsync("COM-123")
            local b = cs:GetCommerceProductInfoAsync("456")
            local ok, err = pcall(cs.GetCommerceProductInfoAsync, cs, "999")
            return { a.IsForSale, a.Item.Name, a.Item.DisplayPrice, a.Item.IsPurchasable, a.Benefits[1].Id, b.IsForSale, ok, err }
        ]])
        assert(info[1] == true and info[2] == "Plush" and info[3] == "$19.99" and info[4] == true and info[5] == 77)
        assert(info[6] == false and info[7] == false and info[8]:find("404"))
        assert(headless.limits.missingCommerceProduct == 1)
        -- A purchase grants the bundled avatar item and developer product receipt.
        local receipts = {}
        game:GetService("MarketplaceService").ProcessReceipt = function(r)
            table.insert(receipts, r)
            return Enum.ProductPurchaseDecision.PurchaseGranted
        end
        local finished = {}
        commerce.PromptCommerceProductPurchaseFinished:Connect(function(player, id) table.insert(finished, { player, id }) end)
        headless.commercePurchase = true
        commerce:PromptCommerceProductPurchase(p, "123")
        assert(#headless.commercePrompts == 1 and #headless.commercePurchases == 0)
        task.wait(0.1)
        assert(#headless.commercePurchases == 1 and headless.ownedAssets[p.UserId][555])
        assert(#receipts == 1 and receipts[1].ProductId == 77 and receipts[1].ProductPurchaseChannel == Enum.ProductPurchaseChannel.CommerceProduct)
        assert(#finished == 1 and finished[1][1] == p and finished[1][2] == "123")
        -- Off sale, declined or ineligible: the flow finishes without a purchase.
        commerce:PromptCommerceProductPurchase(p, "COM-456")
        headless.policies = { [other.UserId] = { IsEligibleToPurchaseCommerceProduct = false } }
        commerce:PromptCommerceProductPurchase(other, "123")
        task.wait(0.1)
        assert(#headless.commercePurchases == 1 and #finished == 3)
        -- A client prompts only its local player, and hears the flow finish.
        local r = headless.client(p, [[
            local cs = game:GetService("CommerceService")
            local seen
            cs.PromptCommerceProductPurchaseFinished:Connect(function(player, id) seen = { player == game.Players.LocalPlayer, id } end)
            local others = game.Players:GetPlayers()
            local stranger = if others[1] == game.Players.LocalPlayer then others[2] else others[1]
            local ok = pcall(cs.PromptCommerceProductPurchase, cs, stranger, "123")
            cs:PromptCommerceProductPurchase(game.Players.LocalPlayer, "123")
            task.wait(0.1)
            return { ok, seen[1], seen[2], cs:UserEligibleForRealWorldCommerceAsync() }
        ]])
        assert(r[1] == false and r[2] == true and r[3] == "123" and r[4] == true)
        assert(#headless.commercePurchases == 2 and #finished == 4)
        assert(headless.client(other, "return game:GetService('CommerceService'):UserEligibleForRealWorldCommerceAsync()") == false)
        assert(commerce:UserEligibleForRealWorldCommerceAsync() == false, "no user on the server")
        -- The legacy browser opens only for allowlisted URLs.
        headless.commerceAllowlist = { "https://shop.example/" }
        commerce:PromptRealWorldCommerceBrowser(p, "https://shop.example/item")
        commerce:PromptRealWorldCommerceBrowser(p, "https://elsewhere.example/")
        assert(headless.commerceBrowserPrompts[1].opened and not headless.commerceBrowserPrompts[2].opened)
        assert(not pcall(commerce.PromptRealWorldCommerceBrowser, commerce, p, 5))
        "#,
        ],
        0,
    );
}
#[test]
fn generation_services_answer_from_fixtures() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local gen = game:GetService("GenerationService")
        -- Meshes: generated on the server, loaded once on a client.
        local robot = Instance.new("MeshPart")
        robot.Name, robot.Size = "Robot", Vector3.new(2, 5, 2)
        headless.generatedMeshes = { ["toy robot"] = robot }
        local early
        local id, context = gen:GenerateMeshAsync({ Prompt = "toy robot" }, p, {}, function(kind, earlyId, ctx)
            early = { kind, earlyId, ctx }
        end)
        assert(type(id) == "string" and context == "" and early[1] == Enum.IntermediateMeshGenerationResult.HighQualityMesh and early[2] ~= id)
        local plain = gen:GenerateMeshAsync({ Prompt = "box" }, p, { SuggestedSize = Vector3.new(3, 1, 2) })
        assert(not pcall(gen.GenerateMeshAsync, gen, { Prompt = "x" }, p, { SuggestedSize = Vector3.new(0, 1, 1) }))
        assert(not pcall(gen.GenerateMeshAsync, gen, {}, p, {}))
        assert(not pcall(gen.LoadGeneratedMeshAsync, gen, id), "clients load meshes")
        local r = headless.client(p, [[
            local gen = game:GetService("GenerationService")
            local id, plain = ...
            local model = gen:LoadGeneratedMeshAsync(id)
            local again = pcall(gen.LoadGeneratedMeshAsync, gen, id)
            local box = gen:LoadGeneratedMeshAsync(plain)
            local onClient = pcall(gen.GenerateMeshAsync, gen, { Prompt = "x" }, game.Players.LocalPlayer, {})
            return { model:IsA("Model") and model:FindFirstChildOfClass("MeshPart").Size == Vector3.new(2, 5, 2), again, box:FindFirstChildOfClass("MeshPart").Size, onClient, pcall(gen.LoadGeneratedMeshAsync, gen, "nope") }
        ]], id, plain)
        assert(r[1] and r[2] == false and r[3] == Vector3.new(3, 1, 2) and r[4] == false and r[5] == false)
        -- Models follow the schema's groups unless a fixture gives the model.
        local car, meta = gen:GenerateModelAsync({ TextPrompt = "green car", Size = Vector3.new(8, 4, 16) }, { PredefinedSchema = "Car5" })
        assert(#car:GetChildren() == 5 and car.body.body.Size == Vector3.new(8, 4, 16) and car:FindFirstChild("rear left wheel") and type(meta.UUID) == "string")
        local cart = gen:GenerateModelAsync({ Image = Content.fromAssetId(1) }, { SchemaDefinition = { Groups = { "body", "wheel" } } })
        assert(cart.wheel:FindFirstChildOfClass("MeshPart"))
        local fixed = Instance.new("Model")
        fixed.Name = "Plane"
        headless.generatedModels = { plane = fixed }
        assert(gen:GenerateModelAsync({ TextPrompt = "plane" }, { PredefinedSchema = "Body1" }).Name == "Plane")
        assert(not pcall(gen.GenerateModelAsync, gen, {}, { PredefinedSchema = "Car5" }), "needs a prompt or image")
        assert(not pcall(gen.GenerateModelAsync, gen, { TextPrompt = "x" }, {}), "needs a schema")
        assert(not pcall(gen.GenerateModelAsync, gen, { TextPrompt = "x" }, { PredefinedSchema = "Car9" }))
        headless.generationError = "Moderation failed"
        local ok, err = pcall(gen.GenerateModelAsync, gen, { TextPrompt = "x" }, { PredefinedSchema = "Body1" })
        assert(not ok and err:find("Moderation failed"), err)
        headless.generationError = nil
        -- Text: replies from the fixture, with the conversation's history.
        local seen
        headless.textGeneration = function(info)
            seen = info
            return "reply " .. #info.History
        end
        local npc = Instance.new("TextGenerator")
        npc.SystemPrompt, npc.Temperature, npc.TopP, npc.Seed = "You are a beaver.", 2, 0.1, 7.9
        local first = npc:GenerateTextAsync({ UserPrompt = "hi", MaxTokens = 9.6 })
        assert(first.GeneratedText == "reply 0" and type(first.ContextToken) == "string" and type(first.Model) == "string")
        assert(seen.SystemPrompt == "You are a beaver." and seen.MaxTokens == 10 and seen.Temperature == 1 and seen.TopP == 0.5 and seen.Seed == 7)
        local second = npc:GenerateTextAsync({ UserPrompt = "and?", ContextToken = first.ContextToken })
        assert(second.GeneratedText == "reply 1" and seen.History[1].UserPrompt == "hi" and second.ContextToken ~= first.ContextToken)
        assert(not pcall(npc.GenerateTextAsync, npc, { MaxTokens = 0 }))
        headless.textGeneration = { hello = "Hi there!" }
        assert(npc:GenerateTextAsync({ UserPrompt = "hello" }).GeneratedText == "Hi there!")
        ok = pcall(npc.GenerateTextAsync, npc, { UserPrompt = "unknown" })
        assert(not ok and headless.limits.missingTextGeneration == 1)
        local kinds = {}
        for _, g in headless.generations do kinds[g.kind] = (kinds[g.kind] or 0) + 1 end
        assert(kinds.mesh == 2 and kinds.model >= 4 and kinds.text == 4, kinds.text)
        "#,
        ],
        0,
    );
}
#[test]
fn notification_opt_in_prompts_follow_fixtures() {
    run(
        &[
            "--empty",
            "--clients",
            "2",
            "-e",
            r#"
        local a, b = table.unpack(game.Players:GetPlayers())
        local service = game:GetService("ExperienceNotificationService")
        assert(not pcall(service.CanPromptOptInAsync, service))
        assert(not pcall(service.PromptOptIn, service))
        headless.notificationOptIns = { [a.UserId] = true }
        headless.notificationPrompts = { [b.UserId] = false }
        local flow = [[
            local s = game:GetService("ExperienceNotificationService")
            local closed = 0
            s.OptInPromptClosed:Connect(function() closed += 1 end)
            local can = s:CanPromptOptInAsync()
            s:PromptOptIn()
            s:PromptOptIn()
            task.wait()
            task.wait()
            return { can, closed, s:CanPromptOptInAsync() }
        ]]
        -- A player who opts in can no longer be prompted.
        local r = headless.client(a, flow)
        assert(r[1] == true and r[2] == 1 and r[3] == false)
        assert(headless.notificationsEnabled[a.UserId] and #headless.notificationOptInPrompts == 1)
        -- A player who cannot be prompted sees no prompt.
        r = headless.client(b, flow)
        assert(r[1] == false and r[2] == 0 and #headless.notificationOptInPrompts == 1)
        -- One who closes the prompt can be prompted again.
        headless.notificationPrompts = {}
        r = headless.client(b, flow)
        assert(r[1] == true and r[2] == 1 and r[3] == true and not headless.notificationsEnabled[b.UserId])
        headless.notificationsUnavailable = true
        assert(headless.client(b, [[
            return not pcall(game:GetService("ExperienceNotificationService").CanPromptOptInAsync, game:GetService("ExperienceNotificationService"))
        ]]))
    "#,
        ],
        0,
    );
}
#[test]
fn avatar_creation_validation_rules_match_studio() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local service = game:GetService("AvatarCreationService")
        local rules = service:GetValidationRules()
        local A, V = Enum.AssetType, Vector3.new
        assert(rules.MeshRules.BodyPartMaxTriangles[A.Torso] == 1750 and rules.MeshRules.AccessoryMaxTriangles == 4000)
        assert(rules.TextureRules.MaxTextureSize == 1024 and rules.TextureRules.AssetTextureLimits[A.LipMakeup].ColorMapSize == 1024)
        local hat = rules.AccessoryRules[A.Hat]
        assert(hat.RigidAllowed and hat.Attachments[1].Name == "HatAttachment" and hat.Attachments[1].Size == V(3, 4, 3))
        assert(rules.FullBodyRules.Bounds.Classic.MaxSize == V(8, 10, 4))
        local neck = rules.BodyPartRules[A.DynamicHead].SubParts.Head.NeckRigAttachment
        assert(neck.LowerBound.Y < -1.5 and math.abs(neck.UpperBound.Y + 0.09) < 1e-6)
        -- Each call returns a fresh table.
        rules.MeshRules.AccessoryMaxTriangles = 1
        assert(service:GetValidationRules().MeshRules.AccessoryMaxTriangles == 4000)
        -- The whole table, serialized with sorted keys, hashes as Studio's reading did.
        local function num(n)
            if n == math.floor(n) and math.abs(n) < 1e15 then return string.format("%d", n) end
            return string.format("%.9g", n)
        end
        local function key(k)
            return if type(k) == "string" then k else "[" .. tostring(k) .. "]"
        end
        local function ser(v, ind)
            local t = typeof(v)
            if t == "table" then
                local ks = {}
                for k in v do table.insert(ks, k) end
                table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
                local out = { "{" }
                for _, k in ks do table.insert(out, ind .. "\t" .. key(k) .. " = " .. ser(v[k], ind .. "\t") .. ",") end
                table.insert(out, ind .. "}")
                return table.concat(out, "\n")
            elseif t == "Vector3" then return `V({num(v.X)}, {num(v.Y)}, {num(v.Z)})`
            elseif t == "Vector2" then return `Vector2.new({num(v.X)}, {num(v.Y)})`
            elseif t == "Color3" then return `Color3.new({num(v.R)}, {num(v.G)}, {num(v.B)})`
            elseif t == "number" then return num(v)
            elseif t == "string" then return string.format("%q", v)
            end
            return tostring(v)
        end
        local text = ser(service:GetValidationRules(), "")
        local h = 5381
        for i = 1, string.len(text) do h = (h * 33 + string.byte(text, i)) % 4294967296 end
        assert(string.len(text) == 21079 and h == 2350281818, `{string.len(text)} {h}`)
        -- Clients read the same rules.
        assert(headless.client(game.Players:GetPlayers()[1], "return game:GetService('AvatarCreationService'):GetValidationRules().MeshRules.AccessoryMaxTriangles") == 4000)
    "#,
        ],
        0,
    );
}
#[test]
fn avatar_creation_prompts_follow_token_and_answer_fixtures() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local service = game:GetService("AvatarCreationService")
        local p = game.Players:GetPlayers()[1]
        local T = Enum.AvatarAssetType
        local R, AR, OR = Enum.PromptCreateAssetResult, Enum.PromptCreateAvatarResult, Enum.PromptCreateOutfitResult
        headless.avatarCreation = {
            tokens = {
                hat = { Name = "Hat token", Price = 50, AvatarAssetType = T.Hat },
                body = { Name = "Body token", OnSale = false, OffSaleReasons = { "Paused" } },
                lips = { AvatarAssetType = T.LipMakeup },
                face = { AvatarAssetType = T.FaceMakeup },
            },
        }
        -- Token details, in the order asked.
        local details = service:GetBatchTokenDetailsAsync({ "body", "hat" })
        assert(details[1].Name == "Body token" and details[1].OnSale == false and details[1].OffSaleReasons[1] == "Paused")
        assert(details[2].Price == 50 and details[2].OnSale and details[2].CreatorType == Enum.CreatorType.User)
        assert(not pcall(service.GetBatchTokenDetailsAsync, service, { "missing" }))

        -- The player's client hears when moderation finishes.
        headless.client(p, [[
            local s = game:GetService("AvatarCreationService")
            _G.moderated = {}
            s.AvatarAssetModerationCompleted:Connect(function(id, status) table.insert(_G.moderated, "asset " .. id .. " " .. status.Name) end)
            s.AvatarModerationCompleted:Connect(function(id) table.insert(_G.moderated, "avatar " .. id) end)
            s.AvatarOutfitModerationCompleted:Connect(function(id, _, kind) table.insert(_G.moderated, "outfit " .. id .. " " .. kind.Name) end)
        ]])

        -- An accessory needs a matching token and an Accessory with a MeshPart.
        local hat = Instance.new("Accessory")
        Instance.new("MeshPart").Parent = hat
        local result, id = service:PromptCreateAvatarAssetAsync("hat", p, hat, T.Hat)
        assert(result == R.Success and id == "1", tostring(result))
        assert(service:PromptCreateAvatarAssetAsync("hat", p, hat, T.HairAccessory) == R.TokenInvalid)
        assert(service:PromptCreateAvatarAssetAsync("hat", p, Instance.new("Accessory"), T.Hat) == R.UGCValidationFailed)
        assert(not pcall(service.PromptCreateAvatarAssetAsync, service, "hat", p, hat, "Hat"))
        headless.avatarCreation.answer = R.NoUserInput
        local declined, message = service:PromptCreateAvatarAssetAsync("hat", p, hat, T.Hat)
        assert(declined == R.NoUserInput and type(message) == "string")
        headless.avatarCreation.answer = nil
        task.wait(1.1)
        assert(headless.client(p, "return table.concat(_G.moderated, ',')") == "asset 1 ReviewedApproved")

        -- An avatar needs a description with a body part folder for each of the six parts.
        local description = Instance.new("HumanoidDescription")
        assert(service:PromptCreateAvatarAsync("body", p, description) == AR.InvalidHumanoidDescription)
        for _, part in { "Head", "Torso", "LeftArm", "RightArm", "LeftLeg", "RightLeg" } do
            local folder = Instance.new("Folder")
            Instance.new("MeshPart").Parent = folder
            local d = Instance.new("BodyPartDescription")
            d.BodyPart, d.Instance, d.Parent = Enum.BodyPart[part], folder, description
        end
        assert(service:PromptCreateAvatarAsync("hat", p, description) == AR.TokenInvalid)
        local ok, bundle, outfit = service:PromptCreateAvatarAsync("body", p, description)
        assert(ok == AR.Success and bundle == "2" and outfit == "3")

        -- A makeup look of decals, each with one WrapTextureTransfer.
        local function decal()
            local d = Instance.new("Decal")
            Instance.new("WrapTextureTransfer").Parent = d
            return d
        end
        local entries = {
            { TokenId = "lips", Instance = decal(), AvatarAssetType = T.LipMakeup, SortOrder = 1 },
            { TokenId = "face", Instance = decal(), AvatarAssetType = T.FaceMakeup, SortOrder = 2 },
        }
        local look, lookId, assets = service:PromptCreateMakeupAsync(p, entries)
        assert(look == OR.Success and lookId == "6" and assets[1].Result == R.Success and assets[2].AssetId == "5")
        headless.avatarCreation.assetAnswer = function(_, _, entry)
            return if entry.TokenId == "face" then R.UploadFailed else nil
        end
        local partial, why, some = service:PromptCreateMakeupAsync(p, entries, Color3.new(1, 0, 0))
        assert(partial == OR.PartialSuccess and type(why) == "string" and some[1].AssetId == "7" and some[2].AssetId == nil)
        headless.avatarCreation.assetAnswer = nil
        headless.avatarCreation.answer = function(_, name)
            return if name == "PromptCreateMakeupAsync" then OR.NoUserInput else nil
        end
        assert(select("\35", service:PromptCreateMakeupAsync(p, entries)) == 1)
        headless.avatarCreation.answer = nil
        entries[2].Instance = Instance.new("Decal")
        assert(service:PromptCreateMakeupAsync(p, entries) == OR.UGCValidationFailed)
        assert(not pcall(service.PromptCreateMakeupAsync, service, p, { entries[1] }))
        task.wait(1.1)
        assert(headless.client(p, "return table.concat(_G.moderated, ',')") == "asset 1 ReviewedApproved,avatar 3,outfit 3 Avatar,asset 4 ReviewedApproved,asset 5 ReviewedApproved,outfit 6 Makeup,asset 7 ReviewedApproved")
        assert(#headless.avatarCreationLog == 11 and headless.avatarCreationLog[1].kind == "asset")

        -- Clients prompt only their own player, and never for makeup.
        assert(headless.client(p, [[
            local s = game:GetService("AvatarCreationService")
            local me = game.Players.LocalPlayer
            local hat = Instance.new("Accessory")
            Instance.new("MeshPart").Parent = hat
            return s:PromptCreateAvatarAssetAsync("hat", me, hat, Enum.AvatarAssetType.Hat) == Enum.PromptCreateAssetResult.Success
                and not pcall(s.PromptCreateMakeupAsync, s, me, {})
        ]]))
    "#,
        ],
        0,
    );
}
#[test]
fn avatar_generation_runs_sessions_previews_and_loads() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local service = game:GetService("AvatarCreationService")
        local p = game.Players:GetPlayers()[1]
        headless.avatarCreation = { session = { WaitTime = 2, Allowed2DGenerations = 1 }, tokens = { body = {} } }
        -- A session arrives after its wait time, unless the request is cancelled.
        local info
        local connection, waitTime = service:RequestAvatarGenerationSessionAsync(p, function(i) info = i end)
        assert(waitTime == 2 and connection.Connected and info == nil)
        local cancelled = false
        local other = service:RequestAvatarGenerationSessionAsync(p, function() cancelled = true end)
        other:Disconnect()
        task.wait(2.1)
        assert(info and info.Allowed2DGenerations == 1 and info.Allowed3DGenerations == 1 and info.SessionTime == 600 and not cancelled)
        -- A selfie, a preview from it and an avatar from the preview.
        local file = service:PromptSelectAvatarGenerationImageAsync(p)
        local progress = {}
        local preview = service:GenerateAvatar2DPreviewAsync({ SessionId = info.SessionId, FileId = file, TextPrompt = "a knight" }, function(at)
            table.insert(progress, at.Progress)
        end)
        assert(type(preview) == "string" and progress[#progress] == 1)
        local ok, err = pcall(service.GenerateAvatar2DPreviewAsync, service, { SessionId = info.SessionId, FileId = file })
        assert(not ok and err:find("no Allowed2DGenerations left"), err)
        assert(not pcall(service.GenerateAvatar2DPreviewAsync, service, { SessionId = "nope", FileId = file }))
        assert(not pcall(service.GenerateAvatarAsync, service, { SessionId = info.SessionId, PreviewId = "nope" }))
        local generation = service:GenerateAvatarAsync({ SessionId = info.SessionId, PreviewId = preview })
        assert(not pcall(service.GenerateAvatarAsync, service, { SessionId = info.SessionId, PreviewId = preview }))
        -- The client loads the preview and both sides load the avatar, which then is spent.
        local avatar = service:LoadGeneratedAvatarAsync(generation)
        assert(avatar:IsA("HumanoidDescription") and #avatar:GetChildren() == 6)
        assert(service:PromptCreateAvatarAsync("body", p, avatar) == Enum.PromptCreateAvatarResult.Success)
        assert(headless.client(p, [[
            local s = game:GetService("AvatarCreationService")
            local image = s:LoadAvatar2DPreviewAsync(...)
            local d = s:LoadGeneratedAvatarAsync(select(2, ...))
            return image.Size == Vector2.new(512, 512) and d:IsA("HumanoidDescription")
                and not pcall(s.LoadGeneratedAvatarAsync, s, select(2, ...))
                and not pcall(s.RequestAvatarGenerationSessionAsync, s, game.Players.LocalPlayer, print)
        ]], preview, generation))
        assert(not pcall(service.LoadGeneratedAvatarAsync, service, generation))
        assert(not pcall(service.LoadAvatar2DPreviewAsync, service, preview))
        -- Selfie and generation failures.
        headless.avatarCreation.selfieError = "SelfieConsentDenied"
        local sok, serr = pcall(service.PromptSelectAvatarGenerationImageAsync, service, p)
        assert(not sok and serr:find("SelfieConsentDenied: Selfie consent not accepted"), serr)
        headless.avatarCreation.selfieError = nil
        headless.avatarCreation.session.WaitTime = 0
        local fresh
        service:RequestAvatarGenerationSessionAsync(p, function(i) fresh = i end)
        task.wait()
        headless.avatarCreation.generationError = "Moderation failed"
        local gok, gerr = pcall(service.GenerateAvatar2DPreviewAsync, service, { SessionId = fresh.SessionId, FileId = service:PromptSelectAvatarGenerationImageAsync(p) })
        assert(not gok and gerr:find("Moderation failed"), gerr)
    "#,
        ],
        0,
    );
}
#[test]
fn avatar_auto_setup_turns_models_into_generated_avatars() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local service = game:GetService("AvatarCreationService")
        local p = game.Players:GetPlayers()[1]
        local function model(name)
            local m = Instance.new("Model")
            m.Name = name
            local mesh = Instance.new("MeshPart")
            mesh.Name = name .. "Mesh"
            mesh.Parent = m
            return m
        end
        local body, shirt = model("Body"), model("Shirt")
        local args = { Body = body, Accessories = { { AccessoryType = Enum.AccessoryType.Shirt, IsLayered = true, Instance = shirt } } }
        -- Inputs are checked before any work.
        assert(not pcall(service.AutoSetupAvatarAsync, service, "p", args))
        assert(not pcall(service.AutoSetupAvatarAsync, service, p, { Accessories = {} }))
        local ok, err = pcall(service.AutoSetupAvatarAsync, service, p, { Body = Instance.new("Model"), Accessories = {} })
        assert(not ok and err:find("Body has no MeshPart"), err)
        ok, err = pcall(service.AutoSetupAvatarAsync, service, p, { Body = body, Accessories = { { AccessoryType = "Shirt", IsLayered = true, Instance = shirt } } })
        assert(not ok and err:find("AccessoryType"), err)
        assert(not pcall(service.AutoSetupAvatarAsync, service, p, { Body = body }))
        assert(not pcall(service.AutoSetupAvatarAsync, service, p, args, 5))
        -- Setup yields, reports progress and returns an ID both sides load.
        local progress, t = {}, os.clock()
        local id = service:AutoSetupAvatarAsync(p, args, function(info) table.insert(progress, info.Progress) end)
        assert(type(id) == "string" and os.clock() > t and progress[#progress] == 1)
        local d = service:LoadGeneratedAvatarAsync(id)
        local parts, accessories = 0, {}
        for _, c in d:GetChildren() do
            if c:IsA("BodyPartDescription") then
                parts += 1
            elseif c:IsA("AccessoryDescription") then
                table.insert(accessories, c)
            end
        end
        assert(parts == 6 and #accessories == 1, #accessories)
        local a = accessories[1]
        assert(a.AccessoryType == Enum.AccessoryType.Shirt and a.IsLayered and a.Instance:IsA("Accessory"))
        assert(a.Instance.Name == "Shirt" and a.Instance:FindFirstChild("Handle"):IsA("MeshPart"))
        assert(headless.client(p, [[
            local s = game:GetService("AvatarCreationService")
            return s:LoadGeneratedAvatarAsync(...):IsA("HumanoidDescription")
                and not pcall(s.AutoSetupAvatarAsync, s, game.Players.LocalPlayer, {})
        ]], id))
        assert(not pcall(service.LoadGeneratedAvatarAsync, service, id))
        -- The avatar fixture sees the inputs, and failures come from generationError.
        local seen
        headless.avatarCreation = { avatar = function(gid, inputs)
            seen = inputs
            local custom = Instance.new("HumanoidDescription")
            custom.HeadScale = 2
            return custom
        end }
        local second = service:AutoSetupAvatarAsync(p, args)
        assert(service:LoadGeneratedAvatarAsync(second).HeadScale == 2 and seen.Body == body)
        headless.avatarCreation.generationError = function(name, inputs)
            return if name == "AutoSetupAvatarAsync" and inputs.Body == body then "Setup failed" else nil
        end
        ok, err = pcall(service.AutoSetupAvatarAsync, service, p, args)
        assert(not ok and err:find("Setup failed"), err)
    "#,
        ],
        0,
    );
}
#[test]
fn avatar_editor_follows_catalog_inventory_and_prompt_fixtures() {
    run(
        &[
            "--empty",
            "--clients",
            "2",
            "-e",
            r#"
        local a, b = table.unpack(game.Players:GetPlayers())
        local aes = game:GetService("AvatarEditorService")
        headless.catalog = {
            { Id = 10, AssetType = "Hat", Name = "Red Cap", Description = "A cap", Price = 50,
                CreatorName = "Roblox", CreatorTargetId = 1, FavoriteCount = 5, Recommended = { 12 } },
            { Id = 11, AssetType = Enum.AvatarAssetType.Hat, Name = "Blue Cap", Price = 20, FavoriteCount = 9,
                PriceStatus = "Off Sale" },
            { Id = 12, AssetType = "HairAccessory", Name = "Spiky Hair", Price = 0, ItemRestrictions = { "Collectible" },
                Categories = { "Featured" } },
            { Id = 10, ItemType = "Bundle", BundleType = "BodyParts", Name = "Knight", Price = 100,
                BundledItems = { { Id = 12, Name = "Spiky Hair", AssetType = "HairAccessory" } } },
            { Id = 20, ItemType = "Bundle", BundleType = "BodyParts", Name = "Rogue", Price = 80 },
        }
        -- GetAccessoryType returns at once, anywhere.
        assert(aes:GetAccessoryType(Enum.AvatarAssetType.HairAccessory) == Enum.AccessoryType.Hair)
        assert(aes:GetAccessoryType(Enum.AvatarAssetType.ShirtAccessory) == Enum.AccessoryType.Shirt)
        assert(aes:GetAccessoryType(Enum.AvatarAssetType.Shirt) == Enum.AccessoryType.Unknown)
        assert(aes:GetAccessoryType(Enum.AvatarAssetType.WalkAnimation) == Enum.AccessoryType.Unknown)
        -- Catalog lookups yield, keep assets and bundles apart and fill Roblox's fields.
        local t = os.clock()
        local cap = aes:GetItemDetailsAsync(10, Enum.AvatarItemType.Asset)
        assert(os.clock() > t, "yields")
        assert(cap.Name == "Red Cap" and cap.ItemType == "Asset" and cap.AssetType == "Hat" and cap.Price == 50)
        assert(cap.Owned == false and cap.IsPurchasable == true and cap.ExpectedSellerId == 1 and cap.Recommended == nil)
        assert(#cap.ItemStatus == 0 and cap.CreatorType == "User" and cap.BundledItems == nil)
        local knight = aes:GetItemDetails(10, Enum.AvatarItemType.Bundle)
        assert(knight.Name == "Knight" and knight.BundleType == "BodyParts" and knight.AssetType == nil)
        assert(knight.BundledItems[1].Owned == false and knight.BundledItems[1].Type == "Asset")
        assert(not pcall(aes.GetItemDetailsAsync, aes, 99, Enum.AvatarItemType.Asset))
        assert(not pcall(aes.GetItemDetailsAsync, aes, 10, "Gear"))
        local batch = aes:GetBatchItemDetailsAsync({ 12, 99, 11 }, Enum.AvatarItemType.Asset)
        assert(#batch == 2 and batch[1].Name == "Spiky Hair" and batch[2].Name == "Blue Cap")
        local many = {}
        for i = 1, 101 do many[i] = i end
        assert(not pcall(aes.GetBatchItemDetailsAsync, aes, many, Enum.AvatarItemType.Asset))
        -- Searches filter, sort and page.
        local function names(pages)
            local out = {}
            for _, item in pages:GetCurrentPage() do table.insert(out, item.Name) end
            return table.concat(out, ",")
        end
        local params = CatalogSearchParams.new()
        params.AssetTypes = { Enum.AvatarAssetType.Hat }
        assert(names(aes:SearchCatalogAsync(params)) == "Red Cap", "off sale left out")
        params.IncludeOffSale = true
        params.SortType = Enum.CatalogSortType.PriceLowToHigh
        assert(names(aes:SearchCatalog(params)) == "Blue Cap,Red Cap")
        params.SortType = Enum.CatalogSortType.MostFavorited
        assert(names(aes:SearchCatalogAsync(params)) == "Blue Cap,Red Cap")
        params.SearchKeyword = "CAP"
        params.CreatorName = "roblox"
        assert(names(aes:SearchCatalogAsync(params)) == "Red Cap")
        local all = CatalogSearchParams.new()
        all.Limit = 10
        all.MaxPrice = 90
        local found = aes:SearchCatalogAsync(all)
        assert(names(found) == "Red Cap,Spiky Hair,Rogue" and found.IsFinished)
        all.SalesTypeFilter = Enum.SalesTypeFilter.Collectibles
        assert(names(aes:SearchCatalogAsync(all)) == "Spiky Hair")
        all.SalesTypeFilter = Enum.SalesTypeFilter.TimedOptions
        assert(names(aes:SearchCatalogAsync(all)) == "")
        local featured = CatalogSearchParams.new()
        featured.CategoryFilter = Enum.CatalogCategoryFilter.Featured
        assert(names(aes:SearchCatalogAsync(featured)) == "Spiky Hair")
        local bundles = CatalogSearchParams.new()
        bundles.BundleTypes = { Enum.BundleType.BodyParts }
        bundles.Limit = 1
        local pages = aes:SearchCatalogAsync(bundles)
        assert(names(pages) == "Knight" and not pages.IsFinished)
        pages:AdvanceToNextPageAsync()
        assert(names(pages) == "Rogue" and pages.IsFinished)
        assert(not pcall(pages.AdvanceToNextPageAsync, pages))
        assert(not pcall(aes.SearchCatalogAsync, aes, {}))
        assert(names(aes:GetBundlesByAssetIdAsync(12)) == "Knight")
        assert(names(aes:GetBundlesByAssetIdAsync(10, 25)) == "")
        assert(not pcall(aes.GetBundlesByAssetIdAsync, aes, 12, 7))
        -- Recommendations: the context item's list, else others of its type.
        local recs = aes:GetRecommendedAssetsAsync(Enum.AvatarAssetType.Hat, 10)
        assert(#recs == 1 and recs[1].Item.AssetId == 12 and recs[1].Item.Name == "Spiky Hair")
        assert(recs[1].Product.IsFree and recs[1].Product.IsForSale and recs[1].Creator.CreatorType == "User")
        recs = aes:GetRecommendedAssets(Enum.AvatarAssetType.Hat)
        assert(#recs == 2 and recs[2].Item.AssetId == 11 and recs[2].Product.IsForSale == false)
        recs = aes:GetRecommendedBundlesAsync(10)
        assert(#recs == 1 and recs[1].Id == 20 and recs[1].Product.Type == "Bundle" and recs[1].Product.PriceInRobux == 80)
        assert(#aes:GetRecommendedBundles(999) == 0)
        -- Avatar rules are Roblox's platform rules unless a fixture replaces fields.
        local rules = aes:GetAvatarRulesAsync()
        assert(rules.MinimumDeltaEBodyColorDifference == 11.4 and rules.Scales.Height.Max == 1.05)
        assert(#rules.BodyColorsPalette == 75 and rules.BodyColorsPalette[1].Name == "Dirt brown")
        assert(rules.DefaultClothingAssetLists.DefaultShirtAssetIds[1] == 855776103)
        local hats
        for _, w in rules.WearableAssetTypes do if w.Name == "Hat" then hats = w end end
        assert(hats.Id == 8 and hats.MaxNumber == 3)
        headless.platformAvatarRules = { EmotesEnabledForUser = false }
        assert(aes:GetAvatarRules().EmotesEnabledForUser == false and aes:GetAvatarRules().BundlesEnabledForUser == true)
        headless.platformAvatarRules = nil
        -- Default clothing goes on a description whose torso and legs look alike.
        local desc = Instance.new("HumanoidDescription")
        desc.TorsoColor, desc.LeftLegColor, desc.RightLegColor = Color3.new(1, 1, 1), Color3.new(1, 1, 1), Color3.new(0, 0, 0)
        local dressed = aes:CheckApplyDefaultClothingAsync(desc)
        assert(dressed ~= desc and dressed.Shirt == 855776103 and dressed.Pants == 855783877 and desc.Shirt == 0)
        desc.LeftLegColor = Color3.new(0, 0, 0)
        assert(aes:CheckApplyDefaultClothing(desc) == nil)
        desc.HeightScale, desc.HeadScale, desc.HatAccessory = 2, 0.5, "1,2,3,4"
        desc.LeftLegColor = Color3.new(1, 1, 1)
        desc:SetAccessories({
            { AccessoryType = Enum.AccessoryType.Shirt, AssetId = 5, IsLayered = true, Order = 2 },
            { AccessoryType = Enum.AccessoryType.Shirt, AssetId = 6, IsLayered = true, Order = 1 },
        }, false)
        local fit = aes:ConformToAvatarRulesAsync(desc)
        local function near(x, y) return math.abs(x - y) < 1e-6 end
        assert(near(fit.HeightScale, 1.05) and near(fit.HeadScale, 0.95) and fit.HatAccessory == "1,2,3")
        local layered = fit:GetAccessories(false)
        assert(#layered == 1 and layered[1].AssetId == 6 and fit.Shirt == 855776103 and desc.HeightScale == 2)
        assert(aes:ConformToAvatarRules(fit).HatAccessory == "1,2,3")
        assert(not pcall(aes.ConformToAvatarRulesAsync, aes, workspace))
        headless.avatarEditorUnavailable = true
        assert(not pcall(aes.GetAvatarRulesAsync, aes))
        headless.avatarEditorUnavailable = nil
        -- Outfit details come from the outfits fixture.
        headless.outfits = {
            [100] = { Owner = a.UserId, Name = "Beach", Shirt = 31, HatAccessory = "10", HeightScale = 1.05 },
            [101] = { Owner = a.UserId, Name = "Bundle Look", Source = "Purchased" },
            [102] = { Owner = b.UserId, Name = "Theirs" },
        }
        local outfit = aes:GetOutfitDetailsAsync(100)
        assert(outfit.Name == "Beach" and outfit.IsEditable and outfit.OutfitType == "Avatar" and outfit.PlayerAvatarType == "R15")
        assert(near(outfit.Scale.Height, 1.05) and typeof(outfit.BodyColors.TorsoColor) == "Color3")
        assert(#outfit.Assets == 2 and outfit.Assets[1].Name == "Red Cap" and outfit.Assets[1].AssetType.Id == 8)
        assert(outfit.Assets[2].AssetType.Name == "Shirt" and outfit.Assets[2].Id == 31)
        assert(aes:GetOutfitDetails(101).IsEditable == false)
        assert(not pcall(aes.GetOutfitDetailsAsync, aes, 5))
        -- The player's own data and prompts only work on clients.
        assert(not pcall(aes.GetInventoryAsync, aes, { Enum.AvatarAssetType.Hat }))
        assert(not pcall(aes.PromptSaveAvatar, aes, desc, Enum.HumanoidRigType.R15))
        headless.inventories = { [a.UserId] = {
            { AssetId = 10, AssetType = "Hat", Name = "Red Cap", Created = "2024-05-01T10:00:00Z" },
            { AssetId = 30, AssetType = "Shirt", Name = "Tee" },
        } }
        headless.headShapes = { [a.UserId] = { "Blockhead" } }
        headless.favorites = { [a.UserId] = { Asset = { 11 } } }
        headless.avatarPrompt = function(player, prompt, details)
            if prompt == "CreateOutfit" then
                return details.outfitType == Enum.OutfitType.Makeup and "OutfitLimitReached" or true, "Party"
            elseif prompt == "RenameOutfit" then
                return true, "Holiday"
            end
            return player == a
        end
        local r = headless.client(a, [[
            local aes = game:GetService("AvatarEditorService")
            local out = {}
            -- Reads need inventory access first.
            out.denied = not pcall(aes.GetInventoryAsync, aes, { Enum.AvatarAssetType.Hat })
            local results = {}
            for _, name in { "PromptAllowInventoryReadAccessCompleted", "PromptSaveAvatarCompleted",
                "PromptCreateOutfitCompleted", "PromptDeleteOutfitCompleted", "PromptRenameOutfitCompleted",
                "PromptUpdateOutfitCompleted", "PromptSetFavoriteCompleted" } do
                aes[name]:Connect(function(...) table.insert(results, { name, ... }) end)
            end
            aes:PromptAllowInventoryReadAccess()
            out.immediate = #results
            task.wait()
            out.access = results[1][2]
            local inv = aes:GetInventoryAsync({ Enum.AvatarAssetType.Hat, Enum.AvatarAssetType.Shirt })
            local page = inv:GetCurrentPage()
            out.inventory = #page .. ":" .. page[1].Name .. ":" .. page[1].Created .. ":" .. page[2].AssetType
            out.created = page[1].CreatedTime.UnixTimestamp
            out.hats = #aes:GetInventory({ Enum.AvatarAssetType.Hat }):GetCurrentPage()
            out.favorite = { aes:GetFavoriteAsync(11, Enum.AvatarItemType.Asset), aes:GetFavorite(10, Enum.AvatarItemType.Asset) }
            out.shapes = aes:GetHeadShapesAsync()[1]
            local function outfits(...)
                local list = {}
                for _, o in aes:GetOutfitsAsync(...):GetCurrentPage() do table.insert(list, o.Name) end
                return table.concat(list, ",")
            end
            out.outfits = outfits()
            out.created = outfits(Enum.OutfitSource.Created)
            out.purchased = outfits(Enum.OutfitSource.Purchased, Enum.OutfitType.All)
            out.owned = aes:GetItemDetailsAsync(10, Enum.AvatarItemType.Asset).Owned
            -- Prompts.
            local desc = Instance.new("HumanoidDescription")
            desc.Shirt = 30
            aes:PromptSaveAvatar(desc, Enum.HumanoidRigType.R6)
            aes:PromptCreateOutfit(desc, Enum.HumanoidRigType.R15)
            aes:PromptCreateOutfit(desc, Enum.HumanoidRigType.R15, {}, Enum.OutfitType.Makeup)
            out.badOptions = not pcall(aes.PromptCreateOutfit, aes, desc, Enum.HumanoidRigType.R15, { x = 1 })
            out.badType = not pcall(aes.PromptCreateOutfit, aes, desc, Enum.HumanoidRigType.R15, nil, Enum.OutfitType.Shoes)
            aes:PromptRenameOutfit(100)
            aes:PromptDeleteOutfit(102)
            aes:PromptUpdateOutfit(100, desc, Enum.HumanoidRigType.R6)
            aes:PromptSetFavorite(10, Enum.AvatarItemType.Asset, true)
            aes:PromptSetFavorite(11, Enum.AvatarItemType.Asset, false)
            task.wait()
            out.results = {}
            for i = 2, #results do
                local row = results[i]
                table.insert(out.results, row[1]:gsub("^Prompt", ""):gsub("Completed$", "") .. "=" .. row[2].Name
                    .. (if typeof(row[3]) == "EnumItem" then "/" .. row[3].Name else ""))
            end
            out.savedArg = results[2][3] == desc
            out.favorites = { aes:GetFavoriteAsync(10, Enum.AvatarItemType.Asset), aes:GetFavoriteAsync(11, Enum.AvatarItemType.Asset) }
            out.after = outfits()
            return out
        ]])
        assert(r.denied and r.immediate == 0 and r.access == Enum.AvatarPromptResult.Success)
        assert(r.inventory == "2:Red Cap:2024-05-01T10:00:00Z:Shirt", r.inventory)
        assert(r.hats == 1 and r.favorite[1] == true and r.favorite[2] == false and r.shapes == "Blockhead")
        assert(r.outfits == "Bundle Look,Beach" and r.created == "Beach" and r.purchased == "Bundle Look", r.outfits)
        assert(r.owned == true and r.badOptions and r.badType and r.savedArg)
        assert(table.concat(r.results, " ") == "SaveAvatar=Success CreateOutfit=Success CreateOutfit=Failed/OutfitLimitReached "
            .. "RenameOutfit=Success DeleteOutfit=Failed UpdateOutfit=Success SetFavorite=Success SetFavorite=Success",
            table.concat(r.results, " "))
        assert(r.favorites[1] == true and r.favorites[2] == false)
        assert(r.after == "Party,Bundle Look,Holiday", r.after)
        -- Accepted prompts changed the fixtures.
        assert(headless.outfits[103].Name == "Party" and headless.outfits[103].Owner == a.UserId and headless.outfits[102])
        assert(headless.outfits[100].Description.Shirt == 30 and headless.outfits[100].PlayerAvatarType == "R6")
        assert(headless.outfits[100].Name == "Holiday" and aes:GetOutfitDetailsAsync(100).Assets[1].Id == 30)
        local saved = game.Players:GetHumanoidDescriptionFromUserIdAsync(a.UserId)
        assert(saved.Shirt == 30)
        local prompts = {}
        for _, p in headless.avatarPrompts do table.insert(prompts, p.prompt) end
        assert(#prompts == 9 and prompts[1] == "AllowInventoryReadAccess" and headless.avatarPrompts[2].player == a)
        assert(headless.avatarPrompts[2].rigType == Enum.HumanoidRigType.R6)
        -- A declined prompt leaves the other player without access.
        local declined = headless.client(b, [[
            local aes = game:GetService("AvatarEditorService")
            aes:PromptAllowInventoryReadAccess()
            local result = aes.PromptAllowInventoryReadAccessCompleted:Wait()
            return { result, pcall(aes.GetOutfitsAsync, aes) }
        ]])
        assert(declined[1] == Enum.AvatarPromptResult.PermissionDenied and declined[2] == false)
        -- Catalog endpoints share a limit of 100 requests a second.
        task.wait(1.1)
        local ok, done = 0, 0
        for _ = 1, 101 do
            task.spawn(function()
                if pcall(aes.GetBatchItemDetailsAsync, aes, {}, Enum.AvatarItemType.Asset) then ok += 1 end
                done += 1
            end)
        end
        repeat task.wait() until done == 101
        assert(ok == 100, ok)
        task.wait(1)
        assert(pcall(aes.GetItemDetailsAsync, aes, 10, Enum.AvatarItemType.Asset))
    "#,
        ],
        0,
    );
}
#[test]
fn particles_clear_and_billboards_measure_camera_distance() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local part = Instance.new("Part")
        part.Anchored, part.Position = true, Vector3.new(0, 0, -40)
        part.Parent = workspace
        -- Emitted particles live their Lifetime, and Clear removes them at once.
        local e = Instance.new("ParticleEmitter")
        e.Rate, e.Lifetime = 0, NumberRange.new(1)
        e.Parent = part
        e:Emit(10)
        assert(headless.particles(e) == 10)
        task.wait(0.5)
        assert(headless.particles(e) == 10)
        task.wait(0.6)
        assert(headless.particles(e) == 0, "expired")
        e:Emit()
        assert(headless.particles(e) == 16, "16 by default")
        e:Clear()
        assert(headless.particles(e) == 0)
        assert(not pcall(e.Emit, e, "x"))
        -- An enabled emitter emits Rate a second, aging at its TimeScale.
        e.Rate, e.Lifetime = 20, NumberRange.new(2)
        task.wait(3)
        local n = headless.particles(e)
        assert(n >= 38 and n <= 40, n)
        e:Clear()
        assert(headless.particles(e) == 0)
        task.wait(0.5)
        assert(headless.particles(e) >= 9, "keeps emitting")
        e.TimeScale = 0
        local frozen = headless.particles(e)
        task.wait(1)
        assert(headless.particles(e) == frozen, "frozen")
        e.TimeScale, e.Enabled = 1, false
        task.wait(2.1)
        assert(headless.particles(e) == 0)
        -- Emitters outside the Workspace hold no particles.
        local loose = Instance.new("ParticleEmitter")
        loose:Emit(3)
        assert(headless.particles(loose) == 0)
        e:Emit(4)
        part.Parent = nil
        task.wait()
        assert(headless.particles(e) == 0)
        part.Parent = workspace
        -- LocalTransparencyModifier is a local number.
        assert(e.LocalTransparencyModifier == 0)
        e.LocalTransparencyModifier = 0.5
        assert(e.LocalTransparencyModifier == 0.5)
        e.LocalTransparencyModifier = "x"
        assert(e.LocalTransparencyModifier == 0)
        e.LocalTransparencyModifier = 0.5
        local placed = Instance.new("ParticleEmitter")
        placed.Rate, placed.Lifetime = 10, NumberRange.new(5)
        local model = Instance.new("Model")
        local holder = Instance.new("Part")
        holder.Anchored = true
        holder.Parent = model
        placed.Parent = holder
        model.Parent = workspace
        task.wait(1)
        n = headless.particles(placed)
        assert(n >= 9 and n <= 10, "seen when its model joins the Workspace " .. n)
        -- A billboard measures its distance from the camera to its adornee.
        local bb = Instance.new("BillboardGui")
        assert(bb.DistanceStep == 0 and bb.CurrentDistance == 0)
        bb.Name = "Tag"
        bb.Adornee = part
        bb.Parent = part
        local r = headless.client(p, [[
            local cam = workspace.CurrentCamera
            cam.CameraType = Enum.CameraType.Scriptable
            cam.CFrame = CFrame.new(0, 0, 0)
            local bb = workspace:FindFirstChildOfClass("Part"):WaitForChild("Tag")
            local out = { exact = bb.CurrentDistance }
            local hits = 0
            bb:GetPropertyChangedSignal("CurrentDistance"):Connect(function() hits += 1 end)
            cam.CFrame = CFrame.new(0, 0, -3)
            task.wait(0.1)
            out.unstepped = hits
            bb.DistanceStep = 10
            out.stepped = bb.CurrentDistance
            cam.CFrame = CFrame.new(0, 0, -12)
            task.wait(0.1)
            out.moved = { hits, bb.CurrentDistance }
            cam.CFrame = CFrame.new(0, 0, -14)
            task.wait(0.1)
            out.within = hits
            return out
        ]])
        assert(math.abs(r.exact - 40) < 1e-3 and r.unstepped == 0, r.exact)
        assert(r.stepped == 30 and r.moved[1] == 1 and r.moved[2] == 20 and r.within == 1)
        assert(not pcall(function() bb.Size = "x" end))
    "#,
        ],
        0,
    );
}
#[test]
fn beam_texture_offsets_and_trail_segments() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        -- A beam's texture cycle runs back by TextureSpeed and SetTextureOffset sets it.
        local part = Instance.new("Part")
        part.Anchored = true
        part.Parent = workspace
        local a0, a1 = Instance.new("Attachment"), Instance.new("Attachment")
        a1.Position = Vector3.new(0, 1, 0)
        a0.Parent, a1.Parent = part, part
        local beam = Instance.new("Beam")
        beam.Attachment0, beam.Attachment1 = a0, a1
        beam.TextureSpeed = 0.5
        beam.Parent = part
        local function near(a, b) return math.abs(a - b) < 1e-6 end
        assert(near(headless.textureOffset(beam), 0))
        beam:SetTextureOffset(0.25)
        assert(near(headless.textureOffset(beam), 0), "no texture, no cycle")
        beam.Texture = "rbxassetid://1"
        beam:SetTextureOffset(0.25)
        assert(near(headless.textureOffset(beam), 0.25))
        task.wait(0.5)
        assert(math.abs(headless.textureOffset(beam) - 0) < 0.02, headless.textureOffset(beam))
        beam.TextureSpeed = 0
        local held = headless.textureOffset(beam)
        task.wait(0.3)
        assert(near(headless.textureOffset(beam), held), "a speed change keeps the offset")
        beam:SetTextureOffset(1.75)
        assert(near(headless.textureOffset(beam), 0.75), "wraps at 1")
        beam:SetTextureOffset()
        assert(near(headless.textureOffset(beam), 0))
        assert(not pcall(beam.SetTextureOffset, beam, "x"))
        -- A moving trail draws segments that live their Lifetime.
        local mover = Instance.new("Part")
        mover.Anchored = true
        mover.Parent = workspace
        local t0, t1 = Instance.new("Attachment"), Instance.new("Attachment")
        t1.Position = Vector3.new(0, 2, 0)
        t0.Parent, t1.Parent = mover, mover
        local trail = Instance.new("Trail")
        trail.Lifetime = 1
        trail.Attachment0, trail.Attachment1 = t0, t1
        trail.Parent = mover
        for i = 1, 10 do
            mover.Position = Vector3.new(i, 0, 0)
            task.wait(0.05)
        end
        local n, length = headless.trailSegments(trail)
        assert(n >= 9 and n <= 10 and math.abs(length - n) < 1e-6, n)
        -- Standing still adds none, and they expire.
        task.wait(1.1)
        assert(headless.trailSegments(trail) == 0, "expired")
        -- Moves under MinLength wait until the attachments have gone far enough.
        trail.MinLength = 0.5
        for i = 1, 10 do
            mover.Position = Vector3.new(10 + i * 0.2, 0, 0)
            task.wait(0.05)
        end
        n, length = headless.trailSegments(trail)
        assert(n >= 3 and n <= 4 and length >= 1.5, n)
        -- Clear removes them at once and the trail keeps drawing.
        trail:Clear()
        assert(headless.trailSegments(trail) == 0)
        trail.MinLength = 0.1
        mover.Position += Vector3.new(1, 0, 0)
        task.wait(0.05)
        assert(headless.trailSegments(trail) == 1, "keeps drawing")
        -- MaxLength erases the oldest; a new attachment removes them all.
        trail.MaxLength = 3.5
        for i = 1, 6 do
            mover.Position += Vector3.new(1, 0, 0)
            task.wait(0.05)
        end
        n, length = headless.trailSegments(trail)
        assert(n == 3 and length <= 3.5, n)
        trail.Attachment1 = a1
        task.wait(0.05)
        assert(headless.trailSegments(trail) == 0, "attachment changed")
        -- A disabled trail or one outside the Workspace draws nothing new.
        trail.Attachment1 = t1
        trail.Enabled = false
        for i = 1, 3 do
            mover.Position += Vector3.new(1, 0, 0)
            task.wait(0.05)
        end
        assert(headless.trailSegments(trail) == 0, "disabled")
        trail.Enabled = true
        mover.Parent = nil
        task.wait(0.05)
        mover.Position += Vector3.new(1, 0, 0)
        task.wait(0.05)
        assert(headless.trailSegments(trail) == 0, "outside the Workspace")
        mover.Parent = workspace
        task.wait(0.05)
        mover.Position += Vector3.new(1, 0, 0)
        task.wait(0.05)
        assert(headless.trailSegments(trail) == 1, "draws again")
        "#,
        ],
        0,
    );
}
#[test]
fn voice_lookups_come_from_fixtures() {
    run(
        &[
            "--empty",
            "--clients",
            "2",
            "-e",
            r#"
        local a, b = table.unpack(game.Players:GetPlayers())
        local voice = game:GetService("VoiceChatService")
        headless.voice = { [a.UserId] = true }
        assert(voice:IsVoiceEnabledForUserIdAsync(a.UserId) == true)
        assert(voice:IsVoiceEnabledForUserIdAsync(b.UserId) == false)
        assert(not pcall(voice.IsVoiceEnabledForUserIdAsync, voice, 999))
        -- A client may only ask about its LocalPlayer.
        local r = headless.client(a, [[
            local v = game:GetService("VoiceChatService")
            local me = game.Players.LocalPlayer
            local other = me.UserId == ]] .. a.UserId .. [[ and ]] .. b.UserId .. [[ or 0
            return { v:IsVoiceEnabledForUserIdAsync(me.UserId), pcall(v.IsVoiceEnabledForUserIdAsync, v, other),
                pcall(v.GetChatGroupsAsync, v, { me }) }
        ]])
        assert(r[1] == true and r[2] == false and r[3] == false)
        -- Chat groups need a Team Test, as in Studio, and come back sorted per player.
        assert(not pcall(voice.GetChatGroupsAsync, voice, { a, b }))
        headless.studio = false
        headless.chatGroups = { [a.UserId] = { "red", "blue" }, [b.UserId] = { "blue" } }
        local groups = voice:GetChatGroupsAsync({ a, b })
        assert(#groups == 2 and groups[1][1] == "blue" and groups[1][2] == "red" and groups[2][1] == "blue")
        assert(not pcall(voice.GetChatGroupsAsync, voice, { workspace }))
        assert(#headless.voiceLookups == 4)
        headless.voiceUnavailable = true
        assert(not pcall(voice.IsVoiceEnabledForUserIdAsync, voice, a.UserId))
    "#,
        ],
        0,
    );
}
#[test]
fn gamepads_navigate_gui_selection_within_groups() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local function client(code) return headless.client(p, code) end
        assert(client([[
            local input = game:GetService("UserInputService")
            assert(#input:GetNavigationGamepads() == 0 and input:IsNavigationGamepad(Enum.UserInputType.Gamepad1))
            assert(not input:GamepadSupports(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonA))
            assert(#input:GetSupportedGamepadKeyCodes(Enum.UserInputType.Gamepad1) == 0 and input:GetImageForKeyCode(Enum.KeyCode.ButtonA) == "")
            assert(not pcall(input.SetNavigationGamepad, input, Enum.UserInputType.Keyboard, true))
            return true
        ]]))
        headless.gamepad(p, Enum.UserInputType.Gamepad1, true)
        headless.gamepad(p, Enum.UserInputType.Gamepad2, true)
        headless.keyCodeImages = { ButtonA = "rbxassetid://123" }
        assert(client([[
            local input = game:GetService("UserInputService")
            local pads = input:GetNavigationGamepads()
            assert(#pads == 2 and pads[1] == Enum.UserInputType.Gamepad1)
            input:SetNavigationGamepad(Enum.UserInputType.Gamepad2, false)
            assert(not input:IsNavigationGamepad(Enum.UserInputType.Gamepad2) and #input:GetNavigationGamepads() == 1)
            assert(input:GamepadSupports(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonA) and not input:GamepadSupports(Enum.UserInputType.Gamepad1, Enum.KeyCode.E))
            assert(#input:GetSupportedGamepadKeyCodes(Enum.UserInputType.Gamepad1) == 18)
            assert(input:GetImageForKeyCode(Enum.KeyCode.ButtonA) == "rbxassetid://123")
            return true
        ]]))
        -- Selection: a 2x2 grid of buttons and a menu outside it.
        client([[
            local gs = game:GetService("GuiService")
            _G.log = {}
            local function log(text) table.insert(_G.log, text) end
            local gui = Instance.new("ScreenGui")
            gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            local grid = Instance.new("Frame")
            grid.Name, grid.Size, grid.Parent = "Grid", UDim2.fromOffset(400, 400), gui
            for i, at in { Vector2.new(0, 0), Vector2.new(200, 0), Vector2.new(0, 200), Vector2.new(200, 200) } do
                local b = Instance.new("TextButton")
                b.Name, b.Size, b.Position, b.SelectionOrder = "B" .. i, UDim2.fromOffset(100, 100), UDim2.fromOffset(at.X, at.Y), 5 - i
                b.Parent = grid
                b.SelectionGained:Connect(function() log("+" .. b.Name) end)
                b.SelectionLost:Connect(function() log("-" .. b.Name) end)
                b.Activated:Connect(function() log("activated " .. b.Name) end)
            end
            local side = Instance.new("TextButton")
            side.Name, side.Size, side.Position, side.Parent = "Side", UDim2.fromOffset(100, 100), UDim2.fromOffset(600, 0), gui
            grid.SelectionChanged:Connect(function(me, old, new) log(`grid {me} {old and old.Name} {new and new.Name}`) end)
            game:GetService("UserInputService").InputBegan:Connect(function(io, processed) log(`input {io.KeyCode.Name} {processed}`) end)
            _G.gui = gui
        ]])
        local function take()
            return client([[local s = table.concat(_G.log, ", ") table.clear(_G.log) return s]])
        end
        local function selected()
            return client([[local obj = game:GetService("GuiService").SelectedObject return obj and obj.Name]])
        end
        -- Select picks the smallest SelectionOrder.
        client([[game:GetService("GuiService"):Select(_G.gui.Grid)]])
        assert(selected() == "B4")
        local l = take()
        assert(l == "+B4, grid false nil B4", l)
        headless.key(p, Enum.KeyCode.DPadUp, true)
        assert(selected() == "B2")
        l = take()
        assert(l == "-B4, +B2, grid false B4 B2, input DPadUp true", l)
        headless.key(p, Enum.KeyCode.DPadLeft, true)
        assert(selected() == "B1")
        -- Outside a group, navigation reaches every selectable object.
        headless.key(p, Enum.KeyCode.DPadRight, true)
        headless.key(p, Enum.KeyCode.DPadRight, true)
        assert(selected() == "Side")
        -- A selection group keeps navigation inside it.
        client([[
            local gs = game:GetService("GuiService")
            gs:AddSelectionParent("grid", _G.gui.Grid)
            gs.SelectedObject = _G.gui.Grid.B2
        ]])
        headless.key(p, Enum.KeyCode.DPadRight, true)
        assert(selected() == "B2")
        -- NextSelection overrides the direction, and ButtonA activates the selection.
        client([[_G.gui.Grid.B2.NextSelectionRight = _G.gui.Side]])
        headless.key(p, Enum.KeyCode.DPadRight, true)
        assert(selected() == "Side")
        client([[
            local gs = game:GetService("GuiService")
            gs:RemoveSelectionGroup("grid")
            gs:AddSelectionTuple("pair", _G.gui.Grid.B3, _G.gui.Grid.B4)
            gs.SelectedObject = _G.gui.Grid.B3
        ]])
        headless.key(p, Enum.KeyCode.DPadUp, true)
        assert(selected() == "B3")
        headless.key(p, Enum.KeyCode.DPadRight, true)
        assert(selected() == "B4")
        take()
        headless.key(p, Enum.KeyCode.ButtonA, true)
        l = take()
        assert(l == "activated B4, input ButtonA true", l)
        -- A gamepad that may not navigate leaves the selection alone.
        headless.key(p, Enum.KeyCode.DPadLeft, true, Enum.UserInputType.Gamepad2)
        assert(selected() == "B4")
        client([[game:GetService("GuiService").SelectedObject = nil]])
        l = take()
        assert(l == "input DPadLeft false, -B4, grid false B4 nil", l)
        headless.key(p, Enum.KeyCode.DPadLeft, true)
        assert(take() == "input DPadLeft false")
    "#,
        ],
        0,
    );
}

#[test]
fn gui_service_settings_and_auto_select_follow_roblox() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local function client(code) return headless.client(p, code) end
        local gs = game:GetService("GuiService")
        -- Roblox's defaults, on the server and on a client.
        assert(gs.PreferredTextSize == Enum.PreferredTextSize.Medium and gs.PreferredTransparency == 1)
        assert(gs.ReducedMotionEnabled == false and gs.ViewportDisplaySize == Enum.DisplaySize.Medium)
        assert(gs.GuiNavigationEnabled and gs.AutoSelectGuiEnabled and gs.CoreGuiNavigationEnabled and gs.TouchControlsEnabled)
        for _, key in { "PreferredTextSize", "PreferredTransparency", "ReducedMotionEnabled", "ViewportDisplaySize" } do
            local ok, err = pcall(function() gs[key] = gs[key] end)
            assert(not ok and err:find("read only"), err)
        end
        gs.TouchControlsEnabled = false
        assert(gs.TouchControlsEnabled == false)
        assert(not pcall(function() gs.SelectedObject = 1 end))
        -- headless.guiSettings changes a player's settings and fires their change signals.
        client([[
            local gs = game:GetService("GuiService")
            _G.changes = {}
            gs:GetPropertyChangedSignal("PreferredTextSize"):Connect(function() table.insert(_G.changes, gs.PreferredTextSize.Name) end)
            gs.Changed:Connect(function(key) table.insert(_G.changes, key) end)
        ]])
        headless.guiSettings(p, { PreferredTextSize = Enum.PreferredTextSize.Largest, ReducedMotionEnabled = true, PreferredTransparency = 0.25 })
        headless.guiSettings(p, { ReducedMotionEnabled = true })
        assert(client([[
            local gs = game:GetService("GuiService")
            table.sort(_G.changes)
            return gs.PreferredTextSize == Enum.PreferredTextSize.Largest and gs.ReducedMotionEnabled and gs.PreferredTransparency == 0.25
                and table.concat(_G.changes, ",") == "Largest,PreferredTextSize,PreferredTransparency,ReducedMotionEnabled"
        ]]))
        assert(gs.PreferredTextSize == Enum.PreferredTextSize.Medium)
        assert(not pcall(headless.guiSettings, p, { PreferredTransparency = 2 }))
        assert(not pcall(headless.guiSettings, p, { ViewportDisplaySize = Enum.PreferredTextSize.Large }))
        assert(not pcall(headless.guiSettings, p, { SelectedObject = 1 }))
        -- Select or Backslash enters navigation at the lowest SelectionOrder and leaves it.
        client([[
            local gui = Instance.new("ScreenGui")
            gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            for i = 1, 2 do
                local b = Instance.new("TextButton")
                b.Name, b.SelectionOrder, b.Parent = "B" .. i, 3 - i, gui
            end
            _G.processed = {}
            game:GetService("UserInputService").InputBegan:Connect(function(io, processed) table.insert(_G.processed, processed) end)
        ]])
        local function selected()
            return client([[local obj = game:GetService("GuiService").SelectedObject return obj and obj.Name]])
        end
        headless.key(p, Enum.KeyCode.ButtonSelect, true)
        assert(selected() == "B2")
        headless.key(p, Enum.KeyCode.BackSlash, true)
        assert(selected() == nil)
        headless.key(p, Enum.KeyCode.BackSlash, true)
        assert(selected() == "B2")
        -- The key presses that change the selection are processed.
        assert(client([[return #_G.processed == 3 and _G.processed[1] and _G.processed[2] and _G.processed[3] ]]))
        -- Without AutoSelectGuiEnabled, or with navigation off, nothing is selected.
        client([[
            local gs = game:GetService("GuiService")
            gs.SelectedObject = nil
            gs.AutoSelectGuiEnabled = false
        ]])
        headless.key(p, Enum.KeyCode.ButtonSelect, true)
        assert(selected() == nil)
        client([[
            local gs = game:GetService("GuiService")
            gs.AutoSelectGuiEnabled = true
            gs.GuiNavigationEnabled = false
            gs.SelectedObject = gs.Parent.Players.LocalPlayer.PlayerGui.ScreenGui.B1
        ]])
        headless.key(p, Enum.KeyCode.BackSlash, true)
        headless.key(p, Enum.KeyCode.DPadDown, true)
        assert(selected() == "B1")
    "#,
        ],
        0,
    );
}

#[test]
fn text_objects_report_rendered_text_bounds_and_fonts() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local V2 = Vector2.new
        -- Values from Roblox Studio for labels that are not rendered.
        local label = Instance.new("TextLabel")
        label.Text = "Hello <b>there</b>"
        assert(label.ContentText == "Hello <b>there</b>" and label.LocalizedText == label.Text)
        assert(label.Font == Enum.Font.Legacy and label.OpenTypeFeaturesError == "")
        assert(label.TextBounds == V2(0, 0) and label.TextFits == false)
        label.RichText = true
        assert(label.ContentText == "Hello there" and label.LocalizedText == "Hello <b>there</b>")
        label.Text = 'a &lt; b &amp; c<br/>d<!-- note --><font color="\35FF0000">e</font>'
        assert(label.ContentText == "a < b & c\nde", label.ContentText)
        label.Font = Enum.Font.GothamBold
        assert(label.FontFace == Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold) and label.Font == Enum.Font.GothamBold)
        label.FontFace = Font.new("rbxasset://fonts/families/Arimo.json")
        assert(label.Font == Enum.Font.Arimo)
        label.FontFace = Font.new("rbxassetid://12187365364")
        assert(label.Font == Enum.Font.Unknown)
        label.Font = "Code"
        assert(label.Font == Enum.Font.Code)
        local box = Instance.new("TextBox")
        assert(box.CursorPosition == 1 and box.SelectionStart == -1 and box.ContentText == "TextBox")
        box.CursorPosition, box.SelectionStart = 3, 1
        assert(box.CursorPosition == 3 and box.SelectionStart == 1)
        local button = Instance.new("TextButton")
        assert(button.ContentText == "Button" and button.TextBounds == V2(0, 0))
        for _, key in { "TextBounds", "TextFits", "ContentText", "LocalizedText", "OpenTypeFeaturesError" } do
            local ok, err = pcall(function() label[key] = label[key] end)
            assert(not ok and err:find(`Unable to assign property {key}. Property is read only`), err)
        end

        -- Under a PlayerGui, bounds come from the text size estimate.
        local p = game.Players:GetPlayers()[1]
        local gui = Instance.new("ScreenGui")
        gui.Parent = headless.create("PlayerGui", p)
        local shown = Instance.new("TextLabel")
        shown.Size = UDim2.fromOffset(200, 50)
        shown.TextSize = 20
        shown.Text = "Hello"
        shown.Parent = gui
        local small = shown.TextBounds
        assert(small.Y == 20 and small.X > 0 and small.X < 200 and shown.TextFits)
        shown.Text = string.rep("x", 40)
        assert(shown.TextBounds.X > 200 and not shown.TextFits)
        shown.TextWrapped = true
        assert(shown.TextBounds.X <= 200 and shown.TextBounds.Y > 20)
        shown.TextScaled = true
        assert(shown.TextFits and shown.TextBounds.X <= 200 and shown.TextBounds.Y <= 50)
        shown.TextScaled, shown.TextWrapped = false, false
        shown.Text = "a\nbb"
        assert(shown.TextBounds.Y == 40)

        -- On a client, AutoLocalize translates the text for the player's locale.
        local t = Instance.new("LocalizationTable")
        t:SetEntries({ { Key = "play", Source = "Play", Context = "", Values = { es = "Jugar" } } })
        t.Parent = game:GetService("LocalizationService")
        headless.sync()
        assert(headless.client(p, [[
            local me = game.Players.LocalPlayer
            me.LocaleId = "es-es"
            local screen = Instance.new("ScreenGui")
            screen.Parent = me:WaitForChild("PlayerGui")
            local l = Instance.new("TextLabel")
            l.Text = "Play"
            l.Parent = screen
            local translated = l.LocalizedText == "Jugar" and l.ContentText == "Jugar"
            screen.AutoLocalize = false
            return translated and l.LocalizedText == "Play"
        ]]))
        -- The server does not translate.
        local copy = Instance.new("TextLabel")
        copy.Text = "Play"
        copy.Parent = gui
        assert(copy.LocalizedText == "Play")
    "#,
        ],
        0,
    );
}

#[test]
fn screen_orientation_mouse_icon_and_on_screen_keyboard() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local function client(code) return headless.client(p, code) end
        -- The mouse icon is one asset URI, read as a string or as Content.
        assert(client([[
            local input = game:GetService("UserInputService")
            assert(input.MouseIcon == "" and input.MouseIconContent == Content.none)
            local seen = 0
            input:GetPropertyChangedSignal("MouseIconContent"):Connect(function() seen += 1 end)
            input.MouseIcon = "rbxassetid://163023520"
            assert(input.MouseIconContent.Uri == "rbxassetid://163023520" and seen == 1)
            input.MouseIconContent = Content.fromUri("rbxassetid://7")
            assert(input.MouseIcon == "rbxassetid://7")
            input.MouseIconContent = Content.none
            assert(input.MouseIcon == "")
            input.MouseIcon = 7
            assert(input.MouseIcon == "7")
            return true
        ]]))
        -- A focused TextBox shows no on-screen keyboard where there is a keyboard.
        client([[
            local gui = Instance.new("ScreenGui")
            gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            local box = Instance.new("TextBox")
            box.Parent = gui
            _G.box, _G.log = box, {}
            box.ReturnPressedFromOnScreenKeyboard:Connect(function() table.insert(_G.log, "return") end)
            box.FocusLost:Connect(function(enter) table.insert(_G.log, "lost " .. tostring(enter)) end)
            local input = game:GetService("UserInputService")
            input:GetPropertyChangedSignal("OnScreenKeyboardVisible"):Connect(function() table.insert(_G.log, "visible " .. tostring(input.OnScreenKeyboardVisible)) end)
            box:CaptureFocus()
            assert(not input.OnScreenKeyboardVisible and input.OnScreenKeyboardSize == Vector2.zero)
            box:ReleaseFocus()
            for _, key in { "OnScreenKeyboardVisible", "OnScreenKeyboardSize", "OnScreenKeyboardPosition" } do
                assert(not pcall(function() input[key] = input[key] end))
            end
        ]])
        -- On a touch screen without a keyboard it covers the bottom of the screen.
        assert(client([[
            local input = game:GetService("UserInputService")
            input.TouchEnabled, input.KeyboardEnabled = true, false
            _G.box:CaptureFocus()
            return input.OnScreenKeyboardVisible and input.OnScreenKeyboardSize == Vector2.new(1280, 288)
                and input.OnScreenKeyboardPosition == Vector2.new(0, 432)
        ]]))
        headless.key(p, Enum.KeyCode.Return, true)
        local log = client([[
            local input = game:GetService("UserInputService")
            assert(not input.OnScreenKeyboardVisible and input.OnScreenKeyboardPosition == Vector2.zero)
            return table.concat(_G.log, ", ")
        ]])
        assert(log == "lost false, visible true, return, lost true, visible false", log)
        -- ScreenOrientation starts as StarterGui's; CurrentScreenOrientation is what shows.
        game:GetService("StarterGui").ScreenOrientation = Enum.ScreenOrientation.Sensor
        assert(client([[
            local gui = game.Players.LocalPlayer.PlayerGui
            _G.turns = 0
            gui:GetPropertyChangedSignal("CurrentScreenOrientation"):Connect(function() _G.turns += 1 end)
            assert(gui.CurrentScreenOrientation == Enum.ScreenOrientation.LandscapeLeft)
            gui.ScreenOrientation = "LandscapeRight"
            assert(gui.ScreenOrientation == Enum.ScreenOrientation.LandscapeRight)
            assert(gui.CurrentScreenOrientation == Enum.ScreenOrientation.LandscapeRight and _G.turns == 1)
            assert(not pcall(function() gui.ScreenOrientation = "Upside" end))
            assert(not pcall(function() gui.CurrentScreenOrientation = Enum.ScreenOrientation.Portrait end))
            return true
        ]]))
        headless.viewport = Vector2.new(720, 1280)
        task.wait()
        assert(client([[
            local gui = game.Players.LocalPlayer.PlayerGui
            return gui.CurrentScreenOrientation == Enum.ScreenOrientation.Portrait and _G.turns == 2
        ]]))
        local server = headless.create("PlayerGui")
        assert(server.ScreenOrientation == Enum.ScreenOrientation.Sensor and server.CurrentScreenOrientation == Enum.ScreenOrientation.Portrait)
    "#,
        ],
        0,
    );
}

#[test]
fn text_boxes_capture_and_release_focus_on_clients() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local function client(code) return headless.client(p, code) end
        client([[
            local input = game:GetService("UserInputService")
            local gui = Instance.new("ScreenGui")
            gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
            _G.log = {}
            local function log(text) table.insert(_G.log, text) end
            for _, name in { "a", "b" } do
                local box = Instance.new("TextBox")
                box.Name, box.Text, box.Parent = name, "typed " .. name, gui
                box.Focused:Connect(function() log("focus " .. name) end)
                box.FocusLost:Connect(function(enter, io) log(`lost {name} {enter} {io.UserInputType.Name}`) end)
            end
            gui.b.ClearTextOnFocus = false
            input.TextBoxFocused:Connect(function(box) log("uis+" .. box.Name) end)
            input.TextBoxFocusReleased:Connect(function(box) log("uis-" .. box.Name) end)
            input.InputBegan:Connect(function(io, processed) log(`key {io.KeyCode.Name} {processed}`) end)
            game:GetService("ContextActionService"):BindAction("jump", function() log("action") end, false, Enum.KeyCode.Space)
            _G.gui = gui
        ]])
        assert(client([[
            local input, gui = game:GetService("UserInputService"), _G.gui
            assert(input:GetFocusedTextBox() == nil and not gui.a:IsFocused())
            gui.a:CaptureFocus()
            assert(gui.a:IsFocused() and input:GetFocusedTextBox() == gui.a and gui.a.Text == "")
            gui.a:CaptureFocus()
            gui.b:CaptureFocus()
            assert(not gui.a:IsFocused() and gui.b:IsFocused() and gui.b.Text == "typed b")
            gui.a:ReleaseFocus()
            gui.b:ReleaseFocus(true)
            assert(input:GetFocusedTextBox() == nil)
            gui.a:CaptureFocus()
            return true
        ]]))
        headless.key(p, Enum.KeyCode.Space, true)
        headless.key(p, Enum.KeyCode.Return, true)
        headless.key(p, Enum.KeyCode.Space, true)
        local log = client([[return table.concat(_G.log, ", ")]])
        assert(log == "focus a, uis+a, lost a false None, uis-a, focus b, uis+b, lost b true None, uis-b, "
            .. "focus a, uis+a, key Space true, lost a true Keyboard, uis-a, key Return true, action, key Space true", log)
        -- The server has no focus to give.
        local box = Instance.new("TextBox")
        box.Parent = workspace
        box:CaptureFocus()
        assert(not box:IsFocused())
    "#,
        ],
        0,
    );
}

#[test]
fn proximity_prompts_hold_trigger_and_show_indicators_by_distance() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local function client(code) return headless.client(p, code) end
        client([[
            _G.log = {}
            local service = game:GetService("ProximityPromptService")
            local function log(text) table.insert(_G.log, text) end
            for _, key in { "PromptShown", "PromptHidden", "IndicatorShown", "IndicatorHidden", "PromptTriggered", "PromptTriggerEnded" } do
                service[key]:Connect(function(prompt, arg)
                    log(`{key} {prompt.Parent.Name}{if typeof(arg) == "EnumItem" then " " .. arg.Name else ""}`)
                end)
            end
            workspace.ChildAdded:Connect(function(part)
                local prompt = part:WaitForChild("ProximityPrompt")
                prompt.IndicatorShown:Connect(function() log(part.Name .. " indicator") end)
                prompt.Triggered:Connect(function(who) log(`{part.Name} triggered {who == game.Players.LocalPlayer}`) end)
            end)
        ]])
        local function clientLog()
            return client([[local s = table.concat(_G.log, ", ") table.clear(_G.log) return s]])
        end
        local log = {}
        local function serverLog()
            local s = table.concat(log, ", ")
            table.clear(log)
            return s
        end
        local root = p.Character:WaitForChild("HumanoidRootPart")
        local base = p.Character:GetPivot().Position
        local function at(offset, name, hold)
            local part = Instance.new("Part")
            part.Name, part.Anchored, part.CanCollide = name, true, false
            part.Position = base + offset
            local prompt = Instance.new("ProximityPrompt")
            prompt.MaxActivationDistance, prompt.HoldDuration = 10, hold
            prompt.Parent = part
            for _, key in { "Triggered", "TriggerEnded", "PromptButtonHoldBegan", "PromptButtonHoldEnded" } do
                prompt[key]:Connect(function(who)
                    assert(who == p)
                    table.insert(log, name .. " " .. key)
                end)
            end
            part.Parent = workspace
            return prompt
        end
        local service = game:GetService("ProximityPromptService")
        service.PromptTriggerEnded:Connect(function(prompt, who)
            assert(who == p)
            table.insert(log, "ended " .. prompt.Parent.Name)
        end)
        service.PromptShown:Connect(function() table.insert(log, "server shown") end)
        local near, far = at(Vector3.new(0, 0, 5), "Near", 0), at(Vector3.new(0, 0, 30), "Far", 1)
        far.MaxIndicatorDistance = 40
        task.wait(0.1)
        local l = clientLog()
        assert(l == "PromptShown Near Keyboard, Far indicator, IndicatorShown Far", l)
        -- A press without a hold triggers at once and ends on release, on both sides.
        headless.prompt(p, near)
        l = serverLog()
        assert(l == "Near Triggered, Near TriggerEnded, ended Near", l)
        l = clientLog()
        assert(l == "Near triggered true, PromptTriggered Near, PromptTriggerEnded Near", l)
        local ok, err = pcall(headless.prompt, p, far)
        assert(not ok and err:find("Out of range"), err)
        -- Walking up to Far activates it; Near shares the E key and is farther, so it hides.
        p.Character:PivotTo(p.Character:GetPivot() + Vector3.new(0, 0, 27))
        task.wait(0.1)
        l = clientLog()
        assert(l == "PromptHidden Near, IndicatorHidden Far, PromptShown Far Keyboard", l)
        -- A held prompt triggers after HoldDuration and ends when released.
        headless.prompt(p, far, true)
        task.wait(0.5)
        assert(serverLog() == "Far PromptButtonHoldBegan")
        task.wait(0.6)
        assert(serverLog() == "Far Triggered")
        headless.prompt(p, far, false)
        l = serverLog()
        assert(l == "Far PromptButtonHoldEnded, Far TriggerEnded, ended Far", l)
        -- A custom prompt UI on the client holds through InputHoldBegin; releasing early triggers nothing.
        client([[workspace.Far.ProximityPrompt:InputHoldBegin()]])
        task.wait(0.5)
        client([[workspace.Far.ProximityPrompt:InputHoldEnd()]])
        assert(serverLog() == "Far PromptButtonHoldBegan, Far PromptButtonHoldEnded")
        -- No player presses a prompt on the server.
        far:InputHoldBegin()
        task.wait(1.5)
        assert(serverLog() == "")
        -- AlwaysShow prompts show alongside the closest one.
        near.Exclusivity = Enum.ProximityPromptExclusivity.AlwaysShow
        near.MaxActivationDistance = 40
        task.wait(0.1)
        l = clientLog()
        assert(l == "Far triggered true, PromptTriggered Far, PromptTriggerEnded Far, PromptShown Near Keyboard", l)
        -- Hiding a held prompt releases it.
        client([[workspace.Far.ProximityPrompt:InputHoldBegin()]])
        client([[game:GetService("ProximityPromptService").Enabled = false]])
        task.wait(0.1)
        l = clientLog()
        assert(l == "PromptHidden Far, PromptHidden Near", l)
        l = serverLog()
        assert(l == "Far PromptButtonHoldBegan, Far PromptButtonHoldEnded", l)
    "#,
        ],
        0,
    );
}

#[test]
fn sound_listener_and_mixer_clock() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local sounds = game:GetService("SoundService")
        local Listener = Enum.ListenerType
        local kind, value = sounds:GetListener()
        assert(kind == Listener.Camera and value == nil)
        local part = Instance.new("Part")
        part.Parent = workspace
        sounds:SetListener(Listener.ObjectPosition, part)
        kind, value = sounds:GetListener()
        assert(kind == Listener.ObjectPosition and value == part)
        sounds:SetListener(Listener.CFrame, CFrame.new(1, 2, 3))
        kind, value = sounds:GetListener()
        assert(kind == Listener.CFrame and value == CFrame.new(1, 2, 3))
        assert(not pcall(sounds.SetListener, sounds, Listener.CFrame, part))
        assert(not pcall(sounds.SetListener, sounds, Listener.ObjectCFrame, CFrame.new()))
        assert(not pcall(sounds.SetListener, sounds, "Camera"))
        sounds:SetListener(Listener.Camera)
        assert(sounds:GetListener() == Listener.Camera and select(2, sounds:GetListener()) == nil)
        -- Each client keeps its own listener.
        sounds:SetListener(Listener.ObjectCFrame, part)
        local p = game.Players:GetPlayers()[1]
        assert(headless.client(p, [[return game:GetService("SoundService"):GetListener() == Enum.ListenerType.Camera]]))
        -- The mixer clock advances with the virtual clock.
        local before = sounds:GetMixerTime()
        task.wait(1)
        local elapsed = sounds:GetMixerTime() - before
        assert(math.abs(elapsed - 1) < 0.05, elapsed)
    "#,
        ],
        0,
    );
}

#[test]
fn tweens_pause_and_report_playback_state_and_sounds_play_on_the_clock() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local TweenService = game:GetService("TweenService")
        local P = Enum.PlaybackState
        local part = Instance.new("Part")
        part.Anchored = true
        part.Parent = workspace
        local info = TweenInfo.new(1, Enum.EasingStyle.Linear)
        local tween = TweenService:Create(part, info, { Transparency = 1 })
        assert(typeof(tween) == "Instance" and tween:IsA("TweenBase") and tween.ClassName == "Tween")
        assert(tween.Instance == part and tween.TweenInfo == info and tween.PlaybackState == P.Begin)
        local states, completed = {}, {}
        tween:GetPropertyChangedSignal("PlaybackState"):Connect(function()
            table.insert(states, tween.PlaybackState.Name)
        end)
        tween.Completed:Connect(function(state) table.insert(completed, state) end)
        tween:Play()
        task.wait(0.5)
        tween:Pause()
        assert(math.abs(part.Transparency - 0.5) < 1e-3 and tween.PlaybackState == P.Paused and #completed == 0)
        task.wait(1)
        assert(math.abs(part.Transparency - 0.5) < 1e-3)
        tween:Play()
        tween:Play()
        assert(tween.Completed:Wait() == P.Completed and part.Transparency == 1 and os.clock() == 2)
        assert(table.concat(states, " ") == "Playing Paused Playing Completed", table.concat(states, " "))

        -- A delayed tween does not pause, and a newer tween of the same property cancels it.
        local delayed = TweenService:Create(part, TweenInfo.new(1, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 0, false, 1), { Transparency = 0 })
        delayed:Play()
        assert(delayed.PlaybackState == P.Delayed)
        delayed:Pause()
        assert(delayed.PlaybackState == P.Delayed)
        local other = TweenService:Create(part, TweenInfo.new(1), { Transparency = 0.5, Reflectance = 1 })
        local cancelled
        delayed.Completed:Connect(function(state) cancelled = state end)
        other:Play()
        assert(cancelled == P.Cancelled and delayed.PlaybackState == P.Cancelled)
        other:Cancel()
        assert(other.PlaybackState == P.Cancelled)

        assert(TweenService:GetValue(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.In) == 0.25)
        assert(TweenService:GetValue(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out) == 0.75)
        assert(TweenService:GetValue(2, Enum.EasingStyle.Linear, Enum.EasingDirection.Out) == 1)
        assert(TweenService:GetValue(-1, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut) == 0)

        -- Sounds advance on the virtual clock once their length is known.
        headless.soundLengths = { ["rbxassetid://1"] = 2 }
        local sound = Instance.new("Sound")
        sound.SoundId = "rbxassetid://1"
        sound.Parent = workspace
        local log = {}
        for _, name in { "Played", "Paused", "Resumed", "Stopped", "Ended", "DidLoop" } do
            sound[name]:Connect(function(...) table.insert(log, name .. ":" .. table.concat({ ... }, ",")) end)
        end
        sound:Play()
        task.wait(1)
        sound:Pause()
        sound:Pause()
        task.wait(1)
        assert(math.abs(sound.TimePosition - 1) < 1e-6 and not sound.Playing)
        sound:Resume()
        task.wait(1.5)
        assert(not sound.Playing and sound.TimePosition == 2)
        sound.Looped = true
        sound.TimePosition = 1.5
        sound:Play()
        task.wait(1)
        assert(math.abs(sound.TimePosition - 0.5) < 1e-6)
        task.wait(2)
        sound:Stop()
        sound:Play()
        task.wait(2.5)
        local id = "rbxassetid://1"
        local expected = `Played:{id} Paused:{id} Resumed:{id} Ended:{id} Played:{id} DidLoop:{id},1 DidLoop:{id},2 `
            .. `Stopped:{id} Played:{id} DidLoop:{id},1`
        assert(table.concat(log, " ") == expected, table.concat(log, " "))
    "#,
        ],
        0,
    );
}

#[test]
fn bounce_and_elastic_easing_match_roblox() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local TweenService = game:GetService("TweenService")
        local S, D = Enum.EasingStyle, Enum.EasingDirection
        -- Values from TweenService:GetValue in Roblox Studio, at 0.05 steps.
        local expected = {
            { S.Bounce, D.In, { [1] = 0.015469, [5] = 0.027344, [12] = 0.090000, [19] = 0.981094 } },
            { S.Bounce, D.Out, { [1] = 0.018906, [7] = 0.926406, [8] = 0.910000, [15] = 0.972656 } },
            { S.Bounce, D.InOut, { [3] = 0.034688, [10] = 0.500000, [14] = 0.955000, [19] = 0.994062 } },
            { S.Elastic, D.In, { [1] = 0.001178, [10] = -0.022097, [17] = -0.352464, [19] = 0.369462 } },
            { S.Elastic, D.Out, { [1] = 0.630538, [3] = 1.352463, [6] = 0.876539, [19] = 0.998822 } },
            { S.Elastic, D.InOut, { [1] = 0.000870, [9] = -0.113498, [11] = 1.113498, [13] = 0.938269 } },
        }
        for _, case in expected do
            local style, direction, values = case[1], case[2], case[3]
            assert(TweenService:GetValue(0, style, direction) == 0 and TweenService:GetValue(1, style, direction) == 1)
            for i, want in values do
                local got = TweenService:GetValue(i / 20, style, direction)
                assert(math.abs(got - want) < 1e-5, `{style.Name} {direction.Name} at {i / 20}: {got}`)
            end
        end

        -- Tweens play with both styles, overshooting with Elastic.
        local part = Instance.new("Part")
        part.Parent = workspace
        local tween = TweenService:Create(part, TweenInfo.new(1, S.Elastic, D.Out), { Transparency = 1 })
        tween:Play()
        task.wait(0.15)
        assert(part.Transparency > 1, part.Transparency)
        assert(tween.Completed:Wait() == Enum.PlaybackState.Completed and part.Transparency == 1)
        local bounce = TweenService:Create(part, TweenInfo.new(1, S.Bounce, D.In), { Transparency = 0 })
        bounce:Play()
        assert(bounce.Completed:Wait() == Enum.PlaybackState.Completed and part.Transparency == 0)
    "#,
        ],
        0,
    );
}

#[test]
fn images_load_on_the_next_frame_unless_missing() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local label, button = Instance.new("ImageLabel"), Instance.new("ImageButton")
        -- A blank image has nothing to load.
        assert(label.IsLoaded == false and button.IsLoaded == false)
        local changes = 0
        label:GetPropertyChangedSignal("IsLoaded"):Connect(function() changes += 1 end)
        label.Image, button.Image = "rbxassetid://5", "rbxassetid://5"
        assert(not label.IsLoaded and changes == 0)
        task.wait()
        assert(label.IsLoaded and button.IsLoaded and changes == 1)
        -- A new image unloads the old one until the next frame.
        label.Image = "rbxassetid://6"
        assert(not label.IsLoaded and changes == 2)
        task.wait()
        assert(label.IsLoaded and changes == 3)
        -- Images a fixture marks missing, such as moderated ones, never load.
        headless.missingImages = { ["rbxassetid://7"] = true }
        label.Image = "rbxassetid://7"
        task.wait(1)
        assert(not label.IsLoaded and changes == 4)
        local ok, err = pcall(function() label.IsLoaded = true end)
        assert(not ok and err:find("read only"), err)
    "#,
        ],
        0,
    );
}

#[test]
fn video_frames_play_on_the_virtual_clock() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        headless.videos = { ["rbxassetid://7"] = { length = 1, resolution = Vector2.new(1280, 720) }, [8] = 0.5 }
        local v = Instance.new("VideoFrame")
        local log = {}
        for _, name in { "Loaded", "Played", "Paused", "Ended", "DidLoop" } do
            v[name]:Connect(function(id) table.insert(log, string.format("%s:%s@%.1f", name, id, os.clock())) end)
        end
        -- Nothing loads or fires without a video, as in Studio.
        v:Play()
        assert(v.Playing and not v.IsLoaded and v.TimeLength == 0 and v.Resolution == Vector2.zero)
        v:Pause()
        assert(not v.Playing and #log == 0)
        v.Volume = 50
        assert(v.Volume == 10, "Volume stays within 0 and 10")
        -- A video set during the session loads on the next frame.
        local changes = 0
        v:GetPropertyChangedSignal("IsLoaded"):Connect(function() changes += 1 end)
        v.Video = "rbxassetid://7"
        assert(not v.IsLoaded)
        task.wait()
        assert(v.IsLoaded and v.TimeLength == 1 and v.Resolution == Vector2.new(1280, 720) and changes == 1)
        v:Play()
        task.wait(0.5)
        assert(v.Playing and math.abs(v.TimePosition - 0.5) < 0.02, v.TimePosition)
        v.Playing = false
        local held = v.TimePosition
        task.wait(0.2)
        assert(v.TimePosition == held, "a paused video holds its position")
        v.Playing = true
        v.Ended:Wait()
        assert(not v.Playing and v.TimePosition == 1)
        v:Play()
        assert(v.TimePosition == 0, "playing at the end starts again")
        v:Pause()
        -- A looped video wraps; numeric fixture keys and lengths work.
        v.Video, v.Looped = "rbxassetid://8", true
        v.Loaded:Wait()
        v:Play()
        task.wait(0.6)
        v:Pause()
        assert(v.Playing == false and math.abs(v.TimePosition - 0.1) < 0.05, v.TimePosition)
        local expected = "Loaded:rbxassetid://7@0.0 Played:rbxassetid://7@0.0 Paused:rbxassetid://7@0.5 Played:rbxassetid://7@0.7 "
            .. "Ended:rbxassetid://7@1.2 Played:rbxassetid://7@1.2 Paused:rbxassetid://7@1.2 Loaded:rbxassetid://8@1.2 "
            .. "Played:rbxassetid://8@1.2 DidLoop:rbxassetid://8@1.7 Paused:rbxassetid://8@1.8"
        assert(table.concat(log, " ") == expected, table.concat(log, " "))
        -- A video with no fixture never loads.
        v.Video = "rbxassetid://9"
        task.wait()
        assert(not v.IsLoaded and headless.limits.missingVideo == 1)
    "#,
        ],
        0,
    );
}

#[test]
fn material_service_overrides_and_variants() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local ms = game:GetService("MaterialService")
        -- Each supported material starts overridden by its own name, as in Studio.
        assert(ms:GetBaseMaterialOverride(Enum.Material.Grass) == "Grass")
        assert(ms:GetBaseMaterialOverride("Slate") == "Slate" and ms:GetBaseMaterialOverride(256) == "Plastic")
        local ok, err = pcall(ms.GetBaseMaterialOverride, ms, Enum.Material.Neon)
        assert(not ok and err:find("Material 'Neon' is not supported"), err)
        ok, err = pcall(ms.SetBaseMaterialOverride, ms, Enum.Material.Water, "Waves")
        assert(not ok and err:find("SetBaseMaterialOverride failed: Material 'Water' is not supported"), err)
        ok, err = pcall(ms.GetBaseMaterialOverride, ms, 5)
        assert(not ok and err:find("Unable to cast double to Material"), err)
        -- GetMaterialVariant finds a variant under the service by name and base material.
        local moss = Instance.new("MaterialVariant")
        moss.Name, moss.BaseMaterial = "Moss", Enum.Material.Grass
        local folder = Instance.new("Folder")
        folder.Parent = ms
        moss.Parent = folder
        assert(ms:GetMaterialVariant(Enum.Material.Grass, "Moss") == moss)
        assert(ms:GetMaterialVariant(Enum.Material.Slate, "Moss") == nil and ms:GetMaterialVariant(Enum.Material.Grass, "Fern") == nil)
        moss.Parent = workspace
        assert(ms:GetMaterialVariant(Enum.Material.Grass, "Moss") == nil, "a variant outside the service does not count")
        -- Overrides set on the server reach clients; a client's own stay on it.
        ms:SetBaseMaterialOverride(Enum.Material.Grass, "Moss")
        assert(ms:GetBaseMaterialOverride(Enum.Material.Grass) == "Moss")
        local p = game.Players:GetPlayers()[1]
        assert(headless.client(p, [[
            local ms = game:GetService("MaterialService")
            local seen = ms:GetBaseMaterialOverride(Enum.Material.Grass)
            ms:SetBaseMaterialOverride(Enum.Material.Slate, "Shale")
            return seen == "Moss" and ms:GetBaseMaterialOverride(Enum.Material.Slate) == "Shale"
        ]]))
        assert(ms:GetBaseMaterialOverride(Enum.Material.Slate) == "Slate")
    "#,
        ],
        0,
    );
}

#[test]
fn sound_playback_regions_bound_playback_and_loops() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        headless.soundLengths = { ["rbxassetid://1"] = 10 }
        local s = Instance.new("Sound")
        s.SoundId, s.Parent = "rbxassetid://1", workspace
        local function near(a, b) return math.abs(a - b) < 1e-6 end
        -- Regions do nothing until PlaybackRegionsEnabled.
        s.PlaybackRegion = NumberRange.new(2, 5)
        s:Play()
        assert(s.TimePosition == 0)
        s:Stop()
        -- Playback starts at the region's start and stops exactly at its end.
        s.PlaybackRegionsEnabled = true
        local ended = 0
        s.Ended:Connect(function() ended += 1 end)
        s:Play()
        assert(s.TimePosition == 2)
        task.wait(1)
        assert(near(s.TimePosition, 3), s.TimePosition)
        task.wait(2.5)
        assert(s.TimePosition == 5 and ended == 1 and not s.Playing)
        -- A region past the sound's end stops at TimeLength; equal ends turn it off.
        s.PlaybackRegion = NumberRange.new(9, 20)
        s:Play()
        assert(s.TimePosition == 9)
        task.wait(1.5)
        assert(s.TimePosition == 10 and ended == 2)
        s.PlaybackRegion = NumberRange.new(4, 4)
        s:Play()
        assert(s.TimePosition == 0)
        s:Stop()
        -- A looped sound wraps within LoopRegion, or the playback region without one.
        s.PlaybackRegion = NumberRange.new(2, 5)
        s.Looped = true
        s.LoopRegion = NumberRange.new(3, 4)
        local loops = 0
        s.DidLoop:Connect(function(_, n) loops = n end)
        s:Play()
        task.wait(2.6)
        assert(near(s.TimePosition, 3.6) and loops == 1, s.TimePosition)
        s:Stop()
        s.LoopRegion = NumberRange.new(1, 1)
        s:Play()
        task.wait(3.5)
        assert(near(s.TimePosition, 2.5) and loops == 1, s.TimePosition)
        "#,
        ],
        0,
    );
}
#[test]
fn text_to_speech_and_recorders_run_on_the_virtual_clock() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        -- Speech loads with a length from the fixture and plays on the virtual clock.
        headless.speech = { ["Hello there"] = 2 }
        local tts = Instance.new("AudioTextToSpeech")
        tts.Text, tts.VoiceId = "Hello there", "1"
        tts.Parent = workspace
        assert(tts.IsLoaded == false and tts.TimeLength == 0 and tts.IsPlaying == false)
        local loads = 0
        tts:GetPropertyChangedSignal("IsLoaded"):Connect(function() loads += 1 end)
        assert(tts:LoadAsync() == Enum.AssetFetchStatus.Success and tts.IsLoaded and tts.TimeLength == 2 and loads == 1)
        local ended = 0
        tts.Ended:Connect(function() ended += 1 end)
        tts:Play()
        assert(tts.IsPlaying)
        task.wait(1)
        assert(math.abs(tts.TimePosition - 1) < 0.05)
        tts:Pause()
        task.wait(0.5)
        assert(not tts.IsPlaying and math.abs(tts.TimePosition - 1) < 0.05, "paused")
        tts.PlaybackSpeed = 2
        tts:Play()
        task.wait(0.6)
        assert(ended == 1 and not tts.IsPlaying and tts.TimePosition == 2, tts.TimePosition)
        -- Looping wraps and fires Looped.
        local loops = 0
        tts.Looped:Connect(function() loops += 1 end)
        tts.Looping, tts.PlaybackSpeed = true, 1
        tts:Play()
        task.wait(2.5)
        assert(loops == 1 and tts.IsPlaying and ended == 1)
        tts:Unload()
        assert(not tts.IsLoaded and tts.TimeLength == 0 and not tts.IsPlaying)
        -- Too long, empty, or refused by the fixture: Failure.
        local long = Instance.new("AudioTextToSpeech")
        long.Text = string.rep("a", 301)
        assert(long:LoadAsync() == Enum.AssetFetchStatus.Failure)
        assert(Instance.new("AudioTextToSpeech"):LoadAsync() == Enum.AssetFetchStatus.Failure)
        headless.speech = function(text) return if text == "no" then false else #text end
        local no = Instance.new("AudioTextToSpeech")
        no.Text = "no"
        assert(no:LoadAsync() == Enum.AssetFetchStatus.Failure)
        -- Play loads by itself; waveforms come from the fixture.
        local auto = Instance.new("AudioTextToSpeech")
        auto.Text = "abc"
        auto:Play()
        task.wait(0.1)
        assert(auto.IsLoaded and auto.TimeLength == 3 and auto.TimePosition > 0)
        headless.waveforms = { abc = function(t) return t / 3 end }
        local wave = auto:GetWaveformAsync(NumberRange.new(0, 3), 3)
        assert(#wave == 3 and wave[1] == 0 and math.abs(wave[2] - 1 / 3) < 1e-6)
        -- Clients may send 4 requests a second.
        local results = headless.client(p, [[
            local out = {}
            for i = 1, 5 do
                local t = Instance.new("AudioTextToSpeech")
                t.Text = "hi " .. i
                table.insert(out, t:LoadAsync().Name)
            end
            return table.concat(out, ",")
        ]])
        assert(results == "Success,Success,Success,Success,Failure", results)
        assert(not pcall(auto.GetWaveformAsync, auto, 1, 2))
        -- A recorder records until Stop or 60 seconds.
        local recorder = Instance.new("AudioRecorder")
        recorder.Parent = workspace
        local mic = Instance.new("AudioDeviceInput")
        mic.Parent = workspace
        local fx = Instance.new("AudioReverb")
        fx.Parent = workspace
        local function wire(a, b)
            local w = Instance.new("Wire")
            w.SourceInstance, w.TargetInstance = a, b
            w.Parent = workspace
        end
        wire(mic, fx)
        wire(fx, recorder)
        local unrecordable = recorder:GetUnrecordableInstancesAsync()
        assert(#unrecordable == 1 and unrecordable[1] == mic)
        assert(recorder:CanRecordAsync() and recorder.TimeLength == 0)
        recorder:RecordAsync()
        assert(recorder.IsRecording)
        task.wait(2)
        recorder:Stop()
        assert(not recorder.IsRecording and math.abs(recorder.TimeLength - 2) < 0.1, recorder.TimeLength)
        -- Its content plays in an AudioPlayer for the recorded length.
        local content = recorder:GetTemporaryContent()
        assert(content.Uri:match("^rbxtemp://"))
        local player = Instance.new("AudioPlayer")
        player.Asset = content.Uri
        player.Parent = workspace
        task.wait()
        assert(player.IsReady and math.abs(player.TimeLength - 2) < 0.1, player.TimeLength)
        recorder:RecordAsync()
        task.wait(61)
        assert(not recorder.IsRecording and recorder.TimeLength == 60 and not recorder:CanRecordAsync())
        assert(not pcall(recorder.RecordAsync, recorder), "at the limit")
        recorder:Clear()
        assert(recorder.TimeLength == 0 and recorder:CanRecordAsync())
        recorder:RecordAsync()
        task.wait(1)
        recorder.Layout = Enum.AudioChannelLayout.Mono
        task.wait()
        assert(not recorder.IsRecording and recorder.TimeLength == 0, "a layout change clears it")
        "#,
            "--timeout",
            "60",
        ],
        0,
    );
}
#[test]
fn audio_filters_report_their_frequency_response() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local f = Instance.new("AudioFilter")
        local function near(kind, hz, want)
            f.FilterType = Enum.AudioFilterType[kind]
            local got = f:GetGainAt(hz)
            assert(math.abs(got - want) < 0.002, `{kind} at {hz}: {got}, want {want}`)
        end
        -- Studio's readings at the defaults: 2000 Hz, Q 0.707, no gain.
        assert(f.FilterType == Enum.AudioFilterType.Peak and f:GetGainAt(1000) == 0)
        near("Lowpass12dB", 1000, -0.2595)
        near("Lowpass12dB", 5000, -16.5516)
        near("Lowpass24dB", 1000, 0.7593)
        near("Lowpass48dB", 2500, -13.6838)
        near("Highpass12dB", 500, -24.1925)
        near("Highpass24dB", 5000, 0.5880)
        near("Highpass48dB", 2500, 2.0474)
        near("Bandpass", 1000, -3.3059)
        near("Notch", 1000, -2.7335)
        near("Lowpass6dB", 2000, -2.9856)
        near("Lowpass6dB", 10000, -13.5228)
        for _, kind in { "Lowpass12dB", "Lowpass48dB", "Highpass24dB" } do
            near(kind, 2000, -3.0116)
        end
        -- And at 1000 Hz, Q 2 and 6 dB of gain, which only the peak and shelves use.
        f.Frequency, f.Q, f.Gain = 1000, 2, 6
        near("Peak", 707, 2.02739)
        near("Peak", 1000, 6)
        near("LowShelf", 707, 4.75858)
        near("LowShelf", 20, 6)
        near("HighShelf", 1414, 4.76013)
        near("Lowpass12dB", 1414, -1.79434)
        near("Lowpass12dB", 1000, 6.02058)
        near("Highpass24dB", 1414, 6.00946)
        near("Bandpass", 300, -15.78853)
        near("Bandpass", 1000, 0)
        near("Notch", 4000, -0.07289)
        -- Frequencies are read between 0 and 24 kHz.
        near("Lowpass6dB", 24000, -23.69422)
        near("Lowpass6dB", 30000, -23.69422)
        f.FilterType = Enum.AudioFilterType.LowShelf
        assert(f:GetGainAt(-5) == f:GetGainAt(0))
        f.FilterType = Enum.AudioFilterType.Notch
        local center = f:GetGainAt(1000)
        assert(center < -100 and center > -math.huge)
        assert(f:GetGainAt("4000") == f:GetGainAt(4000))
        assert(not pcall(f.GetGainAt, f, "x") and not pcall(f.GetGainAt, f))
        -- Studio clamps the settings.
        f.Frequency, f.Q, f.Gain = 1e9, 1e9, 1e9
        assert(f.Frequency == 22000 and f.Q == 10 and f.Gain == 30)
        f.Frequency, f.Q, f.Gain = -1, -1, -1e9
        assert(f.Frequency == 20 and math.abs(f.Q - 0.1) < 1e-6 and f.Gain == -30)
        "#,
        ],
        0,
    );
}
#[test]
fn audio_analyzers_measure_the_mix_on_clients() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        headless.soundLengths = { ["rbxassetid://1"] = 10 }
        -- A 1500 Hz sine, which falls on bin N / 32 of an N-sample window.
        headless.waveforms = { ["rbxassetid://1"] = function(t) return 0.5 * math.sin(2 * math.pi * 1500 * t) end }
        local function wire(from, to)
            local w = Instance.new("Wire")
            w.SourceInstance, w.TargetInstance, w.Parent = from, to, to
            return w
        end
        local player = Instance.new("AudioPlayer")
        player.Asset, player.Looping, player.Parent = "rbxassetid://1", true, workspace
        local analyzer = Instance.new("AudioAnalyzer")
        analyzer.Parent = workspace
        local direct = wire(player, analyzer)
        task.wait()
        player:Play()
        task.wait(0.5)
        -- The server measures nothing.
        assert(analyzer.PeakLevel == 0 and analyzer.RmsLevel == 0 and #analyzer:GetSpectrum() == 0)
        headless.sync()
        local p = game.Players:GetPlayers()[1]
        local function client(code)
            local ok, err = headless.client(p, "local an = workspace.AudioAnalyzer\n" .. code)
            assert(ok == true, err)
        end
        client([[
            local function near(a, b) return math.abs(a - b) < 1e-6 end
            assert(near(an.PeakLevel, 0.5) and near(an.RmsLevel, 0.5 / math.sqrt(2)), an.RmsLevel)
            -- Hamming-windowed levels: 2.5 * 0.27 of the amplitude in the tone's bin and
            -- 2.5 * 0.115 beside it, nothing elsewhere, and the last level 0.
            for size, n in { Small = 128, Medium = 512, Large = 2048 } do
                an.WindowSize = Enum.AudioWindowSize[size]
                local s = an:GetSpectrum()
                assert(#s == n and s[n] == 0, size)
                local k = n // 16 + 1
                assert(near(s[k], 0.3375) and near(s[k - 1], 0.14375) and near(s[k + 1], 0.14375), size)
                assert(s[1] < 1e-6 and s[k + 5] < 1e-6, size)
            end
            an.WindowSize = Enum.AudioWindowSize.Small
            return true
        ]])
        -- A fader scales the signal and a filter filters it, unless bypassed.
        local fader = Instance.new("AudioFader")
        fader.Volume, fader.Parent = 0.5, workspace
        local filter = Instance.new("AudioFilter")
        filter.FilterType, filter.Frequency, filter.Parent = Enum.AudioFilterType.Lowpass12dB, 500, workspace
        wire(player, fader)
        wire(fader, filter)
        direct.SourceInstance = filter
        local gain = 10 ^ (filter:GetGainAt(1500) / 20)
        task.wait()
        headless.sync()
        client(string.format([[
            local want = 0.25 / math.sqrt(2) * %.9f
            assert(math.abs(an.RmsLevel - want) < 1e-4 * want, an.RmsLevel)
            local s = an:GetSpectrum()
            assert(math.abs(s[9] - 0.3375 * 0.5 * %.9f) < 1e-4, s[9])
            workspace.AudioFilter.Bypass = true
            assert(math.abs(an.RmsLevel - 0.25 / math.sqrt(2)) < 1e-6)
            workspace.AudioFilter.Bypass = false
            return true
        ]], gain, gain))
        -- A listener hears emitters by their audibility; with SpectrumEnabled false the
        -- last spectrum stays, and silence reads 0 with an empty spectrum.
        local a, b = Instance.new("Part"), Instance.new("Part")
        a.Anchored, b.Anchored, a.Position, b.Position = true, true, Vector3.new(0, 0, 0), Vector3.new(0, 0, 2)
        a.Parent, b.Parent = workspace, workspace
        local emitter, listener = Instance.new("AudioEmitter"), Instance.new("AudioListener")
        emitter.Parent, listener.Parent = a, b
        wire(player, emitter)
        direct.SourceInstance = listener
        task.wait()
        headless.sync()
        client([[
            local e, listener = workspace.Part.AudioEmitter, nil
            for _, part in workspace:GetChildren() do
                if part:FindFirstChild("AudioListener") then listener = part.AudioListener end
            end
            local heard = listener:GetAudibilityFor(e)
            assert(heard > 0 and heard < 1 and math.abs(an.PeakLevel - 0.5 * heard) < 1e-6, heard)
            an.SpectrumEnabled = false
            return true
        ]])
        player:Stop()
        task.wait()
        headless.sync()
        client([[
            assert(an.PeakLevel == 0 and an.RmsLevel == 0)
            local kept = an:GetSpectrum()
            assert(#kept == 128 and kept[9] > 0, "the spectrum from before it was disabled")
            an.SpectrumEnabled = true
            assert(#an:GetSpectrum() == 0)
            return true
        ]])
        -- A player's AudioDeviceInput carries headless.microphones[userId] unless muted;
        -- the spectrum of a device input is empty.
        headless.microphones = { [p.UserId] = function(t) return 0.25 end }
        local mic = Instance.new("AudioDeviceInput")
        mic.Player, mic.Parent = p, workspace
        direct.SourceInstance = mic
        task.wait()
        headless.sync()
        client([[
            assert(math.abs(an.RmsLevel - 0.25) < 1e-6 and #an:GetSpectrum() == 0)
            workspace.AudioDeviceInput.Muted = true
            assert(an.PeakLevel == 0)
            return true
        ]])
        "#,
        ],
        0,
    );
}
#[test]
fn audio_speech_to_text_hears_transcripts_on_clients() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        local function at(t) task.wait(math.max(0, t - time())) end
        local function wire(from, to)
            local w = Instance.new("Wire")
            w.SourceInstance, w.TargetInstance, w.Parent = from, to, to
            return w
        end
        local function client(code)
            return headless.client(p, "local s = workspace.AudioSpeechToText\n" .. code)
        end
        local words = {}
        for i = 1, 24 do words[i] = "w" .. i end
        local t0 = time()
        headless.transcripts = {
            [p.UserId] = { { t0 + 1, t0 + 2, "open the door" }, { t0 + 3, t0 + 15, table.concat(words, " ") } },
        }
        local mic = Instance.new("AudioDeviceInput")
        mic.Player, mic.Parent = p, workspace
        local stt = Instance.new("AudioSpeechToText")
        stt.Enabled, stt.Parent = true, workspace
        local direct = wire(mic, stt)
        task.wait()
        headless.sync()
        assert(client([[
            _G.log = {}
            s:GetPropertyChangedSignal("Text"):Connect(function() table.insert(_G.log, s.Text) end)
            s:GetPropertyChangedSignal("VoiceDetected"):Connect(function() table.insert(_G.log, tostring(s.VoiceDetected)) end)
            return true
        ]]))
        -- The voice is detected while an utterance sounds, on clients only, and the
        -- words heard become Text when it ceases.
        at(t0 + 1.5)
        assert(client("return s.VoiceDetected and s.Text == ''") and not stt.VoiceDetected)
        at(t0 + 2.2)
        assert(client("return table.concat(_G.log, '|')") == "true|open the door|false")
        assert(stt.Text == "" and not stt.VoiceDetected)
        -- A recording stops at 10 seconds; the next one takes the rest of the words.
        at(t0 + 13.1)
        assert(client("return s.VoiceDetected and s.Text") == table.concat(words, " ", 1, 20))
        at(t0 + 15.1)
        assert(client("return not s.VoiceDetected and s.Text") == table.concat(words, " ", 21, 24))
        -- An AudioPlayer says headless.transcripts[asset] in the asset's time, heard
        -- only through a fader above 0: "hello" passes while the fader is at 0.
        headless.soundLengths = { ["rbxassetid://1"] = 5 }
        headless.transcripts["rbxassetid://1"] = { { 0.5, 1.5, "hello there" } }
        local player = Instance.new("AudioPlayer")
        player.Asset, player.Parent = "rbxassetid://1", workspace
        local fader = Instance.new("AudioFader")
        fader.Volume, fader.Parent = 0, workspace
        wire(player, fader)
        direct.SourceInstance = fader
        task.wait()
        player:Play()
        task.wait(1)
        assert(client("return not s.VoiceDetected"))
        fader.Volume = 1
        task.wait(1)
        assert(client("return s.Text") == "there")
        -- AudioTextToSpeech says its Text for its whole length.
        player:Stop()
        headless.startClient(p, [[
            local s = workspace.AudioSpeechToText
            local tts = Instance.new("AudioTextToSpeech")
            tts.Text, tts.Parent = "good morning", workspace
            local w = Instance.new("Wire")
            w.SourceInstance, w.TargetInstance, w.Parent = tts, s, s
            tts:Play()
        ]])
        task.wait(1.5)
        assert(client("return s.Text") == "good morning")
        headless.startClient(p, "workspace.AudioTextToSpeech:Destroy()")
        -- A muted device input and a disabled AudioSpeechToText hear nothing.
        direct.SourceInstance = mic
        local t1 = time()
        headless.transcripts[p.UserId] = {
            { t1 + 1, t1 + 1.5, "muted" },
            { t1 + 2, t1 + 2.5, "disabled" },
            { t1 + 3, t1 + 3.5, "six" },
            { t1 + 4, t1 + 4.5, "seven" },
            { t1 + 60, t1 + 60.5, "later" },
        }
        mic.Muted = true
        at(t1 + 1.2)
        assert(client("return not s.VoiceDetected"))
        mic.Muted, stt.Enabled = false, false
        at(t1 + 2.2)
        assert(client("return not s.VoiceDetected"))
        at(t1 + 2.6)
        stt.Enabled = true
        -- One player allows 1 + 5 conversions a minute: the sixth is heard and the
        -- seventh dropped, until the first leaves the minute.
        at(t1 + 3.7)
        assert(client("return s.Text") == "six")
        at(t1 + 4.7)
        assert(client("return s.Text") == "six")
        at(t1 + 60.7)
        assert(client("return s.Text") == "later")
        -- Text is a script's to clear, and VoiceDetected only takes a bool.
        assert(client([[
            s.Text = ""
            return s.Text == "" and not pcall(function() s.VoiceDetected = 1 end)
        ]]))
        "#,
        ],
        0,
    );
}
#[test]
fn audio_players_load_and_play_on_the_mixer_clock() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        headless.soundLengths = { ["rbxassetid://1"] = 2 }
        local mixer = game:GetService("SoundService")
        local a = Instance.new("AudioPlayer")
        a.Asset = "rbxassetid://1"
        a.Parent = workspace
        -- An asset loads on the next frame, with its length.
        assert(not a.IsReady and a.TimeLength == 0 and not a.IsPlaying)
        task.wait()
        assert(a.IsReady and a.TimeLength == 2 and a:Clone().IsReady)
        local events, playing = {}, {}
        a.Ended:Connect(function() table.insert(events, "ended") end)
        a.Looped:Connect(function() table.insert(events, "looped") end)
        a:GetPropertyChangedSignal("IsPlaying"):Connect(function() table.insert(playing, a.IsPlaying) end)
        assert(a:Play() == nil and a.IsPlaying)
        task.wait(1)
        assert(math.abs(a.TimePosition - 1) < 1e-6)
        -- The client's copy reads the server's playback.
        headless.sync()
        local p = game.Players:GetPlayers()[1]
        assert(headless.client(p, "return workspace.AudioPlayer.IsPlaying and workspace.AudioPlayer.IsReady"))
        task.wait(1.1)
        assert(a.TimePosition == 2 and not a.IsPlaying and table.concat(events) == "ended" and #playing == 2)
        assert(not headless.client(p, "return workspace.AudioPlayer.IsPlaying"))
        -- Play from the end starts again; Stop keeps the position.
        a:Play()
        task.wait(0.5)
        a:Stop()
        local at = a.TimePosition
        assert(math.abs(at - 0.5) < 1e-6 and not a.IsPlaying)
        a.PlaybackSpeed = 2
        a:Play()
        task.wait(0.25)
        assert(math.abs(a.TimePosition - 1) < 1e-6)
        a:Stop()
        -- Looping wraps within LoopRegion inside PlaybackRegion and fires Looped.
        table.clear(events)
        a.PlaybackSpeed, a.Looping, a.TimePosition = 1, true, 0
        a.PlaybackRegion, a.LoopRegion = NumberRange.new(0.5, 1.5), NumberRange.new(1, 3)
        a:Play()
        assert(a.TimePosition == 0.5)
        task.wait(1.75)
        assert(table.concat(events, ",") == "looped,looped" and math.abs(a.TimePosition - 1.25) < 1e-6, a.TimePosition)
        a:Stop()
        a.Looping, a.PlaybackRegion, a.LoopRegion = false, NumberRange.new(0), NumberRange.new(0)
        -- Scheduled actions follow the mixer clock and can be cancelled once.
        local id = a:Play(mixer:GetMixerTime() + 1)
        assert(type(id) == "number" and not a.IsPlaying and a:Cancel(id) and not a:Cancel(id))
        a.TimePosition = 0
        a:Play(mixer:GetMixerTime() + 0.5)
        a:Stop(mixer:GetMixerTime() + 1)
        task.wait(0.6)
        assert(a.IsPlaying)
        task.wait(0.5)
        assert(not a.IsPlaying and math.abs(a.TimePosition - 0.5) < 0.05, a.TimePosition)
        assert(not pcall(a.Play, a, "soon"))
        -- AutoPlay starts a player the first time it enters a DataModel.
        local auto = Instance.new("AudioPlayer")
        auto.Asset, auto.AutoPlay = "rbxassetid://1", true
        auto.Parent = workspace
        assert(auto.IsPlaying)
        -- An asset with no length never becomes ready; waveforms come from a fixture.
        local silent = Instance.new("AudioPlayer")
        silent.Asset = "rbxassetid://2"
        task.wait()
        assert(not silent.IsReady and silent.TimeLength == 0)
        assert(#silent:GetWaveformAsync(NumberRange.new(0, 1), 4) == 0)
        headless.waveforms = { ["rbxassetid://1"] = function(t) return t - 1 end }
        local wave = a:GetWaveformAsync(NumberRange.new(0, 2), 4)
        assert(table.concat(wave, ",") == "-1,-0.5,0,0.5", table.concat(wave, ","))
        for _, key in { "IsPlaying", "IsReady", "TimeLength" } do
            local ok, err = pcall(function() a[key] = a[key] end)
            assert(not ok and err:find(`Unable to assign property {key}. Property is read only`), err)
        end
    "#,
        ],
        0,
    );
}

// Properties the instance model lists without a default read Roblox's defaults and
// follow its ranges, rounding and mirrored properties.
#[test]
fn appearance_properties_have_roblox_defaults_and_mirrors() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local function fails(fn, text)
            local ok, err = pcall(fn)
            assert(not ok and string.find(tostring(err), text, 1, true), tostring(err))
        end
        -- Defaults, as a fresh instance has them in Studio.
        local b = Instance.new("BubbleChatMessageProperties")
        assert(b.BackgroundColor3 == Color3.fromRGB(250, 250, 250) and b.BackgroundTransparency == 0.1)
        assert(b.TailVisible == true and b.TextSize == 16 and b.TextColor3 == Color3.fromRGB(57, 59, 61))
        assert(b.FontFace.Family == "rbxasset://fonts/families/GothamSSm.json" and b.FontFace.Weight == Enum.FontWeight.Medium)
        b.TextSize = 20.7
        assert(b.TextSize == 21)
        fails(function() b.FontFace = 3 end, "Unable to assign property FontFace. Font expected, got number")
        local opts = Instance.new("ExperienceInviteOptions")
        assert(opts.InviteUser == 0 and opts.PromptMessage == "" and opts.LaunchData == "" and opts.InviteMessageId == "")
        opts.InviteUser, opts.PromptMessage = 12.6, 5
        assert(opts.InviteUser == 13 and opts.PromptMessage == "5")
        local truss = Instance.new("TrussPart")
        assert(truss.Style == Enum.Style.AlternatingSupports)
        truss.Style = 1
        assert(truss.Style == Enum.Style.BridgeStyleSupports)
        truss.Style = "NoSupports"
        assert(truss.Style == Enum.Style.NoSupports)
        fails(function() truss.Style = "Nope" end, 'Invalid value "Nope" for enum Style')
        fails(function() truss.Style = Enum.Material.Plastic end, "EnumItem of type Style expected, got an EnumItem of type Material")
        assert(game.Genre == Enum.Genre.All)
        -- Ranges: local transparency and face poses run from 0 to 1.
        for _, class in { "Beam", "Trail", "Fire" } do
            local o = Instance.new(class)
            assert(o.LocalTransparencyModifier == 0)
            o.LocalTransparencyModifier = 3
            assert(o.LocalTransparencyModifier == 1, class)
            o.LocalTransparencyModifier = -2
            assert(o.LocalTransparencyModifier == 0, class)
        end
        local face = Instance.new("FaceControls")
        assert(face.JawDrop == 0 and face.LeftEyeClosed == 0 and face.TongueOut == 0)
        face.JawDrop, face.LeftEyeClosed = 2, "0.25"
        assert(face.JawDrop == 1 and face.LeftEyeClosed == 0.25)
        face.JawDrop = -1
        assert(face.JawDrop == 0)
        -- BodyColors' BrickColors mirror their Color3s, and each signals for the other.
        local colors = Instance.new("BodyColors")
        assert(colors.HeadColor == BrickColor.new("Cool yellow") and colors.TorsoColor == BrickColor.new("Dark green"))
        local heard = {}
        for _, key in { "HeadColor", "HeadColor3" } do
            colors:GetPropertyChangedSignal(key):Connect(function()
                heard[key] = (heard[key] or 0) + 1
            end)
        end
        colors.HeadColor = BrickColor.new("Bright red")
        assert(colors.HeadColor3 == BrickColor.new("Bright red").Color)
        colors.HeadColor3 = Color3.new(0.5, 0.2, 0.9)
        assert(colors.HeadColor == BrickColor.new("Royal purple"))
        task.wait()
        assert(heard.HeadColor == 2 and heard.HeadColor3 == 2, `{heard.HeadColor} {heard.HeadColor3}`)
        fails(function() colors.HeadColor = Color3.new() end, "Unable to assign property HeadColor. BrickColor expected, got Color3")
        -- A Decal's ColorMap is its Texture.
        local decal = Instance.new("Decal")
        assert(decal.ColorMap == "")
        local maps = 0
        decal:GetPropertyChangedSignal("ColorMap"):Connect(function()
            maps += 1
        end)
        decal.ColorMap = "rbxassetid://5"
        assert(decal.Texture == "rbxassetid://5")
        decal.Texture = "rbxassetid://7"
        assert(decal.ColorMap == "rbxassetid://7")
        task.wait()
        assert(maps == 2, maps)
        -- Sparkles' hidden Color is SparkleColor over its tint.
        local sparkles = Instance.new("Sparkles")
        local white = sparkles.Color
        assert(math.abs(white.R - 1) + math.abs(white.G - 1) + math.abs(white.B - 1) < 1e-5, tostring(white))
        sparkles.Color = Color3.new(0, 1, 0)
        assert(math.abs(sparkles.SparkleColor.G - 25 / 255) < 1e-6 and sparkles.SparkleColor.R == 0)
        sparkles.SparkleColor = Color3.new(1, 0, 0)
        assert(math.abs(sparkles.Color.R - 255 / 144) < 1e-6)
        -- ReferenceOriginWorld follows the parent part and is read-only.
        local layer = Instance.new("WrapLayer")
        layer.ReferenceOrigin = CFrame.new(0, 1, 0)
        assert(layer.ReferenceOriginWorld == CFrame.new(0, 1, 0))
        local mesh = Instance.new("MeshPart")
        mesh.CFrame = CFrame.new(1, 2, 3) * CFrame.Angles(0, math.pi / 2, 0)
        layer.Parent = mesh
        assert(layer.ReferenceOriginWorld.Position:FuzzyEq(Vector3.new(1, 3, 3)))
        fails(function() layer.ReferenceOriginWorld = CFrame.new() end, "Property is read only")
        -- A ViewportFrame's camera, which does not replicate.
        local frame = Instance.new("ViewportFrame")
        assert(frame.CurrentCamera == nil)
        local camera = Instance.new("Camera")
        camera.Parent = frame
        frame.CurrentCamera = camera
        assert(frame.CurrentCamera == camera)
        fails(function() frame.CurrentCamera = Instance.new("Part") end, "Expected Camera got Part for ViewportFrame.CurrentCamera.")
        fails(function() frame.CurrentCamera = 5 end, "Unable to assign property CurrentCamera. Camera expected, got number")
        frame.Name = "Shop"
        frame.Parent = workspace
        colors.Parent = workspace
        task.wait(0.1)
        local p = game.Players:GetPlayers()[1]
        assert(headless.client(p, [[
            local frame = workspace.Shop
            return frame.CurrentCamera == nil and workspace.BodyColors.HeadColor == BrickColor.new("Royal purple")
        ]]))
        "#,
        ],
        0,
    );
}
#[test]
fn audio_wires_connect_pins_and_emitters_reach_listeners() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local player = Instance.new("AudioPlayer")
        player.Parent = workspace
        local out = Instance.new("AudioDeviceOutput")
        out.Parent = workspace
        assert(table.concat(player:GetOutputPins()) == "Output" and #player:GetInputPins() == 0)
        assert(table.concat(out:GetInputPins()) == "Input" and #out:GetOutputPins() == 0)
        local events = {}
        player.WiringChanged:Connect(function(connected, pin, wire, other)
        	table.insert(events, `{connected} {pin} {other.ClassName}`)
        end)
        out.WiringChanged:Connect(function(connected, pin) table.insert(events, `{connected} {pin}`) end)
        -- A wire connects once both ends and pins are set, Output to Input by default.
        local wire = Instance.new("Wire")
        wire.Parent = workspace
        local flips = 0
        wire:GetPropertyChangedSignal("Connected"):Connect(function() flips += 1 end)
        wire.SourceInstance = player
        assert(not wire.Connected and wire.SourceName == "Output" and wire.TargetName == "Input")
        wire.TargetInstance = out
        assert(wire.Connected and flips == 1 and player:GetConnectedWires("Output")[1] == wire)
        assert(out:GetConnectedWires("Input")[1] == wire and #out:GetConnectedWires("Output") == 0)
        assert(table.concat(events, ",") == "true Output AudioDeviceOutput,true Input", table.concat(events, ","))
        wire.TargetName = "Sidechain"
        assert(not wire.Connected and #player:GetConnectedWires("Output") == 0)
        wire.TargetName = "Input"
        -- A wire that would close a cycle stays disconnected.
        local fader, echo = Instance.new("AudioFader"), Instance.new("AudioEcho")
        local a, b = Instance.new("Wire"), Instance.new("Wire")
        a.SourceInstance, a.TargetInstance = fader, echo
        b.SourceInstance, b.TargetInstance = echo, fader
        assert(a.Connected and not b.Connected)
        table.clear(events)
        wire:Destroy()
        task.wait()
        assert(table.concat(events, ",") == "false Output AudioDeviceOutput,false Input", table.concat(events, ","))
        -- Audibility multiplies the emitter's and listener's distance and angle curves.
        local function part(z)
        	local p = Instance.new("Part")
        	p.Anchored, p.CFrame, p.Parent = true, CFrame.new(0, 0, z), workspace
        	return p
        end
        local emitter = Instance.new("AudioEmitter")
        emitter.Parent = part(0)
        local listener = Instance.new("AudioListener")
        listener.Parent = part(10)
        assert(emitter:GetAudibilityFor(listener) == 0.01 and listener:GetAudibilityFor(emitter) == 0.01)
        emitter.DistanceAttenuationMode, emitter.DistanceAttenuationBounds = Enum.DistanceAttenuationMode.Linear, NumberRange.new(4, 20)
        assert(emitter:GetAudibilityFor(listener) == 0.625)
        emitter.DistanceAttenuationMode = Enum.DistanceAttenuationMode.LinearSquared
        assert(emitter:GetAudibilityFor(listener) == 0.390625)
        emitter.DistanceAttenuationMode = Enum.DistanceAttenuationMode.Inverse
        assert(emitter:GetAudibilityFor(listener) == 0.4)
        emitter.DistanceAttenuationMode = Enum.DistanceAttenuationMode.InverseTapered
        assert(emitter:GetAudibilityFor(listener) == 0.390625)
        emitter.DistanceAttenuationMode = Enum.DistanceAttenuationMode.Custom
        emitter:SetDistanceAttenuation({ [0] = 1, [20] = 0 })
        assert(emitter:GetAudibilityFor(listener) == 0.5 and emitter:GetDistanceAttenuation()[20] == 0)
        -- Both face -Z: the listener faces the emitter (0 degrees), the emitter faces away (180).
        listener:SetAngleAttenuation({ [0] = 0.5, [90] = 1 })
        assert(listener:GetAudibilityFor(emitter) == 0.25)
        emitter:SetAngleAttenuation({ [0] = 0.5 })
        assert(listener:GetAudibilityFor(emitter) == 0.125)
        emitter:SetAngleAttenuation({ [0] = 1, [180] = 0 })
        assert(listener:GetAudibilityFor(emitter) == 0)
        emitter:SetAngleAttenuation(nil)
        assert(next(emitter:GetAngleAttenuation()) == nil)
        assert(not pcall(emitter.SetAngleAttenuation, emitter, { [200] = 1 }))
        assert(not pcall(emitter.SetDistanceAttenuation, emitter, { [1] = 2 }))
        assert(emitter:GetInteractingListeners()[1] == listener and listener:GetInteractingEmitters()[1] == emitter)
        listener.AudioInteractionGroup = "Radio"
        assert(emitter:GetAudibilityFor(listener) == 0 and #emitter:GetInteractingListeners() == 0)
        -- AudioDeviceInput keeps its user ID access list.
        local mic = Instance.new("AudioDeviceInput")
        mic:SetUserIdAccessList({ 1, 2 })
        assert(table.concat(mic:GetUserIdAccessList(), ",") == "1,2" and not pcall(mic.SetUserIdAccessList, mic, { "x" }))
    "#,
        ],
        0,
    );
}

#[test]
fn sounds_load_when_their_length_is_known() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        headless.soundLengths = { ["rbxassetid://1"] = 2 }
        local sound = Instance.new("Sound")
        assert(not sound.IsLoaded and sound.IsPaused and sound.PlaybackLoudness == 0)
        local loaded = {}
        sound.Loaded:Connect(function(id) table.insert(loaded, id) end)
        sound.SoundId = "rbxassetid://1"
        sound.Parent = workspace
        assert(not sound.IsLoaded)
        task.wait()
        assert(sound.IsLoaded and #loaded == 1 and loaded[1] == "rbxassetid://1")
        -- A copy of a loaded sound has loaded, as sounds in the place have.
        assert(sound:Clone().IsLoaded)
        sound:Play()
        assert(not sound.IsPaused and sound.PlaybackLoudness == 0)
        sound:Pause()
        assert(sound.IsPaused)
        for _, key in { "IsLoaded", "IsPaused", "PlaybackLoudness" } do
            local ok, err = pcall(function() sound[key] = sound[key] end)
            assert(not ok and err:find(`Unable to assign property {key}. Property is read only`), err)
        end
        -- The client's copy loads the SoundId the server set.
        headless.sync()
        assert(headless.client(game.Players:GetPlayers()[1], [[
            local copy = workspace:FindFirstChildOfClass("Sound")
            if not copy.IsLoaded then copy.Loaded:Wait() end
            return copy.IsLoaded
        ]]))
        -- A sound without a known length never loads.
        sound.SoundId = "rbxassetid://2"
        task.wait()
        assert(not sound.IsLoaded and #loaded == 1)
    "#,
        ],
        0,
    );
}

#[test]
fn camera_fields_of_view_follow_the_viewport() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local function near(a, b)
            return math.abs(a - b) < 1e-3
        end
        local cam = workspace.CurrentCamera
        -- At 1280 x 720 a 70 degree vertical view spans 110 degrees diagonally.
        assert(cam.FieldOfView == 70 and near(cam.DiagonalFieldOfView, 110.0032) and near(cam.MaxAxisFieldOfView, 102.4479))
        assert(cam.NearPlaneZ == -0.5)
        local ok, err = pcall(function() cam.NearPlaneZ = -1 end)
        assert(not ok and err:find("Property is read only"), err)
        -- Setting either angle sets FieldOfView, which stays within 1 to 120 degrees.
        cam.DiagonalFieldOfView = 90
        assert(near(cam.FieldOfView, 52.2338) and near(cam.DiagonalFieldOfView, 90))
        cam.MaxAxisFieldOfView = 90
        assert(near(cam.FieldOfView, 58.7155))
        local changes = 0
        cam:GetPropertyChangedSignal("FieldOfView"):Connect(function() changes += 1 end)
        cam.FieldOfView = 200
        assert(cam.FieldOfView == 120 and changes == 1)
        cam.DiagonalFieldOfView = 1
        assert(cam.FieldOfView == 1)
        cam.DiagonalFieldOfView = "wide"
        assert(cam.FieldOfView == 1)
        -- In portrait the longest axis is the vertical one.
        headless.viewport = Vector2.new(720, 1280)
        cam.FieldOfView = 70
        assert(near(cam.MaxAxisFieldOfView, 70))
        -- A Diagonal camera keeps its diagonal view when the viewport turns.
        headless.viewport = Vector2.new(1280, 720)
        cam.FieldOfViewMode = Enum.FieldOfViewMode.Diagonal
        local diagonal = cam.DiagonalFieldOfView
        headless.viewport = Vector2.new(720, 1280)
        task.wait()
        assert(near(cam.DiagonalFieldOfView, diagonal) and near(cam.FieldOfView, 102.4479), cam.FieldOfView)
        -- A Vertical camera keeps its vertical view.
        cam.FieldOfViewMode = Enum.FieldOfViewMode.Vertical
        headless.viewport = Vector2.new(1280, 720)
        task.wait()
        assert(near(cam.FieldOfView, 102.4479))
        assert(headless.client(game.Players.Player1, [[
            local c = workspace.CurrentCamera
            c.MaxAxisFieldOfView = 100
            return math.abs(c.FieldOfView - 67.6727) < 1e-3 and c.NearPlaneZ == -0.5
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn smooth_damp_and_camera_framing_match_roblox() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local ts = game:GetService("TweenService")
        local function near(a, b, eps)
            return math.abs(a - b) < (eps or 1e-4)
        end
        -- Values Roblox returns for the same calls.
        local v, vel = ts:SmoothDamp(0, 10, 0, 1, nil, 0.1)
        assert(near(v, 0.172634) and near(vel, 3.275789), `{v} {vel}`)
        local v2, vel2 = ts:SmoothDamp(Vector3.zero, Vector3.new(10, 0, 0), Vector3.zero, 1, 2, 0.1)
        assert(near(v2.X, 0.034527) and near(vel2.X, 0.655158))
        local a, b = ts:SmoothDamp(Vector2.zero, Vector2.new(10, 0), Vector2.zero, 1, nil, 0.1)
        assert(typeof(a) == "Vector2" and near(a.X, 0.172634) and near(b.X, 3.275789))
        assert(near(ts:SmoothDamp(0, 10, 0, 1, -1, 0.1), 0.017263))
        assert(select(1, ts:SmoothDamp(9.99, 10, 100, 1, nil, 0.1)) == 10 and select(2, ts:SmoothDamp(9.99, 10, 100, 1, nil, 0.1)) == 0)
        assert(select(1, ts:SmoothDamp(0, 10, 0, 0, nil, 0.1)) == 10)
        assert(select(1, ts:SmoothDamp(3, 10, 0, 1, nil, 0)) == 3)
        assert(near(ts:SmoothDamp(0, 10, 0, 1), 10 - 10.33333 * 0.967216, 1e-3))
        local zero = CFrame.new(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        local c, cv = ts:SmoothDamp(CFrame.identity, CFrame.new(10, 0, 0) * CFrame.Angles(0, math.pi / 2, 0), CFrame.identity, 1, nil, 0.1)
        local axis, angle = c:ToAxisAngle()
        assert(near(c.X, 0.172634) and near(angle, 0.078548) and near(axis.X, 0.666166) and near(axis.Y, 0.335328) and near(axis.Z, 0.666166), `{axis} {angle}`)
        local comps = { cv:GetComponents() }
        assert(near(comps[1], 3.275789) and near(comps[4], 0.655158) and near(comps[5], 0.514560) and comps[8] == 1 and comps[12] == 1)
        local _, turn = ts:SmoothDamp(CFrame.Angles(0, math.pi / 2, 0), CFrame.Angles(0, math.pi / 2, 0) * CFrame.Angles(math.pi / 2, 0, 0), zero, 1, nil, 0.1)
        assert(near(select(6, turn:GetComponents()), -0.514560))
        local _, capped = ts:SmoothDamp(CFrame.identity, CFrame.new(10, 0, 0) * CFrame.Angles(0, math.pi / 2, 0), zero, 1, 0.5, 0.1)
        assert(near(capped.X, 0.163790) and near(select(5, capped:GetComponents()), 0.163790))
        local done, rest = ts:SmoothDamp(CFrame.new(1, 2, 3), CFrame.new(5, 5, 5), CFrame.identity, 0, nil, 0.1)
        assert(done == CFrame.new(5, 5, 5) and select(12, rest:GetComponents()) == 0)
        local cur, speed = CFrame.identity, zero
        for _ = 1, 100 do
            cur, speed = ts:SmoothDamp(cur, CFrame.new(1, 2, 3) * CFrame.Angles(0, 1, 0), speed, 0.5, nil, 0.1)
        end
        assert((cur.Position - Vector3.new(1, 2, 3)).Magnitude < 1e-3 and near(select(2, cur:ToAxisAngle()), 1, 1e-3))
        assert(select(2, pcall(ts.SmoothDamp, ts, "a", "b", 0, 1)) == "Unsupported type (string) for argument #1 in TweenService.SmoothDamp. SmoothDamp supports number, Vector2, Vector3, and CFrame.")
        assert(select(2, pcall(ts.SmoothDamp, ts, 0, Vector3.zero, 0, 1)) == "Unable to cast Vector3 to float")
        -- ZoomToExtents frames the box's bounding sphere, as Roblox does.
        local cam = workspace.CurrentCamera
        cam.CFrame = CFrame.lookAt(Vector3.new(10, 10, 10), Vector3.zero)
        cam:ZoomToExtents(CFrame.new(5, 0, 0), Vector3.new(10, 2, 2))
        assert((cam.CFrame.Position - Vector3.new(10.230339, 5.230339, 5.230339)).Magnitude < 1e-3, tostring(cam.CFrame.Position))
        assert(cam.Focus == CFrame.new(5, 0, 0))
        cam:ZoomToExtents(CFrame.new(5, 0, 0) * CFrame.Angles(0, 1, 0), Vector3.new(10, 2, 2))
        assert((cam.CFrame.Position - Vector3.new(11.047269, 6.047269, 6.047269)).Magnitude < 1e-3)
        cam.FieldOfView = 30
        cam:ZoomToExtents(CFrame.new(5, 0, 0), Vector3.zero)
        assert(near((cam.CFrame.Position - Vector3.new(5, 0, 0)).Magnitude, 0.5 / math.sin(math.rad(15)), 1e-3))
        -- Interpolate needs a Scriptable camera and fires InterpolationFinished at the end.
        assert(not pcall(cam.Interpolate, cam, CFrame.new(), CFrame.new(), 1))
        cam.CameraType = Enum.CameraType.Scriptable
        local finished = 0
        cam.InterpolationFinished:Connect(function() finished += 1 end)
        cam:Interpolate(CFrame.new(0, 10, 100), CFrame.new(0, 0, 100), 5)
        task.wait(1)
        cam:Interpolate(CFrame.new(0, 10, 50), CFrame.new(0, 0, 50), 2)
        task.wait(1)
        assert(finished == 0)
        local mid = cam.CFrame.Position
        task.wait(1.1)
        assert(finished == 1 and (cam.CFrame.Position - Vector3.new(0, 10, 50)).Magnitude < 1e-3 and cam.Focus.Position == Vector3.new(0, 0, 50))
        assert((cam.CFrame.LookVector - Vector3.new(0, -1, 0)).Magnitude < 1e-3)
        task.wait(5)
        assert(finished == 1 and mid.Y < 10)
    "#,
        ],
        0,
    );
}

#[test]
fn tweens_repeat_and_reverse_from_tween_info() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local info = TweenInfo.new(1, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 2, true, 0.5)
        assert(typeof(info) == "TweenInfo" and info.RepeatCount == 2 and info.Reverses == true and info.DelayTime == 0.5)
        assert(info == TweenInfo.new(1, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 2, true, 0.5) and info ~= TweenInfo.new())
        local plain = TweenInfo.new()
        assert(plain.Time == 1 and plain.EasingStyle == Enum.EasingStyle.Quad and plain.RepeatCount == 0 and plain.Reverses == false)
        local ok, err = pcall(function() info.Time = 2 end)
        assert(not ok and err:find("read%-only"), err)
        ok, err = pcall(TweenInfo.new, 1, Enum.EasingStyle.Linear, nil, "twice")
        assert(not ok and err:find("invalid argument #4 to 'new' %(number expected, got string%)"), err)
        ok, err = pcall(function() return game:GetService("TweenService"):Create(Instance.new("Part"), {}, {}) end)
        assert(not ok and err:find("Unable to cast table to TweenInfo"), err)

        local TweenService = game:GetService("TweenService")
        local part = Instance.new("Part")
        part.Anchored = true
        part.Parent = workspace
        local tween = TweenService:Create(part, info, { Transparency = 1 })
        local states = {}
        tween:GetPropertyChangedSignal("PlaybackState"):Connect(function()
            table.insert(states, string.format("%s@%.2f", tween.PlaybackState.Name, os.clock()))
        end)
        tween:Play()
        task.wait(1.5)
        assert(part.Transparency == 1)
        task.wait(0.5)
        assert(math.abs(part.Transparency - 0.5) < 1e-6)
        assert(tween.Completed:Wait() == Enum.PlaybackState.Completed and part.Transparency == 0)
        local log = table.concat(states, " ")
        assert(log == "Delayed@0.00 Playing@0.52 Delayed@2.53 Playing@3.02 Delayed@5.03 Playing@5.52 Completed@7.52", log)

        -- Without Reverses a repeat starts again from the initial value; -1 repeats forever.
        part.Transparency = 0
        local loop = TweenService:Create(part, TweenInfo.new(1, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, -1), { Transparency = 1 })
        loop:Play()
        task.wait(10.25)
        assert(loop.PlaybackState == Enum.PlaybackState.Playing and math.abs(part.Transparency - 0.25) < 0.02, part.Transparency)
        loop:Pause()
        task.wait(1)
        loop:Play()
        task.wait(0.5)
        assert(math.abs(part.Transparency - 0.75) < 0.02, part.Transparency)
        loop:Cancel()
        assert(loop.PlaybackState == Enum.PlaybackState.Cancelled)
    "#,
        ],
        0,
    );
}

#[test]
fn tags_coming_into_and_out_of_use_fire_tag_events() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local CollectionService = game:GetService("CollectionService")
        local p = game.Players:GetPlayers()[1]
        headless.client(p, [[
            local cs = game:GetService("CollectionService")
            _G.seen = {}
            cs.TagAdded:Connect(function(tag) table.insert(_G.seen, "+" .. tag) end)
            cs.TagRemoved:Connect(function(tag) table.insert(_G.seen, "-" .. tag) end)
        ]])
        local log = {}
        CollectionService.TagAdded:Connect(function(tag) table.insert(log, "+" .. tag) end)
        CollectionService.TagRemoved:Connect(function(tag) table.insert(log, "-" .. tag) end)
        local a, b = Instance.new("Part"), Instance.new("Part")
        a.Parent, b.Parent = workspace, workspace
        a:AddTag("Gem")
        b:AddTag("Gem")
        Instance.new("Folder"):AddTag("Loose")
        assert(#log == 0)
        task.wait()
        assert(table.concat(log, " ") == "+Gem" and table.concat(CollectionService:GetAllTags(), ",") == "Gem")
        a:RemoveTag("Gem")
        task.wait()
        assert(table.concat(log, " ") == "+Gem")
        b.Parent = nil
        task.wait()
        assert(table.concat(log, " ") == "+Gem -Gem" and #CollectionService:GetAllTags() == 0)
        b.Parent = workspace
        CollectionService:AddTag(workspace, "World")
        task.wait()
        assert(table.concat(log, " ") == "+Gem -Gem +Gem +World", table.concat(log, " "))
        assert(table.concat(CollectionService:GetAllTags(), ",") == "Gem,World")
        headless.sync(p)
        task.wait()
        local seen = headless.client(p, [[
            local tags = game:GetService("CollectionService"):GetAllTags()
            return table.concat(_G.seen, " ") .. "|" .. table.concat(tags, ",")
        ]])
        assert(seen:find("^%+Gem") and seen:find("|Gem"), seen)
    "#,
        ],
        0,
    );
}

#[test]
fn collections_track_query_matches_and_run_callbacks_on_members() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local CollectionService = game:GetService("CollectionService")
        local log = {}
        local wall = Instance.new("Model")
        wall.Name = "Wall"
        wall.Parent = workspace
        local brick = Instance.new("Part")
        brick.Name, brick.Anchored, brick.CanCollide = "Brick", true, false
        brick.Parent = wall
        local bricks = CollectionService:CreateCollection("Model#Wall > Part#Brick, Part.Gem")
        assert(typeof(bricks) == "Collection" and bricks.Root == workspace and bricks.Enabled)
        assert(bricks.Query == "Model#Wall > Part#Brick, Part.Gem" and bricks:GetCount() == 1)
        function bricks.OnAdded(p) table.insert(log, "+" .. p.Name) end
        function bricks.OnRemoved(p) table.insert(log, "-" .. p.Name) end
        assert(table.concat(log, " ") == "+Brick")
        assert(not pcall(function() bricks.OnAdded = print end))
        local ok, err = pcall(function() function bricks.OnTuched() end end)
        assert(not ok and err:find("Tuched"), err)
        assert(not pcall(function() bricks.OnPropertyChanged.Colour = print end))
        assert(not pcall(function() bricks.Enabled = 1 end) and not pcall(function() bricks.Query = "Part" end))

        local touched, colors, flags, beats = {}, 0, 0, 0
        function bricks.OnTouched(p, other) table.insert(touched, p.Name .. ">" .. other.Name) end
        function bricks.OnPropertyChanged.Color(p) colors += 1 end
        function bricks.OnAttributeChanged.Lit(p) flags += 1 end
        local gem = Instance.new("Part")
        gem.Name = "Gem"
        gem.Parent = workspace
        gem:AddTag("Gem")
        assert(bricks:GetCount() == 1)
        task.wait()
        assert(bricks:GetCount() == 2 and table.concat(log, " ") == "+Brick +Gem")
        assert(CollectionService:GetCollections(gem)[1] == bricks and #CollectionService:GetCollections(wall) == 0)
        gem.Color = Color3.new(1, 0, 0)
        gem:SetAttribute("Lit", true)
        Instance.new("Part").Color = Color3.new(0, 1, 0)
        task.wait()
        assert(colors == 1 and flags == 1, colors .. " " .. flags)
        function bricks.OnHeartbeat(p, dt) assert(dt > 0) beats += 1 end
        task.wait()
        assert(beats == 2, beats)
        local ball = Instance.new("Part")
        ball.Name, ball.Anchored = "Ball", true
        ball.Parent = workspace
        ball.Anchored = false
        task.wait(.1)
        assert(table.find(touched, "Brick>Ball"), table.concat(touched, " "))

        gem:RemoveTag("Gem")
        task.wait()
        assert(table.concat(log, " ") == "+Brick +Gem -Gem" and bricks:GetCount() == 1)
        gem.Color = Color3.new(0, 0, 1)
        task.wait()
        assert(colors == 1)
        bricks.Enabled = false
        assert(bricks:GetCount() == 0)
        task.wait()
        assert(table.concat(log, " ") == "+Brick +Gem -Gem -Brick")
        bricks.Enabled = true
        task.wait()
        assert(bricks:GetCount() == 1 and table.concat(log, " ") == "+Brick +Gem -Gem -Brick +Brick")
        local seen = 0
        bricks:ForEach(function(p) seen += 1 p.Parent = nil end)
        assert(seen == 1)
        ok, err = pcall(function() bricks:ForEach(function() task.wait() end) end)
        assert(not ok and err:find("yield"), err)
        task.wait()
        assert(bricks:GetCount() == 0)
        bricks:Destroy()
        assert(not pcall(function() bricks:ForEach(print) end))

        -- Comparisons, :has, :not and :in-radius
        local clear = CollectionService:CreateCollection("BasePart[Transparency >= 0.5]:not(.Solid)")
        local handles = CollectionService:CreateCollection("Model:has(> Part#Handle)")
        local near = CollectionService:CreateCollection("Part.Ball:in-radius(10, #Target)")
        local target = Instance.new("Part")
        target.Name, target.Anchored, target.Position = "Target", true, Vector3.new(0, 50, 0)
        target.Parent = workspace
        ball:AddTag("Ball")
        ball.Anchored = true
        ball.Position = Vector3.new(4, 50, 0)
        ball.Transparency = 0.5
        local sword = Instance.new("Model")
        local handle = Instance.new("Part")
        handle.Name = "Handle"
        handle.Parent = sword
        sword.Parent = workspace
        task.wait()
        assert(clear:GetCount() == 1 and handles:GetCount() == 1 and near:GetCount() == 1)
        ball:AddTag("Solid")
        ball.Position = Vector3.new(40, 50, 0)
        handle.Parent = nil
        task.wait()
        assert(clear:GetCount() == 0 and handles:GetCount() == 0 and near:GetCount() == 0)
        assert(not pcall(CollectionService.CreateCollection, CollectionService, "Part[Size = 1]"))
        assert(not pcall(CollectionService.CreateCollection, CollectionService, "Part:hover"))
        assert(not pcall(CollectionService.CreateCollection, CollectionService, "[Anchored true]"))

        -- A collection under a folder ends when the folder is destroyed.
        local folder = Instance.new("Folder")
        Instance.new("Part", folder)
        local inside = CollectionService:CreateCollection("Part", folder)
        local gone = 0
        function inside.OnRemoved() gone += 1 end
        assert(inside:GetCount() == 1)
        folder:Destroy()
        task.wait()
        assert(gone == 1 and inside:GetCount() == 0)

        local p = game.Players:GetPlayers()[1]
        local count = headless.client(p, [[
            local folder = Instance.new("Folder")
            local list = game:GetService("CollectionService"):CreateCollection("Part", folder)
            Instance.new("Part", folder)
            task.wait()
            return list:GetCount()
        ]])
        assert(count == 1, count)
    "#,
        ],
        0,
    );
}

#[test]
fn progression_and_journey_analytics_are_recorded_and_checked() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local analytics = game:GetService("AnalyticsService")
        local p = game.Players:GetPlayers()[1]
        local fields = { [Enum.AnalyticsCustomFieldKeys.CustomField01.Name] = "Easy" }
        analytics:LogProgressionStartEvent(p, "World1", 1, "Meadow", fields)
        analytics:LogProgressionCompleteEvent(p, "World1", 1, "Meadow")
        analytics:LogProgressionFailEvent(p, "World1", 2)
        analytics:LogProgressionEvent(p, "World1", Enum.AnalyticsProgressionType.Custom, 3, "Cave")
        analytics:LogJourneyEvent(p, "Tutorial", "Shop", "session-1", fields)
        analytics:LogJourneyEvent(p, "Tutorial", "Arena")
        local log = headless.analytics
        assert(#log == 6 and log[1].method == "LogProgressionStartEvent" and log[1].userId == p.UserId)
        assert(log[1].args[1] == "World1" and log[1].args[2] == Enum.AnalyticsProgressionType.Start)
        assert(log[1].args[3] == 1 and log[1].args[4] == "Meadow" and log[1].args[5] == fields)
        assert(log[2].args[2] == Enum.AnalyticsProgressionType.Complete and log[3].args[2] == Enum.AnalyticsProgressionType.Fail)
        assert(log[4].method == "LogProgressionEvent" and log[4].args[2] == Enum.AnalyticsProgressionType.Custom)
        assert(log[5].method == "LogJourneyEvent" and log[5].args[2] == "Shop" and log[5].args[3] == "session-1")
        assert(log[6].args[3] == nil)
        for _, call in {
            function() analytics:LogProgressionStartEvent(p, "", 1, "x") end,
            function() analytics:LogProgressionStartEvent(p, "a,b", 1, "x") end,
            function() analytics:LogProgressionStartEvent(p, "World1", 1.5, "x") end,
            function() analytics:LogProgressionEvent(p, "World1", "Start", 1, "x") end,
            function() analytics:LogJourneyEvent(p, "Tutorial", "__start") end,
            function() analytics:LogJourneyEvent(p, "Tutorial", "Shop", "bad\nid") end,
            function() analytics:LogJourneyEvent(nil, "Tutorial", "Shop") end,
        } do
            assert(not pcall(call))
        end
        assert(#headless.analytics == 6)
    "#,
        ],
        0,
    );
}

#[test]
fn humanoid_emotes_floor_velocity_body_parts_and_rigs() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local Players = game:GetService("Players")
        local desc = Instance.new("HumanoidDescription")
        desc:SetEmotes({ Wave = { 507770239 }, Salute = { 3360689775 } })
        local model = Players:CreateHumanoidModelFromDescriptionAsync(desc, Enum.HumanoidRigType.R15)
        model.Parent = workspace
        local humanoid = model.Humanoid
        humanoid:ApplyDescriptionAsync(desc)
        -- Emotes play through the Animate script's PlayEmote hook.
        assert(humanoid:PlayEmoteAsync("Wave") == false)
        local animate = Instance.new("LocalScript")
        animate.Name = "Animate"
        animate.Parent = model
        local hook = Instance.new("BindableFunction")
        hook.Name = "PlayEmote"
        hook.Parent = animate
        local played
        hook.OnInvoke = function(animation)
            played = animation.AnimationId
            return animation.Name == "Wave"
        end
        assert(humanoid:PlayEmoteAsync("Wave") == true and played == "rbxassetid://507770239")
        assert(humanoid:PlayEmoteAsync("Salute") == false and played == "rbxassetid://3360689775")
        local ok, err = pcall(humanoid.PlayEmoteAsync, humanoid, "Dance")
        assert(not ok and err:find("Dance"), err)
        -- Velocity relative to the floor it last stood on.
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size = true, Vector3.new(200, 1, 200)
        floor.CFrame = model:GetPivot() * CFrame.new(0, -3.5, 0)
        floor.AssemblyLinearVelocity = Vector3.new(0, 0, 4)
        floor.Parent = workspace
        task.wait(0.5)
        local rel = humanoid:GetRelativeVelocityAtFloor()
        assert((rel - (model.HumanoidRootPart.AssemblyLinearVelocity - Vector3.new(0, 0, 4))).Magnitude < 1e-4, tostring(rel))
        -- Replacing a body part keeps its name, place and joints.
        local hand = model.LeftHand
        local weld = Instance.new("Weld")
        weld.Part0, weld.Part1, weld.Parent = model.LeftLowerArm, hand, model.LeftLowerArm
        local newHand = Instance.new("Part")
        assert(humanoid:ReplaceBodyPartR15(Enum.BodyPartR15.LeftHand, newHand))
        assert(newHand.Name == "LeftHand" and newHand.Parent == model and hand.Parent == nil and weld.Part1 == newHand)
        assert(newHand.CFrame == hand.CFrame)
        local wrist = newHand:FindFirstChild("LeftWrist")
        assert(wrist and wrist.Attachment1.Parent == newHand and wrist.Attachment1.Name == "LeftWristRigAttachment")
        assert(humanoid:GetBodyPartR15(newHand) == Enum.BodyPartR15.LeftHand)
        assert(not humanoid:ReplaceBodyPartR15(Enum.BodyPartR15.Unknown, Instance.new("Part")))
        model.RightFoot:Destroy()
        assert(not humanoid:ReplaceBodyPartR15(Enum.BodyPartR15.RightFoot, Instance.new("Part")))
        -- Rigs are built from matching RigAttachments, outward from the root. The
        -- generated rig's own joints go first.
        for _, o in model:GetDescendants() do
            if o:IsA("Constraint") or o:IsA("NoCollisionConstraint") then
                o:Destroy()
            end
        end
        for _, part in model:GetChildren() do
            for _, o in part:GetChildren() do
                if o:IsA("Attachment") and o.Name:find("RigAttachment$") then
                    o:Destroy()
                end
            end
        end
        local function attach(part, name)
            local a = Instance.new("Attachment")
            a.Name, a.Parent = name, part
            return a
        end
        local rootAtt = attach(model.HumanoidRootPart, "RootRigAttachment")
        local lowerRoot = attach(model.LowerTorso, "RootRigAttachment")
        local waist0 = attach(model.LowerTorso, "WaistRigAttachment")
        local waist1 = attach(model.UpperTorso, "WaistRigAttachment")
        attach(model.UpperTorso, "NeckRigAttachment")
        humanoid:BuildRigFromAttachments()
        local root = model.LowerTorso:FindFirstChild("Root")
        assert(root and root:IsA("AnimationConstraint") and root.Attachment0 == rootAtt and root.Attachment1 == lowerRoot and root.IsKinematic)
        local waist = model.UpperTorso:FindFirstChild("Waist")
        assert(waist and waist.Attachment0 == waist0 and waist.Attachment1 == waist1)
        assert(not model.UpperTorso:FindFirstChild("Neck"))
        humanoid:BuildRigFromAttachments()
        -- The rig's three waist attachments, the two above and Root.
        assert(#model.LowerTorso:GetChildren() == 6, #model.LowerTorso:GetChildren())
        -- Without an avatar collider, the normal Dead state decides collision.
        assert(humanoid:GetCanCollideOnDeath(model.Head, true) == true)
        assert(humanoid:GetCanCollideOnDeath(model.HumanoidRootPart, false) == false)
        assert(not pcall(humanoid.GetCanCollideOnDeath, humanoid, nil, true))
        -- StrafingNoPhysics is unused and reverts to RunningNoPhysics.
        local strafed = false
        humanoid.Strafing:Connect(function() strafed = true end)
        humanoid:ChangeState(Enum.HumanoidStateType.StrafingNoPhysics)
        assert(humanoid:GetState() == Enum.HumanoidStateType.RunningNoPhysics and not strafed)
        model.HumanoidRootPart:Destroy()
        assert(humanoid:GetRelativeVelocityAtFloor() == Vector3.zero)
        assert(not pcall(humanoid.BuildRigFromAttachments, humanoid))
    "#,
        ],
        0,
    );
}

#[test]
fn character_accessories_limbs_moves_and_touches() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        local c = p.Character
        local h = c.Humanoid
        assert(h:GetBodyPartR15(c.LeftFoot) == Enum.BodyPartR15.LeftFoot)
        assert(h:GetBodyPartR15(c.HumanoidRootPart) == Enum.BodyPartR15.RootPart)
        assert(h:GetBodyPartR15(workspace) == Enum.BodyPartR15.Unknown)
        assert(h:GetLimb(c.LeftLowerArm) == Enum.Limb.LeftArm)
        assert(h:GetLimb(c.UpperTorso) == Enum.Limb.Torso)
        assert(h:GetLimb(c.HumanoidRootPart) == Enum.Limb.Unknown)
        assert(not pcall(h.GetLimb, h, workspace.Terrain))
        -- An accessory welds its Handle to the body part with a matching attachment.
        assert(#h:GetAccessories() == 0)
        local hat, handle = Instance.new("Accessory"), Instance.new("Part")
        handle.Name, handle.Parent = "Handle", hat
        local a, b = Instance.new("Attachment"), Instance.new("Attachment")
        a.Name, a.CFrame, a.Parent = "HatAttachment", CFrame.new(0, -0.5, 0), handle
        b.Name, b.CFrame, b.Parent = "HatAttachment", CFrame.new(0, 0.6, 0), c.Head
        h:AddAccessory(hat)
        local weld = handle:FindFirstChild("AccessoryWeld")
        assert(hat.Parent == c and weld and weld.Part0 == handle and weld.Part1 == c.Head)
        assert(weld.C0 == a.CFrame and weld.C1 == b.CFrame)
        assert((handle.Position - c.Head.Position - Vector3.new(0, 1.1, 0)).Magnitude < 1e-4)
        -- Without a matching attachment it stays loose on the character.
        local loose = Instance.new("Accessory")
        h:AddAccessory(loose)
        assert(loose.Parent == c and #h:GetAccessories() == 2)
        assert(not pcall(h.AddAccessory, h, Instance.new("Part")))
        h:RemoveAccessories()
        assert(#h:GetAccessories() == 0 and hat.Parent == nil and loose.Parent == nil)
        -- Move velocity follows the walk direction, turned by the camera when asked.
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position = true, Vector3.new(200, 1, 200), Vector3.new(0, -0.5, 0)
        floor.Parent = workspace
        c:PivotTo(CFrame.new(0, 3, 0))
        assert(h:GetMoveVelocity() == Vector3.zero)
        workspace.CurrentCamera.CFrame = CFrame.Angles(0, math.rad(90), 0)
        p:Move(Vector3.new(0, 0, -1), true)
        assert((h:GetMoveVelocity() - Vector3.new(-16, 0, 0)).Magnitude < 1e-3)
        p:Move(Vector3.new(0.5, 0, 0))
        assert((h:GetMoveVelocity() - Vector3.new(8, 0, 0)).Magnitude < 1e-3)
        -- Touched reports the part and the limb, never the character's own parts.
        local log = {}
        h.Touched:Connect(function(other, limb)
            assert(not other:IsDescendantOf(c) and limb.Parent == c)
            log[other.Name] = (log[other.Name] or 0) + 1
        end)
        local gate = Instance.new("Part")
        gate.Name, gate.Anchored, gate.CanCollide = "Gate", true, false
        gate.Size, gate.Position = Vector3.new(1, 10, 10), Vector3.new(5, 5, 0)
        gate.Parent = workspace
        task.wait(1.5)
        assert(log.Gate and log.Gate >= 1 and log.Part and log.Part >= 1)
        -- Animators find loaded tracks by animation ID.
        local animator = Instance.new("Animator")
        animator.Parent = h
        local anim = Instance.new("Animation")
        anim.AnimationId = "rbxassetid://123"
        assert(animator:GetTrackByAnimationId("rbxassetid://123") == nil)
        local track = animator:LoadAnimation(anim)
        animator:LoadAnimation(anim)
        assert(animator:GetTrackByAnimationId("rbxassetid://123") == track)
        assert(animator:GetTrackByAnimationId("http://www.roblox.com/asset/?id=123") == track)
        assert(animator:GetTrackByAnimationId("rbxassetid://9") == nil)
        -- A player without a character only warns.
        p.Character = nil
        p:Move(Vector3.xAxis)
    "#,
        ],
        0,
    );
}

#[test]
fn humanoid_root_part_is_the_humanoid_root_part_on_every_copy() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        local c = p.Character
        assert(c.Humanoid.RootPart == c.HumanoidRootPart)
        task.wait()
        -- A client's copy points at its own HumanoidRootPart.
        assert(headless.client(p, [[
            local c = game.Players.LocalPlayer.Character
            return c.Humanoid.RootPart == c.HumanoidRootPart
        ]]))
        -- So does a humanoid in a model nothing has moved yet, and one without the part has none.
        local npc = Instance.new("Model")
        local h = Instance.new("Humanoid")
        h.Parent = npc
        assert(h.RootPart == nil)
        local root = Instance.new("Part")
        root.Name, root.Parent = "HumanoidRootPart", npc
        assert(h.RootPart == root)
        root:Destroy()
        assert(h.RootPart == nil)
    "#,
        ],
        0,
    );
}

#[test]
fn characters_load_with_avatars_descriptions_and_avatar_rules() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local Players = game:GetService("Players")
        local p = Players:GetPlayers()[1]
        local green = Color3.new(0, 1, 0)
        headless.avatars = { [p.UserId] = { HeadColor = green, HatAccessory = "11,12", Shirt = 7, HeightScale = 1.05 } }
        headless.outfits = { [99] = { TorsoColor = Color3.new(0, 0, 1) } }
        -- Characters load with the player's avatar, cached until cleared.
        p:LoadCharacterAsync()
        assert(p.Character.Head.Color == green)
        headless.avatars[p.UserId].HeadColor = Color3.new(1, 0, 0)
        p:LoadCharacterAsync()
        assert(p.Character.Head.Color == green)
        p:ClearCachedAvatarAppearance()
        p:LoadCharacterAsync()
        assert(p.Character.Head.Color == Color3.new(1, 0, 0))
        -- Loading with a description uses that description.
        local outfit = Players:GetHumanoidDescriptionFromOutfitIdAsync(99)
        assert(outfit.TorsoColor == Color3.new(0, 0, 1))
        assert(not pcall(Players.GetHumanoidDescriptionFromOutfitIdAsync, Players, 5))
        local added = 0
        p.CharacterAppearanceLoaded:Connect(function() added += 1 end)
        local before = os.clock()
        p:LoadCharacterWithHumanoidDescriptionAsync(outfit)
        assert(os.clock() > before and added == 1)
        assert(p.Character.UpperTorso.Color == Color3.new(0, 0, 1))
        assert(p.Character.Humanoid:GetAppliedDescription().TorsoColor == Color3.new(0, 0, 1))
        assert(not pcall(p.LoadCharacterWithHumanoidDescriptionAsync, p, workspace))
        -- A description that uses avatar settings must carry valid rules.
        local rules = Instance.new("AvatarRules")
        rules.Parent = outfit
        outfit.UseAvatarSettings = true
        local ok, err = pcall(p.LoadCharacterWithHumanoidDescriptionAsync, p, outfit)
        assert(not ok and err:find("no rules category"), err)
        -- Avatar rules from an instance or a table.
        Instance.new("AvatarCollisionRules").Parent = rules
        p:LoadCharacterWithAvatarRulesAsync(rules)
        assert(added == 2 and p.Character.Head.Color == Color3.new(1, 0, 0))
        p:LoadCharacterWithAvatarRulesAsync({
            AvatarRules = {
                AvatarBodyRules = { ScaleMode = "CustomScale", CustomWorldHeight = NumberRange.new(5, 6) },
                AvatarCollisionRules = { CollisionMode = 1 },
            },
        })
        Instance.new("AvatarCollisionRules").Parent = rules
        ok, err = pcall(p.LoadCharacterWithAvatarRulesAsync, p, rules)
        assert(not ok and err:find("more than one AvatarCollisionRules"), err)
        ok, err = pcall(p.LoadCharacterWithAvatarRulesAsync, p, {
            AvatarRules = { AvatarBodyRules = { Nope = 1, ScaleMode = "Huge" }, Lighting = {} },
        })
        assert(not ok and err:find("Nope is not a property of AvatarBodyRules") and err:find("Huge is not a valid AvatarBodyRules.ScaleMode")
            and err:find("Lighting is not an avatar rules category"), err)
        assert(not pcall(p.LoadCharacterWithAvatarRulesAsync, p))
        assert(added == 3)
        local humanoid = p.Character.Humanoid
        humanoid:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAnimationRules = {} } })
        humanoid:ApplyAvatarRulesAsync()
        assert(not pcall(humanoid.ApplyAvatarRulesAsync, humanoid, { AvatarRules = {} }))
        p.Character.HumanoidRootPart:Destroy()
        assert(not pcall(humanoid.ApplyAvatarRulesAsync, humanoid))
        -- A client may only apply rules to a Humanoid it created, and only the server loads characters.
        p:LoadCharacterAsync()
        task.wait()
        assert(headless.client(p, [[
            local me = game.Players.LocalPlayer
            local own = game.Players:CreateHumanoidModelFromDescriptionAsync(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15)
            own.Humanoid:ApplyAvatarRulesAsync()
            return not pcall(me.Character.Humanoid.ApplyAvatarRulesAsync, me.Character.Humanoid)
                and not pcall(me.LoadCharacterWithAvatarRulesAsync, me, { AvatarRules = { AvatarBodyRules = {} } })
        ]]))
        -- Clearing the appearance removes accessories, clothing and body colors only.
        local character = p.Character
        for _, class in { "Accessory", "Shirt", "Pants", "ShirtGraphic", "BodyColors", "Folder" } do
            Instance.new(class).Parent = character
        end
        p:ClearCharacterAppearance()
        assert(#character:GetChildren() == 18 and character:FindFirstChild("Folder") and character:FindFirstChild("Head"), #character:GetChildren())
        -- Models and appearance info from a user's avatar.
        local model = Players:CreateHumanoidModelFromUserIdAsync(p.UserId)
        assert(model.Head.Color == Color3.new(1, 0, 0) and model.Humanoid:GetAppliedDescription().Shirt == 7)
        local info = Players:GetCharacterAppearanceInfoAsync(p.UserId)
        assert(info.playerAvatarType == "R15" and math.abs(info.scales.height - 1.05) < 1e-6 and info.bodyColors.headColorId == 1004)
        assert(#info.assets == 3 and info.assets[1].id == 11 and info.assets[2].assetType.name == "Hat" and info.assets[3].assetType.id == 11)
        headless.appearanceInfo = { [5] = { playerAvatarType = "R6", assets = {} } }
        local fixture = Players:GetCharacterAppearanceInfoAsync(5)
        fixture.assets[1] = 1
        assert(Players:GetCharacterAppearanceInfoAsync(5).playerAvatarType == "R6" and #headless.appearanceInfo[5].assets == 0)
        assert(table.find(headless.avatarLookups, p.UserId))
    "#,
        ],
        0,
    );
}

#[test]
fn avatar_collision_rules_add_a_single_collider_and_hitbox() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local p = game:GetService("Players"):GetPlayers()[1]
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, Vector3.new(50, 1, 50), Vector3.new(0, -0.5, 0), workspace
        -- SingleCollider adds a CollisionPart, top level with the body's, and stops
        -- every other part colliding; the parts still detect touches and queries.
        p:LoadCharacterWithAvatarRulesAsync({ AvatarRules = { AvatarCollisionRules = { CollisionMode = "SingleCollider" } } })
        local c = p.Character
        local root = c.HumanoidRootPart
        local collider = c:FindFirstChild("CollisionPart")
        assert(collider and collider.Size == Vector3.new(2, 3, 1) and collider.Transparency == 1 and collider.CanCollide)
        assert(not collider.CanTouch and not collider.CanQuery)
        local top = c.Head.CFrame.Y + c.Head.Size.Y / 2
        assert(math.abs(collider.Position.Y + 1.5 - top) < 0.01, collider.Position.Y)
        assert(c.Head.CanTouch and c.Head.CanQuery)
        local weld = collider:FindFirstChildOfClass("WeldConstraint")
        assert(weld and weld.Part0 == root and weld.Part1 == collider and collider.AssemblyRootPart == root)
        -- It moves with the character.
        local offset = root.CFrame:ToObjectSpace(collider.CFrame)
        c.Humanoid:MoveTo(Vector3.new(10, 0, 0))
        task.wait(0.5)
        assert((root.CFrame:ToObjectSpace(collider.CFrame).Position - offset.Position).Magnitude < 0.01)
        -- UseHitbox adds a noncolliding, massless HitboxPart, the only part that detects
        -- touches and queries, removed when the character dies. A collider taller than
        -- the body reaches down to the floor. Accessories stop colliding too.
        local hat = Instance.new("Accessory")
        local handle = Instance.new("Part")
        handle.Name, handle.Size, handle.CanCollide, handle.Parent = "Handle", Vector3.one, true, hat
        hat.Parent = c
        c.Humanoid:ApplyAvatarRulesAsync({ AvatarRules = { AvatarCollisionRules = {
            CollisionMode = Enum.AvatarSettingsCollisionMode.SingleCollider,
            TouchAndQueryDetectionMode = "UseHitbox",
            SingleColliderSize = Vector3.new(2, 20, 2),
            HitboxSize = Vector3.new(4, 6, 4),
        } } })
        collider = c.CollisionPart
        local hitbox = c:FindFirstChild("HitboxPart")
        assert(collider.Size.Y == 20 and not handle.CanCollide and not handle.CanTouch)
        local bottom = math.huge
        for _, part in c:GetChildren() do
            if part:IsA("BasePart") and part ~= collider and part ~= hitbox then
                bottom = math.min(bottom, part.Position.Y - part.Size.Y / 2)
            end
        end
        assert(math.abs(collider.Position.Y - 10 - bottom) < 0.01, collider.Position.Y)
        assert(hitbox and hitbox.Size == Vector3.new(4, 6, 4) and hitbox.Massless and not hitbox.CanCollide)
        assert(hitbox.CanTouch and hitbox.CanQuery and not collider.CanTouch and not c.Head.CanTouch and not c.Head.CanQuery)
        -- The default rules undo the last application.
        c.Humanoid:ApplyAvatarRulesAsync()
        assert(not c:FindFirstChild("CollisionPart") and not c:FindFirstChild("HitboxPart"))
        assert(handle.CanCollide and handle.CanTouch and c.Head.CanTouch and c.Head.CanQuery)
        c.Humanoid:ApplyAvatarRulesAsync({ AvatarRules = { AvatarCollisionRules = { CollisionMode = 1, TouchAndQueryDetectionMode = 1 } } })
        assert(c.CollisionPart.CanTouch and not c.Head.CanTouch)
        c.Humanoid:ApplyAvatarRulesAsync({ AvatarRules = { AvatarCollisionRules = { CollisionMode = 1, TouchAndQueryDetectionMode = 2 } } })
        hitbox = c.HitboxPart
        c.Humanoid.Health = 0
        task.wait()
        assert(not hitbox.Parent)
        -- Rules don't reach a character that loads no appearance.
        p.CanLoadCharacterAppearance = false
        p:LoadCharacterWithAvatarRulesAsync({ AvatarRules = { AvatarCollisionRules = { CollisionMode = "SingleCollider" } } })
        assert(not p.Character:FindFirstChild("CollisionPart"))
    "#,
        ],
        0,
    );
}

#[test]
fn avatar_accessory_and_clothing_rules_override_strip_and_limit() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local Players = game:GetService("Players")
        local p = Players:GetPlayers()[1]
        local function hat(name, size, kind)
            local a = Instance.new("Accessory")
            a.Name, a.AccessoryType = name, kind or Enum.AccessoryType.Hat
            local handle = Instance.new("Part")
            handle.Name, handle.Size, handle.Parent = "Handle", size, a
            Instance.new("Attachment", handle).Name = "HatAttachment"
            for _, class in { "Sound", "Script", "LocalScript", "ModuleScript", "ParticleEmitter", "PointLight", "Beam", "Fire" } do
                Instance.new(class).Parent = handle
            end
            local look = Instance.new("SurfaceAppearance")
            look.EmissiveStrength, look.Parent = 2, handle
            return a
        end
        local shirt = Instance.new("Shirt")
        shirt.ShirtTemplate = "rbxassetid://5"
        local jacket = hat("Jacket", Vector3.one, Enum.AccessoryType.Jacket)
        Instance.new("WrapLayer").Parent = jacket.Handle
        headless.assets = { [101] = hat("Crown", Vector3.one), [201] = shirt, [301] = jacket }
        p:LoadCharacterAsync()
        local c = p.Character
        local h = c.Humanoid
        h:AddAccessory(hat("Big", Vector3.new(6, 6, 6)))
        h:AddAccessory(hat("Hair", Vector3.one, Enum.AccessoryType.Hair))
        -- Overrides replace a slot from the asset fixtures; -1 keeps it, 0 empties it.
        h:ApplyAvatarRulesAsync({ AvatarRules = {
            AvatarAccessoryRules = { HeadAccessoryOverride = 101, EnableSound = false, EnableVFX = false, EnableEmissives = false },
            AvatarClothingRules = { ClassicShirtOverride = 201, JacketAccessoryOverride = 301 },
        } })
        local names = {}
        for _, a in h:GetAccessories() do
            names[a.Name] = a
        end
        assert(names.Crown and names.Hair and names.Jacket and not names.Big)
        assert(c.Shirt.ShirtTemplate == "rbxassetid://5" and shirt.Parent == nil)
        -- Sounds, scripts and VFX leave accessories; module scripts and beams stay, and
        -- nothing glows.
        local kinds = {}
        for _, d in names.Crown.Handle:GetChildren() do
            kinds[d.ClassName] = true
        end
        assert(kinds.ModuleScript and kinds.Beam and kinds.Weld and not kinds.Sound and not kinds.Script and not kinds.LocalScript)
        assert(not kinds.ParticleEmitter and not kinds.PointLight and not kinds.Fire)
        assert(names.Crown.Handle.SurfaceAppearance.EmissiveStrength == 0 and names.Hair.Handle.SurfaceAppearance.EmissiveStrength == 0)
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAccessoryRules = { HairAccessoryOverride = 0 } } })
        assert(not names.Hair.Parent and names.Crown.Parent == c)
        -- CustomLimit shrinks a rigid accessory that leaves the widened body box toward its
        -- attachment, or removes it; layered clothing is not checked.
        local big = hat("Big", Vector3.new(6, 6, 6))
        h:AddAccessory(big)
        local at = c.Head.CFrame:PointToObjectSpace(big.Handle.HatAttachment.WorldPosition)
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAccessoryRules = {
            AccessoryMode = "CustomLimit", LimitMethod = "Scale", LimitBounds = Vector3.new(0, 50, 0),
        } } })
        assert(big.Parent == c and big.Handle.Size.X < 2 and big.Handle.Size.X > 1, tostring(big.Handle.Size))
        assert((c.Head.CFrame:PointToObjectSpace(big.Handle.HatAttachment.WorldPosition) - at).Magnitude < 1e-3)
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAccessoryRules = { AccessoryMode = "CustomLimit" } } })
        assert(not big.Parent and not names.Crown.Parent and names.Jacket.Parent == c)
        -- On an R6 rig only the classic clothing overrides apply.
        local r6 = Players:CreateHumanoidModelFromDescriptionAsync(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R6)
        r6.Parent = workspace
        r6.Humanoid:AddAccessory(hat("Old", Vector3.one))
        r6.Humanoid:ApplyAvatarRulesAsync({ AvatarRules = {
            AvatarAccessoryRules = { HeadAccessoryOverride = 0 },
            AvatarClothingRules = { ClassicShirtOverride = 201 },
        } })
        assert(r6:FindFirstChild("Old") and r6:FindFirstChildOfClass("Shirt"))
        -- A missing asset is recorded and its slot left empty.
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAccessoryRules = { HeadAccessoryOverride = 999 } } })
        assert(headless.missingAssets["999"])
    "#,
        ],
        0,
    );
}

#[test]
fn avatar_body_part_overrides_load_or_restore_parts() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local V = Vector3.new
        local function head(size)
            local m = Instance.new("Model")
            local folder = Instance.new("Folder")
            folder.Name, folder.Parent = "R15ArtistIntent", m
            local p = Instance.new("MeshPart")
            p.Name, p.Size, p.Parent = "Head", size, folder
            local a = Instance.new("Attachment")
            a.Name, a.Position, a.Parent = "NeckRigAttachment", V(0, -size.Y / 2, 0), p
            return m
        end
        local mesh = Instance.new("CharacterMesh")
        mesh.BodyPart = Enum.BodyPart.Head
        headless.assets = { [11] = head(V(2, 2, 2)), [12] = head(V(1, 3, 1)), [13] = mesh }
        local p = game:GetService("Players"):GetPlayers()[1]
        -- At BodyTypeScale 0 the parts keep the size they were made at.
        headless.avatars = { [p.UserId] = { Head = 11, BodyTypeScale = 0 } }
        p:LoadCharacterAsync()
        local c = p.Character
        local h = c.Humanoid
        assert(c.Head:IsA("MeshPart") and c.Head.Size == V(2, 2, 2))
        -- -1 keeps the avatar's head, a positive ID loads another and 0 the standard one.
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarBodyRules = {} } })
        assert(c.Head.Size == V(2, 2, 2))
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarBodyRules = { HeadOverride = 12 } } })
        assert(c.Head.Size == V(1, 3, 1))
        local neck = c.Head.Neck
        assert((neck.Attachment0.WorldPosition - neck.Attachment1.WorldPosition).Magnitude < 1e-3)
        assert(math.abs(c.Head.Position.Y - (c.UpperTorso.Position.Y + 0.8 + 1.5)) < 1e-3, tostring(c.Head.Position))
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarBodyRules = { HeadOverride = 0 } } })
        assert(c.Head.ClassName == "Part" and (c.Head.Size - V(1.1962, 1.2029, 1.1979)).Magnitude < 1e-4)
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarBodyRules = { HeadOverride = 99 } } })
        assert(c.Head.ClassName == "Part" and headless.missingAssets["99"])
        -- On an R6 rig the override swaps the CharacterMesh.
        headless.avatarType = Enum.GameAvatarType.R6
        p:LoadCharacterAsync()
        c, h = p.Character, p.Character.Humanoid
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarBodyRules = { HeadOverride = 13 } } })
        assert(c:FindFirstChildOfClass("CharacterMesh").BodyPart == Enum.BodyPart.Head)
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarBodyRules = { HeadOverride = 0 } } })
        assert(not c:FindFirstChildOfClass("CharacterMesh"))
    "#,
        ],
        0,
    );
}

#[test]
fn avatar_animation_rules_pick_packs_and_override_clips() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local Packs = Enum.AvatarSettingsAnimationPacksMode
        local sp = game:GetService("StarterPlayer")
        local p = game:GetService("Players"):GetPlayers()[1]
        p:LoadCharacterAsync()
        local c, h = p.Character, p.Character.Humanoid
        -- A game's own Animate script, as StarterCharacterScripts gives it.
        local animate = Instance.new("LocalScript")
        animate.Name = "Animate"
        local function clip(value, name, id)
            local v = animate:FindFirstChild(value) or Instance.new("StringValue")
            v.Name, v.Parent = value, animate
            local a = Instance.new("Animation")
            a.Name, a.AnimationId, a.Parent = name, "rbxassetid://" .. id, v
            return a
        end
        local walk, run, idle, alt = clip("walk", "WalkAnim", 1), clip("run", "RunAnim", 2), clip("idle", "Animation1", 3), clip("idle", "Animation2", 4)
        local jump, mood = clip("jump", "JumpAnim", 5), clip("mood", "Animation1", 6)
        animate.Parent = c
        -- -1 leaves a clip, 0 restores the standard R15 clip and a positive ID sets one.
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAnimationRules = {
            WalkAnimationOverride = 0, RunAnimationOverride = 77, IdleAltAnimationOverride = 0,
            MoodAnimationOverride = 0, JumpAnimationOverride = 88,
        } } })
        assert(walk.AnimationId == "rbxassetid://913402848", walk.AnimationId)
        assert(run.AnimationId == "rbxassetid://77" and jump.AnimationId == "rbxassetid://88")
        assert(idle.AnimationId == "rbxassetid://3" and alt.AnimationId == "rbxassetid://507766666")
        assert(mood.AnimationId == "rbxassetid://14366558676")
        -- Standard R15 turns custom animations off for the whole experience, and other modes back on.
        assert(sp.AllowCustomAnimations)
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAnimationRules = { AnimationPacksMode = Packs.StandardR15 } } })
        assert(not sp.AllowCustomAnimations and run.AnimationId == "rbxassetid://77")
        p:LoadCharacterWithAvatarRulesAsync({ AvatarRules = { AvatarCollisionRules = {} } })
        assert(sp.AllowCustomAnimations, "omitted animation rules apply their defaults")
        h = p.Character.Humanoid
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAnimationRules = { AnimationPacksMode = "StandardR15" } } })
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAnimationRules = { AnimationPacksMode = Packs.StandardR6 } } })
        assert(sp.AllowCustomAnimations)
        -- Rules on an R6 rig leave animations alone.
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAnimationRules = { AnimationPacksMode = "StandardR15" } } })
        headless.avatarType = Enum.GameAvatarType.R6
        p:LoadCharacterAsync()
        p.Character.Humanoid:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAnimationRules = {} } })
        assert(not sp.AllowCustomAnimations)
    "#,
        ],
        0,
    );
}

#[test]
fn avatar_animation_rules_write_r6_clips_and_count_overrides_as_custom() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local Packs = Enum.AvatarSettingsAnimationPacksMode
        local sp = game:GetService("StarterPlayer")
        local p = game:GetService("Players"):GetPlayers()[1]
        p:LoadCharacterAsync()
        local c, h = p.Character, p.Character.Humanoid
        local animate = Instance.new("LocalScript")
        animate.Name = "Animate"
        local function clip(value, name, id)
            local v = animate:FindFirstChild(value) or Instance.new("StringValue")
            v.Name, v.Parent = value, animate
            local a = Instance.new("Animation")
            a.Name, a.AnimationId, a.Parent = name, "rbxassetid://" .. id, v
            return a
        end
        local walk, run, idle, alt = clip("walk", "WalkAnim", 1), clip("run", "RunAnim", 2), clip("idle", "Animation1", 3), clip("idle", "Animation2", 4)
        local climb, dance3, tool = clip("climb", "ClimbAnim", 5), clip("dance", "Animation3", 6), clip("toolnone", "ToolNoneAnim", 7)
        local mood, sprint = clip("mood", "Animation1", 8), clip("sprint", "SprintAnim", 9)
        animate.Parent = c
        local function apply(mode, overrides)
            local rules = { AnimationPacksMode = mode }
            for k, v in overrides or {} do rules[k] = v end
            h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAnimationRules = rules } })
        end
        -- StandardR6 writes Studio's R6-style clips into every Animation but mood.
        apply(Packs.StandardR6)
        assert(walk.AnimationId == "rbxassetid://12518152696" and run.AnimationId == "rbxassetid://12518152696", walk.AnimationId)
        assert(idle.AnimationId == "rbxassetid://12521158637" and alt.AnimationId == "rbxassetid://12521162526")
        assert(climb.AnimationId == "rbxassetid://120984708189086", climb.AnimationId)
        assert(dance3.AnimationId == "rbxassetid://12521015053" and tool.AnimationId == "rbxassetid://12520996634")
        assert(mood.AnimationId == "rbxassetid://8" and sprint.AnimationId == "rbxassetid://9")
        assert(sp.AllowCustomAnimations)
        -- Overrides apply after it, 0 still meaning the standard R15 clip.
        apply(Packs.StandardR6, { WalkAnimationOverride = 0, RunAnimationOverride = 123, MoodAnimationOverride = 0 })
        assert(walk.AnimationId == "rbxassetid://913402848" and run.AnimationId == "rbxassetid://123", walk.AnimationId)
        assert(mood.AnimationId == "rbxassetid://14366558676" and idle.AnimationId == "rbxassetid://12521158637")
        -- StandardR15 rewrites no clips; with an override it leaves custom animations on.
        apply(Packs.StandardR15)
        assert(not sp.AllowCustomAnimations and idle.AnimationId == "rbxassetid://12521158637")
        apply(Packs.StandardR15, { WalkAnimationOverride = 555 })
        assert(sp.AllowCustomAnimations and walk.AnimationId == "rbxassetid://555")
        apply(Packs.StandardR15, { FallAnimationOverride = 0 })
        assert(sp.AllowCustomAnimations)
        apply(Packs.PlayerChoice)
        assert(walk.AnimationId == "rbxassetid://555" and climb.AnimationId == "rbxassetid://120984708189086")
        -- An R6 rig keeps its clips.
        local r6 = animate:Clone()
        headless.avatarType = Enum.GameAvatarType.R6
        p:LoadCharacterAsync()
        r6.Parent = p.Character
        p.Character.Humanoid:ApplyAvatarRulesAsync({ AvatarRules = { AvatarAnimationRules = { AnimationPacksMode = Packs.StandardR6 } } })
        assert(r6.walk.WalkAnim.AnimationId == "rbxassetid://555")
    "#,
        ],
        0,
    );
}

#[test]
fn avatar_body_rules_clamp_scales_fit_heights_and_pick_rigs() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local p = game:GetService("Players"):GetPlayers()[1]
        headless.avatars = { [p.UserId] = { HeightScale = 1.3, WidthScale = 0.5, HeadScale = 1.2, DepthScale = 1.1 } }
        p:LoadCharacterAsync()
        local c = p.Character
        local h = c.Humanoid
        local function height()
            local lo, hi = math.huge, -math.huge
            for _, part in c:GetChildren() do
                if part:IsA("BasePart") then
                    lo = math.min(lo, part.Position.Y - part.Size.Y / 2)
                    hi = math.max(hi, part.Position.Y + part.Size.Y / 2)
                end
            end
            return hi - lo
        end
        local tall = height()
        -- PlayerChoice leaves the scales; CustomBuild clamps each into its range.
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarBodyRules = {} } })
        assert(math.abs(height() - tall) < 1e-4 and math.abs(h.BodyHeightScale.Value - 1.3) < 1e-6)
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarBodyRules = { BuildMode = "CustomBuild" } } })
        assert(math.abs(h.BodyHeightScale.Value - 1.05) < 1e-6 and math.abs(h.BodyWidthScale.Value - 0.7) < 1e-6)
        assert(math.abs(h.HeadScale.Value - 1) < 1e-6 and math.abs(h.BodyDepthScale.Value - 1.1) < 1e-6)
        assert(height() < tall - 0.5, height())
        -- CustomScale fits the body to CustomWorldHeight, 5.5 studs by default.
        h:ApplyAvatarRulesAsync({ AvatarRules = { AvatarBodyRules = { ScaleMode = "CustomScale" } } })
        assert(math.abs(height() - 5.5) < 1e-3, height())
        local rules = Instance.new("AvatarRules")
        local bodyRules = Instance.new("AvatarBodyRules")
        bodyRules.ScaleMode, bodyRules.CustomWorldHeight, bodyRules.Parent = Enum.AvatarSettingsScaleMode.CustomScale, NumberRange.new(6, 8), rules
        rules.Parent = workspace
        h:ApplyAvatarRulesAsync(rules)
        assert(math.abs(height() - 6) < 1e-3, height())
        bodyRules.CustomWorldHeight = NumberRange.new(4, 7)
        h:ApplyAvatarRulesAsync(rules)
        assert(math.abs(height() - 6) < 1e-3, "a height within the range stays")
        -- Loading with rules picks the rig from AvatarType, or the game's without body rules.
        p:LoadCharacterWithAvatarRulesAsync({ AvatarRules = { AvatarBodyRules = { AvatarType = "R6" } } })
        assert(p.Character.Humanoid.RigType == Enum.HumanoidRigType.R6)
        p:LoadCharacterWithAvatarRulesAsync({ AvatarRules = { AvatarCollisionRules = {} } })
        assert(p.Character.Humanoid.RigType == Enum.HumanoidRigType.R15)
        -- Applying rules never changes the rig, and an R6 rig ignores the scale rules.
        local r6 = p.Character
        p:LoadCharacterWithAvatarRulesAsync({ AvatarRules = { AvatarBodyRules = { AvatarType = Enum.GameAvatarType.R6 } } })
        r6 = p.Character
        local before = r6.Head.Size
        r6.Humanoid:ApplyAvatarRulesAsync({ AvatarRules = { AvatarBodyRules = { AvatarType = "R15", ScaleMode = "CustomScale", CustomWorldHeight = NumberRange.new(9, 9) } } })
        assert(r6.Humanoid.RigType == Enum.HumanoidRigType.R6 and r6.Head.Size == before)
    "#,
        ],
        0,
    );
}

#[test]
fn descriptions_load_accessories_clothing_faces_and_scales_from_assets() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local V = Vector3.new
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, V(100, 1, 100), V(0, -0.5, 0), workspace
        local function accessory(name, attachment)
            local acc = Instance.new("Accessory")
            acc.Name = name
            local handle = Instance.new("Part")
            handle.Name, handle.Size, handle.Parent = "Handle", V(1, 1, 1), acc
            Instance.new("Attachment", handle).Name = attachment
            return acc
        end
        local shirt = Instance.new("Shirt")
        shirt.ShirtTemplate = "rbxassetid://555"
        local face = Instance.new("Decal")
        face.Texture = "rbxassetid://777"
        -- An asset is the instance itself or a model holding it, keyed by asset ID.
        local cap = Instance.new("Model")
        accessory("Cap", "HatAttachment").Parent = cap
        headless.assets = { [101] = cap, [102] = accessory("Wings", "BodyBackAttachment"), [201] = shirt, [301] = face }
        headless.avatars = { [1] = { HatAccessory = "101", BackAccessory = "102", Shirt = 201, Face = 301, HeightScale = 1.2 } }
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        local c = p.Character
        local h = c.Humanoid
        task.wait(0.3)

        -- The avatar's accessories attach to the rig's attachments and move with it.
        assert(#h:GetAccessories() == 2 and c.Cap.Handle.AccessoryWeld.Part1 == c.Head)
        -- The attachments sit where Studio puts them on the default body.
        assert((c.Cap.Handle.Position - c.Head.Position - V(0, 0.5896, 0)).Magnitude < 1e-3)
        assert((c.Wings.Handle.Position - c.UpperTorso.Position - V(0, -0.2547, 0.502)).Magnitude < 1e-3)
        assert(c:FindFirstChildOfClass("Shirt").ShirtTemplate == "rbxassetid://555" and c.Head.face.Texture == "rbxassetid://777")
        -- HeightScale makes the rig taller, feet on the ground, with Studio's sizes and
        -- HipHeight.
        assert(math.abs(h.BodyHeightScale.Value - 1.2) < 1e-6 and h.HeadScale.Value == 1 and math.abs(h.HipHeight - 2.6309) < 1e-3)
        assert(math.abs(c.HumanoidRootPart.Position.Y - 3.8309) < 0.05, tostring(c.HumanoidRootPart.Position))
        assert(math.abs(c.UpperTorso.Size.Y - 2.0376) < 1e-3 and math.abs(c.Head.Size.Y - 1.182) < 1e-3)
        h:MoveTo(V(10, 0, 0))
        h.MoveToFinished:Wait()
        assert((c.Cap.Handle.Position - c.Head.Position - V(0, 0.5896, 0)).Magnitude < 1e-3)

        -- ApplyDescriptionAsync replaces what descriptions added; an ID of 0 removes an
        -- item or restores the default face, and a missing asset is recorded.
        local extra = accessory("Scarf", "NeckAttachment")
        h:AddAccessory(extra)
        local d = h:GetAppliedDescription()
        d.HatAccessory, d.FaceAccessory, d.Shirt, d.Face, d.HeightScale, d.HeadScale = "", "999", 0, 0, 1, 2
        h:ApplyDescriptionAsync(d)
        assert(not c:FindFirstChild("Cap") and c:FindFirstChild("Wings") and extra.Parent == c)
        assert(not c:FindFirstChildOfClass("Shirt") and c.Head.face.Texture == "rbxasset://textures/face.png")
        assert(headless.missingAssets["999"] and headless.limits.missingAsset >= 1)
        assert(math.abs(c.Head.Size.Y - 2.364) < 1e-3 and math.abs(c.UpperTorso.Size.Y - 1.698) < 1e-3 and h.HeadScale.Value == 2)
        -- ApplyDescriptionResetAsync replaces every accessory.
        h:ApplyDescriptionResetAsync(d)
        assert(extra.Parent == nil and #h:GetAccessories() == 1)
        -- Characters built from a description wear it too.
        local built = game.Players:CreateHumanoidModelFromDescription(d, Enum.HumanoidRigType.R6)
        assert(built:FindFirstChild("Wings") and built.Wings.Handle.AccessoryWeld.Part1 == built.Torso)
        "#,
        ],
        0,
    );
}
#[test]
fn accessory_descriptions_apply_and_report_their_accessories() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local V = Vector3.new
        local function accessory(name, attachment, layered)
            local acc = Instance.new("Accessory")
            acc.Name = name
            local handle = Instance.new("Part")
            handle.Name, handle.Size, handle.Parent = "Handle", V(1, 1, 1), acc
            Instance.new("Attachment", handle).Name = attachment
            if layered then
                Instance.new("WrapLayer", handle)
            end
            return acc
        end
        headless.assets = { [700] = accessory("Cape", "BodyBackAttachment", true) }
        local d = Instance.new("HumanoidDescription")
        local hat = Instance.new("AccessoryDescription")
        hat.Instance, hat.AccessoryType = accessory("Crown", "HatAttachment"), Enum.AccessoryType.Hat
        hat.Parent = d
        local cape = Instance.new("AccessoryDescription")
        cape.AssetId, cape.AccessoryType = 700, Enum.AccessoryType.Back
        cape.Parent = d
        local empty = Instance.new("AccessoryDescription")
        empty.Parent = d
        -- GetAccessories lists the children, rigid ones with includeRigid.
        local all = d:GetAccessories(true)
        assert(#all == 3 and all[1].AccessoryType == Enum.AccessoryType.Hat and all[1].IsLayered == false and all[1].Scale == Vector3.one)
        assert(#d:GetAccessories(false) == 0)
        -- Before applying, GetAppliedInstance errors as Studio does.
        local ok, err = pcall(hat.GetAppliedInstance, hat)
        assert(not ok and err:find("not parented to a Humanoid"), err)
        ok, err = pcall(Instance.new("AccessoryDescription").GetAppliedInstance, Instance.new("AccessoryDescription"))
        assert(not ok and err:find("not parented to a HumanoidDescription"), err)
        -- Applying wears a clone of the Instance and the asset, and corrects IsLayered.
        local model = game.Players:CreateHumanoidModelFromDescription(d, Enum.HumanoidRigType.R15)
        assert(model:FindFirstChild("Crown") and model.Crown ~= hat.Instance and model:FindFirstChild("Cape"))
        assert(cape.IsLayered == true and hat.IsLayered == false)
        local cached = model.Humanoid.HumanoidDescription
        local items = {}
        for _, child in cached:GetChildren() do
            table.insert(items, child)
        end
        assert(items[1]:GetAppliedInstance() == model.Crown and items[2]:GetAppliedInstance() == model.Cape)
        ok, err = pcall(items[3].GetAppliedInstance, items[3])
        assert(not ok and err:find("Instance not found in the Humanoid"), err)
        -- The original description was not applied itself.
        ok = pcall(hat.GetAppliedInstance, hat)
        assert(not ok)
        -- The reference stays after the accessory leaves.
        model.Crown.Parent = nil
        assert(items[1]:GetAppliedInstance().Name == "Crown")
        -- A description parented to a Humanoid by hand applied nothing.
        local manual = Instance.new("HumanoidDescription")
        local loose = Instance.new("AccessoryDescription")
        loose.Parent = manual
        manual.Parent = model.Humanoid
        ok, err = pcall(loose.GetAppliedInstance, loose)
        assert(not ok and err:find("Instance not found"), err)
        manual:Destroy()
        -- ApplyDescriptionAsync replaces what earlier descriptions added.
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        local h = p.Character.Humanoid
        h:ApplyDescriptionAsync(d)
        assert(p.Character:FindFirstChild("Crown") and p.Character:FindFirstChild("Cape"))
        local applied = h:GetAppliedDescription()
        cape = applied:GetChildren()[2]
        cape:Destroy()
        h:ApplyDescriptionAsync(applied)
        assert(p.Character:FindFirstChild("Crown") and not p.Character:FindFirstChild("Cape"))
        assert(h.HumanoidDescription:GetChildren()[1]:GetAppliedInstance() == p.Character.Crown)
        "#,
        ],
        0,
    );
}
#[test]
fn humanoid_description_body_parts_and_colors_apply_to_the_rig() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "-e",
            r#"
        -- Body part IDs start at 0 and body colors black, as in Roblox.
        local desc = Instance.new("HumanoidDescription")
        for _, part in { "Head", "Torso", "LeftArm", "RightArm", "LeftLeg", "RightLeg" } do
            assert(desc[part] == 0 and desc[part .. "Color"] == Color3.new(0, 0, 0), part)
        end
        desc.Head, desc.Torso, desc.RightLegColor = 86498048, 27112025, Color3.fromRGB(10, 20, 30)
        assert(desc.Head == 86498048 and desc.RightLegColor == Color3.fromRGB(10, 20, 30))
        desc.LeftArm = "arm"
        assert(desc.LeftArm == 0 and not pcall(function() desc.TorsoColor = 1 end))
        local copy = desc:Clone()
        assert(copy.Torso == 27112025 and copy.RightLegColor == Color3.fromRGB(10, 20, 30))
        -- Applying sets every limb's color; the body part IDs stay in the applied copy.
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        local character = p.Character
        character.Humanoid:ApplyDescriptionAsync(desc)
        assert(character.RightFoot.Color == Color3.fromRGB(10, 20, 30) and character.Head.Color == Color3.new(0, 0, 0))
        local applied = character.Humanoid:GetAppliedDescription()
        assert(applied.Head == 86498048 and applied.Torso == 27112025 and applied.LeftLeg == 0)
        -- Avatars from fixtures keep their body parts and default to medium stone grey.
        headless.avatars = { [9] = { LeftArm = 123, TorsoColor = Color3.new(1, 0, 0) } }
        local avatar = game.Players:GetHumanoidDescriptionFromUserIdAsync(9)
        assert(avatar.LeftArm == 123 and avatar.TorsoColor == Color3.new(1, 0, 0) and avatar.HeadColor == Color3.fromRGB(163, 162, 165))
        assert(game.Players:GetHumanoidDescriptionFromUserIdAsync(10).LeftLegColor == Color3.fromRGB(163, 162, 165))
    "#,
        ],
        0,
    );
}

#[test]
fn body_part_and_animation_assets_load_onto_characters() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local V = Vector3.new
        -- Body part packages hold their R15 parts in R15ArtistIntent, with rig attachments.
        local function legs(side)
            local m = Instance.new("Model")
            local folder = Instance.new("Folder")
            folder.Name, folder.Parent = "R15ArtistIntent", m
            local fixed = Instance.new("Folder")
            fixed.Name, fixed.Parent = "R15Fixed", m
            local function part(name, size, attachments)
                local p = Instance.new("MeshPart")
                p.Name, p.Size, p.Parent = name, size, folder
                for n, at in attachments do
                    local a = Instance.new("Attachment")
                    a.Name, a.Position, a.Parent = n, at, p
                end
            end
            part(side .. "UpperLeg", V(1, 2, 1), { [side .. "HipRigAttachment"] = V(0, 0.9, 0), [side .. "KneeRigAttachment"] = V(0, -0.9, 0) })
            part(side .. "LowerLeg", V(1, 2, 1), { [side .. "KneeRigAttachment"] = V(0, 0.9, 0), [side .. "AnkleRigAttachment"] = V(0, -0.9, 0) })
            part(side .. "Foot", V(1, 0.4, 1.2), { [side .. "AnkleRigAttachment"] = V(0, 0.1, 0) })
            return m
        end
        local walk = Instance.new("Model")
        local value = Instance.new("StringValue")
        value.Name, value.Parent = "walk", walk
        local anim = Instance.new("Animation")
        anim.Name, anim.AnimationId, anim.Parent = "WalkAnim", "rbxassetid://9001", value
        local mesh = Instance.new("CharacterMesh")
        mesh.BodyPart, mesh.MeshId = Enum.BodyPart.Torso, 42
        local r6torso = Instance.new("Model")
        local r6 = Instance.new("Folder")
        r6.Name, r6.Parent = "R6", r6torso
        mesh.Parent = r6
        headless.assets = { [101] = legs("Left"), [102] = legs("Right"), [201] = walk, [301] = r6torso }
        local desc = Instance.new("HumanoidDescription")
        desc.LeftLeg, desc.RightLeg, desc.BodyTypeScale = 101, 102, 0
        -- A new rig takes the parts and places them on its joints.
        local model = game.Players:CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R15)
        local knee = model.LeftLowerLeg.LeftKnee
        assert(model.LeftUpperLeg:IsA("MeshPart") and model.LeftUpperLeg.Size == V(1, 2, 1))
        assert(knee.Attachment0.Parent == model.LeftUpperLeg and knee.Attachment1.Parent == model.LeftLowerLeg)
        assert((knee.Attachment0.WorldPosition - knee.Attachment1.WorldPosition).Magnitude < 1e-3)
        assert(model.LeftLowerLeg.LeftKneeBallSocket.Attachment0 == knee.Attachment0)
        assert(math.abs(model.LeftFoot.Position.Y - (model.HumanoidRootPart.Position.Y - 4.7)) < 1e-3, tostring(model.LeftFoot.Position))
        -- A character stands on its new legs, and an Animate script takes the animations.
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position, floor.Parent = true, V(100, 1, 100), V(0, -0.5, 0), workspace
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        local c = p.Character
        local animate = Instance.new("LocalScript")
        animate.Name, animate.Parent = "Animate", c
        local slot = Instance.new("StringValue")
        slot.Name, slot.Parent = "walk", animate
        local old = Instance.new("Animation")
        old.Name, old.AnimationId, old.Parent = "WalkAnim", "rbxassetid://1", slot
        task.wait(0.5)
        local scaled = desc:Clone()
        scaled.WalkAnimation = 201
        c.Humanoid:ApplyDescriptionAsync(scaled)
        task.wait(0.5)
        local feet = c.LeftFoot.Position.Y - c.LeftFoot.Size.Y / 2
        assert(math.abs(feet) < 0.05 and c.HumanoidRootPart.Position.Y > 4.5, feet .. " " .. tostring(c.HumanoidRootPart.Position))
        assert(not old.Parent and #slot:GetChildren() == 1 and slot.WalkAnim.AnimationId == "rbxassetid://9001")
        -- Loading the same IDs again changes nothing; missing assets are recorded.
        local part = c.LeftUpperLeg
        c.Humanoid:ApplyDescriptionAsync(scaled)
        assert(c.LeftUpperLeg == part)
        local gone = desc:Clone()
        gone.Head = 555
        c.Humanoid:ApplyDescriptionAsync(gone)
        assert(headless.missingAssets["555"] and c.Head:IsA("Part"))
        -- An ID of 0 puts the standard parts back.
        local plain = scaled:Clone()
        plain.LeftLeg, plain.RightLeg = 0, 0
        c.Humanoid:ApplyDescriptionAsync(plain)
        task.wait(0.5)
        feet = c.LeftFoot.Position.Y - c.LeftFoot.Size.Y / 2
        assert(c.LeftUpperLeg.ClassName == "Part" and (c.LeftUpperLeg.Size - V(1, 1.2166, 0.9999)).Magnitude < 1e-4, tostring(c.LeftUpperLeg.Size))
        assert(math.abs(feet) < 0.05 and math.abs(c.HumanoidRootPart.Position.Y - 3) < 0.05, tostring(c.HumanoidRootPart.Position))
        assert(c.LeftLowerLeg.LeftKnee.Attachment0.Parent == c.LeftUpperLeg)
        -- An R6 rig takes the package's CharacterMesh.
        local r6desc = Instance.new("HumanoidDescription")
        r6desc.Torso = 301
        local blocky = game.Players:CreateHumanoidModelFromDescription(r6desc, Enum.HumanoidRigType.R6)
        local found = blocky:FindFirstChildOfClass("CharacterMesh")
        assert(found and found.BodyPart == Enum.BodyPart.Torso and found.MeshId == 42)
    "#,
        ],
        0,
    );
}

#[test]
fn humanoid_descriptions_keep_emotes_and_accessories_and_apply_to_characters() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local desc = Instance.new("HumanoidDescription")
        local changes, equipped = 0, nil
        desc.EmotesChanged:Connect(function() changes += 1 end)
        desc.EquippedEmotesChanged:Connect(function(list) equipped = list end)
        desc:AddEmote("Salute", 3360689775)
        desc:AddEmote("Salute", 3360689775)
        desc:SetEmotes({ Salute = { 3360689775 }, Agree = { 4849487550 } })
        desc:RemoveEmote("Missing")
        desc:RemoveEmote("Agree")
        assert(changes == 4 and desc:GetEmotes().Salute[1] == 3360689775 and desc:GetEmotes().Agree == nil)
        desc:AddEmote("Wave", 1)
        desc:SetEquippedEmotes({ "Salute", "Wave" })
        local slots = desc:GetEquippedEmotes()
        assert(#slots == 2 and slots[2].Slot == 2 and slots[2].Name == "Wave" and equipped[1].Name == "Salute")
        desc:SetEquippedEmotes({ { Slot = 5, Name = "Wave" } })
        assert(desc:GetEquippedEmotes()[1].Slot == 5)

        assert(desc.HatAccessory == "" and desc.AccessoryBlob == "[]" and #desc:GetAccessories(true) == 0)
        desc:SetAccessories({
            { AccessoryType = Enum.AccessoryType.Hat, AssetId = 10 },
            { AccessoryType = Enum.AccessoryType.Hat, AssetId = 11 },
            { AccessoryType = Enum.AccessoryType.Jacket, AssetId = 20, Order = 1, Puffiness = 0.5 },
        }, true)
        assert(desc.HatAccessory == "10,11")
        local layered = desc:GetAccessories(false)
        assert(#layered == 1 and layered[1].AccessoryType == Enum.AccessoryType.Jacket and layered[1].IsLayered)
        assert(layered[1].Order == 1 and layered[1].Puffiness == 0.5)
        local all = desc:GetAccessories(true)
        assert(#all == 3 and all[2].AccessoryType == Enum.AccessoryType.Hat and all[3].AssetId == 11 and not all[3].IsLayered)
        local ok, err = pcall(desc.SetAccessories, desc, { { AccessoryType = Enum.AccessoryType.Jacket, AssetId = 1 } }, true)
        assert(not ok and err:find("not a rigid accessory type"), err)

        -- Copies keep emotes and accessories.
        local copy = desc:Clone()
        assert(copy:GetEmotes().Salute[1] == 3360689775 and #copy:GetAccessories(true) == 3)

        -- Applying a description colors the rig and caches a copy.
        local p = game.Players:GetPlayers()[1]
        p:LoadCharacter()
        local humanoid = p.Character.Humanoid
        assert(humanoid:GetAppliedDescription():IsA("HumanoidDescription"))
        desc.HeadColor = Color3.new(1, 0, 0)
        desc.LeftArmColor = Color3.new(0, 0, 1)
        local finished
        humanoid.ApplyDescriptionFinished:Connect(function(applied) finished = applied end)
        local before = os.clock()
        humanoid:ApplyDescriptionAsync(desc)
        assert(os.clock() > before and finished == desc)
        assert(p.Character.Head.Color == Color3.new(1, 0, 0) and p.Character.LeftHand.Color == Color3.new(0, 0, 1))
        local applied = humanoid:GetAppliedDescription()
        assert(applied ~= desc and applied.HeadColor == desc.HeadColor and applied:GetEmotes().Wave[1] == 1)
        assert(#humanoid:GetChildren() > 0 and humanoid:FindFirstChildOfClass("HumanoidDescription").HatAccessory == "10,11")
        desc.HeadColor = Color3.new(0, 1, 0)
        humanoid:ApplyDescriptionResetAsync(desc)
        assert(p.Character.Head.Color == Color3.new(0, 1, 0))
        ok, err = pcall(humanoid.ApplyDescriptionAsync, humanoid, Instance.new("Part"))
        assert(not ok and err:find("HumanoidDescription expected"), err)

        -- User avatars come from fixtures.
        headless.avatars = {
            [5] = {
                HeadColor = Color3.new(0, 1, 0),
                Emotes = { Wave = { 1 } },
                Accessories = { { AccessoryType = Enum.AccessoryType.Hair, AssetId = 7 } },
            },
        }
        local avatar = game.Players:GetHumanoidDescriptionFromUserIdAsync(5)
        assert(avatar.HeadColor == Color3.new(0, 1, 0) and avatar.HairAccessory == "7" and avatar:GetEmotes().Wave[1] == 1)
        local blank = game.Players:GetHumanoidDescriptionFromUserIdAsync(9)
        assert(blank.HairAccessory == "" and headless.avatarLookups[2] == 9)
        ok, err = pcall(game.Players.GetHumanoidDescriptionFromUserIdAsync, game.Players, "x")
        assert(not ok and err:find("number expected"), err)
    "#,
        ],
        0,
    );
}

#[test]
fn input_actions_follow_bindings_contexts_and_fire() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local function make(class, props, parent)
        	local o = Instance.new(class)
        	for k, v in props do o[k] = v end
        	o.Parent = parent
        	return o
        end
        local T, K = Enum.InputActionType, Enum.KeyCode
        local play = make("InputContext", { Name = "Play" })
        local sprint = make("InputAction", { Name = "Sprint" }, play)
        make("InputBinding", { KeyCode = K.LeftShift }, sprint)
        make("InputBinding", { KeyCode = K.ButtonY }, sprint)
        local move = make("InputAction", { Name = "Move", Type = T.Direction2D }, play)
        make("InputBinding", { Name = "Keys", Up = K.W, Down = K.S, Left = K.A, Right = K.D }, move)
        make("InputBinding", { Name = "Stick", KeyCode = K.Thumbstick1 }, move)
        local save = make("InputAction", { Name = "Save" }, play)
        make("InputBinding", { KeyCode = K.S, PrimaryModifier = K.LeftControl }, save)
        local throttle = make("InputAction", { Name = "Throttle", Type = T.Direction1D }, play)
        make("InputBinding", { Up = K.Up, Down = K.Down, Scale = 0.5 }, throttle)
        local fly = make("InputAction", { Name = "Fly", Type = T.Direction3D }, play)
        make("InputBinding", { Forward = K.I, Backward = K.K, Up = K.E }, fly)
        local aim = make("InputAction", { Name = "Aim", Type = T.ViewportPosition }, play)
        make("InputBinding", { KeyCode = K.MousePosition }, aim)
        local menu = make("InputContext", { Name = "Menu", Priority = 2000, Sink = true, Enabled = false })
        local close = make("InputAction", { Name = "Close" }, menu)
        make("InputBinding", { KeyCode = K.LeftShift }, close)
        local scripted = make("InputAction", { Name = "Scripted", Type = T.Direction1D }, play)
        local fire = make("InputBinding", { Type = Enum.InputBindingType.Scriptable }, scripted)
        play.Parent, menu.Parent = game.ReplicatedStorage, game.ReplicatedStorage
        -- Scriptable bindings fire on the server too, deduplicated and type-checked.
        local changes = 0
        scripted.StateChanged:Connect(function() changes += 1 end)
        fire:Fire(0.5)
        fire:Fire(0.5)
        assert(scripted:GetState() == 0.5 and changes == 1)
        assert(not pcall(fire.Fire, fire, true) and not pcall(function() play.Sprint.InputBinding:Fire(true) end))
        scripted.Enabled = false
        assert(scripted:GetState() == 0 and changes == 2)
        fire:Fire(1)
        assert(scripted:GetState() == 0 and sprint:GetState() == false and move:GetState() == Vector2.zero)
        local p = game.Players.Player1
        headless.create("PlayerGui").Parent = p
        headless.sync()
        headless.client(p, [[
        	_G.log = {}
        	local rs = game.ReplicatedStorage
        	for _, a in { rs.Play.Sprint, rs.Menu.Close } do
        		a.Pressed:Connect(function() table.insert(_G.log, a.Name .. "+") end)
        		a.Released:Connect(function() table.insert(_G.log, a.Name .. "-") end)
        	end
        	rs.Play.Move.StateChanged:Connect(function(v) table.insert(_G.log, tostring(v)) end)
        ]])
        local function log()
        	return headless.client(p, "local s = table.concat(_G.log, ' ') table.clear(_G.log) return s")
        end
        local function state(name)
        	return headless.client(p, `return game.ReplicatedStorage.Play.{name}:GetState()`)
        end
        -- A Bool action is pressed while any of its bindings is.
        headless.key(p, K.LeftShift, true)
        headless.key(p, K.ButtonY, true)
        headless.key(p, K.LeftShift, false)
        assert(state("Sprint") == true and log() == "Sprint+")
        headless.key(p, K.ButtonY, false)
        assert(state("Sprint") == false and log() == "Sprint-")
        -- Composite directions are clamped to length 1; the latest nonzero binding wins.
        headless.key(p, K.W, true)
        headless.key(p, K.D, true)
        headless.thumbstick(p, K.Thumbstick1, Vector2.new(0.5, 0))
        headless.thumbstick(p, K.Thumbstick1, Vector2.zero)
        assert(log() == "0, 1 0.707106769, 0.707106769 0.5, 0 0.707106769, 0.707106769", "moves")
        assert(headless.client(p, "return game.ReplicatedStorage.Play.Move.PreferredBinding.Name") == "Stick")
        headless.key(p, K.W, false)
        headless.key(p, K.D, false)
        assert(state("Move") == Vector2.zero and headless.client(p, "return game.ReplicatedStorage.Play.Move.PreferredBinding.Name") == "Keys")
        -- Modifiers must be held; Scale scales directions; Forward is negative Z.
        headless.key(p, K.S, true)
        assert(state("Save") == false and state("Move") == Vector2.new(0, -1))
        headless.key(p, K.LeftControl, true)
        assert(state("Save") == true)
        headless.key(p, K.S, false)
        headless.key(p, K.LeftControl, false)
        headless.key(p, K.Down, true)
        assert(state("Throttle") == -0.5)
        headless.key(p, K.Down, false)
        headless.key(p, K.I, true)
        headless.key(p, K.E, true)
        assert(state("Fly") == Vector3.new(0, 1, -1).Unit)
        headless.key(p, K.I, false)
        headless.key(p, K.E, false)
        headless.moveMouse(p, Vector2.new(100, 20))
        assert(state("Aim") == Vector2.new(100, 78))
        -- A higher Sink context keeps its keys from lower ones; disabling it releases.
        log()
        headless.client(p, "game.ReplicatedStorage.Menu.Enabled = true")
        headless.key(p, K.LeftShift, true)
        assert(log() == "Close+" and state("Sprint") == false)
        headless.client(p, "game.ReplicatedStorage.Menu.Enabled = false")
        assert(log() == "Close-")
        headless.key(p, K.LeftShift, false)
        headless.key(p, K.LeftShift, true)
        assert(log() == "Sprint+")
        headless.client(p, "game.ReplicatedStorage.Play.Sprint.Enabled = false")
        assert(log() == "Sprint-")
        headless.key(p, K.LeftShift, false)
        -- A GuiButton bound through UIButton presses the action while held.
        headless.client(p, [[
        	local gui = Instance.new("ScreenGui")
        	local button = Instance.new("TextButton")
        	button.Size, button.Parent = UDim2.fromOffset(100, 100), gui
        	gui.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
        	local a = game.ReplicatedStorage.Play.Sprint
        	a.Enabled = true
        	local b = Instance.new("InputBinding")
        	b.UIButton, b.Parent = button, a
        ]])
        headless.moveMouse(p, Vector2.new(50, 50))
        headless.key(p, Enum.UserInputType.MouseButton1, true)
        assert(state("Sprint") == true)
        headless.key(p, Enum.UserInputType.MouseButton1, false)
        assert(state("Sprint") == false and log() == "Sprint+ Sprint-")
    "#,
        ],
        0,
    );
}

#[test]
fn mobile_action_buttons_and_bound_action_info() {
    run(
        &[
            "--play",
            "-p",
            "examples/play",
            "--players",
            "2",
            "-e",
            r#"
        local p, other = game.Players.Player1, game.Players.Player2
        local character = p.Character or p.CharacterAdded:Wait()
        local tool = Instance.new("Tool")
        tool.Name, tool.RequiresHandle = "Wand", false
        local activations = 0
        tool.Activated:Connect(function() activations += 1 end)
        tool.Parent = character
        task.wait(0.1)
        -- A desktop client gets no touch button, but titles still reach the action info.
        headless.client(other, [[
            local cas = game:GetService("ContextActionService")
            cas:BindAction("Honk", function() end, true, Enum.KeyCode.H)
            cas:SetTitle("Honk", "Beep")
            assert(cas:GetButton("Honk") == nil)
            assert(cas:GetBoundActionInfo("Honk").title == "Beep")
            assert(game.Players.LocalPlayer.PlayerGui:FindFirstChild("ContextActionGui") == nil)
        ]])
        headless.client(p, [[
            local cas = game:GetService("ContextActionService")
            local gui = game.Players.LocalPlayer.PlayerGui
            game:GetService("UserInputService").TouchEnabled = true
            cas:BindAction("Honk", function() end, true, Enum.KeyCode.H, Enum.UserInputType.MouseButton1)
            cas:BindActionAtPriority("Low", function() end, false, 5, Enum.KeyCode.J)
            cas:BindAction("Late", function() end, false, Enum.KeyCode.K)
            local start = os.clock()
            local button = cas:GetButton("Honk")
            assert(os.clock() > start, "GetButton yields")
            assert(button and button:IsA("ImageButton") and button.Parent.Name == "ContextButtonFrame")
            assert(button.Parent.Parent == gui.ContextActionGui)
            cas:SetTitle("Honk", "Beep")
            cas:SetImage("Honk", "rbxassetid://7")
            cas:SetDescription("Honk", "Sound the horn")
            cas:SetPosition("Honk", UDim2.fromScale(0.5, 0.25))
            cas:SetTitle("Missing", "ignored")
            assert(button.ActionTitle.Text == "Beep" and button.ActionIcon.Image == "rbxassetid://7")
            assert(button.Position == UDim2.fromScale(0.5, 0.25))
            local info = cas:GetBoundActionInfo("Honk")
            assert(info.title == "Beep" and info.image == "rbxassetid://7" and info.description == "Sound the horn")
            -- The default camera's three actions sit below them at Medium priority.
            assert(info.createTouchButton == true and info.priorityLevel == 2000 and info.stackOrder == 5)
            assert(#info.inputTypes == 2 and info.inputTypes[2] == Enum.UserInputType.MouseButton1)
            local low = cas:GetBoundActionInfo("Low")
            assert(low.stackOrder == 1 and low.priorityLevel == 5 and low.createTouchButton == nil and low.title == nil)
            assert(next(cas:GetBoundActionInfo("Missing")) == nil)
            local all = cas:GetAllBoundActionInfo()
            assert(all.Late.stackOrder == 6 and all.Honk.stackOrder == 5 and all.RbxCameraKeypress.priorityLevel == 2000)
            assert(not pcall(cas.GetBoundActionInfo, cas))
            -- Rebinding clears the customization and moves the action up the stack.
            cas:BindAction("Honk", function() end, false, Enum.KeyCode.H)
            info = cas:GetBoundActionInfo("Honk")
            assert(info.title == nil and info.stackOrder == 6 and button.Parent == nil and cas:GetButton("Honk") == nil)
            for i = 1, 8 do
                cas:BindAction("Touch" .. i, function() end, true, Enum.KeyCode.F)
            end
            assert(#gui.ContextActionGui.ContextButtonFrame:GetChildren() == 7 and cas:GetButton("Touch8") == nil)
            cas:UnbindAllActions()
            assert(next(cas:GetAllBoundActionInfo()) == nil and #gui.ContextActionGui.ContextButtonFrame:GetChildren() == 0)
            local ok, err = pcall(cas.BindActivate, cas, "x")
            assert(not ok and err:find("Unable to cast string to UserInputType", 1, true), err)
            ok, err = pcall(cas.BindActionAtPriority, cas, "NoPriority", function() end, false, nil, Enum.KeyCode.Z)
            assert(not ok and err:find("Argument 4 missing or nil", 1, true), err)
            cas:BindAction(5, function() end, false, Enum.KeyCode.Z)
            cas:UnbindAction(5)
            assert(cas:GetBoundActionInfo("5").priority == nil and not pcall(cas.UnbindAction, cas, nil))
            cas:BindActivate(Enum.UserInputType.Keyboard, Enum.KeyCode.Q)
        ]])
        -- A key bound with BindActivate activates the equipped tool, on the client and the server.
        headless.key(p, Enum.KeyCode.Q, true)
        headless.key(p, Enum.KeyCode.Q, false)
        task.wait(0.1)
        assert(activations == 1, activations)
        headless.client(p, [[
            local cas = game:GetService("ContextActionService")
            cas:BindAction("Block", function() return Enum.ContextActionResult.Sink end, false, Enum.KeyCode.Q)
        ]])
        headless.key(p, Enum.KeyCode.Q, true)
        task.wait(0.1)
        assert(activations == 1, "a sunk key does not activate")
        headless.client(p, [[
            local cas = game:GetService("ContextActionService")
            cas:UnbindAction("Block")
            cas:UnbindActivate(Enum.UserInputType.Keyboard, Enum.KeyCode.Q)
        ]])
        headless.key(p, Enum.KeyCode.Q, true)
        task.wait(0.1)
        assert(activations == 1, "unbound activation")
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

#[test]
fn is_studio_defaults_to_true_and_can_report_a_live_server() {
    let check = r#"
        local runService = game:GetService("RunService")
        assert(runService:IsStudio() == EXPECTED, "IsStudio returned " .. tostring(runService:IsStudio()))
        local client = "return game:GetService('RunService'):IsStudio()"
        assert(headless.client(game.Players.Player1, client) == EXPECTED)
        headless.studio = not EXPECTED
        assert(runService:IsStudio() == not EXPECTED)
        assert(headless.client(game.Players.Player1, client) == not EXPECTED)
    "#;
    run(&["--empty", "-e", &check.replace("EXPECTED", "true")], 0);
    run(
        &[
            "--empty",
            "--no-studio",
            "-e",
            &check.replace("EXPECTED", "false"),
        ],
        0,
    );

    // Game scripts read it at startup, before the test body runs.
    let root = tempfile::tempdir().unwrap();
    for (name, source) in [
        (
            "Server.server.luau",
            r#"workspace:SetAttribute("ServerStudio", game:GetService("RunService"):IsStudio())
            game.ReplicatedStorage.Report.OnServerEvent:Connect(function(_, studio)
                workspace:SetAttribute("ClientStudio", studio)
            end)"#,
        ),
        (
            "Client.client.luau",
            r#"game.ReplicatedStorage.Report:FireServer(game:GetService("RunService"):IsStudio())"#,
        ),
        (
            "default.project.json",
            r#"{"name":"studio","tree":{"$className":"DataModel",
                "ReplicatedStorage":{"Report":{"$className":"RemoteEvent"}},
                "ServerScriptService":{"Server":{"$path":"Server.server.luau"}},
                "StarterPlayer":{"StarterPlayerScripts":{"Client":{"$path":"Client.client.luau"}}}}}"#,
        ),
    ] {
        fs::write(root.path().join(name), source).unwrap();
    }
    for (flag, expected) in [(None, "true"), (Some("--no-studio"), "false")] {
        let test = r#"
            task.wait(1)
            assert(workspace:GetAttribute("ServerStudio") == EXPECTED)
            assert(workspace:GetAttribute("ClientStudio") == EXPECTED)
        "#
        .replace("EXPECTED", expected);
        let mut args = vec!["--play", "--players", "1", "-e", &test];
        if let Some(flag) = flag {
            args.insert(0, flag);
        }
        invoke(root.path(), &args, 0);
    }
}

#[test]
fn animation_curves_sample_as_studio_does() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local M = Enum.KeyInterpolationMode
        local function float(keys)
            local c = Instance.new("FloatCurve")
            local list = {}
            for i, k in keys do
                list[i] = FloatCurveKey.new(k[1], k[2], k[3] or M.Cubic)
            end
            assert(c:SetKeys(list) == #keys)
            return c
        end
        local function near(a, b)
            assert(math.abs(a - b) < 1e-4, `{a}, want {b}`)
        end
        -- Every value here was read in Studio.
        local c = float({ { 0, 0 }, { 1, 10 }, { 3, 4 }, { 4, 4, M.Linear }, { 5, 8, M.Constant }, { 6, 20 }, { 7, 3 } })
        for t, want in { [-1] = 0, [0.25] = 1.5625, [1.5] = 9.0625, [2.5] = 4.9375, [3.25] = 3.8125, [4.5] = 6, [5.9] = 8, [6.25] = 17.34375, [9] = 3 } do
            near(c:GetValueAtTime(t), want)
        end
        local mixed = float({ { 0, 0, M.Linear }, { 1, 10 }, { 2, 0 }, { 3, 7 } })
        near(mixed:GetValueAtTime(1.25), 9.84375)
        near(mixed:GetValueAtTime(2.75), 5.90625)
        local a, b = FloatCurveKey.new(0, 0, M.Cubic), FloatCurveKey.new(2, 10, M.Cubic)
        a.RightTangent, b.LeftTangent = 5, 1
        local set = Instance.new("FloatCurve")
        set:SetKeys({ b, a })
        near(set:GetValueAtTime(0.5), 2.875)
        near(set:GetValueAtTime(1.5), 8.625)
        -- Insert and remove: indices returned by InsertKey count from zero.
        local e = Instance.new("FloatCurve")
        assert(e.Length == 0 and e:GetValueAtTime(0) == nil and e:GetKeyIndicesAtTime(0)[1] == 0)
        local r = e:InsertKey(FloatCurveKey.new(1, 5))
        assert(r[1] == true and r[2] == 0)
        r = e:InsertKey(FloatCurveKey.new(2, 6))
        assert(r[1] == true and r[2] == 1)
        r = e:InsertKey(FloatCurveKey.new(2, 7))
        assert(r[1] == false and r[2] == 1 and e.Length == 2 and e:GetKeyAtIndex(2).Value == 7)
        local around = e:GetKeyIndicesAtTime(1.5)
        assert(around[1] == 1 and around[2] == 2)
        -- Keys read back are copies.
        e:GetKeys()[1].Value = 99
        assert(e:GetKeyAtIndex(1).Value == 5)
        local function fails(want, fn, ...)
            local ok, err = pcall(fn, ...)
            assert(not ok and string.find(err, want, 1, true), tostring(err))
        end
        fails("FloatCurve index is out of range", e.GetKeyAtIndex, e, 3)
        fails("Invalid argument provided: startingIndex.", e.RemoveKeyAtIndex, e, 0)
        fails("Variant cast failed", e.SetKeys, e, { 1 })
        fails("read only", function() e.Length = 3 end)
        assert(e:RemoveKeyAtIndex(1, 9) == 2 and e.Length == 0 and e:RemoveKeyAtIndex(5) == 0)

        local rot = Instance.new("RotationCurve")
        assert(rot:GetValueAtTime(0) == nil)
        rot:InsertKey(RotationCurveKey.new(1, CFrame.Angles(0, math.rad(90), 0) + Vector3.one, M.Cubic))
        rot:InsertKey(RotationCurveKey.new(2, CFrame.Angles(math.rad(60), 0, 0), M.Linear))
        local got = rot:GetValueAtTime(1.25)
        near(got.XVector.X, 0.225785792)
        near(got.ZVector.X, 0.967747927)
        assert(got.Position == Vector3.zero)

        local v = Instance.new("Vector3Curve")
        assert(next(v:GetValueAtTime(0)) == nil and #v:GetChildren() == 0)
        v:X():InsertKey(FloatCurveKey.new(0, 1))
        v:Z():InsertKey(FloatCurveKey.new(0, 3))
        local at = v:GetValueAtTime(0)
        assert(at[1] == 1 and at[2] == nil and at[3] == 3 and v:X() == v:X() and v:X().Name == "X")
        local euler = Instance.new("EulerRotationCurve")
        euler.RotationOrder = Enum.RotationOrder.ZYX
        euler:X():InsertKey(FloatCurveKey.new(0, 0.5))
        euler:Y():InsertKey(FloatCurveKey.new(0, 1))
        near(euler:GetAnglesAtTime(0)[2], 1)
        assert(euler:GetRotationAtTime(0):FuzzyEq(CFrame.fromEulerAngles(0.5, 1, 0, Enum.RotationOrder.ZYX)))

        local m = Instance.new("MarkerCurve")
        m:InsertMarkerAtTime(1, "b")
        assert(m:InsertMarkerAtTime(0, "a")[2] == 0 and m:InsertMarkerAtTime(1, "c")[1] == false)
        assert(m.Length == 2 and m:GetMarkers()[2].Value == "c" and m:GetMarkerAtIndex(1).Time == 0)
        fails("max string size is 64", m.InsertMarkerAtTime, m, 2, string.rep("x", 65))
        assert(m:RemoveMarkerAtIndex(2, 5) == 1)

        -- Clones and clients' copies keep the keys.
        c.Name = "Shake"
        c.Parent = game:GetService("ReplicatedStorage")
        near(c:Clone():GetValueAtTime(1.5), 9.0625)
        task.wait(0.1)
        local player = game:GetService("Players"):GetPlayers()[1]
        local read = "return game:GetService('ReplicatedStorage').Shake:GetValueAtTime(1.5)"
        near(headless.client(player, read), 9.0625)
        c:RemoveKeyAtIndex(3)
        task.wait(0.1)
        assert(math.abs(headless.client(player, read) - c:GetValueAtTime(1.5)) < 1e-6)
        near(headless.client(player, "return game:GetService('ReplicatedStorage').Shake.Length"), 6)
    "#,
        ],
        0,
    );
}

#[test]
fn curves_saved_in_a_place_load_their_keys() {
    let dir = tempfile::tempdir().unwrap();
    // The ValuesAndTimes strings are ones Studio serialized on 2026-12-22.
    fs::write(
        dir.path().join("place.rbxlx"),
        r#"<roblox version="4">
	<Item class="ReplicatedStorage" referent="0">
		<Properties><string name="Name">ReplicatedStorage</string></Properties>
		<Item class="FloatCurve" referent="1">
			<Properties>
				<string name="Name">Float</string>
				<BinaryString name="ValuesAndTimes">AgAAAAMAAAAAAAAAgD8AAAAAAAAAAAEAAAAAQAAAgMAAAIDAAgMAAIDAAACgQAAAwEABAAAAAwAAAAAAAACwBAAAwBIAAA==</BinaryString>
			</Properties>
		</Item>
		<Item class="MarkerCurve" referent="2">
			<Properties>
				<string name="Name">Marker</string>
				<BinaryString name="ValuesAndTimes">AgAAAAIAAABIaXQAU3dpbmchAAEAAAACAAAAsAQAAMASAAA=</BinaryString>
			</Properties>
		</Item>
		<Item class="RotationCurve" referent="3">
			<Properties>
				<string name="Name">Rotation</string>
				<BinaryString name="ValuesAndTimes">AQAAAAEAAAAMAAAAAPMENT8AAAAA8wQ1PwAAAAAAAAAAAQAAAAEAAABgCQAA</BinaryString>
			</Properties>
		</Item>
	</Item>
</roblox>"#,
    )
    .unwrap();
    invoke(
        dir.path(),
        &[
            "-p",
            "place.rbxlx",
            "-e",
            r#"
        local saved = game:GetService("ReplicatedStorage")
        local keys = saved.Float:GetKeys()
        assert(#keys == 3 and keys[1].Interpolation == Enum.KeyInterpolationMode.Constant and keys[1].Value == 1)
        assert(keys[2].Time == 0.5 and keys[2].Interpolation == Enum.KeyInterpolationMode.Linear)
        assert(keys[3].Time == 2 and keys[3].Value == -4 and keys[3].LeftTangent == 5 and keys[3].RightTangent == 6)
        assert(saved.Float:GetValueAtTime(1.25) == -1)
        local markers = saved.Marker:GetMarkers()
        assert(markers[1].Value == "Hit" and markers[1].Time == 0.5 and markers[2].Value == "Swing!" and markers[2].Time == 2)
        assert(saved.Rotation:GetValueAtTime(1):FuzzyEq(CFrame.Angles(0, math.rad(90), 0)))
    "#,
        ],
        0,
    );
}

#[test]
fn constrained_values_clamp_and_report_changes() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        for class, want in { IntConstrainedValue = "8,7,8,20", DoubleConstrainedValue = "8,7,7.6,20" } do
            local c = Instance.new(class)
            local log = {}
            c.Changed:Connect(function(v) table.insert(log, tostring(v)) end)
            assert(c.MinValue == 0 and c.Value == 0)
            -- Moving a bound leaves the value; setting the value clamps it.
            c.MinValue = 2
            assert(c.Value == 0)
            c.MaxValue = 8
            c.Value = 50
            assert(c.Value == 8 and c.ConstrainedValue == 8)
            c.MaxValue = 5
            assert(c.Value == 8)
            c.MaxValue = 20
            c.ConstrainedValue = 7
            c.Value = 7
            c.Value = 7.6
            c.MinValue = 30
            c.Value = 25
            task.wait()
            assert(table.concat(log, ",") == want, table.concat(log, ","))
            assert(not pcall(function() c.Name = nil end))
            c.Name = class
            c.Parent = game:GetService("ReplicatedStorage")
            assert(c:Clone().Value == 20)
            task.wait(0.1)
            local player = game:GetService("Players"):GetPlayers()[1]
            assert(headless.client(player, `return game:GetService("ReplicatedStorage").{class}.Value`) == 20)
        end
    "#,
        ],
        0,
    );
}

#[test]
fn matchmaking_server_attributes_follow_their_schema() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        headless.serverAttributes = { Level = "Beginner", Elo = 1200.5 }
        local service = game:GetService("MatchmakingService")
        local function check(value, err, gotValue, gotErr)
            assert(value == gotValue and err == gotErr, `{gotValue} {gotErr}`)
        end
        check("Beginner", nil, service:GetServerAttribute("Level"))
        check(nil, "Server attribute 'Mode' not found", service:GetServerAttribute("Mode"))
        check(true, nil, service:SetServerAttribute("Level", "Advanced"))
        check("Advanced", nil, service:GetServerAttribute("Level"))
        check(false, "Value for attribute 'Level' must be a string", service:SetServerAttribute("Level", 5))
        check(false, "Value for attribute 'Elo' must be a number", service:SetServerAttribute("Elo", true))
        check(false, "Server attribute 'Mode' not found", service:SetServerAttribute("Mode", 1))
        assert(not pcall(service.SetServerAttribute, service, "Level", nil))
        -- In Studio a script can set its own schema, which replaces the old one.
        check(false, "Invalid type for server attribute: 'At'", service:InitializeServerAttributesForStudio({ At = Vector3.one }))
        check(true, nil, service:InitializeServerAttributesForStudio({ TrainingMode = true }))
        check(true, nil, service:GetServerAttribute("TrainingMode"))
        check(nil, "Server attribute 'Level' not found", service:GetServerAttribute("Level"))
        check(false, "Value for attribute 'TrainingMode' must be boolean", service:SetServerAttribute("TrainingMode", "x"))
        -- Clients have no server attributes.
        local player = game:GetService("Players"):GetPlayers()[1]
        local v, err = headless.client(player, "return game:GetService('MatchmakingService'):GetServerAttribute('TrainingMode')")
        check(nil, "Server attribute 'TrainingMode' not found", v, err)
    "#,
        ],
        0,
    );
    // Outside Studio the initializer does nothing.
    run(
        &[
            "--empty",
            "--no-studio",
            "-e",
            r#"
        local service = game:GetService("MatchmakingService")
        assert(service:InitializeServerAttributesForStudio({ A = 1 }) == true)
        assert(service:GetServerAttribute("A") == nil)
    "#,
        ],
        0,
    );
}

#[test]
fn client_movers_drive_the_loose_parts_their_player_owns() {
    run(
        &[
            "--empty",
            "--clients",
            "2",
            "-e",
            r#"
        local V=Vector3.new
        local player=game:GetService("Players"):GetPlayers()[1]
        local other=game:GetService("Players"):GetPlayers()[2]
        local function part(name,x,owner)
        	local p=Instance.new("Part") p.Name=name p.Size=V(2,2,2) p.Position=V(x,50,0) p.Parent=workspace
        	if owner then p:SetNetworkOwner(owner) end
        	return p
        end
        local mine,theirs,none,spare=part("Mine",0,player),part("Theirs",20,other),part("None",40),part("Line",60,player)
        local served=part("Served",80,player)
        local bv=Instance.new("BodyVelocity") bv.Name="BV" bv.MaxForce=Vector3.one*1e9 bv.Velocity=V(0,0,3) bv.Parent=served
        local keep=part("Keep",100,player)
        local a=Instance.new("Attachment",keep)
        local lv=Instance.new("LinearVelocity") lv.Name="LV" lv.Attachment0=a lv.ForceLimitsEnabled=false lv.VectorVelocity=V(0,0,4) lv.Parent=keep
        local align=part("Align",120,player)
        headless.sync()
        headless.client(player,[[
        	for _,name in {"Mine","Theirs","None"} do
        		local b=Instance.new("BodyVelocity") b.MaxForce=Vector3.one*1e9 b.Velocity=Vector3.new(0,0,10) b.Parent=workspace:WaitForChild(name)
        	end
        	local p=workspace.Line
        	local a=Instance.new("Attachment",p)
        	local l=Instance.new("LinearVelocity") l.Attachment0=a l.ForceLimitsEnabled=false l.VectorVelocity=Vector3.new(0,0,7) l.Parent=p
        	workspace.Served.BV.Velocity=Vector3.new(0,0,-6)
        	workspace.Keep.LV.VectorVelocity=Vector3.new(0,0,-8)
        	local a2=Instance.new("Attachment",workspace.Align)
        	local ap=Instance.new("AlignPosition") ap.Mode=Enum.PositionAlignmentMode.OneAttachment ap.Attachment0=a2 ap.MaxForce=1e9 ap.Responsiveness=200 ap.Position=Vector3.new(120,55,5) ap.Parent=workspace.Align
        ]])
        local function speed(p,y,z,what)
        	local v=p.AssemblyLinearVelocity
        	assert(math.abs(v.Z-z)<0.01 and (y==nil or math.abs(v.Y-y)<0.01),`{what}: {p.Name} {v}`)
        end
        task.wait(0.5)
        speed(mine,0,10,"client BodyVelocity") speed(spare,0,7,"client LinearVelocity")
        -- Only the owner's movers act.
        assert(theirs.AssemblyLinearVelocity.Y<-90 and none.AssemblyLinearVelocity.Y<-90)
        speed(theirs,nil,0,"another player's part") speed(none,nil,0,"the server's part")
        -- The owner's writes to a server's mover count, until the server writes again.
        speed(served,0,-6,"client write") speed(keep,0,-8,"client write")
        assert((align.Position-V(120,55,5)).Magnitude<0.01,tostring(align.Position))
        lv.VectorVelocity=V(0,0,2) bv.Velocity=V(0,0,1)
        task.wait(0.2)
        speed(served,0,1,"server write") speed(keep,0,2,"server write")
        -- A mover its client destroyed lets go, and so does one on a part given up.
        headless.client(player,"workspace.Keep.LV:Destroy() workspace.Served.BV:Destroy()")
        mine:SetNetworkOwner(nil) spare:SetNetworkOwner(nil)
        task.wait(0.3)
        for _,p in {served,keep,mine,spare} do assert(p.AssemblyLinearVelocity.Y<-50,`{p.Name} {p.AssemblyLinearVelocity}`) end
    "#,
        ],
        0,
    );
}

#[test]
fn animation_clip_provider_registers_and_loads_clips() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local acp, ksp = game:GetService("AnimationClipProvider"), game:GetService("KeyframeSequenceProvider")
        local function fails(want, name, ...)
            local ok, err = pcall(acp[name], acp, ...)
            assert(not ok and string.find(err, want, 1, true), `{name}: {err}`)
        end
        fails("Invalid AnimationClip instance passed", "RegisterAnimationClip", nil)
        fails("Invalid AnimationClip instance passed", "RegisterActiveAnimationClip", Instance.new("Folder"))
        fails("Unable to cast value to Object", "RegisterAnimationClip", "x")
        fails("Unable to cast double to ContentId", "GetAnimationClipAsync", 5)
        fails("null id", "GetAnimationClipAsync", "")
        fails("Animation failed to load", "GetAnimationClipAsync", "rbxassetid://1")
        -- Keyframe sequences share their IDs with KeyframeSequenceProvider.
        local seq = Instance.new("KeyframeSequence")
        seq.Name = "Wave"
        local id = acp:RegisterAnimationClip(seq)
        assert(#id == 32 and ksp:RegisterKeyframeSequence(seq) == id)
        local copy = acp:GetAnimationClipAsync(id)
        assert(copy ~= seq and copy.Name == "Wave" and copy:IsA("KeyframeSequence"))
        local active = acp:RegisterActiveAnimationClip(seq)
        assert(active == "active://0" and acp:GetAnimationClipAsync(active) == seq)
        -- A CurveAnimation keeps its curves and plays on a rig.
        local curves = Instance.new("CurveAnimation")
        curves.Loop = false
        local joint = Instance.new("Folder")
        joint.Name, joint.Parent = "Arm", curves
        local position, rotation = Instance.new("Vector3Curve"), Instance.new("EulerRotationCurve")
        position.Name, position.Parent = "Position", joint
        rotation.Name, rotation.Parent = "Rotation", joint
        local Linear = Enum.KeyInterpolationMode.Linear
        position:Y():SetKeys({ FloatCurveKey.new(0, 0, Linear), FloatCurveKey.new(0.5, 2, Linear) })
        rotation:Z():SetKeys({ FloatCurveKey.new(0, 0, Linear), FloatCurveKey.new(0.5, math.rad(90), Linear) })
        local marks = Instance.new("MarkerCurve")
        marks.Name, marks.Parent = "Spark", curves
        marks:InsertMarkerAtTime(0.25, "big")
        local curveId = acp:RegisterAnimationClip(curves)
        assert(curveId ~= id and acp:RegisterAnimationClip(curves:Clone()) == curveId)
        assert(acp:GetAnimationClipAsync(curveId):IsA("CurveAnimation"))
        assert(ksp:GetKeyframeSequenceAsync(curveId):IsA("KeyframeSequence"))
        local rig = Instance.new("Model")
        local base, limb = Instance.new("Part"), Instance.new("Part")
        base.Name, base.Anchored, base.Parent = "Base", true, rig
        limb.Name, limb.Parent = "Arm", rig
        rig.PrimaryPart = base
        local motor = Instance.new("Motor6D")
        motor.Part0, motor.Part1, motor.Parent = base, limb, base
        local controller = Instance.new("AnimationController")
        controller.Parent = rig
        local animator = Instance.new("Animator")
        animator.Parent = controller
        rig.Parent = workspace
        local animation = Instance.new("Animation")
        animation.AnimationId = curveId
        local track = animator:LoadAnimation(animation)
        assert(track.Length == 0.5, track.Length)
        local spark
        track:GetMarkerReachedSignal("Spark"):Connect(function(value) spark = value end)
        track:Play()
        task.wait(0.25)
        local _, angle = motor.Transform:ToAxisAngle()
        assert(math.abs(math.deg(angle) - 45) < 5, math.deg(angle))
        assert(math.abs(motor.Transform.Y - 1) < 0.1, motor.Transform.Y)
        track.Stopped:Wait()
        assert(spark == "big")
        -- Later edits change the content, and so the hash.
        position:Y():InsertKey(FloatCurveKey.new(1, 0, Linear))
        assert(acp:RegisterAnimationClip(curves) ~= curveId)
        -- Fixtures, and the animations a user owns.
        headless.animations = { [5] = { length = 1, keyframes = { { name = "Swing", time = 0.25 } } }, [6] = curves }
        assert(acp:GetAnimationClipAsync("rbxassetid://5"):GetKeyframes()[1].Name == "Swing")
        local fixture = acp:GetAnimationClipAsync("rbxassetid://6")
        assert(fixture:IsA("CurveAnimation") and fixture ~= curves)
        animation.AnimationId = "rbxassetid://6"
        assert(animator:LoadAnimation(animation).Length == 1)
        assert(ksp:GetKeyframeSequenceAsync("rbxassetid://6"):IsA("KeyframeSequence"))
        headless.userAnimations = { [7] = { { AssetId = 5, Name = "Swing" } } }
        assert(acp:GetAnimationsAsync(7):GetCurrentPage()[1].Name == "Swing")
        fails("userId is not a positive number", "GetAnimationsAsync", 0)
        fails("Argument 1 missing or nil", "GetAnimationsAsync")
        -- Legacy game passes are assets.
        local player = game:GetService("Players"):GetPlayers()[1]
        local passes = game:GetService("GamePassService")
        headless.ownedAssets = { [player.UserId] = { [99] = true } }
        assert(passes:PlayerHasPass(player, 99) == true and passes:PlayerHasPass(player, 98) == false)
        local ok, err = pcall(passes.PlayerHasPass, passes, workspace, 99)
        assert(not ok and string.find(err, "expected 'Player' instance type", 1, true), err)
    "#,
        ],
        0,
    );
}

#[test]
fn procedural_models_generate_from_their_module() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local V = Vector3.new
        local function module(source, name)
            local m = Instance.new("ModuleScript")
            m.Name, m.Source = name or "Gen", source
            return m
        end
        local function model(source)
            local p = Instance.new("ProceduralModel")
            p.Generator = module(source)
            return p
        end
        local LADDER = [[
            local runs = 0
            return {
                Attributes = { Count = 2, Fail = false },
                OnGenerate = function(parameters, target)
                    runs += 1
                    if parameters.Attributes.Fail then error("nope") end
                    for i = 1, parameters.Attributes.Count do
                        parameters:Pause()
                        local q = Instance.new("Part")
                        q.Name, q.Anchored = "P" .. i, true
                        q.Size, q.Position = parameters.Size / 2, Vector3.new(5 * i, 0, 0)
                        q.Parent = target
                        if i == 1 then target:SetPrimaryPart(q) end
                    end
                    target:SetAttribute("Run", runs)
                end,
            }
        ]]
        -- Out of the DataModel, only ForceGeneration generates.
        local p = model(LADDER)
        assert(p.Size == V(12, 12, 12) and p.GenerationError == "" and p:GetAttribute("Count") == nil)
        local ok, err = pcall(p.WaitForGenerationAsync, p)
        assert(not ok and string.find(err, "outside the DataModel will not generate", 1, true), err)
        assert(p:ForceGeneration() == true and p:GetAttribute("Count") == 2 and p:GetAttribute("Fail") == false)
        local out = p:FindFirstChildOfClass("GeneratedFolder")
        assert(out.Name == "Generated" and #out:GetChildren() == 2 and out.P1.Size == V(6, 6, 6) and out.P2.Position == V(10, 0, 0))
        -- The primary part keeps the model's pivot at the origin it generated around.
        assert(p.PrimaryPart == out.P1 and p:GetPivot().Position == Vector3.zero)
        -- Nothing changed, so nothing runs; a new input does.
        local first = out.P1
        assert(p:ForceGeneration() and out.P1 == first)
        p:PivotTo(CFrame.new(100, 0, 0) * CFrame.Angles(0, math.rad(90), 0))
        p.Size = V(4, 4, 4)
        p:SetAttribute("Count", 1)
        assert(p:ForceGeneration() and #out:GetChildren() == 1 and out.P1 ~= first and out.P1.Size == V(2, 2, 2))
        assert((out.P1.Position - V(100, 0, -5)).Magnitude < 1e-3, tostring(out.P1.Position))
        -- A scaled model generates at its scale.
        p:PivotTo(CFrame.new(10, 0, 0))
        p:ScaleTo(2)
        assert(p.Size == V(8, 8, 8) and out.P1.Size == V(4, 4, 4))
        p:SetAttribute("Count", 2)
        assert(p:ForceGeneration() and out.P2.Size == V(4, 4, 4) and (out.P2.Position - V(30, 0, 0)).Magnitude < 1e-3, tostring(out.P2.Position))
        p:ScaleTo(1)
        -- A failure leaves a placeholder and the error.
        local errors = 0
        p:GetPropertyChangedSignal("GenerationError"):Connect(function() errors += 1 end)
        p:SetAttribute("Fail", true)
        assert(p:ForceGeneration() == false and p.GenerationError == "Gen:6: nope", p.GenerationError)
        assert(#out:GetChildren() == 14 and out:FindFirstChild("OOF!") and errors == 1)
        assert(out.Part.Size == V(3, 3, 3) and out.Part.Transparency > 0.79)
        assert(not pcall(function() p.GenerationError = "x" end), "read only")
        p:SetAttribute("Fail", false)
        assert(p:ForceGeneration() and p.GenerationError == "" and #out:GetChildren() == 2 and errors == 2)
        -- Clones hold their contents and do not run again until something changes.
        local copy = p:Clone()
        assert(copy:ForceGeneration() and #copy.Generated:GetChildren() == 2 and copy.Generated ~= out)
        copy.Parent = workspace
        copy:SetAttribute("Count", 3)
        assert(copy:WaitForGenerationAsync() and #copy.Generated:GetChildren() == 3 and #out:GetChildren() == 2)
        -- Clearing the generator keeps the contents.
        p.Generator = nil
        p:SetAttribute("Count", 9)
        assert(p:ForceGeneration() and #out:GetChildren() == 2)
        ok, err = pcall(function() p.Generator = Instance.new("Folder") end)
        assert(not ok and string.find(err, "Expected ModuleScript got Folder", 1, true), err)
        -- Broken modules.
        local function fails(source, message)
            local m = model(source)
            assert(m:ForceGeneration() == false and m.GenerationError == message, `{source}: {m.GenerationError}`)
        end
        fails("return 5", "Invalid Generator module setup")
        fails("return { Attributes = {} }", "Invalid Generator module setup")
        fails("return {{", "Error loading Generator module")
        fails("return { OnGenerate = function() return 5 end }", "OnGenerate returned 1 values, it must return none.")
        -- A generator cannot force a generation.
        local nested = model("return { OnGenerate = function() script.Parent:ForceGeneration() end }")
        nested.Name = "Self"
        nested.Generator.Parent = nested
        assert(not nested:ForceGeneration() and string.find(nested.GenerationError, "cannot be called inside a generator", 1, true))
        -- In the DataModel generation is scheduled, and may yield, which a forced one cannot.
        local slow = model("return { Attributes = { N = 1 }, OnGenerate = function(p, t) task.wait(0.5) local f = Instance.new('Folder') f.Name = 'F' .. p.Attributes.N f.Parent = t end }")
        assert(slow:ForceGeneration() == false and slow.GenerationError == "" and not slow:FindFirstChild("Generated"))
        slow.Parent = workspace
        assert(not slow:FindFirstChild("Generated"))
        local started = os.clock()
        assert(slow:WaitForGenerationAsync() == true and slow.Generated.F1 and os.clock() - started >= 0.5)
        -- A change during a generation runs another.
        slow:SetAttribute("N", 2)
        task.wait(0.2)
        slow:SetAttribute("N", 3)
        assert(slow:WaitForGenerationAsync() and slow.Generated:FindFirstChild("F3") and #slow.Generated:GetChildren() == 1)
        -- New source regenerates too, and leaving the DataModel cancels.
        slow.Generator.Source = string.gsub(slow.Generator.Source, "'F'", "'G'")
        assert(slow:WaitForGenerationAsync() and slow.Generated:FindFirstChild("G3"))
        slow:SetAttribute("N", 4)
        task.delay(0.1, function() slow.Parent = nil end)
        assert(slow:WaitForGenerationAsync() == false and slow.Generated:FindFirstChild("G3"))
        -- Clients see the server's output, and generate the models their scripts make.
        headless.sync()
        local player = game:GetService("Players"):GetPlayers()[1]
        local seen, mine = headless.client(player, [[
            local copy = workspace:WaitForChild("ProceduralModel")
            local own = Instance.new("ProceduralModel")
            own.Name = "Own"
            own.Generator = copy.Generator or Instance.new("ModuleScript")
            local g = Instance.new("ModuleScript")
            g.Source = "return { OnGenerate = function(p, t) if game:GetService('RunService'):IsClient() then Instance.new('Part').Parent = t end end }"
            own.Generator = g
            own.Parent = workspace
            return #copy.Generated:GetChildren(), own:WaitForGenerationAsync() and #own.Generated:GetChildren()
        ]])
        assert(seen == 3 and mine == 1, `{seen} {mine}`)
        assert(not workspace:FindFirstChild("Own"))
    "#,
        ],
        0,
    );
}

#[test]
fn video_players_play_wire_and_sample() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        headless.videos = { ["rbxassetid://7"] = { length = 1, resolution = Vector2.new(1280, 720) }, [8] = 0.5 }
        local v = Instance.new("VideoPlayer")
        local log = {}
        for _, name in { "DidEnd", "DidLoop", "PlayFailed" } do
            v[name]:Connect(function(why) table.insert(log, if why then `{name}:{why.Name}` else name) end)
        end
        assert(not v.IsLoaded and not v.IsPlaying and v.TimeLength == 0 and v.Resolution == Vector2.zero)
        assert(not pcall(function() v.IsPlaying = true end), "read only")
        v.PlaybackSpeed, v.Volume = 5, 50
        assert(v.PlaybackSpeed == 1 and v.Volume == 3)
        v.PlaybackSpeed, v.Volume = -5, 1
        assert(v.PlaybackSpeed == 0)
        v.PlaybackSpeed = 1
        -- Play loads the video and starts it on the next frame.
        v.VideoContent = Content.fromUri("rbxassetid://7")
        v.Parent = workspace
        v:Play()
        assert(not v.IsLoaded and not v.IsPlaying)
        task.wait()
        assert(v.IsLoaded and v.IsPlaying and v.TimeLength == 1 and v.Resolution == Vector2.new(1280, 720))
        task.wait(0.5)
        v:Pause()
        local held = v.TimePosition
        assert(not v.IsPlaying and math.abs(held - 0.5) < 0.05, held)
        task.wait(0.2)
        assert(v.TimePosition == held)
        v.TimePosition = 0.9
        v:Play()
        task.wait(0.2)
        assert(not v.IsPlaying and v.TimePosition == 1 and log[1] == "DidEnd")
        -- At half speed and looping, it wraps without ending.
        v.Looping, v.PlaybackSpeed = true, 0.5
        v:Play()
        assert(v.TimePosition == 0)
        task.wait(2.2)
        assert(v.IsPlaying and math.abs(v.TimePosition - 0.1) < 0.05 and log[2] == "DidLoop" and #log == 2, table.concat(log, " "))
        v:Unload()
        assert(not v.IsLoaded and not v.IsPlaying and v.TimePosition == 0 and v.TimeLength == 0)
        v.VideoContent = Content.fromUri("rbxassetid://9")
        v:Play()
        task.wait()
        assert(not v.IsPlaying and log[3] == "PlayFailed:Failure" and headless.limits.missingVideo == 1)

        -- Wires join a player to a display and to audio.
        local display, wire = Instance.new("VideoDisplay"), Instance.new("Wire")
        assert(#v:GetInputPins() == 0 and v:GetOutputPins()[1] == "Output" and display:GetInputPins()[1] == "Input" and #display:GetOutputPins() == 0)
        local wired
        display.WiringChanged:Connect(function(on, pin, w, other) wired = on and pin == "Input" and w == wire and other == v end)
        wire.SourceInstance, wire.TargetInstance, wire.Parent = v, display, v
        assert(wire.Connected and wired and v:GetConnectedWires("Output")[1] == wire and display:GetConnectedWires("Input")[1] == wire)
        wire.TargetInstance = Instance.new("AudioEmitter")
        assert(wire.Connected and #display:GetConnectedWires("Input") == 0)

        -- The server's Play reaches clients, whose scripts may pause their own copy.
        v.VideoContent, v.Looping, v.PlaybackSpeed = Content.fromUri("rbxassetid://7"), false, 1
        headless.sync()
        local player = game:GetService("Players"):GetPlayers()[1]
        v:Play()
        task.wait(0.2)
        local playing, at = headless.client(player, "local v = workspace.VideoPlayer return v.IsPlaying, v.TimePosition")
        assert(playing and math.abs(at - v.TimePosition) < 0.05, `{at} {v.TimePosition}`)
        headless.client(player, "workspace.VideoPlayer:Pause()")
        task.wait(0.2)
        assert(v.IsPlaying and headless.client(player, "return workspace.VideoPlayer.IsPlaying") == false)

        -- Samplers are for clients.
        local ok, err = pcall(game:GetService("VideoService").CreateVideoSamplerAsync, game:GetService("VideoService"), v.VideoContent, {})
        assert(not ok and string.find(err, "can only be created on the Client", 1, true), err)
        assert(headless.client(player, [[
            local service = game:GetService("VideoService")
            assert(not pcall(service.CreateVideoSamplerAsync, service, Content.fromUri("rbxassetid://9"), {}))
            assert(not pcall(service.CreateVideoSamplerAsync, service, Content.fromUri("rbxassetid://7"), { Size = 5 }))
            local sampler = service:CreateVideoSamplerAsync(Content.fromUri("rbxassetid://7"), { Size = Enum.VideoSampleSize.Full })
            assert(sampler.TimeLength == 1 and sampler.VideoContent.Uri == "rbxassetid://7")
            local samples = sampler:GetSamplesAtTimesAsync({ 0, 5, 0.5 })
            assert(samples[1].Time == 0 and samples[2] == nil and samples[3].Time == 0.5)
            return typeof(samples[1].Image) == "Content" and samples[1].Image ~= samples[3].Image
        ]]))
    "#,
        ],
        0,
    );
}

#[test]
fn the_gamepad_cursor_and_modifier_keys() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local player = game:GetService("Players"):GetPlayers()[1]
        local world = headless.clientGame(player)
        local service, input = world:GetService("GamepadService"), world:GetService("UserInputService")
        local gui = Instance.new("ScreenGui")
        gui.IgnoreGuiInset = true
        gui.Parent = world:GetService("Players").LocalPlayer:FindFirstChildOfClass("PlayerGui") or headless.create("PlayerGui", world:GetService("Players").LocalPlayer)
        local button = Instance.new("TextButton")
        button.Position, button.Size, button.Parent = UDim2.fromOffset(100, 200), UDim2.fromOffset(80, 40), gui
        local clicks, entered, changes = 0, 0, 0
        button.Activated:Connect(function() clicks += 1 end)
        button.MouseEnter:Connect(function() entered += 1 end)
        service:GetPropertyChangedSignal("GamepadCursorEnabled"):Connect(function() changes += 1 end)
        -- Without a gamepad it stays off.
        service:EnableGamepadCursor(button)
        assert(service.GamepadCursorEnabled == false and changes == 0)
        headless.gamepad(player, Enum.UserInputType.Gamepad1)
        service:EnableGamepadCursor(button)
        assert(service.GamepadCursorEnabled and changes == 1 and entered == 1)
        local center = button.AbsolutePosition + button.AbsoluteSize / 2
        assert(headless.mouseLocation == center, tostring(headless.mouseLocation))
        -- ButtonA clicks what the cursor is over.
        headless.key(player, Enum.KeyCode.ButtonA, true)
        headless.key(player, Enum.KeyCode.ButtonA, false)
        assert(clicks == 1, clicks)
        -- Objects that cannot start it give the default position and a warning.
        local viewport = world:GetService("Workspace").CurrentCamera.ViewportSize
        button.Visible = false
        service:EnableGamepadCursor(button)
        assert(headless.mouseLocation == viewport / 2 and headless.status().warnings == 1)
        button.Visible = true
        button.Position = UDim2.fromOffset(-20, 0)
        service:EnableGamepadCursor(button)
        assert(headless.mouseLocation == viewport / 2 and headless.status().warnings == 2)
        assert(not pcall(service.EnableGamepadCursor, service, Instance.new("Frame")))
        assert(not pcall(service.EnableGamepadCursor, service, workspace))
        -- A scrolling frame brings its child into view.
        local scroller, row = Instance.new("ScrollingFrame"), Instance.new("Frame")
        scroller.Size, scroller.CanvasSize, scroller.Parent = UDim2.fromOffset(200, 100), UDim2.fromOffset(0, 1000), gui
        row.Position, row.Size, row.Parent = UDim2.fromOffset(0, 500), UDim2.fromOffset(100, 20), scroller
        service:EnableGamepadCursor(row)
        assert(scroller.CanvasPosition.Y == 420, tostring(scroller.CanvasPosition))
        assert(headless.mouseLocation == row.AbsolutePosition + row.AbsoluteSize / 2 and headless.status().warnings == 2)
        service:DisableGamepadCursor()
        assert(not service.GamepadCursorEnabled and changes == 2)
        service:EnableGamepadCursor()
        headless.gamepad(player, Enum.UserInputType.Gamepad1, false)
        assert(not service.GamepadCursorEnabled, "it goes with its gamepad")
        -- InputObjects report the modifiers held.
        local held
        input.InputBegan:Connect(function(object)
            held = {}
            for _, key in Enum.ModifierKey:GetEnumItems() do
                if object:IsModifierKeyDown(key) then table.insert(held, key.Name) end
            end
            table.sort(held)
        end)
        headless.key(player, Enum.KeyCode.E, true)
        assert(#held == 0)
        headless.key(player, Enum.KeyCode.RightShift, true)
        headless.key(player, Enum.KeyCode.LeftControl, true)
        headless.key(player, Enum.UserInputType.MouseButton1, true)
        assert(table.concat(held, ",") == "Ctrl,Shift", table.concat(held, ","))
        headless.key(player, Enum.KeyCode.RightShift, false)
        headless.key(player, Enum.KeyCode.F, true)
        assert(table.concat(held, ",") == "Ctrl", table.concat(held, ","))
    "#,
        ],
        0,
    );
}

#[test]
fn audio_channel_mixers_and_splitters_follow_their_layout() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        headless.soundLengths = { ["rbxassetid://1"] = 10 }
        headless.waveforms = { ["rbxassetid://1"] = function(t) return 0.5 * math.sin(2 * math.pi * 1500 * t) end }
        local function wire(from, to, out, into)
            local w = Instance.new("Wire")
            w.SourceName, w.TargetName = out or "Output", into or "Input"
            w.SourceInstance, w.TargetInstance = from, to
            w.Parent = to
            return w
        end
        local function make(class)
            local o = Instance.new(class)
            o.Parent = workspace
            return o
        end
        local splitter, mixer = make("AudioChannelSplitter"), make("AudioChannelMixer")
        assert(splitter.Layout == Enum.AudioChannelLayout.Stereo and #splitter:GetOutputPins() == 13 and #splitter:GetInputPins() == 1)
        assert(#mixer:GetInputPins() == 13 and mixer:GetOutputPins()[1] == "Output" and table.find(mixer:GetInputPins(), "TopBackLeft"))
        assert(make("AudioStreamReader"):GetInputPins()[1] == "Input" and make("AudioStreamWriter"):GetOutputPins()[1] == "Output")
        local player, analyzer = make("AudioPlayer"), make("AudioAnalyzer")
        player.Asset, player.Looping = "rbxassetid://1", true
        local events = 0
        splitter.WiringChanged:Connect(function(on, pin) if on and pin == "Left" then events += 1 end end)
        wire(player, splitter)
        local left = wire(splitter, mixer, "Left", "Left")
        local right = wire(splitter, mixer, "Right", "Right")
        wire(mixer, analyzer)
        assert(left.Connected and right.Connected and events == 1 and mixer:GetConnectedWires("Left")[1] == left)
        assert(not wire(splitter, mixer, "Nope", "Left").Connected)
        task.wait()
        player:Play()
        task.wait(0.5)
        local listener = game:GetService("Players"):GetPlayers()[1]
        local function peak(want, what)
            task.wait(0.1)
            local got = headless.client(listener, "return workspace.AudioAnalyzer.PeakLevel")
            assert(math.abs(got - want) < 1e-6, `{what}: {got}`)
        end
        peak(0.5, "both channels")
        right.SourceInstance = nil
        peak(0.25, "one of two channels")
        -- A pin the Layout does not use is silent, from a splitter or into a mixer.
        left.SourceName = "Center"
        peak(0, "a splitter's unused channel")
        left.SourceName = "Output"
        peak(0.25, "a splitter's Output")
        left.TargetName = "Center"
        peak(0, "a mixer's unused channel")
        mixer.Layout = Enum.AudioChannelLayout.Mono
        peak(0.5, "Mono takes Center")
        left.TargetName = "Input"
        mixer.Layout = Enum.AudioChannelLayout.Surround_7_1_4
        peak(0.5, "Input passes as it is")
    "#,
        ],
        0,
    );
}

#[test]
fn values_serialize_to_the_bytes_studio_writes() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local service = game:GetService("SerializationService")
        local function hex(b)
            return (string.gsub(buffer.tostring(b), ".", function(c) return string.format("%02x", string.byte(c)) end))
        end
        local V, X = Vector3.new, Vector3int16.new
        -- The bytes Studio wrote on 2026-12-22.
        local STUDIO = {
            { true, "0301" }, { 5, "060000000000001440" }, { "hi", "02020000006869" }, { V(1, 2, 3), "110000803f0000004000004040" },
            { { 1, 2 }, "070200000006000000000000f03f060000000000000040" }, { { a = 1 }, "0801000000010000006106000000000000f03f" }, { {}, "0700000000" },
            { buffer.fromstring("ab"), "28020000006162" }, { Vector2.new(1, 2), "100000803f00000040" }, { Vector2int16.new(1, 2), "1201000200" }, { X(1, 2, 3), "13010002000300" },
            { CFrame.new(1, 2, 3), "140000803f000000400000404002" }, { CFrame.fromMatrix(Vector3.zero, -Vector3.zAxis, -Vector3.xAxis), "1400000000000000000000000022" },
            { Ray.new(V(1, 2, 3), V(4, 5, 6)), "0b0000803f0000004000004040000080400000a0400000c040" }, { Rect.new(1, 2, 3, 4), "1c0000803f000000400000404000008040" },
            { Region3int16.new(X(1, 2, 3), X(4, 5, 6)), "20010002000300040005000600" }, { NumberRange.new(1, 2), "1b0000803f00000040" },
            { Color3.new(1, 0.5, 0), "0f0000803f0000003f00000000" }, { BrickColor.new("Really red"), "0eec030000" },
            { ColorSequence.new(Color3.new(1, 0, 0), Color3.new(0, 0, 1)), "190200000000000000000000000000803f0000000000000000000000000000803f00000000000000000000803f" },
            { ColorSequenceKeypoint.new(0.5, Color3.new(1, 0, 0)), "1a000000000000003f0000803f0000000000000000" },
            { NumberSequence.new(0, 1), "1702000000000000000000000000000000000000000000803f0000803f" }, { NumberSequenceKeypoint.new(0.5, 1, 0.25), "180000803e0000003f0000803f" },
            { UDim.new(0.5, 3), "090000003f03000000" }, { UDim2.new(0.5, 3, 0.25, 4), "0a0000003f030000000000803e04000000" },
            { Path2DControlPoint.new(UDim2.new(0, 1, 0, 2), UDim2.new(0, 3, 0, 4), UDim2.new(0, 5, 0, 6)), "23000000000100000000000000020000000000000003000000000000000400000000000000050000000000000006000000" },
            { Font.new("rbxasset://fonts/families/Arial.json", Enum.FontWeight.Thin, Enum.FontStyle.Italic), "216400012400000072627861737365743a2f2f666f6e74732f66616d696c6965732f417269616c2e6a736f6e00000000" },
            { Enum.Material.Neon, "15080000004d6174657269616c20010000" }, { Axes.new(Enum.Axis.X, Enum.Axis.Z), "0d05000000" }, { Faces.new(Enum.NormalId.Top, Enum.NormalId.Left), "0c0a000000" },
            { PhysicalProperties.new(1, 0.5, 0.25, 2, 3, 0.125), "1d010000803f0000003f0000803e00000040000040400000003e" },
            { TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out, 2, true, 1), "240000003f0000803f02000000020000000100000001" },
            { SecurityCapabilities.new(Enum.SecurityCapability.Basic, Enum.SecurityCapability.Audio), "220000300000000000" },
            { { a = { 1 }, b = "x" }, "08020000000100000061070100000006000000000000f03f0100000062020100000078" },
            { { 1, 2, x = 3 }, "070200000006000000000000f03f060000000000000040" }, { { [5] = 1 }, "0801000000010000003506000000000000f03f" },
        }
        for i, case in STUDIO do
            local got = service:SerializeValue(case[1])
            assert(hex(got) == case[2], `{i} {typeof(case[1])}: {hex(got)}`)
            local back = service:DeserializeValue(got)
            assert(typeof(back) == typeof(case[1]), typeof(back))
            if type(back) ~= "table" and type(back) ~= "buffer" then
                assert(back == case[1], `{i} {typeof(back)}: {tostring(back)}`)
            end
        end
        assert(service:SerializeValue(0 / 0) and service:DeserializeValue(service:SerializeValue(math.huge)) == math.huge)
        local region = service:DeserializeValue(service:SerializeValue(Region3.new(V(0, 0, 0), V(4, 8, 12))))
        assert(region.Size == V(4, 8, 12) and region.CFrame.Position == V(2, 4, 6))
        local turned = CFrame.new(1, 2, 3) * CFrame.Angles(0.1, 0.2, 0.3)
        assert(service:DeserializeValue(service:SerializeValue(turned)) == turned)
        -- Tables come back whole and new, a shared one as two.
        local inner = { size = V(4, 1, 4) }
        local built = { name = "Base", parts = { inner, inner }, [7] = "seven" }
        local back = service:DeserializeValue(service:SerializeValue(built, Enum.SerializationFormat.Binary))
        assert(back.name == "Base" and back["7"] == "seven" and #back.parts == 2 and back.parts[1].size == inner.size and back.parts[1] ~= back.parts[2])
        -- Errors.
        local function fails(want, fn, ...)
            local ok, err = pcall(fn, service, ...)
            assert(not ok and string.find(err, want, 1, true), `{want}: {err}`)
        end
        local write, read = service.SerializeValue, service.DeserializeValue
        fails("Argument 1 missing or nil", write, nil)
        for _, bad in { workspace, print, DateTime.now(), Enum.Material, { { print } } } do
            fails("value contains a type that cannot be serialized", write, bad)
        end
        local loop = {}
        loop.a = loop
        fails("tables cannot be cyclic", write, loop)
        fails("Invalid table key type used", write, { [true] = 1 })
        fails("Unable to cast string to SerializationFormat", write, 1, "x")
        fails("not supported", write, 1, Enum.SerializationFormat.Json)
        local deep = {}
        for _ = 1, 99 do deep = { deep } end
        assert(service:DeserializeValue(write(service, deep)))
        fails("nested deeper than the maximum of 100", write, { deep })
        fails("more than the maximum of 250000 table entries", write, table.create(250001, true))
        fails("more than the maximum of 4194304 bytes", write, string.rep("a", 4 * 1024 * 1024 + 1))
        for data, want in {
            [""] = "Unexpected end of file while reading bytes",
            ["\6\1\0"] = "Unexpected end of file while reading bytes",
            zzzz = "Unknown serialization type",
            ["\3\1\0"] = "buffer has data after the serialized value",
            ["\3\2"] = "VariantSerializer bool is not 0 or 1",
            ["\2\9\0\0\0a"] = "VariantSerializer length exceeds remaining data",
            ["\7\255\255\255\255"] = "VariantSerializer length exceeds remaining data",
            ["\20" .. string.rep("\0", 12) .. "\99"] = "VariantSerializer CFrame orientation is invalid",
            [string.rep("\7\1\0\0\0", 100) .. "\7\0\0\0\0"] = "VariantSerializer nesting exceeds the maximum depth",
        } do
            fails(want, read, buffer.fromstring(data))
        end
        fails("Unable to cast string to buffer", read, "zzzz")
        assert(service:DeserializeValue(buffer.fromstring("\21\3\0\0\0Foo\0\0\0\0")) == nil)
    "#,
        ],
        0,
    );
}

#[test]
fn recommendations_register_list_and_log() {
    run(
        &[
            "--empty",
            "--clients",
            "2",
            "-e",
            r#"
        local service, players = game:GetService("RecommendationService"), game:GetService("Players")
        local a, b = players:GetPlayers()[1], players:GetPlayers()[2]
        local function fails(want, name, ...)
            local ok, err = pcall(service[name], service, ...)
            assert(not ok and string.find(err, want, 1, true), `{name}: {err}`)
        end
        local item = { ContentType = Enum.RecommendationItemContentType.Dynamic, ReferenceId = "ref-1", Duration = 60, CustomTags = { "summer" }, Attributes = { { AssetId = 5 } } }
        -- Studio's requests are refused, as Roblox's are, until a test gives a fixture.
        fails("HTTP 403 (Forbidden)", "RegisterItemAsync", a, item)
        headless.recommendations = { items = { { ItemId = "old", ReferenceId = "seed", Creator = { CreatorId = 77, CreatorType = Enum.CreatorType.User } } } }
        local first = service:RegisterItemAsync(a, item)
        assert(first.ReferenceId == "ref-1" and type(first.ItemId) == "string")
        fails("HTTP 400", "RegisterItemAsync", a, { ReferenceId = "x", ContentType = item.ContentType, CustomTags = { "a,b" } })
        fails("HTTP 400", "RegisterItemAsync", a, {})
        local got = service:GetRecommendationItemAsync(first.ItemId)
        assert(got.TracingId == "" and got.Creator.CreatorId == a.UserId and got.CustomTags[1] == "summer" and got.Attributes[1].AssetId == 5)
        assert(got.Visibility == Enum.RecommendationItemVisibility.Public)
        fails("HTTP 404", "GetRecommendationItemAsync", "nope")
        -- Lists page, and leave private items to their creator.
        local hidden = service:RegisterItemAsync(b, item)
        service:UpdateItemAsync({ ItemId = hidden.ItemId, Visibility = Enum.RecommendationItemVisibility.Private, CustomTags = { "winter" } })
        fails("ConfigName must be provided", "GenerateItemListAsync", {})
        fails("LocationId must be provided", "GenerateItemListAsync", { ConfigName = "RecentlyAdded" })
        fails("HTTP 400", "GenerateItemListAsync", { ConfigName = "RecentlyAdded", LocationId = "Lobby" })
        local context = { UserId = tostring(a.UserId) }
        fails("HTTP 400", "GenerateItemListAsync", { ConfigName = "Nope", LocationId = "Lobby", CustomContexts = context })
        local pages = service:GenerateItemListAsync({ ConfigName = "RecentlyAdded", LocationId = "Lobby", PageSize = 1, CustomContexts = context })
        assert(pages:IsA("RecommendationPages") and not pages.IsFinished)
        local top = pages:GetCurrentPage()[1]
        assert(top.ItemId == first.ItemId and top.TracingId ~= "")
        pages:AdvanceToNextPageAsync()
        assert(pages.IsFinished and pages:GetCurrentPage()[1].ItemId == "old")
        local own = service:GenerateItemListAsync({ ConfigName = "PlayerSpecific", LocationId = "Lobby", CustomContexts = { UserId = "77" } }):GetCurrentPage()
        assert(#own == 1 and own[1].ItemId == "old")
        headless.recommendations.rank = function(list) return { list[#list] } end
        local ranked = service:GenerateItemListAsync({ ConfigName = "MaximizePlays", LocationId = "Lobby", CustomContexts = context }):GetCurrentPage()
        assert(#ranked == 1 and ranked[1].ItemId == "old")
        -- Clients list their own items, log events and remove only what is theirs.
        fails("should only be called with Client Run Context", "LogActionEvent", Enum.RecommendationActionType.Play, "a", "b")
        local ok, err = headless.client(b, string.format([[
            local service = game:GetService("RecommendationService")
            local mine = service:GenerateItemListAsync({ ConfigName = "PlayerOwnedItems", LocationId = "Mine" }):GetCurrentPage()
            assert(#mine == 1 and mine[1].CustomTags[1] == "winter")
            service:LogImpressionEvent(Enum.RecommendationImpressionType.View, mine[1].ItemId, mine[1].TracingId, { Duration = 5 })
            service:LogActionEvent(Enum.RecommendationActionType.AddReaction, mine[1].ItemId, mine[1].TracingId, { ReactionType = "Like" })
            service:LogPreferenceEvent(Enum.RecommendationPreferenceType.AddFollow, Enum.RecommendationPreferenceTargetType.CustomTag, "winter", "", "")
            assert(not pcall(service.LogActionEvent, service, "Play", "a", "b"))
            local ok, err = pcall(service.RemoveItemAsync, service, %q)
            assert(not ok and string.find(err, "HTTP 403", 1, true), err)
            ok, err = pcall(service.GetRecommendationItemAsync, service, "x")
            assert(not ok and string.find(err, "must run as Server Script", 1, true), err)
            service:RemoveItemAsync(mine[1].ItemId)
            return true
        ]], first.ItemId))
        assert(ok, err)
        local events = headless.recommendationEvents
        assert(#events == 3 and events[1].details.Duration == 5 and events[2].type == Enum.RecommendationActionType.AddReaction and events[2].player == b and events[3].targetId == "winter")
        fails("HTTP 404", "GetRecommendationItemAsync", hidden.ItemId)
        service:RemoveItemAsync(first.ItemId)
        fails("HTTP 404", "GetRecommendationItemAsync", first.ItemId)
    "#,
        ],
        0,
    );
}

#[test]
fn moderation_reviews_reach_processors() {
    run(
        &[
            "--empty",
            "--clients",
            "1",
            "-e",
            r#"
        local service = game:GetService("ModerationService")
        local player = game:GetService("Players"):GetPlayers()[1]
        local function fails(want, name, ...)
            local ok, err = pcall(service[name], service, ...)
            assert(not ok and string.find(err, want, 1, true), `{name}: {err}`)
        end
        fails("Unsupported content format", "CreateReviewableContentKey", Content.fromUri("rbxassetid://1"))
        fails("needs an Image or Video", "CreateReviewableContentAsync", { Content = { { Image = { UserId = 1, ContentKey = "x" } } } })
        fails("must list one item", "CreateReviewableContentAsync", { Content = {} })
        -- A screenshot a client took goes to review, and processors hear the result.
        local remote = Instance.new("RemoteEvent")
        remote.Parent = game:GetService("ReplicatedStorage")
        local uri
        remote.OnServerEvent:Connect(function(_, id) uri = id end)
        headless.sync()
        headless.client(player, [[
            game:GetService("CaptureService"):CaptureScreenshot(function(id) game:GetService("ReplicatedStorage").RemoteEvent:FireServer(id) end)
            local service = game:GetService("ModerationService")
            local ok, err = pcall(service.BindReviewableContentEventProcessor, service, 1, print)
            assert(not ok and string.find(err, "may only be called on the server", 1, true), err)
        ]])
        task.wait(0.1)
        local key = service:CreateReviewableContentKey(Content.fromUri(uri))
        headless.moderation = { reviewTime = 1, pollTime = 5, review = function(entry)
            assert(entry.userId == player.UserId and entry.kind == "Image")
            return { ModerationResult = { Category = Enum.ModerationResultCategory.ViolationDetected, Labels = { Enum.ModerationResultLabel.Bullying } } }
        end }
        local log, accept = {}, false
        local function processor(name, answer)
            return function(event)
                table.insert(log, name)
                assert(event.Id == "mine" and event.Ref == "ref" and event.State == Enum.ReviewableContentState.Completed)
                assert(event.ModerationResult.Labels[1] == Enum.ModerationResultLabel.Bullying)
                return answer()
            end
        end
        service:BindReviewableContentEventProcessor(5, processor("late", function() return accept end))
        local early = service:BindReviewableContentEventProcessor(1, processor("early", function() return nil end))
        fails("needs an Image or Video", "CreateReviewableContentAsync", { Content = { { Video = { UserId = 1, ContentKey = key } } } })
        local config = { Id = "mine", Ref = "ref", Content = { { Image = { UserId = player.UserId, ContentKey = key } } } }
        assert(service:CreateReviewableContentAsync(config) == "mine")
        fails("already exists", "CreateReviewableContentAsync", config)
        task.wait(0.5)
        assert(#log == 0 and headless.reviewableContent[1].state == Enum.ReviewableContentState.Pending)
        task.wait(1)
        assert(table.concat(log, ",") == "early,late", table.concat(log, ","))
        -- Nobody acknowledged it, so it comes again; an acknowledged one does not.
        early:Disconnect()
        accept = true
        task.wait(5)
        assert(table.concat(log, ",") == "early,late,late" and headless.reviewableContent[1].acknowledged, table.concat(log, ","))
        task.wait(11)
        assert(#log == 3)
        headless.moderation = { allowed = false }
        fails("not available to this universe", "CreateReviewableContentAsync", { Content = config.Content })
    "#,
        ],
        0,
    );
}

#[test]
fn device_trust_rejects_players() {
    run(
        &[
            "--empty",
            "--no-studio",
            "-e",
            r#"
        local service, players = game:GetService("IntegrityService"), game:GetService("Players")
        local Level, Decision = Enum.PlayerDeviceTrustLevel, Enum.PlayerDeviceTrustDecision
        headless.users = {
            [11] = { DeviceTrustLevel = Level.None, DeviceTrustMeasures = { IsAppSecure = false } },
            [12] = { DeviceTrustLevel = Level.Full },
            [13] = { DeviceTrustLevel = Level.None },
        }
        headless.filter = { "badword" }
        local calls = {}
        service.EvaluatePlayerDeviceTrust = function(player, measures)
            assert(player.DeviceTrustLevel ~= Level.Pending)
            table.insert(calls, `{player.UserId}:{player.DeviceTrustLevel.Name}:{measures.IsAppSecure}:{measures.IsPlatformBootSecure}`)
            if player.DeviceTrustLevel == Level.None then
                task.wait(0.5)
                return { Action = Decision.Reject, Message = if player.UserId == 11 then "Use another device" else "badword" }
            end
            return { Action = Decision.Accept }
        end
        local ok, err = pcall(function() return service.EvaluatePlayerDeviceTrust end)
        assert(not ok and string.find(err, "get is not available", 1, true), err)
        -- The level arrives after PlayerAdded, and the callback runs once.
        local player = headless.join(11)
        local changed = 0
        player:GetPropertyChangedSignal("DeviceTrustLevel"):Connect(function() changed += 1 end)
        assert(player.DeviceTrustLevel == Level.Pending and #calls == 0)
        task.wait(0.1)
        assert(player.DeviceTrustLevel == Level.None and changed == 1 and player.Parent == players)
        task.wait(1)
        assert(player.Parent == nil and headless.kicks[1].message == "Use another device")
        local trusted = headless.join(12)
        -- A message the filter changes gives way to the default one.
        headless.join(13)
        -- One with no level is never evaluated.
        local pending = headless.join(14)
        task.wait(2)
        assert(trusted.Parent == players and pending.Parent == players and pending.DeviceTrustLevel == Level.Pending)
        assert(#headless.kicks == 2 and headless.kicks[2].userId == 13 and headless.kicks[2].message == nil)
        assert(table.concat(calls, " ") == "11:None:false:true 12:Full:true:true 13:None:true:true", table.concat(calls, " "))
        ok, err = headless.client(trusted, "return pcall(function() game:GetService('IntegrityService').EvaluatePlayerDeviceTrust = print end)")
        assert(not ok and string.find(err, "can only be set on the server", 1, true), err)
    "#,
        ],
        0,
    );
}

#[test]
fn enum_items_list_in_value_order() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        for _, enum in Enum:GetEnums() do
            local last = -math.huge
            for _, item in enum:GetEnumItems() do
                assert(item.Value >= last, tostring(item))
                last = item.Value
            end
        end
        local enums = Enum:GetEnums()
        assert(tostring(enums[1]) == "AccessModifierType" and tostring(enums[2]) == "AccessoryType" and #enums > 600)
        local keys = Enum.KeyCode:GetEnumItems()
        assert(keys[1].Name == "None" and keys[2].Name == "Backspace" and keys[5].Name == "Return")
        -- Each call returns a new array.
        table.clear(keys)
        assert(#Enum.KeyCode:GetEnumItems() > 100 and Enum.Material.Plastic.Name == "Plastic")
    "#,
        ],
        0,
    );
}

#[test]
fn reflection_answers_with_studio_data() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local R, S = game:GetService("ReflectionService"), Enum.SecurityCapability
        -- Class, method, property and event counts Studio gave for each Security.
        for _, case in {
            { SecurityCapabilities.new(table.unpack(S:GetEnumItems())), 969, 3648, 4033, 1159 },
            { SecurityCapabilities.fromCurrent(), 666, 2477, 2836, 814 },
            { SecurityCapabilities.new(S.Basic), 252, 1153, 732, 298 },
            { SecurityCapabilities.new(), 160, 914, 312, 258 },
        } do
            local own = { Security = case[1], ExcludeInherited = true }
            local classes, methods, properties, events = R:GetClasses({ Security = case[1] }), 0, 0, 0
            for _, c in classes do
                methods += #R:GetMethodsOfClass(c.Name, own)
                properties += #R:GetPropertiesOfClass(c.Name, own)
                events += #R:GetEventsOfClass(c.Name, own)
            end
            assert(#classes == case[2] and methods == case[3] and properties == case[4] and events == case[5], `{#classes} {methods} {properties} {events}`)
        end
        assert(#R:GetClasses() == 666 and #R:GetClasses({ IsA = "BasePart" }) == 19 and #R:GetClasses({ IsA = "Nope" }) == 0)
        local part = R:GetClass("Part")
        assert(part.Superclass == "FormFactorPart" and part.Serialized == true and part.Permits.New == SecurityCapabilities.new(S.Basic))
        assert(table.concat(part.Subclasses, " ") == "FlagStand Platform Seat SkateboardPlatform SpawnLocation" and part.Display.Category == "General")
        assert(R:GetClass("Part", { ExcludeDisplay = true }).Display == nil and R:GetClass("Players").Permits.GetService)
        assert(R:GetClass("part") == nil and R:GetClass("Part", { IsA = "GuiObject" }) == nil and R:GetMethodsOfClass("Nope") == nil)
        assert(R:GetClass("Players", { Security = SecurityCapabilities.new() }) == nil)
        local function find(list, name)
            for i, x in list do
                if x.Name == name then
                    return x, i
                end
            end
        end
        local size = find(R:GetPropertiesOfClass("Fire"), "size")
        assert(size.Display.DeprecationMessage == "Use `Size` instead." and size.Serialized == false and size.Owner == "Fire")
        assert(size.Type.EngineType == "float" and size.Type.ScriptType == "number" and size.Permits.Read == SecurityCapabilities.new(S.Basic))
        assert(find(R:GetPropertiesOfClass("Decal"), "TextureContent").ContentType == Enum.AssetType.Image)
        local methods = R:GetMethodsOfClass("Part")
        local raycast = find(R:GetMethodsOfClass("Workspace"), "Raycast")
        assert(raycast.Owner == "WorldRoot" and typeof(raycast.Parameters[3].DefaultValue) == "RaycastParams" and raycast.ReturnType.ScriptType == "RaycastResult?")
        -- Yielding methods follow the rest, and a script without Plugin sees no permit for Chat.
        local _, union = find(methods, "UnionAsync")
        local _, isA = find(methods, "isA")
        assert(union > isA and methods[1].Owner == "BasePart")
        assert(find(R:GetMethodsOfClass("Players"), "Chat").Permits.Call == nil)
        local style = find(R:GetMethodsOfClass("Players"), "SetChatStyle").Parameters[1]
        assert(style.DefaultValue == Enum.ChatStyle.Classic and style.Type.EnumType == "ChatStyle")
        local job = find(R:GetMethodsOfClass("GenerationService"), "GetModelGenerationStatus")
        assert(job.ReleaseState == "Ephemeral" and string.find(job.Context, "model generation job", 1, true))
        assert(not find(R:GetMethodsOfClass("GenerationService", { ExcludeEphemeral = true }), "GetModelGenerationStatus"))
        local removing = find(R:GetEventsOfClass("Players", { ExcludeInherited = true }), "PlayerRemoving")
        assert(removing.Parameters[2].Type.EnumType == "PlayerExitReason" and removing.Permits.Listen)
        local function fails(want, name, ...)
            local ok, err = pcall(R[name], R, ...)
            assert(not ok and string.find(err, want, 1, true), err)
        end
        fails("ReflectionClassFilter's IsA field is expected to be type string", "GetClasses", { IsA = 1 })
        fails("ReflectionMemberFilter's ExcludeInherited field is expected to be type bool", "GetMethodsOfClass", "Part", { ExcludeInherited = 1 })
        fails("Unable to cast string to Dictionary", "GetClasses", "x")
        fails("Argument 2 missing or nil", "GetClass")
        -- Two capability items are other names for the same one.
        assert(SecurityCapabilities.new(S.Avatar) == SecurityCapabilities.new(S.AvatarAppearance))
        assert(not SecurityCapabilities.fromCurrent():Contains(S.Plugin) and tostring(SecurityCapabilities.new(S.Basic, S.UI)) == "Basic | UI")
    "#,
        ],
        0,
    );
}

#[test]
fn animation_nodes_keep_ordered_input_pins() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local Type = Enum.AnimationNodeType
        local node = Instance.new("AnimationNodeDefinition")
        local fired = 0
        node.InputPinsChanged:Connect(function() fired += 1 end)
        local function pins(of)
            return table.concat((of or node):GetOrderedInputPinNames(), "|")
        end
        for kind, want in { AddNode = "Base|Additive", OverNode = "Base|Over", SubtractNode = "A|B", GraphOutput = "Pose", OneShotNode = "Base|OneShot", ClipNode = "" } do
            node.NodeType = Type[kind]
            assert(pins() == want, kind .. pins())
        end
        node.NodeType = Type.SelectNode
        task.wait()
        fired = 0
        node.NodeType = Type.SelectNode
        node:AddInputPin("a")
        node:AddInputPin("a")
        node:AddInputPin("b")
        node:RemoveInputPin("a")
        assert(pins() == "a|b")
        node:RemoveInputPin("missing")
        node:SetOrderedInputPinNames({ "x", "y" })
        node:SetOrderedInputPinNames({ "q", true, "r" })
        assert(pins() == "x|y")
        task.wait()
        assert(fired == 6, fired)
        assert(not pcall(node.SetOrderedInputPinNames, node, "x") and not pcall(node.AddInputPin, node))
        -- The pins go with clones, clients' copies and saved models, in Studio's form.
        assert(pins(node:Clone()) == "x|y")
        node.Name, node.Parent = "Blend", game.ReplicatedStorage
        local player = headless.join(11)
        assert(headless.client(player, "return table.concat(game.ReplicatedStorage.Blend:GetOrderedInputPinNames(), '|')") == "x|y")
        node.NodeType = Type.AddNode
        assert(pins() == "Base|Additive")
    "#,
        ],
        0,
    );
}

#[test]
fn rig_descriptions_find_joints_by_name() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local rig = Instance.new("HumanoidRigDescription")
        local names = rig:GetJointNames()
        assert(#names == 22 and names[1] == "Root" and names[22] == "RightToeBase" and #rig:GetR15JointNames() == 15)
        assert(table.concat(rig:GetR6JointNames(), " ") == "Root Neck LeftShoulder RightShoulder LeftHip RightHip")
        assert(rig:GetJointFromName("LeftKnee") == nil)
        for _, name in names do
            local bone = Instance.new("Bone")
            bone.Name = name
            rig[name] = bone
        end
        for name, want in {
            leftshoulder = "LeftShoulder", LeftLowerLeg = "LeftKnee", UpperTorso = "Waist", LowerTorso = "Root", Head = "Neck",
            LeftHand = "LeftWrist", RightFoot = "RightAnkle", RightLowerArm = "RightElbow", Chest = "Chest",
        } do
            assert(rig:GetJointFromName(name).Name == want, name)
        end
        assert(rig:GetJointFromName("Torso") == nil and rig:GetJointFromName("") == nil and not pcall(rig.GetJointFromName, rig))
        local hand = Instance.new("DigitsRigDescription")
        assert(hand:GetFingerControl(1) == Vector3.zero)
        hand:SetFingerControl(2, Vector3.new(3, -4, 0.25))
        hand:SetFingerControl(9, Vector3.one)
        assert(hand:GetFingerControl(2) == Vector3.new(1, -1, 0.25) and hand:GetFingerControl(9) == Vector3.zero and hand:GetFingerControl(3) == Vector3.zero)
        hand:SetFingerTip(2, Vector3.one)
        assert(hand:GetFingerTip(2) == Vector3.zero and hand:GetFingerControl(2) == Vector3.new(1, -1, 0.25))
        assert(not pcall(hand.SetFingerControl, hand, 2, 5) and not pcall(hand.GetFingerControl, hand))
    "#,
        ],
        0,
    );
}

#[test]
fn wireframes_and_2d_particles_keep_what_is_drawn() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local V = Vector3.new
        local wire = Instance.new("WireframeHandleAdornment")
        wire.Color3 = Color3.new(1, 0, 0)
        wire:AddLine(V(0, 0, 0), V(1, 0, 0))
        wire.Color3, wire.Thickness = Color3.new(0, 1, 0), 3
        wire:AddLines({ V(0, 0, 0), V(0, 1, 0), V(5, 5, 5) })
        wire:AddPath({ V(0, 0, 0), V(1, 0, 0), V(1, 1, 0) }, true)
        wire:AddPath({ V(0, 0, 0), V(1, 0, 0), V(1, 1, 0) }, false)
        wire:AddText(V(0, 2, 0), "hello")
        local drawn = headless.wireframe(wire)
        assert(#drawn.Lines == 7 and #drawn.Texts == 1 and drawn.Texts[1].Size == 12 and drawn.Texts[1].Text == "hello")
        assert(drawn.Lines[1].Color3 == Color3.new(1, 0, 0) and drawn.Lines[1].Thickness == 1 and drawn.Lines[2].Thickness == 3)
        assert(drawn.Lines[5].From == V(1, 1, 0) and drawn.Lines[5].To == V(0, 0, 0))
        local function fails(want, name, ...)
            local ok, err = pcall(wire[name], wire, ...)
            assert(not ok and string.find(err, want, 1, true), err)
        end
        fails("Unable to cast double to Vector3", "AddLine", 1, V(0, 0, 0))
        fails("Variant cast failed", "AddLines", { 1, 2 })
        fails("Argument 2 missing or nil", "AddPath", { V(0, 0, 0) })
        fails("Unable to cast string to int", "AddText", V(0, 0, 0), "a", "x")
        wire:Clear()
        assert(#headless.wireframe(wire).Lines == 0 and #headless.wireframe(wire).Texts == 0)

        local player = headless.join(11)
        local gui = Instance.new("ScreenGui")
        local screen = headless.create("PlayerGui")
        screen.Parent, gui.Parent = player, screen
        local frame = Instance.new("Frame")
        frame.Parent = gui
        local emitter = Instance.new("ParticleEmitter2D")
        emitter.Lifetime = NumberRange.new(1)
        emitter:Emit(5)
        assert(headless.particles(emitter) == 0)
        emitter.Rate = 10
        emitter.Parent = frame
        task.wait(0.55)
        assert(headless.particles(emitter) == 5, headless.particles(emitter))
        emitter.Enabled = false
        emitter:Emit()
        assert(headless.particles(emitter) == 21)
        emitter:Clear()
        assert(headless.particles(emitter) == 0)
        emitter:Emit(3)
        task.wait(1.1)
        assert(headless.particles(emitter) == 0 and not pcall(emitter.Emit, emitter, "x"))

        local portal = Instance.new("AdPortal")
        local ok, err = pcall(function() portal.Parent = workspace end)
        assert(not ok and string.find(err, "AdPortal must be parented to a Part.", 1, true), err)
        portal.Parent = Instance.new("Part")
        assert(portal.Status == Enum.AdUnitStatus.Inactive and Instance.new("AdGui").Status == Enum.AdUnitStatus.Inactive)
        assert(not pcall(function() portal.Status = Enum.AdUnitStatus.Active end))
    "#,
        ],
        0,
    );
}

#[test]
fn session_encryption_needs_a_live_server() {
    run(
        &[
            "--empty",
            "--no-studio",
            "-e",
            r#"
        local server = game:GetService("NetworkServer")
        local a, b = headless.join(11), headless.join(12)
        local text = server:EncryptStringForPlayerId("asset key", 11)
        assert(#text > 0 and text ~= "asset key" and text == server:EncryptStringForPlayerId("asset key", 11))
        assert(text ~= server:EncryptStringForPlayerId("asset key", 12) and server:EncryptStringForPlayerId("asset key", 13) == "")
        headless.leave(b)
        assert(server:EncryptStringForPlayerId("asset key", 12) == "")
        assert(not pcall(server.EncryptStringForPlayerId, server, "asset key") and not pcall(server.EncryptStringForPlayerId, server, {}, 1))
        -- Studio's servers have no session keys.
        headless.studio = true
        assert(server:EncryptStringForPlayerId("asset key", 11) == "")
        -- A client is connected before its scripts run.
        assert(headless.client(a, [[
            local n, client = 0, game:GetService("NetworkClient")
            client.ConnectionAccepted:Connect(function() n += 1 end)
            client.ConnectionFailed:Connect(function() n += 1 end)
            task.wait(1)
            return n
        ]]) == 0)
    "#,
        ],
        0,
    );
}

#[test]
fn custom_events_and_flag_stands_work_in_old_places() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local source, other, receiver = Instance.new("CustomEvent"), Instance.new("CustomEvent"), Instance.new("CustomEventReceiver")
        source.Name, other.Name = "E1", "E2"
        local log = {}
        for _, name in { "EventConnected", "EventDisconnected", "SourceValueChanged" } do
            receiver[name]:Connect(function(v) table.insert(log, `{name}({v})`) end)
        end
        for _, name in { "ReceiverConnected", "ReceiverDisconnected" } do
            source[name]:Connect(function(r) assert(r == receiver) table.insert(log, name) end)
        end
        local function expect(want)
            task.wait()
            local got = table.concat(log, " ")
            table.clear(log)
            assert(got == want, got)
        end
        assert(receiver:GetCurrentValue() == 0)
        -- Values run from 0 to 1.
        source:SetValue(4)
        receiver.Source = source
        expect("SourceValueChanged(1) EventConnected(E1) ReceiverConnected")
        source:SetValue(7)
        source:SetValue(-2.5)
        expect("SourceValueChanged(0)")
        source:SetValue(0.5)
        expect("SourceValueChanged(0.5)")
        assert(receiver:GetCurrentValue() == 0.5 and source:GetAttachedReceivers()[1] == receiver and #other:GetAttachedReceivers() == 0)
        source:SetValue(0)
        expect("SourceValueChanged(0)")
        receiver.Source = other
        expect("EventDisconnected(E1) ReceiverDisconnected EventConnected(E2)")
        receiver.Source = Instance.new("Folder")
        assert(receiver.Source == nil and receiver:GetCurrentValue() == 0)
        assert(not pcall(source.SetValue, source, "x") and not pcall(source.SetValue, source))

        local player = headless.join(11)
        player:LoadCharacter()
        local root = player.Character.HumanoidRootPart
        local stand = Instance.new("FlagStand")
        stand.Anchored, stand.TeamColor, stand.CFrame = true, BrickColor.new("Bright blue"), CFrame.new(60, 0, 0)
        stand.Parent = workspace
        local captured = 0
        stand.FlagCaptured:Connect(function(p) assert(p == player) captured += 1 end)
        local function visit()
            player.Character:PivotTo(CFrame.new(200, 20, 0))
            task.wait(0.2)
            captured = 0
            player.Character:PivotTo(CFrame.new(60, 2, 0))
            task.wait(0.2)
            return captured
        end
        root.Anchored = true
        player.Neutral, player.TeamColor = false, BrickColor.new("Bright blue")
        assert(visit() == 0)
        local flag = Instance.new("Flag")
        flag.TeamColor = BrickColor.new("Bright red")
        flag.Parent = player.Character
        assert(visit() > 0 and flag.Parent == player.Character)
        flag.TeamColor = BrickColor.new("Bright blue")
        assert(visit() == 0)
        flag.TeamColor, player.TeamColor = BrickColor.new("Bright red"), BrickColor.new("Bright green")
        assert(visit() == 0)
    "#,
        ],
        0,
    );
}

#[test]
fn haptic_effects_play_on_devices_that_vibrate() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local player = headless.join(11)
        local source = [[
            local K, M = FloatCurveKey.new, Enum.KeyInterpolationMode
            local effect = Instance.new("HapticEffect")
            local ended = 0
            effect.Ended:Connect(function() ended += 1 end)
            effect.Parent = workspace
            local ok, err = pcall(effect.GetWaveformKeys, effect)
            assert(not ok and string.find(err, "HapticEffect.Type is not Custom", 1, true), err)
            ok, err = pcall(effect.SetWaveformKeys, effect, {})
            assert(not ok and string.find(err, "Cannot modify non-custom haptic effect!", 1, true), err)
            effect.Type = Enum.HapticEffectType.Custom
            assert(#effect:GetWaveformKeys() == 0 and not pcall(effect.SetWaveformKeys, effect, { 1 }))
            effect:SetWaveformKeys({ K(500, 1, M.Linear), K(0, 0.5, M.Cubic), K(0, 0.9, M.Linear) })
            local keys = effect:Clone():GetWaveformKeys()
            assert(#keys == 2 and keys[1].Time == 0 and keys[1].Value == 0.5 and keys[1].Interpolation == M.Cubic and keys[2].Time == 500)
            effect:Play()
            task.wait(0.4)
            local early = ended
            task.wait(0.2)
            local custom = ended
            -- Stopping or looping an effect keeps Ended from firing.
            effect:Play()
            task.wait(0.1)
            effect:Stop()
            effect.Looped = true
            effect:Play()
            task.wait(1.7)
            local looped = ended
            effect:Stop()
            effect.Looped, effect.Type = false, Enum.HapticEffectType.UIClick
            effect:Play()
            task.wait(0.2)
            effect.Type = Enum.HapticEffectType.Custom
            return `{early} {custom} {looped} {ended} {#effect:GetWaveformKeys()}`
        ]]
        -- No device: nothing plays, as in Studio.
        assert(headless.client(player, source) == "0 0 0 0 0" and #headless.hapticEffects == 0)
        headless.haptics = { [11] = { Touch = { "Large" } } }
        headless.hapticLengths = { UIClick = 0.1 }
        local got = headless.client(player, source)
        assert(got == "0 1 1 2 0", got)
        assert(#headless.hapticEffects == 4 and headless.hapticEffects[1].player == player and headless.hapticEffects[4].type == Enum.HapticEffectType.UIClick)
    "#,
        ],
        0,
    );
}

// Expected values are Studio's answers to the same code, probed on 2026-12-22.
#[test]
fn destroyed_instances_stay_readable_with_their_parent_locked() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local model, part = Instance.new("Model"), Instance.new("Part")
        model.Name, part.Name, part.Parent, model.Parent = "Q", "Kid", model, workspace
        model:SetAttribute("x", 5)
        model:AddTag("T")
        model:Destroy()
        model:Destroy()
        assert(model.Name == "Q" and model.Parent == nil and part.Parent == nil and part.Name == "Kid")
        assert(model:GetAttribute("x") == 5 and model:HasTag("T") and #model:GetChildren() == 0)
        assert(model:GetFullName() == "Q" and not model:IsDescendantOf(game) and tostring(part) == "Kid")
        part.Transparency, part.Size, part.Position = 1, Vector3.one, Vector3.new(1, 2, 3)
        assert(part.Transparency == 1 and part.Size == Vector3.one and part.CFrame.Position == Vector3.new(1, 2, 3))
        local copy = model:Clone()
        copy.Parent = workspace
        assert(copy.Name == "Q" and copy.Parent == workspace)
        local ok, err = pcall(function() model.Parent = workspace end)
        assert(not ok and err == "The Parent property of Q is locked, current parent: NULL, new parent Workspace", err)
        model.Parent = nil
        local folder = Instance.new("Folder")
        folder.Parent = model
        assert(folder.Parent == model)
        -- Destroyed parts are out of the world.
        assert(#workspace:GetPartBoundsInBox(CFrame.new(1, 2, 3), Vector3.one) == 0)
    "#,
        ],
        0,
    );
}

#[test]
fn caught_errors_are_roblox_strings() {
    run(
        &[
            "--empty",
            "--players",
            "1",
            "-e",
            r#"
        local part = Instance.new("Part")
        local function fails(want, fn, ...)
            local ok, err = pcall(fn, ...)
            assert(not ok and type(err) == "string" and err == want, tostring(err))
        end
        fails('Nope is not a valid member of Part "Part"', function() return part.Nope end)
        fails('Nope is not a valid member of Workspace "Workspace"', function() workspace.Nope = 1 end)
        fails("Argument 1 missing or nil", part.FindFirstChild, part)
        fails("Expected ':' not '.' calling member function GetChildren", function() part.GetChildren() end)
        fails("Unable to cast value to Object", part.IsAncestorOf, part, 5)
        fails("Unable to cast double to Vector3", workspace.Raycast, workspace, 1, 2)
        fails("Argument 2 missing or nil", workspace.Raycast, workspace, Vector3.one)
        fails("'Nope' is not a valid Service name", game.GetService, game, "Nope")
        fails("Nope is not a valid property name.", part.GetPropertyChangedSignal, part, "Nope")
        fails('Attribute name contains illegal character \' \' ("a b")', part.SetAttribute, part, "a b", 1)
        fails("Dictionary is not a supported attribute type", part.SetAttribute, part, "a", { b = 1 })
        fails('Nope is not a valid member of "Enum.Material"', function() return Enum.Material.Nope end)
        -- The other ways to catch an error agree, and a script's own values pass through.
        local seen
        xpcall(function() return part.Nope end, function(err) seen = err end)
        assert(seen == 'Nope is not a valid member of Part "Part"', seen)
        local co = coroutine.create(function() return part.Nope end)
        local ok, err = coroutine.resume(co)
        assert(not ok and err == seen)
        local own = {}
        ok, err = pcall(error, own)
        assert(not ok and err == own)
        ok, err = pcall(function() error("mine") end)
        assert(err == "<eval>:36: mine" or err:find(":%d+: mine$"), err)
        assert(table.pack(pcall(function() return nil, nil end)).n == 3)
        ok = pcall(function() task.wait() end)
        assert(ok, "pcall yields")
        assert(headless.client(game.Players.Player1, [[
            local ok, err = pcall(function() return workspace.Nope end)
            return err
        ]]) == 'Nope is not a valid member of Workspace "Workspace"')
        assert(part:IsDescendantOf(nil) and not part:IsAncestorOf(nil))
    "#,
        ],
        0,
    );
}

#[test]
fn property_writes_convert_clamp_and_refuse_as_in_studio() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local function set(class, key, value)
            local o = Instance.new(class)
            local ok, err = pcall(function() o[key] = value end)
            return if ok then o[key] else err
        end
        local function same(want, ...)
            local got = set(...)
            assert(got == want, tostring(got))
        end
        for value, want in { [1] = true, [0] = true, x = true, ["false"] = true } do
            same(want, "Part", "Anchored", value)
        end
        same(0, "Part", "Transparency", "a")
        same(0.5, "Part", "Transparency", "0.5")
        same("5", "Part", "Name", 5)
        same("5", "Sound", "SoundId", 5)
        same(Enum.Material.Wood, "Part", "Material", "Wood")
        same(Enum.Material.Wood, "Part", "Material", 512)
        same(7, "Frame", "LayoutOrder", "7.9")
        same(-1, "Frame", "LayoutOrder", -1.6)
        same(2147483647, "Frame", "LayoutOrder", 1e10)
        same(3, "IntValue", "Value", 2.5)
        same(-3, "IntValue", "Value", -2.5)
        same(16, "NumberValue", "Value", "0x10")
        assert(#set("Part", "Name", string.rep("a", 200)) == 100)
        same("Unable to assign property Size. Vector3 expected, got number", "Part", "Size", 5)
        same("Unable to assign property Name. string expected, got nil", "Part", "Name", nil)
        same("Unable to assign property CFrame. CoordinateFrame expected, got Vector3", "Part", "CFrame", Vector3.one)
        same('Unable to assign property Material. Invalid value "Nope" for enum Material', "Part", "Material", "Nope")
        same("Unable to assign property Material. Invalid value 5 for enum Material", "Part", "Material", 5)
        same(
            "Unable to assign property Material. EnumItem of type Material expected, got an EnumItem of type PartType",
            "Part", "Material", Enum.PartType.Ball
        )
        same("Unable to assign property Mass. Property is read only", "Part", "Mass", 5)
        same("Unable to assign property ClassName. Property is read only", "Part", "ClassName", "x")
        same('Touched is not a valid member of Part "Part"', "Part", "Touched", 5)
        same("Unable to assign property PrimaryPart. BasePart expected, got number", "Model", "PrimaryPart", 5)
        same("Expected BasePart got Folder for Model.PrimaryPart.", "Model", "PrimaryPart", Instance.new("Folder"))
        -- Ranges.
        for _, r in {
            { "Sound", "Volume", 0, 10 }, { "Sound", "PlaybackSpeed", 0, 20 }, { "Humanoid", "JumpPower", 0, 1000 },
            { "PointLight", "Range", 0, 120 }, { "TextLabel", "TextSize", 1, 100 }, { "Camera", "FieldOfView", 1, 120 },
            { "Fire", "Size", 2, 30 }, { "Beam", "Segments", 1, 1000 }, { "Atmosphere", "Haze", 0, 10 },
        } do
            same(r[3], r[1], r[2], -1e6)
            same(r[4], r[1], r[2], 1e6)
        end
        same(5, "Part", "Transparency", 5)
        local size = set("Part", "Size", Vector3.new(1, 0, 5000))
        assert(size.Y > 0 and size.Y < 0.0011 and size.Z == 2048, tostring(size))
        assert(set("Part", "Size", Vector3.new(0 / 0, 1, 1)).X == 4)
    "#,
        ],
        0,
    );
}

#[test]
fn instance_new_makes_only_the_classes_scripts_can_create() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local function fails(want, ...)
            local ok, err = pcall(Instance.new, ...)
            assert(not ok and string.find(err, want, 1, true), tostring(err))
        end
        for _, class in { "BasePart", "Players", "Workspace", "Nope", "AnimationTrack", "EditableImage", "PlayerGui" } do
            fails(`Unable to create an Instance of type "{class}"`, class)
        end
        fails("The current thread cannot create 'Player' (lacking capability WritePlayer)", "Player")
        fails("invalid argument #1 to 'new' (string expected, got nil)", nil)
        fails("invalid argument #2 to 'new' (Instance expected, got string)", "Part", "x")
        assert(Instance.new("Team").ClassName == "Team" and Instance.new("SpawnLocation"):IsA("BasePart"))
        assert(Instance.new("Part", nil).Parent == nil)
        -- Tests can still make what Roblox makes for a game.
        local gui = headless.create("PlayerGui", workspace)
        assert(gui.ClassName == "PlayerGui" and gui.Parent == workspace)
    "#,
        ],
        0,
    );
}

#[test]
fn parents_cannot_form_a_circle() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local a, b, c = Instance.new("Folder"), Instance.new("Folder"), Instance.new("Folder")
        a.Name, b.Name, c.Name = "Q", "Bee", "C c"
        b.Parent, c.Parent = a, b
        local ok, err = pcall(function() a.Parent = c end)
        assert(not ok and err == "Attempt to set parent of Q to Q.Bee.C c would result in circular reference", err)
        ok, err = pcall(function() a.Parent = a end)
        assert(not ok and err == "Attempt to set Q as its own parent", err)
        ok, err = pcall(function() a.Parent = 5 end)
        assert(not ok and err:find("invalid argument #3 (Instance expected, got number)", 1, true), err)
        assert(a.Parent == nil and b.Parent == a and c.Parent == b)
        c.Parent = a
        b.Parent = c
        assert(b:GetFullName() == "Q.C c.Bee")
    "#,
        ],
        0,
    );
}

#[test]
fn deprecated_spellings_reach_the_current_members() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local part = Instance.new("Part")
        assert(part.className == "Part" and part.name == "Part" and part.parent == nil)
        assert(part.size == part.Size and part.brickColor == part.BrickColor)
        part.archivable = false
        assert(part.Archivable == false)
        part.Archivable = true
        assert(not pcall(function() part.name = "x" end))
        assert(part:clone().Name == "Part" and part:isA("BasePart") and part:findFirstChild("x") == nil)
        assert(math.abs(part:getMass() - part.Mass) < 1e-3 and #part:children() == 0)
        assert(game:service("Players") == game.Players and game.workspace == workspace)
        local child = Instance.new("Folder", part)
        part.Parent = workspace
        part:remove()
        assert(part.Parent == nil and child.Parent == nil)
        local v, cf = Vector3.new(3, 4, 0), CFrame.new(1, 2, 3)
        assert(v.x == 3 and v.magnitude == 5 and v.unit == v.Unit and Vector2.new(1, 2).y == 2)
        assert(cf.p == Vector3.new(1, 2, 3) and cf.lookVector == cf.LookVector and cf.z == 3)
        assert(Color3.new(1, 0.5, 0).r == 1)
    "#,
        ],
        0,
    );
}

#[test]
fn signals_connections_and_random_report_their_types() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local part = Instance.new("Part")
        local c = part.Touched:Connect(print)
        assert(typeof(part.Touched) == "RBXScriptSignal" and type(part.Touched) == "userdata")
        assert(typeof(c) == "RBXScriptConnection" and type(c) == "userdata" and c.Connected)
        assert(tostring(part.Touched) == "Signal Touched" and tostring(c) == "Connection")
        local bindable, got = Instance.new("BindableEvent"), nil
        assert(typeof(bindable.Event) == "RBXScriptSignal")
        local old = bindable.Event:connect(function(v) got = v end)
        bindable:Fire(4)
        old:disconnect()
        bindable:Fire(5)
        assert(got == 4 and not old.Connected)
        local ok, err = pcall(function() return part.Touched.Nope end)
        assert(not ok and err == "Nope is not a valid member of RBXScriptSignal", err)
        ok, err = pcall(function() return c.Nope end)
        assert(not ok and err == "Nope is not a valid member of RBXScriptConnection", err)
        assert(typeof(Random.new(1)) == "Random" and tostring(Random.new(1)) == "Random")
        assert(Random.new(1):NextInteger(2, 1) == 2 and not pcall(function() Random.new(1):NextNumber(1) end))
        assert(type(Vector3.one) == "vector" and type(CFrame.identity) == "userdata" and type({}) == "table")
        assert(typeof({}) == "table" and typeof(nil) == "nil" and not pcall(typeof))
    "#,
        ],
        0,
    );
}

#[test]
fn datatypes_print_build_and_guard_as_in_studio() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local function prints(v, want)
            assert(tostring(v) == want, tostring(v))
        end
        prints(UDim2.new(1, 2, 3, 4), "{1, 2}, {3, 4}")
        prints(NumberRange.new(1, 2), "1 2 ")
        prints(NumberSequence.new(1, 2), "0 1 0 1 2 0 ")
        prints(ColorSequence.new(Color3.new()), "0 0 0 0 0 1 0 0 0 0 ")
        prints(Ray.new(Vector3.one, Vector3.one), "{1, 1, 1}, {1, 1, 1}")
        prints(Region3.new(Vector3.zero, Vector3.one), "0.5, 0.5, 0.5, 1, 0, 0, 0, 1, 0, 0, 0, 1; 1, 1, 1")
        prints(Rect.new(5, 5, 1, 1), "1, 1, 5, 5")
        prints(Font.new("x"), "Font { Family = x, Weight = Regular, Style = Normal }")
        prints(Color3.fromRGB(1, 2, 3), "0.00392157, 0.00784314, 0.0117647")
        prints(Vector3.new(1 / 3, 0 / 0, 1 / 0), "0.3333333432674408, nan, inf")
        prints(CFrame.new(1 / 3, 0, 0), "0.333333343, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1")
        prints(PhysicalProperties.new(5000, 5, 5, 5, 5), "100, 2, 1, 5, 5, 1")
        prints(Enum.Material, "Material")
        prints(Enum.Material.Wood, "Enum.Material.Wood")
        prints(Content.fromUri("rbxassetid://1"), "Content{SourceType=Uri, Uri=rbxassetid://1}")
        prints(
            TweenInfo.new(),
            "Time:1 DelayTime:0 RepeatCount:0 Reverses:False EasingDirection:Out EasingStyle:Quad"
        )
        prints(
            OverlapParams.new(),
            "OverlapParams{MaxParts=0, Tolerance=0, BruteForceAllSlow=false, RespectCanCollide=false, CollisionGroup=Default, FilterDescendantsInstances={}}"
        )
        assert(Vector3.new("a", "2") == Vector3.new(0, 2, 0) and UDim2.new("a") == UDim2.new() and UDim.new(1, 1.7).Offset == 1)
        assert(BrickColor.new().Name == "Really black" and 2 / Vector3.one == Vector3.new(2, 2, 2))
        assert(Vector3int16.new(1.7, -1.7, 40000) == Vector3int16.new(1, -1, -25536))
        local function fails(want, fn)
            local ok, err = pcall(fn)
            assert(not ok and string.find(err, want, 1, true), tostring(err))
        end
        fails("Q is not a valid member of Vector3", function() return Vector3.one.Q end)
        fails("'q' is not a valid member of UDim", function() return UDim.new().q end)
        fails("X cannot be assigned to", function() Vector3.one.X = 1 end)
        fails("X member of CFrame is read-only and cannot be assigned to", function() CFrame.identity.X = 1 end)
        fails("invalid argument #1 to 'new' (Vector3 expected, got number)", function() CFrame.new(1) end)
        fails("Invalid number of arguments: 4", function() CFrame.new(1, 2, 3, 4) end)
        fails("invalid argument #2 (Vector3 expected, got number)", function() return CFrame.identity * 5 end)
        fails("attempt to perform arithmetic (add) on Color3", function() return Color3.new() + Color3.new() end)
        fails("NumberRange: invalid range", function() NumberRange.new(2, 1) end)
        fails("NumberSequence must end at time=1.0", function()
            NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 1) })
        end)
        fails("TweenInfo.new second argument expects Enum.EasingStyle input", function() TweenInfo.new(1, "Quad") end)
        local tweens, part = game:GetService("TweenService"), Instance.new("Part")
        fails("TweenService:Create no property named 'Nope' for object 'Part'", function()
            tweens:Create(part, TweenInfo.new(), { Nope = 1 })
        end)
        fails("(property is a 'Vector3', but given type is 'double')", function()
            tweens:Create(part, TweenInfo.new(), { Size = 1 })
        end)
    "#,
        ],
        0,
    );
}

#[test]
fn json_follows_roblox_for_values_json_cannot_hold() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        local http = game:GetService("HttpService")
        local function encodes(value, want)
            local text = http:JSONEncode(value)
            assert(text == want, text)
        end
        encodes({}, "[]")
        encodes({ 1, nil, 3 }, "[1,null,3]")
        encodes({ [1] = 1, a = 2 }, "[1]")
        encodes({ [5] = 1, [1] = 2 }, "[2]")
        encodes({ [2] = 1 }, '{"2":1}')
        encodes({ a = Vector3.one, b = print }, '{"a":null,"b":null}')
        encodes({ a = 0 / 0 }, '{"a":{"m":null,"t":"numeric","v":"nan"}}')
        encodes(1 / 0, '{"m":null,"t":"numeric","v":"inf"}')
        encodes({ buffer.fromstring("hello") }, '[{"m":null,"t":"buffer","base64":"aGVsbG8="}]')
        encodes(1 / 3, "0.3333333333333333")
        encodes(1e20, "100000000000000000000")
        encodes("é\n/\35", '"é\\n/' .. string.char(35) .. '"')
        encodes(nil, "null")
        local back = http:JSONDecode(http:JSONEncode({ a = -1 / 0, b = buffer.fromstring("hi"), c = 0 / 0 }))
        assert(back.a == -math.huge and buffer.tostring(back.b) == "hi" and back.c ~= back.c)
        assert(http:JSONDecode("null") == nil and #http:JSONDecode("[1,null,3]") == 3)
        local function fails(want, fn)
            local ok, err = pcall(fn)
            assert(not ok and err == want, tostring(err))
        end
        local loop = {}
        loop.loop = loop
        fails("tables cannot be cyclic", function() http:JSONEncode(loop) end)
        fails("Invalid table key type used", function() http:JSONEncode({ [true] = 1 }) end)
        fails("Can't parse JSON", function() http:JSONDecode("[1,2,]") end)
        fails("Can't parse JSON", function() http:JSONDecode("") end)
        fails("Argument 1 missing or nil", function() http:JSONEncode() end)
        local twice = { 1 }
        encodes({ twice, twice }, "[[1],[1]]")
        assert(#http:GenerateGUID() == 38 and #http:GenerateGUID(false) == 36)
    "#,
        ],
        0,
    );
}

#[test]
fn loadstring_and_task_check_their_arguments_and_run_with_the_scripts_globals() {
    run(
        &[
            "--empty",
            "-e",
            r#"
        shade = 5
        assert(loadstring("return shade")() == 5 and loadstring("return workspace, task, Vector3.one")() == workspace)
        assert(loadstring("return ...")(7) == 7)
        local fn, err = loadstring("x=")
        assert(fn == nil and err == '[string "x="]:1: Expected identifier when parsing expression, got <eof>', err)
        assert(select(2, pcall(loadstring('error("hi")', "=named"))) == "named:1: hi")
        -- A game script needs ServerScriptService.LoadStringEnabled.
        local module = Instance.new("ModuleScript")
        module.Source = "return { pcall(loadstring, 'return 1') }"
        local result = require(module)
        assert(result[1] == false and result[2]:find("loadstring%(%) is not available"), result[2])
        local function fails(want, f, ...)
            local ok, message = pcall(f, ...)
            assert(not ok and string.find(message, want, 1, true), tostring(message))
        end
        fails("invalid argument #1 to 'wait' (number expected, got string)", task.wait, "a")
        fails("invalid argument #1 to 'spawn' (function or thread expected)", task.spawn, 5)
        fails("invalid argument #1 to 'defer' (function or thread expected)", task.defer)
        fails("invalid argument #2 to 'delay' (function or thread expected)", task.delay, 1)
        fails("missing argument #1 to 'cancel' (thread expected)", task.cancel)
        fails("<eval>:", function() task.spawn(5) end)
        fails("Attempted to call require with invalid argument(s).", require, workspace)
        assert(task.wait("0.1") >= 0.1)
    "#,
        ],
        0,
    );
}
