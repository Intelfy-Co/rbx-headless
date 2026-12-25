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

local U = Enum.FacsActionUnit
local function bone(n, p, virtual, c) return m:AddBone({ Name = n, ParentId = p, CFrame = c or CFrame.new(0, 1, 0), Virtual = virtual == true }) end
-- Every method with a good set of arguments, then each argument made wrong in turn.
local kinds
local function fixture()
	m:Clear()
	local a, b, c, d, f, g = quad()
	local n, u, k = m:GetFaceNormals(f), m:GetFaceUVs(f), m:GetFaceColors(f)
	local r = bone("Root", nil, true)
	m:SetVertexBones(a, { r })
	kinds = { v = a, w = b, f = f, n = n[1], u = u[1], c = k[1], b = r, vs = { a, b, c }, ns = { n[1], n[2], n[3] }, us = { u[1], u[2], u[3] }, cs = { k[1], k[2], k[3] }, bs = { r }, fs = { f } }
	return kinds
end
local METHODS = {
	AddVertex = { V3(1, 2, 3) }, AddNormal = { V3(1, 0, 0) }, AddUV = { V2(1, 0) }, AddColor = { Color3.new(1, 0, 0), 0.5 }, AddTriangle = { "v", "w", "v" }, AddFace = { "v", "w", "v" },
	GetPosition = { "v" }, SetPosition = { "v", V3(1, 1, 1) }, GetNormal = { "n" }, SetNormal = { "n", V3(1, 0, 0) }, ResetNormal = { "n" }, GetUV = { "u" }, SetUV = { "u", V2(1, 1) }, GetColor = { "c" }, SetColor = { "c", Color3.new(0.3, 0.7, 0.111) }, GetColorAlpha = { "c" }, SetColorAlpha = { "c", 0.3 },
	GetFaceVertices = { "f" }, GetFaceNormals = { "f" }, GetFaceUVs = { "f" }, GetFaceColors = { "f" }, SetFaceVertices = { "f", "vs" }, SetFaceNormals = { "f", "ns" }, SetFaceUVs = { "f", "us" }, SetFaceColors = { "f", "cs" },
	GetVertexFaces = { "v" }, GetVertexNormals = { "v" }, GetVertexUVs = { "v" }, GetVertexColors = { "v" }, GetVertexFaceNormal = { "v", "f" }, GetVertexFaceUV = { "v", "f" }, GetVertexFaceColor = { "v", "f" }, SetVertexFaceNormal = { "v", "f", "n" }, SetVertexFaceUV = { "v", "f", "u" }, SetVertexFaceColor = { "v", "f", "c" },
	GetFacesWithNormal = { "n" }, GetFacesWithUV = { "u" }, GetFacesWithColor = { "c" }, GetVerticesWithNormal = { "n" }, GetVerticesWithUV = { "u" }, GetVerticesWithColor = { "c" }, GetFacesWithAttribute = { "u" }, GetVerticesWithAttribute = { "u" },
	GetAdjacentFaces = { "f" }, GetAdjacentVertices = { "v" }, RemoveFace = { "f" }, MergeVertices = { 0.1 }, FindClosestVertex = { V3() }, FindVerticesWithinSphere = { V3(), 1 }, FindClosestPointOnSurface = { V3() }, RaycastLocal = { V3(0.5, 0.2, 1), V3(0, 0, -2) }, IdDebugString = { "v" },
	RemoveBone = { "b" }, GetBoneByName = { "Root" }, GetBoneName = { "b" }, SetBoneName = { "b", "Other" }, GetBoneParent = { "b" }, SetBoneParent = { "b", 0 }, GetBoneCFrame = { "b" }, SetBoneCFrame = { "b", CFrame.new(1, 1, 1) }, GetBoneIsVirtual = { "b" }, SetBoneIsVirtual = { "b", true }, GetVertexBones = { "v" }, GetVertexBoneWeights = { "v" }, SetVertexBones = { "v", "bs" }, SetVertexBoneWeights = { "v", { 0.7 } },
	SetFacsPose = { U.JawDrop, "bs", { CFrame.new(1, 0, 0) } }, SetFacsBonePose = { U.JawDrop, "b", CFrame.new(1, 0, 0) }, GetFacsPose = { U.JawDrop }, SetFacsCorrectivePose = { { U.JawDrop, U.LipPresser }, "bs", { CFrame.new(1, 0, 0) } }, GetFacsCorrectivePose = { { U.JawDrop, U.LipPresser } },
	BatchGetFaceAttributes = { A.UV, "fs" }, BatchSetFaceAttributes = { "fs", { "us" } }, BatchGetVertexAttributes = { A.UV, "vs" }, BatchGetVertexFaceAttributes = { A.UV, { "v" }, "fs" }, BatchSetVertexFaceAttributes = { { "v" }, "fs", { "u" } }, BatchRemove = { "fs" }, BatchGetValues = { "vs" }, BatchSetValues = { { "u" }, { V2(3, 3) } }, BatchAdd = { A.UV, { V2(1, 1) } },
}
local names = {}
for name in METHODS do table.insert(names, name) end
table.sort(names)
local function fill(x)
	if type(x) == "string" and kinds[x] then return kinds[x] end
	if type(x) == "table" then local o = {} for i, y in x do o[i] = fill(y) end return o end
	return x
end
local function try(name, args, n)
	local r = table.pack(pcall(function() return (m :: any)[name](m, table.unpack(args, 1, n)) end))
	return if r[1] then "=" .. all(table.unpack(r, 2, r.n)) else (string.gsub(tostring(r[2]), "^Players%.[^:]*:%d+: ", "LINE: "))
end
for _, name in names do
	T("call " .. name, function()
		local want, o = METHODS[name], {}
		local function run(tag, i, bad, n)
			fixture()
			local args = fill(want)
			if tag == "stale" then
				-- An ID of the right kind whose element is gone.
				local id = args[i]
				local list = type(id) == "table"
				local which = if type(want[i]) == "string" then string.sub(want[i], 1, 1) else ""
				if which == "w" then which = "v" end
				local gone
				if which == "f" then m:RemoveFace(kinds.f) gone = kinds.f
				elseif which == "b" then gone = bone("Gone", nil, true) m:RemoveBone(gone)
				elseif which == "v" or which == "n" or which == "u" or which == "c" then
					gone = if which == "v" then m:AddVertex(V3()) elseif which == "n" then m:AddNormal(V3()) elseif which == "u" then m:AddUV(V2()) else m:AddColor(Color3.new(), 1)
					m:RemoveUnused()
				else return end
				if list then id = table.clone(id) id[1] = gone else id = gone end
				args[i] = id
			elseif i then args[i] = bad end
			table.insert(o, tag .. (i or "") .. " " .. try(name, args, n or #want))
		end
		run("good")
		run("none", nil, nil, 0)
		for i in want do
			local v = want[i]
			run("nil", i, nil)
			run("text", i, "x")
			run("five", i, 5)
			run("half", i, 1.5)
			run("table", i, {})
			run("bool", i, true)
			run("vector", i, V3(1, 1, 1))
			run("vector2", i, V2(1, 1))
			run("mixed", i, { 5 })
			run("stale", i)
			fixture() run("face", i, kinds.f) fixture() run("uv", i, kinds.u) fixture() run("uvs", i, { kinds.u })
			run("huge", i, 0 / 0)
		end
		return table.concat(o, " | ")
	end)
end
-- Merging: which one a vertex joins, for rows and clouds of them.
for seed = 1, 30 do
	case("merge " .. seed, function()
		local rng = Random.new(seed)
		local n = rng:NextInteger(3, 12)
		local at = {}
		for i = 1, n do
			local p = if seed <= 10 then V3(rng:NextInteger(0, 6), 0, 0) elseif seed <= 20 then V3(rng:NextInteger(0, 3), rng:NextInteger(0, 3), 0) else rng:NextUnitVector() * 2
			table.insert(at, S(p)) m:AddVertex(p)
		end
		local vs = m:GetVertices()
		for i = 3, n, 2 do m:AddTriangle(vs[i - 2], vs[i - 1], vs[i]) end
		local by = if seed <= 20 then 1.01 else 1.4
		return table.concat(at, " "), m:MergeVertices(by), state(), m:MergeVertices(by), m:RemoveUnused()
	end)
end
case("merge at", function() m:AddVertex(V3()) m:AddVertex(V3(1, 0, 0)) return m:MergeVertices(1), m:MergeVertices(1.0001) end)
case("merge same", function() m:AddVertex(V3()) m:AddVertex(V3()) return m:MergeVertices(0), m:MergeVertices(1e-6), m:MergeVertices(-1) end)
for seed = 1, 12 do
	case("triangulate " .. seed, function()
		local rng = Random.new(seed)
		local v = {}
		for i = 1, 6 do v[i] = m:AddVertex(V3(math.cos(i) * rng:NextNumber(0.5, 3), math.sin(i) * rng:NextNumber(0.5, 3), if seed > 6 then rng:NextNumber(-1, 1) else 0)) end
		local q = m :: any
		q:AddFace(v[1], v[2], v[3], v[4]) q:AddTriangle(v[4], v[5], v[6]) q:AddFace(v[1], v[4], v[5], v[6])
		if seed % 2 == 0 then q:AddFace(v[3], v[2], v[6], v[5]) end
		m:SetVertexFaceUV(v[4], m:GetFaces()[1], m:AddUV(V2(1, 1)))
		local s = {} for i = 1, 6 do s[i] = S(m:GetPosition(v[i])) end
		local before = S(m:GetNormal(m:GetFaceNormals(m:GetFaces()[1])[1]))
		m:Triangulate()
		return table.concat(s, " "), before, state()
	end)
end
case("quad normal", function()
	local v = { m:AddVertex(V3(0, 0, 0)), m:AddVertex(V3(2, 0, 1)), m:AddVertex(V3(3, 2, 0)), m:AddVertex(V3(0, 1, 2)) }
	local f = (m :: any):AddFace(table.unpack(v)) local o = {}
	for _, n in m:GetFaceNormals(f) do table.insert(o, S(m:GetNormal(n))) end
	return S(o), all(m:RaycastLocal(V3(1, 0.5, 5), V3(0, 0, -10))), all(m:RaycastLocal(V3(1, 1.2, 5), V3(0, 0, -10)))
end)
case("neighbours", function()
	-- An open fan, a quad and a face with two shared edges.
	local v = {} for i = 1, 8 do v[i] = m:AddVertex(V3(i, i % 3, i % 2)) end
	local q = m :: any
	local f = { q:AddTriangle(v[1], v[2], v[3]), q:AddTriangle(v[1], v[3], v[4]), q:AddTriangle(v[1], v[4], v[5]), q:AddFace(v[1], v[5], v[6], v[7]), q:AddTriangle(v[1], v[3], v[2]), q:AddTriangle(v[8], v[8], v[1]) }
	local o = {}
	for i = 1, 8 do table.insert(o, S(m:GetAdjacentVertices(v[i])) .. S(m:GetVertexFaces(v[i])) .. S(m:GetVertexUVs(v[i]))) end
	for _, x in f do table.insert(o, S(m:GetAdjacentFaces(x))) end
	return table.concat(o, " ")
end)
case("corner lists", function()
	local a, b, c, d, f, g = quad()
	local o = {}
	local function say() table.insert(o, S(m:GetVertexUVs(a)) .. S(m:GetVertexUVs(c)) .. S(m:GetVertexFaces(a)) .. S(m:GetFacesWithUV(m:GetFaceUVs(f)[1])) .. S(m:GetVerticesWithUV(m:GetFaceUVs(f)[1])) .. S(m:GetFacesWithAttribute(m:GetFaceUVs(f)[1])) .. S(m:GetVerticesWithAttribute(f)) .. S(m:GetFacesWithAttribute(a)) .. S(m:GetVerticesWithAttribute(a))) end
	say()
	local u, w = m:AddUV(V2()), m:AddUV(V2())
	m:SetVertexFaceUV(a, g, u) say() m:SetVertexFaceUV(a, f, w) say() m:SetVertexFaceUV(c, f, w) say()
	m:SetFaceUVs(g, { w, w, w }) say() m:SetVertexFaceUV(a, f, w) say()
	local e = m:AddVertex(V3(5, 5, 5)) local h = m:AddTriangle(a, c, e) say()
	m:SetFaceVertices(f, { c, a, b }) say() m:SetFaceVertices(f, { b, a, c }) say()
	m:RemoveFace(g) say() table.insert(o, S(m:GetFaceUVs(m:AddTriangle(a, c, b))));
	(m :: any):SetFaceVertices(h, { a, c, e, b }) table.insert(o, state()); (m :: any):SetFaceVertices(h, { a, c, e }) table.insert(o, state())
	return table.concat(o, " | ")
end)
case("order of bones", function()
	local o = {}
	for _, q in { { false, false, false }, { true, false, true }, { false, true, true }, { true, true, false } } do
		m:Clear()
		for i, x in q do bone("B" .. i, nil, x) end
		table.insert(o, S(m:GetBones()))
	end
	m:Clear() local a = bone("Root") local b = bone("Tip", a, true) table.insert(o, S(m:GetBones()))
	m:Clear() a = bone("Tip") b = bone("Root", a) table.insert(o, S(m:GetBones()))
	m:Clear() for i = 1, 9 do bone(string.char(74 - i)) end table.insert(o, S(m:GetBones()))
	m:SetBoneIsVirtual(m:GetBones()[3], true) table.insert(o, S(m:GetBones()))
	return table.concat(o, " | ")
end)
case("places again", function()
	local o = {}
	quad() local fs = m:GetFaces() m:BatchRemove(fs) table.insert(o, S(m:GetFaces()) .. S(m:RemoveUnused()) .. state())
	table.insert(o, S({ quad() })) local x = m:GetFaces() m:RemoveFace(x[1]) m:RemoveFace(x[2]) table.insert(o, S({ quad() })) table.insert(o, m:IdDebugString(m:GetFaces()[1]) .. " " .. m:IdDebugString(0) .. " " .. m:IdDebugString(-1) .. " " .. m:IdDebugString(2 ^ 32 * 7 + 3))
	return table.concat(o, " | ")
end)
case("batch faces", function()
	local a, b, c, d = quad() local e = m:AddVertex(V3(2, 2, 2))
	local ids = m:BatchAdd(A.Face, { { a, b, e }, { b, c, e }, { c, d, e, a } })
	local o = { S(ids) } for _, f in ids do table.insert(o, S(m:GetFaceVertices(f))) end
	return table.concat(o, " "), state(), pcall(m.BatchAdd, m, A.Face, { { a, b, e }, { a, b } }), S(m:GetFaces())
end)
case("batch failing", function()
	local o = {}
	for _, q in { { A.UV, { V2(1, 1), V3() } }, { A.UV, { V3(), V2(1, 1) } }, { A.Vertex, { V3(), V2() } }, { A.Color, { Color3.new(), 5 }, { 1, 1 } }, { A.Color, { Color3.new(), Color3.new() }, { 1, "x" } } } do
		m:Clear()
		table.insert(o, tostring(select(2, pcall(m.BatchAdd, m, q[1], q[2], q[3] :: any))) .. " " .. state())
	end
	return table.concat(o, " | ")
end)
case("values", function()
	local k = m:AddColor(Color3.new(0.3, 0.123456, 0.9), 0.3) local u = m:AddUV(V2(0.1, 1e9))
	local c = m:GetColor(k)
	local b = {} for i, w in { 0.1, 0.2, 0.25, 0.3, 0.7, 0.9, 1.5, 0.0019, 0.00197 } do m:SetColorAlpha(k, w) b[i] = m:GetColorAlpha(k) * 255 end
	return string.format("%.9g %.9g %.9g", c.R, c.G, c.B), string.format("%.9g", m:GetUV(u).X), S(b)
end)
case("closest vertex", function()
	local o = {} for _, p in { V3(), V3(1, 0, 0), V3(-1, 0, 0), V3(0, 1, 0), V3(0, 0, 1) } do m:AddVertex(p) table.insert(o, S(m:FindClosestVertex(V3()))) end
	table.insert(o, S(m:FindClosestVertex(V3(0.5, 0.5, 0)))) table.insert(o, S(m:FindClosestVertex(V3(0, 0.5, 0.5)))) table.insert(o, S(m:FindVerticesWithinSphere(V3(), 1))) table.insert(o, S(m:FindVerticesWithinSphere(V3(), 1.01)))
	return table.concat(o, " ")
end)
case("closest vertex of none", function() return m:FindClosestVertex(V3()) end)
case("closest point of none", function() m:AddVertex(V3()) return all(m:FindClosestPointOnSurface(V3())) end)
case("ray of none", function() return all(m:RaycastLocal(V3(), V3(0, 1, 0))) end)
case("poses", function()
	local a, b, c = bone("A", nil, true), bone("B", nil, true), bone("C")
	local o = {}
	local function say(...) table.insert(o, all(...)) end
	local function att(f) local r = table.pack(pcall(f)) say(table.unpack(r, 1, r.n)) end
	att(function() m:SetFacsPose(U.JawDrop, { a, b }, { CFrame.new(1, 0, 0), CFrame.new(2, 0, 0) }) return m:GetFacsPose(U.JawDrop) end)
	att(function() m:SetFacsBonePose(U.JawDrop, a, CFrame.new(5, 0, 0)) return m:GetFacsPose(U.JawDrop) end)
	att(function() m:SetFacsBonePose(U.JawDrop, c, CFrame.new(5, 0, 0)) return m:GetFacsPose(U.JawDrop) end)
	att(function() m:SetFacsPose(U.JawDrop, { a, b }, { CFrame.new() }) return m:GetFacsPose(U.JawDrop) end)
	att(function() m:SetFacsPose(U.JawDrop, { a, a }, { CFrame.new(), CFrame.new(1, 1, 1) }) return m:GetFacsPose(U.JawDrop) end)
	att(function() return m:GetFacsPose(U.LipPresser) end)
	att(function() m:SetFacsCorrectivePose({ U.LipPresser, U.JawDrop }, { b }, { CFrame.new(1, 0, 0) }) return m:GetFacsCorrectivePose({ U.JawDrop, U.LipPresser }) end)
	att(function() return m:GetFacsCorrectivePoses(), m:GetFacsPoses() end)
	att(function() m:SetFacsCorrectivePose({ U.JawDrop }, { b }, { CFrame.new(1, 0, 0) }) end)
	att(function() m:SetFacsCorrectivePose({ U.JawDrop, U.JawDrop }, { b }, { CFrame.new(1, 0, 0) }) end)
	att(function() m:SetFacsCorrectivePose({ U.LeftEyeClosed, U.RightEyeClosed }, { b }, { CFrame.new(1, 0, 0) }) end)
	att(function() m:SetFacsCorrectivePose({ U.JawDrop, U.LipPresser, U.LeftEyeClosed, U.ChinRaiser }, { b }, { CFrame.new(1, 0, 0) }) end)
	att(function() return m:GetFacsCorrectivePose({ U.JawDrop, U.ChinRaiser }) end)
	att(function() m:SetFacsPose(U.JawDrop, {}, {}) return m:GetFacsPoses() end)
	m:RemoveBone(b)
	att(function() return m:GetFacsCorrectivePose({ U.JawDrop, U.LipPresser }) end)
	att(function() return m:GetFacsCorrectivePoses(), m:GetFacsPoses() end)
	return table.concat(o, " | ")
end)
-- A fixed-size copy: what it still takes.
T("fixed copy", function()
	m:Clear() quad() bone("A", nil, true)
	local ok, x = pcall(function() return AS:CreateEditableMeshAsync(Content.fromObject(m)) end)
	if not ok then return tostring(x) end
	local was = m
	local o = { tostring(x.FixedSize), "" }
	m = x
	o[2] = state()
	local f = m:GetFaces()[1]
	for _, q in { { "AddVertex", V3() }, { "AddNormal", V3() }, { "AddUV", V2() }, { "AddColor", Color3.new(), 1 }, { "AddTriangle", table.unpack(m:GetFaceVertices(f)) }, { "SetPosition", m:GetVertices()[1], V3(3, 3, 3) }, { "SetFaceVertices", f, m:GetFaceVertices(f) }, { "SetNormal", m:GetNormals()[1], V3(1, 0, 0) }, { "RemoveFace", f }, { "RemoveUnused" }, { "MergeVertices", 1 }, { "Triangulate" }, { "AddBone", { Name = "Z", CFrame = CFrame.identity, Virtual = false } }, { "RemoveBone", m:GetBones()[1] }, { "SetBoneName", m:GetBones()[1], "Q" }, { "BatchAdd", A.UV, { V2() } }, { "BatchRemove", { f } }, { "Clear" } } do
		table.insert(o, q[1] .. try(q[1], table.move(q, 2, 5, 1, {}), #q - 1))
	end
	table.insert(o, state())
	x:Destroy() table.insert(o, try("GetVertices", {}, 0)) table.insert(o, tostring(x.FixedSize))
	m = was
	return table.concat(o, " | ")
end)
