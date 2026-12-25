-- What casts meet of ground that was edited in the same frame.
local terrain = workspace.Terrain
local V, M = Vector3.new, Enum.Material
local X = 4000
local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Include
params.FilterDescendantsInstances = { terrain }
local function cast(from, dir)
	local hit = workspace:Raycast(V(X, 0, 0) + from, dir, params)
	return if hit then string.format("%.2f %.2f %.2f", hit.Position.X - X, hit.Position.Y, hit.Position.Z) else "none"
end
local function at(x, z, from)
	return cast(V(x, from or 300, z), V(0, -700, 0))
end
local function fill(x, y, z, sx, sy, sz, mat)
	terrain:FillBlock(CFrame.new(X + x, y, z), V(sx, sy, sz), mat)
end
local function fresh()
	terrain:Clear()
	task.wait()
	fill(0, -132, 0, 600, 256, 600, M.Ground)
	task.wait(0.3)
end
-- Each case edits and casts within a frame, then casts again after the next step.
local function case(name, casts, ...)
	for i, edit in { ... } do
		edit()
		T(`{name} {i}`, casts)
	end
	task.wait()
	T(`{name} later`, casts)
end
local function mound(r)
	local offsets = { -.9, -.7, -.5, -.3, 0, .3, .5, .7, .9 }
	return function()
		terrain:FillBall(V(X + 16, -4 - r * 0.62, 16), r, M.Mud)
	end, function()
		local list = {}
		for _, o in offsets do
			table.insert(list, at(16 + o * r, 17))
			table.insert(list, at(17, 16 + o * r))
		end
		return table.concat(list, "; ")
	end
end
for _, r in { 12, 14, 20, 27, 34 } do
	fresh()
	local edit, casts = mound(r)
	case(`mound {r}`, casts, edit)
end
fresh()
T("touched before", function() return at(16, 16) end)
do
	local edit, casts = mound(20)
	case("mound on touched ground", casts, edit)
end
local function middle() return at(16, 16) end
local function dig() fill(16, -50, 16, 16, 100, 16, M.Air) end
fresh()
case("hole", middle, dig)
fresh()
middle()
case("hole in touched ground", function() return at(16, 16) .. "; " .. at(16, 16, -60) end, dig)
fresh()
case("shallow hole, filled again", middle, function() fill(16, -10, 16, 16, 24, 16, M.Air) end, function() fill(16, -10, 16, 16, 24, 16, M.Ground) end)
fresh()
case("all dug out", function() return at(16, 16) .. "; " .. cast(V(16, -100, 16), V(200, 0, 0)) end, function() fill(16, -132, 16, 64, 256, 64, M.Air) end)
local function strip() fill(16, -8, 16, 200, 16, 200, M.Air) end
for _, x in { -5, -4.1, -3.9, -1, 1, 16, 27, 28.1, 31, 33, 35.9, 36.1 } do
	fresh()
	at(x, 16)
	case(`cast at {x} first`, function() return at(-16, 16) .. "; " .. at(16, 16) .. "; " .. at(48, 16) end, strip)
end
for _, y in { 5, 4.1, 3.9, 1, -1 } do
	fresh()
	cast(V(16, 300, 16), V(0, y - 300, 0))
	case(`cast down to {y} first`, middle, strip)
end
fresh()
workspace:GetPartBoundsInBox(CFrame.new(X + 16, -4, 16), V(4, 4, 4))
case("overlap query first", middle, strip)
fresh()
fill(16, 30, 16, 4, 4, 4, M.Mud)
task.wait(0.3)
case("some ground above", function() return at(8, 8) .. "; " .. at(16, 16) .. "; " .. at(16, 16, 25) end, function() fill(16, 6, 16, 24, 20, 24, M.Mud) end)
fresh()
fill(16, 10, 16, 16, 8, 16, M.Mud)
task.wait(0.3)
case("emptied, then filled", middle, function() fill(16, 10, 16, 40, 32, 40, M.Air) end, function() fill(16, 4, 16, 24, 16, 24, M.Mud) end)
fresh()
case("water on ground", middle, function() fill(16, 2, 16, 24, 12, 24, M.Water) end)
local function under() return cast(V(16, -100, 16), V(0, 700, 0)) end
terrain:Clear()
task.wait()
fill(16, 8, 16, 16, 16, 16, M.Ground)
task.wait(0.3)
case("underside", under, function() fill(16, -10, 16, 16, 20, 16, M.Ground) end)
terrain:Clear()
task.wait()
fill(8, 16, 16, 16, 16, 16, M.Ground)
task.wait(0.3)
case("side", function() return cast(V(-100, 16, 16), V(300, 0, 0)) end, function() fill(-8, 16, 16, 16, 16, 16, M.Ground) end)
terrain:Clear()
task.wait()
case("nothing there", middle, function() fill(16, 16, 16, 16, 16, 16, M.Rock) end, function() fill(16, 20, 16, 16, 16, 16, M.Rock) end)
terrain:Clear()
