-- Terrain. src/terrain.rs keeps the four-stud voxels, changes them as Studio does and
-- makes the surface between them; this gives scripts Terrain's methods. The surface takes
-- in edits when the simulation steps, as in Studio, so a query in the same frame finds what
-- was there before. A chunk's surface is made when something first looks near it, so a
-- large island costs little until then. Its solids and its water are bodies of their own.
--
-- Each client has a terrain of its own, a fork of the server's: its scripts change only
-- that, and what the server writes comes to it at the end of a frame.
--
-- `scene.solid(id, wet, store)` adds a body for a surface and `scene.gone(id)` takes one
-- away.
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
	-- What the voxels of a slot read as: those past the materials' own are Grass.
	local function named(slot)
		return materials[slot] or grass
	end

	-- A terrain: its voxels, its bodies, whether any surface waits to be made and whether
	-- edits wait for the step. Those of the clients are by their views, the server's is 0.
	local server = { T = T, bodies = {}, stale = false, pending = false, view = 0, slots = {}, version = 0 }
	local stores = { [0] = server }
	-- The one in the view that is looked at.
	local current = server
	local nextId = scene.nextId
	local look = host.look
	function host.look(view)
		current = stores[view] or server
		return look(view)
	end
	-- The voxels where the simulation is looking.
	function host.ground()
		return current.T
	end
	-- A Workspace's terrain.
	local function within(ws)
		if ws == world or not host.contextOf then
			return server
		end
		local c = host.contextOf(ws)
		return c and c.ground or server
	end
	function host.voxelsOf(ws)
		return within(ws).T
	end
	-- What a Terrain's methods work on.
	local function of(t)
		return within(t.Parent)
	end
	local function lose(store, id)
		store.bodies[id] = nil
		if store == server then
			for view in stores do
				if view ~= 0 then
					host.hide(view, id, false)
				end
			end
		end
		scene.gone(id)
		T.drop(id)
	end
	-- Makes the surfaces near a line that edits changed.
	local function ensure(a, b, pad, ws, cast)
		local store = if ws then within(ws) else current
		if not store.stale then
			return
		end
		local gone, made, left = store.T.build(a, b, pad, cast == true)
		store.stale = left
		if not gone then
			return
		end
		for _, id in gone do
			lose(store, id)
		end
		local ids = {}
		for i in made do
			ids[i] = nextId()
		end
		store.T.keep(ids)
		for i, wet in made do
			store.bodies[ids[i]] = true
			scene.solid(ids[i], wet, store)
			if store == server then
				for view in stores do
					if view ~= 0 then
						host.hide(view, ids[i], true)
					end
				end
			end
		end
	end
	function host.terrainWaits()
		if server.stale then
			return true
		end
		for _, store in stores do
			if store.own and store.stale then
				return true
			end
		end
		return false
	end
	-- Whether a client's scripts wrote in its terrain.
	function host.ownTerrain(view)
		local store = stores[view]
		return store ~= nil and store.own == true
	end
	local function settle(store)
		store.pending = false
		local gone, left = store.T.step()
		store.stale = left
		for _, id in gone do
			lose(store, id)
		end
	end
	-- The simulation's step takes in the edits before it.
	local function step()
		host.phases.ground = nil
		for _, store in stores do
			if store.pending then
				settle(store)
			end
		end
		host.stirWater()
	end
	host.settleTerrain = step
	local function touched(store)
		store.pending = true
		store.version += 1
		host.phases.ground = step
	end
	local function edited(t)
		assert(t.Parent, "This Terrain is not in a Workspace")
		local store = of(t)
		touched(store)
		if store ~= server and not store.own then
			store.own = true
			host.dyn.ownerChanged()
		end
		if store == server and server.told then
			host.terrainNews, host.phases.mail = true, true
		end
		return store.T
	end

	-- Gives a client its terrain: with all of the server's voxels, or, where they stream
	-- in, none yet. It cannot be stood on before the client's first step in Play.
	function host.forkTerrain(c, whole)
		local store = {
			T = T.fork(whole),
			bodies = {},
			stale = false,
			view = c.view,
			client = c,
			slots = table.clone(server.slots),
			version = 0,
			whole = whole,
		}
		store.terrain = c.game:GetService("Workspace"):FindFirstChildOfClass("Terrain")
		c.ground, stores[c.view], server.told = store, store, true
		for id in server.bodies do
			host.hide(c.view, id, true)
		end
		if host.playing then
			touched(store)
		else
			settle(store)
		end
	end
	function host.dropTerrain(c)
		local store = c.ground
		if store then
			stores[c.view], c.ground = nil, nil
			for id in store.bodies do
				lose(store, id)
			end
			for id in server.bodies do
				host.hide(c.view, id, false)
			end
		end
	end
	-- What changed in the server's terrain since the last time, or nil.
	function host.terrainChanges()
		host.terrainNews = nil
		return T.changes()
	end
	-- The chunks that a client may gain or lose, three numbers each, and a sign of when
	-- they last changed.
	function host.terrainKeys(c)
		local store = c.ground
		local sign = `{server.version},{store.version}`
		if store.sign ~= sign then
			store.sign, store.keys = sign, { T.keys(), store.T.keys() }
		end
		return store.keys, sign
	end
	-- Takes chunks as the server has them, and as nothing holds them.
	function host.cutTerrain(keys)
		return T.cut(keys)
	end
	local nothing
	function host.layTerrain(c, changes, held, ins, outs)
		local store = c.ground
		if not store then
			return
		end
		if outs and #outs > 0 then
			nothing = nothing or T.fork(false)
			store.T.lay(nothing.cut(outs))
		end
		if ins then
			store.T.lay(ins)
		end
		if changes then
			store.T.follow(changes, held)
		end
		touched(store)
	end
	-- The material of a surface at a place on it, or nil for other bodies.
	function host.terrainMaterial(id, at)
		return if scene.isGround(id) then materials[T.material(id, at) - 1] else nil
	end
	function host.inWater(at)
		return host.hasWater == true and current.T.wet(at)
	end
	-- The top of the highest water a box touches, or nil.
	function host.waterLevel(cf, size)
		return current.T.level(cf, size)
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

	-- Edits take about as long on os.clock as they took in Studio: a little for the call and
	-- some nanoseconds for each voxel of the box that holds what is written.
	local COST = {
		Block = 9,
		Ball = 8,
		Cylinder = 8,
		Wedge = 5,
		FillRegion = 5,
		ReplaceMaterial = 6,
		WriteVoxels = 12,
		PasteRegion = 1,
	}
	local function spend(what, size)
		host.spend(3e-5 + size.X * size.Y * size.Z * COST[what] * 1e-9)
	end

	host.method("Terrain", "FillBall", function(t, at, r, mat)
		if r ~= r then
			error("Extents cannot be empty", 0)
		end
		wets(mat)
		edited(t).fill("Ball", CFrame.new(at), Vector3.one * (2 * r), number(mat))
		spend("Ball", Vector3.one * (r / 2))
	end)
	local function shaped(kind)
		return function(t, cf, size, mat)
			if not (size.X > 0 and size.Y > 0 and size.Z > 0) then
				error("Extents cannot be empty", 0)
			end
			wets(mat)
			edited(t).fill(kind, cf, size, number(mat))
			spend(kind, (cf.XVector:Abs() * size.X + cf.YVector:Abs() * size.Y + cf.ZVector:Abs() * size.Z) / 4)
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
		edited(t).fillRegion(lo, size, number(mat))
		spend("FillRegion", size)
	end)
	-- Replacing Water changes a voxel's water, which becomes the new material only where
	-- no solid shares the voxel; a solid replaced with Water takes the place of its water.
	host.method("Terrain", "ReplaceMaterial", function(t, region, res, from, to)
		local lo, size = grid(region, res)
		wets(to)
		edited(t).replace(lo, size, number(from), number(to))
		spend("ReplaceMaterial", size)
	end)
	-- A crater empties the terrain within the blast radius, water aside.
	function host.crater(ws, at, radius)
		local t = ws:FindFirstChildOfClass("Terrain")
		if t and radius > 0 then
			edited(t).crater(at, radius)
		end
	end

	-- Voxels pass as six bytes each: the slot, nothing, and how full of solid and of
	-- water they are, in 256ths.
	local BYTES = 6
	-- Checks a three-dimensional array as Studio does and hands each row to each(row, count),
	-- which gives the place and the fault of the first wrong value in it.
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
				local k, err = each(row, nz)
				if err then
					wrong(`[{i}][{j}][{k}]`, err)
				end
			end
		end
	end
	host.method("Terrain", "WriteVoxels", function(t, region, res, mats, fills)
		local lo, size = grid(region, res)
		local data = buffer.create(size.X * size.Y * size.Z * BYTES)
		local at, wet = 0, false
		array(mats, "materials", size, function(row, count)
			local last, id
			for k = 1, count do
				local mat = row[k]
				if mat == nil or mat ~= last then
					id = numbers[mat]
					if not id then
						if typeof(mat) ~= "EnumItem" or mat.EnumType ~= Enum.Material then
							return k, `Enum.Material expected, got {typeof(mat)}`
						end
						id = GRASS
					end
					last = mat
				end
				buffer.writeu8(data, at, id)
				at += BYTES
			end
			return nil
		end)
		at = 0
		array(fills, "occupancy", size, function(row, count)
			for k = 1, count do
				local fill = row[k]
				if type(fill) ~= "number" then
					return k, `number expected, got {typeof(fill)}`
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
			end
			return nil
		end)
		if wet then
			host.hasWater = true
		end
		edited(t).write(lo, size, data)
		spend("WriteVoxels", size)
	end)
	host.method("Terrain", "ReadVoxels", function(t, region, res)
		local lo, size = grid(region, res)
		local data, at = of(t).T.read(lo, size), 0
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
						m[k], o[k] = named(buffer.readu8(data, at)), solid / 256
					elseif liquid > 0 then
						m[k], o[k] = water, liquid / 256
					end
					at += BYTES
				end
			end
		end
		return mats, occs
	end)

	-- The materials share 64 slots with what SetMaterialSlot makes. Air and Water have the
	-- first two, and each of the others has one of its own until that is set to another.
	-- What a slot is made of: nil where it was never set, false once it was reset.
	local function slotOf(store, t, i)
		local slot = store.slots[i]
		if slot == nil and materials[i] then
			local color = if i < 2 then Color3.new() else t:GetMaterialColor(materials[i])
			return { base = materials[i], variant = "", color = color }
		end
		return slot
	end
	function host.slotOf(t, i)
		return slotOf(of(t), t, i)
	end
	local rawColor
	local function paint(t, mat, color)
		rawColor = rawColor or host.rawGet(t, "SetMaterialColor")
		rawColor(t, mat, color)
	end
	local function fillSlot(store, i, slot)
		store.slots[i] = slot
		store.T.slot(i, if slot then numbers[slot.base] else GRASS)
		touched(store)
	end
	-- The server's slots and material colors go to the clients all together.
	local function share(t)
		if t.Parent ~= world or not host.tell then
			return
		end
		local colors, slots = {}, table.clone(server.slots)
		for i = 2, #materials do
			colors[materials[i]] = t:GetMaterialColor(materials[i])
		end
		for _, store in stores do
			if store.client then
				host.tell(store.client, function()
					for mat, color in colors do
						paint(store.terrain, mat, color)
					end
					for i = 2, 63 do
						if store.slots[i] ~= slots[i] then
							fillSlot(store, i, slots[i])
						end
					end
				end)
			end
		end
	end
	host.instead = host.instead or {}
	function host.instead.SetMaterialColor(t, mat, color)
		paint(t, mat, color)
		if t.Parent then
			local store, i = of(t), numbers[mat]
			local slot = store.slots[i]
			if slot and slot.base == mat then
				store.slots[i] = { base = mat, variant = slot.variant, color = color }
			end
			share(t)
		end
	end
	local function slotIndex(i, change)
		if type(i) ~= "number" then
			error(`Unable to cast {typeof(i)} to int`, 3)
		end
		i = math.floor(i + 0.5)
		if i < 0 or i > 63 then
			error("slotIndex is out of range", 3)
		elseif change and i < 2 then
			error(`Air and water slots cannot be {change}`, 3)
		end
		return i
	end
	host.method("Terrain", "GetMaterialSlot", function(t, i)
		local slot = slotOf(of(t), t, slotIndex(i))
		if slot then
			return slot.base, slot.variant, slot.color
		end
		return
	end)
	host.method("Terrain", "SetMaterialSlot", function(t, i, base, variant, color)
		i = slotIndex(i, "set")
		variant = if type(variant) == "number" then tostring(variant) else variant
		if typeof(base) == "string" then
			local ok, item = pcall(function()
				return Enum.Material[base]
			end)
			base = if ok then item else base
		end
		if typeof(base) ~= "EnumItem" then
			error(`Unable to cast {typeof(base)} to token`, 2)
		elseif type(variant) ~= "string" then
			error(`Unable to cast {typeof(variant)} to string`, 2)
		elseif typeof(color) ~= "Color3" then
			error(`Unable to cast {typeof(color)} to Color3`, 2)
		elseif base == air or base == water then
			error("Custom air and water slots cannot be set", 2)
		elseif not numbers[base] then
			error("baseMaterial is not a terrain material", 2)
		elseif variant ~= "" and not host.variantOf(t, base, variant) then
			error(`MaterialVariant '{variant}' not found for the specified base material`, 2)
		end
		fillSlot(of(t), i, { base = base, variant = variant, color = color })
		share(t)
	end)
	host.method("Terrain", "ResetMaterialSlot", function(t, i)
		i = slotIndex(i, "reset")
		local store = of(t)
		if slotOf(store, t, i) then
			fillSlot(store, i, false)
			share(t)
		end
	end)
	-- The MaterialVariant of a name for a material, where a Terrain is.
	function host.variantOf(t, base, name)
		local game = t:FindFirstAncestorOfClass("DataModel")
		for _, o in if game then game:GetService("MaterialService"):GetDescendants() else {} do
			if o.Name == name and o:IsA("MaterialVariant") and o.BaseMaterial == base then
				return o
			end
		end
		return nil
	end

	-- Channels: a voxel's solid, by material or slot, how full of it it is, and its water.
	-- A full solid holds no water, so writing water with one keeps only the solid.
	local CHANNELS = { SolidMaterial = true, SolidMaterialIndex = true, SolidOccupancy = true, LiquidOccupancy = true }
	-- The channels count in 255ths.
	local function told(part)
		return if part >= 256 then 1 else part / 255
	end
	host.method("Terrain", "ReadVoxelChannels", function(t, region, res, wanted)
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
		local data = of(t).T.read(lo, size)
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
			return named(buffer.readu8(data, at))
		end)
		fill(out.SolidMaterialIndex, function(at)
			return buffer.readu8(data, at)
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
		local slots = of(t).slots
		local mats, indices = channels.SolidMaterial, channels.SolidMaterialIndex
		local solids, liquids = channels.SolidOccupancy, channels.LiquidOccupancy
		if mats and indices then
			error("Cannot specify both SolidMaterial and SolidMaterialIndex in the same write", 2)
		end
		local data = of(t).T.read(lo, size)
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
		end)
		each(indices, function(at, index)
			if type(index) ~= "number" then
				error("SolidMaterialIndex values must be numbers", 0)
			elseif index < 0 or index > 255 then
				error(`SolidMaterialIndex value {index} out of range [0, 255]`, 0)
			end
			index //= 1
			if index > 63 then
				error("Out-of-bounds slot index can not be written", 0)
			elseif slots[index] == nil and not materials[index] then
				error("Empty slot can not be written", 0)
			end
			wet[at] = if index == WATER then true else nil
			buffer.writeu8(data, at, index)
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
		edited(t).write(lo, size, data)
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
		return function(t, position)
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
						local data = of(t).T.read(cell, Vector3.one)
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
	host.method("Terrain", "CountCells", function(t)
		return of(t).T.count()
	end)

	-- A TerrainRegion keeps the voxels of the inclusive cell box it copied that are not
	-- empty, from its lower corner. It belongs to the side that made it.
	local regions = {}
	host.terrainRegions = regions
	host.method("Terrain", "CopyRegion", function(t, region)
		if typeof(region) ~= "Region3int16" then
			error(`Unable to cast {typeof(region)} to Region3int16`, 2)
		end
		local lo, hi = region.Min, region.Max
		lo, hi = V(lo.X, lo.Y, lo.Z), V(hi.X, hi.Y, hi.Z)
		local tr = Instance.new("TerrainRegion")
		regions[tr] = { size = (hi - lo + Vector3.one):Max(Vector3.zero), cells = of(t).T.copy(lo, hi) }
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
		local into = edited(t)
		local copied = regions[tr]
		if copied then
			into.paste(copied.cells, V(corner.X, corner.Y, corner.Z), if pasteEmpty then copied.size else nil)
			host.hasWater = host.hasWater or copied.wet
			spend("PasteRegion", copied.size)
		end
	end)
	host.method("Terrain", "Clear", function(t)
		edited(t).clear()
	end)

	-- Terrain saved in the place file.
	local terrain = world:FindFirstChildOfClass("Terrain")
	for i = 1, if terrain then #host.savedSlots else 0, 4 do
		local slot, c, base, variant = table.unpack(host.savedSlots, i, i + 3)
		local color, own = Color3.fromRGB(c[1], c[2], c[3]), materials[slot]
		if own and slot > 1 then
			paint(terrain, own, color)
		end
		base = Enum.Material:FromValue(base)
		if variant == "__RBX_InvalidMaterialVariant__" then
			fillSlot(server, slot, false)
		elseif numbers[base] and slot > 1 and (base ~= own or variant ~= "") then
			fillSlot(server, slot, { base = base, variant = variant, color = color })
		end
	end
	if host.savedTerrain and world:FindFirstChildOfClass("Terrain") then
		if T.load(host.savedTerrain) then
			host.hasWater = true
			settle(server)
		end
		host.savedTerrain = nil
	end
	return ensure
end
