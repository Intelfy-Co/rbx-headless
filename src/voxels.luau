-- Terrain. src/terrain.rs keeps the four-stud voxels, changes them as Studio does and
-- makes the surface between them; this gives scripts Terrain's methods. A chunk's surface
-- is made when something first looks near it after an edit, so a large island costs
-- little until then. Its solids and its water are bodies of their own.
--
-- `scene.solid(id, wet)` adds a body for a surface and `scene.gone(id)` takes one away.
return function(host, world, scene)
	local T = host.terrain
	local V = Vector3.new
	local air, water, grass = Enum.Material.Air, Enum.Material.Water, Enum.Material.Grass
	-- Materials by their index here, from 0, and back. Studio takes Grass for materials
	-- that are not terrain's.
	local materials, numbers = {}, {}
	for i, name in T.materials do
		materials[i - 1], numbers[Enum.Material[name]] = Enum.Material[name], i - 1
	end
	local AIR, WATER, GRASS = numbers[air], numbers[water], numbers[grass]
	local function number(mat)
		return numbers[mat] or GRASS
	end

	-- Whether any surface waits to be made, and the bodies there are.
	local stale, bodies = false, {}
	local nextId = scene.nextId
	-- Makes the surfaces near a line that edits changed.
	local function ensure(a, b, pad)
		if not stale then
			return
		end
		local gone, made, left = T.build(a, b, pad)
		stale = left
		if not gone then
			return
		end
		for _, id in gone do
			bodies[id] = nil
			scene.gone(id)
			T.drop(id)
		end
		local ids = {}
		for i in made do
			ids[i] = nextId()
		end
		T.keep(ids)
		for i, wet in made do
			bodies[ids[i]] = true
			scene.solid(ids[i], wet)
		end
	end
	function host.terrainWaits()
		return stale
	end
	local function clear()
		for id in bodies do
			scene.gone(id)
			T.drop(id)
		end
		table.clear(bodies)
		T.clear()
		stale = false
	end
	local function edited(t)
		assert(t.Parent == world, "Terrain edits require the server")
		stale = true
		host.stirWater()
	end
	-- The material of a surface at a place on it, or nil for other bodies.
	function host.terrainMaterial(id, at)
		return if bodies[id] then materials[T.material(id, at) - 1] else nil
	end
	function host.inWater(at)
		return host.hasWater == true and T.wet(at)
	end
	-- The top of the highest water a box touches, or nil.
	function host.waterLevel(cf, size)
		return T.level(cf, size)
	end
	-- How high the ground that a part would be in reaches there.
	function host.terrainTop(id, cf, size)
		local half = (cf.RightVector:Abs() * size.X + cf.UpVector:Abs() * size.Y + cf.LookVector:Abs() * size.Z) / 2
		return T.top(id, cf.Position - half, cf.Position + half)
	end
	local function wets(mat)
		if mat == water then
			host.hasWater = true
		end
	end

	-- A region's lowest voxel and its size in voxels. Studio rounds its corners down.
	local MOST = 4194304
	local function grid(region, resolution, unlimited)
		if resolution ~= 4 then
			error("Resolution has to be 4", 0)
		end
		local middle, half = region.CFrame.Position, region.Size / 2
		-- Corners are sums of 32-bit numbers, so one on a voxel's edge may miss by a bit.
		local function down(v)
			local near = V(math.round(v.X), math.round(v.Y), math.round(v.Z))
			return if (near - v).Magnitude < 1e-3 then near else v:Floor()
		end
		local lo, hi = down((middle - half) / 4), down((middle + half) / 4)
		local size = (hi - lo):Max(Vector3.zero)
		if not unlimited and size.X * size.Y * size.Z > MOST then
			error("Region is too large", 0)
		end
		return lo, size
	end

	host.method("Terrain", "FillBall", function(t, at, r, mat)
		if r ~= r then
			error("Extents cannot be empty", 0)
		end
		wets(mat)
		edited(t)
		T.fill("Ball", CFrame.new(at), Vector3.one * (2 * r), number(mat))
	end)
	local function shaped(kind)
		return function(t, cf, size, mat)
			if not (size.X > 0 and size.Y > 0 and size.Z > 0) then
				error("Extents cannot be empty", 0)
			end
			wets(mat)
			edited(t)
			T.fill(kind, cf, size, number(mat))
		end
	end
	host.method("Terrain", "FillBlock", shaped("Block"))
	-- Shaped like a WedgePart with the same CFrame and size.
	host.method("Terrain", "FillWedge", shaped("Wedge"))
	local cylinder = shaped("Cylinder")
	host.method("Terrain", "FillCylinder", function(t, cf, h, r, mat)
		cylinder(t, cf, V(2 * r, h, 2 * r), mat)
	end)
	host.method("Terrain", "FillRegion", function(t, region, res, mat)
		local lo, size = grid(region, res, true)
		wets(mat)
		edited(t)
		T.fillRegion(lo, size, number(mat))
	end)
	-- Replacing Water changes a voxel's water, which becomes the new material only where
	-- no solid shares the voxel; a solid replaced with Water takes the place of its water.
	host.method("Terrain", "ReplaceMaterial", function(t, region, res, from, to)
		local lo, size = grid(region, res)
		wets(to)
		edited(t)
		T.replace(lo, size, number(from), number(to))
	end)
	-- A crater empties the terrain within the blast radius, water aside.
	function host.crater(ws, at, radius)
		local t = ws:FindFirstChildOfClass("Terrain")
		if t and radius > 0 then
			edited(t)
			T.crater(at, radius)
		end
	end

	-- Voxels pass as six bytes each: the material, the slot, and how full of solid and of
	-- water they are, in 256ths.
	local BYTES = 6
	-- Checks a three-dimensional array as Studio does and calls each(value, i, j, k).
	local function array(values, name, size, each)
		local nx, ny, nz = size.X, size.Y, size.Z
		local function wrong(where, wanted)
			error(`Bad argument {name}{where} to 'WriteVoxels' ({wanted})`, 0)
		end
		if type(values) ~= "table" or #values ~= nx then
			wrong("", `{nx}x{ny}x{nz} array expected`)
		end
		for i = 1, nx do
			local plane = values[i]
			if type(plane) ~= "table" or #plane ~= ny then
				wrong(`[{i}]`, `{ny}x{nz} array expected`)
			end
			for j = 1, ny do
				local row = plane[j]
				if type(row) ~= "table" or #row ~= nz then
					wrong(`[{i}][{j}]`, `{nz}-element array expected`)
				end
				for k = 1, nz do
					local err = each(row[k], i, j, k)
					if err then
						wrong(`[{i}][{j}][{k}]`, err)
					end
				end
			end
		end
	end
	host.method("Terrain", "WriteVoxels", function(t, region, res, mats, fills)
		local lo, size = grid(region, res)
		local data = buffer.create(size.X * size.Y * size.Z * BYTES)
		local at, wet = 0, false
		array(mats, "materials", size, function(mat)
			local id = numbers[mat]
			if not id then
				if typeof(mat) ~= "EnumItem" or mat.EnumType ~= Enum.Material then
					return `Enum.Material expected, got {typeof(mat)}`
				end
				id = GRASS
			end
			buffer.writeu8(data, at, id)
			at += BYTES
			return nil
		end)
		at = 0
		array(fills, "occupancy", size, function(fill)
			if type(fill) ~= "number" then
				return `number expected, got {typeof(fill)}`
			end
			local id = buffer.readu8(data, at)
			if fill > 0 and id ~= AIR then
				local part = math.clamp(math.round(256 * fill), 1, 256)
				if id == WATER then
					wet = true
					buffer.writeu8(data, at, AIR)
					buffer.writeu16(data, at + 4, part)
				else
					buffer.writeu16(data, at + 2, part)
				end
			end
			at += BYTES
			return nil
		end)
		if wet then
			host.hasWater = true
		end
		edited(t)
		T.write(lo, size, data)
	end)
	host.method("Terrain", "ReadVoxels", function(_, region, res)
		local lo, size = grid(region, res)
		local data, at = T.read(lo, size), 0
		local mats, occs = { Size = size }, { Size = size }
		for i = 1, size.X do
			local mi, oi = {}, {}
			mats[i], occs[i] = mi, oi
			for j = 1, size.Y do
				local m, o = table.create(size.Z, air), table.create(size.Z, 0)
				mi[j], oi[j] = m, o
				for k = 1, size.Z do
					local solid, liquid = buffer.readu16(data, at + 2), buffer.readu16(data, at + 4)
					if solid > 0 then
						m[k], o[k] = materials[buffer.readu8(data, at)], solid / 256
					elseif liquid > 0 then
						m[k], o[k] = water, liquid / 256
					end
					at += BYTES
				end
			end
		end
		return mats, occs
	end)

	-- Material slots 2 to 63, set with SetMaterialSlot. Roblox draws the voxels of a reset
	-- slot with an invalid material; here they keep the base they last had.
	local slots = {}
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
		if typeof(base) ~= "EnumItem" or not numbers[base] or base == air or base == water then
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
		slots[i] = { base = base, variant = variant, color = color }
		T.slot(i, numbers[base])
		stale = true
	end)
	host.method("Terrain", "ResetMaterialSlot", function(_, i)
		slots[slotIndex(i, 2)] = nil
	end)

	-- Channels: a voxel's solid, by material or slot, how full of it it is, and its water.
	-- A full solid holds no water, so writing water with one keeps only the solid.
	local CHANNELS = { SolidMaterial = true, SolidMaterialIndex = true, SolidOccupancy = true, LiquidOccupancy = true }
	-- The channels count in 255ths.
	local function told(part)
		return if part >= 256 then 1 else part / 255
	end
	host.method("Terrain", "ReadVoxelChannels", function(_, region, res, wanted)
		local lo, size = grid(region, res)
		if type(wanted) ~= "table" then
			error(`Unable to cast {typeof(wanted)} to Array`, 2)
		end
		local out = { Size = size }
		for _, id in wanted do
			if not CHANNELS[id] then
				error(`Unknown channel id '{tostring(id)}'`, 0)
			end
			out[id] = { Size = size }
		end
		local data = T.read(lo, size)
		local function fill(grid, value)
			if not grid then
				return
			end
			local at = 0
			for i = 1, size.X do
				local plane = {}
				grid[i] = plane
				for j = 1, size.Y do
					local row = table.create(size.Z)
					plane[j] = row
					for k = 1, size.Z do
						row[k] = value(at)
						at += BYTES
					end
				end
			end
		end
		fill(out.SolidMaterial, function(at)
			return materials[buffer.readu8(data, at)]
		end)
		fill(out.SolidMaterialIndex, function(at)
			local slot = buffer.readu8(data, at + 1)
			if slot > 0 then
				return slot
			end
			return if buffer.readu16(data, at + 2) == 0 and buffer.readu16(data, at + 4) > 0 then 1 else 0
		end)
		fill(out.SolidOccupancy, function(at)
			return told(buffer.readu16(data, at + 2))
		end)
		fill(out.LiquidOccupancy, function(at)
			return told(buffer.readu16(data, at + 4))
		end)
		return out
	end)
	host.method("Terrain", "WriteVoxelChannels", function(t, region, res, channels)
		local lo, size = grid(region, res)
		if type(channels) ~= "table" then
			error(`Unable to cast {typeof(channels)} to Dictionary`, 2)
		end
		for id in channels do
			if id ~= "Size" and not CHANNELS[id] then
				error(`Unknown channel id '{tostring(id)}'`, 0)
			end
		end
		local mats, indices = channels.SolidMaterial, channels.SolidMaterialIndex
		local solids, liquids = channels.SolidOccupancy, channels.LiquidOccupancy
		if mats and indices then
			error("SolidMaterial and SolidMaterialIndex cannot be written together", 2)
		end
		local data = T.read(lo, size)
		local function each(grid, fn)
			if not grid then
				return
			end
			local at = 0
			local function sized(list, n, axis)
				if type(list) ~= "table" or #list ~= n then
					error(`Array of size {n + 1} expected for {axis} dimension`, 0)
				end
			end
			sized(grid, size.X, "X")
			for i = 1, size.X do
				sized(grid[i], size.Y, "Y")
				for j = 1, size.Y do
					sized(grid[i][j], size.Z, "Z")
					for k = 1, size.Z do
						fn(at, grid[i][j][k])
						at += BYTES
					end
				end
			end
		end
		local function part(v)
			if type(v) ~= "number" then
				error("Voxel occupancies must be numbers", 0)
			elseif v ~= v then
				return 0
			end
			local b = math.floor(v * 255) % 256
			return if b == 255 then 256 else b
		end
		-- Water written as a solid is water.
		local wet = {}
		each(mats, function(at, mat)
			if typeof(mat) ~= "EnumItem" or mat.EnumType ~= Enum.Material then
				error("SolidMaterial values must be materials", 0)
			end
			wet[at] = if mat == water then true else nil
			buffer.writeu8(data, at, number(mat))
			buffer.writeu8(data, at + 1, 0)
		end)
		each(indices, function(at, index)
			if type(index) ~= "number" or index % 1 ~= 0 or index < 0 or index > 63 then
				error(`Material slot {tostring(index)} is out of range`, 0)
			elseif index > 1 and not slots[index] then
				error(`Material slot {index} is not set`, 0)
			end
			buffer.writeu8(data, at, if index > 1 then numbers[slots[index].base] else AIR)
			buffer.writeu8(data, at + 1, if index > 1 then index else 0)
		end)
		each(solids, function(at, v)
			buffer.writeu16(data, at + 2, part(v))
		end)
		each(liquids, function(at, v)
			buffer.writeu16(data, at + 4, part(v))
		end)
		for at in wet do
			if buffer.readu16(data, at + 2) > 0 then
				buffer.writeu16(data, at + 4, buffer.readu16(data, at + 2))
			end
			buffer.writeu8(data, at, AIR)
		end
		if liquids or next(wet) ~= nil then
			host.hasWater = true
		end
		edited(t)
		T.write(lo, size, data)
	end)

	-- Terrain cells are 4 studs; cell (0, 0, 0) spans the origin to (4, 4, 4).
	host.method("Terrain", "WorldToCell", function(_, position)
		return (position / 4):Floor()
	end)
	host.method("Terrain", "CellCornerToWorld", function(_, x, y, z)
		return V(x, y, z) * 4
	end)
	host.method("Terrain", "CellCenterToWorld", function(_, x, y, z)
		return V(x, y, z) * 4 + Vector3.one * 2
	end)
	-- A point on a cell boundary lies in two to eight cells. These prefer an empty or a
	-- solid one, trying the cell WorldToCell returns first, then the lower neighbours.
	local function prefer(solid)
		return function(_, position)
			if typeof(position) ~= "Vector3" then
				error(`Unable to cast {typeof(position)} to Vector3`, 2)
			end
			local base = (position / 4):Floor()
			local steps = {}
			for _, axis in { "X", "Y", "Z" } do
				steps[axis] = if position[axis] / 4 == base[axis] then { 0, -1 } else { 0 }
			end
			for _, dx in steps.X do
				for _, dy in steps.Y do
					for _, dz in steps.Z do
						local cell = base + V(dx, dy, dz)
						local data = T.read(cell, Vector3.one)
						if (buffer.readu32(data, 2) > 0) == solid then
							return cell
						end
					end
				end
			end
			return base
		end
	end
	host.method("Terrain", "WorldToCellPreferEmpty", prefer(false))
	host.method("Terrain", "WorldToCellPreferSolid", prefer(true))
	host.method("Terrain", "CountCells", function()
		return T.count()
	end)

	-- A TerrainRegion keeps the voxels of the inclusive cell box it copied that are not
	-- empty, from its lower corner. It belongs to the side that made it.
	local regions = {}
	host.terrainRegions = regions
	host.method("Terrain", "CopyRegion", function(_, region)
		if typeof(region) ~= "Region3int16" then
			error(`Unable to cast {typeof(region)} to Region3int16`, 2)
		end
		local lo, hi = region.Min, region.Max
		lo, hi = V(lo.X, lo.Y, lo.Z), V(hi.X, hi.Y, hi.Z)
		local tr = Instance.new("TerrainRegion")
		regions[tr] = { size = (hi - lo + Vector3.one):Max(Vector3.zero), cells = T.copy(lo, hi) }
		return tr
	end)
	host.method("Terrain", "PasteRegion", function(t, tr, corner, pasteEmpty)
		if typeof(tr) ~= "Instance" or tr.ClassName ~= "TerrainRegion" then
			error(`Unable to cast {typeof(tr)} to TerrainRegion`, 2)
		elseif typeof(corner) ~= "Vector3int16" then
			error(`Unable to cast {typeof(corner)} to Vector3int16`, 2)
		elseif type(pasteEmpty) ~= "boolean" then
			error(`Unable to cast {typeof(pasteEmpty)} to bool`, 2)
		end
		edited(t)
		local copied = regions[tr]
		if copied then
			T.paste(copied.cells, V(corner.X, corner.Y, corner.Z), if pasteEmpty then copied.size else nil)
			host.hasWater = host.hasWater or copied.wet
		end
	end)
	host.method("Terrain", "Clear", function(t)
		edited(t)
		clear()
	end)

	-- Terrain saved in the place file.
	if host.savedTerrain and world:FindFirstChildOfClass("Terrain") then
		stale = T.load(host.savedTerrain)
		host.hasWater = stale or nil
		host.savedTerrain = nil
	end
	return clear, ensure
end
