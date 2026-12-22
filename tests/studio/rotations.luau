-- Datatype arithmetic in full precision.
local function F(...) local r = table.pack(...) local s = {} for i = 1, r.n do local v = r[i]
	if typeof(v) == "CFrame" then for _, x in { v:GetComponents() } do table.insert(s, string.format("%.9g", x)) end
	elseif typeof(v) == "Vector3" then for _, x in { v.X, v.Y, v.Z } do table.insert(s, string.format("%.9g", x)) end
	elseif typeof(v) == "Vector2" then for _, x in { v.X, v.Y } do table.insert(s, string.format("%.9g", x)) end
	elseif typeof(v) == "Color3" then for _, x in { v.R, v.G, v.B } do table.insert(s, string.format("%.9g", x)) end
	elseif typeof(v) == "UDim2" then for _, x in { v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset } do table.insert(s, string.format("%.9g", x)) end
	elseif type(v) == "number" then table.insert(s, string.format("%.17g", v)) else table.insert(s, tostring(v)) end end return table.concat(s, " ") end
local rng = Random.new(77)
local function N(a) return rng:NextNumber(-a, a) end
local angles = { { 0.1, 0.2, 0.3 }, { math.pi / 2, 0, 0 }, { 0, math.pi / 2, 0 }, { 0, 0, math.pi / 2 }, { math.pi, 0, 0 }, { 0, math.pi, 0 }, { 1, 2, 3 }, { -2, 0.5, 4 } }
for _ = 1, 24 do table.insert(angles, { N(4), N(4), N(4) }) end
local function row(name, count, fn) local s = {} for i = 1, count do table.insert(s, F(fn(i))) end P(name, table.concat(s, " ; ")) task.wait() end
local A, B, V, W, X = {}, {}, {}, {}, {}
for i = 1, 32 do V[i] = Vector3.new(N(20), N(20), N(20)) W[i] = Vector3.new(N(3), N(3), N(3)) X[i] = rng:NextNumber() end
for _, o in Enum.RotationOrder:GetEnumItems() do row("order " .. o.Name, 32, function(i) local a = angles[i] return CFrame.fromEulerAngles(a[1], a[2], a[3], o) end) end
for i = 1, 32 do local a = angles[i] A[i] = CFrame.new(V[i]) * CFrame.Angles(a[1], a[2], a[3]) local b = angles[33 - i] B[i] = CFrame.Angles(b[1], b[2], b[3]) + W[i] end
local function each(name, fn) row(name, 32, fn) end
each("Angles", function(i) local a = angles[i] return CFrame.Angles(a[1], a[2], a[3]) end)
each("YXZ", function(i) local a = angles[i] return CFrame.fromEulerAnglesYXZ(a[1], a[2], a[3]) end)
each("fromOrientation", function(i) local a = angles[i] return CFrame.fromOrientation(a[1], a[2], a[3]) end)
each("axisangle", function(i) return CFrame.fromAxisAngle(W[i], angles[i][1]) end)
each("axisangle unit", function(i) return CFrame.fromAxisAngle(W[i].Unit, angles[i][1]) end)
each("quat", function(i) return CFrame.new(0, 0, 0, W[i].X, W[i].Y, W[i].Z, X[i]) end)
each("lookAt", function(i) return CFrame.lookAt(V[i], W[i]) end)
each("lookAt up", function(i) return CFrame.lookAt(V[i], W[i], V[33 - i]) end)
each("lookAlong", function(i) return CFrame.lookAlong(V[i], W[i]) end)
each("new2", function(i) return CFrame.new(V[i], W[i]) end)
each("fromMatrix3", function(i) return CFrame.fromMatrix(V[i], A[i].XVector, A[i].YVector) end)
each("between", function(i) return CFrame.fromRotationBetweenVectors(V[i], W[i]) end)
each("inverse", function(i) return A[i]:Inverse() end)
each("mul", function(i) return A[i] * B[i] end)
each("mulv", function(i) return A[i] * W[i] end)
each("add", function(i) return A[i] + W[i], A[i] - W[i] end)
each("toworld", function(i) return A[i]:ToWorldSpace(B[i]) end)
each("toobject", function(i) return A[i]:ToObjectSpace(B[i]) end)
each("ptworld", function(i) return A[i]:PointToWorldSpace(W[i]) end)
each("ptobject", function(i) return A[i]:PointToObjectSpace(W[i]) end)
each("vtworld", function(i) return A[i]:VectorToWorldSpace(W[i]) end)
each("vtobject", function(i) return A[i]:VectorToObjectSpace(W[i]) end)
each("cflerp", function(i) return A[i]:Lerp(B[i], X[i]) end)
each("cflerp half", function(i) return A[i]:Lerp(B[i], 0.5) end)
each("cflerp near", function(i) return A[i]:Lerp(A[i] * CFrame.Angles(0.001 * i, 0, 0.0005), X[i]) end)
each("cflerp out", function(i) return A[i]:Lerp(B[i], 1.5) end)
each("ortho", function(i) return (A[i] * B[i]):Orthonormalize() end)
each("ortho skew", function(i) return CFrame.new(0, 0, 0, 1, X[i], 0, 0, 1, X[33 - i], 0.2, 0, 1):Orthonormalize() end)
each("eulerXYZ", function(i) return A[i]:ToEulerAnglesXYZ() end)
each("eulerYXZ", function(i) return A[i]:ToEulerAnglesYXZ() end)
for _, o in Enum.RotationOrder:GetEnumItems() do each("to " .. o.Name, function(i) return A[i]:ToEulerAngles(o) end) end
each("orientation", function(i) return A[i]:ToOrientation() end)
each("toaxisangle", function(i) return A[i]:ToAxisAngle() end)
each("anglebetween", function(i) return A[i]:AngleBetween(B[i]) end)
each("look", function(i) return A[i].LookVector, A[i].RightVector, A[i].UpVector end)
each("v3 unit", function(i) return V[i].Unit, V[i].Magnitude end)
each("v3 dot", function(i) return V[i]:Dot(W[i]), V[i]:Cross(W[i]) end)
each("v3 angle", function(i) return V[i]:Angle(W[i]), V[i]:Angle(W[i], Vector3.yAxis) end)
each("v3 lerp", function(i) return V[i]:Lerp(W[i], X[i]) end)
each("v3 arith", function(i) return V[i] + W[i], V[i] - W[i], V[i] * W[i], V[i] / W[i], V[i] // W[i], V[i] * X[i], V[i] / X[i] end)
each("v3 round", function(i) return V[i]:Floor(), V[i]:Ceil(), V[i]:Abs(), V[i]:Sign(), V[i]:Max(W[i]), V[i]:Min(W[i]) end)
local function v2(v) return Vector2.new(v.X, v.Y) end
each("v2 unit", function(i) return v2(V[i]).Unit, v2(V[i]).Magnitude end)
each("v2 dot", function(i) return v2(V[i]):Dot(v2(W[i])), v2(V[i]):Cross(v2(W[i])) end)
each("v2 angle", function(i) return v2(V[i]):Angle(v2(W[i])), v2(V[i]):Angle(v2(W[i]), true) end)
each("v2 lerp", function(i) return v2(V[i]):Lerp(v2(W[i]), X[i]) end)
each("v2 arith", function(i) local a, b = v2(V[i]), v2(W[i]) return a + b, a - b, a * b, a / b, a // b, a * X[i], a / X[i] end)
local C = {} for i = 1, 32 do C[i] = Color3.new(X[i], X[33 - i], X[(i * 7) % 32 + 1]) end
each("c3 hsv", function(i) return C[i]:ToHSV() end)
each("c3 fromhsv", function(i) return Color3.fromHSV(X[i], X[33 - i], X[(i * 7) % 32 + 1]) end)
each("c3 lerp", function(i) return C[i]:Lerp(C[33 - i], X[i]) end)
each("c3 rgb", function(i) return Color3.fromRGB(i * 8 - 1, i * 5, 255 - i), Color3.fromRGB(X[i] * 255, 1.5, 300) end)
each("c3 hex", function(i) return C[i]:ToHex() end)
each("c3 brick", function(i) return BrickColor.new(C[i]).Name, BrickColor.new(C[i]).Color end)
each("ud2 lerp", function(i) return UDim2.new(X[i], i * 7, X[33 - i], -i * 3):Lerp(UDim2.new(X[(i * 5) % 32 + 1], -i * 11, 1, i * 13), X[i]) end)
each("ud arith", function(i) local a, b = UDim2.new(X[i], i * 7, X[33 - i], -i * 3), UDim2.new(X[(i * 5) % 32 + 1], -i * 11, 1, i * 13) return a + b, a - b, -a end)
each("ray", function(i) local r = Ray.new(V[i], W[i]) return r.Unit.Direction, r:ClosestPoint(V[33 - i]), r:Distance(V[33 - i]) end)
each("region", function(i) local r = Region3.new(V[i], W[i]) return r.CFrame.Position, r.Size, r:ExpandToGrid(4).CFrame.Position, r:ExpandToGrid(4).Size end)
each("math", function(i) return math.sin(V[i].X), math.cos(V[i].Y), math.tan(W[i].Z), math.exp(W[i].X), math.log(X[i]), X[i] ^ W[i].Y, math.atan2(V[i].X, V[i].Y), math.sinh(W[i].Y) end)
each("noise", function(i) return math.noise(V[i].X, V[i].Y, V[i].Z), math.noise(W[i].X), math.noise(W[i].X, W[i].Y) end)
each("math2", function(i) return math.asin(X[i]), math.acos(X[i]), math.atan(V[i].X), math.log10(X[i]), math.log(X[i], 3), math.sqrt(X[i]), math.fmod(V[i].X, W[i].X), V[i].X % W[i].X, math.lerp(V[i].X, W[i].X, X[i]), math.map(X[i], 0, 1, V[i].X, W[i].X) end)
local part = Instance.new("Part") part.Anchored = true part.Parent = workspace
each("part orient", function(i) part.CFrame = A[i] return part.Orientation, part.Rotation, part.CFrame end)
each("part setorient", function(i) part.Orientation = V[i] * 9 return part.CFrame.Rotation, part.Orientation end)
each("part setrotation", function(i) part.Rotation = V[i] * 9 return part.CFrame.Rotation, part.Rotation end)
each("part pivot", function(i) part.PivotOffset = B[i] part:PivotTo(A[i]) return part.CFrame, part:GetPivot() end)
local att = Instance.new("Attachment") att.Parent = part
each("attachment", function(i) part.PivotOffset = CFrame.identity part.CFrame = A[i] att.CFrame = B[i] return att.WorldCFrame, att.Orientation, att.WorldAxis end)
each("attachment set", function(i) att.WorldCFrame = B[33 - i] return att.CFrame, att.WorldPosition end)
