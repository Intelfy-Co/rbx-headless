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
	-- saved union is the operations saved in it, or else its collision hulls.
	local function paint(p)
		local c = p.Color
		return 0x1000000 + math.round(c.R * 255) * 65536 + math.round(c.G * 255) * 256 + math.round(c.B * 255)
	end
	local function operand(frame, p)
		local solid = host.savedOperations(p) or host.solidOf(p)
		local kind = "Block"
		if p:IsA("Part") then
			kind = p.Shape.Name
		elseif p:IsA("WedgePart") or p:IsA("CornerWedgePart") then
			kind = p.ClassName
		end
		return { cf = frame:ToObjectSpace(p.CFrame), size = p.Size, kind = kind, solid = solid, paint = paint(p), over = p:IsA("PartOperation") and p.UsePartColor }
	end
	-- A part operation saves its operands as a model in ChildData2, or ChildData in
	-- older places, in its own space at its InitialSize: the parts it joins, or with an
	-- IntersectOperation meets, and a NegateOperation around each part it cuts, whose
	-- own operands are saved the same way. Studio wrote the fixtures this was read from
	-- on 2026-12-22. Nil when there are none, or one's geometry is not known.
	local rebuilt, PRIMITIVE = {}, { Part = true, WedgePart = true, CornerWedgePart = true, Seat = true, VehicleSeat = true, SpawnLocation = true }
	local DEPTH = 32
	local function text(p, key)
		local ok, v = pcall(host.rawGet, p, key)
		return if ok and type(v) == "string" then v else ""
	end
	local function rebuild(p, data, depth)
		if depth > DEPTH then
			return nil
		end
		local kept, cut = {}, {}
		for _, child in host.modelInstances(data) do
			local class = child.ClassName
			local solid = nil
			if child:IsA("PartOperation") then
				solid = host.savedOperations(child, depth + 1) or host.solidOf(child)
			elseif class == "MeshPart" then
				solid = host.solidOf(child)
			elseif not PRIMITIVE[class] then
				return nil
			end
			if not solid and not PRIMITIVE[class] then
				return nil
			end
			table.insert(
				if class == "NegateOperation" then cut else kept,
				{ cf = child.CFrame, size = child.Size, kind = if class == "Part" then child.Shape.Name elseif class == "WedgePart" or class == "CornerWedgePart" then class else "Block", solid = solid, paint = paint(child), over = class ~= "NegateOperation" and child:IsA("PartOperation") and child.UsePartColor }
			)
		end
		if #kept == 0 then
			return nil
		end
		local row = host.solidModel(if p.ClassName == "IntersectOperation" then "Intersect" else "Union", kept, false, false)[1]
		if row and #cut > 0 then
			table.insert(cut, 1, { cf = CFrame.identity, size = row.size, kind = "Block", solid = row.solid })
			row = host.solidModel("Subtract", cut, false, false)[1]
		end
		-- The operations must leave the box the part was saved with.
		if not row or (row.size - host.rawGet(p, "InitialSize")).Magnitude > 0.02 * row.size.Magnitude then
			return nil
		end
		return row.solid
	end
	function host.savedOperations(p, depth)
		if not p:IsA("PartOperation") or string.find(text(p, "PhysicsData"), "^solid:") then
			return nil
		end
		local data = text(p, "ChildData2")
		if data == "" then
			data = text(p, "ChildData")
		end
		if data == "" then
			return nil
		end
		local key = `{p.ClassName}:{data}`
		if rebuilt[key] == nil then
			local ok, solid = pcall(rebuild, p, data, depth or 0)
			rebuilt[key] = ok and solid or false
		end
		return rebuilt[key] or nil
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
		if typeof(p) ~= "Instance" or not (p:IsA("Part") or p:IsA("WedgePart") or p:IsA("CornerWedgePart") or p:IsA("PartOperation")) then
			error(`{what}: only Parts, wedges and part operations are supported, got {if typeof(p) == "Instance" then p.ClassName else typeof(p)}`, 4)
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
			for _, p in { base, table.unpack(parts) } do
				if not p.Archivable then
					error(`Part {p.Name} is not archivable. CSG depends on the clone feature for async processing and thus needs parts to be archivable`, 2)
				end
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
	-- A part swept along CFrames: the convex hulls of it at each two neighbors, together,
	-- or its hull at the only one, as Roblox documents. Studio crashes on this method, so
	-- where the result's CFrame lies is a guess: the middle of its box, not turned.
	method("GeometryService", "SweepPartAsync", function(_, part, path, given)
		if part == nil then
			error("Argument 1 missing or nil", 2)
		elseif path == nil then
			error("Argument 2 missing or nil", 2)
		elseif typeof(part) ~= "Instance" or not part:IsA("BasePart") then
			error("Argument 1 is invalid: expected 'BasePart' instance type", 2)
		elseif type(path) ~= "table" then
			error(`Unable to cast {typeof(path)} to Array`, 2)
		end
		solidPart(part, "SweepPartAsync")
		if type(given) == "table" and given.SplitApart ~= nil then
			error("Key 'SplitApart' is not a valid option.", 2)
		end
		local set = options(given, "option.")
		if #path == 0 then
			error("GeometryService:SweepPartAsync: `cframes` is empty.", 2)
		end
		for _, cf in path do
			if typeof(cf) ~= "CFrame" then
				error("GeometryService:SweepPartAsync: `cframes` contains a non-CFrame value.", 2)
			end
		end
		local source = operand(part.CFrame, part)
		env.task.wait()
		local row = host.solidSweep(source, path) or error("SweepPartAsync failed: the sweep has no volume", 2)
		local out = result("MeshPart", "MeshPart", part, row)
		for key in FIDELITY do
			out[key] = set[key]
		end
		out.CFrame = CFrame.new(row.offset)
		return out
	end)
	-- What to move from a part onto the results of an operation on it. Studio's rows,
	-- read on 2026-12-22: each attachment goes to the nearest result, the first of
	-- equals, unless that is farther from it than the part was by more than `tolerance`;
	-- welds follow WeldConstraintPreserve, touching within 0.05 studs; and
	-- NoCollisionConstraints go to every result.
	local PRESERVE = Enum.WeldConstraintPreserve
	method("GeometryService", "CalculateConstraintsToPreserve", function(_, source, results, given)
		if results == nil then
			error("Argument 2 missing or nil", 2)
		elseif type(results) ~= "table" then
			error(`Unable to cast {if type(results) == "number" then "double" else typeof(results)} to Array`, 2)
		elseif source == nil then
			error("CalculateConstraintsToPreserve: source cannot be nil", 2)
		elseif typeof(source) ~= "Instance" then
			error("Unable to cast value to Object", 2)
		elseif not source:IsA("BasePart") then
			error("CalculateConstraintsToPreserve Error: source input must be a BasePart", 2)
		end
		for _, p in results do
			if typeof(p) ~= "Instance" then
				error("Unable to cast value to Object", 2)
			elseif not p:IsA("BasePart") then
				error("CalculateConstraintsToPreserve Error: parts in destination input must be a BasePart", 2)
			end
		end
		if given ~= nil and type(given) ~= "table" then
			error(`Unable to cast {if type(given) == "number" then "double" else typeof(given)} to Dictionary`, 2)
		end
		local tolerance, welds, drop = 0, PRESERVE.Touching, true
		for key, v in given or {} do
			if type(key) == "number" then
				error("Unable to cast Array to Dictionary", 2)
			elseif key == "tolerance" then
				tolerance = tonumber(v) or error("argument for Key 'tolerance' needs to be a float", 2)
			elseif key == "weldConstraintPreserve" then
				local item = if type(v) == "string" then PRESERVE:FromName(v) else v
				if typeof(item) ~= "EnumItem" or item.EnumType ~= PRESERVE then
					error("argument for Key 'weldConstraintPreserve' needs to be a Enum.WeldConstraintPreserve", 2)
				end
				welds = item
			elseif key == "dropAttachmentsWithoutConstraints" then
				drop = v ~= false
			else
				error(`Key '{tostring(key)}' is not a valid member of CSGConstraintOptions`, 2)
			end
		end
		-- A solid's own geometry, whatever it collides as.
		local function kind(p)
			local id = host.solidOf(p)
			return if id then `solid:{id}:P` else host.shapeKind(p)
		end
		local kinds = {}
		for i, p in results do
			kinds[i] = kind(p)
		end
		local function away(p, shape, at)
			return (host.closestPoint(p.CFrame, p.Size, shape, at) - at).Magnitude
		end
		-- Where a constraint goes when what held it to the source goes to `part`.
		local function parentOf(c, part)
			local parent = c.Parent
			if parent == source or (parent and parent:IsDescendantOf(source)) then
				return part
			end
			return if parent and parent:IsA("BasePart") then parent else nil
		end
		local rows = {}
		local model = source:FindFirstAncestorOfClass("DataModel") or env.game
		local using = {}
		for _, c in model:GetDescendants() do
			if c:IsA("Constraint") then
				for _, a in { c.Attachment0 or false, c.Attachment1 or false } do
					if a and a.Parent == source then
						using[a] = using[a] or {}
						if not table.find(using[a], c) then
							table.insert(using[a], c)
						end
					end
				end
			end
		end
		local own = kind(source)
		for _, a in source:GetChildren() do
			if not a:IsA("Attachment") or (drop and not using[a]) then
				continue
			end
			local at = source.CFrame * a.Position
			local best, near = nil, math.huge
			for i, p in results do
				local d = away(p, kinds[i], at)
				if d < near - 1e-4 then
					best, near = p, d
				end
			end
			if near - away(source, own, at) > tolerance + 1e-4 then
				best = nil
			end
			for _, c in using[a] or {} do
				table.insert(rows, {
					Attachment = a,
					AttachmentParent = best,
					Constraint = c,
					ConstraintParent = if best then parentOf(c, best) else nil,
				})
			end
			if not using[a] then
				table.insert(rows, { Attachment = a, AttachmentParent = best })
			end
		end
		local function swap(p, part)
			return if p == source then part else p
		end
		local none = host.jointsOf(source, function(j)
			return j.ClassName == "NoCollisionConstraint"
		end)
		-- The reference lists these keys as NoCollisionConstraintParent and so on; Studio
		-- returns them under the shorter names.
		for i = #none, 1, -1 do
			local c = none[i]
			for _, p in results do
				table.insert(rows, {
					NoCollisionConstraint = c,
					NoCollisionParent = parentOf(c, p),
					NoCollisionPart0 = swap(c.Part0, p),
					NoCollisionPart1 = swap(c.Part1, p),
				})
			end
		end
		if welds == PRESERVE.None then
			return rows
		end
		for _, w in host.jointsOf(source, function(j)
			return j.ClassName == "WeldConstraint"
		end) do
			local other = if w.Part0 == source then w.Part1 else w.Part0
			local kept = false
			for i, p in results do
				if
					welds == PRESERVE.All
					or host.shapeGap(p.CFrame, p.Size, kinds[i], other.CFrame, other.Size, kind(other)) <= 0.05
				then
					kept = true
					table.insert(rows, {
						WeldConstraint = w,
						WeldConstraintParent = parentOf(w, p),
						WeldConstraintPart0 = swap(w.Part0, p),
						WeldConstraintPart1 = swap(w.Part1, p),
					})
				end
			end
			if not kept then
				table.insert(rows, { WeldConstraint = w, WeldConstraintPart0 = w.Part0, WeldConstraintPart1 = w.Part1 })
			end
		end
		return rows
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
