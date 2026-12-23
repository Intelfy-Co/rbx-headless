-- Values of every type indexed, written to and called wrongly, the types whose fields a
-- script can set, and User's text. Answers that are the same are listed together, as in
-- `libraries`.
local function show(v)
	local t = typeof(v)
	if t == "number" then return if v ~= v then "nan" else string.format("%.7g", v)
	elseif t == "table" then local n = 0 for _ in v do n += 1 end return "table#" .. n
	elseif t == "Instance" then return "<" .. v.ClassName .. ">"
	elseif t == "function" or t == "buffer" or t == "thread" then return t end
	return t .. ":" .. tostring(v)
end
local ARGS = {
	{ "none" }, { "nil", nil }, { "str", "x" }, { "digit", "2" }, { "num", 1.5 }, { "neg", -1 }, { "tbl", {} }, { "bool", true }, { "fn", print }, { "inst", workspace },
	{ "v3", Vector3.new(1, 2, 3) }, { "v2", Vector2.new(3, 4) }, { "cf", CFrame.new(1, 2, 3) }, { "enum", Enum.Material.Wood }, { "inf", math.huge }, { "nan", 0 / 0 },
	{ "num,str", 5, "x" }, { "num,num,str", 5, 2, "x" }, { "digit,num,num", "7", 2, 1 }, { "num*4", 1, 2, 3, 4 }, { "v3,v3", Vector3.one, Vector3.yAxis }, { "v3,str", Vector3.one, "x" },
	{ "v3,v3,str", Vector3.one, Vector3.zero, "x" }, { "num,nil,num", 1, nil, 2 }, { "num,tbl", 5, {} }, { "str,tbl", "x", {} }, { "tbl,str", {}, "x" }, { "enum,num", Enum.Material.Wood, 5 }, { "v2,num", Vector2.one, 0.5 }, { "cf,num", CFrame.identity, 0.05 },
}
local COUNT = { none = 1, ["nil"] = 2, ["num,str"] = 3, ["num,num,str"] = 4, ["digit,num,num"] = 4, ["num*4"] = 5, ["v3,v3"] = 3, ["v3,str"] = 3, ["v3,v3,str"] = 4, ["num,nil,num"] = 4, ["num,tbl"] = 3, ["str,tbl"] = 3, ["tbl,str"] = 3, ["enum,num"] = 3, ["v2,num"] = 3, ["cf,num"] = 3 }
local function sweep(title, ask)
	local kinds, order = {}, {}
	for _, args in ARGS do
		local r = table.pack(pcall(ask, table.unpack(args, 2, COUNT[args[1]] or 2)))
		local s = {}
		for i = 2, r.n do s[i - 1] = show(r[i]) end
		local answer = if r[1] then "=" .. table.concat(s, ",") else "!" .. string.gsub(tostring(r[2]), "^[%w%.]*:%d+: ", "")
		answer = string.gsub(string.gsub(answer, "[^\32-\126]", "?"), " ; ", " ;")
		local at, given = string.match(answer, "argument #(%d+) .*got (%w+)%)$")
		if at and tonumber(at) < (COUNT[args[1]] or 2) and typeof(args[tonumber(at) + 1]) == given then answer = string.gsub(answer, "%w+%)$", "it)") end
		if not kinds[answer] then kinds[answer] = {} table.insert(order, answer) end
		table.insert(kinds[answer], args[1])
	end
	for i, answer in order do order[i] = (if #order == 1 then "all" else table.concat(kinds[answer], " ")) .. " " .. answer end
	table.insert(out, title .. " = " .. table.concat(order, " ; "))
end
local env = getfenv()
-- Keys and writes, on a value of every type.
local K = Enum.KeyInterpolationMode
local V3 = Vector3.new(1, 2, 3)
local VALUES = {
	{ "Vector3", function() return V3 end }, { "Vector2", function() return Vector2.one end }, { "CFrame", function() return CFrame.identity end }, { "Color3", function() return Color3.new() end }, { "UDim2", function() return UDim2.new() end },
	{ "UDim", function() return UDim.new() end }, { "Ray", function() return Ray.new(V3, V3) end }, { "Region3", function() return Region3.new(V3, V3 * 2) end }, { "DateTime", function() return DateTime.fromUnixTimestamp(0) end }, { "TweenInfo", function() return TweenInfo.new() end },
	{ "PathWaypoint", function() return PathWaypoint.new(V3) end }, { "RaycastParams", function() return RaycastParams.new() end }, { "OverlapParams", function() return OverlapParams.new() end }, { "Enum", function() return Enum.Material end }, { "Enums", function() return Enum end },
	{ "EnumItem", function() return Enum.Material.Wood end }, { "SecurityCapabilities", function() return SecurityCapabilities.new() end }, { "User", function() return User.fromString("U1.AQAAAAAAAABNAAAAAAdbzRU") end }, { "Font", function() return Font.fromEnum(Enum.Font.Arial) end }, { "Random", function() return Random.new(1) end },
	{ "Signal", function() return workspace.ChildAdded end }, { "BrickColor", function() return BrickColor.new(1) end }, { "NumberRange", function() return NumberRange.new(1) end }, { "NumberSequence", function() return NumberSequence.new(1) end }, { "ColorSequence", function() return ColorSequence.new(Color3.new()) end },
	{ "PhysicalProperties", function() return PhysicalProperties.new(1, 1, 1) end }, { "Rect", function() return Rect.new(0, 0, 1, 1) end }, { "Axes", function() return Axes.new() end }, { "Faces", function() return Faces.new() end }, { "Content", function() return Content.none end },
	{ "FloatCurveKey", function() return FloatCurveKey.new(1, 1) end }, { "RotationCurveKey", function() return RotationCurveKey.new(1, CFrame.identity) end }, { "ValueCurveKey", function() return ValueCurveKey.new(1, 1) end }, { "Path2DControlPoint", function() return Path2DControlPoint.new() end },
	{ "CellId", function() return CellId.new() end }, { "DockWidgetPluginGuiInfo", function() return DockWidgetPluginGuiInfo.new() end }, { "Instance", function() return workspace end }, { "SharedTable", function() return SharedTable.new() end },
}
for _, entry in VALUES do
	local kind, make = entry[1], entry[2]
	local v = make()
	T(kind .. " metatable", function() return getmetatable(v), typeof(v), type(v) end)
	T(kind .. " setmetatable", function() return setmetatable(v, {}) end)
	for _, key in { 1, "1", {}, true, V3, "Foo" } :: { any } do
		local named = if type(key) == "table" then "{}" else tostring(key) .. " " .. type(key)
		T(`{kind}[{named}]`, function() return v[key] end)
		if kind ~= "SharedTable" then T(`{kind}[{named}]=`, function() v[key] = 5 end) end
	end
	T(kind .. "[nil]", function() return v[nil] end)
	if kind ~= "SharedTable" then T(kind .. "[nil]=", function() v[nil] = 5 end) end
end

-- Values whose fields a script can set.
for _, name in { "FloatCurveKey", "RotationCurveKey", "ValueCurveKey" } do
	local make = env[name].new
	local value = if name == "RotationCurveKey" then CFrame.identity else 1
	for _, field in { "Time", "Value", "Interpolation", "LeftTangent", "RightTangent" } do
		for mode, item in { Cubic = K.Cubic, Linear = K.Linear } do
			for _, args in ARGS do
				if COUNT[args[1]] and COUNT[args[1]] > 2 then continue end
				T(`{name}.{field} {mode}={args[1]}`, function() local k = make(1, value, item) k[field] = args[2] return show(k[field]), tostring(k) end)
			end
		end
	end
	T(name .. " clears", function() local k = make(1, value, K.Cubic) k.RightTangent = 2 k.LeftTangent = 3 k.Interpolation = K.Linear return k.RightTangent, k.LeftTangent, tostring(k) end)
	T(name .. " eq", function() return make(1, value) == make(1, value), make(1, value) == make(2, value) end)
end
sweep("Path2DControlPoint.Position=", function(x) local p = Path2DControlPoint.new() p.Position = x return p end)
T("Path2DControlPoint writes", function() local p = Path2DControlPoint.new() p.LeftTangent = UDim2.new(1, 2, 3, 4) local q = p p.Position = UDim2.new(0, 1, 0, 1) return q, p == Path2DControlPoint.new() end)

-- User, whose text is documented nowhere.
local D = Enum.DomainType
local function whole(u) return u, u.Id, u.DomainType, u.DomainId, u:ToString() == tostring(u) end
for i, args in { { 123456789, D.Experience, 77 }, { 5, D.OAuth, 0 }, { 5, D.Group, 1 }, { 5, D.Global, "x" }, { 5, 1, 7 }, { 5, "Experience", 7 }, { 5, D.Experience, "x" }, { 5, D.Experience, -2 }, { 5.7, D.Experience, 2.7 }, { 0, D.Experience, 0 }, { -3, D.Experience, 0 }, { 2 ^ 53, D.Experience, 1 }, { 2 ^ 63, D.Experience, 1 }, { -math.huge, D.Experience, 1 }, { "x", D.Group, 5 }, { "12", D.Experience, "3" }, { 5, D.Experience }, { 1, 2, 3, 4 }, {} } :: { { any } } do
	T("User.fromId " .. i, function() return whole((User.fromId :: any)(table.unpack(args))) end)
end
for _, text in { "U1.AQAAAAAAAABNAAAAAAdbzRU", "U1.AQAAAAAAAABNAAAAAAdbzRU=", "U1.AQAAAAAAAABNAAAAAAdbzRUA", "U1.AQAAAAAAAABNAAAAAAdbzR", "U1.", "U1.AQ", "U2.AQAAAAAAAABNAAAAAAdbzRU", "u1.AQAAAAAAAABNAAAAAAdbzRU", " U1.AQAAAAAAAABNAAAAAAdbzRU", "U1.!!!!", "U1.AgAAAAAAAAAAAAAAAAAAAAI", "U1.BAAAAAAAAAAAAAAAAAAAAAI", "U1.AAAAAAAAAAAAAAAAAAAAAAI", "U1.AQAAAAAAAAAAAAAAAAAAAAJ", "U1.AQAAAAAAAAAA//////////8", "U1.Af_________-AAAAAAAAAAU", "" } do
	T(`User.fromString "{text}"`, function() return whole(User.fromString(text)) end)
end

-- Methods without a value to call them on.
for _, entry in {
	{ "Vector3", V3, "Dot Angle FuzzyEq Max Abs" }, { "Vector2", Vector2.one, "Dot Angle FuzzyEq Max Abs" }, { "CFrame", CFrame.identity, "Inverse Lerp FuzzyEq AngleBetween ToWorldSpace GetComponents" }, { "Color3", Color3.new(), "Lerp ToHSV ToHex" }, { "UDim2", UDim2.new(), "Lerp" }, { "Ray", Ray.new(V3, V3), "ClosestPoint" }, { "Region3", Region3.new(V3, V3), "ExpandToGrid" },
	{ "DateTime", DateTime.fromUnixTimestamp(0), "ToIsoDate ToUniversalTime FormatUniversalTime FormatLocalTime" }, { "RaycastParams", RaycastParams.new(), "AddToFilter" }, { "OverlapParams", OverlapParams.new(), "AddToFilter" }, { "Enum", Enum.Material, "GetEnumItems FromName FromValue" }, { "Enums", Enum, "GetEnums" }, { "EnumItem", Enum.Material.Wood, "IsA" },
	{ "SecurityCapabilities", SecurityCapabilities.new(), "Add Remove Contains" }, { "User", User.fromString("U1.AQAAAAAAAABNAAAAAAdbzRU"), "ToString" }, { "Random", Random.new(1), "NextNumber NextInteger NextUnitVector Shuffle Clone" }, { "Signal", workspace.ChildAdded, "Connect Once Wait" },
} :: { { any } } do
	for _, name in string.split(entry[3], " ") do
		local fn = entry[2][name]
		T(`{entry[1]}.{name}()`, function() return fn() end)
		T(`{entry[1]}.{name}(5)`, function() return fn(5) end)
	end
end
sweep("Vector2:FuzzyEq(v2, x)", function(x) return Vector2.one:FuzzyEq(Vector2.one, x) end)
sweep("CFrame:FuzzyEq(cf, x)", function(x) return CFrame.identity:FuzzyEq(CFrame.identity, x) end)
sweep("Region3:ExpandToGrid", function(...) return (Region3.new(V3, V3 * 2) :: any):ExpandToGrid(...) end)
sweep("SecurityCapabilities:Add", function(...) return (SecurityCapabilities.new() :: any):Add(...) end)
for h = -1, 4, 0.55 do P(string.format("hsv %.2f", h), Color3.fromHSV(h, 0.7, 0.9)) end

-- coroutine.finally, and labels that name memory.
T("finally order", function() local log = {} local co = coroutine.create(function() table.insert(log, "body") return 5 end) coroutine.finally(co, function(...) table.insert(log, `a{select("#", ...)}{(...)}`) end) coroutine.finally(co, function() table.insert(log, "b") end) coroutine.resume(co) return table.concat(log, ",") end)
T("finally error", function() local log = {} local co = coroutine.create(function() error("boo", 0) end) coroutine.finally(co, function(...) table.insert(log, table.concat({ ... }, "/")) end) local ok, e = coroutine.resume(co) return table.concat(log, ","), ok, e end)
T("finally cancel", function() local n = 0 local co = task.delay(5, print) coroutine.finally(co, function() n += 1 end) task.cancel(co) return n end)
T("finally dead", function() local co = coroutine.create(function() end) coroutine.resume(co) return coroutine.finally(co, print) end)
T("memory category", function() local before = debug.setmemorycategory("abc") local now = debug.getmemorycategory() debug.resetmemorycategory() return before == debug.getmemorycategory(), now end)
