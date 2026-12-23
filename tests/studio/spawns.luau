for _, o in workspace:GetChildren() do if o:IsA("SpawnLocation") and o.Name ~= "Floor" then o:Destroy() end end
local floor = workspace:FindFirstChild("Floor") or Instance.new("SpawnLocation") floor.Name = "Floor" floor.Size = Vector3.new(400, 2, 400) floor.Position = Vector3.new(0, -1, 0) floor.Anchored = true floor.Duration = 0 floor.Parent = workspace
local Players, SP, SG = game:GetService("Players"), game:GetService("StarterPlayer"), game:GetService("StarterGui")
local p = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
if not p.Character then p.CharacterAdded:Wait() end
task.wait(1) p:LoadCharacter() task.wait(1) Players.RespawnTime = 1
local log, links = {}, {}
-- What a root's place is told as: a spawn picks its spot at random, and avatars differ in height.
local function spot(root)
	local at, h = root.Position, root.Parent:FindFirstChildOfClass("Humanoid")
	if at.Magnitude < 0.01 then return "origin" end
	if math.abs(at.X) <= 199 and math.abs(at.Z) <= 199 and h and math.abs(at.Y - h.HipHeight - root.Size.Y / 2) < 0.1 then return "floor" end
	return string.format("%.0f %.0f %.0f", at.X, at.Y, at.Z)
end
local function clothes(o) return o:IsA("Accoutrement") or o:IsA("Clothing") or o:IsA("ShirtGraphic") end
local function say(x) if x ~= log[#log] or not x:find("^move") then table.insert(log, x) end end
local function on(signal, f) table.insert(links, signal:Connect(f)) end
local first
local function who(c) return if c == nil then "nil" elseif c == first then "old" elseif c == workspace then "ws" elseif c:IsA("Model") then "new" else c.ClassName end
local function short(o) return if o:IsA("Model") then who(o) else o.ClassName .. (if o:IsA("LuaSourceContainer") or o:IsA("ScreenGui") or o:IsA("Folder") then ":" .. o.Name else "") end
local function look(c)
	local root, h = c:FindFirstChild("HumanoidRootPart"), c:FindFirstChildOfClass("Humanoid")
	local gui = p:FindFirstChildOfClass("PlayerGui")
	local bag, names = p:FindFirstChildOfClass("Backpack"), {}
	for _, x in c:GetChildren() do if not x:IsA("BasePart") and not clothes(x) then table.insert(names, x.ClassName) end end table.sort(names)
	return string.format("{%s in %s, Character %s, root %s, parts %d, others %s, health %s, state %s, bag %d, gui %d, looks %s, field %s}", who(c), who(c.Parent), who(p.Character), if root then spot(root) else "none",
		(function() local n = 0 for _, x in c:GetChildren() do if x:IsA("BasePart") then n += 1 end end return n end)(), table.concat(names, " "), h and h.Health or "-", h and h:GetState().Name or "-", bag and #bag:GetChildren() or -1, gui and (gui:FindFirstChild("G1") and 1 or 0) + (gui:FindFirstChild("G2") and 1 or 0) or -1, tostring(p:HasAppearanceLoaded()), tostring(c:FindFirstChildOfClass("ForceField") ~= nil))
end
local function follow(c)
	on(c.AncestryChanged, function(o, to) if o == c then say(who(c) .. ">" .. who(to)) end end)
	on(c.ChildAdded, function(x) if not x:IsA("BasePart") and not clothes(x) then say(who(c) .. "+" .. short(x)) end end)
	on(c.Destroying, function() say(who(c) .. " destroying") end)
	local root = c:FindFirstChild("HumanoidRootPart")
	if root then on(root:GetPropertyChangedSignal("CFrame"), function() say("move " .. spot(root)) end) end
end
local function S(name, fn, seconds, deep)
	T(name, function()
		log, first = {}, p.Character
		follow(first)
		on(p.CharacterRemoving, function(c) say("removing " .. who(c) .. " in " .. who(c.Parent) .. ", Character " .. who(p.Character)) end)
		on(p.CharacterAdded, function(c) say("added" .. (if deep then look(c) else " " .. who(c) .. " in " .. who(c.Parent) .. ", Character " .. who(p.Character))) follow(c) end)
		on(p.CharacterAppearanceLoaded, function(c) say("looks " .. who(c) .. " in " .. who(c.Parent) .. tostring(p:HasAppearanceLoaded())) end)
		on(p:GetPropertyChangedSignal("Character"), function() say("Character=" .. who(p.Character)) end)
		on(p.ChildAdded, function(c) say("p+" .. c.ClassName) end)
		on(p.ChildRemoved, function(c) say("p-" .. c.ClassName) end)
		on(workspace.ChildAdded, function(c) say("ws+" .. short(c)) end)
		on(workspace.ChildRemoved, function(c) say("ws-" .. short(c)) end)
		local gui = p:FindFirstChildOfClass("PlayerGui")
		on(gui.ChildAdded, function(c) say("gui+" .. c.Name) end)
		on(gui.ChildRemoved, function(c) say("gui-" .. c.Name) end)
		local ok, e = pcall(fn, first, first:FindFirstChildOfClass("Humanoid"))
		if not ok then say("E:" .. tostring(e)) end
		task.wait(seconds or 0.3)
		for _, l in links do l:Disconnect() end links = {}
		SG:ClearAllChildren() Players.CharacterAutoLoads = true floor.Duration = 0
		for _, o in { SP:FindFirstChild("StarterCharacter"), SP.StarterCharacterScripts:FindFirstChild("Mine"), SP.StarterCharacterScripts:FindFirstChild("Animate"), SP.StarterCharacterScripts:FindFirstChild("Health"), workspace:FindFirstChild("Other") } do if o then o:Destroy() end end
		p:LoadCharacter() task.wait(0.2)
		return (table.concat(log, "; "):gsub(p.Name, "ME"))
	end)
end
local function mark(x) say("|" .. x) end
S("load", function() p:LoadCharacter() mark("done " .. look(p.Character)) end, 0.1, true)
S("load async", function() p:LoadCharacterAsync() mark("done " .. look(p.Character)) end, 0.1, true)
S("load with field", function() floor.Duration = 0.5 p:LoadCharacter() mark(look(p.Character)) end, 1)
S("load with guis", function() for i, r in { true, false } do local g = Instance.new("ScreenGui") g.Name = "G" .. i g.ResetOnSpawn = r g.Parent = SG end p:LoadCharacter() mark("2") p:LoadCharacter() mark("done") end, 0.3)
S("character scripts", function() local f = Instance.new("Folder") f.Name = "Mine" f.Parent = SP.StarterCharacterScripts p:LoadCharacter() mark(look(p.Character)) end, 0.2, true)
S("own animate and health", function() for _, n in { "Animate", "Health" } do local f = Instance.new("Folder") f.Name = n f.Parent = SP.StarterCharacterScripts end p:LoadCharacter() mark(look(p.Character)) end, 0.2)
S("starter character", function() local m = Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15) m.Name = "StarterCharacter" m.Parent = SP p:LoadCharacter() mark(p.Character.Name == p.Name and "named" or "not") mark(look(p.Character)) end, 0.2, true)
S("yielding handler", function() on(p.CharacterAdded, function(c) task.wait() mark("w1 " .. who(c.Parent)) task.wait() mark("w2") end) p:LoadCharacter() mark("done") end, 0.3)
S("placed in handler", function() on(p.CharacterAdded, function(c) c:PivotTo(CFrame.new(30, 20, 5)) mark("placed") end) p:LoadCharacter() mark(look(p.Character)) end, 0.1)
S("placed late in handler", function() on(p.CharacterAdded, function(c) task.wait() c:PivotTo(CFrame.new(30, 20, 5)) mark("placed") end) p:LoadCharacter() end, 0.1)
S("placed by task.defer", function() on(p.CharacterAdded, function(c) task.defer(function() mark("d " .. who(c.Parent)) c:PivotTo(CFrame.new(30, 20, 5)) end) end) p:LoadCharacter() mark(look(p.Character)) end, 0.1)
S("parented in handler", function() on(p.CharacterAdded, function(c) c.Parent = workspace mark("put") end) p:LoadCharacter() mark(look(p.Character)) end, 0.1)
S("destroyed in handler", function() local n = 0 on(p.CharacterAdded, function(c) n += 1 if n == 1 then c:Destroy() end end) p:LoadCharacter() mark(who(p.Character) .. who(p.Character and p.Character.Parent)) end, 0.2)
S("load in handler", function() local n = 0 on(p.CharacterAdded, function(c) n += 1 if n == 1 then p:LoadCharacter() mark("in") end end) p:LoadCharacter() mark("out") end, 0.3)
S("wait for it", function() task.spawn(function() local c = p.CharacterAdded:Wait() mark("got " .. who(c.Parent)) end) task.spawn(function() local c = p.CharacterAppearanceLoaded:Wait() mark("lgot " .. who(c.Parent)) end) p:LoadCharacter() mark("done") end)
local function model(parent) local m = Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15) m.Name = "Other" m:PivotTo(CFrame.new(20, 5, 0)) m.Parent = parent return m end
S("set nil", function(c) p.Character = nil mark("done") pcall(function() c.Parent = workspace end) mark(who(c.Parent)) c:Destroy() end)
S("set to ws model", function(c) local m = model(workspace) p.Character = m mark("done " .. who(c.Parent)) end)
S("set to loose model", function(c) local m = model(nil) p.Character = m mark("done " .. who(m.Parent)) m.Parent = workspace end)
S("set to plain model", function(c) local m = Instance.new("Model") m.Name = "Other" m.Parent = workspace p.Character = m mark("done") end)
S("set to same", function(c) p.Character = c mark("done") end)
S("set nil then back", function(c) local m = model(workspace) p.Character = m mark("nil") p.Character = nil mark("back") end)
S("set in tree handler", function(c) on(c.AncestryChanged, function() mark("anc " .. who(p.Character)) end) p.Character = nil end)
S("destroyed", function(c) c:Destroy() mark(who(p.Character)) end, 0.5)
S("autoloads off", function(c, h) Players.CharacterAutoLoads = false h.Health = 0 end, 1.6)
S("dies", function(c, h) local t = os.clock() h.Died:Once(function() mark(string.format("died %.0f", os.clock() - t)) end) h.Health = 0 mark("set " .. h:GetState().Name) p.CharacterAdded:Wait() mark(string.format("%.0f", os.clock() - t)) end, 0.2)
S("respawn time 0", function(c, h) Players.RespawnTime = 0 local t = os.clock() h.Health = 0 p.CharacterAdded:Wait() mark(string.format("%.0f", os.clock() - t)) Players.RespawnTime = 1 end, 0.2)
S("respawn time changed", function(c, h) Players.RespawnTime = 2 local t = os.clock() h.Health = 0 task.wait(0.2) Players.RespawnTime = 0.2 p.CharacterAdded:Wait() mark(string.format("%.0f", os.clock() - t)) Players.RespawnTime = 1 end, 0.2)
S("dead then healed", function(c, h) Players.RespawnTime = 1 h.Health = 0 task.wait(0.2) h.Health = 50 mark(tostring(h.Health)) task.wait(1.5) Players.RespawnTime = 1 end, 0.2)
S("dead then removed", function(c, h) Players.RespawnTime = 1 h.Health = 0 task.wait(0.2) c:Destroy() task.wait(1.5) Players.RespawnTime = 1 end, 0.2)
S("dead then nil", function(c, h) Players.RespawnTime = 1 h.Health = 0 task.wait(0.2) p.Character = nil mark("nil") task.wait(1.5) Players.RespawnTime = 1 end, 0.2)
S("falls out", function(c, h) Players.RespawnTime = 1 c:PivotTo(CFrame.new(0, -490, 0)) for _ = 1, 60 do task.wait() if not c.Parent then break end end mark(tostring(h.Health) .. h:GetState().Name .. tostring(c.PrimaryPart)) task.wait(1.6) Players.RespawnTime = 1 end, 0.2)
-- The weld left behind when a tool goes.
S("grip left", function(c, h)
	local t = Instance.new("Tool") t.Name = "A" local x = Instance.new("Part") x.Name = "Handle" x.Size = V(1, 1, 1) x.Parent = t
	t.Parent = c task.wait(0.1)
	local g = c.RightHand:FindFirstChild("RightGrip")
	local function show() return if g then who(g.Parent) .. " p0 " .. tostring(g.Part0) .. " p1 " .. tostring(g.Part1) .. " on " .. tostring(g.Enabled) .. tostring(g.Active) else "none" end
	mark(show()) local at = os.clock()
	on(g.AncestryChanged, function() mark(string.format("gone %.0f", os.clock() - at)) end)
	on(g.Changed, function(k) mark("ch " .. k) end)
	h:UnequipTools() mark(show()) task.wait() mark(show())
	h:EquipTool(t) task.wait() mark(show() .. " new " .. tostring(c.RightHand:FindFirstChild("RightGrip") == g)) h:UnequipTools() task.wait(3) mark(show())
end)
