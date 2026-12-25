-- Touched, TouchEnded, GetTouchingParts and TouchInterests.
for _, o in workspace:GetChildren() do if o:IsA("SpawnLocation") then o:Destroy() end end
-- The place it was recorded in has a floor.
if not workspace:FindFirstChild("Baseplate") then local b = Instance.new("Part") b.Name = "Baseplate" b.Anchored = true b.Size = V(1400, 4, 200) b.Position = V(0, -2, 0) b.Parent = workspace end
local p = game:GetService("Players"):GetPlayers()[1] or game:GetService("Players").PlayerAdded:Wait()
if not p.Character then p.CharacterAdded:Wait() end
task.wait(1)
local made, links, counts, order = {}, {}, {}, {}
local far = 0
local at = V(0, 0, 0)
local function box(name, offset, size, props)
	local b = Instance.new("Part") b.Name = name b.Anchored = true b.Size = size or V(4, 4, 4) b.CFrame = CFrame.new(at + offset)
	for k, v in props or {} do (b :: any)[k] = v end b.Parent = workspace table.insert(made, b) return b
end
local function note(x) if not counts[x] then counts[x] = 0 table.insert(order, x) end counts[x] += 1 end
local function hear(b, ended) table.insert(links, b.Touched:Connect(function(o) note(`{b.Name}+{o.Name}`) end)) if ended ~= false then table.insert(links, b.TouchEnded:Connect(function(o) note(`{b.Name}-{o.Name}`) end)) end end
-- What was heard since the last time, in order, with how often when more than once.
local function heard() local r = {} for _, x in order do table.insert(r, x .. (if counts[x] > 1 then "x" .. counts[x] else "")) end counts, order = {}, {} return "[" .. table.concat(r, " ") .. "]" end
local function touching(b) local r = {} for _, o in b:GetTouchingParts() do table.insert(r, o.Name) end table.sort(r) return "{" .. table.concat(r, " ") .. "}" end
local function C(name, fn) T(name, function() far += 1 at = V(100 * far, 50, 0) local a = table.pack(pcall(fn)) for _, l in links do l:Disconnect() end for _, o in made do o:Destroy() end links, made, counts, order = {}, {}, {}, {} if not a[1] then error(a[2], 0) end return table.unpack(a, 2, a.n) end) end
local FREE = { Anchored = false }
local GHOST = { Anchored = false, CanCollide = false }
local function float(b) local f = Instance.new("BodyPosition") f.MaxForce = V(1, 1, 1) * 1e6 f.Position = b.Position f.Parent = b return b end

local WELDS = { "WeldConstraint", "Weld", "Motor6D", "RigidConstraint", "NoCollisionConstraint", "HingeConstraint" }
local function join(class, a, b) local w = Instance.new(class) :: any if class == "RigidConstraint" or class == "HingeConstraint" then local x, y = Instance.new("Attachment"), Instance.new("Attachment") x.Parent, y.Parent = a, b y.WorldCFrame = x.WorldCFrame w.Attachment0, w.Attachment1 = x, y else w.Part0, w.Part1 = a, b if class == "Weld" or class == "Motor6D" then w.C0 = a.CFrame:ToObjectSpace(b.CFrame) end end w.Parent = a return w end

local ALL = { "AlignOrientation", "AlignPosition", "AngularVelocity", "BallSocketConstraint", "CylindricalConstraint", "HingeConstraint", "LineForce", "LinearVelocity", "Plane", "PrismaticConstraint", "RigidConstraint", "RodConstraint", "RopeConstraint", "SpringConstraint", "Torque", "TorsionSpringConstraint", "UniversalConstraint", "AnimationConstraint", "Rotate", "RotateV", "RotateP", "Snap", "Glue", "ManualWeld", "VelocityMotor" }
local function att(class, a, b, y) local w = Instance.new(class) :: any if w:IsA("Constraint") then local x, z = Instance.new("Attachment"), Instance.new("Attachment") x.Parent, z.Parent = a, b z.WorldCFrame = x.WorldCFrame w.Attachment0, w.Attachment1 = x, z else w.Part0, w.Part1 = a, b w.C0 = a.CFrame:ToObjectSpace(b.CFrame) end if y then y(w) end w.Parent = a return w end
for _, class in ALL do C(`touching, joined by {class}`, function() local a, b = box("A", V(0, 0, 0)), box("B", V(3, 0, 0), nil, FREE) float(b) att(class, a, b) task.wait() local r = touching(a) hear(a) return r .. touching(a) end) end
for _, class in ALL do C(`heard, joined by {class}`, function() local a, b = box("A", V(0, 0, 0)), box("B", V(3.9, 0, 0), nil, FREE) hear(a) att(class, a, b) task.wait(0.1) return heard() end) end
C("a disabled hinge", function() local a, b = box("A", V(0, 0, 0)), box("B", V(3, 0, 0), nil, FREE) float(b) att("HingeConstraint", a, b, function(w) w.Enabled = false end) task.wait() return touching(a) end)
C("a disabled NoCollisionConstraint", function() local a, b = box("A", V(0, 0, 0)), box("B", V(3, 0, 0), nil, FREE) float(b) local w = join("NoCollisionConstraint", a, b) w.Enabled = false task.wait() return touching(a) end)
C("a hinge between assemblies", function() local a, b, c = box("A", V(0, 0, 0)), box("B", V(3, 0, 0), nil, FREE), box("C", V(3, 3, 0), nil, FREE) join("Weld", b, c) float(b) att("HingeConstraint", a, c) task.wait() return touching(a) .. touching(b) end)
C("two anchored on a hinge", function() local a, b = box("A", V(0, 0, 0)), box("B", V(3, 0, 0)) att("HingeConstraint", a, b) return touching(a) end)
C("a hinged door and its frame", function() local a, b = box("A", V(0, 0, 0), V(4, 1, 4)), box("B", V(0, 6, 0), V(2, 2, 2), FREE) local w = att("PrismaticConstraint", a, b, function(w) w.Attachment0.CFrame = CFrame.Angles(0, 0, math.rad(90)) w.Attachment1.CFrame = CFrame.Angles(0, 0, math.rad(90)) end) task.wait(1.5) return b.Position.Y - at.Y < -1, w.Active end)
C("a rope to its anchor", function() local a, b = box("A", V(0, 0, 0), V(4, 1, 4)), box("B", V(0, 6, 0), V(2, 2, 2), FREE) att("RopeConstraint", a, b, function(w) w.Length = 30 end) task.wait(1.5) return b.Position.Y - at.Y < 0 end)
for _, k in { "Ball", "Cylinder", "Wedge" } do C(`a corner of a {k}`, function() local z = box("Zone", V(0, 0, 0), V(10, 10, 10), if k == "Wedge" then {} else { Shape = Enum.PartType[k] }) if k == "Wedge" then z:Destroy() z = Instance.new("WedgePart") z.Name = "Zone" z.Anchored = true z.Size = V(10, 10, 10) z.CFrame = CFrame.new(at) z.Parent = workspace table.insert(made, z) end local a = box("A", V(4.5, 4.5, -4.5), V(0.5, 0.5, 0.5)) local b = box("B", V(4.5, -4.5, 4.5), V(0.5, 0.5, 0.5)) return touching(a) .. touching(b) .. touching(z) end) end
-- How far out breaks a touch.
for _, size in { 1, 6, 10, 20, 40 } do C(`out and back from a zone of {size}`, function() at = V(4800, 48, 480) local r = {} for _, d in { 2, 4, 7, 8, 9, 12, 15, 16, 17, 24, 32, 33, 40, 64 } do local z = box("Zone", V(0, 0, 0), V(size, size, size), { CanCollide = false }) local a = float(box("A", V(0, 0, 0), V(1, 1, 1), GHOST)) hear(a) task.wait(0.1) heard() a.CFrame += V(size / 2 + d, 0, 0) a.CFrame -= V(size / 2 + d, 0, 0) task.wait(0.1) if heard() ~= "[]" then table.insert(r, d) end z:Destroy() a:Destroy() end return table.concat(r, " ") end) end
