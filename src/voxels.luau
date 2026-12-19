-- Four-stud edits are stored in sparse 16 × 16 pages. Each cell uses a local material
-- index and a float occupancy. The collision proxy joins consecutive solid cells.
return function(host, world, insert, remove)
	local pages, materials, ids = {}, {}, {}
	local air, water = Enum.Material.Air, Enum.Material.Water
	for i, mat in Enum.Material:GetEnumItems() do
		materials[i], ids[mat] = mat, i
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
				local offset = (i * 16 + k) * 5
				local function finish()
					local cf = CFrame.new(x * 64 + i * 4 + 2, (start + top) * 2, z * 64 + k * 4 + 2)
					local id = insert(page.terrain, cf, Vector3.new(4, (top - start) * 4, 4), "Block", mat)
					table.insert(page.parts, id)
					start = nil
				end
				for _, y in keys do
					local layer = page.layers[y]
					local m = materials[buffer.readu8(layer, offset)]
					local f = buffer.readf32(layer, offset + 1)
					if m and m ~= air and f > 0 then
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
	-- Write each cell of a region with cell(i, j, k, material, occupancy), which
	-- gets the cell's current voxel and returns its new material and occupancy.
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
					local offset = ((x % 16) * 16 + z % 16) * 5
					local mat, fill
					if layer then
						mat, fill = cell(i, j, k, materials[buffer.readu8(layer, offset)] or air, buffer.readf32(layer, offset + 1))
					else
						mat, fill = cell(i, j, k, air, 0)
					end
					local id = ids[mat]
					assert(id and type(fill) == "number" and fill >= 0 and fill <= 1, "Invalid voxel material or occupancy")
					if not layer and mat == air and fill == 0 then
						continue
					end
					if not layer then
						layer = buffer.create(1280)
						page.layers[y] = layer
					end
					buffer.writeu8(layer, offset, id)
					buffer.writef32(layer, offset + 1, fill)
				end
			end
		end
	end
	host.method("Terrain", "WriteVoxels", function(t, region, res, mats, fills)
		write(t, region, res, function(i, j, k)
			return mats[i][j][k], fills[i][j][k]
		end)
	end)
	host.method("Terrain", "FillRegion", function(t, region, res, mat)
		assert(ids[mat], "Invalid terrain material")
		local fill = if mat == air then 0 else 1
		write(t, region, res, function()
			return mat, fill
		end)
	end)
	host.method("Terrain", "ReplaceMaterial", function(t, region, res, from, to)
		assert(ids[from] and ids[to], "Invalid terrain material")
		local half = region.Size / 2
		host.replaceTerrainPrimitives(region.CFrame.Position - half, region.CFrame.Position + half, from, to)
		write(t, region, res, function(_, _, _, mat, fill)
			if mat == from and fill > 0 then
				return to, if to == air then 0 else fill
			end
			return mat, fill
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
						local offset = ((x % 16) * 16 + z % 16) * 5
						m[k] = materials[buffer.readu8(layer, offset)] or air
						o[k] = buffer.readf32(layer, offset + 1)
					end
				end
			end
		end
		return mats, occs
	end)
	-- Single cells, by cell coordinates, for the cell helpers in physics.luau.
	local cells = {}
	function cells.at(x, y, z)
		local page = pageFor(math.floor(x / 16), math.floor(z / 16), false)
		local layer = page and page.layers[y]
		if layer then
			local offset = ((x % 16) * 16 + z % 16) * 5
			return materials[buffer.readu8(layer, offset)] or air, buffer.readf32(layer, offset + 1)
		end
		return air, 0
	end
	-- Calls fn(x, y, z, material, occupancy) for each non-empty cell between the
	-- inclusive cell corners lo and hi, visiting only pages that hold edits.
	function cells.each(lo, hi, fn)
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
							local offset = (i * 16 + k) * 5
							local m = materials[buffer.readu8(layer, offset)]
							local o = buffer.readf32(layer, offset + 1)
							if z >= lo.Z and z <= hi.Z and m and m ~= air and o > 0 then
								fn(x, y, z, m, o)
							end
						end
					end
				end
			end
		end
	end
	function cells.set(t, x, y, z, mat, fill)
		assert(t.Parent == world, "Terrain edits require the server")
		assert(ids[mat] and type(fill) == "number" and fill >= 0 and fill <= 1, "Invalid voxel material or occupancy")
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
			if mat == air or fill == 0 then
				return
			end
			layer = buffer.create(1280)
			page.layers[y] = layer
		end
		local offset = ((x % 16) * 16 + z % 16) * 5
		buffer.writeu8(layer, offset, ids[mat])
		buffer.writef32(layer, offset + 1, fill)
	end
	host.terrainCells = cells
	return function()
		table.clear(pages)
	end, ensure
end
