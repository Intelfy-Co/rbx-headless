-- Where characters spawn, on which SpawnLocation, and their ForceFields.
for _, o in workspace:GetChildren() do if o:IsA("SpawnLocation") then o:Destroy() end end
local Players, Teams, SG, SP = game:GetService("Players"), game:GetService("Teams"), game:GetService("StarterGui"), game:GetService("StarterPack")
local p = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
if not p.Character then p.CharacterAdded:Wait() end
task.wait(2)
local made = {}
local function spawn(at, props)
	local s = Instance.new("SpawnLocation") s.Anchored = true s.Size = V(12, 1, 12) s.CFrame = if typeof(at) == "CFrame" then at else CFrame.new(at) s.Duration = 0
	for k, v in props or {} do (s :: any)[k] = v end s.Parent = workspace table.insert(made, s) return s
end
local function block(at, size, props) local b = Instance.new("Part") b.Anchored = true b.Size = size b.CFrame = CFrame.new(at) for k, v in props or {} do (b :: any)[k] = v end b.Parent = workspace table.insert(made, b) return b end
local function load() p:LoadCharacter() return p.Character, p.Character:FindFirstChild("HumanoidRootPart"), p.Character:FindFirstChildOfClass("Humanoid") end
local function r(x) return math.round(x * 100) / 100 + 0 end
-- How high the root is above a level, less what the avatar's own legs take.
local function up(root, h, level) return r(root.Position.Y - level - h.HipHeight - root.Size.Y / 2) end
local function yaw(root) local _, y = root.CFrame:ToOrientation() return math.round(math.deg(y)) % 360 end
local function C(name, fn) T(name, function() local a = table.pack(pcall(fn)) for _, o in made do o:Destroy() end made = {} p.RespawnLocation = nil p.Neutral = true for _, t in Teams:GetTeams() do t:Destroy() end SG:ClearAllChildren() SP:ClearAllChildren() if not a[1] then error(a[2], 0) end return table.unpack(a, 2, a.n) end) end
-- Without one.
C("no spawn", function() local _, root, h = load() local at = root.Position return r(at.X), up(root, h, 0), r(at.Z), yaw(root) end)
C("no spawn, a block there", function() block(V(0, 20, 0), V(20, 40, 20)) local _, root, h = load() local at = root.Position return r(at.X), up(root, h, 40), r(at.Z) end)
C("no spawn, a roof", function() block(V(0, 60, 0), V(20, 2, 20)) local _, root, h = load() local at = root.Position return r(at.X), up(root, h, 0), up(root, h, 61), r(at.Z) end)
-- Where on one.
for _, size in { V(12, 1, 12), V(4, 1, 4), V(1, 1, 1), V(40, 1, 6), V(12, 10, 12) } do
	C(`on one of size {size.X} {size.Y} {size.Z}`, function()
		local s = spawn(V(30, 20, 30), { Size = size }) local lx, hx, lz, hz, ys, yaws = 1e9, -1e9, 1e9, -1e9, {}, {}
		for _ = 1, 9 do local _, root, h = load() local at = s.CFrame:PointToObjectSpace(root.Position) lx, hx, lz, hz = math.min(lx, at.X), math.max(hx, at.X), math.min(lz, at.Z), math.max(hz, at.Z) ys[up(root, h, 20 + size.Y / 2)] = true yaws[yaw(root)] = true end
		local a, b = {}, {} for y in ys do table.insert(a, y) end for y in yaws do table.insert(b, y) end table.sort(a) table.sort(b)
		return `spread x {hx - lx < 0.01} z {hz - lz < 0.01}`, `inside {math.max(-lx, hx) <= size.X / 2 + 0.01} {math.max(-lz, hz) <= size.Z / 2 + 0.01}`, `far out {math.max(-lx, hx) > size.X / 4} {math.max(-lz, hz) > size.Z / 4}`, table.concat(a, " "), table.concat(b, " ")
	end)
end
C("on one standing on its edge", function() spawn(CFrame.new(30, 30, 30) * CFrame.Angles(math.rad(90), 0, 0)) local _, root = load() return yaw(root) end)
for _, turn in { 90, 45, 200 } do C(`on one turned by {turn}`, function() spawn(CFrame.new(30, 20, 30) * CFrame.Angles(0, math.rad(turn), 0)) local _, root, h = load() return yaw(root), up(root, h, 20.5) end) end
for _, tilt in { 20, 180 } do C(`on one tilted by {tilt}`, function() local s = spawn(CFrame.new(30, 30, 30) * CFrame.Angles(math.rad(tilt), 0, 0)) local _, root, h = load() local at = s.CFrame:PointToObjectSpace(root.Position) return yaw(root), r(root.CFrame.UpVector.Y), up(root, h, 30) > 0, math.abs(at.X) <= 6.01, r(up(root, h, 30)) end) end
C("under a block", function() spawn(V(30, 20, 30)) block(V(30, 25, 30), V(30, 6, 30)) local _, root, h = load() return r(root.Position.Y - 28) end)
C("under a high roof", function() spawn(V(30, 20, 30)) block(V(30, 60, 30), V(30, 2, 30)) local _, root, h = load() return up(root, h, 20.5) end)
C("in a block that does not collide", function() spawn(V(30, 20, 30)) block(V(30, 25, 30), V(30, 6, 30), { CanCollide = false }) local _, root, h = load() return up(root, h, 20.5) end)
C("under a stack", function() spawn(V(30, 20, 30)) for i = 0, 3 do block(V(30, 25 + i * 8, 30), V(30, 4, 30)) end local _, root, h = load() return r(root.Position.Y - 27) end)
C("on one that does not collide", function() spawn(V(30, 20, 30), { CanCollide = false }) local _, root, h = load() return up(root, h, 20.5) end)
C("on one that moves", function() local s = spawn(V(30, 20, 30), { Anchored = false }) local _, root, h = load() return up(root, h, s.Position.Y + 0.5) end)
C("on one in a model", function() local m = Instance.new("Model") m.Parent = workspace table.insert(made, m) local s = spawn(V(30, 20, 30)) s.Parent = m local _, root, h = load() return up(root, h, 20.5) end)
C("on one in a tool", function() local s = spawn(V(30, 20, 30)) s.Parent = game.ReplicatedStorage local _, root, h = load() return up(root, h, 0) end)
-- Which one.
local function which(names, n)
	local got = {}
	for _ = 1, n or 8 do local _, root, h = load() local at, name = root.Position, "other" for k, s in names do local q = s.Position if math.abs(at.X - q.X) < 7 and math.abs(at.Z - q.Z) < 7 and at.Y > q.Y and at.Y < q.Y + 12 then name = k end end got[name] = true end
	local l = {} for k in got do table.insert(l, k) end table.sort(l) return table.concat(l, " ")
end
C("of two", function() return which({ a = spawn(V(30, 20, 30)), b = spawn(V(-30, 20, 30)) }) end)
C("one disabled", function() return which({ a = spawn(V(30, 20, 30), { Enabled = false }), b = spawn(V(-30, 20, 30)) }) end)
C("only a disabled one", function() return which({ a = spawn(V(30, 20, 30), { Enabled = false }) }, 2) end)
C("RespawnLocation", function() local a = spawn(V(-30, 20, 30)) local b = spawn(V(30, 20, 30)) p.RespawnLocation = b return which({ a = a, b = b }) end)
C("a disabled RespawnLocation", function() local a = spawn(V(-30, 20, 30)) local b = spawn(V(30, 20, 30), { Enabled = false }) p.RespawnLocation = b return which({ a = a, b = b }) end)
C("a RespawnLocation out of the Workspace", function() local a = spawn(V(-30, 20, 30)) local b = spawn(V(30, 20, 30)) p.RespawnLocation = b b.Parent = game.ReplicatedStorage return which({ a = a, b = b }), tostring(p.RespawnLocation) end)
C("a destroyed RespawnLocation", function() local a = spawn(V(-30, 20, 30)) local b = spawn(V(30, 20, 30)) p.RespawnLocation = b b:Destroy() local l = p.RespawnLocation return which({ a = a }), tostring(l), tostring(p.RespawnLocation) end)
C("a team's RespawnLocation", function() local a = spawn(V(-30, 20, 30)) local b = spawn(V(30, 20, 30), { Neutral = false, TeamColor = BrickColor.Red() }) p.RespawnLocation = b return which({ a = a, b = b }) end)
local function team(color, auto) local t = Instance.new("Team") t.TeamColor = color t.AutoAssignable = auto or false t.Parent = Teams return t end
C("a team's spawns", function() local red = team(BrickColor.Red()) p.Team = red return which({ neutral = spawn(V(-30, 20, 30)), red = spawn(V(30, 20, 30), { Neutral = false, TeamColor = BrickColor.Red() }), blue = spawn(V(30, 20, -30), { Neutral = false, TeamColor = BrickColor.Blue() }) }, 9) end)
C("only another team's", function() local red = team(BrickColor.Red()) p.Team = red return which({ blue = spawn(V(30, 20, -30), { Neutral = false, TeamColor = BrickColor.Blue() }) }, 4) end)
C("no team, only a team's", function() team(BrickColor.Red()) return which({ red = spawn(V(30, 20, 30), { Neutral = false, TeamColor = BrickColor.Red() }) }, 4) end)
C("a neutral player with a color", function() p.TeamColor = BrickColor.Red() p.Neutral = true return which({ red = spawn(V(30, 20, 30), { Neutral = false, TeamColor = BrickColor.Red() }) }, 4) end)
C("a color without a team", function() p.Neutral = false p.TeamColor = BrickColor.Red() return which({ neutral = spawn(V(-30, 20, 30)), red = spawn(V(30, 20, 30), { Neutral = false, TeamColor = BrickColor.Red() }) }, 9) end)
C("a neutral one with a color", function() local red = team(BrickColor.Red()) p.Team = red return which({ blue = spawn(V(30, 20, -30), { Neutral = true, TeamColor = BrickColor.Blue() }) }, 4) end)
-- ForceFields.
C("Duration", function()
	local r2 = {} for _, d in { 0, 0.5, 1.5, -1 } do local s = spawn(V(30, 20, 30), { Duration = d }) local c, _, h = load() local f = c:FindFirstChildOfClass("ForceField") local t, visible, name = os.clock(), f and f.Visible, f and f.Name
		if f then local to = os.clock() + 2.5 while f.Parent and os.clock() < to do task.wait() end end table.insert(r2, `{d}: {f ~= nil} {name} {tostring(visible)} {if f and not f.Parent then string.format("%.1f", os.clock() - t) else "-"}`) s:Destroy() end return table.concat(r2, " ; ")
end)
C("a default SpawnLocation", function() local s = Instance.new("SpawnLocation") return s.Duration, s.Neutral, s.Enabled, s.AllowTeamChangeOnTouch, s.TeamColor.Name, `{s.Size}`, s.Anchored end)
C("damage", function()
	local _, _, h = load() local c = h.Parent local out2 = {} local function say(n) table.insert(out2, n .. " " .. math.round(h.MaxHealth - h.Health)) h.Health = h.MaxHealth end local reg = c:FindFirstChild("Health") if reg then reg:Destroy() end
	h:TakeDamage(10) say("bare") local f = Instance.new("ForceField") f.Parent = c h:TakeDamage(10) say("field") f.Visible = false h:TakeDamage(10) say("unseen") h.Health -= 10 say("set") f.Parent = c.Head h:TakeDamage(10) say("in head") f.Parent = h h:TakeDamage(10) say("in humanoid") local fold = Instance.new("Folder") fold.Parent = c f.Parent = fold h:TakeDamage(10) say("in folder") f.Parent = workspace h:TakeDamage(10) say("in workspace") f:Destroy()
	local e = Instance.new("Explosion") e.Position = h.RootPart.Position f = Instance.new("ForceField") f.Parent = c e.Parent = workspace task.wait(0.2) table.insert(out2, `explosion {h.Health > 0}`) f:Destroy() h:TakeDamage(-10) say("negative") h:TakeDamage(0) say("none") return table.concat(out2, " ; ")
end)
-- Touching team spawns.
C("a touched team spawn", function()
	local red = team(BrickColor.Red()) local out2 = {} local _, root = load()
	for _, k in { { AllowTeamChangeOnTouch = false }, { AllowTeamChangeOnTouch = true }, { AllowTeamChangeOnTouch = true, Neutral = true }, { AllowTeamChangeOnTouch = true, Enabled = false }, { AllowTeamChangeOnTouch = true, CanCollide = false }, { AllowTeamChangeOnTouch = true, TeamColor = BrickColor.Blue() } } do
		p.Neutral = true task.wait(0.1) local s = spawn(V(60, 0, 60), { Neutral = false, TeamColor = BrickColor.Red() }) for a, b in k do (s :: any)[a] = b end root.Parent:PivotTo(CFrame.new(60, 6, 60)) task.wait(1) table.insert(out2, `{tostring(p.Team)} {p.Neutral} {p.TeamColor.Name}`) s:Destroy() root.Parent:PivotTo(CFrame.new(0, 6, 0)) task.wait(0.3)
	end
	return table.concat(out2, " ; ")
end)
-- What a respawn takes from the PlayerGui and the Backpack.
C("what is left in the PlayerGui", function()
	local gui = p.PlayerGui for _, o in gui:GetChildren() do if o.Name:sub(1, 2) == "K_" then o:Destroy() end end local list = { "Folder", "InputContext", "ScreenGui", "SurfaceGui", "BillboardGui", "Frame", "StringValue", "LocalScript", "ModuleScript", "ScreenOrientation", "Sound", "Part", "Configuration", "UIListLayout", "Model" }
	local out2 = {} for _, from in { "PlayerGui", "StarterGui" } do
		for _, class in list do local ok, o = pcall(Instance.new, class) if ok then o.Name = "K_" .. class o.Parent = if from == "PlayerGui" then gui else SG if o:IsA("LayerCollector") then local k = o:Clone() k.Name = "K_" .. class .. "Keep" k.ResetOnSpawn = false k.Parent = o.Parent end end end
		local before = {} for _, o in gui:GetChildren() do before[o] = true end p:LoadCharacter() task.wait(0.2) local names = {} for _, o in gui:GetChildren() do if o.Name:sub(1, 2) == "K_" then table.insert(names, o.Name:sub(3) .. (if before[o] then "" else "+")) end end table.sort(names) table.insert(out2, from .. ": " .. table.concat(names, " ")) for _, o in gui:GetChildren() do if o.Name:sub(1, 2) == "K_" then o:Destroy() end end SG:ClearAllChildren()
	end return table.concat(out2, " ; ")
end)
C("a nested keeper", function() local gui, out2 = p.PlayerGui, {} local f = Instance.new("Folder") f.Name = "K_F" local g = Instance.new("ScreenGui") g.Name = "K_G" g.ResetOnSpawn = false g.Parent = f f.Parent = SG for _ = 1, 3 do p:LoadCharacter() task.wait(0.1) local n = 0 for _, o in gui:GetChildren() do if o.Name == "K_F" then n += 1 end end table.insert(out2, n) end return table.concat(out2, " ") end)
C("what is left in the Backpack", function()
	local out2, list = {}, { "Tool", "Folder", "Part", "StringValue", "LocalScript", "HopperBin", "Model" } for _, from in { "Backpack", "StarterPack", "StarterGear" } do local at = if from == "StarterPack" then SP else p[from] for _, class in list do local ok, o = pcall(Instance.new, class) if ok then o.Name = "K_" .. class o.Parent = at end end p:LoadCharacter() task.wait(0.2) local names = {} for _, o in p.Backpack:GetChildren() do table.insert(names, o.Name) end table.sort(names) table.insert(out2, from .. ": " .. table.concat(names, " ")) if from == "StarterGear" then p.StarterGear:ClearAllChildren() end SP:ClearAllChildren() end return table.concat(out2, " ; ")
end)
-- SetEntry, which older localization scripts use.
T("SetEntry", function() local t = Instance.new("LocalizationTable") t:SetEntry("a", "en-us", "A") t:SetEntry("b", "es", "B") t:SetEntry("b", "en-us", "BB") t:SetEntry("a", "en-us", "AA") return t:GetContents() end)
