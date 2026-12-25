-- A block written in a tile and cast at in the same frame, with ground from before at some
-- distance from the tile.
local T, V = workspace.Terrain, Vector3.new
T:Clear()
local function solid(lo, n, mat) -- from a voxel, so many voxels a side
	T:FillBlock(CFrame.new((lo + n / 2) * 4), n * 4, mat or Enum.Material.Grass)
end
local sides = { x = V(1, 0, 0), y = V(0, 1, 0), z = V(0, 0, 1) }
local cases, k = {}, 0
local function case(name, lo, n, mat)
	k += 1
	local tile = V((k % 12) * 64 - 384, 64, (k // 12) * 64 - 384)
	solid(tile + lo, n, mat)
	table.insert(cases, { name, tile })
end
for axis, d in sides do
	local flat = V(1, 1, 1) - d
	for gap = 0, 4 do
		case(`{axis} below {gap}`, flat * 2 - d * (gap + 1), flat * 4 + d)
		case(`{axis} above {gap}`, flat * 2 + d * (8 + gap), flat * 4 + d)
	end
end
for gap = 0, 3 do
	case(`corner below {gap}`, -V(1, 1, 1) * (gap + 1), V(1, 1, 1))
	case(`corner above {gap}`, V(1, 1, 1) * (8 + gap), V(1, 1, 1))
	case(`edge {gap}`, V(-(gap + 1), 8 + gap, 2), V(1, 1, 4))
	case(`water below {gap}`, V(2, -(gap + 1), 2), V(4, 1, 4), Enum.Material.Water)
	case(`water above {gap}`, V(2, 8 + gap, 2), V(4, 1, 4), Enum.Material.Water)
end
case("nothing", V(20, 20, 20), V(1, 1, 1))
case("within", V(6, 0, 6), V(1, 1, 1))
case("within water", V(6, 0, 6), V(1, 1, 1), Enum.Material.Water)
task.wait(1)
for i, c in cases do
	if i % 8 == 1 then task.wait(.1) end
	solid(c[2] + V(2, 2, 2), V(4, 4, 4))
	local mid = (c[2] + V(4, 4, 4)) * 4
	local seen = {}
	for _, d in { V(1, 0, 0), V(0, 1, 0), V(0, 0, 1) } do
		-- From the far corner of the tile's middle, past what was there before.
		local r = workspace:Raycast(mid + d * 13, -d * 20)
		table.insert(seen, if r then string.format("%.2f", (r.Position - mid):Dot(d)) else "-")
	end
	P(c[1], table.concat(seen, " "))
end
-- Making the tile beside in the same frame does not help.
local more, dirs = {}, { V(1, 0, 0), V(-1, 0, 0), V(0, 1, 0), V(0, -1, 0), V(0, 0, 1), V(0, 0, -1) }
for _, d in dirs do
	for _, had in { "own", "beside", "none" } do
		k += 1
		local tile = V((k % 12) * 64 - 384, 64, (k // 12) * 64 - 384)
		if had ~= "none" then solid(tile + (if had == "own" then V() else d * 8) + V(3, 3, 3), V(1, 1, 1)) end
		table.insert(more, { `{d} had {had}, beside cast first`, tile, d })
	end
end
task.wait(1)
for _, c in more do
	task.wait(.1)
	local tile, d = c[2], c[3]
	local lo, hi = tile + V(2, 2, 2) + d:Min(V()) * 8, tile + V(6, 6, 6) + d:Max(V()) * 8
	solid(lo, hi - lo)
	local side = if d.X ~= 0 then V(0, 0, 1) else V(1, 0, 0)
	local function cast(t) local mid = (t + V(4, 4, 4)) * 4 local r = workspace:Raycast(mid + side * 40, -side * 60) return if r then string.format("%.2f", (r.Position - mid):Dot(side)) else "-" end
	P(c[1], cast(tile + d * 8) .. " " .. cast(tile))
end
