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
	{ "RP", RaycastParams.new() }, { "OP", OverlapParams.new() }, { "Inst", workspace },
}
local ops = {
	["+"] = function(a, b) return a + b end, ["-"] = function(a, b) return a - b end, ["*"] = function(a, b) return a * b end,
	["/"] = function(a, b) return a / b end, ["//"] = function(a, b) return a // b end, ["%"] = function(a, b) return a % b end,
	["^"] = function(a, b) return a ^ b end, [".."] = function(a, b) return a .. b end, ["<"] = function(a, b) return a < b end,
	["<="] = function(a, b) return a <= b end,
}
local names = {} for k in ops do table.insert(names, k) end table.sort(names)
for _, x in S do
	for _, o in names do
		local s = {}
		for _, y in S do table.insert(s, y[1] .. ":" .. try(ops[o], x[2], y[2])) end
		P("op " .. x[1] .. " " .. o, table.concat(s, " ; "))
	end
	P("un " .. x[1], "-", try(function() return -x[2] end), "#", try(function() return #x[2] end), "call", try(function() return x[2]() end), "str", try(tostring, x[2]), "num", try(tonumber, x[2]))
	P("ix " .. x[1], try(function() return x[2].Nope end), try(function() return x[2][1] end), try(function() x[2].Nope = 1 end), try(function() return x[2]:Nope() end), try(function() for k in x[2] do return k end end))
	task.wait()
end
-- Members, with good and bad arguments.
local M = {
	V3 = "X Y Z x y z Magnitude magnitude Unit unit Abs Ceil Floor Sign Cross Dot Angle FuzzyEq Lerp Max Min isClose lerp",
	V2 = "X Y x y Magnitude Unit Abs Ceil Floor Sign Cross Dot Angle FuzzyEq Lerp Max Min lerp",
	V3i = "X Y Z x", V2i = "X Y x",
	CF = "Position Rotation X Y Z x p LookVector RightVector UpVector XVector YVector ZVector lookVector Inverse Lerp Orthonormalize ToWorldSpace ToObjectSpace PointToWorldSpace PointToObjectSpace VectorToWorldSpace VectorToObjectSpace GetComponents components ToEulerAnglesXYZ ToEulerAnglesYXZ ToEulerAngles ToOrientation ToAxisAngle FuzzyEq inverse lerp AngleBetween",
	C3 = "R G B r g b Lerp ToHSV ToHex lerp toHSV",
	BC = "Number number r g b R Name name Color color",
	UD = "Scale Offset scale", UD2 = "X Y Width Height Lerp lerp x", Rect = "Min Max Width Height min",
	Ray = "Origin Direction Unit unit ClosestPoint Distance origin", Reg = "CFrame Size ExpandToGrid cframe", Reg16 = "Min Max",
	NR = "Min Max min", NS = "Keypoints keypoints", CS = "Keypoints", NSK = "Time Value Envelope", CSK = "Time Value",
	PP = "Density Friction Elasticity FrictionWeight ElasticityWeight AcousticAbsorption", Enum = "Name Value EnumType IsA name",
	ET = "GetEnumItems FromName FromValue Wood", Enums = "GetEnums FromName Material", Font = "Family Weight Style Bold",
	TI = "Time EasingStyle EasingDirection RepeatCount Reverses DelayTime", DT = "UnixTimestamp UnixTimestampMillis ToIsoDate ToUniversalTime ToLocalTime FormatUniversalTime",
	Axes = "X Y Z Top Bottom Left Right Back Front", Faces = "Top Bottom Left Right Back Front X", PW = "Position Action Label",
	RP = "FilterDescendantsInstances FilterType IgnoreWater CollisionGroup RespectCanCollide BruteForceAllSlow AddToFilter Nope",
	OP = "FilterDescendantsInstances FilterType MaxParts CollisionGroup RespectCanCollide Tolerance BruteForceAllSlow AddToFilter Nope",
}
local args = { { "none" }, { "nil", nil }, { "num", 0.5 }, { "V3", Vector3.new(0, 0, 1) }, { "V3n", Vector3.new(0, 1, 0), 0.5 }, { "V2", Vector2.new(0, 1) }, { "V2n", Vector2.new(0, 1), 0.25 },
	{ "CF", CFrame.new(5, 5, 5) }, { "CFn", CFrame.new(5, 5, 5) * CFrame.Angles(0, 1, 0), 0.5 }, { "C3n", Color3.new(1, 1, 1), 0.5 }, { "UD2n", UDim2.new(1, 0, 1, 100), 0.5 }, { "str", "Wood" }, { "2n", 1, 10 }, { "2r", 10, 1 }, { "tbl", { 1, 2, 3 } }, { "ord", Enum.RotationOrder.ZYX }, { "V3V3", Vector3.new(0, 1, 0), Vector3.new(1, 0, 0) } }
for _, x in S do
	if M[x[1]] then
		for name in M[x[1]]:gmatch("%S+") do
			local ok, m = pcall(function() return (x[2] :: any)[name] end)
			if not ok then P("m " .. x[1] .. "." .. name, "!" .. (tostring(m):gsub("^[%w%.]*:%d+: ", "")))
			elseif type(m) ~= "function" then
				local v = if type(m) == "table" then `table {#m}` else show(m)
				P("m " .. x[1] .. "." .. name, v, try(function() (x[2] :: any)[name] = m end))
			else
				local s = {}
				for _, a in args do
					local n = if a[1] == "none" then 0 elseif a[3] ~= nil then 3 else 2
					local r = try(function()
						if n == 0 then return m(x[2]) end
						local v = table.pack(m(x[2], table.unpack(a, 2, n)))
						if type(v[1]) == "table" and #v[1] > 20 then return `table {#v[1]}` end
						return table.unpack(v, 1, v.n)
					end)
					if #r > 400 then r = `long {#r}` end
					table.insert(s, a[1] .. ":" .. r)
				end
				P("m " .. x[1] .. ":" .. name, table.concat(s, " ; "), try(m), try(m, 5))
			end
		end
		task.wait()
	end
end
-- Constructors.
local G = { Vector3 = Vector3, Vector2 = Vector2, Vector3int16 = Vector3int16, Vector2int16 = Vector2int16, CFrame = CFrame, Color3 = Color3, BrickColor = BrickColor, UDim = UDim, UDim2 = UDim2, Rect = Rect, Ray = Ray, Region3 = Region3, Region3int16 = Region3int16, NumberRange = NumberRange, NumberSequence = NumberSequence, ColorSequence = ColorSequence, NumberSequenceKeypoint = NumberSequenceKeypoint, ColorSequenceKeypoint = ColorSequenceKeypoint, PhysicalProperties = PhysicalProperties, Font = Font, TweenInfo = TweenInfo, DateTime = DateTime, Axes = Axes, Faces = Faces, PathWaypoint = PathWaypoint, Random = Random }
local v3, v2 = Vector3.new(1, 2, 3), Vector2.new(3, 4)
local A = { { "none", 0 }, { "nil", 1, nil }, { "1", 1, 1 }, { "1.5", 1, 1.5 }, { "12", 2, 1, 2 }, { "21", 2, 2, 1 }, { "123", 3, 1, 2, 3 }, { "1234", 4, 1, 2, 3, 4 }, { "7n", 7, 1, 2, 3, 0, 0, 0, 1 }, { "8n", 8, 1, 2, 3, 0, 0, 0, 1, 9 }, { "12n", 12, 1, 2, 3, 1, 0, 0, 0, 1, 0, 0, 0, 1 }, { "str", 1, "x" }, { "nstr", 1, "7" }, { "red", 1, "Bright red" }, { "hex", 1, "#ff8000" }, { "hex3", 1, "f80" }, { "V3", 1, v3 }, { "V3V3", 2, v3, Vector3.new(4, 9, -2) }, { "V3V3V3", 3, v3, Vector3.new(4, 9, -2), Vector3.new(0, 1, 0) }, { "V3n", 2, v3, 2 }, { "V2V2", 2, v2, Vector2.new(9, 1) }, { "C3", 1, Color3.new(1, 0, 0) }, { "C3C3", 2, Color3.new(1, 0, 0), Color3.new(0, 1, 0) }, { "tbl", 1, {} }, { "tbl1", 1, { 1 } }, { "UD", 2, UDim.new(1, 2), UDim.new(3, 4) }, { "mat", 1, Enum.Material.Wood }, { "axis", 1, Enum.Axis.X }, { "top", 1, Enum.NormalId.Top }, { "bool", 1, true }, { "V3s", 3, v3, Enum.PathWaypointAction.Jump, "L" }, { "nan", 1, 0 / 0 }, { "inf", 1, math.huge }, { "neg", 1, -1 }, { "1s2", 3, 1, "2", 3 }, { "1nil3", 3, 1, nil, 3 }, { "V3iV3i", 2, Vector3int16.new(1, 2, 3), Vector3int16.new(4, 5, 6) }, { "big", 1, 70000 } }
local gn = {} for k in G do table.insert(gn, k) end table.sort(gn)
for _, g in gn do
	local fns = {} for k in G[g] :: any do table.insert(fns, k) end table.sort(fns)
	P("lib " .. g, table.concat(fns, " "))
	for _, f in fns do
		local fn = (G[g] :: any)[f]
		if type(fn) ~= "function" then P("lib " .. g .. "." .. f, show(fn)) continue end
		if f == "now" or f == "random" then continue end
		local s = {}
		for _, a in A do table.insert(s, a[1] .. ":" .. try(fn, table.unpack(a, 3, 2 + a[2]))) end
		P("new " .. g .. "." .. f, table.concat(s, " ; "))
	end
	task.wait()
end
