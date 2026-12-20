--!strict
-- Writes the terrain saved in this folder's place files. Run it in Studio's command bar
-- on an empty place built from this folder's project files, then save the place.
local terrain = workspace.Terrain
terrain:Clear()

-- Every terrain material, Air and Water included.
local MATERIALS = {
	Enum.Material.Grass, Enum.Material.Rock, Enum.Material.Sand, Enum.Material.Water,
	Enum.Material.Air, Enum.Material.Slate, Enum.Material.Snow, Enum.Material.Mud,
	Enum.Material.Basalt, Enum.Material.Ice, Enum.Material.Concrete, Enum.Material.Brick,
	Enum.Material.Sandstone, Enum.Material.Glacier, Enum.Material.Asphalt, Enum.Material.Ground,
	Enum.Material.LeafyGrass, Enum.Material.Limestone, Enum.Material.Pavement, Enum.Material.Salt,
	Enum.Material.CrackedLava, Enum.Material.WoodPlanks, Enum.Material.Cobblestone,
}
local OCCUPANCIES = { 1, 0.75, 0.5, 0.25 }

-- Fills a grid-aligned region cell by cell. Cell i (x outermost, then y, then z, from 0)
-- gets MATERIALS[(i * step) % #MATERIALS + 1] and OCCUPANCIES[i % 4 + 1], or 0 for Air.
local function pattern(min: Vector3, max: Vector3, step: number)
	local region = Region3.new(min, max)
	local size = (max - min) / 4
	local materials, occupancies = {}, {}
	local i = 0
	for x = 1, size.X do
		materials[x], occupancies[x] = {}, {}
		for y = 1, size.Y do
			materials[x][y], occupancies[x][y] = {}, {}
			for z = 1, size.Z do
				local material = MATERIALS[(i * step) % #MATERIALS + 1]
				materials[x][y][z] = material
				occupancies[x][y][z] = if material == Enum.Material.Air then 0 else OCCUPANCIES[i % 4 + 1]
				i += 1
			end
		end
	end
	terrain:WriteVoxels(region, 4, materials, occupancies)
end

-- 4x4x4 cells around the origin, so coordinates are negative and positive.
pattern(Vector3.new(-8, -8, -8), Vector3.new(8, 8, 8), 7)
-- 4x2x4 cells across the x = 128 and z = -128 boundaries, where 32-cell chunks meet.
pattern(Vector3.new(120, -8, -136), Vector3.new(136, 0, -120), 5)
-- A 32x2x32-cell slab of full Grass, for long runs of identical cells across chunks.
terrain:FillBlock(CFrame.new(0, -44, 0), Vector3.new(128, 8, 128), Enum.Material.Grass)
