-- Four-stud edits are stored in sparse 16 × 16 pages. Each cell holds a solid, as a
-- local material index and a float occupancy, and a float water occupancy, as
-- Roblox's shorelines let water share a cell with a solid; a full solid holds no
-- water. A cell no edit has written holds a zero byte and shows the Fill primitives
-- that reach it, which physics.luau folds in; a written cell, empty or not, already
-- includes them. The collision proxy joins consecutive solid cells, and consecutive
-- cells that hold only water.
return function(host, world, insert, remove)
	local pages, materials, ids = {}, {}, {}
	local air, water = Enum.Material.Air, Enum.Material.Water
	for i, mat in Enum.Material:GetEnumItems() do
		materials[i], ids[mat] = mat, i
	end
	-- Material slots 2 to 63, set with SetMaterialSlot. A cell painted by slot stores
	-- 192 + its index and has the slot's base material. Roblox draws the cells of a
	-- reset slot with an invalid material; here they keep the base they last had.
	local slots, former, SLOT = {}, {}, 192
	local function decode(byte)
		if byte >= SLOT then
			local slot = slots[byte - SLOT] or former[byte - SLOT]
			return if slot then slot.base else air, byte - SLOT
		end
		return materials[byte], nil
	end
	-- Bytes per cell: the material, the solid's occupancy and the water's.
	local STRIDE, LAYER = 9, 16 * 16 * 9
	local function raw(layer, offset)
		local m, slot = decode(buffer.readu8(layer, offset))
		return m or air, buffer.readf32(layer, offset + 1), slot, buffer.readf32(layer, offset + 5)
	end
	-- The material and occupancy a cell shows, as ReadVoxels gives them: its solid,
	-- or else its water.
	local function shown(m, fill, liquid)
		if m ~= air and fill > 0 then
			return m, fill
		elseif liquid > 0 then
			return water, liquid
		end
		return air, 0
	end
	-- A legacy material and occupancy as a cell's solid and water.
	local function split(mat, fill, slot)
		if mat == water then
			return air, 0, nil, fill
		end
		return mat, fill, slot, 0
	end
	local function regionGrid(region, resolution)
		assert(resolution == 4, "Expected four-stud voxels")
		local corner = (region.CFrame.Position - region.Size / 2) / 4
		local size = region.Size / 4
		assert(corner == corner:Floor() and size == size:Floor(), "Region must be aligned to the four-stud grid")
		assert(size.X * size.Y * size.Z <= 4194304, "Region exceeds the local voxel limit")
		return corner.X, corner.Y, corner.Z, size.X, size.Y, size.Z
	end
	-- Keep terrain edits compact. Only build colliders for pages a spatial
	-- query visits. A large island can contain millions of untouched cells.
	local function pageFor(x, z, create)
		local row = pages[x]
		if not row then
			if not create then
				return
			end
			row = {}
			pages[x] = row
		end
		if not row[z] and create then
			row[z] = { layers = {}, parts = {} }
		end
		return row[z]
	end
	local function build(page, x, z)
		if page.active then
			return
		end
		page.active = true
		local keys = {}
		for y in page.layers do
			table.insert(keys, y)
		end
		table.sort(keys)
		for i = 0, 15 do
			for k = 0, 15 do
				local start, top, mat
				local offset = (i * 16 + k) * STRIDE
				local function finish()
					local cf = CFrame.new(x * 64 + i * 4 + 2, (start + top) * 2, z * 64 + k * 4 + 2)
					local id = insert(page.terrain, cf, Vector3.new(4, (top - start) * 4, 4), "Block", mat)
					table.insert(page.parts, id)
					start = nil
				end
				for _, y in keys do
					local solid, solidFill, _, liquid = raw(page.layers[y], offset)
					local m, f = shown(solid, solidFill, liquid)
					if m ~= air and f > 0 then
						if start and (top < y or (mat == water) ~= (m == water)) then
							finish()
						end
						start = start or y
						top, mat = y + f, m
					end
				end
				if start then
					finish()
				end
			end
		end
	end
	local function ensure(a, b, pad)
		if not next(pages) then
			return
		end
		local lo, hi = (a:Min(b) - Vector3.one * pad) / 64, (a:Max(b) + Vector3.one * pad) / 64
		assert((hi.X - lo.X + 1) * (hi.Z - lo.Z + 1) <= 16384, "Terrain query too large")
		for x = math.floor(lo.X), math.floor(hi.X) do
			for z = math.floor(lo.Z), math.floor(hi.Z) do
				local page = pageFor(x, z, false)
				if page then
					build(page, x, z)
				end
			end
		end
	end
	-- Write each cell of a region with cell(i, j, k, solid, occupancy, slot, water),
	-- which gets the cell's current solid (Air for none), its occupancy and slot, and
	-- its water occupancy, and returns the new ones.
	local function write(t, region, res, cell)
		assert(t.Parent == world, "Terrain edits require the server")
		local x0, y0, z0, nx, ny, nz = regionGrid(region, res)
		host.limit("voxelColumnCollision")
		for i = 1, nx do
			local x = x0 + i - 1
			for j = 1, ny do
				local y = y0 + j - 1
				local page, layer
				for k = 1, nz do
					local z = z0 + k - 1
					if k == 1 or z % 16 == 0 then
						page = pageFor(math.floor(x / 16), math.floor(z / 16), true)
						page.terrain = t
						if page.active then
							for _, id in page.parts do
								remove(id)
							end
							table.clear(page.parts)
							page.active = false
						end
						layer = page.layers[y]
					end
					local offset = ((x % 16) * 16 + z % 16) * STRIDE
					local mat, fill, slot, liquid
					if layer then
						mat, fill, slot, liquid = cell(i, j, k, raw(layer, offset))
					else
						mat, fill, slot, liquid = cell(i, j, k, air, 0, nil, 0)
					end
					liquid = liquid or 0
					local id = if slot then SLOT + slot else ids[mat]
					assert(
						id
							and mat ~= water
							and type(fill) == "number"
							and fill >= 0
							and fill <= 1
							and type(liquid) == "number"
							and liquid >= 0
							and liquid <= 1,
						"Invalid voxel material or occupancy"
					)
					if mat == air or fill == 0 then
						id, fill = ids[air], 0
					elseif fill >= 1 then
						liquid = 0
					end
					if fill == 0 and liquid == 0 and (not layer or buffer.readu8(layer, offset) == 0) then
						continue
					end
					if not layer then
						layer = buffer.create(LAYER)
						page.layers[y] = layer
					end
					buffer.writeu8(layer, offset, id)
					buffer.writef32(layer, offset + 1, fill)
					buffer.writef32(layer, offset + 5, liquid)
				end
			end
		end
	end
	-- Fill primitives in a region become cells before an edit writes it, so the edit
	-- overwrites them. An edit that writes every cell whole needs no cells inside.
	local function toCells(t, region, res, whole)
		assert(t.Parent == world, "Terrain edits require the server")
		local x0, y0, z0, nx, ny, nz = regionGrid(region, res)
		if nx > 0 and ny > 0 and nz > 0 then
			local lo = Vector3.new(x0, y0, z0)
			host.terrainToCells(t, lo, lo + Vector3.new(nx, ny, nz) - Vector3.one, whole)
		end
	end
	-- WriteVoxels and FillRegion set a whole cell to one material, water included.
	host.method("Terrain", "WriteVoxels", function(t, region, res, mats, fills)
		host.stirWater()
		toCells(t, region, res, true)
		write(t, region, res, function(i, j, k)
			return split(mats[i][j][k], fills[i][j][k])
		end)
	end)
	host.method("Terrain", "FillRegion", function(t, region, res, mat)
		host.stirWater()
		assert(ids[mat], "Invalid terrain material")
		local fill = if mat == air then 0 else 1
		toCells(t, region, res, true)
		write(t, region, res, function()
			return split(mat, fill)
		end)
	end)
	-- Replacing Water changes a cell's water, which becomes the new material only
	-- where no other solid shares the cell; replacing a solid with Water adds its
	-- occupancy to the cell's water.
	host.method("Terrain", "ReplaceMaterial", function(t, region, res, from, to)
		host.stirWater()
		assert(ids[from] and ids[to], "Invalid terrain material")
		regionGrid(region, res)
		local half = region.Size / 2
		host.replaceTerrainPrimitives(t, region.CFrame.Position - half, region.CFrame.Position + half, from, to)
		write(t, region, res, function(_, _, _, mat, fill, slot, liquid)
			if from == water and liquid > 0 and from ~= to then
				if to == air then
					return mat, fill, slot, 0
				elseif mat == air then
					return to, liquid, nil, 0
				end
			elseif from ~= water and mat == from and fill > 0 then
				if to == water then
					return air, 0, nil, math.min(1, liquid + fill)
				end
				return to, if to == air then 0 else fill, nil, liquid
			end
			return mat, fill, slot, liquid
		end)
	end)
	host.method("Terrain", "ReadVoxels", function(_, region, res)
		local x0, y0, z0, nx, ny, nz = regionGrid(region, res)
		local size = Vector3.new(nx, ny, nz)
		local mats, occs = { Size = size }, { Size = size }
		for i = 1, nx do
			local x = x0 + i - 1
			mats[i], occs[i] = {}, {}
			for j = 1, ny do
				local y = y0 + j - 1
				local m, o = table.create(nz, air), table.create(nz, 0)
				mats[i][j], occs[i][j] = m, o
				for k = 1, nz do
					local z = z0 + k - 1
					local page = pageFor(math.floor(x / 16), math.floor(z / 16), false)
					local layer = page and page.layers[y]
					if layer then
						local solid, fill, _, liquid = raw(layer, ((x % 16) * 16 + z % 16) * STRIDE)
						m[k], o[k] = shown(solid, fill, liquid)
					end
				end
			end
		end
		host.terrainOverlay(Vector3.new(x0, y0, z0), Vector3.new(x0 + nx - 1, y0 + ny - 1, z0 + nz - 1), function(x, y, z, solid, fill, liquid)
			local i, j, k = x - x0 + 1, y - y0 + 1, z - z0 + 1
			mats[i][j][k], occs[i][j][k] = shown(solid, fill, liquid)
		end)
		return mats, occs
	end)
	-- Single cells, by cell coordinates, for the cell helpers in physics.luau: the
	-- material and occupancy the cell shows, its slot and its water occupancy.
	local cells = {}
	function cells.at(x, y, z)
		local page = pageFor(math.floor(x / 16), math.floor(z / 16), false)
		local layer = page and page.layers[y]
		if layer then
			local solid, fill, slot, liquid = raw(layer, ((x % 16) * 16 + z % 16) * STRIDE)
			local m, o = shown(solid, fill, liquid)
			return m, o, slot, liquid
		end
		return air, 0, nil, 0
	end
	-- A cell as stored: its solid (Air for none), the solid's occupancy and slot, its
	-- water, and whether an edit has written it.
	function cells.raw(x, y, z)
		local page = pageFor(math.floor(x / 16), math.floor(z / 16), false)
		local layer = page and page.layers[y]
		if layer then
			local offset = ((x % 16) * 16 + z % 16) * STRIDE
			local solid, fill, slot, liquid = raw(layer, offset)
			return solid, fill, slot, liquid, buffer.readu8(layer, offset) ~= 0
		end
		return air, 0, nil, 0, false
	end
	-- Whether an edit has written any cell between the inclusive cell corners.
	function cells.written(lo, hi)
		local found = false
		cells.each(lo, hi, function()
			found = true
		end, true)
		return found
	end
	-- Calls fn(x, y, z, material, occupancy, slot, water) for each non-empty cell
	-- between the inclusive cell corners lo and hi, visiting only pages that hold
	-- edits, with the material and occupancy the cell shows. With written, it visits
	-- the empty cells an edit has written as well.
	function cells.each(lo, hi, fn, written)
		for px, row in pages do
			if px * 16 + 15 < lo.X or px * 16 > hi.X then
				continue
			end
			for pz, page in row do
				if pz * 16 + 15 < lo.Z or pz * 16 > hi.Z then
					continue
				end
				for y, layer in page.layers do
					if y < lo.Y or y > hi.Y then
						continue
					end
					for i = 0, 15 do
						local x = px * 16 + i
						if x < lo.X or x > hi.X then
							continue
						end
						for k = 0, 15 do
							local z = pz * 16 + k
							local offset = (i * 16 + k) * STRIDE
							local solid, fill, slot, liquid = raw(layer, offset)
							local m, o = shown(solid, fill, liquid)
							if z >= lo.Z and z <= hi.Z and (o > 0 or (written and buffer.readu8(layer, offset) ~= 0)) then
								fn(x, y, z, m, o, slot, liquid)
							end
						end
					end
				end
			end
		end
	end
	-- Sets a cell to a material and occupancy, as one material, or with water given
	-- to a solid (Air for none) and its occupancy and the water's.
	function cells.set(t, x, y, z, mat, fill, slot, liquid)
		assert(t.Parent == world, "Terrain edits require the server")
		if liquid == nil or mat == water then
			mat, fill, slot, liquid = split(mat, fill, slot)
		end
		local id = if slot then SLOT + slot else ids[mat]
		assert(id and type(fill) == "number" and fill >= 0 and fill <= 1, "Invalid voxel material or occupancy")
		if mat == air or fill == 0 then
			id, fill = ids[air], 0
		elseif fill >= 1 then
			liquid = 0
		end
		local page = pageFor(math.floor(x / 16), math.floor(z / 16), true)
		page.terrain = t
		if page.active then
			for _, id in page.parts do
				remove(id)
			end
			table.clear(page.parts)
			page.active = false
		end
		local layer = page.layers[y]
		if not layer then
			if fill == 0 and liquid == 0 then
				return
			end
			layer = buffer.create(LAYER)
			page.layers[y] = layer
		end
		local offset = ((x % 16) * 16 + z % 16) * STRIDE
		buffer.writeu8(layer, offset, id)
		buffer.writef32(layer, offset + 1, fill)
		buffer.writef32(layer, offset + 5, liquid)
	end
	host.terrainCells = cells
	local TERRAIN = {}
	for _, name in
		{
			"WoodPlanks", "Basalt", "Slate", "CrackedLava", "Concrete", "Limestone", "Pavement", "Brick",
			"Cobblestone", "Rock", "Sandstone", "Grass", "LeafyGrass", "Sand", "Snow", "Mud", "Ground",
			"Asphalt", "Salt", "Ice", "Glacier",
		}
	do
		TERRAIN[Enum.Material[name]] = true
	end
	-- Slot changes alter the base material of cells that use them; rebuild colliders.
	local function rebuild()
		for _, row in pages do
			for _, page in row do
				if page.active then
					for _, id in page.parts do
						remove(id)
					end
					table.clear(page.parts)
					page.active = false
				end
			end
		end
	end
	local function slotIndex(i, lowest)
		if type(i) ~= "number" or i % 1 ~= 0 then
			error(`Unable to cast {typeof(i)} to int`, 3)
		elseif i < lowest or i > 63 then
			error(`Material slot {i} is out of range; slots run from {lowest} to 63`, 3)
		end
		return i
	end
	host.method("Terrain", "GetMaterialSlot", function(_, i)
		local slot = slots[slotIndex(i, 0)]
		if slot then
			return slot.base, slot.variant, slot.color
		end
		return nil
	end)
	host.method("Terrain", "SetMaterialSlot", function(t, i, base, variant, color)
		slotIndex(i, 2)
		if typeof(base) ~= "EnumItem" or base.EnumType ~= Enum.Material or not TERRAIN[base] then
			error("SetMaterialSlot needs a terrain material other than Air and Water", 2)
		elseif type(variant) ~= "string" then
			error(`Unable to cast {typeof(variant)} to string`, 2)
		elseif typeof(color) ~= "Color3" then
			error(`Unable to cast {typeof(color)} to Color3`, 2)
		end
		if variant ~= "" then
			local found = false
			for _, o in t:FindFirstAncestorOfClass("DataModel"):GetService("MaterialService"):GetDescendants() do
				if o:IsA("MaterialVariant") and o.Name == variant and o.BaseMaterial == base then
					found = true
					break
				end
			end
			if not found then
				error(`No MaterialVariant named {variant} for {base.Name} in MaterialService`, 2)
			end
		end
		slots[i], former[i] = { base = base, variant = variant, color = color }, nil
		rebuild()
	end)
	host.method("Terrain", "ResetMaterialSlot", function(_, i)
		slotIndex(i, 2)
		former[i] = slots[i] or former[i]
		slots[i] = nil
		rebuild()
	end)
	-- Channels: a cell's solid, by material or slot, its occupancy, and its water. A
	-- full solid holds no water, so writing water with one keeps only the solid.
	local CHANNELS = { SolidMaterial = true, SolidMaterialIndex = true, SolidOccupancy = true, LiquidOccupancy = true }
	host.method("Terrain", "ReadVoxelChannels", function(_, region, res, wanted)
		local x0, y0, z0, nx, ny, nz = regionGrid(region, res)
		if type(wanted) ~= "table" then
			error(`Unable to cast {typeof(wanted)} to Array`, 2)
		end
		local size = Vector3.new(nx, ny, nz)
		local out = { Size = size }
		for _, id in wanted do
			if not CHANNELS[id] then
				error(`Unknown voxel channel {tostring(id)}`, 2)
			end
			out[id] = { Size = size }
		end
		local function put(i, j, k, m, fill, slot, liquid)
			local solid = m ~= air and fill > 0
			local values = {
				SolidMaterial = if solid then m else air,
				SolidMaterialIndex = if slot then slot elseif not solid and liquid > 0 then 1 else 0,
				SolidOccupancy = if solid then fill else 0,
				LiquidOccupancy = liquid,
			}
			for id, grid in out do
				if type(grid) == "table" then
					grid[i][j][k] = values[id]
				end
			end
		end
		for i = 1, nx do
			for _, grid in out do
				if type(grid) == "table" then
					grid[i] = {}
				end
			end
			for j = 1, ny do
				for _, grid in out do
					if type(grid) == "table" then
						grid[i][j] = {}
					end
				end
				for k = 1, nz do
					local x, y, z = x0 + i - 1, y0 + j - 1, z0 + k - 1
					local page = pageFor(math.floor(x / 16), math.floor(z / 16), false)
					local layer = page and page.layers[y]
					local m, fill, slot, liquid = air, 0, nil, 0
					if layer then
						m, fill, slot, liquid = raw(layer, ((x % 16) * 16 + z % 16) * STRIDE)
					end
					put(i, j, k, m, fill, slot, liquid)
				end
			end
		end
		host.terrainOverlay(Vector3.new(x0, y0, z0), Vector3.new(x0 + nx - 1, y0 + ny - 1, z0 + nz - 1), function(x, y, z, m, fill, liquid)
			put(x - x0 + 1, y - y0 + 1, z - z0 + 1, m, fill, nil, liquid)
		end)
		return out
	end)
	host.method("Terrain", "WriteVoxelChannels", function(t, region, res, channels)
		host.stirWater()
		if type(channels) ~= "table" then
			error(`Unable to cast {typeof(channels)} to Dictionary`, 2)
		end
		for id in channels do
			if id ~= "Size" and not CHANNELS[id] then
				error(`Unknown voxel channel {tostring(id)}`, 2)
			end
		end
		local mats, indices = channels.SolidMaterial, channels.SolidMaterialIndex
		local solids, liquids = channels.SolidOccupancy, channels.LiquidOccupancy
		if mats and indices then
			error("SolidMaterial and SolidMaterialIndex cannot be written together", 2)
		end
		local function at(grid, i, j, k)
			local v = grid[i] and grid[i][j] and grid[i][j][k]
			if v == nil then
				error(`Voxel channel data is missing cell {i}, {j}, {k}`, 0)
			end
			return v
		end
		local function cell(i, j, k, mat, fill, slot, wet)
			local solidMat, solidFill, liquid, newSlot = mat, fill, wet, slot
			if mats then
				solidMat, newSlot = at(mats, i, j, k), nil
				if typeof(solidMat) ~= "EnumItem" or solidMat.EnumType ~= Enum.Material or solidMat == water then
					error("SolidMaterial values must be terrain materials other than Water", 0)
				end
			elseif indices then
				local index = at(indices, i, j, k)
				if type(index) ~= "number" or index % 1 ~= 0 or index < 0 or index > 63 then
					error(`Material slot {tostring(index)} is out of range`, 0)
				elseif index == 0 or index == 1 then
					solidMat, newSlot = air, nil
				elseif not slots[index] then
					error(`Material slot {index} is not set`, 0)
				else
					solidMat, newSlot = slots[index].base, index
				end
			end
			if solids then
				solidFill = at(solids, i, j, k)
			end
			if liquids then
				liquid = at(liquids, i, j, k)
			end
			if type(solidFill) ~= "number" or type(liquid) ~= "number" then
				error("Voxel occupancies must be numbers", 0)
			elseif solidFill < 0 or solidFill > 1 or liquid < 0 or liquid > 1 then
				error("Voxel occupancies must be between 0 and 1", 0)
			elseif solidMat == air or solidFill == 0 then
				return air, 0, nil, liquid
			end
			return solidMat, solidFill, newSlot, if solidFill >= 1 then 0 else liquid
		end
		-- Check every cell before writing any.
		local _, _, _, nx, ny, nz = regionGrid(region, res)
		for i = 1, nx do
			for j = 1, ny do
				for k = 1, nz do
					cell(i, j, k, air, 0, nil, 0)
				end
			end
		end
		toCells(t, region, res)
		write(t, region, res, cell)
	end)
	-- Terrain saved in the place file: the host decodes its cells into pages.
	local saved = world:FindFirstChildOfClass("Terrain")
	if host.savedTerrain and saved then
		local byName = {}
		for mat, id in ids do
			byName[mat.Name] = id
		end
		for _, entry in host.savedTerrain(byName) or {} do
			local page = pageFor(entry[1], entry[2], true)
			page.terrain = saved
			page.layers[entry[3]] = entry[4]
		end
	end
	return function()
		table.clear(pages)
	end, ensure
end
