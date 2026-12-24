-- A random world and random changes to it, seeded by the place.
local Players, RS = game:GetService("Players"), game:GetService("ReplicatedStorage")
Players.CharacterAutoLoads = false
workspace.Gravity = 0
local ask = Instance.new("RemoteFunction") ask.Name = "Ask"
local ready = Instance.new("RemoteEvent") ready.Name = "Ready"
Instance.new("RemoteEvent", RS).Name = "Say"
local R = Random.new(SEED)
local V = Vector3.new
local function int(a, b) return R:NextInteger(a, b) end
local function pick(t) return t[int(1, #t)] end
local origin = V(0, 200, -4096)
local function spot(w) return origin + V(R:NextNumber(-w, w), R:NextNumber(-w, w) / 3, R:NextNumber(-w, w)) end
local new = function(class, name, parent, props) local o = Instance.new(class) o.Name = name for k, v in props or {} do o[k] = v end o.Parent = parent return o end
new("Folder", "Start", workspace) new("Folder", "Refs", workspace)
local box = new("Folder", "Box", nil)
local count, parts, boxes, atoms = 0, {}, { box }, {}
local function name(s) count += 1 return s .. count end
local function part(parent, at)
	local big = int(1, 8) == 1
	local size = if big then V(R:NextNumber(20, 300), R:NextNumber(4, 80), R:NextNumber(20, 300)) else V(R:NextNumber(1, 20), R:NextNumber(1, 20), R:NextNumber(1, 20))
	local loose = int(1, 3) == 1
	local p = new("Part", name(if loose then "l" else "p"), nil, { Anchored = not loose, CanCollide = false, Size = size, CFrame = CFrame.new(at or spot(700)) * (if int(1, 2) == 1 then CFrame.Angles(R:NextNumber(0, 6), R:NextNumber(0, 6), 0) else CFrame.identity) })
	p.Parent = parent
	table.insert(parts, p)
	if int(1, 4) == 1 then new("StringValue", name("v"), p) end
	return p
end
local MODES = { "Default", "Default", "Default", "Atomic", "Persistent" }
local function container()
	local parent = pick(boxes)
	if int(1, 3) == 1 then local f = new("Folder", name("f"), parent) table.insert(boxes, f) return f end
	local mode = pick(MODES)
	local m = new("Model", name("m"), nil, { ModelStreamingMode = Enum.ModelStreamingMode[mode] }) m.Parent = parent if mode == "Default" then table.insert(boxes, m) else table.insert(atoms, m) end return m
end
for i = 1, 14 do container() end
for i = 1, 90 do
	local parent = pick(boxes)
	if int(1, 7) == 1 and #parts > 0 then parent = pick(parts) elseif int(1, 6) == 1 and #atoms > 0 then parent = pick(atoms) end
	part(parent)
end
local function link(a, b)
	local home = pick({ a, a, b, box, pick(parts) })
	local kind = int(1, 4)
	if kind == 1 then new("WeldConstraint", name("w"), home, { Part0 = a, Part1 = b })
	elseif kind == 2 then new("RopeConstraint", name("r"), home, { Attachment0 = new("Attachment", "at", a), Attachment1 = new("Attachment", "at", b), Length = 9000 })
	elseif kind == 3 then new("NoCollisionConstraint", name("n"), home, { Part0 = a, Part1 = b })
	else new("AlignOrientation", name("a"), home, { Attachment0 = new("Attachment", "at", a), Attachment1 = new("Attachment", "at", b), Enabled = false }) end
end
-- Each part is linked at most once, so that which joint holds an assembly is no question.
local linked = {}
for i = 1, 16 do local a, b = pick(parts), pick(parts) if a ~= b and not linked[a] and not linked[b] then linked[a], linked[b] = true, true link(a, b) end end
box.Parent = workspace
local focus = new("Part", "Focus", workspace, { Anchored = true, Position = origin })
ask.Parent = RS
ready.Parent = RS
local player = ready.OnServerEvent:Wait()
local step = 0
local function show(what) step += 1 P(step .. " " .. what, ask:InvokeClient(player, "tree", "Box")) end
player.ReplicationFocus = focus task.wait(1.5)
show("start")
for i = 1, 45 do
	local k = int(1, 13)
	local p = pick(parts)
	if k <= 4 then
		local by = V(R:NextNumber(-110, 110), R:NextNumber(-50, 50), R:NextNumber(-110, 110))
		focus.Position += by show("steps")
	elseif k <= 6 then
		focus.Position = spot(700) show("jumps") if int(1, 2) == 1 then task.wait(5.3) show("later") end
	elseif k == 7 then
		focus.Position += V(R:NextNumber(-60, 60), 0, R:NextNumber(-60, 60)) show("walks")
	elseif k == 8 then
		local at = spot(700) task.spawn(function() player:RequestStreamAroundAsync(at) end) task.wait(0.3) show("asks") if int(1, 2) == 1 then task.wait(5.3) show("later") end
	elseif k == 9 then
		if p.Parent then p.Position = spot(400) end show("moves " .. p.Name)
	elseif k == 10 then
		local to = pick(boxes) if p.Parent and to.Parent then p.Parent = to end show("puts " .. p.Name)
	elseif k == 11 then
		if p.Parent then p:Destroy() end show("destroys " .. p.Name)
	elseif k == 12 then
		local q = part(pick(boxes)) show("makes " .. q.Name)
	else
		p.Size = V(R:NextNumber(1, 200), 5, R:NextNumber(1, 200)) show("sizes " .. p.Name)
	end
end
