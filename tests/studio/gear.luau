for _, o in workspace:GetChildren() do if o:IsA("SpawnLocation") and o.Name ~= "Floor" then o:Destroy() end end
local floor = Instance.new("SpawnLocation") floor.Name = "Floor" floor.Size = Vector3.new(400, 2, 400) floor.Position = Vector3.new(0, -1, 0) floor.Anchored = true floor.Duration = 0 floor.Parent = workspace
local Players = game:GetService("Players")
local p = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
if not p.Character then p.CharacterAdded:Wait() end
task.wait(1)
p:LoadCharacter()
task.wait(1)
local log, links = {}, {}
local function say(x) table.insert(log, x) end
local function where(o)
	if o == nil then return "nil" end
	if o == workspace then return "ws" end
	if o == p then return "player" end
	if o == p.Character then return "char" end
	if o:IsA("Backpack") then return if o == p:FindFirstChildOfClass("Backpack") then "pack" else "oldpack" end
	if o:IsA("Model") and o:FindFirstChildOfClass("Humanoid") then return "oldchar" end
	return if o:IsA("Model") then "model" else o.Name
end
local function on(signal, f) table.insert(links, signal:Connect(f)) end
local function tool(name, handle, props)
	local t = Instance.new("Tool") t.Name = name
	for k, v in props or {} do (t :: any)[k] = v end
	if handle ~= false then local h = Instance.new("Part") h.Name = "Handle" h.Size = V(1, 1, 1) h.Parent = t end
	on(t.Equipped, function() say(name .. "+" .. where(t.Parent)) end)
	on(t.Unequipped, function() say(name .. "-" .. where(t.Parent)) end)
	on(t.AncestryChanged, function(_, to) say(name .. ">" .. where(to)) end)
	return t
end
local function watch(o, label)
	on(o.ChildAdded, function(c) if c:IsA("Tool") then say(label .. "a" .. c.Name) end end)
	on(o.ChildRemoved, function(c) if c:IsA("Tool") then say(label .. "r" .. c.Name) end end)
end
local function G(name, fn, seconds)
	T(name, function()
		log = {}
		local char, h, pack = p.Character, p.Character.Humanoid, p:FindFirstChildOfClass("Backpack")
		watch(char, "c") watch(pack, "b") watch(workspace, "w")
		local ok, e = pcall(fn, char, h, pack)
		if not ok then say("E:" .. tostring(e)) end
		task.wait(seconds or 0.2)
		for _, l in links do l:Disconnect() end links = {}
		h:UnequipTools() pack:ClearAllChildren()
		for _, o in { char, workspace } do for _, t in o:GetChildren() do if t:IsA("Tool") then t:Destroy() end end end
		task.wait(0.05)
		return table.concat(log, " ")
	end)
end
local function mark(x) say("|" .. x) end
G("to pack", function(c, h, b) tool("A").Parent = b end)
G("equip", function(c, h, b) local t = tool("A") t.Parent = b task.wait() mark("eq") h:EquipTool(t) mark(where(t.Parent)) end)
G("equip at once", function(c, h, b) local t = tool("A") t.Parent = b h:EquipTool(t) mark(where(t.Parent)) end)
G("equip from nil", function(c, h, b) local t = tool("A") h:EquipTool(t) mark(where(t.Parent)) end)
G("equip from ws", function(c, h, b) local t = tool("A") t.Parent = workspace task.wait() h:EquipTool(t) mark(where(t.Parent)) end)
G("equip second", function(c, h, b) local s, t = tool("A"), tool("B") s.Parent = b t.Parent = b task.wait() h:EquipTool(s) task.wait() mark("2") h:EquipTool(t) mark(where(s.Parent) .. where(t.Parent)) end)
G("equip two at once", function(c, h, b) local s, t = tool("A"), tool("B") s.Parent = b t.Parent = b h:EquipTool(s) h:EquipTool(t) mark(where(s.Parent) .. where(t.Parent)) end)
G("equip again", function(c, h, b) local t = tool("A") t.Parent = b h:EquipTool(t) task.wait() mark("2") h:EquipTool(t) mark(where(t.Parent)) end)
G("unequip", function(c, h, b) local t = tool("A") t.Parent = b h:EquipTool(t) task.wait() mark("un") h:UnequipTools() mark(where(t.Parent)) end)
G("unequip at once", function(c, h, b) local t = tool("A") t.Parent = b h:EquipTool(t) h:UnequipTools() mark(where(t.Parent)) end)
G("unequip none", function(c, h, b) h:UnequipTools() end)
G("to char", function(c, h, b) local t = tool("A") t.Parent = c end)
G("two to char", function(c, h, b) local s, t = tool("A"), tool("B") s.Parent = c t.Parent = c end)
G("two to char apart", function(c, h, b) local s, t = tool("A"), tool("B") s.Parent = c task.wait(0.1) mark("2") t.Parent = c end)
G("two then unequip", function(c, h, b) local s, t = tool("A"), tool("B") s.Parent = c t.Parent = c task.wait(0.1) mark("un") h:UnequipTools() end)
G("two then equip third", function(c, h, b) local s, t, u = tool("A"), tool("B"), tool("C") s.Parent = c t.Parent = c u.Parent = b task.wait(0.1) mark("3") h:EquipTool(u) end)
G("char to pack", function(c, h, b) local t = tool("A") t.Parent = c task.wait(0.1) mark("b") t.Parent = b end)
G("char to ws", function(c, h, b) local t = tool("A", true, { CanBeDropped = false }) t.Parent = c task.wait(0.1) mark("w") t.Parent = workspace end, 0.1)
G("char to nil", function(c, h, b) local t = tool("A") t.Parent = c task.wait(0.1) mark("n") t.Parent = nil end)
G("destroy held", function(c, h, b) local t = tool("A") t.Parent = c task.wait(0.1) mark("d") t:Destroy() end)
G("destroy in pack", function(c, h, b) local t = tool("A") t.Parent = b task.wait(0.1) mark("d") t:Destroy() end)
G("no handle", function(c, h, b) local t = tool("A", false) t.Parent = b task.wait() mark("eq") h:EquipTool(t) mark(where(t.Parent)) end)
G("no handle needed", function(c, h, b) local t = tool("A", false, { RequiresHandle = false }) t.Parent = b task.wait() mark("eq") h:EquipTool(t) mark(where(t.Parent)) end)
G("handle unneeded", function(c, h, b) local t = tool("A", true, { RequiresHandle = false }) t.Parent = c end)
G("handle later", function(c, h, b) local t = tool("A", false) t.Parent = c task.wait(0.1) mark("h") local x = Instance.new("Part") x.Name = "Handle" x.Parent = t end)
G("handle removed", function(c, h, b) local t = tool("A") t.Parent = c task.wait(0.1) mark("h") t.Handle:Destroy() end)
G("handle renamed", function(c, h, b) local t = tool("A") t.Parent = c task.wait(0.1) mark("h") t.Handle.Name = "X" end)
G("handle anchored", function(c, h, b) local t = tool("A") t.Handle.Anchored = true t.Handle.Position = c.RightHand.Position t.Parent = c task.wait(0.1) mark(tostring(t.Handle.Anchored) .. tostring(c.HumanoidRootPart.AssemblyRootPart == t.Handle)) t:Destroy() p:LoadCharacter() end)
G("disabled", function(c, h, b) local t = tool("A", true, { Enabled = false }) t.Parent = b h:EquipTool(t) t:Activate() end)
G("activate", function(c, h, b) local t = tool("A") on(t.Activated, function() say("act") end) on(t.Deactivated, function() say("deact") end) t:Activate() mark("held") t.Parent = c task.wait(0.1) t:Activate() t:Deactivate() t:Deactivate() end)
G("activate in pack", function(c, h, b) local t = tool("A") on(t.Activated, function() say("act") end) t.Parent = b task.wait() t:Activate() end)
G("reparent in equipped", function(c, h, b) local t = tool("A") on(t.Equipped, function() mark("in") t.Parent = b end) t.Parent = c end)
G("destroy in equipped", function(c, h, b) local t = tool("A") on(t.Equipped, function() mark("in") t:Destroy() end) t.Parent = c end)
G("equip other in equipped", function(c, h, b) local s, t = tool("A"), tool("B") t.Parent = b on(s.Equipped, function() mark("in") h:EquipTool(t) end) s.Parent = c end)
G("grip changes", function(c, h, b) local t = tool("A") t.Parent = c task.wait(0.1) t.GripPos = V(1, 2, 3) local g = c:FindFirstChild("RightGrip", true) mark(tostring(g and g.C1.Position)) task.wait() mark(tostring(g and g.C1.Position)) end)
G("grip parts", function(c, h, b) local t = tool("A") t.Parent = c task.wait(0.1) local g = c:FindFirstChild("RightGrip", true) mark(if g then g.Parent.Name .. g.Part0.Name .. g.Part1.Name .. tostring(g.Archivable) .. g.ClassName else "none") end)
G("grip destroyed", function(c, h, b) local t = tool("A") t.Parent = c task.wait(0.1) local g = c:FindFirstChild("RightGrip", true) mark(tostring(g ~= nil)) if g then g:Destroy() end end)
G("hopper of folder", function(c, h, b) local f = Instance.new("Folder") f.Name = "F" local t = tool("A") t.Parent = f f.Parent = b task.wait(0.1) mark(where(t.Parent)) h:EquipTool(t) f:Destroy() end)
G("nested in char", function(c, h, b) local f = Instance.new("Folder") f.Name = "F" local t = tool("A") t.Parent = f f.Parent = c task.wait(0.1) f:Destroy() end)
G("equip clone", function(c, h, b) local t = tool("A") t.Parent = c task.wait(0.1) local k = t:Clone() k.Name = "K" mark("k") k.Parent = c end)
G("sit then equip", function(c, h, b) h.Sit = true task.wait(0.1) local t = tool("A") t.Parent = b h:EquipTool(t) task.wait(0.1) h.Sit = false end, 0.5)
G("massless", function(c, h, b) local t = tool("A") t.Handle.Size = V(4, 4, 4) t.Parent = c task.wait(0.1) mark(tostring(t.Handle.Massless) .. tostring(t.Handle.CanCollide)) end)
G("npc equip", function(c, h, b) local m = Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15) m.Name = "Npc" m.Parent = workspace m:PivotTo(CFrame.new(0, 50, 60)) m.PrimaryPart.Anchored = true watch(m, "m") local s, t = tool("A"), tool("B") s.Parent = workspace t.Parent = workspace m.Humanoid:EquipTool(s) task.wait(0.1) mark("2") m.Humanoid:EquipTool(t) task.wait(0.1) mark("un") m.Humanoid:UnequipTools() task.wait(0.1) mark(where(s.Parent) .. where(t.Parent)) m:Destroy() end)
-- What an Equipped handler can do to the tool while its parent is being set.
local function H(name, fn)
	G("in equipped: " .. name, function(c, h, b)
		local t, x = tool("A"), tool("B")
		x.Parent = b
		on(t.Destroying, function() say("destroying") end)
		on(t.Equipped, function() mark("in") fn(t, x, h, b) mark(where(t.Parent)) end)
		t.Parent = c
		mark(where(t.Parent)) task.wait(0.1)
		mark(where(t.Parent) .. #t:GetChildren()) t.Parent = nil
	end, 0.1)
end
H("to pack", function(t, _, _, b) t.Parent = b end)
H("to nil", function(t) t.Parent = nil end)
H("destroy", function(t) t:Destroy() end)
H("remove", function(t) t:Remove() end)
H("unequip", function(_, _, h) h:UnequipTools() end)
H("equip other", function(_, x, h) h:EquipTool(x) end)
H("no handle", function(t) t.Handle:Destroy() end)
H("handle renamed", function(t) t.Handle.Name = "X" end)
-- What dying, respawning and leaving the Backpack do.
local function spawnCase(name, fn, seconds)
	T(name, function()
		log = {}
		local char, h, pack = p.Character, p.Character.Humanoid, p:FindFirstChildOfClass("Backpack")
		watch(char, "c") watch(pack, "b") watch(workspace, "w")
		on(p.CharacterRemoving, function(c) say("removing:" .. where(c) .. ":" .. where(c.Parent) .. ":" .. where(p.Character)) end)
		on(p.CharacterAdded, function(c) say("added:" .. where(c) .. ":" .. where(c.Parent) .. tostring(c:FindFirstChild("Head") ~= nil) .. tostring(p:FindFirstChildOfClass("Backpack") ~= pack)) end)
		on(p.CharacterAppearanceLoaded, function(c) say("looks:" .. where(c) .. ":" .. where(c.Parent)) end)
		on(p:GetPropertyChangedSignal("Character"), function() say("Character=" .. where(p.Character)) end)
		on(p.ChildAdded, function(c) say("p+" .. c.ClassName) if c:IsA("Backpack") then watch(c, "n") end end)
		on(p.ChildRemoved, function(c) say("p-" .. c.ClassName) end)
		on(h.Died, function() say("died:" .. where(char.Parent)) end)
		on(char.AncestryChanged, function(_, to) say("char>" .. where(to)) end)
		local ok, e = pcall(fn, char, h, pack)
		if not ok then say("E:" .. tostring(e)) end
		task.wait(seconds or 0.3)
		for _, l in links do l:Disconnect() end links = {}
		local now = p.Character and p.Character.Parent and p.Character:FindFirstChildOfClass("Humanoid")
		if not now or now.Health <= 0 or now.Name ~= "Humanoid" or not p.Character:FindFirstChild("HumanoidRootPart") or now.Parent.Name ~= p.Name then p:LoadCharacter() end
		for _, o in { p.StarterGear, game.StarterPack, p:FindFirstChildOfClass("Backpack") } do o:ClearAllChildren() end
		for _, o in { p.Character, workspace } do for _, t in o:GetChildren() do if t:IsA("Tool") then t:Destroy() end end end
		task.wait(0.3)
		return table.concat(log, " ")
	end)
end
spawnCase("load", function() p:LoadCharacter() mark("done") end)
spawnCase("load with pack tool", function(c, h, b) tool("A").Parent = b task.wait() p:LoadCharacter() mark("done") end)
spawnCase("load with held tool", function(c, h, b) tool("A").Parent = c task.wait(0.1) p:LoadCharacter() mark("done") end)
spawnCase("load with starters", function(c, h, b) local s, g = tool("S"), tool("G") s.Parent = game.StarterPack g.Parent = p.StarterGear p:LoadCharacter() mark("done") local names = {} for _, x in p:FindFirstChildOfClass("Backpack"):GetChildren() do table.insert(names, x.Name) end mark(table.concat(names, ",")) end)
spawnCase("starter added late", function(c, h, b) tool("S").Parent = game.StarterPack tool("G").Parent = p.StarterGear task.wait(0.1) mark(tostring(#b:GetChildren())) end)
spawnCase("die", function(c, h, b) h.Health = 0 mark("set") end, 1)
spawnCase("die holding", function(c, h, b) tool("A").Parent = c tool("B").Parent = b task.wait(0.1) mark("die") h.Health = 0 mark("set") end, 1)
spawnCase("die holding undroppable", function(c, h, b) tool("A", true, { CanBeDropped = false }).Parent = c task.wait(0.1) mark("die") h.Health = 0 end, 1)
spawnCase("equip dead", function(c, h, b) local t = tool("A") t.Parent = b h.Health = 0 task.wait(0.1) mark("eq") h:EquipTool(t) mark(where(t.Parent)) end, 0.5)
spawnCase("destroy character", function(c, h, b) tool("A").Parent = b c:Destroy() mark(where(p.Character)) end, 0.5)
spawnCase("character out of tree", function(c, h, b) c.Parent = nil mark(where(p.Character)) end, 0.5)
spawnCase("character nil", function(c, h, b) p.Character = nil mark(where(c.Parent)) end, 0.5)
spawnCase("other character", function(c, h, b) local m = Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15) m.Parent = workspace p.Character = m mark(where(c.Parent)) task.wait(0.1) tool("A").Parent = b m.Humanoid:EquipTool(b.A) task.wait(0.1) mark("load") p:LoadCharacter() end, 0.5)
spawnCase("load twice", function(c, h, b) p:LoadCharacter() mark("1") p:LoadCharacter() mark("2") end, 0.5)
spawnCase("load spawned twice", function(c, h, b) task.spawn(function() p:LoadCharacter() mark("1") end) mark("m") p:LoadCharacter() mark("2") end, 0.5)
spawnCase("head gone", function(c, h, b) c.Head:Destroy() mark(tostring(h.Health)) end, 0.5)
spawnCase("root gone", function(c, h, b) c.HumanoidRootPart:Destroy() mark(tostring(h.Health)) end, 0.5)
spawnCase("humanoid gone", function(c, h, b) h:Destroy() mark(tostring(p.Character ~= nil)) local x = Instance.new("Humanoid") x.Name = "New" x.Parent = c end, 0.5)
spawnCase("respawn by itself", function(c, h, b) local was = Players.RespawnTime Players.RespawnTime = 1 h.Health = 0 local t = os.clock() p.CharacterAdded:Wait() mark(string.format("%.0f", os.clock() - t)) Players.RespawnTime = was end, 0.3)
spawnCase("die then load", function(c, h, b) local was = Players.RespawnTime Players.RespawnTime = 1 h.Health = 0 task.wait(0.3) p:LoadCharacter() mark("loaded") task.wait(1.2) Players.RespawnTime = was end, 0.3)
