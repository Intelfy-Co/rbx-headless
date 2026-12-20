-- Reads back the regions voxels.json records: each written region with one cell of Air
-- around it. Cells go x outermost, then y, then z, as runs of {material, occupancy, count}.
local HttpService = game:GetService("HttpService")
local function read(min: Vector3, max: Vector3)
	local materials, occupancies = workspace.Terrain:ReadVoxels(Region3.new(min, max), 4)
	local size = materials.Size
	local runs = {}
	local last
	for x = 1, size.X do
		for y = 1, size.Y do
			for z = 1, size.Z do
				local material, occupancy = materials[x][y][z].Name, occupancies[x][y][z]
				if last and last[1] == material and last[2] == occupancy then
					last[3] += 1
				else
					last = { material, occupancy, 1 }
					table.insert(runs, last)
				end
			end
		end
	end
	return { min = { min.X, min.Y, min.Z }, max = { max.X, max.Y, max.Z }, size = { size.X, size.Y, size.Z }, runs = runs }
end
return HttpService:JSONEncode({
	read(Vector3.new(-12, -12, -12), Vector3.new(12, 12, 12)),
	read(Vector3.new(116, -12, -140), Vector3.new(140, 4, -116)),
	read(Vector3.new(-68, -52, -68), Vector3.new(68, -36, 68)),
})
