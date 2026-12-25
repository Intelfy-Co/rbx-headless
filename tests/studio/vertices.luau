-- What EditableMeshes answer: IDs, lists, corners, faces, bones and random edits. One
-- mesh serves every case.
local AS = game:GetService("AssetService")
local V3, V2, A = Vector3.new, Vector2.new, Enum.MeshAttribute
local function S(v)
	-- An ID: its kind, how often its place was used before, and its place.
	if type(v) == "number" and v >= 2 ^ 32 and v < 2 ^ 53 and v % 1 == 0 then
		local high = v // 2 ^ 32
		local kind = string.sub("vncufb", high % 8, high % 8)
		return (if kind == "" then "?" .. high % 8 .. "_" else kind) .. v % 2 ^ 32 .. (if high >= 8 then "'" .. high // 8 else "")
	end
	if type(v) == "number" then return string.format("%.4g", v) end
	if typeof(v) == "Vector3" then return string.format("<%.4g,%.4g,%.4g>", v.X, v.Y, v.Z) end
	if typeof(v) == "Vector2" then return string.format("<%.4g,%.4g>", v.X, v.Y) end
	if type(v) == "table" then
		local o = {}
		if #v > 0 or next(v) == nil then for _, x in v do table.insert(o, S(x)) end
		else for k, x in v do table.insert(o, S(k) .. "=" .. S(x)) end table.sort(o) end
		return "{" .. table.concat(o, " ") .. "}"
	end
	return tostring(v)
end
local function all(...) local o = {} for i = 1, select("#", ...) do o[i] = S((select(i, ...))) end return table.concat(o, " ") end
-- One mesh serves every case, cleared before each: Studio only gives out a few.
local m = AS:CreateEditableMesh()
local function case(name, f)
	T(name, function()
		m:Clear()
		return all(f(m))
	end)
end
local function state()
	local o = { "v" .. S(m:GetVertices()), "f" .. S(m:GetFaces()), "n" .. S(m:GetNormals()), "u" .. S(m:GetUVs()), "c" .. S(m:GetColors()) }
	for _, f in m:GetFaces() do table.insert(o, S(f) .. ":" .. S(m:GetFaceVertices(f)) .. S(m:GetFaceNormals(f)) .. S(m:GetFaceUVs(f)) .. S(m:GetFaceColors(f))) end
	return table.concat(o, " ")
end
local function quad()
	local a, b, c, d = m:AddVertex(V3(0, 0, 0)), m:AddVertex(V3(1, 0, 0)), m:AddVertex(V3(1, 1, 0)), m:AddVertex(V3(0, 1, 0))
	return a, b, c, d, m:AddTriangle(a, b, c), m:AddTriangle(a, c, d)
end
local function box()
	local v = {}
	for x = 0, 1 do for y = 0, 1 do for z = 0, 1 do table.insert(v, m:AddVertex(V3(x * 2, y * 3, z * 4))) end end end
	local f = {}
	for _, q in { { 1, 2, 4 }, { 1, 4, 3 }, { 5, 7, 8 }, { 5, 8, 6 }, { 1, 5, 6 }, { 1, 6, 2 }, { 3, 4, 8 }, { 3, 8, 7 }, { 1, 3, 7 }, { 1, 7, 5 }, { 2, 6, 8 }, { 2, 8, 4 } } do table.insert(f, m:AddTriangle(v[q[1]], v[q[2]], v[q[3]])) end
	return v, f
end
case("empty", function() return state(), m:GetSize(), m:GetCenter() end)
case("fixed", function() return m.FixedSize, m.ClassName, tostring(m), typeof(m) end)
case("quad", function() return all(quad()), state() end)
case("quad normals", function() local a, b, c, d, f, g = quad() local n = m:GetFaceNormals(f) return S(m:GetNormal(n[1])), S(m:GetNormal(n[2])), S(m:GetVertexNormals(a)), S(m:GetVertexFaceNormal(a, f)), m:IdDebugString(a), m:IdDebugString(f), m:IdDebugString(n[1]) end)
case("box normals", function() local v, f = box() local o = {} for _, n in m:GetNormals() do table.insert(o, S(m:GetNormal(n))) end return S(o), m:GetSize(), m:GetCenter() end)
case("size after a move", function() local v = box() m:SetPosition(v[1], V3(-9, 0, 0)) return m:GetSize(), m:GetCenter() end)
case("size of loose", function() m:AddVertex(V3(5, 5, 5)) return m:GetSize(), m:GetCenter() end)
case("normals follow", function() local a, b, c, d, f = quad() local n = m:GetFaceNormals(f)[1] m:SetPosition(b, V3(0, 0, 1)) return m:GetNormal(n) end)
case("own normal stays", function() local a, b, c, d, f = quad() local n = m:GetFaceNormals(f)[1] m:SetNormal(n, V3(0, 2, 0)) m:SetPosition(b, V3(0, 0, 1)) local x = m:GetNormal(n) m:ResetNormal(n) return x, m:GetNormal(n) end)
case("add normal", function() local n, k = m:AddNormal(V3(0, 5, 0)), m:AddNormal() return n, k, m:GetNormal(n), m:GetNormal(k) end)
case("remove vertex by face", function() local a, b, c, d, f, g = quad() m:RemoveFace(f) return state(), m:RemoveUnused(), state() end)
case("remove unused", function() m:AddVertex(V3(1, 1, 1)) m:AddUV(V2(1, 1)) m:AddColor(Color3.new(1, 0, 0), 1) m:AddNormal(V3(0, 1, 0)) quad() return m:RemoveUnused(), state() end)
case("ids after removal", function() local a, b, c, d, f, g = quad() m:RemoveFace(f) m:RemoveUnused() local v = m:AddVertex(V3(9, 9, 9)) return v, m:AddTriangle(a, c, v), state() end)
case("ids after clear", function() quad() m:Clear() return all(quad()) end)
case("uv", function() local u, w = m:AddUV(V2(0.25, 0.5)), m:AddUV(V2(2, -1)) m:SetUV(w, V2(3, 3)) return u, w, m:GetUV(u), m:GetUV(w) end)
case("color", function() local c = m:AddColor(Color3.new(0.2, 0.4, 2), 0.3) local a, b = m:GetColor(c), m:GetColorAlpha(c) m:SetColor(c, Color3.new(1, 1, 0)) m:SetColorAlpha(c, 7) return c, a, b, m:GetColor(c), m:GetColorAlpha(c) end)
case("default uv and color", function() local a, b, c, d, f = quad() local u, k = m:GetFaceUVs(f)[1], m:GetFaceColors(f)[1] return u, k, u and m:GetUV(u), k and m:GetColor(k), k and m:GetColorAlpha(k) end)
case("face sets", function() local a, b, c, d, f = quad() local u, v, w = m:AddUV(V2(0, 0)), m:AddUV(V2(1, 0)), m:AddUV(V2(1, 1)) m:SetFaceUVs(f, { u, v, w }) m:SetVertexFaceUV(a, f, w) return state(), m:GetVertexFaceUV(a, f), m:GetVertexUVs(a), m:GetFacesWithUV(w), m:GetVerticesWithUV(w), m:GetFacesWithAttribute(w), m:GetVerticesWithAttribute(w) end)
case("face colors", function() local a, b, c, d, f = quad() local u = m:AddColor(Color3.new(1, 0, 0), 1) m:SetFaceColors(f, { u, u, u }) m:SetVertexFaceColor(a, f, u) return state(), m:GetVertexColors(a), m:GetFacesWithColor(u), m:GetVerticesWithColor(u) end)
case("face normals", function() local a, b, c, d, f = quad() local u = m:AddNormal(V3(1, 0, 0)) m:SetFaceNormals(f, { u, u, u }) return state(), m:GetVertexNormals(a), m:GetFacesWithNormal(u), m:GetVerticesWithNormal(u) end)
case("face vertices", function() local a, b, c, d, f = quad() m:SetFaceVertices(f, { d, b, c }) return state(), m:GetVertexFaces(a), m:GetVertexFaces(d) end)
case("adjacent", function() local v, f = box() return m:GetAdjacentFaces(f[1]), m:GetAdjacentVertices(v[1]), m:GetVertexFaces(v[1]), m:GetAdjacentVertices(v[8]), m:GetAdjacentFaces(f[7]) end)
case("closest", function() local v, f = box() return m:FindClosestVertex(V3(1.9, 2.9, 0.1)), m:FindClosestVertex(V3(1, 1.5, 2)), all(m:FindClosestPointOnSurface(V3(1, 5, 1))), all(m:FindClosestPointOnSurface(V3(1, 1.5, 2))), all(m:FindClosestPointOnSurface(V3(-3, -3, -3))) end)
case("sphere", function() local v, f = box() return m:FindVerticesWithinSphere(V3(0, 0, 0), 3.5), m:FindVerticesWithinSphere(V3(1, 1, 1), 0.1), m:FindVerticesWithinSphere(V3(0, 0, 0), 3) end)
case("ray", function() local v, f = box() return all(m:RaycastLocal(V3(1, 5, 1), V3(0, -10, 0))), all(m:RaycastLocal(V3(1, 5, 1), V3(0, -1, 0))), all(m:RaycastLocal(V3(1, 1, 1), V3(0, 10, 0))), all(m:RaycastLocal(V3(1, 5, 1), V3(5, 0, 0))) end)
case("closest of none", function() return m:FindClosestVertex(V3()), all(m:FindClosestPointOnSurface(V3())), all(m:RaycastLocal(V3(), V3(0, 1, 0))) end)
case("merge", function() local a, b = m:AddVertex(V3(0, 0, 0)), m:AddVertex(V3(0, 0, 0)) local c, d, e = m:AddVertex(V3(1, 0, 0)), m:AddVertex(V3(1, 1, 0)), m:AddVertex(V3(0, 1.05, 0)) local f, g = m:AddTriangle(a, c, d), m:AddTriangle(b, d, e) return m:MergeVertices(0), state(), m:MergeVertices(1.01), state() end)
case("polygon", function() local a, b, c, d = m:AddVertex(V3(0, 0, 0)), m:AddVertex(V3(1, 0, 0)), m:AddVertex(V3(1, 1, 0)), m:AddVertex(V3(0, 1, 0)) local f = (m :: any):AddFace(a, b, c, d) local s = state() m:Triangulate() return f, s, state() end)
case("pentagon", function() local v = {} for i = 0, 4 do v[i + 1] = m:AddVertex(V3(math.cos(i), math.sin(i), 0)) end local f = (m :: any):AddFace(table.unpack(v)) m:Triangulate() return f, state() end)
for _, item in A:GetEnumItems() do
	case("batch add " .. item.Name, function()
		local out = {}
		for _, data in { { V3(1, 2, 3), V3(4, 5, 6) }, { V2(1, 2), V2(3, 4) }, { Color3.new(1, 0, 0), Color3.new(0, 1, 0) }, {}, { 1, 2 } } do
			local ok, ids = pcall(m.BatchAdd, m, item, data)
			table.insert(out, if ok then S(ids) .. all(m:BatchGetValues(ids)) else tostring(ids))
		end
		return table.concat(out, " | ")
	end)
end
T("attributes", function() local o = {} for _, i in A:GetEnumItems() do table.insert(o, i.Name .. i.Value) end return table.concat(o, " ") end)
for _, item in A:GetEnumItems() do
	case("batch " .. item.Name, function()
		local a, b, c, d, f, g = quad()
		local o = {}
		for _, q in {
			function() return m:BatchGetFaceAttributes(item, { f, g }) end, function() return m:BatchGetVertexAttributes(item, { a, b }) end, function() return m:BatchGetVertexFaceAttributes(item, { a, c }, { f, g }) end,
		} do
			local r = table.pack(pcall(q))
			table.insert(o, if r[1] then S(r[2]) else tostring(r[2]))
		end
		return table.concat(o, " | ")
	end)
end
case("batch remove", function() local a, b, c, d, f, g = quad() m:BatchRemove({ f }) return state() end)
case("batch set", function() local a, b = quad() m:BatchSetValues({ a, b }, { V3(7, 7, 7), V3(8, 8, 8) }) return m:GetPosition(a), m:GetPosition(b) end)
case("bones", function()
	local a = m:AddBone({ Name = "Root", CFrame = CFrame.new(1, 2, 3), Virtual = false })
	local b = m:AddBone({ Name = "Tip", ParentId = a, CFrame = CFrame.new(0, 1, 0), Virtual = true })
	local v = quad()
	m:SetVertexBones(v, { a, b }) m:SetVertexBoneWeights(v, { 0.5, 1.5 })
	return a, b, m:GetBones(), m:GetBoneName(b), m:GetBoneParent(b), m:GetBoneParent(a), m:GetBoneByName("Tip"), m:GetBoneCFrame(b), m:GetBoneIsVirtual(b), m:GetVertexBones(v), m:GetVertexBoneWeights(v)
end)
case("bones same name", function() local o = { Name = "A", CFrame = CFrame.identity, Virtual = false } return m:AddBone(o), m:AddBone(o) end)
case("bone by no name", function() return m:GetBoneByName("Nope") end)
case("bones more", function() local a, b = m:AddBone({ Name = "A", CFrame = CFrame.identity, Virtual = false }), m:AddBone({ Name = "C", CFrame = CFrame.identity, Virtual = false }) m:SetBoneName(b, "B") m:SetBoneParent(b, a) m:SetBoneIsVirtual(a, true) m:SetBoneCFrame(a, CFrame.new(5, 5, 5)) local r = all(m:GetBoneName(a), m:GetBoneName(b), m:GetBoneParent(b), m:GetBoneCFrame(b), m:GetBoneIsVirtual(a)) m:RemoveBone(a) return r, m:GetBones(), m:GetBoneParent(b) end)
for i, o in { {}, { Name = "A" }, { Name = "A", CFrame = CFrame.identity }, { CFrame = CFrame.identity, Virtual = false }, { Name = 5, CFrame = CFrame.identity, Virtual = false }, { Name = "A", CFrame = 5, Virtual = false }, { Name = "A", CFrame = CFrame.identity, Virtual = 5 }, { Name = "", CFrame = CFrame.identity, Virtual = false }, { Name = "A", CFrame = CFrame.identity, Virtual = false, ParentId = 7 } } do
	case("bone options " .. i, function() return m:AddBone(o :: any), m:GetBones() end)
end
case("bone tree", function()
	local function bone(n, p, c) return m:AddBone({ Name = n, ParentId = p, CFrame = c or CFrame.new(0, 1, 0), Virtual = false }) end
	local a = bone("A") local b = bone("B", a) local c = bone("C", b) local d = bone("D", a)
	local o = { all(m:GetBones(), m:GetBoneParent(c), m:GetBoneCFrame(c)) }
	m:SetBoneParent(c, d) table.insert(o, all(m:GetBoneParent(c), m:GetBoneCFrame(c)))
	table.insert(o, tostring((select(2, pcall(m.SetBoneParent, m, a, c)))))
	table.insert(o, tostring((select(2, pcall(m.SetBoneName, m, a, "B")))))
	m:RemoveBone(a) table.insert(o, all(m:GetBones(), m:GetBoneParent(b), m:GetBoneParent(d), m:GetBoneCFrame(b)))
	table.insert(o, S(bone("E")))
	return table.concat(o, " | ")
end)
case("bone weights", function()
	local o = {}
	local function bone(n) return m:AddBone({ Name = n, CFrame = CFrame.identity, Virtual = false }) end
	local b = {} for i = 1, 6 do b[i] = bone("B" .. i) end
	local v, w = quad()
	for _, q in { { { b[1], b[2] }, { 0.5, 1.5 } }, { { b[1] }, { 1 } }, { { b[1], b[2], b[3], b[4], b[5] }, { 1, 1, 1, 1, 1 } }, { { b[1], b[2] }, { 1 } }, { {}, {} }, { { b[2], b[1] }, { 0, 0 } }, { { b[1], b[1] }, { 0.3, 0.3 } }, { { b[1], b[2] }, { -1, 2 } }, { { 5 }, { 1 } } } do
		local x, e = pcall(m.SetVertexBones, m, v, q[1]) local y, g = pcall(m.SetVertexBoneWeights, m, v, q[2])
		table.insert(o, (if x then "" else e .. " ") .. (if y then "" else g .. " ") .. all(m:GetVertexBones(v), m:GetVertexBoneWeights(v)))
	end
	table.insert(o, all(m:GetVertexBones(w), m:GetVertexBoneWeights(w)))
	m:RemoveBone(b[1]) table.insert(o, all(m:GetVertexBones(v), m:GetVertexBoneWeights(v)))
	return table.concat(o, " | ")
end)
case("batch add colors", function()
	local o = {}
	for _, q in { { { Color3.new(1, 0, 0), Color3.new(0, 1, 0) }, { 0.5, 1 } }, { { Color3.new(1, 0, 0) }, { 0.5, 1 } }, { { Color3.new(1, 0, 0), Color3.new(0, 1, 0) }, { 0.5 } }, { {}, {} }, { { 5 }, { 1 } } } do
		local ok, ids = pcall((m :: any).BatchAdd, m, A.Color, q[1], q[2])
		table.insert(o, if ok then S(ids) .. all(m:BatchGetValues(ids)) else tostring(ids))
	end
	return table.concat(o, " | ")
end)
case("batch add faces", function()
	local a, b, c, d = quad()
	local o = {}
	for _, q in { { { a, b, c }, { a, c, d } }, { { a, b, c, d } }, { { a, b } }, { { a, b, 7 } }, { a, b, c }, {} } do
		local ok, ids = pcall((m :: any).BatchAdd, m, A.Face, q)
		table.insert(o, if ok then S(ids) else tostring(ids))
		local fine, values = pcall((m :: any).BatchGetValues, m, if ok then ids else {})
		table.insert(o, if fine then S(values) else tostring(values))
	end
	return table.concat(o, " | ")
end)
case("mixed batch", function()
	local a, b, c, d, f = quad()
	local n = m:GetNormals()[1]
	local o = {}
	for _, q in { function() return m:BatchGetValues({ a, n }) end, function() return m:BatchGetValues({ f }) end, function() return m:BatchGetValues({}) end, function() return m:BatchGetValues({ 5 }) end, function() return m:BatchSetValues({ a }, { V3(), V3() }) end, function() return m:BatchSetValues({ a, b }, { V3(1, 1, 1) }) end, function() return m:BatchSetValues({ a }, { V2() }) end, function() return m:BatchSetValues({ f }, { V3() }) end, function() return m:BatchRemove({ a }) end, function() return m:BatchRemove({ n }) end, function() return m:BatchRemove({}) end, function() return m:BatchRemove({ f, f }) end, function() return m:BatchGetFaceAttributes(A.Normal, { a }) end, function() return m:BatchGetVertexAttributes(A.Normal, { f }) end, function() return m:BatchGetVertexFaceAttributes(A.Normal, { d }, { f }) end, function() return m:BatchGetVertexFaceAttributes(A.Normal, { a, b }, { f }) end } do
		local r = table.pack(pcall(q))
		table.insert(o, if r[1] then all(table.unpack(r, 2, r.n)) else tostring(r[2]))
	end
	return table.concat(o, " | ")
end)
for name, f in {
	["bad vertex"] = function() return m:GetPosition(5) end, ["face as vertex"] = function() local a, b, c, d, f = quad() return m:GetPosition(f) end, ["vertex as face"] = function() local a = quad() return m:GetFaceVertices(a) end,
	["triangle of two"] = function() local a, b = quad() return m:AddTriangle(a, a, b) end, ["triangle of none"] = function() return m:AddTriangle(1, 2, 3) end, ["remove none"] = function() return m:RemoveFace(7) end,
	["remove twice"] = function() local a, b, c, d, f = quad() m:RemoveFace(f) return m:RemoveFace(f) end, ["set uv none"] = function() return m:SetUV(3, V2()) end, ["get normal none"] = function() return m:GetNormal(3) end, ["get uv none"] = function() return m:GetUV(3) end, ["get color none"] = function() return m:GetColor(3) end,
	["add face two"] = function() local a, b = quad() return (m :: any):AddFace(a, b) end, ["same triangle twice"] = function() local a, b, c = quad() return m:AddTriangle(a, b, c), state() end, ["flipped twin"] = function() local a, b, c = quad() return m:AddTriangle(c, b, a), state() end,
	["face vertices two"] = function() local a, b, c, d, f = quad() return m:SetFaceVertices(f, { a, b }) end, ["face uvs wrong"] = function() local a, b, c, d, f = quad() return m:SetFaceUVs(f, { a, b, c }) end, ["vertex not in face"] = function() local a, b, c, d, f = quad() return m:GetVertexFaceNormal(d, f) end,
	["nan"] = function() return m:GetPosition(m:AddVertex(V3(0 / 0, 1, 2))) end, ["huge"] = function() return m:GetPosition(m:AddVertex(V3(1e30, 1, 2))) end, ["far"] = function() return m:GetPosition(m:AddVertex(V3(5000, 1, 2))) end, ["ray none"] = function() quad() return m:RaycastLocal(V3(0.6, 0.3, 1), V3(0, 0, 0)) end,
	["ray from behind"] = function() quad() return m:RaycastLocal(V3(0.6, 0.3, -1), V3(0, 0, 5)) end, ["ray in front"] = function() quad() return m:RaycastLocal(V3(0.6, 0.3, 1), V3(0, 0, -5)) end, ["unknown id"] = function() return m:IdDebugString(99) end,
} do case("odd " .. name, f) end
-- Random edits, with everything the mesh then says.
for seed = 1, 40 do
	case("random " .. seed, function()
		local rng = Random.new(seed)
		local vs = {}
		for i = 1, rng:NextInteger(5, 9) do vs[i] = m:AddVertex(V3(rng:NextInteger(-3, 3), rng:NextInteger(-3, 3), rng:NextInteger(-3, 3))) end
		local log = {}
		local function pick(t) return t[rng:NextInteger(1, #t)] end
		for _ = 1, 14 do
			local k = rng:NextInteger(1, 8)
			local ok, r = pcall(function()
				if k <= 4 then return m:AddTriangle(pick(vs), pick(vs), pick(vs))
				elseif k == 5 then return m:RemoveFace(pick(m:GetFaces()))
				elseif k == 6 then local f = pick(m:GetFaces()) local u = m:AddUV(V2(rng:NextNumber(), rng:NextNumber())) m:SetFaceUVs(f, { u, u, u }) return u
				elseif k == 7 then return m:SetPosition(pick(vs), V3(rng:NextInteger(-3, 3), rng:NextInteger(-3, 3), 1))
				else return m:AddColor(Color3.new(rng:NextNumber(), 0, 0), 1) end
			end)
			table.insert(log, if ok then S(r) else "!")
		end
		local p = V3(rng:NextNumber(-4, 4), rng:NextNumber(-4, 4), rng:NextNumber(-4, 4))
		local normals = {}
		for _, n in m:GetNormals() do table.insert(normals, S(m:GetNormal(n))) end
		return table.concat(log, " "), state(), S(normals), m:GetSize(), m:GetCenter(), m:FindClosestVertex(p), all(m:FindClosestPointOnSurface(p)), all(m:RaycastLocal(p, -2 * p)), m:RemoveUnused()
	end)
end
