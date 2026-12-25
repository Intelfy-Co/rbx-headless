-- Paths over what games are made of: crates, walls with gaps, rooms, stairs up to a floor, low walls to jump, and turned houses with trees.
local Pathfinding = game:GetService("PathfindingService")
local function solid(o, size, at, props) local p = part{Anchored = true, Size = size, CFrame = typeof(at) == "CFrame" and at + o or CFrame.new(o + at)} for k, v in props or {} do (p :: any)[k] = v end return p end

local rows, count = {}, 0
-- Two walls with a gap each, W apart, the second gap beginning S past the end of the first.
local function nook(r, W, G, S)
	count += 1 local o = V(-416 + (count % 8) * 128, 500 + (count // 40) * 40, -512 + (count // 8 % 5) * 128 + 32)
	solid(o, V(60, 4, 80), V(0, -2, 0))
	-- The first gap lies from z -G - S/2 to -S/2, the second from S/2 to S/2 + G.
	local h = S // 2
	for i, g in {{-h - G, -h}, {S - h, S - h + G}} do local x = (i == 1 and -1 or 1) * (W / 2 + 1) solid(o, V(2, 10, g[1] + 40), V(x, 5, (g[1] - 40) / 2)) solid(o, V(2, 10, 40 - g[2]), V(x, 5, (g[2] + 40) / 2)) end
	table.insert(rows, {string.format("nook %d wide %d gaps %d past %d", r, W, G, S), o, V(-25, 3, -h - G / 2), V(25, 0, S - h + G / 2), {AgentRadius = r}})
end
for _, c in {{3, 8, 8}, {3, 8, 14}, {3, 12, 8}, {3, 7, 9}, {4, 10, 10}, {4, 14, 14}, {2, 4, 4}, {2, 6, 6}, {5, 12, 12}} do for _, S in {-4, -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 16} do nook(c[1], c[2], c[3], S) end end
task.wait(3)
for _, c in rows do
	local o = c[2]
	local path = Pathfinding:CreatePath(c[5]) path:ComputeAsync(o + c[3], o + c[4])
	local way = {}
	for _, w in path:GetWaypoints() do local v = w.Position - o table.insert(way, string.format("%.1f,%.1f,%.1f%s", v.X, v.Y, v.Z, w.Action == Enum.PathWaypointAction.Jump and "J" or "")) end
	P(c[1], path.Status.Name, table.concat(way, " "))
end
