-- Model:ScaleTo and what it scales, GetScale, GetBoundingBox, GetExtentsSize and pivots.
local function n(x) return tostring(math.round(x * 1000) / 1000 + 0) end
local function v(x) return `{n(x.X)},{n(x.Y)},{n(x.Z)}` end
local function cf(c) local a, b, d = c:ToEulerAnglesXYZ() return `{v(c.Position)}@{n(math.deg(a))},{n(math.deg(b))},{n(math.deg(d))}` end
local function model(parent) local m = Instance.new("Model") m.Parent = parent or workspace return m end
local function part(m, at, size, turn) local p = Instance.new("Part") p.Anchored = true p.Size = size or V(2, 2, 2) p.CFrame = CFrame.new(at) * (turn or CFrame.identity) p.Parent = m return p end
local function add(class, parent, props) local o = Instance.new(class) for k, x in props or {} do (o :: any)[k] = x end o.Parent = parent return o end
local function C(name, fn) T(name, function() local a = table.pack(pcall(fn)) for _, o in workspace:GetChildren() do if o:IsA("Model") and not game.Players:GetPlayerFromCharacter(o) then o:Destroy() end end if not a[1] then error(a[2], 0) end return table.unpack(a, 2, a.n) end) end

local function box(m) local c, s = m:GetBoundingBox() local a, b, d = c:ToEulerAnglesXYZ() return `{n(math.deg(a))},{n(math.deg(b))},{n(math.deg(d))}` end
local A, B, Z = CFrame.Angles(0, 0.5, 0), CFrame.Angles(1, 0.5, 0), CFrame.identity
for i, c in { { A, B }, { B, A }, { A, Z }, { Z, A }, { B, Z }, { Z, B }, { A, B, Z }, { Z, B, A }, { B, A, Z }, { A, A, B }, { A, B, B } } do for _, size in { V(2, 4, 6), V(2, 2, 2) } do
	C(`turned {i} of {n(size.Y)}`, function() local r = {} for t = 1, 3 do local m = model() for k, w in c do part(m, V(k * 8, 2, 3), size, w) end table.insert(r, box(m)) end return table.concat(r, " ") end)
end end
C("a larger first", function() local m = model() part(m, V(0, 0, 0), V(4, 4, 4), A) part(m, V(9, 0, 0), V(2, 2, 2), B) return box(m) end)
C("a larger last", function() local m = model() part(m, V(0, 0, 0), V(2, 2, 2), A) part(m, V(9, 0, 0), V(4, 4, 4), B) return box(m) end)
C("a longer first, smaller", function() local m = model() part(m, V(0, 0, 0), V(20, 1, 1), A) part(m, V(9, 0, 0), V(5, 5, 5), B) return box(m) end)
C("a longer last, smaller", function() local m = model() part(m, V(0, 0, 0), V(5, 5, 5), A) part(m, V(9, 0, 0), V(20, 1, 1), B) return box(m) end)
C("a wide one and a big one", function() local m = model() part(m, V(0, 0, 0), V(10, 10, 0.1), A) part(m, V(9, 0, 0), V(5, 5, 5), B) return box(m) end)
C("a big one and a wide one", function() local m = model() part(m, V(0, 0, 0), V(5, 5, 5), A) part(m, V(9, 0, 0), V(10, 10, 0.1), B) return box(m) end)
C("a wide one and a bigger one", function() local m = model() part(m, V(0, 0, 0), V(8, 8, 0.1), A) part(m, V(9, 0, 0), V(7, 7, 7), B) return box(m) end)
C("out of the Workspace", function() local r = {} for _, c in { { A, B }, { B, A } } do local m = Instance.new("Model") for k, w in c do part(m, V(k * 8, 2, 3), V(2, 4, 6), w) end table.insert(r, box(m)) end return table.concat(r, " ") end)
C("parented last first", function() local m = model() local a = part(nil, V(0, 0, 0), V(2, 4, 6), A) local b = part(nil, V(9, 0, 0), V(2, 4, 6), B) b.Parent = m a.Parent = m return box(m) end)
C("nested larger", function() local m = model() part(m, V(0, 0, 0), V(2, 2, 2), A) local k = model(m) part(k, V(9, 0, 0), V(4, 4, 4), B) return box(m) end)
C("nested with a PrimaryPart", function() local m = model() part(m, V(0, 0, 0), V(2, 2, 2), A) local k = model(m) k.PrimaryPart = part(k, V(9, 0, 0), V(1, 1, 1), B) return box(m) end)
C("anchored and not", function() local r = {} for _, w in { true, false } do local m = model() part(m, V(0, 90, 0), V(2, 2, 2), A).Anchored = w part(m, V(9, 90, 0), V(2, 2, 2), B).Anchored = not w table.insert(r, box(m)) end return table.concat(r, " ") end)
C("welded ones", function() local r = {} for _, w in { true, false } do local m = model() local a, b = part(m, V(0, 90, 0), V(2, 2, 2), A), part(m, V(9, 90, 0), V(2, 2, 2), B) add("WeldConstraint", m, { Part0 = if w then a else b, Part1 = if w then b else a }) table.insert(r, box(m)) end return table.concat(r, " ") end)
C("a ball turned apart", function() local m = model() m.PrimaryPart = part(m, V(0, 0, 0), V(1, 1, 1)) local a = part(m, V(10, 0, 0), V(4, 2, 2), CFrame.Angles(0, 0, 0.5)) a.Shape = Enum.PartType.Ball local _, s = m:GetBoundingBox() return v(s), v(m:GetExtentsSize()) end)
C("a cylinder turned apart", function() local m = model() m.PrimaryPart = part(m, V(0, 0, 0), V(1, 1, 1)) local a = part(m, V(10, 0, 0), V(4, 2, 3), CFrame.Angles(0, 0, 0.5)) a.Shape = Enum.PartType.Cylinder local _, s = m:GetBoundingBox() return v(s) end)
C("Scale's signals", function() local m = model() part(m, V(10, 0, 0)) local l = {} m.Changed:Connect(function(k) table.insert(l, k) end) local ok, e = pcall(function() m:GetPropertyChangedSignal("Scale"):Connect(function() table.insert(l, "signal") end) end) m:ScaleTo(2) task.wait(0.1) return tostring(ok), tostring(e), table.concat(l, " ") end)
C("pivot signals", function() local m = model() local a = part(m, V(10, 0, 0)) local l = {} m.Changed:Connect(function(k) table.insert(l, k) end) m:PivotTo(CFrame.new(1, 1, 1)) m.WorldPivot = CFrame.new(2, 2, 2) m.PrimaryPart = a m:PivotTo(CFrame.new(3, 3, 3)) m.PrimaryPart = nil task.wait(0.1) return table.concat(l, " ") end)
C("CurrentDistance on the server", function() local g = Instance.new("BillboardGui") return g.CurrentDistance, select(2, pcall(function() (g :: any).CurrentDistance = 3 end)) end)
for _, c in { "SurfaceAppearance", "WrapTarget", "WrapLayer", "WrapDeformer", "BaseWrap", "MeshPart", "Humanoid", "FaceControls", "Bone", "Animator", "TerrainDetail" } do C(`{c} in odd places`, function() local r = {} for _, p in { "Part", "Folder", "MeshPart", "Model", "UnionOperation" } do local ok, o = pcall(Instance.new, c) if not ok then return o end local good, e = pcall(function() o.Parent = Instance.new(p) end) table.insert(r, `{p}: {if good then "yes" else e}`) end return table.concat(r, "; ") end) end
local CS, HS = game:GetService("CollectionService"), game:GetService("HttpService")
local function names(l) local r = {} for _, o in l do table.insert(r, if typeof(o) == "Instance" then o.Name else tostring(o)) end return "[" .. table.concat(r, " ") .. "]" end
T("many tags", function() local a = Instance.new("Folder") for _, t in { "Zed", "apple", "Bee", "10", "9", "_x", "bee", "aa", "a", "é", "B" } do a:AddTag(t) end return names(a:GetTags()) end)
T("IsLoaded", function() local r = tostring(game:IsLoaded()) task.wait(1) return r, game:IsLoaded() end)
for i, x in { { nil, 2 }, { nil, nil, 3 }, { 1, nil, 3 }, { 1, 2, nil, 4 }, { nil, 2, a = 1 }, { [1] = 1, [2] = 2, [4] = 4 }, table.pack(nil, 2), table.create(3), table.create(2, 5) } do T(`encode gaps {i}`, function() return HS:JSONEncode(x) end) end
for _, q in { "%", "", " ", "[", "[a", "[a=", "[$a=1]", "Part >", "> Part", "Part >> Part", "Part, Model", "Part:x", "Part::y", ":not(Part)", ":has(Part)", "#", ".", "Part.", "*", "Part[Name=x]", "Part Part", "Nope", "(Part)" } do T(`query "{q}"`, function() local m = Instance.new("Model") Instance.new("Part", m) local ok, e = pcall(m.QueryDescendants, m, q) return tostring(ok), if ok then #e else e end) end
