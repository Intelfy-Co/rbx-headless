-- Solid modeling: BasePart UnionAsync, SubtractAsync and IntersectAsync, and
-- GeometryService's versions. src/solid.rs works the geometry out as exact convex
-- pieces. A result names its solid in its PhysicsData, so clones and clients share it.
-- Behavior was read in Studio on 2026-12-21.
return function(host, env)
	local method = host.method
	local COPIED = {
		"Color",
		"Material",
		"MaterialVariant",
		"Reflectance",
		"Transparency",
		"CanCollide",
		"Anchored",
		"CustomPhysicalProperties",
	}
	local UNKNOWN = "CSG: One of the primitives was of unknown type (error -4)"
	-- What an operand is made of: a solid an operation left, or a primitive's kind. A
	-- union saved in the place, whose mesh is not read, counts as its box.
	local function operand(frame, p)
		local solid = host.solidOf(p)
		local kind = "Block"
		if p:IsA("Part") then
			kind = p.Shape.Name
		elseif p:IsA("WedgePart") or p:IsA("CornerWedgePart") then
			kind = p.ClassName
		end
		return { cf = frame:ToObjectSpace(p.CFrame), size = p.Size, kind = kind, solid = solid }
	end
	local function result(class, name, base, row)
		local out = Instance.new(class)
		out.Name = name
		for _, key in COPIED do
			if base[key] ~= nil then
				out[key] = base[key]
			end
		end
		host.rawSet(out, "PhysicsData", `solid:{row.solid}`)
		host.rawSet(out, "InitialSize", row.size)
		out.Size = row.size
		return out
	end

	local function check(p, what)
		if typeof(p) ~= "Instance" or not (p:IsA("Part") or p:IsA("PartOperation")) then
			error(`{what}: only Parts and part operations are supported, got {if typeof(p) == "Instance" then p.ClassName else typeof(p)}`, 4)
		end
	end
	local function enum(value, kind, n, name)
		if value ~= nil and (typeof(value) ~= "EnumItem" or value.EnumType ~= kind) then
			error(`invalid argument #{n} to '{name}' ({tostring(kind)} expected, got {typeof(value)})`, 3)
		end
		return value
	end
	local FIDELITY = {
		CollisionFidelity = { Enum.CollisionFidelity, Enum.CollisionFidelity.Default },
		RenderFidelity = { Enum.RenderFidelity, Enum.RenderFidelity.Automatic },
		FluidFidelity = { Enum.FluidFidelity, Enum.FluidFidelity.Automatic },
	}
	local function options(given, message)
		local out = { SplitApart = true }
		for key, pair in FIDELITY do
			out[key] = pair[2]
		end
		if given ~= nil and type(given) ~= "table" then
			error(`Unable to cast {typeof(given)} to Dictionary`, 3)
		end
		for key, v in given or {} do
			local pair = FIDELITY[key]
			if key == "SplitApart" then
				out.SplitApart = v ~= false
			elseif not pair then
				error(`Key '{key}' is not a valid {message}`, 3)
			elseif typeof(v) == "EnumItem" and v.EnumType == pair[1] then
				out[key] = v
			else
				local item = if type(v) == "string" then pair[1]:FromName(v) elseif type(v) == "number" then pair[1]:FromValue(v) else nil
				out[key] = item or error(`Unable to cast {typeof(v)} to {key}`, 3)
			end
		end
		return out
	end
	local function solidPart(p, name)
		if typeof(p) ~= "Instance" then
			error("Unable to cast value to Object", 3)
		elseif p:IsA("MeshPart") and not host.solidOf(p) then
			error(`{name}: only MeshParts that solid modeling made have geometry here`, 3)
		elseif
			not (p:IsA("Part") or p:IsA("WedgePart") or p:IsA("CornerWedgePart") or p:IsA("Seat") or p:IsA("VehicleSeat") or p:IsA("PartOperation") or p:IsA("MeshPart"))
			or p.ClassName == "NegateOperation"
			or (p:IsA("PartOperation") and not host.solidOf(p) and not host.savedSolid(p))
		then
			error(UNKNOWN, 3)
		end
		return p
	end
	for name, op in { UnionAsync = "Union", SubtractAsync = "Subtract", IntersectAsync = "Intersect" } do
		-- The older methods give one part, centered on its own box.
		method("BasePart", name, function(base, parts, collision, render)
			enum(collision, Enum.CollisionFidelity, 2, name)
			enum(render, Enum.RenderFidelity, 3, name)
			if type(parts) ~= "table" then
				error(`Unable to cast {typeof(parts)} to Instances`, 2)
			end
			check(base, name)
			local frame = base.CFrame
			local list = { operand(frame, base) }
			local linked = base:FindFirstAncestorOfClass("DataModel") ~= nil
			for _, p in parts do
				check(p, name)
				table.insert(list, operand(frame, p))
				linked = linked or p:FindFirstAncestorOfClass("DataModel") ~= nil
			end
			if not linked then
				error("CSG API requires at least one object to be linked to a DataModel", 2)
			end
			env.task.wait()
			local row = host.solidModel(op, list, false, true)[1]
			if not row then
				error(`{name} failed: the operation leaves no geometry`, 2)
			end
			local intersect = op == "Intersect"
			local out = result(if intersect then "IntersectOperation" else "UnionOperation", if intersect then "Intersect" else "Union", base, row)
			out.CollisionFidelity = collision or Enum.CollisionFidelity.Default
			out.RenderFidelity = render or Enum.RenderFidelity.Automatic
			out.CFrame = frame * CFrame.new(row.offset)
			return out
		end)

		-- GeometryService's results keep the main part's CFrame, with their geometry off
		-- its center, and come apart into one part for each connected solid unless
		-- SplitApart is false. An operation that leaves nothing gives an empty list.
		method("GeometryService", name, function(_, base, parts, given)
			if base == nil then
				error("Argument 1 missing or nil", 2)
			elseif parts == nil then
				error("Argument 2 missing or nil", 2)
			elseif type(parts) ~= "table" then
				error(`Unable to cast {typeof(parts)} to Instances`, 2)
			end
			solidPart(base, name)
			local set = options(given, "member of CSGOptions")
			local frame = base.CFrame
			local list = { operand(frame, base) }
			-- A MeshPart among the operands makes the results MeshParts.
			local mesh = base:IsA("MeshPart")
			for _, p in parts do
				table.insert(list, operand(frame, solidPart(p, name)))
				mesh = mesh or p:IsA("MeshPart")
			end
			env.task.wait()
			local out = {}
			local intersect = op == "Intersect"
			for i, row in host.solidModel(op, list, set.SplitApart, false) do
				local part = result(if mesh then "MeshPart" elseif intersect then "IntersectOperation" else "UnionOperation", if intersect then "Intersection" else "Union", base, row)
				for key in FIDELITY do
					part[key] = set[key]
				end
				part.CFrame = frame
				out[i] = part
			end
			return out
		end)
	end
	-- FragmentAsync breaks a part into voronoi cells, one MeshPart for each site or group
	-- of sites, or for each connected solid of one unless SplitApart is false.
	method("GeometryService", "FragmentAsync", function(_, part, sites, given)
		if part == nil then
			error("Argument 1 missing or nil", 2)
		elseif sites == nil then
			error("Argument 2 missing or nil", 2)
		elseif typeof(part) ~= "Instance" or not part:IsA("BasePart") then
			error("Argument 1 is invalid: expected 'BasePart' instance type", 2)
		elseif type(sites) ~= "table" then
			error(`Unable to cast {typeof(sites)} to Array`, 2)
		end
		solidPart(part, "FragmentAsync")
		local set = options(given, "option.")
		local frame = part.CFrame
		local function at(site)
			if typeof(site) ~= "Vector3" then
				error("GeometryService:FragmentAsync: `sites` contains a non-Vector3 value.", 3)
			end
			return frame:PointToObjectSpace(site)
		end
		local groups, grouped = {}, false
		for i, site in sites do
			if type(site) == "table" then
				grouped = true
				groups[i] = {}
				for j, inner in site do
					groups[i][j] = at(inner)
				end
			else
				groups[i] = { at(site) }
			end
		end
		env.task.wait()
		local out = {}
		for i, row in host.solidFragment(operand(frame, part), groups, set.SplitApart) do
			local piece = result("MeshPart", "MeshPart", part, row)
			for key in FIDELITY do
				piece[key] = set[key]
			end
			-- Among grouped sites, a cell of its own site is convex and collides as its hull.
			if grouped and #groups[row.index] == 1 then
				piece.CollisionFidelity = Enum.CollisionFidelity.Hull
			end
			piece.CFrame = frame
			out[i] = { Instance = piece, Index = row.index }
		end
		return out
	end)
	-- The jittered grid of sites Roblox's documentation gives as Luau, on the run's seed.
	local rng
	method("GeometryService", "GenerateFragmentSites", function(_, part, given)
		if part == nil then
			error("Argument 1 missing or nil", 2)
		elseif typeof(part) ~= "Instance" or not part:IsA("BasePart") then
			error("Argument 1 is invalid: expected 'BasePart' instance type", 2)
		elseif given ~= nil and type(given) ~= "table" then
			error(`Unable to cast {typeof(given)} to Dictionary`, 2)
		end
		local KINDS = { SiteSpacing = "number", Origin = "Vector3", Radius = "number" }
		for key, v in given or {} do
			if not KINDS[key] then
				error(`Key '{key}' is not a valid option.`, 2)
			elseif typeof(v) ~= KINDS[key] then
				error(`Unable to cast {typeof(v)} to {KINDS[key]}`, 2)
			end
		end
		given = given or {}
		local spacing, origin, radius = given.SiteSpacing, given.Origin, given.Radius
		if (origin == nil) ~= (radius == nil) then
			error("GeometryService:GenerateFragmentSites: Either both origin and radius should be provided, or neither.", 2)
		elseif spacing and not (spacing > 0) then
			error("GeometryService:GenerateFragmentSites: SiteSpacing must be a positive number.", 2)
		end
		rng = rng or env.Random.new(host.seed + 6421)
		local size, frame = part.Size, part.ExtentsCFrame
		spacing = spacing or (if radius then radius * 0.5 else (size.X * size.Y * size.Z / 5) ^ (1 / 3))
		local center, counts = Vector3.zero, nil
		if radius then
			center = frame:PointToObjectSpace(origin)
			counts = Vector3.one * (math.ceil(radius * 2 / spacing) + 3)
		else
			counts = (size / spacing):Ceil()
		end
		local first = center - counts * spacing / 2 + Vector3.one * spacing / 2
		local out, outside = {}, {}
		for x = 0, counts.X - 1 do
			for y = 0, counts.Y - 1 do
				for z = 0, counts.Z - 1 do
					local shell = x == 0 or x == counts.X - 1 or y == 0 or y == counts.Y - 1 or z == 0 or z == counts.Z - 1
					local jitter = spacing / 2 * (if shell and radius then 0.866 else 1)
					local offset = Vector3.new(rng:NextNumber(-1, 1), rng:NextNumber(-1, 1), rng:NextNumber(-1, 1)) * jitter
					local site = frame * (first + Vector3.new(x, y, z) * spacing + offset)
					table.insert(if radius and (site - origin).Magnitude >= radius then outside else out, site)
				end
			end
		end
		-- Around a point, the first entry groups the sites outside the radius.
		if radius then
			table.insert(out, 1, outside)
		end
		return out
	end)
	-- Taking another operation's geometry sets the part's size to the source's
	-- InitialSize, the size it was made at, and keeps everything else, as in Studio. A
	-- part operation made with Instance.new has no geometry, which leaves a 1-stud
	-- cube; a source that is not a part operation, or nil, changes nothing.
	method("PartOperation", "SubstituteGeometry", function(part, source)
		if source ~= nil and typeof(source) ~= "Instance" then
			error("Unable to cast value to Object", 2)
		end
		if source == nil or not source:IsA("PartOperation") then
			return
		end
		local size = host.rawGet(source, "InitialSize")
		host.rawSet(part, "InitialSize", size)
		local id = host.solidOf(source)
		part.PhysicsData = if id then `solid:{id}` else host.rawGet(source, "PhysicsData")
		part.Size = size
	end)
end
