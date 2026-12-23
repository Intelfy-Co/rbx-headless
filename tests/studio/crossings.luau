-- Every type of value sent through a BindableFunction and a BindableEvent, written as
-- JSON and kept in an attribute, and texts read as JSON.
local function d(v, depth, seen)
	depth, seen = depth or 0, seen or {}
	local t = typeof(v)
	if t == "table" then
		if seen[v] then return "<cycle>" end
		seen[v] = true
		local keys = {}
		for k in next, v do table.insert(keys, k) end
		table.sort(keys, function(a, b) return typeof(a) .. tostring(a) < typeof(b) .. tostring(b) end)
		local s = {}
		for _, k in keys do table.insert(s, `[{d(k, depth + 1, seen)}]={d(v[k], depth + 1, seen)}`) end
		seen[v] = nil
		return `\{{table.concat(s, ",")}\}{if getmetatable(v) then "mt" else ""}{if table.isfrozen(v) then "fz" else ""}#{#v}`
	elseif t == "number" then return if v ~= v then "nan" else string.format("%.17g", v)
	elseif t == "string" then return "'" .. (string.gsub(v, "[^\32-\126]", function(c) return string.format("\\x%02x", string.byte(c)) end)) .. "'"
	elseif t == "Instance" then return `Instance:{v.ClassName}:{v.Name}`
	elseif t == "function" or t == "thread" or t == "userdata" then return t
	elseif t == "buffer" then return "buffer:" .. buffer.tostring(v)
	end
	return t .. ":" .. tostring(v)
end
local function pack(...) local n = select("#", ...) local s = {} for i = 1, n do s[i] = d((select(i, ...))) end return n .. "|" .. table.concat(s, " ") end
local function clean(e) return (string.gsub(tostring(e), "^[^:]*:%d+: ", "")) end
local function T(name, fn, ...)
	local r = table.pack(pcall(fn, ...))
	table.insert(out, `{name} = {if r[1] then pack(table.unpack(r, 2, r.n)) else "ERR " .. clean(r[2])}`)
end
local nanv = 0 / 0
local cyc = {} cyc.me = cyc
local deep = {} do local at = deep for i = 1, 5 do at.x = {} at = at.x end end
local shared = { 1 }
local holes = { 1, nil, 3 }
local part = workspace:FindFirstChildWhichIsA("BasePart", true)
local loose = Instance.new("Folder") loose.Name = "Loose"
local mt = setmetatable({ a = 1 }, { __index = { b = 2 }, __tostring = function() return "MT" end })
local cases = {
	{ "nil", nil }, { "bools", { true, false } }, { "int", 5 }, { "big", 2 ^ 60 }, { "frac", 0.1 }, { "nan", nanv }, { "inf", math.huge }, { "ninf", -math.huge }, { "negzero", -0 },
	{ "str", "a\0b\255" }, { "utf8", "é✓" }, { "empty", "" }, { "emptytable", {} }, { "array", { 1, 2, 3 } }, { "holes", holes }, { "holes2", { [1] = 1, [2] = 2, [4] = 4 } }, { "sparse", { [5] = 1, [100] = 2 } },
	{ "zerokey", { [0] = "z", "a" } }, { "negkey", { [-1] = 1 } }, { "fraction", { [1.5] = 1 } }, { "mixed", { 1, 2, a = 3 } }, { "dict", { a = 1, b = { c = 2 } } }, { "boolkey", { [true] = 1, [false] = 2 } },
	{ "vectorkey", { [Vector3.new(1, 2, 3)] = 1 } }, { "enumkey", { [Enum.Material.Wood] = 1 } }, { "instkey", { [workspace] = 1 } }, { "tablekey", { [{ 1 }] = 1 } }, { "nankeyvalue", { a = nanv } }, { "instarr", { workspace, loose, part } },
	{ "loose", loose }, { "cycle", cyc }, { "deep", deep }, { "shared", { shared, shared } }, { "meta", mt }, { "frozen", table.freeze({ 1, { 2 } }) }, { "func", function() end }, { "funcin", { a = function() end, b = 1 } }, { "funcarr", { 1, function() end, 3 } },
	{ "thread", coroutine.create(function() end) }, { "threadin", { a = coroutine.create(function() end) } }, { "buffer", buffer.fromstring("hi\0") }, { "bufferin", { b = buffer.fromstring("x") } }, { "newproxy", newproxy(true) },
	{ "Vector3", Vector3.new(0.1, 2, -3) }, { "Vector2", Vector2.new(0.1, 1e10) }, { "V3int16", Vector3int16.new(1, -2, 3) }, { "V2int16", Vector2int16.new(1, -2) }, { "CFrame", CFrame.new(1, 2, 3) }, { "CFrameRot", CFrame.Angles(0.3, 0.2, 0.1) + Vector3.new(1, 2, 3) }, { "CFrame90", CFrame.Angles(0, math.pi / 2, 0) }, { "CFrameScaled", CFrame.new(0, 0, 0, 2, 0, 0, 0, 2, 0, 0, 0, 2) },
	{ "Color3", Color3.new(0.1, 0.5, 2) }, { "BrickColor", BrickColor.new("Bright red") }, { "UDim", UDim.new(0.1, 5) }, { "UDim2", UDim2.new(0.1, 5, 0.3, -2) }, { "Rect", Rect.new(1, 2, 3.5, 4) }, { "Ray", Ray.new(Vector3.one, Vector3.yAxis) }, { "NumberRange", NumberRange.new(1, 2.5) },
	{ "NumberSequence", NumberSequence.new({ NumberSequenceKeypoint.new(0, 1, 0.5), NumberSequenceKeypoint.new(0.3, 2), NumberSequenceKeypoint.new(1, 0) }) }, { "NSK", NumberSequenceKeypoint.new(0, 1, 0.5) }, { "ColorSequence", ColorSequence.new(Color3.new(1, 0, 0.3), Color3.new(0, 1, 0)) }, { "CSK", ColorSequenceKeypoint.new(0.5, Color3.new(1, 0, 0)) },
	{ "Enum", Enum.Material.Wood }, { "EnumType", Enum.Material }, { "Enums", Enum }, { "TweenInfo", TweenInfo.new(1, Enum.EasingStyle.Bounce) }, { "Font", Font.new("rbxasset://fonts/families/Roboto.json", Enum.FontWeight.Bold) }, { "DateTime", DateTime.fromUnixTimestampMillis(1234567) }, { "Faces", Faces.new(Enum.NormalId.Top) }, { "Axes", Axes.new(Enum.Axis.X) }, { "PhysicalProperties", PhysicalProperties.new(1, 0.3, 0.5) }, { "Region3", Region3.new(Vector3.zero, Vector3.one) }, { "Region3int16", Region3int16.new(Vector3int16.new(0, 0, 0), Vector3int16.new(1, 1, 1)) },
	{ "PathWaypoint", PathWaypoint.new(Vector3.one, Enum.PathWaypointAction.Jump, "x") }, { "RaycastParams", RaycastParams.new() }, { "OverlapParams", OverlapParams.new() }, { "Random", Random.new(5) }, { "signal", workspace.ChildAdded }, { "connection", workspace.ChildAdded:Connect(function() end) }, { "RaycastResult", workspace:Raycast(part.Position + Vector3.yAxis * 50, Vector3.yAxis * -200) }, { "SharedTable", SharedTable.new({ a = 1 }) }, { "Content", Content.fromUri("rbxassetid://5") }, { "Secret", nil }, { "CatalogSearchParams", CatalogSearchParams.new() }, { "DockWidget", nil },
	{ "nested", { { { a = { 1, { b = Vector3.one } } } } } }, { "numstrkeys", { ["1"] = "s", [1] = "n" } }, { "longarr", table.create(300, 7) }, { "falsearr", { false, nil, false } },
}
local be, bf = Instance.new("BindableEvent"), Instance.new("BindableFunction")
bf.OnInvoke = function(...) return ... end
for _, c in cases do
	local v = c[2]
	T("bf " .. c[1], function() return bf:Invoke(v) end)
	local got
	local con = be.Event:Connect(function(...) got = pack(...) end)
	T("be " .. c[1], function() be:Fire(v) for i = 1, 3 do if got then break end task.wait() end return got end)
	con:Disconnect()
end
T("bf many", function() return bf:Invoke(1, nil, 3, nil) end)
T("bf trailing", function() return bf:Invoke(nil, nil) end)
T("bf none", function() return bf:Invoke() end)
T("bf same table", function() local t = {} return bf:Invoke(t) == t end)
T("bf two shared", function() local a, b = bf:Invoke(shared, shared) return a == b end)
T("bf shared inside", function() local a = bf:Invoke({ shared, shared }) return a[1] == a[2] end)
T("bf frozen stays", function() return table.isfrozen(bf:Invoke(table.freeze({ 1 }))) end)
T("bf buffer same", function() local b = buffer.create(3) return bf:Invoke(b) == b end)
local H = game:GetService("HttpService")
for _, c in cases do T("json " .. c[1], function() return H:JSONEncode(c[2]) end) end
for i, s in { "", " ", "null", "true", "1", "-0", "1e3", "1E400", "01", "1.", ".5", "+1", "\"a\"", "'a'", "[1,2,]", "[1,,2]", "[1,null,3]", "{\"a\":null}", "{\"a\":1,\"a\":2}", "{a:1}", "{\"1\":2}", "{\"a\":1,}", "[1] 2", "[1]x", "\"\\u00e9\\n\\/\"", "\"\\ud83d\\ude00\"", "\"\\ud83d\"", "\"\\q\"", "\"a\nb\"", "\"\t\"", "NaN", "Infinity", "-Infinity", "nan", "[NaN]", "[", "{", "\"", "tru", "// c\n1", "/* c */1", "12345678901234567890", "0.1", "9007199254740993", "[[[[]]]]", "{}", "[]", "\"\\u0000\"", "\239\187\1911", "{\"\":1}" } do
	T(`decode {i}`, function() return H:JSONDecode(s) end)
end
T("json arrays", function() return H:JSONEncode({ 1, 2, 3, a = 1 }) .. H:JSONEncode({ a = 1 }) .. H:JSONEncode({ { }, "x/y", "é\n\t\"\\\127\1" }) end)
T("json nums", function() return H:JSONEncode({ 0.1, 1e100, 1e15, 1e16, 1e17, 123456789012, 1 / 3, -0, 1e-7, 100, 1.5e300, 5e-324, 2 ^ 53 }) end)
T("json noargs", function() return H:JSONEncode() end)
T("jsondecode num", function() return H:JSONDecode(5) end)
T("jsondecode nil", function() return H:JSONDecode(nil) end)
T("urlencode", function() return H:UrlEncode("a b&c/é~-_.!*'()") end)
T("guid", function() return #H:GenerateGUID(), #H:GenerateGUID(false), (string.match(H:GenerateGUID(false), "^%x+%-%x+%-4%x+%-[89AB]%x+%-%x+$") ~= nil) end)
local f = Instance.new("Folder")
for _, c in cases do T("attr " .. c[1], function() f:SetAttribute("x", c[2]) return f:GetAttribute("x") end) end
for i, n in { "", "a b", "a-b", "a.b", "a_b", "a/b", "é", string.rep("a", 100), string.rep("a", 101), "RBXa", "1a", "a1", " a" } do T(`attrname {i}`, function() f:SetAttribute(n, 1) return f:GetAttribute(n) end) end
do
local bf = Instance.new("BindableFunction") bf.OnInvoke = function(b) buffer.writeu8(b, 0, 65) return b end
T("buf write", function() local b = buffer.create(2) buffer.writeu8(b, 0, 66) bf:Invoke(b) return b end)
T("buf ret", function() local b = buffer.create(2) buffer.writeu8(b, 0, 66) return bf:Invoke(b) end)
local be, kept = Instance.new("BindableEvent"), nil
be.Event:Connect(function(b) kept = b buffer.writeu8(b, 0, 67) end)
T("be buf", function() local b = buffer.create(2) buffer.writeu8(b, 0, 66) be:Fire(b) task.wait() return b, kept, b == kept end)
T("be buf same twice", function() local b = buffer.create(2) buffer.writeu8(b, 0, 66) bf.OnInvoke = function(x, y) return x == y, x == b end return bf:Invoke(b, b) end)
T("be fn same", function() bf.OnInvoke = function(x) return x == print, x end return bf:Invoke(print) end)
T("dec -0.0", function() return H:JSONDecode("-0.0"), H:JSONDecode("-0e0"), H:JSONDecode("[-0]") end)
T("enc sub", function() return H:JSONEncode({ 5e-324, -5e-324, 2.2250738585072014e-308, 1e-300, 1e21, 1.5e21, 123456789012345680000, 1e-5, 1e-6, 1.5e-7, 123.456, 1e22, 2^70, -2^60 }) end)
T("enc str", function() return H:JSONEncode("a\0b") end)
T("enc badkey", function() return H:JSONEncode({ ["\255"] = 1 }) end)
T("enc ctl", function() return H:JSONEncode("\127\1\8\12\27\n\r</script>/\u{2028}") end)
T("enc keys order", function() return H:JSONEncode({ z = 1, a = 2, m = 3, [7] = 1, [30] = 2, [200] = 3 }), H:JSONEncode({ [200] = 1, [30] = 1, [7] = 1 }) end)
T("enc proxies", function() return H:JSONEncode({ a = newproxy(true), b = Enum.Material, c = SharedTable.new(), d = coroutine.create(print) }) end)
local f = Instance.new("Folder")
T("attr tween", function() f:SetAttribute("t", TweenInfo.new(2)) local g = f:Clone() return g:GetAttribute("t"), g:GetAttributes() end)
T("attr set nil via enum", function() f:SetAttribute("n", 5) f:SetAttribute("n", Enum.Material) return f:GetAttribute("n") end)
T("attr bigs", function() local r = {} for i, n in { 2 ^ 53 + 2, 2 ^ 63, 2 ^ 64, -2 ^ 63, 1e300, 2 ^ 31, 2 ^ 32 + 1, 0.1 + 0.2 } do f:SetAttribute("b", n) r[i] = f:GetAttribute("b") end return r end)
T("attr v2", function() f:SetAttribute("b", Vector2.new(0.1, 1 / 3)) return f:GetAttribute("b").X, f:GetAttribute("b").Y end)
local p2 = workspace:FindFirstChildWhichIsA("BasePart", true)
local r = workspace:Raycast(p2.Position + Vector3.new(0.123456, 50, 0.1), Vector3.yAxis * -200)
T("result", function() return tostring(r), r == r end)
local c = CatalogSearchParams.new() c.SearchKeyword = "hat" c.BundleTypes = { Enum.BundleType.Animations, Enum.BundleType.BodyParts } c.AssetTypes = { Enum.AvatarAssetType.Hat } c.MinPrice = 5 c.MaxPrice = 10 c.CreatorId = 7
T("catalog", function() return tostring(c) end)
T("urlencode bytes", function() return H:UrlEncode("\255\0 a") end)
end
for i, line in out do out[i] = string.gsub(line, "[^\32-\126]", function(c) return string.format("\\x%02x", string.byte(c)) end) end
