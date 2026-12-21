-- BasePart UnionAsync, SubtractAsync and IntersectAsync. No mesh is built: the
-- result is a box in the calling part's frame around the geometry the operation
-- leaves, and it collides and is queried as that box. Bounds are exact for blocks
-- aligned with the calling part; other shapes count by their bounding boxes, and a
-- part subtracted away only removes the cells it fully covers.
return function(host, env)
	local EPS = 1e-4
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
	local function check(p, what)
		if typeof(p) ~= "Instance" or not (p:IsA("Part") or p:IsA("PartOperation")) then
			error(`{what}: only Parts and part operations are supported, got {if typeof(p) == "Instance" then p.ClassName else typeof(p)}`, 4)
		elseif not p:FindFirstAncestorOfClass("Workspace") then
			error(`{what}: {p:GetFullName()} must be in the Workspace`, 4)
		end
	end
	-- A part in the calling part's frame.
	local function shapeIn(base, p)
		return {
			cf = base.CFrame:ToObjectSpace(p.CFrame),
			half = p.Size / 2,
			kind = if p:IsA("Part") then p.Shape.Name else "Block",
		}
	end
	local function bounds(s)
		if s.kind == "Ball" then
			local r = math.min(s.half.X, s.half.Y, s.half.Z)
			return s.cf.Position - Vector3.one * r, s.cf.Position + Vector3.one * r
		end
		local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge
		for _, x in { -1, 1 } do
			for _, y in { -1, 1 } do
				for _, z in { -1, 1 } do
					local c = s.cf * (s.half * Vector3.new(x, y, z))
					lo, hi = lo:Min(c), hi:Max(c)
				end
			end
		end
		return lo, hi
	end
	local function aligned(cf)
		for _, v in { cf.RightVector, cf.UpVector, cf.LookVector } do
			if math.abs(math.max(math.abs(v.X), math.abs(v.Y), math.abs(v.Z)) - 1) > EPS then
				return false
			end
		end
		return true
	end
	-- Whether a block or ball holds a point. Other shapes hold nothing here.
	local function holds(s, point)
		local q = s.cf:PointToObjectSpace(point)
		if s.kind == "Ball" then
			return q.Magnitude <= math.min(s.half.X, s.half.Y, s.half.Z) + EPS
		elseif s.kind ~= "Block" then
			return false
		end
		return math.abs(q.X) <= s.half.X + EPS and math.abs(q.Y) <= s.half.Y + EPS and math.abs(q.Z) <= s.half.Z + EPS
	end
	local AXES = { "X", "Y", "Z" }
	-- The bounds of the part's box less the cells the other shapes fully cover.
	-- Cells come from the faces of the aligned blocks; nil when nothing is left.
	local function subtract(half, shapes)
		local planes = {}
		for _, axis in AXES do
			local list = { -half[axis], half[axis] }
			for _, s in shapes do
				if s.kind == "Block" and aligned(s.cf) then
					local lo, hi = bounds(s)
					for _, v in { lo[axis], hi[axis] } do
						if v > -half[axis] and v < half[axis] then
							table.insert(list, v)
						end
					end
				end
			end
			table.sort(list)
			planes[axis] = list
		end
		local count = (#planes.X - 1) * (#planes.Y - 1) * (#planes.Z - 1)
		if count > 200000 then
			return -half, half
		end
		local lo, hi
		local P = planes
		for i = 1, #P.X - 1 do
			for j = 1, #P.Y - 1 do
				for k = 1, #P.Z - 1 do
					local a = Vector3.new(P.X[i], P.Y[j], P.Z[k])
					local b = Vector3.new(P.X[i + 1], P.Y[j + 1], P.Z[k + 1])
					if (b - a).Magnitude > EPS then
						local covered = false
						for _, s in shapes do
							local all = true
							for _, x in { a.X, b.X } do
								for _, y in { a.Y, b.Y } do
									for _, z in { a.Z, b.Z } do
										if all and not holds(s, Vector3.new(x, y, z)) then
											all = false
										end
									end
								end
							end
							if all then
								covered = true
								break
							end
						end
						if not covered then
							lo = if lo then lo:Min(a) else a
							hi = if hi then hi:Max(b) else b
						end
					end
				end
			end
		end
		return lo, hi
	end
	local function enum(value, kind, n, name)
		if value ~= nil and (typeof(value) ~= "EnumItem" or value.EnumType ~= kind) then
			error(`invalid argument #{n} to '{name}' ({tostring(kind)} expected, got {typeof(value)})`, 3)
		end
		return value
	end
	local function operate(base, name, parts, collision, render)
		enum(collision, Enum.CollisionFidelity, 2, name)
		enum(render, Enum.RenderFidelity, 3, name)
		if type(parts) ~= "table" then
			error(`Unable to cast {typeof(parts)} to Instances`, 3)
		end
		check(base, name)
		local shapes = {}
		for _, p in parts do
			check(p, name)
			table.insert(shapes, shapeIn(base, p))
		end
		env.task.wait()
		local half = base.Size / 2
		local lo, hi = -half, half
		if name == "UnionAsync" then
			for _, s in shapes do
				local a, b = bounds(s)
				lo, hi = lo:Min(a), hi:Max(b)
			end
		elseif name == "SubtractAsync" then
			lo, hi = subtract(half, shapes)
		else
			for _, s in shapes do
				local a, b = bounds(s)
				lo, hi = lo:Max(a), hi:Min(b)
			end
			if lo.X >= hi.X - EPS or lo.Y >= hi.Y - EPS or lo.Z >= hi.Z - EPS then
				lo = nil
			end
		end
		if not lo then
			error(`{name} failed: the operation leaves no geometry`, 3)
		end
		local result = Instance.new(if name == "IntersectAsync" then "IntersectOperation" else "UnionOperation")
		result.Name = if name == "IntersectAsync" then "Intersect" else "Union"
		for _, key in COPIED do
			if base[key] ~= nil then
				result[key] = base[key]
			end
		end
		result.Size = hi - lo
		host.rawSet(result, "InitialSize", hi - lo)
		result.CFrame = base.CFrame * CFrame.new((lo + hi) / 2)
		result.CollisionFidelity = collision or Enum.CollisionFidelity.Default
		result.RenderFidelity = render or Enum.RenderFidelity.Automatic
		return result
	end
	for _, name in { "UnionAsync", "SubtractAsync", "IntersectAsync" } do
		host.method("BasePart", name, function(base, parts, collision, render)
			return operate(base, name, parts, collision, render)
		end)
	end
	-- The geometry is the box of InitialSize, the size an operation made it at, so
	-- taking another operation's geometry sets the part's size to the source's
	-- InitialSize and keeps everything else, as in Studio. A part operation made with
	-- Instance.new has no geometry, which leaves a 1-stud cube; a source that is not a
	-- part operation, or nil, changes nothing.
	host.method("PartOperation", "SubstituteGeometry", function(part, source)
		if source ~= nil and typeof(source) ~= "Instance" then
			error("Unable to cast value to Object", 2)
		end
		if source == nil or not source:IsA("PartOperation") then
			return
		end
		local size = host.rawGet(source, "InitialSize")
		host.rawSet(part, "InitialSize", size)
		part.Size = size
	end)
end
