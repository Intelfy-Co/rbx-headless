-- Paths over what games are made of: crates, walls with gaps, rooms, stairs up to a floor, low walls to jump, and turned houses with trees.
local Pathfinding = game:GetService("PathfindingService")
local function solid(o, size, at, props) local p = part{Anchored = true, Size = size, CFrame = typeof(at) == "CFrame" and at + o or CFrame.new(o + at)} for k, v in props or {} do (p :: any)[k] = v end return p end
local maps = {}
function maps.crates(o, R) for _ = 1, 9 do local s = R:NextInteger(2, 5) * 2 solid(o, V(s, s, s), V(R:NextInteger(-20, 20), s / 2, R:NextInteger(-20, 20))) end end
function maps.walls(o, R) for i = 1, 4 do local x, z = -24 + i * 9, R:NextInteger(-14, 14) solid(o, V(1, 10, 40), V(x, 5, z - 24)) solid(o, V(1, 10, 40), V(x, 5, z + 24)) end end
function maps.rooms(o, R) for i = -1, 1 do local d = R:NextInteger(-12, 12) solid(o, V(1, 12, 21 + d), V(i * 14, 6, -26 + (5 + d) / 2)) solid(o, V(1, 12, 21 - d), V(i * 14, 6, 26 - (5 - d) / 2)) end for _, z in {-26, 26} do solid(o, V(60, 12, 1), V(0, 6, z)) end solid(o, V(6, 3, 4), V(-7, 1.5, R:NextInteger(-15, 15))) solid(o, V(4, 4, 8), V(7, 2, R:NextInteger(-15, 15))) end
function maps.stairs(o, R) for i = 1, 6 do solid(o, V(2, i, 10), V(-8 + 2 * i, i / 2, 0)) end solid(o, V(24, 6, 24), V(17, 3, 0)) solid(o, V(2, 12, 14), V(-14, 6, R:NextInteger(-6, 6))) end
function maps.hops(o, R) solid(o, V(4, 4, 70), V(R:NextInteger(-8, 0), 2, 0)) solid(o, V(3, 5, 70), V(R:NextInteger(8, 16), 2.5, 0)) solid(o, V(6, 10, 6), V(0, 5, R:NextInteger(-4, 4))) end
function maps.town(o, R) for x = -1, 1 do for z = -1, 1 do if x ~= 0 or z ~= 0 then solid(o, V(8, 14, 8), CFrame.new(x * 13, 7, z * 13) * CFrame.Angles(0, math.rad(R:NextInteger(0, 3) * 15), 0)) end end end for _ = 1, 5 do solid(o, V(6, 1, 1), CFrame.new(R:NextInteger(-20, 20), 3, R:NextInteger(-20, 20)) * CFrame.Angles(0, 0, math.pi / 2), {Shape = "Cylinder"}) end end

local rows, count = {}, 0
for _, k in {"crates", "walls", "rooms", "stairs", "hops", "town"} do for i = 11, 22 do
	count += 1 local o, R = V(-420 + ((count - 1) % 8) * 120, 500 + ((count - 1) % 8) * 60, -540 + ((count - 1) // 8) * 120), Random.new(i * 77 + #k)
	solid(o, V(80, 4, 80), V(0, -2, 0)) maps[k](o, R)
	table.insert(rows, {k .. " " .. i, o, V(-32, 3, R:NextInteger(-20, 20)), k == "stairs" and V(24, 6, R:NextInteger(-8, 8)) or V(32, 0, R:NextInteger(-20, 20)), i % 3 == 0 and {AgentRadius = 3, WaypointSpacing = 8} or nil})
end end
task.wait(3)
for _, c in rows do
	local o = c[2]
	local path = Pathfinding:CreatePath(c[5]) path:ComputeAsync(o + c[3], o + c[4])
	local way = {}
	for _, w in path:GetWaypoints() do local v = w.Position - o table.insert(way, string.format("%.1f,%.1f,%.1f%s", v.X, v.Y, v.Z, w.Action == Enum.PathWaypointAction.Jump and "J" or "")) end
	P(c[1], path.Status.Name, table.concat(way, " "))
end
