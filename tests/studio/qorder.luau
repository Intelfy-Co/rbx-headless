-- The order in which the overlap queries list parts.
local V, base, X = Vector3.new, Vector3.new(0, 1024, 0), Vector3.new(8, 0, 0)
local folder = Instance.new("Folder")
folder.Parent = workspace
local params = OverlapParams.new()
params.FilterType = Enum.RaycastFilterType.Include
params.FilterDescendantsInstances = { folder }
local free = false
local function part(name, at, size, parent)
	local p = Instance.new("Part")
	p.Anchored, p.CanCollide, p.Size, p.Position, p.Name = not free, false, size or V(1, 1, 1), base + at, name
	p.Parent = parent or folder
	return p
end
local function names(list)
	for i, p in list do list[i] = p.Name end
	return table.concat(list, " ")
end
local function ask(at, size) return names(workspace:GetPartBoundsInBox(CFrame.new(base + (at or V(0, 0, 0))), size or V(1900, 1900, 1900), params)) end
local function clear() folder:ClearAllChildren() ask() end
local function shuffled(seed, list) Random.new(seed):Shuffle(list) return list end
-- cells
for _, c in { { "2x2x2 of 8", 8, 2, 2, 2 }, { "4x4x4 of 8", 8, 4, 4, 4 }, { "4x2x4 of 32", 32, 4, 2, 4 }, { "4x2x4 of 128", 128, 4, 2, 4 }, { "4x2x4 of 256", 256, 4, 2, 4 } } do
	local name, cell, nx, ny, nz = table.unpack(c)
	clear()
	local list = {}
	for x = 0, nx - 1 do for y = 0, ny - 1 do for z = 0, nz - 1 do table.insert(list, { `{x}{y}{z}`, V(x - nx / 2 + .5, y - ny / 2 + .5, z - nz / 2 + .5) * cell }) end end end
	for _, l in shuffled(cell, list) do part(l[1], l[2]) end
	P(name, ask())
end
-- sizes: marks stand at the start of each larger block round the cell of the part's lower corner
for _, s in { V(20.5, 20.5, 20.5), V(20.6, 20.6, 20.6), V(57.6, 57.6, 57.6), V(57.7, 57.7, 57.7), V(131.9, 131.9, 131.9), V(132, 132, 132), V(280.4, 280.4, 280.4), V(280.5, 280.5, 280.5), V(577.5, 577.5, 577.5), V(577.6, 577.6, 577.6),
	V(148.6, 1, 1), V(148.8, 1, 1), V(1, 1, 148.8), V(37.9, 1, 37.9), V(38.1, 1, 38.1), V(6, 30, 30), V(7.5, 30, 30) } do
	clear()
	for i, c in { 0, 128, 192, 224, 240 } do part(tostring(256 / 2 ^ (i - 1)), V(c + 1, c + 1, c + 1)) end
	part("P", V(249, 249, 249) + s / 2, s)
	P(`size {s}`, ask())
end
for _, s in { 16, 16.2 } do
	clear()
	for i, c in { 0, 128, 192, 224, 240 } do part(tostring(256 / 2 ^ (i - 1)), V(c + 1, c + 1, c + 1)) end
	part("P", V(270, 270, 270), V(s, s, s)).Orientation = V(0, 45, 0)
	P(`turned {s}`, ask())
end
for _, x in { 8, 8.29, 8.31, 8.5 } do
	clear() part("late", V(9.5, 1, 1)) part("early", V(1, 1, 1)) part("t", V(x + .5, 1, 1))
	P(`edge {x}`, ask())
end
clear() for i = 1, 5 do part("L" .. i, V(20, 2, 2), V(39, 1, 1)) end part("x", V(20, 2, 2)) part("y", V(28, 2, 2))
P("long", ask()) folder.L2:Destroy()
for _, x in { 0, 7.9, 8, 8.1, 16, 24, 32 } do P(`long from {x}`, ask(V(x + 100, 0, 0), V(200, 200, 200))) end
folder.L4.Position += X
for _, x in { -8, 8.1, 16.1, 24.1, 32.1, 40.1 } do P(`moved from {x}`, ask(V(x + 100, 0, 0), V(200, 200, 200))) end
-- coming and going
local function set()
	clear()
	local t = {}
	for i = 1, 6 do
		t[i] = part(tostring(i), V(i * .7 + .8, 2, 2))
		if i <= 4 then local n = ("abcd"):sub(i, i) t[n] = part(n, V(i * .7 + 9, 2, 2)) end
	end
	ask()
	return t
end
for _, loose in { false, true } do
	free = loose
	local function case(name, fn) local t = set() fn(t) P(`{name}{if loose then ", loose" else ""}`, ask()) end
	case("start", function() end)
	case("2 destroyed", function(t) t[2]:Destroy() end)
	case("2 destroyed, N", function(t) t[2]:Destroy() ask() part("N", V(3, 2, 2)) end)
	case("2 over", function(t) t[2].Position += X end)
	case("2 over, back", function(t) t[2].Position += X ask() t[2].Position -= X end)
	case("4, 2 over", function(t) t[4].Position += X t[2].Position += X end)
	case("N made, 2 over", function(t) part("N", V(12, 2, 2)) t[2].Position += X end)
	case("2 grown", function(t) t[2].Size = V(25, 25, 25) end)
	case("2 a bit", function(t) t[2].Size = V(2, 2, 2) end)
	case("2 over, 3 destroyed", function(t) t[2].Position += X t[3]:Destroy() end)
	case("3 destroyed, 2 over", function(t) t[3]:Destroy() t[2].Position += X end)
	case("2, 1, 5 change", function(t) for _, i in { 2, 1, 5 } do t[i].Anchored = loose end end)
	case("some change, some move", function(t) t[6].Anchored = loose t[2].Position += X t[6].Position += X t.b.Anchored = loose end)
	case("welded", function(t) for i = 1, 2 do local w = Instance.new("WeldConstraint") w.Part0, w.Part1, w.Parent = t[i], t[i + 1], t[1] end end)
end
free = false
clear()
do
	local s, w = part("s1", V(1, 2, 2)), nil
	free = true w = part("w1", V(2, 2, 2)) part("free", V(3, 2, 2)) free = false part("s2", V(4, 2, 2))
	local c = Instance.new("WeldConstraint") c.Part0, c.Part1, c.Parent = s, w, s
	P("held by an anchored part", ask())
end
-- a tree
clear()
do
	local m = Instance.new("Model")
	local a, b, f = part("a", V(2, 2, 2), nil, m), part("b", V(2, 2, 2), nil, m), Instance.new("Folder", m)
	part("a1", V(2, 2, 2), nil, a) part("b1", V(2, 2, 2), nil, b) part("c1", V(2, 2, 2), nil, f) part("d", V(2, 2, 2), nil, m) part("a2", V(2, 2, 2), nil, a)
	m.Parent = folder P("tree", ask())
	local c = m:Clone() m:Destroy() c.Parent = folder P("clone", ask())
	c.Parent = nil c.Parent = folder P("out and in", ask())
	c.Parent = nil ask() c.Parent = folder P("out, asked, in", ask())
	part("e", V(2, 2, 2)) part("e1", V(2, 2, 2), nil, folder.e) P("one after another", ask())
end
-- the queries, and how they stop
clear()
local r = Random.new(5)
for i = 1, 60 do part(tostring(i), V(r:NextNumber(-60, 60), r:NextNumber(-30, 30), r:NextNumber(-60, 60)), if i % 5 == 0 then V(12, 40, 40) elseif i % 3 == 0 then V(2, 18, 9) else V(2, 2, 2)) end
P("box", ask())
P("turned box", names(workspace:GetPartBoundsInBox(CFrame.new(base) * CFrame.Angles(.3, .5, 0), V(60, 40, 90), params)))
P("small box", ask(V(20, 5, -10), V(50, 30, 40)))
P("radius", names(workspace:GetPartBoundsInRadius(base + V(10, 0, 10), 40, params)))
do local p = part("probe", V(5, 0, 5), V(60, 60, 60)) p.Parent = workspace P("in part", names(workspace:GetPartsInPart(p, params))) p:Destroy() end
params.MaxParts = 9 P("nine at most", ask()) params.MaxParts = 0
-- a long mix
for i = 1, 6 do
	for _ = 1, 25 do
		local list = folder:GetChildren()
		table.sort(list, function(a, b) return tonumber(a.Name) < tonumber(b.Name) end)
		local p, what = list[r:NextInteger(1, #list)], r:NextInteger(1, 5)
		if what == 1 then p:Destroy()
		elseif what == 2 then p.Position += V(r:NextNumber(-20, 20), r:NextNumber(-20, 20), r:NextNumber(-20, 20))
		elseif what == 3 then p.Anchored = not p.Anchored
		elseif what == 4 then p.Size = V(r:NextNumber(1, 40), r:NextNumber(1, 20), r:NextNumber(1, 20))
		else part(tostring(100 * i + _), V(r:NextNumber(-60, 60), r:NextNumber(-30, 30), r:NextNumber(-60, 60)), V(3, 6, 3)) end
		if r:NextInteger(1, 4) == 1 then ask(V(0, 0, 0), V(1, 1, 1)) end
	end
	P(`mix {i}`, ask(V(r:NextNumber(-20, 20), 0, 0), V(90, 50, 90)))
end
folder:Destroy()
