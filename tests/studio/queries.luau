-- What the settings of a cast or an overlap query take, what the queries say about odd
-- arguments, and what rays, balls and blocks hit on every flat or round shape. A block
-- that lands on a face touches it all over: which point it gives is left out.
local function n(v) return if v ~= v then "nan" elseif math.abs(v) < 5e-4 then "0" else string.format("%.3f", v) end
local function show(v)
	local t = typeof(v)
	if t == "table" then
		local s = {}
		for k, x in v do table.insert(s, `{k}={if typeof(x) == "Instance" then x.Name else tostring(x)}`) end
		table.sort(s)
		return "{" .. table.concat(s, ",") .. "}"
	elseif t == "number" then return string.format("%.6g", v)
	elseif t == "RaycastResult" then return `{v.Instance.Name} at {n(v.Position.X)},{n(v.Position.Y)},{n(v.Position.Z)} normal {n(v.Normal.X)},{n(v.Normal.Y)},{n(v.Normal.Z)} after {n(v.Distance)}` end
	return t .. ":" .. tostring(v)
end
local function ask(f, ...)
	local ok, r = pcall(f, ...)
	return if ok then show(r) else "!" .. string.gsub(tostring(r), "^[%w%._]*:%d+: ", "")
end
local function P(name, answer) table.insert(out, `{name} = {answer}`) end
local VALS = {
	{ "nil", nil }, { "str", "x" }, { "digit", "0.02" }, { "empty", "" }, { "num", 1.5 }, { "neg", -1 }, { "small", 0.02 }, { "tbl", {} },
	{ "list", { workspace } }, { "mixed", { 5, workspace, "x" } }, { "nested", { { workspace }, {} } }, { "dict", { a = workspace } }, { "bool", true }, { "false", false },
	{ "fn", print }, { "inst", workspace }, { "v3", Vector3.one }, { "enum", Enum.RaycastFilterType.Include }, { "enum2", Enum.Material.Wood }, { "nan", 0 / 0 }, { "inf", math.huge },
}
local function sweep(name, f)
	local kinds, order = {}, {}
	for _, v in VALS do
		local answer = f(v[2])
		if not kinds[answer] then kinds[answer] = {} table.insert(order, answer) end
		table.insert(kinds[answer], v[1])
	end
	for i, answer in order do order[i] = table.concat(kinds[answer], " ") .. ": " .. answer end
	P(name, table.concat(order, " ; "))
end
for name, new in { RaycastParams = RaycastParams.new, OverlapParams = OverlapParams.new } do
	for _, key in { "FilterDescendantsInstances", "FilterType", "IgnoreWater", "CollisionGroup", "RespectCanCollide", "BruteForceAllSlow", "MaxParts", "Tolerance", "Margin", "SizeGradient" } do
		sweep(`{name}.{key}`, function(v)
			local p = new()
			local failed = ask(function() p[key] = v end)
			return `{if failed == "nil:nil" then "set" else failed} {ask(function() return p[key] end)}`
		end)
	end
	sweep(`{name}:AddToFilter`, function(v)
		local p = new()
		return `{ask(function() p:AddToFilter(v) end)} {show(p.FilterDescendantsInstances)}`
	end)
end
local o = V(0, 300, 0)
local down = V(0, -20, 0)
local function params(margin, gradient)
	local p = RaycastParams.new()
	p.Margin = margin or 0
	p.SizeGradient = gradient or 0
	return p
end
sweep("Raycast origin", function(v) return ask(workspace.Raycast, workspace, v, down) end)
sweep("Raycast params", function(v) return ask(workspace.Raycast, workspace, o, down, v) end)
sweep("Spherecast radius", function(v) return ask(workspace.Spherecast, workspace, o, v, down) end)
sweep("Blockcast size", function(v) return ask(workspace.Blockcast, workspace, CFrame.new(o), v, down) end)
sweep("Shapecast part", function(v) return ask(workspace.Shapecast, workspace, v, down) end)
sweep("GetPartsInPart part", function(v) return ask(workspace.GetPartsInPart, workspace, v) end)

local shapes = {}
for i, kind in { "Block", "Wedge", "CornerWedge", "Cylinder", "Ball" } do
	local p = Instance.new("Part")
	p.Name, p.Shape, p.Anchored = kind, Enum.PartType[kind], true
	p.Size = if kind == "Ball" then V(4, 4, 4) else V(4, 3, 5)
	p.Position = V(i * 40 - 120, 200, 0)
	p.Parent = workspace
	shapes[i] = p
end
local block = shapes[1]
sweep("GetPartBoundsInRadius radius", function(v) return ask(function() return #workspace:GetPartBoundsInRadius(o, v) > 0 end) end)
local top = block.Position + V(0, 10, 0)
local nan, inf = 0 / 0, math.huge
local TURNS = { none = V(0, 0, 0), nan = V(0, nan, 0), inf = V(0, -inf, 0), long = V(0, -1025, 0), limit = V(0, -1024, 0), down = down }
for name, d in TURNS do
	P(`ray towards {name}`, ask(workspace.Raycast, workspace, top, d))
	P(`ball towards {name}`, ask(workspace.Spherecast, workspace, top, 1, d))
	P(`block towards {name}`, string.gsub(ask(workspace.Blockcast, workspace, CFrame.new(top), V(1, 1, 1), d), " at .* normal", " normal"))
	P(`bad ball towards {name}`, ask(workspace.Spherecast, workspace, top, -1, d))
	P(`bad block towards {name}`, ask(workspace.Blockcast, workspace, CFrame.new(top), V(nan, 1, 1), d))
end
for _, r in { 0, -1, 256, 257, nan, inf } do P(`ball of {r}`, ask(workspace.Spherecast, workspace, top + V(0, 300, 0), r, down * 20)) end
for name, size in { flat = V(0, 1, 1), negative = V(-1, 1, 1), widest = V(512, 1, 1), wider = V(513, 1, 1), nan = V(nan, 1, 1), inf = V(1, inf, 1) } do
	P(`block {name}`, string.gsub(ask(workspace.Blockcast, workspace, CFrame.new(top), size, down), " at .* normal", " normal"))
end
for name, p in { nan = V(nan, 0, 0), inf = V(0, inf, 0) } do
	P(`ball from {name}`, ask(workspace.Spherecast, workspace, p, 1, down))
	P(`block from {name}`, ask(workspace.Blockcast, workspace, CFrame.new(p), V(1, 1, 1), down))
	P(`overlap at {name}`, ask(function() return #workspace:GetPartBoundsInRadius(p, 5) + #workspace:GetPartBoundsInBox(CFrame.new(p), V(5, 5, 5)) end))
end
P("ball with margin over the limit", ask(workspace.Spherecast, workspace, top, 255.5, down, params(1)))
P("block with margin over the limit", ask(workspace.Blockcast, workspace, CFrame.new(top), V(511, 1, 1), down, params(1)))
P("ray with margin over the limit", ask(workspace.Raycast, workspace, top, down, params(300)))
P("terrain cast", ask(workspace.Shapecast, workspace, workspace.Terrain, down))
local face = block.Position + V(0, 1.5, 0)
P("ray from a face", ask(workspace.Raycast, workspace, face, -V(0, 2, 0)))
P("ray that ends on a face", ask(workspace.Raycast, workspace, face + V(0, 3, 0), -V(0, 3, 0)))
P("ray that ends past a face", ask(workspace.Raycast, workspace, face + V(0, 3, 0), -V(0, 3.01, 0)))
P("ray along a face", ask(workspace.Raycast, workspace, face - V(5, 0, 0), V(10, 0, 0)))
P("ball that touches", ask(workspace.Spherecast, workspace, face + V(0, 1, 0), 1, -V(0, 2, 0)))
P("ball that ends on a face", ask(workspace.Spherecast, workspace, face + V(0, 3, 0), 1, -V(0, 2, 0)))
P("block that touches", ask(workspace.Blockcast, workspace, CFrame.new(face + V(0, 0.5, 0)), V(1, 1, 1), -V(0, 2, 0)))
P("block that ends on a face", ask(workspace.Blockcast, workspace, CFrame.new(face + V(0, 2.5, 0)), V(1, 1, 1), -V(0, 2, 0)))

local rng = Random.new(31)
local function turn() return CFrame.Angles(rng:NextNumber(-3, 3), rng:NextNumber(-3, 3), rng:NextNumber(-3, 3)) end
for _, p in shapes do
	for k = 1, 12 do
		p.CFrame = CFrame.new(p.Position) * turn()
		local a = rng:NextUnitVector() * 9
		local d = -a * 1.5 + rng:NextUnitVector() * 3
		local cf, size = CFrame.new(p.Position + a) * turn(), V(rng:NextNumber(0.5, 3), rng:NextNumber(0.5, 3), rng:NextNumber(0.5, 3))
		local setting = params(if k % 3 == 1 then 0.4 else 0, if k % 4 == 3 then 0.8 elseif k % 4 == 1 then -0.6 else 0)
		P(`{p.Name} ray {k}`, ask(workspace.Raycast, workspace, cf.Position, d))
		-- Studio finds these on a cylinder by a search that stops a little early.
		if p.Name ~= "Cylinder" then
			P(`{p.Name} ball {k}`, ask(workspace.Spherecast, workspace, cf.Position, size.X / 2, d, setting))
			P(`{p.Name} block {k}`, ask(workspace.Blockcast, workspace, cf, size, d, setting))
		end
	end
	p.Orientation = Vector3.zero
end
