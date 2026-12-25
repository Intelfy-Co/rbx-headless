-- EditableMesh: vertices, faces and their per-corner normals, UVs and colors,
-- with stable IDs, bones and FACS poses. Nothing is rendered. An ID is, as Studio's
-- are, a place among its kind plus 2^32 times the kind, plus 2^35 for every earlier
-- use of that place. The last thing taken away leaves its place to the next one added,
-- and the last of a list moves to where the one taken away was.
return function(host, env)
	local headless, method = env.headless, host.method
	local meshes = {}
	local VERTEX, NORMAL, COLOR, UV, FACE, BONE = 1, 2, 3, 4, 5, 6
	local LETTER = { "v", "n", "c", "u", "f", "b" }
	local KIND = { "Vertex", "Normal", "Color", "UV", "Face", "Bone" }
	local PLACES, AGE = 2 ^ 32, 2 ^ 35
	local MAX_VERTICES, MAX_TRIANGLES = 60000, 20000
	local A = Enum.MeshAttribute
	local function blank(fixed)
		local s = {
			fixed = fixed,
			triangles = 0,
			facs = {},
			correctives = {},
			-- By kind: every ID in the order Studio lists them (faces of four corners in a
			-- list of their own, which comes first), where each is, how many places there
			-- are, and the IDs that free places will give.
			order = {},
			quads = {},
			at = {},
			places = { 0, 0, 0, 0, 0, 0 },
			free = {},
			-- The face now in each place, and a count that dates when corners were set.
			faceIn = {},
			clock = 0,
			virtual = 0,
		}
		for kind = VERTEX, BONE do
			s[kind], s.order[kind], s.at[kind], s.free[kind] = {}, {}, {}, {}
		end
		return s
	end
	-- A destroyed mesh is an empty one.
	local function state(mesh)
		local s = meshes[mesh] or error("Expected ':' not '.' calling member function", 3)
		if not s.gone and host.isDestroyed(mesh) then
			s = blank(s.fixed)
			s.gone = true
			meshes[mesh] = s
		end
		return s
	end
	local function refuse(text)
		error(text, 0)
	end
	-- A number as the engine reads one for an ID.
	local function whole(v)
		if v == true or v == false then
			return if v then 1 else 0
		elseif v ~= v then
			return 0
		end
		return if v < 0 then math.ceil(v - 0.5) else math.floor(v + 0.5)
	end
	local function kindOf(id)
		local kind = id // PLACES % 8
		return if id > 0 and kind <= BONE then kind else 0
	end
	local function wrongKind(id, kind)
		local is = kindOf(id)
		refuse(
			`Unexpected EditableMesh id type. Expected {KIND[kind]} id, received {if is == 0
				then "value that doesn't appear to be an id"
				else KIND[is] .. " id"}`
		)
	end
	-- What an ID stands for, or an error. Some methods take 0 for an ID of nothing.
	local function get(s, kind, id, gone, strict)
		local item = s[kind][id]
		if item then
			return item, id
		end
		id = whole(id)
		if kindOf(id) ~= kind and (strict or id ~= 0) then
			wrongKind(id, kind)
		end
		return s[kind][id] or refuse(gone or "Invalid id"), id
	end
	local function growable(s)
		if s.fixed then
			refuse("EditableMesh is fixed-size, adding or removing elements is not allowed in-experience")
		end
	end

	-- Lists that fill the place of what leaves them with their last.
	local function put(s, kind, list, id)
		table.insert(list, id)
		s.at[kind][id] = #list
	end
	local function take(s, kind, list, id)
		local i, last = s.at[kind][id], table.remove(list)
		if last ~= id then
			list[i] = last
			s.at[kind][last] = i
		end
		s.at[kind][id] = nil
	end
	local function newId(s, kind)
		local id = table.remove(s.free[kind])
		if not id then
			s.places[kind] += 1
			id = kind * PLACES + s.places[kind]
		end
		return id
	end
	-- Several IDs at once: new places are made first, so the newest goes first.
	local function newIds(s, kind, n)
		local free, ids = s.free[kind], {}
		for _ = #free + 1, n do
			s.places[kind] += 1
			table.insert(free, kind * PLACES + s.places[kind])
		end
		for i = 1, n do
			ids[i] = table.remove(free)
		end
		return ids
	end
	local function add(s, kind, item)
		local id = newId(s, kind)
		s[kind][id] = item
		put(s, kind, s.order[kind], id)
		return id
	end
	local function drop(s, kind, id)
		take(s, kind, s.order[kind], id)
		s[kind][id] = nil
		table.insert(s.free[kind], id + AGE)
	end
	local function listed(s, kind)
		local ids = table.clone(s.order[kind])
		return if kind == FACE and #s.quads > 0 then table.move(ids, 1, #ids, #s.quads + 1, table.clone(s.quads)) else ids
	end
	local function sorted(t)
		local ids = {}
		for id in t do
			table.insert(ids, id)
		end
		table.sort(ids)
		return ids
	end

	-- Colors, alphas and weights are kept as bytes.
	local function byte(x)
		return if x > 0 then math.min(x * 256 // 1, 255) / 255 else 0
	end
	local STEP = Color3.new(1 / 255).R
	local function bytes(c)
		return Color3.new(byte(c.R) * 255 * STEP, byte(c.G) * 255 * STEP, byte(c.B) * 255 * STEP)
	end
	local function addVertex(s, p)
		if #s.order[VERTEX] >= MAX_VERTICES then
			refuse("EditableMesh cannot hold more than 60,000 vertices")
		end
		-- corners: the face corners at this vertex, the latest set last, each as four
		-- times the face's place plus the corner's number from 0.
		return add(s, VERTEX, { p = p, bones = {}, weights = {}, corners = {} })
	end
	local function addNormal(s, n)
		return add(s, NORMAL, { value = n })
	end
	local function addUV(s, uv)
		return add(s, UV, { value = uv })
	end
	local function addColor(s, c, a)
		return add(s, COLOR, { value = bytes(c), alpha = byte(a) })
	end

	-- Corners. A face keeps its vertices, their normals, UVs and colors, and when each
	-- corner was last set.
	local function attach(s, fid, f, i)
		s.clock += 1
		f.t[i] = s.clock
		table.insert(s[VERTEX][f.v[i]].corners, fid % PLACES * 4 + i - 1)
	end
	local function detach(s, fid, f, i)
		local corners, key = s[VERTEX][f.v[i]].corners, fid % PLACES * 4 + i - 1
		for k = #corners, 1, -1 do
			if corners[k] == key then
				table.remove(corners, k)
				return
			end
		end
	end
	local function cornerAt(s, key)
		local fid = s.faceIn[key // 4]
		return s[FACE][fid], key % 4 + 1, fid
	end
	-- A new corner has what the vertex's last set one has, or attributes of its own.
	local function fillCorner(s, f, i)
		local corners = s[VERTEX][f.v[i]].corners
		if #corners > 0 then
			local other, j = cornerAt(s, corners[#corners])
			f.n[i], f.u[i], f.c[i] = other.n[j], other.u[j], other.c[j]
		else
			f.n[i] = addNormal(s, nil)
			f.u[i] = addUV(s, Vector2.zero)
			f.c[i] = addColor(s, Color3.new(1, 1, 1), 1)
		end
	end
	local function polygons(s, f)
		return if #f.v == 4 then s.quads else s.order[FACE]
	end
	local function room(s, more)
		if s.triangles + more > MAX_TRIANGLES then
			refuse("EditableMesh cannot hold more than 20,000 triangles")
		end
		s.triangles += more
	end
	local function addFace(s, ids, id, like)
		room(s, #ids - 2)
		id = id or newId(s, FACE)
		local f = { v = ids, n = {}, u = {}, c = {}, t = {} }
		s[FACE][id], s.faceIn[id % PLACES] = f, id
		for i in ids do
			if like then
				f.n[i], f.u[i], f.c[i] = like.n[i], like.u[i], like.c[i]
			else
				fillCorner(s, f, i)
			end
			attach(s, id, f, i)
		end
		put(s, FACE, polygons(s, f), id)
		return id
	end
	-- The face that moves to where another was has its corners set again.
	local function leave(s, f, id)
		local list = polygons(s, f)
		local last = list[#list]
		take(s, FACE, list, id)
		if last ~= id then
			local moved = s[FACE][last]
			for i in moved.v do
				detach(s, last, moved, i)
				attach(s, last, moved, i)
			end
		end
	end
	local function removeFace(s, id)
		local f = s[FACE][id]
		for i in f.v do
			detach(s, id, f, i)
		end
		s.triangles -= #f.v - 2
		leave(s, f, id)
		s[FACE][id], s.faceIn[id % PLACES] = nil, nil
		table.insert(s.free[FACE], id + AGE)
	end
	local function newFace(s, ids)
		for i, v in ids do
			v = whole(v)
			if not s[VERTEX][v] then
				refuse(string.format("Unable to add new triangle, vertex id %d is invalid", v))
			end
			ids[i] = v
		end
		return addFace(s, ids)
	end

	-- A face's own normal, by Newell's method, so it points out of the front, where
	-- corners run counterclockwise.
	local function faceNormal(s, f)
		local sum = Vector3.zero
		for i = 1, #f.v do
			local a = s[VERTEX][f.v[i]].p
			local b = s[VERTEX][f.v[i % #f.v + 1]].p
			sum += Vector3.new((a.Y - b.Y) * (a.Z + b.Z), (a.Z - b.Z) * (a.X + b.X), (a.X - b.X) * (a.Y + b.Y))
		end
		return if sum.Magnitude > 1e-9 then sum.Unit else Vector3.zero
	end
	-- What a corner adds to its normal: the face's, by the square of the sine of the corner's angle.
	local function share(s, f, i, normal)
		local n = #f.v
		local p = s[VERTEX][f.v[i]].p
		local a, b = s[VERTEX][f.v[(i - 2) % n + 1]].p - p, s[VERTEX][f.v[i % n + 1]].p - p
		local size = a:Dot(a) * b:Dot(b)
		local c = a:Cross(b)
		return if size > 0 then normal * (c:Dot(c) / size) else Vector3.zero
	end
	-- The value of every normal that a face uses, in one pass over the faces. With only,
	-- just that one's.
	local function normalValues(s, only)
		local values, sums = {}, {}
		for _, fid in listed(s, FACE) do
			local f, own = s[FACE][fid], nil
			for i, id in f.n do
				if only and id ~= only then
					continue
				end
				local given = s[NORMAL][id].value
				if given then
					values[id] = given
				else
					own = own or faceNormal(s, f)
					sums[id] = (sums[id] or Vector3.zero) + share(s, f, i, own)
				end
			end
		end
		for id, sum in sums do
			values[id] = if sum.Magnitude > 1e-9 then sum.Unit else Vector3.zero
		end
		return values
	end
	local function normalValue(s, id)
		return s[NORMAL][id].value or normalValues(s, id)[id] or Vector3.zero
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
				return s ~= nil and (s.fixed or host.isDestroyed(mesh))
			end,
		},
	})

	-- The methods here that Studio does not check as it does most, with what they say
	-- when called with nothing. The value itself counts as their first argument.
	local BARE = "EditableMesh function: expects 1 argument"
	host.ownArguments = host.ownArguments or {}
	local function bare(name, want, fn)
		host.ownArguments["EditableMesh." .. name] = true
		method("EditableMesh", name, function(mesh, ...)
			if select("#", ...) == 0 then
				refuse(want)
			end
			return fn(state(mesh), ...)
		end)
	end
	-- An ID as those methods take one. The error is on the line of the call.
	local function idGiven(v, n, name)
		if type(v) ~= "number" then
			error(`invalid argument #{n} to '{name}' (int64 expected, got {host.typeName(v)})`, 4)
		end
		return whole(v)
	end

	-- Adding elements.
	method("EditableMesh", "AddVertex", function(mesh, p)
		local s = state(mesh)
		growable(s)
		return addVertex(s, p)
	end)
	method("EditableMesh", "AddNormal", function(mesh, n)
		local s = state(mesh)
		growable(s)
		return addNormal(s, n)
	end)
	method("EditableMesh", "AddUV", function(mesh, uv)
		local s = state(mesh)
		growable(s)
		return addUV(s, uv)
	end)
	method("EditableMesh", "AddColor", function(mesh, c, a)
		local s = state(mesh)
		growable(s)
		return addColor(s, c, a)
	end)
	method("EditableMesh", "AddTriangle", function(mesh, a, b, c)
		local s = state(mesh)
		growable(s)
		return newFace(s, { a, b, c })
	end)
	bare("AddFace", "AddFace called with 0 vertices, currently only supports 3 or 4 vertices", function(s, ...)
		growable(s)
		local n, ids = select("#", ...), {}
		if type((...)) == "table" then
			refuse("AddFace takes vertex IDs as separate arguments, e.g. AddFace(v0, v1, v2).")
		elseif n ~= 3 and n ~= 4 then
			refuse(`AddFace called with {n} vertices, currently only supports 3 or 4 vertices`)
		end
		for i = 1, n do
			ids[i] = idGiven((select(i, ...)), i + 1, "AddFace")
		end
		return newFace(s, ids)
	end)

	-- Reading and writing attribute values.
	method("EditableMesh", "GetPosition", function(mesh, v)
		return get(state(mesh), VERTEX, v).p
	end)
	method("EditableMesh", "SetPosition", function(mesh, v, p)
		get(state(mesh), VERTEX, v).p = p
	end)
	-- The optional getters return nil for what the mesh no longer holds.
	local function find(mesh, kind, id)
		local s = state(mesh)
		id = whole(id)
		if kindOf(id) ~= kind then
			wrongKind(id, kind)
		end
		return s[kind][id], s, id
	end
	method("EditableMesh", "GetNormal", function(mesh, id)
		local n, s, at = find(mesh, NORMAL, id)
		return if n then normalValue(s, at) else nil
	end)
	method("EditableMesh", "SetNormal", function(mesh, id, n)
		get(state(mesh), NORMAL, id).value = n
	end)
	method("EditableMesh", "ResetNormal", function(mesh, id)
		get(state(mesh), NORMAL, id).value = nil
	end)
	method("EditableMesh", "GetUV", function(mesh, id)
		local uv = find(mesh, UV, id)
		return uv and uv.value
	end)
	method("EditableMesh", "SetUV", function(mesh, id, uv)
		get(state(mesh), UV, id).value = uv
	end)
	method("EditableMesh", "GetColor", function(mesh, id)
		local c = find(mesh, COLOR, id)
		return c and c.value
	end)
	method("EditableMesh", "SetColor", function(mesh, id, c)
		get(state(mesh), COLOR, id).value = bytes(c)
	end)
	method("EditableMesh", "GetColorAlpha", function(mesh, id)
		local c = find(mesh, COLOR, id)
		return c and c.alpha
	end)
	method("EditableMesh", "SetColorAlpha", function(mesh, id, a)
		get(state(mesh), COLOR, id).alpha = byte(a)
	end)

	-- Listing elements.
	for name, kind in { GetVertices = VERTEX, GetFaces = FACE, GetNormals = NORMAL, GetUVs = UV, GetColors = COLOR, GetBones = BONE } do
		method("EditableMesh", name, function(mesh)
			return listed(state(mesh), kind)
		end)
	end

	-- Faces and their corners.
	local CORNER = { [NORMAL] = "n", [UV] = "u", [COLOR] = "c" }
	for name, key in { GetFaceVertices = "v", GetFaceNormals = "n", GetFaceUVs = "u", GetFaceColors = "c" } do
		bare(name, BARE, function(s, fid)
			return table.clone(get(s, FACE, idGiven(fid, 2, name))[key])
		end)
	end
	local function setCorner(s, fid, f, i, kind, id)
		local key = CORNER[kind]
		if f[key][i] ~= id then
			detach(s, fid, f, i)
			f[key][i] = id
			attach(s, fid, f, i)
		end
	end
	local function setCorners(s, fid, f, kind, ids)
		if #ids ~= #f.v then
			refuse("Number of attributes provided does not match face")
		end
		local list = {}
		for i, id in ids do
			list[i] = select(2, get(s, kind, id))
		end
		for i, id in list do
			setCorner(s, fid, f, i, kind, id)
		end
	end
	for name, kind in { SetFaceNormals = NORMAL, SetFaceUVs = UV, SetFaceColors = COLOR } do
		bare(name, "EditableMesh function: expects 2 arguments", function(s, fid, ids)
			local f, at = get(s, FACE, idGiven(fid, 2, name))
			if type(ids) ~= "table" then
				refuse("EditableMesh function: second argument should be a table")
			end
			setCorners(s, at, f, kind, ids)
		end)
	end
	-- Corners that stay keep their attributes; new ones are filled as AddFace does.
	local function setVertices(s, fid, f, ids)
		if #ids ~= 3 and #ids ~= 4 then
			refuse("SetFaceVertices: only 3 or 4 vertices supported")
		end
		local list = {}
		for i, v in ids do
			list[i] = select(2, get(s, VERTEX, v))
		end
		if #list ~= #f.v then
			growable(s)
			room(s, #list - #f.v)
			leave(s, f, fid)
		end
		for i in f.v do
			detach(s, fid, f, i)
		end
		local before = #f.v
		f.v = list
		for i in list do
			if i > before then
				fillCorner(s, f, i)
			end
			attach(s, fid, f, i)
		end
		for i = #list + 1, before do
			f.n[i], f.u[i], f.c[i], f.t[i] = nil, nil, nil, nil
		end
		if #list ~= before then
			put(s, FACE, polygons(s, f), fid)
		end
	end
	bare("SetFaceVertices", "SetFaceVertices: expects 3 arguments", function(s, fid, ids)
		local f, at = get(s, FACE, idGiven(fid, 2, "SetFaceVertices"), "Invalid faceId", true)
		if type(ids) ~= "table" then
			refuse("SetFaceVertices: second argument should be an array")
		end
		setVertices(s, at, f, ids)
	end)
	local function corner(s, v, fid)
		local f, at = get(s, FACE, fid)
		return f, table.find(f.v, whole(v)) or refuse("vertexId not found on requested face"), at
	end
	for suffix, kind in { Normal = NORMAL, UV = UV, Color = COLOR } do
		method("EditableMesh", "GetVertexFace" .. suffix, function(mesh, v, fid)
			local f, i = corner(state(mesh), v, fid)
			return f[CORNER[kind]][i]
		end)
		method("EditableMesh", "SetVertexFace" .. suffix, function(mesh, v, fid, id)
			local s = state(mesh)
			local f, i, at = corner(s, v, fid)
			local _, given = get(s, kind, id)
			setCorner(s, at, f, i, kind, given)
		end)
	end
	-- The faces of a vertex's corners, or their attributes, the last set first. One that
	-- two corners have is there twice.
	local function around(s, vertex, key)
		local out, corners = {}, vertex.corners
		for k = #corners, 1, -1 do
			local f, i, fid = cornerAt(s, corners[k])
			table.insert(out, if key then f[key][i] else fid)
		end
		return out
	end
	for suffix, key in { Faces = false, Normals = "n", UVs = "u", Colors = "c" } do
		local name = "GetVertex" .. suffix
		bare(name, BARE, function(s, v)
			return around(s, get(s, VERTEX, idGiven(v, 2, name)), key)
		end)
	end
	-- The corners that use an attribute, the last set first, as faces and as vertices.
	local function users(s, kind, id)
		local found, key = {}, CORNER[kind]
		for fid, f in s[FACE] do
			for i, a in f[key] do
				if a == id then
					table.insert(found, { t = f.t[i], face = fid, vertex = f.v[i], i = i })
				end
			end
		end
		table.sort(found, function(a, b)
			return a.t > b.t
		end)
		return found
	end
	for suffix, kind in { Normal = NORMAL, UV = UV, Color = COLOR } do
		for prefix, key in { GetFacesWith = "face", GetVerticesWith = "vertex" } do
			local name = prefix .. suffix
			bare(name, BARE, function(s, id)
				local _, at = get(s, kind, idGiven(id, 2, name))
				local out = {}
				for i, user in users(s, kind, at) do
					out[i] = user[key]
				end
				return out
			end)
		end
	end
	-- The older forms, which take any kind of ID: a vertex, normal, UV or color, or for
	-- the vertices also a face.
	local function lookUp(mesh, id, last)
		local s = state(mesh)
		id = whole(id)
		local kind = kindOf(id)
		if kind == 0 or kind > last then
			refuse("Invalid attribute type index used")
		end
		return s, kind, s[kind][id], id
	end
	-- The faces around the vertex that last had the attribute, from that corner on.
	method("EditableMesh", "GetFacesWithAttribute", function(mesh, id)
		local s, kind, item, at = lookUp(mesh, id, UV)
		if not item then
			return {}
		elseif kind == VERTEX then
			return around(s, item)
		end
		local user = users(s, kind, at)[1]
		if not user then
			return {}
		end
		local vertex = s[VERTEX][user.vertex]
		local list, from = around(s, vertex), table.find(vertex.corners, user.face % PLACES * 4 + user.i - 1)
		from = #list - from
		local out = {}
		for i = 1, #list do
			out[i] = list[(from + i - 1) % #list + 1]
		end
		return out
	end)
	method("EditableMesh", "GetVerticesWithAttribute", function(mesh, id)
		local s, kind, item, at = lookUp(mesh, id, FACE)
		if not item then
			return {}
		elseif kind == VERTEX then
			return { at }
		elseif kind == FACE then
			return table.clone(item.v)
		end
		local out = {}
		for _, user in users(s, kind, at) do
			if not table.find(out, user.vertex) then
				table.insert(out, user.vertex)
			end
		end
		return out
	end)
	-- The face on the other side of the edge from one corner to the next: there is one
	-- only where the edge has just two faces, which run along it in opposite directions.
	local function across(s, a, b, fid)
		local found, n = nil, 0
		for _, key in s[VERTEX][a].corners do
			local f, i, other = cornerAt(s, key)
			local before, after = f.v[(i - 2) % #f.v + 1], f.v[i % #f.v + 1]
			if before == b then
				n += 1
				if other ~= fid then
					found = other
				end
			end
			if after == b then
				n += 1
			end
		end
		return if n == 2 then found else nil
	end
	method("EditableMesh", "GetAdjacentFaces", function(mesh, fid)
		local s = state(mesh)
		local f, at = get(s, FACE, fid, "Invalid faceId", true)
		local out = {}
		for i, v in f.v do
			table.insert(out, across(s, f.v[(i - 2) % #f.v + 1], v, at))
		end
		return out
	end)
	method("EditableMesh", "GetAdjacentVertices", function(mesh, v)
		local s = state(mesh)
		local vertex, at = get(s, VERTEX, v)
		local out, corners = {}, vertex.corners
		for k = #corners, 1, -1 do
			local f, i, fid = cornerAt(s, corners[k])
			local after = f.v[i % #f.v + 1]
			table.insert(out, f.v[(i - 2) % #f.v + 1])
			if not across(s, at, after, fid) then
				table.insert(out, after)
			end
		end
		return out
	end)

	-- Removing elements.
	method("EditableMesh", "RemoveFace", function(mesh, fid)
		local s = state(mesh)
		growable(s)
		local _, at = get(s, FACE, fid, "Invalid faceId", true)
		removeFace(s, at)
	end)
	method("EditableMesh", "RemoveUnused", function(mesh)
		local s = state(mesh)
		growable(s)
		local used = {}
		for _, f in s[FACE] do
			for _, key in { "v", "n", "u", "c" } do
				for _, id in f[key] do
					used[id] = true
				end
			end
		end
		local removed = {}
		for _, kind in { VERTEX, NORMAL, COLOR, UV } do
			for _, id in listed(s, kind) do
				if not used[id] then
					drop(s, kind, id)
					table.insert(removed, id)
				end
			end
		end
		return removed
	end)
	method("EditableMesh", "Clear", function(mesh)
		growable(state(mesh))
		meshes[mesh] = blank(false)
	end)
	-- Faces at a vertex within the tolerance of earlier ones move to the first of them,
	-- with their own attributes. The vertices stay, unused. What is returned, by the IDs as
	-- text, only has those of a vertex with several later ones near it, and the last such
	-- vertex that was not itself merged.
	method("EditableMesh", "MergeVertices", function(mesh, tolerance)
		local s = state(mesh)
		local ids = listed(s, VERTEX)
		local moved, map = {}, {}
		-- Vertices by the cube they are in, a little wider than the tolerance, so that only
		-- those in cubes that touch can be near enough. Two cubes may share a list.
		local wide = if tolerance > 0 then tolerance * 1.01 else 1
		local cubes, rank = {}, {}
		local function cube(x, y, z)
			return (x * 2097152 + y) * 2097152 + z
		end
		local function placeOf(p)
			local x, y, z = math.floor(p.X / wide), math.floor(p.Y / wide), math.floor(p.Z / wide)
			-- One that is nowhere is near nothing.
			return if math.abs(cube(x, y, z)) < math.huge then x else nil, y, z
		end
		for i, id in ids do
			rank[id] = i
			local x, y, z = placeOf(s[VERTEX][id].p)
			if x then
				local key = cube(x, y, z)
				cubes[key] = cubes[key] or {}
				table.insert(cubes[key], id)
			end
		end
		for i, a in ids do
			local p = s[VERTEX][a].p
			local x, y, z = placeOf(p)
			local near, seen = {}, {}
			for k = 0, if x then 26 else -1 do
				for _, b in cubes[cube(x + k % 3 - 1, y + k // 3 % 3 - 1, z + k // 9 - 1)] or {} do
					if rank[b] > i and not seen[b] and (p - s[VERTEX][b].p).Magnitude <= tolerance then
						seen[b] = true
						table.insert(near, b)
					end
				end
			end
			for _, b in near do
				if #near > 1 and not (moved[b] and map[a]) then
					map[b] = a
				end
				moved[b] = moved[b] or a
			end
		end
		if next(moved) then
			for _, fid in listed(s, FACE) do
				local f = s[FACE][fid]
				for i, v in f.v do
					if moved[v] then
						detach(s, fid, f, i)
						f.v[i] = moved[v]
						attach(s, fid, f, i)
					end
				end
			end
		end
		local out = {}
		for b, a in map do
			out[string.format("%d", b)] = a
		end
		return out
	end)
	-- A quad is two triangles, on the shorter of its diagonals. Triangulate splits it so
	-- that the corners off the diagonal add up to no more than half a turn.
	local FIRST, SECOND, WHOLE = { { 1, 2, 3 }, { 3, 4, 1 } }, { { 2, 3, 4 }, { 4, 1, 2 } }, { { 1, 2, 3 } }
	local function triangles(s, f, round)
		local v = f.v
		if #v == 3 then
			return WHOLE
		end
		local at = s[VERTEX]
		local a, b, c, d = at[v[1]].p, at[v[2]].p, at[v[3]].p, at[v[4]].p
		if not round then
			return if (a - c).Magnitude <= (b - d).Magnitude then FIRST else SECOND
		end
		local function angle(p)
			local x, y = a - p, c - p
			return math.atan2(x:Cross(y).Magnitude, x:Dot(y))
		end
		return if angle(b) + angle(d) <= math.pi + 1e-6 then FIRST else SECOND
	end
	method("EditableMesh", "Triangulate", function(mesh)
		local s = state(mesh)
		local quads, parts = table.clone(s.quads), {}
		for _, fid in quads do
			local f = s[FACE][fid]
			for _, tri in triangles(s, f, true) do
				local part = { v = {}, n = {}, u = {}, c = {} }
				for key, list in part do
					for i, k in tri do
						list[i] = f[key][k]
					end
				end
				table.insert(parts, part)
			end
		end
		for i = #quads, 1, -1 do
			removeFace(s, quads[i])
		end
		for i, id in newIds(s, FACE, #parts) do
			addFace(s, parts[i].v, id, parts[i])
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
		local s = state(mesh)
		local lo, hi = bounds(s)
		return if next(s[VERTEX]) then hi - lo else Vector3.one * -math.huge
	end)
	method("EditableMesh", "GetCenter", function(mesh)
		local s = state(mesh)
		local lo, hi = bounds(s)
		return if next(s[VERTEX]) then (lo + hi) / 2 else Vector3.zero
	end)
	-- With no vertices, the closest vertex is 0.
	method("EditableMesh", "FindClosestVertex", function(mesh, point)
		local s = state(mesh)
		local best, dist = 0, math.huge
		for _, id in s.order[VERTEX] do
			local d = (s[VERTEX][id].p - point).Magnitude
			if d < dist then
				best, dist = id, d
			end
		end
		return best
	end)
	method("EditableMesh", "FindVerticesWithinSphere", function(mesh, center, radius)
		local s = state(mesh)
		local out = {}
		for _, id in s.order[VERTEX] do
			if (s[VERTEX][id].p - center).Magnitude <= radius then
				table.insert(out, id)
			end
		end
		return out
	end)
	-- The direction's length is the ray's length; both sides of a face are hit.
	method("EditableMesh", "RaycastLocal", function(mesh, origin, direction)
		local s = state(mesh)
		local best
		for _, fid in listed(s, FACE) do
			local f = s[FACE][fid]
			for _, tri in triangles(s, f) do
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
		if best then
			return best.fid, origin + direction * best.t, best.bary, best.ids[1], best.ids[2], best.ids[3]
		end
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
	-- One without an area has no place in it to give, though it has a closest point.
	local NOWHERE = Vector3.one * (0 / 0)
	method("EditableMesh", "FindClosestPointOnSurface", function(mesh, point)
		local s = state(mesh)
		local best
		for _, fid in listed(s, FACE) do
			local f = s[FACE][fid]
			for _, tri in triangles(s, f) do
				local ids = { f.v[tri[1]], f.v[tri[2]], f.v[tri[3]] }
				local a, b, c = s[VERTEX][ids[1]].p, s[VERTEX][ids[2]].p, s[VERTEX][ids[3]].p
				local q, bary
				if (b - a):Cross(c - a).Magnitude > 0 then
					q, bary = closestOnTriangle(point, a, b, c)
				else
					q, bary = a, NOWHERE
					for _, side in { { a, b }, { b, c }, { c, a } } do
						local along = side[2] - side[1]
						local size = along:Dot(along)
						local at = side[1] + along * (if size > 0 then math.clamp(along:Dot(point - side[1]) / size, 0, 1) else 0)
						if (at - point).Magnitude < (q - point).Magnitude then
							q = at
						end
					end
				end
				local d = (q - point).Magnitude
				if not best or d < best.d then
					best = { d = d, fid = fid, q = q, bary = bary, ids = ids }
				end
			end
		end
		if not best then
			refuse("EditableMesh Error: Empty Result")
		end
		return best.fid, best.q, best.bary, best.ids[1], best.ids[2], best.ids[3]
	end)
	-- A letter and the place, and how often the place was used before.
	method("EditableMesh", "IdDebugString", function(mesh, id)
		state(mesh)
		id = whole(id)
		if id == 0 then
			return "Invalid"
		end
		local kind, age = id // PLACES % 8, id // AGE
		local text = (LETTER[kind] or (if kind == 0 then "?" else "")) .. string.format("%d", id % PLACES)
		return if age ~= 0 then `{text},{age + 1}` else text
	end)

	-- Batches.
	local KINDS = { [A.Vertex] = VERTEX, [A.Face] = FACE, [A.Normal] = NORMAL, [A.UV] = UV, [A.Color] = COLOR }
	local function attribute(v)
		if type(v) == "number" then
			v = if v % 1 == 0 then A:FromValue(v) else nil
		elseif type(v) == "string" then
			v = A:FromName(v)
		end
		return typeof(v) == "EnumItem" and KINDS[v] or refuse("Invalid value for enum 'MeshAttribute'")
	end
	local function array(v, text)
		if type(v) ~= "table" then
			refuse(text)
		end
		return v
	end
	local function sameLength(a, b, text)
		if #a ~= #b then
			refuse(text .. " must be the same length")
		end
	end
	-- The IDs a list names, each of the kind.
	local function namedBy(s, kind, ids, gone, strict)
		local out = {}
		for i, id in ids do
			out[i] = select(2, get(s, kind, id, gone, strict))
		end
		return out
	end
	-- A batch method: how many arguments it wants, and what they are.
	local function batch(name, n, want, fn)
		host.ownArguments["EditableMesh." .. name] = true
		method("EditableMesh", name, function(mesh, ...)
			if select("#", ...) < n then
				refuse(`{name}: expects {want}`)
			end
			return fn(state(mesh), ...)
		end)
	end
	local ADDS = {
		[VERTEX] = { n = 1, want = "1 argument (positions)", name = "positions" },
		[NORMAL] = { n = 1, want = "1 argument (normals)", name = "normals" },
		[UV] = { n = 1, want = "1 argument (uvs)", name = "uvs" },
		[COLOR] = { n = 2, want = "2 arguments (colors, alphas)", name = "colors" },
		[FACE] = { n = 1, want = "1 argument (faces)", name = "faces" },
	}
	local VALUES = { [VERTEX] = "Vector3", [NORMAL] = "Vector3", [UV] = "Vector2", [COLOR] = "Color3" }
	batch("BatchAdd", 2, "at least 2 arguments (attr, data)", function(s, which, data, ...)
		local kind = attribute(which)
		growable(s)
		local adds, prefix = ADDS[kind], `BatchAdd(Enum.MeshAttribute.{KIND[kind]}, ...): `
		if select("#", ...) ~= adds.n - 1 then
			refuse(`{prefix}expects {adds.want}`)
		end
		array(data, `{prefix}{adds.name} must be an array`)
		local alphas = ...
		if kind == COLOR then
			array(alphas, `{prefix}alphas must be an array`)
			sameLength(data, alphas, `{prefix}colors and alphas arrays`)
		elseif kind == FACE then
			local faces, out, count = {}, {}, { [3] = {}, [4] = {} }
			for i, ids in data do
				if type(ids) ~= "table" then
					refuse(`{prefix}element {i} must be an array of 3 or 4 vertex ids`)
				elseif not count[#ids] then
					refuse(`{prefix}element {i} must have 3 or 4 vertex ids, got {#ids}`)
				end
				faces[i] = namedBy(s, VERTEX, ids)
				table.insert(count[#ids], i)
			end
			for _, list in { count[3], count[4] } do
				for k, id in newIds(s, FACE, #list) do
					out[list[k]] = addFace(s, faces[list[k]], id)
				end
			end
			return out
		end
		-- All are added before any is given its value.
		local ids = {}
		for i in data do
			ids[i] = if kind == VERTEX
				then addVertex(s, Vector3.zero)
				elseif kind == NORMAL then addNormal(s, Vector3.zero)
				elseif kind == UV then addUV(s, Vector2.zero)
				else addColor(s, Color3.new(1, 1, 1), 1)
		end
		for i, value in data do
			if typeof(value) ~= VALUES[kind] then
				local n = if kind == COLOR then 5 elseif kind == UV then 4 else -1
				error(`invalid argument #{n} to 'BatchAdd' ({VALUES[kind]} expected, got {host.typeName(value)})`, 3)
			end
			local item = s[kind][ids[i]]
			if kind == VERTEX then
				item.p = value
			elseif kind == COLOR then
				item.value, item.alpha = bytes(value), byte(tonumber(alphas[i]) or 0)
			else
				item.value = value
			end
		end
		return ids
	end)
	-- The kind of the first ID, which must be one with values.
	local function valued(ids, name)
		local kind = if type(ids[1]) == "number" then kindOf(whole(ids[1])) else 0
		if not VALUES[kind] then
			refuse(`{name} type {kind}`)
		end
		return kind
	end
	batch("BatchGetValues", 1, "1 argument (ids)", function(s, ids)
		array(ids, "BatchGetValues: ids must be an array")
		if #ids == 0 then
			return {}, {}
		end
		local kind = valued(ids, "BatchGetValues: unsupported ID")
		ids = namedBy(s, kind, ids)
		local values, alphas = {}, {}
		local normals = kind == NORMAL and normalValues(s)
		for i, id in ids do
			local item = s[kind][id]
			if kind == VERTEX then
				values[i] = item.p
			elseif normals then
				values[i] = item.value or normals[id] or Vector3.zero
			else
				values[i], alphas[i] = item.value, item.alpha
			end
		end
		if kind == COLOR then
			return values, alphas
		end
		return values
	end)
	batch("BatchSetValues", 2, "2 arguments (ids, values)", function(s, ids, values)
		array(ids, "BatchSetValues: ids must be an array")
		if values ~= nil then
			array(values, "BatchSetValues: values must be an array or nil")
			sameLength(ids, values, "BatchSetValues: ids and values arrays")
		end
		if #ids == 0 then
			return
		end
		local kind = valued(ids, "BatchSetValues: unsupported ID")
		if values == nil and kind ~= NORMAL then
			refuse("BatchSetValues: values may only be nil for normals")
		end
		local alpha = kind == COLOR and type(values[1]) == "number"
		for i, id in ids do
			local item = get(s, kind, id)
			local v = values and values[i]
			if values and typeof(v) ~= (if alpha then "number" else VALUES[kind]) then
				local where = if kind == UV or kind == COLOR then "#4 to 'BatchSetValues'" else "#-1"
				error(`invalid argument {where} ({if alpha then "number" else VALUES[kind]} expected, got {host.typeName(v)})`, 3)
			end
			if kind == VERTEX then
				item.p = v
			elseif alpha then
				item.alpha = byte(v)
			else
				item.value = if kind == COLOR then bytes(v) else v
			end
		end
	end)
	local function unsupported(name, kind)
		refuse(`{name}: Enum.MeshAttribute.{KIND[kind]} is not supported`)
	end
	batch("BatchGetFaceAttributes", 2, "2 arguments (attr, faceIds)", function(s, which, faceIds)
		local kind = attribute(which)
		array(faceIds, "BatchGetFaceAttributes: ids must be an array")
		if kind == FACE then
			unsupported("BatchGetFaceAttributes", kind)
		end
		local out = {}
		for i, fid in namedBy(s, FACE, faceIds) do
			out[i] = table.clone(s[FACE][fid][CORNER[kind] or "v"])
		end
		return out
	end)
	batch("BatchSetFaceAttributes", 2, "2 arguments (faceIds, attributeIdArrays)", function(s, faceIds, arrays)
		array(faceIds, "BatchSetFaceAttributes: faceIds must be an array")
		array(arrays, "BatchSetFaceAttributes: attributeIdArrays must be an array of arrays")
		sameLength(faceIds, arrays, "BatchSetFaceAttributes: faceIds and attributeIdArrays")
		for i, ids in arrays do
			array(ids, `BatchSetFaceAttributes: element {i} of attributeIdArrays is not an array`)
		end
		for i, fid in namedBy(s, FACE, faceIds) do
			local f, ids = s[FACE][fid], arrays[i]
			local kind = if #ids > 0 then valued(ids, "BatchSetFaceAttributes: unsupported attribute ID") else NORMAL
			if kind == VERTEX then
				setVertices(s, fid, f, ids)
			else
				setCorners(s, fid, f, kind, ids)
			end
		end
	end)
	batch("BatchGetVertexAttributes", 2, "2 arguments (attr, vertexIds)", function(s, which, vertexIds)
		local kind = attribute(which)
		array(vertexIds, "BatchGetVertexAttributes: ids must be an array")
		if kind == VERTEX then
			unsupported("BatchGetVertexAttributes", kind)
		end
		local out = {}
		for i, v in namedBy(s, VERTEX, vertexIds) do
			out[i] = around(s, s[VERTEX][v], CORNER[kind])
		end
		return out
	end)
	batch("BatchGetVertexFaceAttributes", 3, "3 arguments (attr, vertexIds, faceIds)", function(s, which, vertexIds, faceIds)
		local kind = attribute(which)
		array(vertexIds, "BatchGetVertexFaceAttributes: vertexIds must be an array")
		array(faceIds, "BatchGetVertexFaceAttributes: faceIds must be an array")
		sameLength(vertexIds, faceIds, "BatchGetVertexFaceAttributes: vertexIds and faceIds arrays")
		if not CORNER[kind] then
			unsupported("BatchGetVertexFaceAttributes", kind)
		end
		local out = {}
		for i, v in vertexIds do
			local _, at = get(s, VERTEX, v)
			local f = get(s, FACE, faceIds[i])
			out[i] = f[CORNER[kind]][table.find(f.v, at) or refuse("Invalid id")]
		end
		return out
	end)
	batch("BatchSetVertexFaceAttributes", 3, "3 arguments (vertexIds, faceIds, attributeIds)", function(s, vertexIds, faceIds, given)
		array(vertexIds, "BatchSetVertexFaceAttributes: vertexIds must be an array")
		for _, list in { { faceIds, "faceIds" }, { given, "attributeIds" } } do
			if type(list[1]) ~= "table" or #list[1] ~= #vertexIds then
				refuse(`BatchSetVertexFaceAttributes: {list[2]} must be an array the same size as vertexIds`)
			end
		end
		for i, v in vertexIds do
			local _, at = get(s, VERTEX, v)
			local f, fid = get(s, FACE, faceIds[i])
			local kind = kindOf(whole(given[i]))
			if not CORNER[kind] then
				refuse(`BatchSetVertexFaceAttributes: unsupported attribute ID type {kind}`)
			end
			local _, id = get(s, kind, given[i])
			setCorner(s, fid, f, table.find(f.v, at) or refuse("Invalid id"), kind, id)
		end
	end)
	-- Every ID is checked before any face goes, the last named first.
	batch("BatchRemove", 1, "1 argument (faceIds)", function(s, faceIds)
		growable(s)
		array(faceIds, "BatchRemove: faceIds must be an array")
		local ids = namedBy(s, FACE, faceIds, "Invalid faceId", true)
		for i = #ids, 1, -1 do
			if s[FACE][ids[i]] then
				removeFace(s, ids[i])
			end
		end
	end)

	-- Bones, in the mesh's bind pose. The virtual ones come first in their list.
	local function boneName(s, name, except)
		if name == "" then
			refuse("EditableMesh Error: Bone name missing")
		elseif #name > 100 then
			refuse("EditableMesh Error: Bone name is longer than 100 characters")
		end
		for id, b in s[BONE] do
			if id ~= except and b.name == name then
				refuse("EditableMesh Error: Bone name already exists in the mesh")
			end
		end
		return name
	end
	local function parentOf(s, bone, parent)
		if parent == nil or whole(parent) == 0 then
			return 0
		end
		local _, id = get(s, BONE, parent)
		local at = id
		while at ~= 0 do
			if at == bone then
				refuse("EditableMesh Error: Invalid bone parent")
			end
			at = s[BONE][at].parent
		end
		return id
	end
	local function swap(s, i, j)
		local list, at = s.order[BONE], s.at[BONE]
		list[i], list[j] = list[j], list[i]
		at[list[i]], at[list[j]] = i, j
	end
	local function setVirtual(s, id, on)
		local bone = s[BONE][id]
		if bone.virtual ~= on then
			if on then
				s.virtual += 1
				swap(s, s.at[BONE][id], s.virtual)
			else
				swap(s, s.at[BONE][id], s.virtual)
				s.virtual -= 1
			end
			bone.virtual = on
		end
	end
	method("EditableMesh", "AddBone", function(mesh, options)
		local s = state(mesh)
		growable(s)
		for _, want in { { "Name", "string" }, { "CFrame", "CFrame" }, { "Virtual", "boolean" } } do
			local v = options[want[1]]
			if v == nil then
				refuse(`Missing bone {want[1]} value`)
			elseif typeof(v) ~= want[2] then
				refuse("Variant cast failed")
			end
		end
		local name = boneName(s, options.Name)
		local parent = parentOf(s, nil, options.ParentId)
		local id = add(s, BONE, { name = name, parent = parent, cframe = options.CFrame, virtual = false })
		setVirtual(s, id, options.Virtual)
		return id
	end)
	-- Children of a removed bone become roots, and its skinning weights and pose
	-- entries go with it, as do the poses left with none.
	local function forget(poses, bone, key)
		for at, pose in poses do
			local bones = if key then pose[key] else pose
			bones[bone] = nil
			if not next(bones) then
				poses[at] = nil
			end
		end
	end
	method("EditableMesh", "RemoveBone", function(mesh, id)
		local s = state(mesh)
		growable(s)
		local _, bone = get(s, BONE, id)
		setVirtual(s, bone, false)
		drop(s, BONE, bone)
		for _, b in s[BONE] do
			if b.parent == bone then
				b.parent = 0
			end
		end
		for _, v in s[VERTEX] do
			for i = #v.bones, 1, -1 do
				if v.bones[i] == bone then
					table.remove(v.bones, i)
					table.remove(v.weights, i)
				end
			end
		end
		forget(s.facs, bone)
		forget(s.correctives, bone, "bones")
	end)
	method("EditableMesh", "GetBoneByName", function(mesh, name)
		local s = state(mesh)
		for id, b in s[BONE] do
			if b.name == name then
				return id
			end
		end
		refuse(`No bone named "{name}"`)
	end)
	method("EditableMesh", "GetBoneName", function(mesh, bone)
		return get(state(mesh), BONE, bone).name
	end)
	method("EditableMesh", "SetBoneName", function(mesh, bone, name)
		local s = state(mesh)
		local b, id = get(s, BONE, bone)
		b.name = boneName(s, name, id)
	end)
	method("EditableMesh", "GetBoneParent", function(mesh, bone)
		return get(state(mesh), BONE, bone).parent
	end)
	method("EditableMesh", "SetBoneParent", function(mesh, bone, parent)
		local s = state(mesh)
		local b, id = get(s, BONE, bone)
		b.parent = parentOf(s, id, parent)
	end)
	method("EditableMesh", "GetBoneCFrame", function(mesh, bone)
		return get(state(mesh), BONE, bone).cframe
	end)
	method("EditableMesh", "SetBoneCFrame", function(mesh, bone, cf)
		get(state(mesh), BONE, bone).cframe = cf
	end)
	method("EditableMesh", "GetBoneIsVirtual", function(mesh, bone)
		return get(state(mesh), BONE, bone).virtual
	end)
	method("EditableMesh", "SetBoneIsVirtual", function(mesh, bone, virtual)
		local s = state(mesh)
		local _, id = get(s, BONE, bone)
		setVirtual(s, id, virtual)
	end)
	-- Up to 4 bones skin a vertex, with one weight each.
	method("EditableMesh", "GetVertexBones", function(mesh, v)
		return table.clone(get(state(mesh), VERTEX, v).bones)
	end)
	method("EditableMesh", "GetVertexBoneWeights", function(mesh, v)
		return table.clone(get(state(mesh), VERTEX, v).weights)
	end)
	method("EditableMesh", "SetVertexBones", function(mesh, v, bones)
		local s = state(mesh)
		local vertex = get(s, VERTEX, v)
		if #bones > 4 then
			refuse("Too many bone ids provided")
		end
		vertex.bones = namedBy(s, BONE, bones)
		-- Weights stay in their places.
		for i = 1, math.max(#bones, #vertex.weights) do
			vertex.weights[i] = if i <= #bones then vertex.weights[i] or 0 else nil
		end
	end)
	method("EditableMesh", "SetVertexBoneWeights", function(mesh, v, weights)
		local vertex = get(state(mesh), VERTEX, v)
		if #weights > 4 then
			refuse("More skinning elements than allowed")
		elseif #weights ~= #vertex.bones then
			refuse("Number of bone weights provided does not match number of bone ids")
		end
		local out = {}
		for i, w in weights do
			if type(w) ~= "number" then
				refuse("Variant cast failed")
			elseif w < 0 then
				refuse(string.format("Invalid bone weight: %f", w))
			end
			out[i] = byte(w)
		end
		vertex.weights = out
	end)

	-- FACS poses hold a CFrame per virtual bone, its turn kept as three angles.
	local function posed(cf)
		if typeof(cf) ~= "CFrame" then
			refuse("Variant cast failed")
		end
		local x, y, z = cf:ToEulerAngles(Enum.RotationOrder.ZYX)
		x, y, z = x + 0, y + 0, z + 0
		local cx, sx, cy, sy, cz, sz = math.cos(x), math.sin(x), math.cos(y), math.sin(y), math.cos(z), math.sin(z)
		return CFrame.new(
			cf.X, cf.Y, cf.Z,
			cz * cy, cz * sy * sx - sz * cx, cz * sy * cx + sz * sx,
			sz * cy, sz * sy * sx + cz * cx, sz * sy * cx - cz * sx,
			-sy, cy * sx, cy * cx
		)
	end
	local function poseBone(s, bone)
		local b, id = get(s, BONE, bone)
		if not b.virtual then
			refuse(string.format('Only virtual bones can be used in Facs Poses, unable to use bone "%s", id %d', b.name, id))
		end
		return id
	end
	local function poseBones(s, bones, cframes, counted)
		if #bones ~= #cframes then
			refuse("boneIds and cframes size mismatch" .. (if counted then ` ({#bones} and {#cframes})` else ""))
		end
		local pose = {}
		for i, b in bones do
			local id = poseBone(s, b)
			pose[id] = posed(cframes[i])
		end
		return if next(pose) then pose else nil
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
		s.facs[unit] = poseBones(s, bones, cframes, true)
	end)
	method("EditableMesh", "SetFacsBonePose", function(mesh, unit, bone, cf)
		local s = state(mesh)
		local id = poseBone(s, bone)
		s.facs[unit] = s.facs[unit] or {}
		s.facs[unit][id] = posed(cf)
	end)
	method("EditableMesh", "GetFacsPose", function(mesh, unit)
		return unpackPose(state(mesh).facs[unit])
	end)
	method("EditableMesh", "GetFacsPoses", function(mesh)
		local out = {}
		for unit in state(mesh).facs do
			table.insert(out, unit)
		end
		table.sort(out, function(a, b)
			return a.Value < b.Value
		end)
		return out
	end)
	-- A corrective combines 2 or 3 distinct units, not left and right ones together.
	local function corrective(actions)
		if #actions ~= 2 and #actions ~= 3 then
			refuse("Correctives must have 2 or 3 FACS controls")
		end
		local units, left, right = {}, false, false
		for _, unit in actions do
			if typeof(unit) ~= "EnumItem" or unit.EnumType ~= Enum.FacsActionUnit then
				refuse("Variant cast failed")
			end
			left = left or string.sub(unit.Name, 1, 4) == "Left"
			right = right or string.sub(unit.Name, 1, 5) == "Right"
			if table.find(units, unit) or (left and right) then
				refuse("Unable to use actions together in a corrective")
			end
			table.insert(units, unit)
		end
		table.sort(units, function(a, b)
			return a.Value < b.Value
		end)
		local key = {}
		for _, unit in units do
			table.insert(key, unit.Value)
		end
		return table.concat(key, ","), units
	end
	method("EditableMesh", "SetFacsCorrectivePose", function(mesh, actions, bones, cframes)
		local s = state(mesh)
		local key, units = corrective(actions)
		local pose = poseBones(s, bones, cframes)
		s.correctives[key] = if pose then { actions = units, bones = pose } else nil
	end)
	method("EditableMesh", "GetFacsCorrectivePose", function(mesh, actions)
		local pose = state(mesh).correctives[corrective(actions)]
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
		c.triangles, c.clock, c.virtual = s.triangles, s.clock, s.virtual
		c.places, c.quads, c.faceIn = table.clone(s.places), table.clone(s.quads), table.clone(s.faceIn)
		for kind = VERTEX, BONE do
			c.order[kind], c.at[kind], c.free[kind] = table.clone(s.order[kind]), table.clone(s.at[kind]), table.clone(s.free[kind])
			for id, item in s[kind] do
				item = table.clone(item)
				for key, value in item do
					if type(value) == "table" then
						item[key] = table.clone(value)
					end
				end
				c[kind][id] = item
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
			local fid = addFace(s, vs)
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
		for _, fid in listed(s, FACE) do
			local f = s[FACE][fid]
			for _, tri in triangles(s, f) do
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
		for _, id in s.order[VERTEX] do
			table.insert(points, s[VERTEX][id].p)
			index[id] = #points
		end
		for _, fid in listed(s, FACE) do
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
