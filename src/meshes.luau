-- EditableMesh: vertices, faces and their per-corner normals, UVs and colors,
-- with stable IDs, bones and FACS poses. Nothing is rendered. An ID is its
-- number among its kind times 8 plus the kind, so batch calls can tell kinds
-- apart, and IDs are never reused.
return function(host, env)
	local headless, method = env.headless, host.method
	local meshes = {}
	local VERTEX, FACE, NORMAL, UV, COLOR, BONE = 1, 2, 3, 4, 5, 6
	local LETTER = { "v", "f", "n", "u", "c", "b" }
	local KIND = { "vertex", "face", "normal", "UV", "color", "bone" }
	local MAX_VERTICES, MAX_TRIANGLES = 60000, 20000
	local A = Enum.MeshAttribute
	local function state(mesh, level)
		if host.isDestroyed(mesh) then
			error("EditableMesh has been destroyed", level or 3)
		end
		return meshes[mesh] or error("Expected ':' not '.' calling member function", level or 3)
	end
	local function blank(fixed)
		return {
			fixed = fixed,
			next = { 0, 0, 0, 0, 0, 0 },
			[VERTEX] = {},
			[FACE] = {},
			[NORMAL] = {},
			[UV] = {},
			[COLOR] = {},
			[BONE] = {},
			triangles = 0,
			vertexCount = 0,
			facs = {},
			correctives = {},
		}
	end
	local function newId(s, kind)
		s.next[kind] += 1
		return s.next[kind] * 8 + kind
	end
	local function kindOf(id)
		return if type(id) == "number" and id % 1 == 0 and id > 0 then id % 8 else 0
	end
	-- Looks up an element of a kind, or errors as an invalid argument.
	local function get(s, kind, id, n, name)
		local item = kindOf(id) == kind and s[kind][id]
		if not item then
			error(`invalid argument #{n} to '{name}' (invalid {KIND[kind]} ID)`, 3)
		end
		return item
	end
	local function growable(s, name)
		if s.fixed then
			error(`{name} cannot change a fixed-size EditableMesh`, 3)
		end
	end
	local function sorted(t)
		local ids = {}
		for id in t do
			table.insert(ids, id)
		end
		table.sort(ids)
		return ids
	end
	local function addVertex(s, p)
		if s.vertexCount >= MAX_VERTICES then
			error("EditableMesh cannot hold more than 60,000 vertices", 3)
		end
		local id = newId(s, VERTEX)
		s[VERTEX][id] = { p = p, bones = {}, weights = {} }
		s.vertexCount += 1
		return id
	end
	local function addNormal(s, n)
		local id = newId(s, NORMAL)
		s[NORMAL][id] = { value = n }
		return id
	end
	local function addUV(s, uv)
		local id = newId(s, UV)
		s[UV][id] = { value = uv }
		return id
	end
	local function addColor(s, c, a)
		local id = newId(s, COLOR)
		s[COLOR][id] = { value = c, alpha = a }
		return id
	end
	-- The faces that use each vertex, oldest first. Whatever changes a face's vertices or
	-- takes a face away sets `s.users` to nil, and the next to ask finds them again.
	local function usersOf(s, v)
		if not s.users then
			s.users = {}
			for _, fid in sorted(s[FACE]) do
				for _, each in s[FACE][fid].v do
					local list = s.users[each] or {}
					s.users[each] = list
					if list[#list] ~= fid then
						table.insert(list, fid)
					end
				end
			end
		end
		return s.users[v] or {}
	end
	-- The oldest face using a vertex lends its corner's attributes.
	local function cornerOf(s, v, skip)
		for _, fid in usersOf(s, v) do
			if fid ~= skip then
				local f = s[FACE][fid]
				return f, table.find(f.v, v)
			end
		end
	end
	local function fillCorner(s, f, i, skip)
		local other, j = cornerOf(s, f.v[i], skip)
		if other then
			f.n[i], f.u[i], f.c[i] = other.n[j], other.u[j], other.c[j]
		else
			f.n[i] = addNormal(s, nil)
			f.u[i] = addUV(s, Vector2.zero)
			f.c[i] = addColor(s, Color3.new(1, 1, 1), 1)
		end
	end
	local function checkCorners(s, ids, n, name)
		if #ids ~= 3 and #ids ~= 4 then
			error(`{name} needs 3 or 4 vertex IDs, got {#ids}`, 3)
		end
		for k, v in ids do
			get(s, VERTEX, v, n + k - 1, name)
		end
	end
	local function addFace(s, ids, n, name)
		checkCorners(s, ids, n, name)
		local tris = #ids - 2
		if s.triangles + tris > MAX_TRIANGLES then
			error("EditableMesh cannot hold more than 20,000 triangles", 3)
		end
		local id = newId(s, FACE)
		local f = { v = table.clone(ids), n = {}, u = {}, c = {} }
		for i in ids do
			fillCorner(s, f, i, id)
		end
		s[FACE][id] = f
		s.triangles += tris
		for _, v in if s.users then f.v else {} do
			local list = s.users[v] or {}
			s.users[v] = list
			if list[#list] ~= id then
				table.insert(list, id)
			end
		end
		return id
	end
	local function removeFace(s, id)
		s.triangles -= #s[FACE][id].v - 2
		s[FACE][id], s.users = nil, nil
	end

	-- A face's normal is the area-weighted sum over its triangles (Newell's
	-- method), so it points out of the front, where corners run counterclockwise.
	local function faceNormal(s, f)
		local sum = Vector3.zero
		for i = 1, #f.v do
			local a = s[VERTEX][f.v[i]].p
			local b = s[VERTEX][f.v[i % #f.v + 1]].p
			sum += Vector3.new((a.Y - b.Y) * (a.Z + b.Z), (a.Z - b.Z) * (a.X + b.X), (a.X - b.X) * (a.Y + b.Y))
		end
		return sum
	end
	local function normalValue(s, id)
		local n = s[NORMAL][id]
		if n.value then
			return n.value
		end
		local sum = Vector3.zero
		for _, f in s[FACE] do
			if table.find(f.n, id) then
				sum += faceNormal(s, f)
			end
		end
		return if sum.Magnitude > 1e-9 then sum.Unit else Vector3.zero
	end
	-- What normalValue gives for every normal that a face uses, in one pass over the faces.
	local function normalValues(s)
		local values, sums = {}, {}
		for _, f in s[FACE] do
			local own
			for i, id in f.n do
				local given = s[NORMAL][id].value
				if given then
					values[id] = given
				elseif table.find(f.n, id) == i then
					own = own or faceNormal(s, f)
					sums[id] = (sums[id] or Vector3.zero) + own
				end
			end
		end
		for id, sum in sums do
			values[id] = if sum.Magnitude > 1e-9 then sum.Unit else Vector3.zero
		end
		return values
	end

	local function new(s)
		local mesh = Instance.new("EditableMesh")
		meshes[mesh] = s
		return mesh
	end
	host.derive("EditableMesh", {
		FixedSize = {
			function(mesh)
				local s = meshes[mesh]
				return s ~= nil and s.fixed
			end,
		},
	})

	local function vec(v, kind, n, name)
		if typeof(v) ~= kind then
			error(`invalid argument #{n} to '{name}' ({kind} expected, got {typeof(v)})`, 3)
		end
		return v
	end
	local function num(v, n, name)
		if type(v) ~= "number" then
			error(`invalid argument #{n} to '{name}' (number expected, got {typeof(v)})`, 3)
		end
		return v
	end
	local function list(v, n, name)
		if type(v) ~= "table" then
			error(`invalid argument #{n} to '{name}' (Array expected, got {typeof(v)})`, 3)
		end
		return v
	end

	-- Adding elements.
	method("EditableMesh", "AddVertex", function(mesh, p)
		local s = state(mesh)
		growable(s, "AddVertex")
		return addVertex(s, vec(p, "Vector3", 1, "AddVertex"))
	end)
	method("EditableMesh", "AddNormal", function(mesh, n)
		local s = state(mesh)
		growable(s, "AddNormal")
		if n ~= nil then
			vec(n, "Vector3", 1, "AddNormal")
		end
		return addNormal(s, n)
	end)
	method("EditableMesh", "AddUV", function(mesh, uv)
		local s = state(mesh)
		growable(s, "AddUV")
		return addUV(s, vec(uv, "Vector2", 1, "AddUV"))
	end)
	method("EditableMesh", "AddColor", function(mesh, c, a)
		local s = state(mesh)
		growable(s, "AddColor")
		return addColor(s, vec(c, "Color3", 1, "AddColor"), math.clamp(num(a, 2, "AddColor"), 0, 1))
	end)
	method("EditableMesh", "AddFace", function(mesh, ...)
		local s = state(mesh)
		growable(s, "AddFace")
		return addFace(s, { ... }, 1, "AddFace")
	end)
	method("EditableMesh", "AddTriangle", function(mesh, a, b, c)
		local s = state(mesh)
		growable(s, "AddTriangle")
		return addFace(s, { a, b, c }, 1, "AddTriangle")
	end)

	-- Reading and writing attribute values.
	method("EditableMesh", "GetPosition", function(mesh, v)
		return get(state(mesh), VERTEX, v, 1, "GetPosition").p
	end)
	method("EditableMesh", "SetPosition", function(mesh, v, p)
		get(state(mesh), VERTEX, v, 1, "SetPosition").p = vec(p, "Vector3", 2, "SetPosition")
	end)
	-- The optional getters return nil for an ID the mesh does not hold.
	local function find(s, kind, id)
		return kindOf(id) == kind and s[kind][id] or nil
	end
	method("EditableMesh", "GetNormal", function(mesh, id)
		local s = state(mesh)
		return if find(s, NORMAL, id) then normalValue(s, id) else nil
	end)
	method("EditableMesh", "SetNormal", function(mesh, id, n)
		get(state(mesh), NORMAL, id, 1, "SetNormal").value = vec(n, "Vector3", 2, "SetNormal")
	end)
	method("EditableMesh", "ResetNormal", function(mesh, id)
		get(state(mesh), NORMAL, id, 1, "ResetNormal").value = nil
	end)
	method("EditableMesh", "GetUV", function(mesh, id)
		local uv = find(state(mesh), UV, id)
		return uv and uv.value
	end)
	method("EditableMesh", "SetUV", function(mesh, id, uv)
		get(state(mesh), UV, id, 1, "SetUV").value = vec(uv, "Vector2", 2, "SetUV")
	end)
	method("EditableMesh", "GetColor", function(mesh, id)
		local c = find(state(mesh), COLOR, id)
		return c and c.value
	end)
	method("EditableMesh", "SetColor", function(mesh, id, c)
		get(state(mesh), COLOR, id, 1, "SetColor").value = vec(c, "Color3", 2, "SetColor")
	end)
	method("EditableMesh", "GetColorAlpha", function(mesh, id)
		local c = find(state(mesh), COLOR, id)
		return c and c.alpha
	end)
	method("EditableMesh", "SetColorAlpha", function(mesh, id, a)
		get(state(mesh), COLOR, id, 1, "SetColorAlpha").alpha = math.clamp(num(a, 2, "SetColorAlpha"), 0, 1)
	end)

	-- Listing elements, in ID order.
	for name, kind in { GetVertices = VERTEX, GetFaces = FACE, GetNormals = NORMAL, GetUVs = UV, GetColors = COLOR, GetBones = BONE } do
		method("EditableMesh", name, function(mesh)
			return sorted(state(mesh)[kind])
		end)
	end

	-- Faces and their corners.
	local CORNER = { [NORMAL] = "n", [UV] = "u", [COLOR] = "c" }
	method("EditableMesh", "GetFaceVertices", function(mesh, fid)
		return table.clone(get(state(mesh), FACE, fid, 1, "GetFaceVertices").v)
	end)
	for name, kind in { GetFaceNormals = NORMAL, GetFaceUVs = UV, GetFaceColors = COLOR } do
		method("EditableMesh", name, function(mesh, fid)
			return table.clone(get(state(mesh), FACE, fid, 1, name)[CORNER[kind]])
		end)
	end
	local function setCorners(s, fid, kind, ids, name)
		local f = get(s, FACE, fid, 1, name)
		list(ids, 2, name)
		if #ids ~= #f.v then
			error(`{name} needs one ID per corner of the face ({#f.v})`, 3)
		end
		for k, id in ids do
			if not find(s, kind, id) then
				error(`invalid argument #2 to '{name}' (invalid {KIND[kind]} ID at index {k})`, 3)
			end
		end
		f[CORNER[kind]] = table.clone(ids)
	end
	for name, kind in { SetFaceNormals = NORMAL, SetFaceUVs = UV, SetFaceColors = COLOR } do
		method("EditableMesh", name, function(mesh, fid, ids)
			setCorners(state(mesh), fid, kind, ids, name)
		end)
	end
	-- Corners that stay keep their attributes; new ones are filled as AddFace does.
	method("EditableMesh", "SetFaceVertices", function(mesh, fid, ids)
		local s = state(mesh)
		local f = get(s, FACE, fid, 1, "SetFaceVertices")
		list(ids, 2, "SetFaceVertices")
		checkCorners(s, ids, 2, "SetFaceVertices")
		if #ids ~= #f.v then
			growable(s, "SetFaceVertices")
			if s.triangles + #ids - #f.v > MAX_TRIANGLES then
				error("EditableMesh cannot hold more than 20,000 triangles", 2)
			end
			s.triangles += #ids - #f.v
		end
		local old = f.v
		f.v, s.users = table.clone(ids), nil
		for i = 1, #ids do
			if i > #old then
				fillCorner(s, f, i, fid)
			end
		end
		for i = #ids + 1, #old do
			f.n[i], f.u[i], f.c[i] = nil, nil, nil
		end
	end)
	local function corner(s, v, fid, n, name)
		get(s, VERTEX, v, n, name)
		local f = get(s, FACE, fid, n + 1, name)
		local i = table.find(f.v, v)
		if not i then
			error(`{name}: the vertex is not a corner of the face`, 3)
		end
		return f, i
	end
	for suffix, kind in { Normal = NORMAL, UV = UV, Color = COLOR } do
		method("EditableMesh", "GetVertexFace" .. suffix, function(mesh, v, fid)
			local f, i = corner(state(mesh), v, fid, 1, "GetVertexFace" .. suffix)
			return f[CORNER[kind]][i]
		end)
		method("EditableMesh", "SetVertexFace" .. suffix, function(mesh, v, fid, id)
			local s = state(mesh)
			local f, i = corner(s, v, fid, 1, "SetVertexFace" .. suffix)
			get(s, kind, id, 3, "SetVertexFace" .. suffix)
			f[CORNER[kind]][i] = id
		end)
	end
	local function vertexFaces(s, v)
		return table.clone(usersOf(s, v))
	end
	method("EditableMesh", "GetVertexFaces", function(mesh, v)
		local s = state(mesh)
		get(s, VERTEX, v, 1, "GetVertexFaces")
		return vertexFaces(s, v)
	end)
	-- The distinct attribute IDs on every corner that uses a vertex.
	local function vertexAttributes(s, v, kind)
		local out, seen = {}, {}
		for _, fid in vertexFaces(s, v) do
			local f = s[FACE][fid]
			local id = f[CORNER[kind]][table.find(f.v, v)]
			if not seen[id] then
				seen[id] = true
				table.insert(out, id)
			end
		end
		return out
	end
	for suffix, kind in { Normals = NORMAL, UVs = UV, Colors = COLOR } do
		method("EditableMesh", "GetVertex" .. suffix, function(mesh, v)
			local s = state(mesh)
			get(s, VERTEX, v, 1, "GetVertex" .. suffix)
			return vertexAttributes(s, v, kind)
		end)
	end
	-- Faces and vertices whose corners use an attribute ID.
	local function users(s, kind, id)
		local faces, verts, seen = {}, {}, {}
		for _, fid in sorted(s[FACE]) do
			local f = s[FACE][fid]
			local hit = false
			for i, a in f[CORNER[kind]] do
				if a == id then
					hit = true
					if not seen[f.v[i]] then
						seen[f.v[i]] = true
						table.insert(verts, f.v[i])
					end
				end
			end
			if hit then
				table.insert(faces, fid)
			end
		end
		return faces, verts
	end
	for suffix, kind in { Normal = NORMAL, UV = UV, Color = COLOR } do
		method("EditableMesh", "GetFacesWith" .. suffix, function(mesh, id)
			local s = state(mesh)
			get(s, kind, id, 1, "GetFacesWith" .. suffix)
			return (users(s, kind, id))
		end)
		method("EditableMesh", "GetVerticesWith" .. suffix, function(mesh, id)
			local s = state(mesh)
			get(s, kind, id, 1, "GetVerticesWith" .. suffix)
			local _, verts = users(s, kind, id)
			return verts
		end)
	end
	-- The older forms, which take any kind of ID: a vertex, normal, UV or color, or for
	-- the vertices also a face.
	local function lookUp(mesh, id)
		local s, kind = state(mesh, 4), kindOf(id)
		local item = kind >= VERTEX and kind <= COLOR and s[kind][id]
		if not item then
			error("Invalid attribute type index used", 0)
		end
		return s, kind, item
	end
	method("EditableMesh", "GetFacesWithAttribute", function(mesh, id)
		local s, kind = lookUp(mesh, id)
		if kind == FACE then
			error("Invalid attribute type index used", 0)
		elseif kind == VERTEX then
			return mesh:GetVertexFaces(id)
		end
		return (users(s, kind, id))
	end)
	method("EditableMesh", "GetVerticesWithAttribute", function(mesh, id)
		local s, kind, item = lookUp(mesh, id)
		if kind == VERTEX then
			return { id }
		elseif kind == FACE then
			return table.clone(item.v)
		end
		local _, verts = users(s, kind, id)
		return verts
	end)
	-- Faces that share an edge, and vertices joined by one.
	local function edges(f)
		local out = {}
		for i = 1, #f.v do
			local a, b = f.v[i], f.v[i % #f.v + 1]
			out[math.min(a, b) .. ":" .. math.max(a, b)] = true
		end
		return out
	end
	method("EditableMesh", "GetAdjacentFaces", function(mesh, fid)
		local s = state(mesh)
		local face = get(s, FACE, fid, 1, "GetAdjacentFaces")
		local mine, near, out = edges(face), {}, {}
		for _, v in face.v do
			for _, other in usersOf(s, v) do
				near[other] = true
			end
		end
		for _, other in sorted(near) do
			if other ~= fid then
				for e in edges(s[FACE][other]) do
					if mine[e] then
						table.insert(out, other)
						break
					end
				end
			end
		end
		return out
	end)
	method("EditableMesh", "GetAdjacentVertices", function(mesh, v)
		local s = state(mesh)
		get(s, VERTEX, v, 1, "GetAdjacentVertices")
		local seen, out = {}, {}
		for _, fid in vertexFaces(s, v) do
			local f = s[FACE][fid]
			local i = table.find(f.v, v)
			for _, w in { f.v[(i - 2) % #f.v + 1], f.v[i % #f.v + 1] } do
				if not seen[w] then
					seen[w] = true
					table.insert(out, w)
				end
			end
		end
		table.sort(out)
		return out
	end)

	-- Removing elements.
	method("EditableMesh", "RemoveFace", function(mesh, fid)
		local s = state(mesh)
		growable(s, "RemoveFace")
		get(s, FACE, fid, 1, "RemoveFace")
		removeFace(s, fid)
	end)
	method("EditableMesh", "RemoveUnused", function(mesh)
		local s = state(mesh)
		growable(s, "RemoveUnused")
		local used = {}
		for _, f in s[FACE] do
			for _, key in { "v", "n", "u", "c" } do
				for _, id in f[key] do
					used[id] = true
				end
			end
		end
		local removed = {}
		for _, kind in { VERTEX, NORMAL, UV, COLOR } do
			for _, id in sorted(s[kind]) do
				if not used[id] then
					s[kind][id] = nil
					table.insert(removed, id)
					if kind == VERTEX then
						s.vertexCount -= 1
					end
				end
			end
		end
		return removed
	end)
	method("EditableMesh", "Clear", function(mesh)
		local s = state(mesh)
		growable(s, "Clear")
		local fresh = blank(false)
		fresh.next = s.next
		meshes[mesh] = fresh
	end)
	-- Vertices within the tolerance of an earlier vertex merge into it, and its
	-- faces keep their own attribute IDs.
	method("EditableMesh", "MergeVertices", function(mesh, tolerance)
		local s = state(mesh)
		growable(s, "MergeVertices")
		num(tolerance, 1, "MergeVertices")
		local ids = sorted(s[VERTEX])
		local map, out = {}, {}
		-- Vertices by the cube they are in, a little wider than the tolerance, so that only
		-- those in cubes that touch can be near enough. Two cubes may share a list.
		local wide = if tolerance > 0 then tolerance * 1.01 else 1
		local cubes = {}
		local function cube(x, y, z)
			return (x * 2097152 + y) * 2097152 + z
		end
		local function placeOf(p)
			local x, y, z = math.floor(p.X / wide), math.floor(p.Y / wide), math.floor(p.Z / wide)
			-- One that is nowhere is near nothing.
			return if math.abs(cube(x, y, z)) < math.huge then x else nil, y, z
		end
		for _, id in ids do
			local x, y, z = placeOf(s[VERTEX][id].p)
			if x then
				local key = cube(x, y, z)
				cubes[key] = cubes[key] or {}
				table.insert(cubes[key], id)
			end
		end
		local function merge(a, list)
			for _, b in list do
				if b > a and not map[b] and (s[VERTEX][a].p - s[VERTEX][b].p).Magnitude <= tolerance then
					map[b] = a
					out[b] = a
				end
			end
		end
		for _, a in ids do
			local x, y, z = placeOf(s[VERTEX][a].p)
			if x and not map[a] then
				for i = 0, 26 do
					local list = cubes[cube(x + i % 3 - 1, y + i // 3 % 3 - 1, z + i // 9 - 1)]
					if list then
						merge(a, list)
					end
				end
			end
		end
		for _, f in s[FACE] do
			for i, v in f.v do
				f.v[i] = map[v] or v
			end
		end
		s.users = nil
		for old in map do
			s[VERTEX][old] = nil
			s.vertexCount -= 1
		end
		return out
	end)
	-- Each quad splits along its shorter diagonal. The face keeps its ID for the
	-- first triangle and a new face takes the second.
	method("EditableMesh", "Triangulate", function(mesh)
		local s = state(mesh)
		growable(s, "Triangulate")
		for _, fid in sorted(s[FACE]) do
			local f = s[FACE][fid]
			if #f.v == 4 then
				local p = function(i)
					return s[VERTEX][f.v[i]].p
				end
				local a, b = { 1, 2, 3, 1, 3, 4 }, { 1, 2, 4, 2, 3, 4 }
				local order = if (p(1) - p(3)).Magnitude <= (p(2) - p(4)).Magnitude then a else b
				local function pick(key, from, to)
					local t = {}
					for k = from, to do
						table.insert(t, f[key][order[k]])
					end
					return t
				end
				local second = { v = pick("v", 4, 6), n = pick("n", 4, 6), u = pick("u", 4, 6), c = pick("c", 4, 6) }
				f.v, f.n, f.u, f.c = pick("v", 1, 3), pick("n", 1, 3), pick("u", 1, 3), pick("c", 1, 3)
				s[FACE][newId(s, FACE)], s.users = second, nil
			end
		end
	end)

	-- Bounds and spatial queries, in the mesh's own space.
	local function bounds(s)
		local lo, hi
		for _, v in s[VERTEX] do
			lo = if lo then lo:Min(v.p) else v.p
			hi = if hi then hi:Max(v.p) else v.p
		end
		return lo or Vector3.zero, hi or Vector3.zero
	end
	host.meshBounds = function(mesh)
		local s = meshes[mesh]
		if s then
			return bounds(s)
		end
	end
	method("EditableMesh", "GetSize", function(mesh)
		local lo, hi = bounds(state(mesh))
		return hi - lo
	end)
	method("EditableMesh", "GetCenter", function(mesh)
		local lo, hi = bounds(state(mesh))
		return (lo + hi) / 2
	end)
	-- With no vertices, the closest vertex is 0.
	method("EditableMesh", "FindClosestVertex", function(mesh, point)
		local s = state(mesh)
		vec(point, "Vector3", 1, "FindClosestVertex")
		local best, dist = 0, math.huge
		for _, id in sorted(s[VERTEX]) do
			local d = (s[VERTEX][id].p - point).Magnitude
			if d < dist then
				best, dist = id, d
			end
		end
		return best
	end)
	method("EditableMesh", "FindVerticesWithinSphere", function(mesh, center, radius)
		local s = state(mesh)
		vec(center, "Vector3", 1, "FindVerticesWithinSphere")
		num(radius, 2, "FindVerticesWithinSphere")
		local out = {}
		for _, id in sorted(s[VERTEX]) do
			if (s[VERTEX][id].p - center).Magnitude <= radius then
				table.insert(out, id)
			end
		end
		return out
	end)
	-- A quad is two triangles, (1, 2, 3) and (1, 3, 4).
	local function triangles(f)
		if #f.v == 3 then
			return { { 1, 2, 3 } }
		end
		return { { 1, 2, 3 }, { 1, 3, 4 } }
	end
	-- The direction's length is the ray's length; both sides of a face are hit.
	method("EditableMesh", "RaycastLocal", function(mesh, origin, direction)
		local s = state(mesh)
		vec(origin, "Vector3", 1, "RaycastLocal")
		vec(direction, "Vector3", 2, "RaycastLocal")
		local best
		for _, fid in sorted(s[FACE]) do
			local f = s[FACE][fid]
			for _, tri in triangles(f) do
				local a, b, c = s[VERTEX][f.v[tri[1]]].p, s[VERTEX][f.v[tri[2]]].p, s[VERTEX][f.v[tri[3]]].p
				local e1, e2 = b - a, c - a
				local h = direction:Cross(e2)
				local det = e1:Dot(h)
				if math.abs(det) > 1e-12 then
					local inv = 1 / det
					local toOrigin = origin - a
					local u = toOrigin:Dot(h) * inv
					local q = toOrigin:Cross(e1)
					local w = direction:Dot(q) * inv
					local t = e2:Dot(q) * inv
					if u >= 0 and w >= 0 and u + w <= 1 and t >= 0 and t <= 1 and (not best or t < best.t) then
						best = { t = t, fid = fid, bary = Vector3.new(1 - u - w, u, w), ids = { f.v[tri[1]], f.v[tri[2]], f.v[tri[3]] } }
					end
				end
			end
		end
		if not best then
			return nil
		end
		return best.fid, origin + direction * best.t, best.bary, best.ids[1], best.ids[2], best.ids[3]
	end)
	-- The closest point on a triangle, from Ericson's Real-Time Collision Detection.
	local function closestOnTriangle(p, a, b, c)
		local ab, ac, ap = b - a, c - a, p - a
		local d1, d2 = ab:Dot(ap), ac:Dot(ap)
		if d1 <= 0 and d2 <= 0 then
			return a, Vector3.new(1, 0, 0)
		end
		local bp = p - b
		local d3, d4 = ab:Dot(bp), ac:Dot(bp)
		if d3 >= 0 and d4 <= d3 then
			return b, Vector3.new(0, 1, 0)
		end
		local vc = d1 * d4 - d3 * d2
		if vc <= 0 and d1 >= 0 and d3 <= 0 then
			local v = d1 / (d1 - d3)
			return a + ab * v, Vector3.new(1 - v, v, 0)
		end
		local cp = p - c
		local d5, d6 = ab:Dot(cp), ac:Dot(cp)
		if d6 >= 0 and d5 <= d6 then
			return c, Vector3.new(0, 0, 1)
		end
		local vb = d5 * d2 - d1 * d6
		if vb <= 0 and d2 >= 0 and d6 <= 0 then
			local w = d2 / (d2 - d6)
			return a + ac * w, Vector3.new(1 - w, 0, w)
		end
		local va = d3 * d6 - d5 * d4
		if va <= 0 and d4 - d3 >= 0 and d5 - d6 >= 0 then
			local w = (d4 - d3) / ((d4 - d3) + (d5 - d6))
			return b + (c - b) * w, Vector3.new(0, 1 - w, w)
		end
		local denom = 1 / (va + vb + vc)
		local v, w = vb * denom, vc * denom
		return a + ab * v + ac * w, Vector3.new(1 - v - w, v, w)
	end
	method("EditableMesh", "FindClosestPointOnSurface", function(mesh, point)
		local s = state(mesh)
		vec(point, "Vector3", 1, "FindClosestPointOnSurface")
		local best
		for _, fid in sorted(s[FACE]) do
			local f = s[FACE][fid]
			for _, tri in triangles(f) do
				local ids = { f.v[tri[1]], f.v[tri[2]], f.v[tri[3]] }
				local q, bary = closestOnTriangle(point, s[VERTEX][ids[1]].p, s[VERTEX][ids[2]].p, s[VERTEX][ids[3]].p)
				local d = (q - point).Magnitude
				if not best or d < best.d then
					best = { d = d, fid = fid, q = q, bary = bary, ids = ids }
				end
			end
		end
		if not best then
			return nil
		end
		return best.fid, best.q, best.bary, best.ids[1], best.ids[2], best.ids[3]
	end)
	method("EditableMesh", "IdDebugString", function(mesh, id)
		state(mesh)
		local kind = kindOf(id)
		if not LETTER[kind] then
			return "invalid"
		end
		return LETTER[kind] .. (id // 8)
	end)

	-- Batches. A setter applies elements in order and stops at the first bad one.
	local KINDS = { [A.Vertex] = VERTEX, [A.Face] = FACE, [A.Normal] = NORMAL, [A.UV] = UV, [A.Color] = COLOR }
	local function attr(v, n, name)
		local kind = typeof(v) == "EnumItem" and KINDS[v]
		if not kind then
			error(`invalid argument #{n} to '{name}' (MeshAttribute expected, got {typeof(v)})`, 3)
		end
		return kind
	end
	-- The kind every ID shares, which must be one of the allowed kinds.
	local function sameKind(ids, allowed, n, name)
		local kind
		for _, id in ids do
			local k = kindOf(id)
			if kind and k ~= kind then
				error(`{name} needs IDs of one kind`, 3)
			end
			kind = k
		end
		if kind and not table.find(allowed, kind) then
			error(`{name} does not take {KIND[kind] or "invalid"} IDs`, 3)
		end
		return kind
	end
	method("EditableMesh", "BatchAdd", function(mesh, which, data, extra)
		local s = state(mesh)
		local kind = attr(which, 1, "BatchAdd")
		growable(s, "BatchAdd")
		list(data, 2, "BatchAdd")
		local out = {}
		for i, value in data do
			if kind == VERTEX then
				table.insert(out, addVertex(s, vec(value, "Vector3", 2, "BatchAdd")))
			elseif kind == NORMAL then
				table.insert(out, addNormal(s, vec(value, "Vector3", 2, "BatchAdd")))
			elseif kind == UV then
				table.insert(out, addUV(s, vec(value, "Vector2", 2, "BatchAdd")))
			elseif kind == COLOR then
				list(extra, 3, "BatchAdd")
				if #extra ~= #data then
					error("BatchAdd needs one alpha per color", 2)
				end
				table.insert(out, addColor(s, vec(value, "Color3", 2, "BatchAdd"), math.clamp(num(extra[i], 3, "BatchAdd"), 0, 1)))
			else
				table.insert(out, addFace(s, list(value, 2, "BatchAdd"), 2, "BatchAdd"))
			end
		end
		return out
	end)
	method("EditableMesh", "BatchGetValues", function(mesh, ids)
		local s = state(mesh)
		list(ids, 1, "BatchGetValues")
		local kind = sameKind(ids, { VERTEX, NORMAL, UV, COLOR }, 1, "BatchGetValues")
		local values, alphas = {}, if kind == COLOR then {} else nil
		for _, id in ids do
			local item = get(s, kind, id, 1, "BatchGetValues")
			if kind == VERTEX then
				table.insert(values, item.p)
			elseif kind == NORMAL then
				table.insert(values, normalValue(s, id))
			else
				table.insert(values, item.value)
				if alphas then
					table.insert(alphas, item.alpha)
				end
			end
		end
		return values, alphas
	end)
	method("EditableMesh", "BatchSetValues", function(mesh, ids, values)
		local s = state(mesh)
		list(ids, 1, "BatchSetValues")
		local kind = sameKind(ids, { VERTEX, NORMAL, UV, COLOR }, 1, "BatchSetValues")
		if values == nil and kind == NORMAL then
			for _, id in ids do
				get(s, NORMAL, id, 1, "BatchSetValues").value = nil
			end
			return
		end
		list(values, 2, "BatchSetValues")
		if #values ~= #ids then
			error("BatchSetValues needs one value per ID", 2)
		end
		local alpha = kind == COLOR and type(values[1]) == "number"
		for i, id in ids do
			local item = get(s, kind, id, 1, "BatchSetValues")
			local v = values[i]
			if kind == VERTEX then
				item.p = vec(v, "Vector3", 2, "BatchSetValues")
			elseif kind == NORMAL then
				item.value = vec(v, "Vector3", 2, "BatchSetValues")
			elseif kind == UV then
				item.value = vec(v, "Vector2", 2, "BatchSetValues")
			elseif alpha then
				item.alpha = math.clamp(num(v, 2, "BatchSetValues"), 0, 1)
			else
				item.value = vec(v, "Color3", 2, "BatchSetValues")
			end
		end
	end)
	method("EditableMesh", "BatchGetFaceAttributes", function(mesh, which, faceIds)
		local s = state(mesh)
		local kind = attr(which, 1, "BatchGetFaceAttributes")
		if kind == FACE then
			error("BatchGetFaceAttributes does not take MeshAttribute.Face", 2)
		end
		local out = {}
		for _, fid in list(faceIds, 2, "BatchGetFaceAttributes") do
			local f = get(s, FACE, fid, 2, "BatchGetFaceAttributes")
			table.insert(out, table.clone(if kind == VERTEX then f.v else f[CORNER[kind]]))
		end
		return out
	end)
	method("EditableMesh", "BatchSetFaceAttributes", function(mesh, faceIds, arrays)
		local s = state(mesh)
		list(faceIds, 1, "BatchSetFaceAttributes")
		list(arrays, 2, "BatchSetFaceAttributes")
		if #faceIds ~= #arrays then
			error("BatchSetFaceAttributes needs one array per face", 2)
		end
		local all = {}
		for _, ids in arrays do
			for _, id in list(ids, 2, "BatchSetFaceAttributes") do
				table.insert(all, id)
			end
		end
		local kind = sameKind(all, { VERTEX, NORMAL, UV, COLOR }, 2, "BatchSetFaceAttributes")
		for i, fid in faceIds do
			if kind == VERTEX then
				local f = get(s, FACE, fid, 1, "BatchSetFaceAttributes")
				if #arrays[i] ~= #f.v then
					growable(s, "BatchSetFaceAttributes")
				end
				mesh:SetFaceVertices(fid, arrays[i])
			elseif kind then
				setCorners(s, fid, kind, arrays[i], "BatchSetFaceAttributes")
			end
		end
	end)
	method("EditableMesh", "BatchGetVertexAttributes", function(mesh, which, vertexIds)
		local s = state(mesh)
		local kind = attr(which, 1, "BatchGetVertexAttributes")
		if kind == VERTEX then
			error("BatchGetVertexAttributes does not take MeshAttribute.Vertex; use BatchGetValues for positions", 2)
		end
		local out = {}
		for _, v in list(vertexIds, 2, "BatchGetVertexAttributes") do
			get(s, VERTEX, v, 2, "BatchGetVertexAttributes")
			table.insert(out, if kind == FACE then vertexFaces(s, v) else vertexAttributes(s, v, kind))
		end
		return out
	end)
	method("EditableMesh", "BatchGetVertexFaceAttributes", function(mesh, which, vertexIds, faceIds)
		local s = state(mesh)
		local kind = attr(which, 1, "BatchGetVertexFaceAttributes")
		if not CORNER[kind] then
			error("BatchGetVertexFaceAttributes takes only Normal, Color or UV", 2)
		end
		list(vertexIds, 2, "BatchGetVertexFaceAttributes")
		list(faceIds, 3, "BatchGetVertexFaceAttributes")
		if #vertexIds ~= #faceIds then
			error("BatchGetVertexFaceAttributes needs one face per vertex", 2)
		end
		local out = {}
		for i, v in vertexIds do
			local f, k = corner(s, v, faceIds[i], 2, "BatchGetVertexFaceAttributes")
			table.insert(out, f[CORNER[kind]][k])
		end
		return out
	end)
	method("EditableMesh", "BatchSetVertexFaceAttributes", function(mesh, vertexIds, faceIds, attrIds)
		local s = state(mesh)
		list(vertexIds, 1, "BatchSetVertexFaceAttributes")
		list(faceIds, 2, "BatchSetVertexFaceAttributes")
		list(attrIds, 3, "BatchSetVertexFaceAttributes")
		if #vertexIds ~= #faceIds or #vertexIds ~= #attrIds then
			error("BatchSetVertexFaceAttributes needs arrays of the same length", 2)
		end
		local kind = sameKind(attrIds, { NORMAL, UV, COLOR }, 3, "BatchSetVertexFaceAttributes")
		for i, v in vertexIds do
			local f, k = corner(s, v, faceIds[i], 1, "BatchSetVertexFaceAttributes")
			get(s, kind, attrIds[i], 3, "BatchSetVertexFaceAttributes")
			f[CORNER[kind]][k] = attrIds[i]
		end
	end)
	-- Every ID is checked before any face goes.
	method("EditableMesh", "BatchRemove", function(mesh, faceIds)
		local s = state(mesh)
		growable(s, "BatchRemove")
		local unique = {}
		for _, fid in list(faceIds, 1, "BatchRemove") do
			get(s, FACE, fid, 1, "BatchRemove")
			unique[fid] = true
		end
		for fid in unique do
			removeFace(s, fid)
		end
	end)

	-- Bones, in the mesh's bind pose.
	local function boneName(s, name, except, n, fn)
		if type(name) ~= "string" then
			error(`invalid argument #{n} to '{fn}' (string expected, got {typeof(name)})`, 3)
		elseif #name > 100 then
			error(`{fn}: bone names can be at most 100 characters`, 3)
		end
		for id, b in s[BONE] do
			if id ~= except and b.name == name then
				error(`{fn}: a bone named {name} already exists`, 3)
			end
		end
		return name
	end
	local function parentOk(s, bone, parent, n, fn)
		if parent == 0 or parent == nil then
			return 0
		end
		get(s, BONE, parent, n, fn)
		local at = parent
		while at ~= 0 do
			if at == bone then
				error(`{fn}: the parent would make a cycle`, 3)
			end
			at = s[BONE][at].parent
		end
		return parent
	end
	method("EditableMesh", "AddBone", function(mesh, props)
		local s = state(mesh)
		growable(s, "AddBone")
		if type(props) ~= "table" then
			error(`Unable to cast {typeof(props)} to Dictionary`, 2)
		end
		local name = boneName(s, props.Name, nil, 1, "AddBone")
		local cf = props.CFrame or CFrame.identity
		vec(cf, "CFrame", 1, "AddBone")
		local parent = parentOk(s, nil, props.ParentId, 1, "AddBone")
		local id = newId(s, BONE)
		s[BONE][id] = { name = name, parent = parent, cframe = cf, virtual = props.Virtual == true }
		return id
	end)
	-- Children of a removed bone become roots, and its skinning weights and pose
	-- entries go with it.
	method("EditableMesh", "RemoveBone", function(mesh, bone)
		local s = state(mesh)
		growable(s, "RemoveBone")
		get(s, BONE, bone, 1, "RemoveBone")
		s[BONE][bone] = nil
		for _, b in s[BONE] do
			if b.parent == bone then
				b.parent = 0
			end
		end
		for _, v in s[VERTEX] do
			local i = table.find(v.bones, bone)
			if i then
				table.remove(v.bones, i)
				table.remove(v.weights, i)
			end
		end
		for _, pose in s.facs do
			pose[bone] = nil
		end
		for _, pose in s.correctives do
			pose.bones[bone] = nil
		end
	end)
	method("EditableMesh", "GetBoneByName", function(mesh, name)
		local s = state(mesh)
		for _, id in sorted(s[BONE]) do
			if s[BONE][id].name == name then
				return id
			end
		end
		error(`GetBoneByName: no bone named {tostring(name)}`, 2)
	end)
	method("EditableMesh", "GetBoneName", function(mesh, bone)
		return get(state(mesh), BONE, bone, 1, "GetBoneName").name
	end)
	method("EditableMesh", "SetBoneName", function(mesh, bone, name)
		local s = state(mesh)
		get(s, BONE, bone, 1, "SetBoneName").name = boneName(s, name, bone, 2, "SetBoneName")
	end)
	method("EditableMesh", "GetBoneParent", function(mesh, bone)
		return get(state(mesh), BONE, bone, 1, "GetBoneParent").parent
	end)
	method("EditableMesh", "SetBoneParent", function(mesh, bone, parent)
		local s = state(mesh)
		local b = get(s, BONE, bone, 1, "SetBoneParent")
		b.parent = parentOk(s, bone, parent, 2, "SetBoneParent")
	end)
	method("EditableMesh", "GetBoneCFrame", function(mesh, bone)
		return get(state(mesh), BONE, bone, 1, "GetBoneCFrame").cframe
	end)
	method("EditableMesh", "SetBoneCFrame", function(mesh, bone, cf)
		get(state(mesh), BONE, bone, 1, "SetBoneCFrame").cframe = vec(cf, "CFrame", 2, "SetBoneCFrame")
	end)
	method("EditableMesh", "GetBoneIsVirtual", function(mesh, bone)
		return get(state(mesh), BONE, bone, 1, "GetBoneIsVirtual").virtual
	end)
	method("EditableMesh", "SetBoneIsVirtual", function(mesh, bone, virtual)
		if type(virtual) ~= "boolean" then
			error(`invalid argument #2 to 'SetBoneIsVirtual' (boolean expected, got {typeof(virtual)})`, 2)
		end
		get(state(mesh), BONE, bone, 1, "SetBoneIsVirtual").virtual = virtual
	end)
	-- Up to 4 bones skin a vertex, with one weight each.
	method("EditableMesh", "GetVertexBones", function(mesh, v)
		return table.clone(get(state(mesh), VERTEX, v, 1, "GetVertexBones").bones)
	end)
	method("EditableMesh", "GetVertexBoneWeights", function(mesh, v)
		return table.clone(get(state(mesh), VERTEX, v, 1, "GetVertexBoneWeights").weights)
	end)
	method("EditableMesh", "SetVertexBones", function(mesh, v, bones)
		local s = state(mesh)
		local vert = get(s, VERTEX, v, 1, "SetVertexBones")
		list(bones, 2, "SetVertexBones")
		if #bones > 4 then
			error("SetVertexBones takes at most 4 bones", 2)
		end
		for _, b in bones do
			get(s, BONE, b, 2, "SetVertexBones")
		end
		vert.bones = table.clone(bones)
		vert.weights = table.create(#bones, 0)
	end)
	method("EditableMesh", "SetVertexBoneWeights", function(mesh, v, weights)
		local vert = get(state(mesh), VERTEX, v, 1, "SetVertexBoneWeights")
		list(weights, 2, "SetVertexBoneWeights")
		if #weights ~= #vert.bones then
			error("SetVertexBoneWeights needs one weight per bone set by SetVertexBones", 2)
		end
		local out = {}
		for i, w in weights do
			out[i] = math.clamp(num(w, 2, "SetVertexBoneWeights"), 0, 1)
		end
		vert.weights = out
	end)

	-- FACS poses hold a CFrame per virtual bone.
	local function action(v, n, fn)
		if typeof(v) ~= "EnumItem" or v.EnumType ~= Enum.FacsActionUnit then
			error(`invalid argument #{n} to '{fn}' (FacsActionUnit expected, got {typeof(v)})`, 3)
		end
		return v
	end
	local function poseBones(s, bones, cframes, n, fn)
		list(bones, n, fn)
		list(cframes, n + 1, fn)
		if #bones ~= #cframes then
			error(`{fn} needs one CFrame per bone`, 3)
		end
		local pose = {}
		for i, b in bones do
			if not get(s, BONE, b, n, fn).virtual then
				error(`{fn}: FACS poses take only virtual bones`, 3)
			end
			pose[b] = vec(cframes[i], "CFrame", n + 1, fn)
		end
		return pose
	end
	local function unpackPose(pose)
		local bones, cframes = {}, {}
		for _, b in sorted(pose or {}) do
			table.insert(bones, b)
			table.insert(cframes, pose[b])
		end
		return bones, cframes
	end
	method("EditableMesh", "SetFacsPose", function(mesh, unit, bones, cframes)
		local s = state(mesh)
		action(unit, 1, "SetFacsPose")
		s.facs[unit] = poseBones(s, bones, cframes, 2, "SetFacsPose")
	end)
	method("EditableMesh", "SetFacsBonePose", function(mesh, unit, bone, cf)
		local s = state(mesh)
		action(unit, 1, "SetFacsBonePose")
		if not get(s, BONE, bone, 2, "SetFacsBonePose").virtual then
			error("SetFacsBonePose: FACS poses take only virtual bones", 2)
		end
		s.facs[unit] = s.facs[unit] or {}
		s.facs[unit][bone] = vec(cf, "CFrame", 3, "SetFacsBonePose")
	end)
	method("EditableMesh", "GetFacsPose", function(mesh, unit)
		local s = state(mesh)
		return unpackPose(s.facs[action(unit, 1, "GetFacsPose")])
	end)
	method("EditableMesh", "GetFacsPoses", function(mesh)
		local s = state(mesh)
		local out = {}
		for unit in s.facs do
			table.insert(out, unit)
		end
		table.sort(out, function(a, b)
			return a.Value < b.Value
		end)
		return out
	end)
	-- A corrective combines 2 or 3 distinct units, not left and right ones together.
	local function corrective(actions, n, fn)
		list(actions, n, fn)
		if #actions ~= 2 and #actions ~= 3 then
			error(`{fn} needs 2 or 3 FacsActionUnit values`, 3)
		end
		local sorted_, left, right = {}, false, false
		for _, unit in actions do
			action(unit, n, fn)
			if table.find(sorted_, unit) then
				error(`{fn}: a corrective pose needs distinct action units`, 3)
			end
			table.insert(sorted_, unit)
			left = left or string.sub(unit.Name, 1, 4) == "Left"
			right = right or string.sub(unit.Name, 1, 5) == "Right"
		end
		if left and right then
			error(`{fn}: a corrective pose cannot combine left and right action units`, 3)
		end
		table.sort(sorted_, function(a, b)
			return a.Value < b.Value
		end)
		local key = {}
		for _, unit in sorted_ do
			table.insert(key, unit.Value)
		end
		return table.concat(key, ","), sorted_
	end
	method("EditableMesh", "SetFacsCorrectivePose", function(mesh, actions, bones, cframes)
		local s = state(mesh)
		local key, units = corrective(actions, 1, "SetFacsCorrectivePose")
		s.correctives[key] = { actions = units, bones = poseBones(s, bones, cframes, 2, "SetFacsCorrectivePose") }
	end)
	method("EditableMesh", "GetFacsCorrectivePose", function(mesh, actions)
		local s = state(mesh)
		local key = corrective(actions, 1, "GetFacsCorrectivePose")
		local pose = s.correctives[key]
		return unpackPose(pose and pose.bones)
	end)
	method("EditableMesh", "GetFacsCorrectivePoses", function(mesh)
		local s = state(mesh)
		local out = {}
		for _, key in sorted(s.correctives) do
			table.insert(out, table.clone(s.correctives[key].actions))
		end
		return out
	end)

	-- A copy keeps every ID, so IDs found on the source work on the copy.
	local function copy(s, fixed)
		local c = blank(fixed)
		c.next, c.triangles, c.vertexCount = table.clone(s.next), s.triangles, s.vertexCount
		for id, v in s[VERTEX] do
			c[VERTEX][id] = { p = v.p, bones = table.clone(v.bones), weights = table.clone(v.weights) }
		end
		for id, f in s[FACE] do
			c[FACE][id] = { v = table.clone(f.v), n = table.clone(f.n), u = table.clone(f.u), c = table.clone(f.c) }
		end
		for _, kind in { NORMAL, UV, COLOR, BONE } do
			for id, item in s[kind] do
				c[kind][id] = table.clone(item)
			end
		end
		for unit, pose in s.facs do
			c.facs[unit] = table.clone(pose)
		end
		for key, pose in s.correctives do
			c.correctives[key] = { actions = table.clone(pose.actions), bones = table.clone(pose.bones) }
		end
		return c
	end
	-- A mesh fixture lists Vertices and Faces (arrays of 3 or 4 indices into
	-- Vertices), with optional per-vertex UVs. A fixture without vertices is a
	-- box of its MeshSize around the origin.
	local function load(fixture, fixed)
		local s = blank(false)
		local points = fixture.Vertices
		local faces = fixture.Faces
		if not points then
			local h = (fixture.MeshSize or Vector3.one) / 2
			points = {}
			for _, z in { -1, 1 } do
				for _, y in { -1, 1 } do
					for _, x in { -1, 1 } do
						table.insert(points, h * Vector3.new(x, y, z))
					end
				end
			end
			faces = {
				{ 1, 3, 4, 2 },
				{ 5, 6, 8, 7 },
				{ 1, 5, 7, 3 },
				{ 2, 4, 8, 6 },
				{ 1, 2, 6, 5 },
				{ 3, 7, 8, 4 },
			}
		end
		local ids = {}
		for i, p in points do
			ids[i] = addVertex(s, p)
		end
		for _, corners in faces or {} do
			local vs = {}
			for k, i in corners do
				vs[k] = ids[i] or error("The mesh fixture's Faces must index its Vertices", 4)
			end
			local fid = addFace(s, vs, 1, "CreateEditableMeshAsync")
			if fixture.UVs then
				for k, i in corners do
					local f = s[FACE][fid]
					if fixture.UVs[i] then
						s[UV][f.u[k]].value = fixture.UVs[i]
					end
				end
			end
		end
		s.fixed = fixed
		return s
	end

	method("AssetService", "CreateEditableMesh", function(_, options)
		if options ~= nil and type(options) ~= "table" then
			error(`Unable to cast {typeof(options)} to Dictionary`, 2)
		end
		return new(blank(false))
	end)
	-- Meshes load from headless.meshes, keyed by content ID or asset number, or
	-- copy another EditableMesh. They are fixed-size unless FixedSize is false.
	method("AssetService", "CreateEditableMeshAsync", function(_, content, options)
		if typeof(content) ~= "Content" then
			error(`Unable to cast {typeof(content)} to Content`, 2)
		elseif options ~= nil and type(options) ~= "table" then
			error(`Unable to cast {typeof(options)} to Dictionary`, 2)
		end
		local fixed = not (options and options.FixedSize == false)
		env.task.wait()
		if content.SourceType == Enum.ContentSourceType.Object then
			local mesh = host.meshFromContent(content)
			if not mesh then
				error("CreateEditableMeshAsync needs an EditableMesh", 2)
			end
			return new(copy(meshes[mesh], fixed))
		elseif content.SourceType ~= Enum.ContentSourceType.Uri then
			error("CreateEditableMeshAsync needs Content", 2)
		end
		local uri = content.Uri
		local all = headless.meshes or {}
		local fixture = all[uri] or all[tonumber(string.match(uri, "(%d+)$") or "")]
		if not fixture then
			host.limit("missingAsset")
			headless.missingAssets[uri] = true
			error("Failed to load mesh " .. uri, 2)
		end
		return new(load(fixture, fixed))
	end)
	-- The triangles of a mesh, with each corner's position, UV and normal, for
	-- projecting images onto it.
	local function surfaceOf(s)
		local out, normals = {}, normalValues(s)
		for _, fid in sorted(s[FACE]) do
			local f = s[FACE][fid]
			for _, tri in triangles(f) do
				local t = { p = {}, uv = {}, n = {} }
				for k, i in tri do
					t.p[k] = s[VERTEX][f.v[i]].p
					t.uv[k] = s[UV][f.u[i]].value
					t.n[k] = normals[f.n[i]]
				end
				table.insert(out, t)
			end
		end
		return out
	end
	function host.meshSurface(mesh)
		local s = meshes[mesh]
		if not s or host.isDestroyed(mesh) then
			return nil
		end
		return surfaceOf(s)
	end
	-- The triangles of the mesh a Content or content ID names: its linked
	-- EditableMesh, or headless.meshes[id]. Nil, with the ID, when neither exists.
	function host.contentSurface(content)
		if typeof(content) == "Content" then
			local mesh = host.meshFromContent(content)
			if mesh then
				return host.meshSurface(mesh)
			end
			content = content.Uri
		end
		if type(content) ~= "string" or content == "" then
			return nil
		end
		local all = headless.meshes or {}
		local fixture = all[content] or all[tonumber(string.match(content, "(%d+)$") or "")]
		if not fixture then
			return nil, content
		end
		if not (fixture.Vertices and fixture.Faces) then
			return surfaceOf(load(fixture, true))
		end
		-- Straight from the fixture, quads split as (1, 2, 3) and (1, 3, 4).
		local out, points, uvs = {}, fixture.Vertices, fixture.UVs or {}
		for _, corners in fixture.Faces do
			for k = 2, #corners - 1 do
				local t = { p = {}, uv = {} }
				for j, i in { corners[1], corners[k], corners[k + 1] } do
					t.p[j] = points[i] or error("The mesh fixture's Faces must index its Vertices", 3)
					t.uv[j] = uvs[i] or Vector2.zero
				end
				table.insert(out, t)
			end
		end
		return out
	end
	-- A mesh fixture with a mesh's vertices, faces and each vertex's first UV,
	-- and a copy of the mesh, for uploads and DataModel content.
	function host.meshFixture(mesh)
		local s = meshes[mesh]
		if not s or host.isDestroyed(mesh) then
			return nil
		end
		local index, points, uvs, faces = {}, {}, {}, {}
		for _, id in sorted(s[VERTEX]) do
			table.insert(points, s[VERTEX][id].p)
			index[id] = #points
		end
		for _, fid in sorted(s[FACE]) do
			local f, corners = s[FACE][fid], {}
			for k, v in f.v do
				corners[k] = index[v]
				uvs[index[v]] = uvs[index[v]] or s[UV][f.u[k]].value
			end
			table.insert(faces, corners)
		end
		local lo, hi = bounds(s)
		return { MeshSize = hi - lo, Vertices = points, Faces = faces, UVs = uvs }
	end
	-- A fixed-size copy of the mesh a Content or content ID names, each vertex moved.
	function host.deformedMesh(content, id, move)
		local mesh = host.meshFromContent(content)
		local s
		if mesh then
			s = copy(meshes[mesh], true)
		else
			local uri = if id ~= "" then id else content.Uri or ""
			local all = headless.meshes or {}
			local fixture = all[uri] or all[tonumber(string.match(uri, "(%d+)$") or "")]
			if not fixture then
				if uri ~= "" then
					host.limit("missingAsset")
					headless.missingAssets[uri] = true
				end
				return nil
			end
			s = load(fixture, true)
		end
		for _, v in s[VERTEX] do
			v.p = move(v.p)
		end
		return new(s)
	end
	function host.copyMesh(mesh)
		local s = meshes[mesh]
		return s and not host.isDestroyed(mesh) and new(copy(s, s.fixed)) or nil
	end
	-- Content read back from a MeshPart has lost its Object, so parts linked to a
	-- mesh are remembered and matched by their content.
	local linked = {}
	function host.linkMesh(part, mesh)
		linked[part] = mesh
	end
	function host.meshFromContent(content)
		local mesh = content.Object
		if not mesh then
			for part, m in linked do
				if not host.isDestroyed(part) and part.MeshContent == content then
					mesh = m
					break
				end
			end
		end
		if mesh and meshes[mesh] and not host.isDestroyed(mesh) then
			return mesh
		end
		return nil
	end
end
