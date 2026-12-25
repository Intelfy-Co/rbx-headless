-- What everyday members of Humanoid, Players, Teams and the like do: walks and their ends,
-- health, writes out of range, leaderstats, and what scripts read back.
local Players, RunS, Debris = game:GetService("Players"), game:GetService("RunService"), game:GetService("Debris")
local spot = 0
local floor = part({ Name = "Floor", Anchored = true, Size = V(400, 1, 400), Position = V(0, 499.5, 0) })
local function rig(kind)
	spot += 1
	local model = Players:CreateHumanoidModelFromDescriptionAsync(Instance.new("HumanoidDescription"), kind or Enum.HumanoidRigType.R15)
	model:PivotTo(CFrame.new(spot % 9 * 40 - 160, 503, spot // 9 * 40 - 100))
	model.Parent = workspace
	for _, o in model:GetDescendants() do if o:IsA("BasePart") then o:SetNetworkOwner(nil) end end
	task.wait(0.3)
	return model, model:FindFirstChildOfClass("Humanoid") :: any, model:FindFirstChild("HumanoidRootPart") :: any
end
local function n(v, d) d = d or 10 return tostring(math.floor(v * d + 0.5) / d + 0) end
local function v3(v, d) return n(v.X, d) .. "," .. n(v.Y, d) .. "," .. n(v.Z, d) end
local rows
local function say(...) table.insert(rows, table.concat({ ... }, " ")) end
local function C(name, fn)
	rows = {}
	local mine = rows
	local ok, e = pcall(fn)
	if not ok then table.insert(mine, "error " .. tostring(e):gsub("^[%w%.]*:%d+: ", "S: ")) end
	P(name, table.concat(mine, " / "))
end
local function E(name, fn) C(name, function() local r = table.pack(pcall(fn)) for i = 1, r.n do r[i] = tostring(r[i]):gsub("^[%w%.]*:%d+: ", "S: ") end say(table.unpack(r)) end) end
-- walks
local function walk(name, act, wait_, kind)
	C(name, function()
		local m, h, root = rig(kind)
		local t0 = workspace.DistributedGameTime
		local at = root.Position
		h.MoveToFinished:Connect(function(ok) say("Finished", tostring(ok), n(workspace.DistributedGameTime - t0, 2), "at", v3((root.Position - at) * V(1, 0, 1), 1)) end)
		h.Running:Connect(function(s) say("Running", n(s, 1)) end)
		h:GetPropertyChangedSignal("WalkToPoint"):Connect(function() say("WalkToPoint", v3(h.WalkToPoint - at, 1)) end)
		h:GetPropertyChangedSignal("WalkToPart"):Connect(function() say("WalkToPart", tostring(h.WalkToPart)) end)
		act(h, at, root, m)
		task.wait(wait_ or 1)
		say("then", v3((root.Position - at) * V(1, 0, 1), 1), tostring(h.WalkToPart), n(h.MoveDirection.Magnitude, 1))
		m:Destroy()
	end)
end
spot += 1
walk("walk to where it is", function(h, at) h:MoveTo(at) end)
walk("walk near", function(h, at) h:MoveTo(at + V(0.5, 0, 0)) end)
walk("walk above", function(h, at) h:MoveTo(at + V(8, 30, 0)) end)
spot += 1
spot += 1
walk("walk again at the end", function(h, at) h.MoveToFinished:Once(function() h:MoveTo(at + V(8, 0, 6)) end) h:MoveTo(at + V(8, 0, 0)) end, 1.6)
walk("walk to a part", function(h, at) local p = part({ Anchored = true, CanCollide = false, Position = at + V(10, 0, 0), Size = V(1, 1, 1) }) h:MoveTo(p.Position, p) end)
walk("walk to a part with an offset", function(h, at) local p = part({ Anchored = true, CanCollide = false, Position = at + V(4, 0, 0), Size = V(1, 1, 1) }) h:MoveTo(V(0, 0, 6), p) end)
walk("walk to a moving part", function(h, at) local p = part({ Anchored = true, CanCollide = false, Position = at + V(8, 0, 0), Size = V(1, 1, 1) }) h:MoveTo(p.Position, p) task.wait(0.2) p.Position = at + V(0, 0, 8) end, 1.4)
walk("walk to a destroyed part", function(h, at) local p = part({ Anchored = true, CanCollide = false, Position = at + V(16, 0, 0), Size = V(1, 1, 1) }) h:MoveTo(p.Position, p) task.wait(0.3) p:Destroy() end, 1.4)
spot += 1
walk("walk of 0", function(h, at) h.WalkSpeed = 0 h:MoveTo(at + V(8, 0, 0)) end, 9)
spot += 1
walk("walk anchored", function(h, at, root) root.Anchored = true h:MoveTo(at + V(10, 0, 0)) end, 9)
walk("walk, then stop by MoveTo", function(h, at, root) h:MoveTo(at + V(20, 0, 0)) task.wait(0.4) h:MoveTo(root.Position) end)
walk("walk while PlatformStand", function(h, at) h.PlatformStand = true h:MoveTo(at + V(10, 0, 0)) end, 9)
walk("walk while dead", function(h, at) h.Health = 0 h:MoveTo(at + V(10, 0, 0)) end, 2)
spot += 1
walk("Move", function(h) h:Move(V(1, 0, 0)) end, 0.5)
walk("Move long", function(h) h:Move(V(30, 5, 0)) say(v3(h.MoveDirection, 100)) end, 0.5)
walk("Move short", function(h) h:Move(V(0.5, 0, 0)) task.wait() say(v3(h.MoveDirection, 100)) end, 0.5)
walk("walk R6", function(h, at) h:MoveTo(at + V(8, 0, 0)) end, 1, Enum.HumanoidRigType.R6)
spot += 1
walk("WalkToPoint written", function(h, at) h.WalkToPoint = at + V(6, 0, 0) end, 1)
C("MoveTo returns and Wait", function() local m, h, root = rig() say(tostring(h:MoveTo(root.Position + V(5, 0, 0)))) say("waited", tostring(h.MoveToFinished:Wait())) m:Destroy() end)
-- health
local function health(name, act, wait_)
	C(name, function()
		local m, h = rig()
		h.HealthChanged:Connect(function(v) say("HealthChanged", tostring(v), "reads", tostring(h.Health)) end)
		h.Died:Connect(function() say("Died", tostring(h.Health)) end)
		for _, k in { "Health", "MaxHealth" } do h:GetPropertyChangedSignal(k):Connect(function() say("~" .. k) end) end
		act(h, m) task.wait(wait_ or 0.1) say("then", tostring(h.Health), tostring(h.MaxHealth), h:GetState().Name) m:Destroy()
	end)
end
health("damage", function(h) h:TakeDamage(10) h:TakeDamage(0) h:TakeDamage(-5) end)
health("damage 1e9", function(h) h:TakeDamage(1e9) end)
health("Health over", function(h) h.Health = 150 say(tostring(h.Health)) end)
health("Health below", function(h) h.Health = -10 say(tostring(h.Health)) end)
health("Health same", function(h) h.Health = 100 end)
health("Health a little", function(h) h.Health = 33.3 h.Health = 1e-3 end)
health("Health nan", function(h) h.Health = 0 / 0 say(tostring(h.Health)) end)
health("Health inf", function(h) h.MaxHealth = math.huge h.Health = math.huge say(tostring(h.Health)) end)
health("MaxHealth lower", function(h) h.MaxHealth = 50 say(tostring(h.Health)) end)
health("MaxHealth higher", function(h) h.MaxHealth = 200 say(tostring(h.Health)) h.Health = 180 end)
health("MaxHealth 0", function(h) h.MaxHealth = 0 say(tostring(h.Health)) end)
health("MaxHealth below 0", function(h) h.MaxHealth = -5 say(tostring(h.MaxHealth), tostring(h.Health)) end)
health("heals in the handler", function(h) h.HealthChanged:Once(function() h.Health = 100 end) h.Health = 50 end)
health("heals at 0", function(h) h.HealthChanged:Once(function() h.Health = 100 end) h.Health = 0 end)
health("damage twice at once", function(h) h:TakeDamage(60) h:TakeDamage(60) end)
health("ForceField", function(h, m) local f = Instance.new("ForceField", m) h:TakeDamage(20) say(tostring(h.Health)) f:Destroy() h:TakeDamage(20) say(tostring(h.Health)) h.Health = 50 end)
health("ForceField in a part", function(h, m) Instance.new("ForceField", m.HumanoidRootPart) h:TakeDamage(20) say(tostring(h.Health)) end)
health("ForceField, Health written", function(h, m) Instance.new("ForceField", m) h.Health -= 20 say(tostring(h.Health)) end)
-- writes
C("humanoid writes", function()
	local h = Instance.new("Humanoid") :: any
	for _, w in { { "WalkSpeed", -5 }, { "WalkSpeed", 1e9 }, { "WalkSpeed", 0 / 0 }, { "JumpPower", -1 }, { "JumpPower", 5000 }, { "JumpHeight", -1 }, { "JumpHeight", 1e6 }, { "HipHeight", -3 }, { "HipHeight", 1e9 }, { "MaxSlopeAngle", 120 }, { "MaxSlopeAngle", -4 }, { "NameDisplayDistance", -1 }, { "HealthDisplayDistance", -1 }, { "CameraOffset", V(1, 2, 3) }, { "DisplayName", string.rep("x", 60) }, { "DisplayDistanceType", "None" }, { "HealthDisplayType", 1 }, { "RigType", Enum.HumanoidRigType.R15 }, { "FloorMaterial", Enum.Material.Grass }, { "MoveDirection", V(1, 0, 0) }, { "RootPart", h }, { "SeatPart", h }, { "WalkSpeed", "12" }, { "WalkSpeed", true }, { "Jump", 1 }, { "AutoRotate", "false" }, { "EvaluateStateMachine", false } } do
		local ok, e = pcall(function() h[w[1]] = w[2] end) local v = h[w[1]]
		say(w[1], "<-", tostring(w[2]):sub(1, 8), ok and "ok" or tostring(e):gsub("^[%w%.]*:%d+: ", "S: "), "=", type(v) == "string" and tostring(#v) or tostring(v))
	end
end)
C("humanoid reads", function() local h = Instance.new("Humanoid") :: any for _, k in { "WalkSpeed", "JumpPower", "JumpHeight", "UseJumpPower", "HipHeight", "MaxSlopeAngle", "AutoRotate", "AutoJumpEnabled", "Health", "MaxHealth", "NameDisplayDistance", "HealthDisplayDistance", "DisplayDistanceType", "HealthDisplayType", "NameOcclusion", "RequiresNeck", "BreakJointsOnDeath", "RigType", "FloorMaterial", "MoveDirection", "RootPart", "SeatPart", "Sit", "Jump", "PlatformStand", "DisplayName", "WalkToPoint", "WalkToPart", "TargetPoint", "EvaluateStateMachine", "AutomaticScalingEnabled", "LeftLeg", "Torso" } do local ok, v = pcall(function() return h[k] end) say(k, ok and tostring(v) or "err " .. tostring(v):gsub("^[%w%.]*:%d+: ", "S: ")) end end)
C("jump power and height", function() local m, h = rig() h.UseJumpPower = true h.JumpPower = 80 say(tostring(h.JumpHeight), tostring(h.JumpPower)) h.UseJumpPower = false say(tostring(h.JumpHeight), tostring(h.JumpPower)) h.JumpHeight = 20 say(tostring(h.JumpHeight), tostring(h.JumpPower)) m:Destroy() end)
C("FloorMaterial", function() local m, h, root = rig() say(tostring(h.FloorMaterial)) floor.Material = Enum.Material.Grass task.wait(0.1) say(tostring(h.FloorMaterial)) h.Jump = true task.wait(0.25) say(tostring(h.FloorMaterial)) floor.Material = Enum.Material.Plastic m:Destroy() end)
C("RootPart and parts", function() local m, h, root = rig() say(tostring(h.RootPart == root), tostring(h:GetLimb(m.Head)), tostring(h:GetBodyPartR15(m.Head)), tostring(h:GetBodyPartR15(root))) root.Name = "x" say(tostring(h.RootPart)) m:Destroy() end)
E("GetLimb of none", function() local m, h = rig() return h:GetLimb(workspace.Floor) end)
E("AddAccessory wrong", function() local m, h = rig() return h:AddAccessory(workspace.Floor) end)
E("ChangeState text", function() local m, h = rig() h:ChangeState("Jumping") return h:GetState() end)
E("SetStateEnabled text", function() local m, h = rig() h:SetStateEnabled("Jumping", false) return h:GetStateEnabled(3) end)
E("LoadAnimation nil", function() local m, h = rig() return h:LoadAnimation(nil) end)
E("LoadAnimation a part", function() local m, h = rig() return h:LoadAnimation(workspace.Floor) end)
E("LoadAnimation outside", function() local h = Instance.new("Humanoid") return h:LoadAnimation(Instance.new("Animation")) end)
E("Animator outside", function() local h = Instance.new("Humanoid") local a = Instance.new("Animator", h) return a:LoadAnimation(Instance.new("Animation")) end)
E("GetPlayingAnimationTracks", function() local m, h = rig() return #h:GetPlayingAnimationTracks(), #h.Animator:GetPlayingAnimationTracks() end)
E("track of an empty Animation", function() local m, h = rig() local t = h.Animator:LoadAnimation(Instance.new("Animation")) t:Play() local a = t.IsPlaying t:Stop() return a, t.IsPlaying, t.Length, t.Looped, t.Priority, t.Speed, t.TimePosition, t.WeightCurrent, t.WeightTarget, t.Name, t.ClassName, tostring(t.Animation), tostring(t.Parent) end)
E("track methods", function() local m, h = rig() local t = h.Animator:LoadAnimation(Instance.new("Animation")) return pcall(t.GetTimeOfKeyframe, t, "x") end)
E("track methods 2", function() local m, h = rig() local t = h.Animator:LoadAnimation(Instance.new("Animation")) return typeof(t:GetMarkerReachedSignal("x")), pcall(t.GetMarkerReachedSignal, t) end)
-- players and teams
C("Players", function() for _, k in { "MaxPlayers", "PreferredPlayers", "RespawnTime", "CharacterAutoLoads", "NumPlayers", "LocalPlayer", "BubbleChat", "ClassicChat", "UseStrafingAnimations" } do local ok, v = pcall(function() return (Players :: any)[k] end) say(k, ok and tostring(v) or tostring(v):gsub("^[%w%.]*:%d+: ", "S: ")) end end)
E("GetPlayerByUserId none", function() return Players:GetPlayerByUserId(123456) end)
E("GetPlayerByUserId text", function() return Players:GetPlayerByUserId("abc") end)
E("GetPlayerFromCharacter", function() return Players:GetPlayerFromCharacter(workspace), Players:GetPlayerFromCharacter(nil) end)
E("GetPlayerFromCharacter text", function() return Players:GetPlayerFromCharacter("x") end)
E("GetPlayers", function() return #Players:GetPlayers(), type(Players:GetPlayers()) end)
E("RespawnTime -1", function() Players.RespawnTime = -1 local v = Players.RespawnTime Players.RespawnTime = 5 return v end)
E("MaxPlayers write", function() (Players :: any).MaxPlayers = 5 end)
E("Kick nobody", function() (Players :: any):Kick() end)
E("new Player", function() return Instance.new("Player" :: any) end)
C("teams", function()
	local Teams = game:GetService("Teams") local a, b = Instance.new("Team"), Instance.new("Team")
	a.Name, a.TeamColor, a.AutoAssignable, a.Parent = "A", BrickColor.new("Bright red"), false, Teams b.Name, b.TeamColor, b.Parent = "B", BrickColor.new("Bright blue"), Teams
	local pl = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
	say(tostring(pl.Team), tostring(pl.Neutral), pl.TeamColor.Name)
	for _, t in { a, b } do t.PlayerAdded:Connect(function(p) say(t.Name .. "+", tostring(p == pl)) end) t.PlayerRemoved:Connect(function(p) say(t.Name .. "-", tostring(p == pl)) end) end
	for _, k in { "Team", "TeamColor", "Neutral" } do pl:GetPropertyChangedSignal(k):Connect(function() say("~" .. k, tostring(pl.Team), pl.TeamColor.Name, tostring(pl.Neutral)) end) end
	pl.Team = a say("|", tostring(#a:GetPlayers())) pl.TeamColor = b.TeamColor say("|", tostring(pl.Team)) pl.Neutral = true say("|", tostring(pl.Team), tostring(#b:GetPlayers())) pl.Neutral = false say("|", tostring(pl.Team)) pl.TeamColor = BrickColor.new("Lime green") say("|", tostring(pl.Team), tostring(pl.Neutral)) pl.Team = b say("|") a.TeamColor = BrickColor.new("Black") say("|") b.TeamColor = BrickColor.new("White") say("|", tostring(pl.Team), pl.TeamColor.Name) b:Destroy() say("|", tostring(pl.Team), pl.TeamColor.Name, tostring(pl.Neutral)) pl.Team = nil say("|", tostring(pl.Team), pl.TeamColor.Name, tostring(pl.Neutral)) say(tostring(#Teams:GetTeams())) a:Destroy()
end)
E("Team a part", function() local pl = Players:GetPlayers()[1] pl.Team = workspace.Floor end)
C("Player methods", function() local pl = Players:GetPlayers()[1] :: any for i, f in { function() return pl:DistanceFromCharacter(V(0, 0, 0)) > 0 end, function() return pl:GetRankInGroup(0) end, function() return pl:GetJoinData() ~= nil end, function() return pl:HasAppearanceLoaded() ~= nil end, function() return pl:IsVerified() ~= nil end, function() pl:SetAccountAge(5) end, function() pl:Move(V(1, 0, 0)) end, function() return pl:GetMouse() end, function() pl:SaveNumber("a", 1) end, function() return pl:WaitForDataReady() end, function() pl:ChangeCharacter(nil) end, function() pl:LoadCharacterWithHumanoidDescription(nil) end, function() pl.UserId = 5 end, function() pl.Name = "x" end, function() pl.DisplayName = "x" end, function() pl.CharacterAppearanceId = 5 end, function() pl.AccountAge = 1 end, function() pl.Character = 5 end, function() pl:Kick(5, 6, {}) end } do if i < 19 then local r = table.pack(pcall(f)) say(tostring(i), tostring(r[1]), (tostring(r[2]):gsub("^[%w%.]*:%d+: ", "S: "):gsub(pl.Name, "Player1"))) end end end)
C("leaderstats", function()
	local pl = Players:GetPlayers()[1] local f = Instance.new("Folder") f.Name = "leaderstats" local a = Instance.new("IntValue") a.Name = "Coins" a.Parent = f f.Parent = pl
	for _, v in { 5, 5.7, -5.5, 2 ^ 31, 2 ^ 40, 2 ^ 63, "12", "x", true, 0 / 0, math.huge } do local ok, e = pcall(function() (a :: any).Value = v end) say(tostring(v), ok and "" or tostring(e):gsub("^[%w%.]*:%d+: ", "S: "), "=", tostring(a.Value)) end
	local s = Instance.new("StringValue") local nv = Instance.new("NumberValue") local bv = Instance.new("BoolValue") local ov = Instance.new("ObjectValue")
	for _, w in { { s, 5 }, { s, 5.25 }, { s, true }, { s, nil }, { nv, "7" }, { nv, "x" }, { bv, 1 }, { bv, "true" }, { bv, nil }, { ov, 5 }, { ov, workspace }, { ov, nil } } do local ok, e = pcall(function() w[1].Value = w[2] end) say(w[1].ClassName, tostring(w[2]), ok and "" or tostring(e):gsub("^[%w%.]*:%d+: ", "S: "), "=", tostring(w[1].Value)) end
	f:Destroy()
end)
C("Debris", function() local a, b = part({}), part({}) Debris:AddItem(a, 0) Debris:AddItem(b, 0.2) local c = part({}) Debris:AddItem(c, -1) say(tostring(a.Parent), tostring(c.Parent)) task.wait() say(tostring(a.Parent), tostring(c.Parent)) task.wait(0.1) say(tostring(b.Parent)) task.wait(0.2) say(tostring(b.Parent)) for _, v in { false, "x", 5 } do local ok, e = pcall(function() (Debris :: any):AddItem(v or nil, 1) end) say(tostring(ok), tostring(e)) end local ok, e = pcall(function() (Debris :: any):AddItem(part({}), "x") end) say(tostring(ok), tostring(e)) end)
