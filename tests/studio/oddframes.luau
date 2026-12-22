local function F(...) local r = table.pack(...) local s = {} for i = 1, r.n do local v = r[i]
	if typeof(v) == "CFrame" then for _, x in { v:GetComponents() } do table.insert(s, string.format("%.9g", x)) end
	elseif typeof(v) == "Vector3" then for _, x in { v.X, v.Y, v.Z } do table.insert(s, string.format("%.9g", x)) end
	elseif typeof(v) == "Vector2" then for _, x in { v.X, v.Y } do table.insert(s, string.format("%.9g", x)) end
	elseif typeof(v) == "Color3" then for _, x in { v.R, v.G, v.B } do table.insert(s, string.format("%.9g", x)) end
	elseif typeof(v) == "UDim2" then for _, x in { v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset } do table.insert(s, string.format("%.9g", x)) end
	elseif type(v) == "number" then table.insert(s, string.format("%.17g", v)) else table.insert(s, tostring(v)) end end return table.concat(s, " ") end
local rng = Random.new(77)
local function row(name, count, fn) local s = {} for i = 1, count do local ok, r = pcall(function() return F(fn(i)) end) table.insert(s, ok and r or "ERR " .. tostring(r)) end P(name, table.concat(s, " ; ")) task.wait() end
local nan, inf = 0 / 0, math.huge
local v3 = Vector3.new
row("new2 vertical", 40, function(i) local a = i * 0.01 return CFrame.new(v3(), v3(math.sin(a), math.cos(a), 0)) end)
row("new2 vertical down", 40, function(i) local a = i * 0.01 return CFrame.new(v3(), v3(0, -math.cos(a), math.sin(a))) end)
row("lookAt vertical", 40, function(i) local a = 10 ^ (-i / 4) return CFrame.lookAt(v3(), v3(math.sin(a), math.cos(a), 0)) end)
row("lookAt up near", 40, function(i) local a = 10 ^ (-i / 4) return CFrame.lookAt(v3(), v3(math.cos(a), math.sin(a), 0), Vector3.xAxis) end)
local looks = { { v3(), v3() }, { v3(1, 2, 3), v3(1, 2, 3) }, { v3(), v3(0, 1, 0) }, { v3(), v3(0, -1, 0) }, { v3(), v3(0, 0, 1) }, { v3(), v3(0, 0, -1) }, { v3(), v3(1, 0, 0) }, { v3(), v3(-1, 0, 0) }, { v3(), v3(0, 5, 0) }, { v3(), v3(nan, 0, 0) }, { v3(), v3(inf, 0, 0) }, { v3(), v3(1e-20, 0, 0) }, { v3(), v3(1e20, 0, 0) }, { v3(), v3(1e-10, 0, 0) }, { v3(), v3(0, 0, 1e-5) }, { v3(), v3(1e-5, 1, 0) } }
row("new2 odd", #looks, function(i) return CFrame.new(looks[i][1], looks[i][2]) end)
row("lookAt odd", #looks, function(i) return CFrame.lookAt(looks[i][1], looks[i][2]) end)
row("lookAlong odd", #looks, function(i) return CFrame.lookAlong(looks[i][1], looks[i][2]) end)
row("lookAt odd up", #looks, function(i) return CFrame.lookAt(v3(), v3(1, 2, 3), looks[i][2]) end)
row("lookAt odd up2", #looks, function(i) return CFrame.lookAt(v3(), looks[i][2], v3(1, 0, 0)) end)
row("lookAlong odd up", #looks, function(i) return CFrame.lookAlong(v3(), v3(0, 0, 2), looks[i][2]) end)
local pairs_ = { { v3(1, 0, 0), v3(-1, 0, 0) }, { v3(0, 1, 0), v3(0, -1, 0) }, { v3(0, 0, 1), v3(0, 0, -1) }, { v3(1, 2, 3), v3(-1, -2, -3) }, { v3(1, 2, 3), v3(-2, -4, -6) }, { v3(1, 0, 0), v3(1, 0, 0) }, { v3(), v3(1, 0, 0) }, { v3(1, 0, 0), v3() }, { v3(1, 0, 0), v3(-1, 1e-3, 0) }, { v3(1, 0, 0), v3(-1, 1e-4, 0) }, { v3(1, 0, 0), v3(-1, 1e-5, 0) }, { v3(3, 1, 0), v3(-3, -1, 1e-3) }, { v3(1e-10, 0, 0), v3(0, 1, 0) }, { v3(1e20, 0, 0), v3(0, 1, 0) }, { v3(nan, 0, 0), v3(0, 1, 0) }, { v3(0, 3, 1), v3(0, -3, -1) }, { v3(3, 0, 1), v3(-3, 0, -1) }, { v3(3, 1, 0), v3(-3, -1, 0) }, { v3(0.1, 3, 1), v3(-0.1, -3, -1) } }
row("between odd", #pairs_, function(i) return CFrame.fromRotationBetweenVectors(pairs_[i][1], pairs_[i][2]) end)
local base = CFrame.Angles(0.3, 0.7, -1.1)
row("lerp small", 48, function(i) return base:Lerp(base * CFrame.Angles(0.01 * i, 0, 0), 0.3) end)
row("lerp axis", 48, function(i) return CFrame.identity:Lerp(CFrame.Angles(0.01 * i, 0, 0), 0.3) end)
row("lerp big", 40, function(i) return CFrame.identity:Lerp(CFrame.Angles(math.pi - 0.1 + i * 0.005, 0, 0), 0.25) end)
row("lerp ends", 6, function(i) return base:Lerp(CFrame.new(1, 2, 3) * base:Inverse(), ({ 0, 1, -1, 2, nan, inf })[i]) end)
row("lerp half turn", 6, function(i) return CFrame.identity:Lerp(({ CFrame.Angles(math.pi, 0, 0), CFrame.Angles(0, math.pi, 0), CFrame.Angles(0, 0, math.pi), CFrame.fromAxisAngle(v3(1, 1, 0), math.pi), CFrame.fromAxisAngle(v3(1, 2, 3), math.pi), CFrame.fromAxisAngle(v3(-1, 2, -3), math.pi) })[i], 0.5) end)
local skew = CFrame.new(1, 2, 3, 2, 0.5, 0, 0, 1, 0.25, 0.1, 0, 3)
local flip = CFrame.new(1, 2, 3, -1, 0, 0, 0, 1, 0, 0, 0, 1)
local flat = CFrame.new(1, 2, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0)
local thin = CFrame.new(1, 2, 3, 1, 1, 0, 0, 0, 0, 0, 0, 1)
local bad = CFrame.new(nan, 2, 3, nan, 1, 0, 0, 0, 0, 0, 0, 1)
local odd = { skew, flip, flat, thin, bad, CFrame.Angles(math.pi, 0, 0), CFrame.Angles(0, math.pi, 0), CFrame.Angles(0, 0, math.pi), CFrame.Angles(math.pi / 2, 0, 0), CFrame.identity, CFrame.fromAxisAngle(v3(1, 2, 3), math.pi), CFrame.fromAxisAngle(v3(-1, 2, -3), math.pi), CFrame.fromAxisAngle(v3(1, 2, 3), 3.1415), CFrame.fromAxisAngle(v3(1, 2, 3), 3.14), CFrame.fromAxisAngle(v3(1, 2, 3), 1e-3), CFrame.fromAxisAngle(v3(1, 2, 3), 1e-4), CFrame.fromAxisAngle(v3(1, 2, 3), 1e-5), CFrame.fromAxisAngle(v3(1, 2, 3), 3.1), CFrame.fromAxisAngle(v3(1, 2, 3), 3.141) }
local p = v3(3, -2, 5)
row("odd inverse", #odd, function(i) return odd[i]:Inverse() end)
row("odd toobject", #odd, function(i) return odd[i]:ToObjectSpace(skew) end)
row("odd toworld", #odd, function(i) return odd[i]:ToWorldSpace(skew) end)
row("odd ptobject", #odd, function(i) return odd[i]:PointToObjectSpace(p), odd[i]:VectorToObjectSpace(p), odd[i]:VectorToWorldSpace(p), odd[i] * p end)
row("odd ortho", #odd, function(i) return odd[i]:Orthonormalize() end)
row("odd axisangle", #odd, function(i) return odd[i]:ToAxisAngle() end)
row("odd euler", #odd, function(i) return odd[i]:ToEulerAnglesXYZ() end)
row("odd yxz", #odd, function(i) return odd[i]:ToEulerAnglesYXZ() end)
row("odd angle", #odd, function(i) return odd[i]:AngleBetween(CFrame.identity) end)
row("odd angle self", #odd, function(i) return odd[i]:AngleBetween(odd[i]) end)
row("odd lerp", #odd, function(i) return odd[i]:Lerp(base, 0.3) end)
row("odd lerp to", #odd, function(i) return base:Lerp(odd[i], 0.3) end)
for _, o in Enum.RotationOrder:GetEnumItems() do row("gimbal " .. o.Name, 24, function(i) local d = ({ 0, 1e-2, 1e-3, 5e-4, 2e-4, 1e-4 })[(i - 1) % 6 + 1] local s = i > 12 and -1 or 1 local e = (i - 1) // 6 % 2 local q = s * (math.pi / 2 - d) local mid = string.sub(o.Name, 2, 2) return CFrame.fromEulerAngles(mid == "X" and q or 0.3, mid == "Y" and q or -0.4, mid == "Z" and q or 0.5 * e, o):ToEulerAngles(o) end) end
row("quat odd", 7, function(i) return CFrame.new(0, 0, 0, unpack(({ { 0, 0, 0, 0 }, { 0, 0, 0, 2 }, { 1e-20, 0, 0, 0 }, { 1e-10, 0, 0, 0 }, { nan, 0, 0, 1 }, { inf, 0, 0, 1 }, { 1e20, 0, 0, 0 } })[i])) end)
row("matrix odd", 8, function(i) return CFrame.fromMatrix(v3(), unpack(({ { v3(1, 0, 0), v3(1, 0, 0) }, { v3(2, 0, 0), v3(0, 3, 0) }, { v3(), v3() }, { v3(1, 1, 0), v3(0, 1, 1) }, { v3(1, 2, 3), v3(4, 5, 6) }, { v3(2, 0, 0), v3(0, 3, 0), v3(0, 0, 4) }, { v3(1e-10, 0, 0), v3(0, 1, 0) }, { v3(nan, 0, 0), v3(0, 1, 0) } })[i])) end)
row("axis odd", 6, function(i) return CFrame.fromAxisAngle(({ v3(), v3(1e-10, 0, 0), v3(1e-4, 0, 0), v3(nan, 0, 0), v3(2, 0, 0), v3(inf, 0, 0) })[i], 1) end)
row("ray odd", 8, function(i) local r = Ray.new(v3(1, 2, 3), ({ v3(), v3(1e-10, 0, 0), v3(5, 0, 0), v3(-5, 0, 0), v3(nan, 0, 0), v3(1, 1, 1), v3(0, 0, 1e20), v3(-1, -1, -1) })[i]) return r.Unit.Direction, r:ClosestPoint(p), r:Distance(p) end)
row("hsv odd", 16, function(i) return Color3.new(unpack(({ { 0, 0, 0 }, { 1, 1, 1 }, { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 }, { 1, 1, 0 }, { 0, 1, 1 }, { 1, 0, 1 }, { 1, 0, 0.01 }, { 1, 0.01, 0 }, { 2, 0, 0 }, { -1, 0, 0 }, { 0.5, 0.5, 0.2 }, { 0.5, 0.2, 0.5 }, { 0.2, 0.5, 0.5 }, { nan, 0, 0 } })[i])):ToHSV() end)
row("hsv red", 40, function(i) return Color3.new(0.9, 0.1 + i * 0.01, 0.2):ToHSV() end)
row("hsv green", 40, function(i) return Color3.new(0.1 + i * 0.01, 0.9, 0.2):ToHSV() end)
row("hsv blue", 40, function(i) return Color3.new(0.1 + i * 0.01, 0.2, 0.9):ToHSV() end)
row("v3 lerp ends", 6, function(i) return v3(1, 2, 3):Lerp(v3(4, 5, 7), ({ 0, 1, -1, 2, nan, inf })[i]) end)
row("angle odd", 8, function(i) local q = ({ v3(), v3(1, 0, 0), v3(-1, 0, 0), v3(nan, 0, 0), v3(1e-20, 1e-20, 0), v3(1e20, 0, 0), v3(1, 1e-4, 0), v3(-1, 1e-4, 0) })[i] return q:Angle(v3(1, 0, 0)), q:Angle(v3(1, 0, 0), v3(0, 0, 1)), q:Angle(v3(1, 0, 0), v3(0, 0, -1)), Vector2.new(q.X, q.Y):Angle(Vector2.new(1, 0)), Vector2.new(q.X, q.Y):Angle(Vector2.new(1, 0), true) end)
row("unit odd", 8, function(i) return ({ v3(), v3(1e-10, 0, 0), v3(1e-20, 0, 0), v3(1e20, 0, 0), v3(inf, 0, 0), v3(nan, 0, 0), v3(1e-25, 1e-25, 0), v3(3, 4, 0) })[i].Unit, Vector2.new(({ 0, 1e-10, 1e-20, 1e20, inf, nan, 1e-25, 3 })[i], 0).Unit end)
