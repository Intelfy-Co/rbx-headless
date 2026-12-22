-- Datatype methods called with a colon, with good and bad arguments, and texts of odd numbers.
-- Every operator over every pair of datatypes, every method and property, and constructors.
local function show(v)
	local t = typeof(v)
	if t == "number" then
		if v ~= v then return "nan" end
		return string.format("%.5g", v)
	elseif t == "table" then
		local s = {} for i, x in ipairs(v) do s[i] = show(x) end return "{" .. table.concat(s, ",") .. "}"
	elseif t == "string" then return '"' .. v .. '"'
	elseif t == "CFrame" then
		local s = {} for i, x in { v:GetComponents() } do s[i] = show(x) end return "CF(" .. table.concat(s, " ") .. ")"
	elseif t == "Vector3" then return "V3(" .. show(v.X) .. " " .. show(v.Y) .. " " .. show(v.Z) .. ")"
	elseif t == "Vector2" then return "V2(" .. show(v.X) .. " " .. show(v.Y) .. ")"
	elseif t == "Color3" then return "C3(" .. show(v.R) .. " " .. show(v.G) .. " " .. show(v.B) .. ")"
	elseif t == "Instance" then return v.ClassName
	elseif t == "function" or t == "thread" then return t end
	return t .. "(" .. tostring(v) .. ")"
end
local function try(fn, ...)
	local r = table.pack(pcall(fn, ...))
	if not r[1] then
		local e = tostring(r[2]):gsub("^[%w%.]*:%d+: ", "")
		e = e:gsub("^attempt to perform arithmetic (%b()) on (.+) and (.+)$", "A%1 %2,%3"):gsub("^attempt to perform arithmetic (%b()) on ", "A%1 "):gsub("^attempt to compare ", "C "):gsub("^invalid argument #(%d) to '(%w+)' %((.-) expected, got (.-)%)$", "I%1 %2 %3,%4")
		return "!" .. e
	end
	local s = {} for i = 2, r.n do s[i - 1] = show(r[i]) end
	return if #s == 0 then "(none)" else table.concat(s, ", ")
end
local S = {
	{ "num", 2 }, { "str", "x" }, { "nstr", "3" }, { "nil", nil }, { "bool", true }, { "tbl", {} },
	{ "V3", Vector3.new(1, 2, 3) }, { "V2", Vector2.new(4, 5) }, { "V3i", Vector3int16.new(1, 2, 3) }, { "V2i", Vector2int16.new(4, 5) },
	{ "CF", CFrame.new(1, 2, 3) * CFrame.Angles(0.1, 0.2, 0.3) }, { "C3", Color3.new(0.1, 0.2, 0.3) }, { "BC", BrickColor.new("Bright red") },
	{ "UD", UDim.new(0.5, 10) }, { "UD2", UDim2.new(0.5, 10, 0.25, -4) }, { "Rect", Rect.new(1, 2, 30, 40) },
	{ "Ray", Ray.new(Vector3.new(1, 2, 3), Vector3.new(0, 0, -5)) }, { "Reg", Region3.new(Vector3.new(0, 0, 0), Vector3.new(4, 8, 12)) },
	{ "Reg16", Region3int16.new(Vector3int16.new(0, 1, 2), Vector3int16.new(4, 8, 12)) },
	{ "NR", NumberRange.new(1, 5) }, { "NS", NumberSequence.new(0, 1) }, { "CS", ColorSequence.new(Color3.new(1, 0, 0), Color3.new(0, 0, 1)) },
	{ "NSK", NumberSequenceKeypoint.new(0.5, 2, 0.25) }, { "CSK", ColorSequenceKeypoint.new(0.5, Color3.new(1, 0, 0)) },
	{ "PP", PhysicalProperties.new(1, 0.5, 0.25) }, { "Enum", Enum.Material.Wood }, { "ET", Enum.Material }, { "Enums", Enum },
	{ "Font", Font.new("rbxasset://fonts/families/Arial.json") }, { "TI", TweenInfo.new(2) }, { "DT", DateTime.fromUnixTimestampMillis(1700000000123) },
	{ "Axes", Axes.new(Enum.Axis.X) }, { "Faces", Faces.new(Enum.NormalId.Top) }, { "PW", PathWaypoint.new(Vector3.new(1, 2, 3), Enum.PathWaypointAction.Jump) },
	{ "RP", RaycastParams.new() }, { "OP", OverlapParams.new() }, { "Rand", Random.new(5) }, { "Inst", workspace }, { "Sig", workspace.Changed },
}

local args = { { "none" }, { "nil", nil }, { "num", 0.5 }, { "V3", Vector3.new(0, 0, 1) }, { "V3n", Vector3.new(0, 1, 0), 0.5 }, { "V2", Vector2.new(0, 1) }, { "V2n", Vector2.new(0, 1), 0.25 },
	{ "CF", CFrame.new(5, 5, 5) }, { "CFn", CFrame.new(5, 5, 5) * CFrame.Angles(0, 1, 0), 0.5 }, { "C3n", Color3.new(1, 1, 1), 0.5 }, { "UD2n", UDim2.new(1, 0, 1, 100), 0.5 }, { "str", "Wood" }, { "2n", 1, 10 }, { "2r", 10, 1 }, { "tbl", { 1, 2, 3 } }, { "ord", Enum.RotationOrder.ZYX }, { "V3V3", Vector3.new(0, 1, 0), Vector3.new(1, 0, 0) } }
local C: any = {}
C["V3:Abs"] = { "V3", function(x: any) return x:Abs() end, function(x: any, a) return x:Abs(a) end, function(x: any, a, b) return x:Abs(a, b) end }
C["V3:Ceil"] = { "V3", function(x: any) return x:Ceil() end, function(x: any, a) return x:Ceil(a) end, function(x: any, a, b) return x:Ceil(a, b) end }
C["V3:Floor"] = { "V3", function(x: any) return x:Floor() end, function(x: any, a) return x:Floor(a) end, function(x: any, a, b) return x:Floor(a, b) end }
C["V3:Sign"] = { "V3", function(x: any) return x:Sign() end, function(x: any, a) return x:Sign(a) end, function(x: any, a, b) return x:Sign(a, b) end }
C["V3:Cross"] = { "V3", function(x: any) return x:Cross() end, function(x: any, a) return x:Cross(a) end, function(x: any, a, b) return x:Cross(a, b) end }
C["V3:Dot"] = { "V3", function(x: any) return x:Dot() end, function(x: any, a) return x:Dot(a) end, function(x: any, a, b) return x:Dot(a, b) end }
C["V3:Angle"] = { "V3", function(x: any) return x:Angle() end, function(x: any, a) return x:Angle(a) end, function(x: any, a, b) return x:Angle(a, b) end }
C["V3:FuzzyEq"] = { "V3", function(x: any) return x:FuzzyEq() end, function(x: any, a) return x:FuzzyEq(a) end, function(x: any, a, b) return x:FuzzyEq(a, b) end }
C["V3:Lerp"] = { "V3", function(x: any) return x:Lerp() end, function(x: any, a) return x:Lerp(a) end, function(x: any, a, b) return x:Lerp(a, b) end }
C["V3:Max"] = { "V3", function(x: any) return x:Max() end, function(x: any, a) return x:Max(a) end, function(x: any, a, b) return x:Max(a, b) end }
C["V3:Min"] = { "V3", function(x: any) return x:Min() end, function(x: any, a) return x:Min(a) end, function(x: any, a, b) return x:Min(a, b) end }
C["V3:isClose"] = { "V3", function(x: any) return x:isClose() end, function(x: any, a) return x:isClose(a) end, function(x: any, a, b) return x:isClose(a, b) end }
C["V3:lerp"] = { "V3", function(x: any) return x:lerp() end, function(x: any, a) return x:lerp(a) end, function(x: any, a, b) return x:lerp(a, b) end }
C["V2:Abs"] = { "V2", function(x: any) return x:Abs() end, function(x: any, a) return x:Abs(a) end, function(x: any, a, b) return x:Abs(a, b) end }
C["V2:Ceil"] = { "V2", function(x: any) return x:Ceil() end, function(x: any, a) return x:Ceil(a) end, function(x: any, a, b) return x:Ceil(a, b) end }
C["V2:Floor"] = { "V2", function(x: any) return x:Floor() end, function(x: any, a) return x:Floor(a) end, function(x: any, a, b) return x:Floor(a, b) end }
C["V2:Sign"] = { "V2", function(x: any) return x:Sign() end, function(x: any, a) return x:Sign(a) end, function(x: any, a, b) return x:Sign(a, b) end }
C["V2:Cross"] = { "V2", function(x: any) return x:Cross() end, function(x: any, a) return x:Cross(a) end, function(x: any, a, b) return x:Cross(a, b) end }
C["V2:Dot"] = { "V2", function(x: any) return x:Dot() end, function(x: any, a) return x:Dot(a) end, function(x: any, a, b) return x:Dot(a, b) end }
C["V2:Angle"] = { "V2", function(x: any) return x:Angle() end, function(x: any, a) return x:Angle(a) end, function(x: any, a, b) return x:Angle(a, b) end }
C["V2:FuzzyEq"] = { "V2", function(x: any) return x:FuzzyEq() end, function(x: any, a) return x:FuzzyEq(a) end, function(x: any, a, b) return x:FuzzyEq(a, b) end }
C["V2:Lerp"] = { "V2", function(x: any) return x:Lerp() end, function(x: any, a) return x:Lerp(a) end, function(x: any, a, b) return x:Lerp(a, b) end }
C["V2:Max"] = { "V2", function(x: any) return x:Max() end, function(x: any, a) return x:Max(a) end, function(x: any, a, b) return x:Max(a, b) end }
C["V2:Min"] = { "V2", function(x: any) return x:Min() end, function(x: any, a) return x:Min(a) end, function(x: any, a, b) return x:Min(a, b) end }
C["V2:lerp"] = { "V2", function(x: any) return x:lerp() end, function(x: any, a) return x:lerp(a) end, function(x: any, a, b) return x:lerp(a, b) end }
C["CF:Inverse"] = { "CF", function(x: any) return x:Inverse() end, function(x: any, a) return x:Inverse(a) end, function(x: any, a, b) return x:Inverse(a, b) end }
C["CF:Lerp"] = { "CF", function(x: any) return x:Lerp() end, function(x: any, a) return x:Lerp(a) end, function(x: any, a, b) return x:Lerp(a, b) end }
C["CF:Orthonormalize"] = { "CF", function(x: any) return x:Orthonormalize() end, function(x: any, a) return x:Orthonormalize(a) end, function(x: any, a, b) return x:Orthonormalize(a, b) end }
C["CF:ToWorldSpace"] = { "CF", function(x: any) return x:ToWorldSpace() end, function(x: any, a) return x:ToWorldSpace(a) end, function(x: any, a, b) return x:ToWorldSpace(a, b) end }
C["CF:ToObjectSpace"] = { "CF", function(x: any) return x:ToObjectSpace() end, function(x: any, a) return x:ToObjectSpace(a) end, function(x: any, a, b) return x:ToObjectSpace(a, b) end }
C["CF:PointToWorldSpace"] = { "CF", function(x: any) return x:PointToWorldSpace() end, function(x: any, a) return x:PointToWorldSpace(a) end, function(x: any, a, b) return x:PointToWorldSpace(a, b) end }
C["CF:PointToObjectSpace"] = { "CF", function(x: any) return x:PointToObjectSpace() end, function(x: any, a) return x:PointToObjectSpace(a) end, function(x: any, a, b) return x:PointToObjectSpace(a, b) end }
C["CF:VectorToWorldSpace"] = { "CF", function(x: any) return x:VectorToWorldSpace() end, function(x: any, a) return x:VectorToWorldSpace(a) end, function(x: any, a, b) return x:VectorToWorldSpace(a, b) end }
C["CF:VectorToObjectSpace"] = { "CF", function(x: any) return x:VectorToObjectSpace() end, function(x: any, a) return x:VectorToObjectSpace(a) end, function(x: any, a, b) return x:VectorToObjectSpace(a, b) end }
C["CF:GetComponents"] = { "CF", function(x: any) return x:GetComponents() end, function(x: any, a) return x:GetComponents(a) end, function(x: any, a, b) return x:GetComponents(a, b) end }
C["CF:components"] = { "CF", function(x: any) return x:components() end, function(x: any, a) return x:components(a) end, function(x: any, a, b) return x:components(a, b) end }
C["CF:ToEulerAnglesXYZ"] = { "CF", function(x: any) return x:ToEulerAnglesXYZ() end, function(x: any, a) return x:ToEulerAnglesXYZ(a) end, function(x: any, a, b) return x:ToEulerAnglesXYZ(a, b) end }
C["CF:ToEulerAnglesYXZ"] = { "CF", function(x: any) return x:ToEulerAnglesYXZ() end, function(x: any, a) return x:ToEulerAnglesYXZ(a) end, function(x: any, a, b) return x:ToEulerAnglesYXZ(a, b) end }
C["CF:ToEulerAngles"] = { "CF", function(x: any) return x:ToEulerAngles() end, function(x: any, a) return x:ToEulerAngles(a) end, function(x: any, a, b) return x:ToEulerAngles(a, b) end }
C["CF:ToOrientation"] = { "CF", function(x: any) return x:ToOrientation() end, function(x: any, a) return x:ToOrientation(a) end, function(x: any, a, b) return x:ToOrientation(a, b) end }
C["CF:ToAxisAngle"] = { "CF", function(x: any) return x:ToAxisAngle() end, function(x: any, a) return x:ToAxisAngle(a) end, function(x: any, a, b) return x:ToAxisAngle(a, b) end }
C["CF:FuzzyEq"] = { "CF", function(x: any) return x:FuzzyEq() end, function(x: any, a) return x:FuzzyEq(a) end, function(x: any, a, b) return x:FuzzyEq(a, b) end }
C["CF:inverse"] = { "CF", function(x: any) return x:inverse() end, function(x: any, a) return x:inverse(a) end, function(x: any, a, b) return x:inverse(a, b) end }
C["CF:lerp"] = { "CF", function(x: any) return x:lerp() end, function(x: any, a) return x:lerp(a) end, function(x: any, a, b) return x:lerp(a, b) end }
C["CF:AngleBetween"] = { "CF", function(x: any) return x:AngleBetween() end, function(x: any, a) return x:AngleBetween(a) end, function(x: any, a, b) return x:AngleBetween(a, b) end }
C["C3:Lerp"] = { "C3", function(x: any) return x:Lerp() end, function(x: any, a) return x:Lerp(a) end, function(x: any, a, b) return x:Lerp(a, b) end }
C["C3:ToHSV"] = { "C3", function(x: any) return x:ToHSV() end, function(x: any, a) return x:ToHSV(a) end, function(x: any, a, b) return x:ToHSV(a, b) end }
C["C3:ToHex"] = { "C3", function(x: any) return x:ToHex() end, function(x: any, a) return x:ToHex(a) end, function(x: any, a, b) return x:ToHex(a, b) end }
C["C3:lerp"] = { "C3", function(x: any) return x:lerp() end, function(x: any, a) return x:lerp(a) end, function(x: any, a, b) return x:lerp(a, b) end }
C["UD2:Lerp"] = { "UD2", function(x: any) return x:Lerp() end, function(x: any, a) return x:Lerp(a) end, function(x: any, a, b) return x:Lerp(a, b) end }
C["UD2:lerp"] = { "UD2", function(x: any) return x:lerp() end, function(x: any, a) return x:lerp(a) end, function(x: any, a, b) return x:lerp(a, b) end }
C["Ray:ClosestPoint"] = { "Ray", function(x: any) return x:ClosestPoint() end, function(x: any, a) return x:ClosestPoint(a) end, function(x: any, a, b) return x:ClosestPoint(a, b) end }
C["Ray:Distance"] = { "Ray", function(x: any) return x:Distance() end, function(x: any, a) return x:Distance(a) end, function(x: any, a, b) return x:Distance(a, b) end }
C["Reg:ExpandToGrid"] = { "Reg", function(x: any) return x:ExpandToGrid() end, function(x: any, a) return x:ExpandToGrid(a) end, function(x: any, a, b) return x:ExpandToGrid(a, b) end }
C["Enum:IsA"] = { "Enum", function(x: any) return x:IsA() end, function(x: any, a) return x:IsA(a) end, function(x: any, a, b) return x:IsA(a, b) end }
C["ET:GetEnumItems"] = { "ET", function(x: any) return x:GetEnumItems() end, function(x: any, a) return x:GetEnumItems(a) end, function(x: any, a, b) return x:GetEnumItems(a, b) end }
C["ET:FromName"] = { "ET", function(x: any) return x:FromName() end, function(x: any, a) return x:FromName(a) end, function(x: any, a, b) return x:FromName(a, b) end }
C["ET:FromValue"] = { "ET", function(x: any) return x:FromValue() end, function(x: any, a) return x:FromValue(a) end, function(x: any, a, b) return x:FromValue(a, b) end }
C["Enums:GetEnums"] = { "Enums", function(x: any) return x:GetEnums() end, function(x: any, a) return x:GetEnums(a) end, function(x: any, a, b) return x:GetEnums(a, b) end }
C["DT:ToIsoDate"] = { "DT", function(x: any) return x:ToIsoDate() end, function(x: any, a) return x:ToIsoDate(a) end, function(x: any, a, b) return x:ToIsoDate(a, b) end }
C["DT:ToUniversalTime"] = { "DT", function(x: any) return x:ToUniversalTime() end, function(x: any, a) return x:ToUniversalTime(a) end, function(x: any, a, b) return x:ToUniversalTime(a, b) end }
C["DT:ToLocalTime"] = { "DT", function(x: any) return x:ToLocalTime() end, function(x: any, a) return x:ToLocalTime(a) end, function(x: any, a, b) return x:ToLocalTime(a, b) end }
C["DT:FormatUniversalTime"] = { "DT", function(x: any) return x:FormatUniversalTime() end, function(x: any, a) return x:FormatUniversalTime(a) end, function(x: any, a, b) return x:FormatUniversalTime(a, b) end }
C["RP:AddToFilter"] = { "RP", function(x: any) return x:AddToFilter() end, function(x: any, a) return x:AddToFilter(a) end, function(x: any, a, b) return x:AddToFilter(a, b) end }
C["OP:AddToFilter"] = { "OP", function(x: any) return x:AddToFilter() end, function(x: any, a) return x:AddToFilter(a) end, function(x: any, a, b) return x:AddToFilter(a, b) end }
C["Rand:NextInteger"] = { "Rand", function(x: any) return x:NextInteger() end, function(x: any, a) return x:NextInteger(a) end, function(x: any, a, b) return x:NextInteger(a, b) end }
C["Rand:NextNumber"] = { "Rand", function(x: any) return x:NextNumber() end, function(x: any, a) return x:NextNumber(a) end, function(x: any, a, b) return x:NextNumber(a, b) end }
C["Rand:NextUnitVector"] = { "Rand", function(x: any) return x:NextUnitVector() end, function(x: any, a) return x:NextUnitVector(a) end, function(x: any, a, b) return x:NextUnitVector(a, b) end }
C["Rand:Shuffle"] = { "Rand", function(x: any) return x:Shuffle() end, function(x: any, a) return x:Shuffle(a) end, function(x: any, a, b) return x:Shuffle(a, b) end }
C["Rand:Clone"] = { "Rand", function(x: any) return x:Clone() end, function(x: any, a) return x:Clone(a) end, function(x: any, a, b) return x:Clone(a, b) end }
local byName = {} for _, x in S do byName[x[1]] = x[2] end
local keys = {} for k in C do table.insert(keys, k) end table.sort(keys)
table.insert(args, { "V3str", Vector3.zero, "x" }) table.insert(args, { "V3nil3", Vector3.zero, false }) table.insert(args, { "CFs", CFrame.identity, "0.5" }) table.insert(args, { "bool", true }) table.insert(args, { "Inst", workspace }) table.insert(args, { "fn", print }) table.insert(args, { "V2s", Vector2.zero, {} }) table.insert(args, { "UD", UDim.new() }) table.insert(args, { "BC", BrickColor.new(1) }) table.insert(args, { "nstr", "3", "4" })
for i, k in keys do
	local c, s = C[k], {}
	for _, a in args do
		local n = if a[1] == "none" then 0 elseif a[3] ~= nil then 2 else 1
		local r = try(function()
			local v = table.pack(if n == 0 then c[2](byName[c[1]]) elseif n == 1 then c[3](byName[c[1]], a[2]) else c[4](byName[c[1]], a[2], a[3]))
			if type(v[1]) == "table" and #v[1] > 20 then return `table {#v[1]}` end
			return table.unpack(v, 1, v.n)
		end)
		if #r > 300 then r = `long {#r}` end
		table.insert(s, a[1] .. ":" .. r)
	end
	P("nc " .. k, table.concat(s, " ; "))
	if i % 10 == 0 then task.wait() end
end
-- Whether the message carries a position.
local function pos(name, fn) local _, e = pcall(fn) P("pos " .. name, (tostring(e):gsub("^[%w%.]*:%d+:", "POS"))) end
pos("dot", function() return (Vector3.one :: any):Dot(5) end) pos("dotf", function() return (Vector3.one :: any).Dot(Vector3.one, 5) end)
pos("v2dot", function() return (Vector2.one :: any):Dot(5) end) pos("cfpoint", function() return (CFrame.identity :: any):PointToWorldSpace(5) end)
pos("angle", function() return (CFrame.identity :: any):AngleBetween() end) pos("euler", function() return (CFrame.identity :: any):ToEulerAngles(5) end)
pos("filter", function() return RaycastParams.new():AddToFilter(5 :: any) end) pos("newaxes", function() return (Axes :: any).new(Enum.Material.Wood) end)
pos("color", function() return (Color3 :: any).new("x") end) pos("fromHex", function() return (Color3 :: any).fromHex("zz") end)
pos("region", function() return (Region3 :: any).new(5) end) pos("tweeninfo", function() return (TweenInfo :: any).new("x") end)
pos("font", function() return (Font :: any).new(5, 5) end) pos("fontname", function() return (Font :: any).fromName("a b") end) pos("fontid", function() return (Font :: any).fromId(-1) end)
pos("seq", function() return (NumberSequence :: any).new("x") end) pos("pp", function() return (PhysicalProperties :: any).new(Enum.Axis.X) end) pos("pw", function() return (PathWaypoint :: any).new(nil) end)
pos("palette", function() return (BrickColor :: any).palette("x") end) pos("palette2", function() return (BrickColor :: any).palette(500) end) pos("bc", function() return (BrickColor :: any).new({}) end)
pos("angles", function() return (CFrame :: any).Angles("x") end) pos("cfnew", function() return (CFrame :: any).new("x") end) pos("fromAxis", function() return (Vector3 :: any).fromAxis("x") end)
pos("c3mul", function() return (Color3.new() :: any) * Vector2.one end) pos("c3cf", function() return (Color3.new() :: any) * CFrame.identity end) pos("v3nope", function() (Vector3.one :: any).Nope = 1 end) pos("ixnum", function() return (Vector3.one :: any)[1] end)
pos("ixnumv2", function() return (Vector2.one :: any)[1] end) pos("div0", function() return Vector2int16.new(1, 1) / Vector2int16.new(0, 0) end) pos("dt", function() return (DateTime :: any).fromUnixTimestamp("x") end) pos("rnd", function() return (Random :: any).new("x") end)
pos("rndint", function() return (Random.new(1) :: any):NextInteger() end) pos("shufnil", function() return (Random.new(1) :: any):Shuffle({ 1, nil, 3 }) end) pos("shuf", function() return (Random.new(1) :: any):Shuffle() end) pos("fromname", function() return (Enum.Material :: any):FromName() end)
-- Texts of odd numbers and long decimals.
for _, n in { 0 / 0, math.huge, -math.huge, 1e30, 1e22, 1e15, 123456789, 16777217, 0.1, 1 / 3, 1e-5, 1e-10, -0.0, 1e7, 12345.678 } do
	local s = {}
	for name, fn in { V3 = function() return Vector3.new(n, 1, n) end, V2 = function() return Vector2.new(n, 1) end, UD = function() return UDim.new(n, 0) end, UD2 = function() return UDim2.new(n, 5, 0, 0) end, C3 = function() return Color3.new(n, 0, 0) end, CF = function() return CFrame.new(n, 0, 0) end, Rect = function() return Rect.new(n, 0, 0, 0) end, NR = function() return NumberRange.new(n) end, NS = function() return NumberSequence.new(n) end, Ray = function() return Ray.new(Vector3.new(n, 0, 0), Vector3.zero) end, TI = function() return TweenInfo.new(n) end, PP = function() return PhysicalProperties.new(n, 0, 0) end, R3 = function() return Region3.new(Vector3.new(0, 0, 0), Vector3.new(n, 0, 0)) end, num = function() return n end, udo = function() return UDim.new(0, n) end, v3i = function() return Vector3int16.new(n, 0, 0) end } do table.insert(s, name .. ":" .. try(function() return tostring(fn()) end)) end
	table.sort(s) P("txt " .. tostring(n), table.concat(s, " ; "))
end
