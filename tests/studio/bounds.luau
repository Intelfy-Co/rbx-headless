-- Which regions a part, a mechanism or an atomic model counts as touching.
local Players, RS = game:GetService("Players"), game:GetService("ReplicatedStorage")
Players.CharacterAutoLoads = false
workspace.Gravity = 0
local ask = Instance.new("RemoteFunction") ask.Name = "Ask"
local ready = Instance.new("RemoteEvent") ready.Name = "Ready"
Instance.new("RemoteEvent", RS).Name = "Say"
local V = Vector3.new
local function at(x, y, z) return V(x + 0.5, y + 8.5, z + 0.5) * 64 end
local function make(class, name, parent, props) local o = Instance.new(class) o.Name = name for k, v in props or {} do o[k] = v end o.Parent = parent return o end
make("Folder", "Start", workspace) make("Folder", "Refs", workspace)
local box = make("Folder", "Box", workspace)
local function part(name, loose, pos, size, parent) return make("Part", name, parent or box, { Anchored = not loose, CanCollide = false, Size = size or V(2, 2, 2), Position = pos }) end
local function weld(a, b) make("WeldConstraint", "w", a, { Part0 = a, Part1 = b }) end
local function rope(a, b) make("RopeConstraint", "r", a, { Attachment0 = make("Attachment", "at", a), Attachment1 = make("Attachment", "at", b), Length = 9000 }) end
local long = V(4, 4, 600)
-- Size changes while held (x 6, seen from 3) and while out (x 12).
local G = {}
for _, k in { "In", "Out" } do
	local x = k == "In" and 6 or 12
	G["grow" .. k] = part("grow" .. k, true, at(x, 0, 0))
	G["growW" .. k] = part("growW" .. k, true, at(x, 0, 0)) weld(G["growW" .. k], part("growWmate" .. k, true, at(x, 0, 0)))
	G["shrinkW" .. k] = part("shrinkW" .. k, true, at(x, 0, 0), long) weld(G["shrinkW" .. k], part("shrinkWmate" .. k, true, at(x, 0, 0)))
end
-- How large one may be. c: centred in a region, b: on its edge in 1, 2 or 3 axes.
for _, L in { 1200, 1270, 1290, 1300, 1330, 1340, 1350, 1360, 1400, 1700, 2000 } do
	for k = 0, 3 do
		part("L" .. L .. "e" .. k, true, at(6, 0, 0) + V(k > 0 and 32 or 0, k > 1 and 32 or 0, k > 2 and 32 or 0), V(4, 4, L))
	end
	part("Lx" .. L, true, at(0, 0, 0) + V(0, 0, L / 2 - 100), V(4, 4, L))
end
local function chain(name, x, zs, size) local last for i, z in zs do local p = part(name .. "_" .. i, true, at(x, 0, 0) + V(0, 0, z), size) if last then weld(last, p) end last = p end end
chain("mid", 0, { -900, 0, 900 }) chain("mid5", 5, { -900, 0, 900 }) chain("midl", 6, { -900, 0, 900 }, long) chain("end6", 6, { 0, 1800 }, long) chain("end3", 3, { 0, 1800 }, long)
for x = 6, 12 do
	chain("skew" .. x, x, { 0, 10, 20, 30, 600 })
	chain("fat" .. x, x, { -210, 210 }, V(100, 100, 100))
	chain("fatter" .. x, x, { -200, 200 }, V(30, 30, 30))
end
local function held(name, ps, how) local c = part(name .. "C", false, at(10, 0, 0)) local a, b = part(name .. "A", true, ps[1]), part(name .. "B", true, ps[2]) weld(a, c) if how == "both" then weld(b, c) else weld(a, b) end end
local o = at(0, 0, 0)
held("spanboth", { o - V(0, 0, 300), o + V(0, 0, 300) }, "both") held("spanone", { o - V(0, 0, 300), o + V(0, 0, 300) }, "one")
held("tip", { o, o + V(0, 0, 300) }, "both") held("tipone", { o + V(0, 0, 300), o }, "one")
held("side", { at(5, 0, 0) - V(0, 0, 300), at(5, 0, 0) + V(0, 0, 300) }, "both") held("diag", { o + V(-300, 0, 300), o + V(300, 0, -300) }, "both")
for _, x in { 5, 6, 7, 8, 9, 10, 11 } do
	local c = at(x, 0, 0)
	weld(part("weld" .. x, true, c - V(0, 0, 300)), part("weldB" .. x, true, c + V(0, 0, 300)))
	rope(part("rope" .. x, true, c - V(0, 0, 300)), part("ropeB" .. x, true, c + V(0, 0, 300)))
	weld(part("heavy" .. x, true, c - V(0, 0, 300), V(30, 30, 30)), part("heavyB" .. x, true, c + V(0, 0, 300)))
	weld(part("held" .. x, true, c, long), part("heldB" .. x, false, c + V(0, 0, 1)))
	weld(part("heldfar" .. x, true, c - V(0, 0, 300)), part("heldfarB" .. x, false, c + V(0, 0, 300)))
	local a, b, d = part("tri" .. x, true, c - V(0, 0, 300)), part("triB" .. x, true, c), part("triC" .. x, true, c + V(0, 0, 100)) weld(a, b) weld(b, d)
	local m = make("Model", "at" .. x, box, { ModelStreamingMode = Enum.ModelStreamingMode.Atomic }) part("a", true, c, long, m) part("b", false, c, nil, m)
	local m = make("Model", "atA" .. x, box, { ModelStreamingMode = Enum.ModelStreamingMode.Atomic }) part("a", false, c, long, m) part("b", false, c, nil, m)
	local m = make("Model", "atW" .. x, box, { ModelStreamingMode = Enum.ModelStreamingMode.Atomic }) weld(part("a", true, c - V(0, 0, 300), nil, m), part("b", true, c + V(0, 0, 300), nil, m))
	part("one" .. x, true, c, long) part("oneA" .. x, false, c, long)
end
weld(part("w1400", true, at(0, 0, 0) - V(0, 0, 700)), part("wB1400", true, at(0, 0, 0) + V(0, 0, 700)))
weld(part("w2000", true, at(0, 0, 0) - V(0, 0, 1000)), part("wB2000", true, at(0, 0, 0) + V(0, 0, 1000)))
do
local old = part
local function part(name, parent, loose, x, y, z) return old(name, loose, at(x, y, z), nil, parent) end
-- Either side of the focus; beside it (box out of reach, sphere not); across a corner.
local SPOTS = { through = { { -7, 0, 0 }, { 7, 0, 0 } }, beside = { { 5, 0, -12 }, { 5, 0, 12 } }, corner = { { 6, 0, -1 }, { -1, 0, 6 } }, corner2 = { { 8, 0, -4 }, { -4, 0, 8 } }, off = { { 5, 0, -12 }, { 14, 0, 12 } } }
for spot, s in SPOTS do
	local f = make("Folder", spot, box)
	local function two(name, la, lb, parent) return part(name .. "A", parent or f, la, unpack(s[1])), part(name .. "B", parent or f, lb, unpack(s[2])) end
	rope(two("ropeLL", true, true)) rope(two("ropeLA", true, false)) weld(two("weldLL", true, true)) weld(two("weldLA", true, false)) weld(two("weldAL", false, true))
	for _, mode in { "Default", "Atomic" } do for _, l in { "AA", "LL", "LA" } do
		two(mode .. l, l ~= "AA", l == "LL", make("Model", mode .. l, f, { ModelStreamingMode = Enum.ModelStreamingMode[mode] }))
	end end
	local a, b = two("three", true, true) local c = part("threeC", f, true, 0, 0, 20) rope(a, b) rope(b, c)
	local m = make("Model", "AtomicOut", f, { ModelStreamingMode = Enum.ModelStreamingMode.Atomic }) local i = part("in", m, true, unpack(s[1])) rope(i, part("out", f, true, unpack(s[2])))
	local under = part("under", f, false, unpack(s[1])) part("child", under, false, unpack(s[2]))
end
end
local focus = make("Part", "Focus", workspace, { Anchored = true, Position = at(3, 0, 0) })
ask.Parent = RS
ready.Parent = RS
local player = ready.OnServerEvent:Wait()
local function show(what) P(what, ask:InvokeClient(player, "tree", "Box")) end
player.ReplicationFocus = focus task.wait(1.5) show("start")
for n, p in G do p.Size = if n:sub(1, 4) == "grow" then long else V(2, 2, 2) end task.wait(0.5) show("sized")
local function go(what, x, z, w) focus.Position = at(x, 0, z) task.wait(w or 0.5) show(what) end
focus.Position = at(3, 0, 60) task.wait(6)
for _, x in { 0, 1, 2, 3, 4, 5, 6, 8, 9 } do go("at " .. x, x, 0) end
go("at one end", 0, -11, 6) go("at the other", 0, 11, 6) go("between", 0, 0, 6)
