-- What falls out of the world, a model whose PrimaryPart leaves it, old characters, and
-- tools and hats that are picked up.
local Players, RunService = game:GetService("Players"), game:GetService("RunService")
for _, o in workspace:GetChildren() do if o:IsA("SpawnLocation") then o:Destroy() end end
local floor = Instance.new("SpawnLocation") floor.Size = V(4, 2, 4) floor.Position = V(0, -1, 0) floor.Anchored = true floor.Duration = 0 floor.Parent = workspace
local ground = Instance.new("Part") ground.Name = "Ground" ground.Size = V(200, 2, 200) ground.Position = V(0, -1, 0) ground.Anchored = true ground.Parent = workspace
local p = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
if not p.Character then p.CharacterAdded:Wait() end
Players.RespawnTime = 1
task.wait(0.5)
local log, links = {}, {}
local function say(x) table.insert(log, x) end
local function on(signal, f) table.insert(links, signal:Connect(f)) end
local function follow(o)
	on(o.Destroying, function() say(o.Name .. " destroying") end)
	on(o.AncestryChanged, function(c, to) say(o.Name .. ":" .. c.Name .. ">" .. tostring(to)) end)
	on(o.ChildRemoved, function(c) say(o.Name .. "-" .. c.Name) end)
end
local function L(name, fn, seconds)
	T(name, function()
		log = {}
		local made = table.pack(fn())
		task.wait(seconds or 0.4)
		for _, l in links do l:Disconnect() end links = {}
		for i = 1, made.n do
			local o = made[i]
			say("|" .. o.Name .. " in " .. tostring(o.Parent) .. " with " .. #o:GetChildren() .. " " .. tostring(pcall(function() o.Parent = game.ReplicatedStorage end)))
			o:Destroy()
		end
		return (table.concat(log, "; "):gsub(p.Name, "ME"))
	end)
end
local function block(name, parent, at) local q = Instance.new("Part") q.Name = name q.Size = V(2, 2, 2) q.Position = at or V(0, -495, 300) q.Parent = parent return q end
local function group(class, name, parent) local m = Instance.new(class) m.Name = name m.Parent = parent or workspace follow(m) return m end
L("lone part", function() local a = block("A", workspace) follow(a) return a end)
L("model", function() local m = group("Model", "M") follow(block("A", m)) return m end)
L("model of two", function() local m = group("Model", "M") block("A", m) block("B", m, V(20, -485, 300)) return m end, 0.6)
L("model with a folder", function() local m = group("Model", "M") block("A", m) Instance.new("Folder").Parent = m return m end)
L("model with a humanoid", function() local m = group("Model", "M") block("A", m) Instance.new("Humanoid").Parent = m return m end)
L("nested", function() local o = group("Model", "O") local m = group("Model", "M", o) block("A", m) return m, o end)
L("folder", function() local m = group("Folder", "F") block("A", m) return m end)
L("part with an anchored part in it", function() local m = group("Model", "M") local a = block("A", m) local b = block("B", a, V(30, 10, 300)) b.Anchored = true return b end)
L("tool", function() local m = group("Tool", "T") block("Handle", m) return m end)
L("accessory", function() local m = group("Accessory", "H") block("Handle", m) return m end)
L("anchored below", function() local a = block("A", nil, V(0, -600, 300)) a.Anchored = true a.Parent = workspace follow(a) return a end)
L("let go below", function() local a = block("A", nil, V(0, -600, 300)) a.Anchored = true a.Parent = workspace follow(a) task.wait() a.Anchored = false return a end)

-- The PrimaryPart.
local function M(name, fn)
	T("primary: " .. name, function()
		log = {}
		local w, m = Instance.new("Model"), Instance.new("Model") w.Name, m.Name = "W", "M" w.Parent = workspace
		local a, b = block("A", m, V(5, 6, 7)), block("B", m, V(15, 6, 7)) a.Anchored = true b.Anchored = true a.PivotOffset = CFrame.new(1, 0, 0)
		m.PrimaryPart = a m.Parent = w w.PrimaryPart = a
		for _, o in { m, w } do
			on(o.Changed, function(k) say(o.Name .. "." .. k .. (if k == "WorldPivot" then `({o.WorldPivot.Position})` else "")) end)
			on(o.ChildRemoved, function(c) say(o.Name .. "-" .. c.Name .. tostring(o.PrimaryPart)) end)
			on(o.DescendantRemoving, function(c) say(o.Name .. "~" .. c.Name .. tostring(o.PrimaryPart)) end)
		end
		on(a.AncestryChanged, function() say("A^") end)
		fn(m, a, w, b)
		say("|" .. tostring(m.PrimaryPart) .. tostring(w.PrimaryPart) .. " " .. tostring(m:GetPivot().Position))
		for _, l in links do l:Disconnect() end links = {}
		w:Destroy() m:Destroy()
		return table.concat(log, "; ")
	end)
end
M("out", function(m, a) a.Parent = nil end)
M("out and back", function(m, a) a.Parent = nil a.Parent = m end)
M("up", function(m, a, w) a.Parent = w end)
M("deeper", function(m, a) local f = Instance.new("Folder") f.Parent = m a.Parent = f end)
M("destroyed", function(m, a) a:Destroy() end)
M("cleared", function(m) m:ClearAllChildren() end)
M("model out", function(m) m.Parent = nil end)
M("model destroyed", function(m) m:Destroy() end)
M("set nil", function(m) m.PrimaryPart = nil end)
M("set another", function(m, a, w, b) m.PrimaryPart = b end)
M("set an outsider", function(m) m.PrimaryPart = workspace.Ground end)
M("folder out", function(m, a) local f = Instance.new("Folder") f.Parent = m a.Parent = f f.Parent = nil end)
M("clone", function(m, a) local c = m:Clone() say(tostring(c.PrimaryPart == c:FindFirstChild("A"))) a.Parent = nil say(tostring(m:Clone().PrimaryPart)) end)

-- The character before, in frames to the nearest 20.
local function O(name, fn, seconds)
	T("before: " .. name, function()
		p:LoadCharacter() task.wait(0.3)
		log = {}
		local c, h, frames = p.Character, p.Character.Humanoid, 0
		local function say(what) table.insert(log, what .. "@" .. math.floor(frames / 20 + 0.5) * 20) end
		on(RunService.Heartbeat, function() frames += 1 end)
		on(c.Destroying, function() say("destroying") end)
		on(c.AncestryChanged, function(_, to) say(if to then "in" else "out") end)
		on(p.CharacterAdded, function() say("new") end)
		on(h.Died, function() say("died") end)
		fn(c, h) task.wait(seconds or 1.5)
		for _, l in links do l:Disconnect() end links = {}
		local kept = #c:GetChildren() > 0
		return table.concat(log, "; ") .. " " .. tostring(kept) .. tostring((pcall(function() c.Parent = game.ReplicatedStorage end)))
	end)
end
O("loaded", function() p:LoadCharacter() end)
O("died", function(_, h) h.Health = 0 end, 2.6)
O("died and loaded", function(_, h) h.Health = 0 task.wait(0.1) p:LoadCharacter() end)
O("died and set nil", function(_, h) h.Health = 0 task.wait(0.1) p.Character = nil end)
O("died and taken out", function(c, h) h.Health = 0 task.wait(0.1) c.Parent = nil end, 2.6)
O("set nil", function() p.Character = nil end)
O("destroyed", function(c) c:Destroy() end)

-- Health is put back to 0 once dead, at the next step.
T("health of the dead", function()
	p:LoadCharacter() task.wait(0.3)
	log = {}
	local h = p.Character.Humanoid
	on(h.Died, function() say("died" .. h.Health) end)
	on(h.HealthChanged, function(x) say("health" .. x) end)
	on(h.StateChanged, function(a, b) say(a.Name .. ">" .. b.Name) end)
	for _, x in { 0, 50, 0, -5, 30, 100 } do say("=" .. x) h.Health = x task.wait(0.1) say(h:GetState().Name) end
	for _, l in links do l:Disconnect() end links = {}
	return table.concat(log, " ")
end)
T("health comes back", function()
	p:LoadCharacter() task.wait(0.3)
	log = {}
	local h, frames = p.Character.Humanoid, 0
	on(RunService.Heartbeat, function() frames += 1 end)
	on(h.HealthChanged, function(x) say(string.format("%.0f@%.0f", x, frames / 10)) end)
	h.Health = 50 task.wait(2.5)
	for _, l in links do l:Disconnect() end links = {}
	return table.concat(log, " ")
end)

-- What lies in reach is picked up.
local function K(name, fn, seconds)
	T("pick up: " .. name, function()
		p:LoadCharacter() task.wait(0.5)
		local c = p.Character
		local o = fn(c, c.HumanoidRootPart, p.Backpack)
		local frames, limit = 0, (seconds or 1) * 60
		while o.Parent ~= c and frames < limit do task.wait() frames += 1 end
		local where = o.Parent
		local answer = (if where == c then "worn" elseif where then where.ClassName else "nil") .. " " .. (if frames < limit then math.ceil(frames / 20) * 20 else "-")
		local held = {} for _, x in c:GetChildren() do if x:IsA("Tool") then table.insert(held, x.Name) end end
		answer ..= " held " .. table.concat(held, ",") .. " pack " .. #p.Backpack:GetChildren()
		o:Destroy()
		return answer
	end)
end
local function lay(class, at, anchored) local t = Instance.new(class) t.Name = "Lying" local h = Instance.new("Part") h.Name = "Handle" h.Size = V(1, 1, 1) h.Position = at h.Anchored = anchored == true h.Parent = t return t end
K("at the hand", function(c) local t = lay("Tool", c.RightHand.Position) t.Parent = workspace return t end)
K("anchored", function(_, r) local t = lay("Tool", r.Position, true) t.Parent = workspace return t end)
K("moved in", function(_, r) local t = lay("Tool", r.Position + V(20, 0, 0)) t.Parent = workspace task.wait(0.2) t.Handle.Position = r.Position return t end)
K("out of the pack", function(_, r, b) local t = lay("Tool", r.Position) t.Parent = b task.wait(0.2) t.Parent = workspace t.Handle.Position = r.Position return t end)
K("while holding one", function(c, r) local a = lay("Tool", r.Position) a.Name = "Held" a.Parent = c task.wait(0.2) local t = lay("Tool", r.Position) t.Parent = workspace return t end)
K("while dead", function(c, r) c.Humanoid.Health = 0 task.wait(0.1) local t = lay("Tool", r.Position) t.Parent = workspace return t end, 0.5)
K("no touch", function(_, r) local t = lay("Tool", r.Position) t.Handle.CanTouch = false t.Parent = workspace return t end, 0.5)
