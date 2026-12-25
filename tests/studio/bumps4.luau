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

local LIMBS = { "HumanoidRootPart", "LowerTorso", "UpperTorso", "Torso", "Head", "LeftUpperLeg", "Left Leg", "Left Arm" }
local function limbs(c) local r = {} for _, n in LIMBS do if c:FindFirstChild(n) then table.insert(r, n .. " " .. tostring(c[n].CanCollide) .. touching(c[n])) end end return table.concat(r, " ; ") end
local function rig(kind) local m = game:GetService("Players"):CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), kind) m.Name = "Rig" m:PivotTo(CFrame.new(at)) table.insert(made, m) return m end
for _, kind in { Enum.HumanoidRigType.R6, Enum.HumanoidRigType.R15 } do
	C(`{kind.Name}, just made`, function() local m = rig(kind) m.HumanoidRootPart.Anchored = true m.Parent = workspace return limbs(m) end)
	C(`{kind.Name}, anchored a while`, function() local m = rig(kind) m.HumanoidRootPart.Anchored = true m.Parent = workspace task.wait(0.5) return limbs(m) end)
	C(`{kind.Name}, standing`, function() box("Floor", V(0, -4, 0), V(40, 2, 40)) local m = rig(kind) m.Parent = workspace task.wait(1) return limbs(m) end)
	C(`{kind.Name}, no Humanoid`, function() local m = rig(kind) m.Humanoid:Destroy() m.HumanoidRootPart.Anchored = true m.Parent = workspace task.wait(0.2) return limbs(m) end)
	C(`{kind.Name}, a wall in it`, function() local m = rig(kind) m.HumanoidRootPart.Anchored = true m.Parent = workspace box("Wall", V(0, 0, 0), V(6, 8, 6)) task.wait(0.2) return limbs(m) end)
	C(`{kind.Name}, dead`, function() box("Floor", V(0, -4, 0), V(40, 2, 40)) local m = rig(kind) m.HumanoidRootPart.Anchored = true m.Parent = workspace m.Humanoid.BreakJointsOnDeath = false task.wait(0.2) m.Humanoid.Health = 0 task.wait(0.3) return limbs(m) end)
	C(`{kind.Name}, limbs set solid`, function() local m = rig(kind) m.HumanoidRootPart.Anchored = true m.Parent = workspace task.wait(0.2) for _, o in m:GetChildren() do if o:IsA("BasePart") then o.CanCollide = true end end local r = limbs(m) task.wait(0.2) return r .. " / " .. limbs(m) end)
end
C("copies of limbs", function() local m = rig(Enum.HumanoidRigType.R15) local r = {} for _, n in { "HumanoidRootPart", "UpperTorso", "LowerTorso" } do local o = m[n]:Clone() for _, d in o:GetDescendants() do if d:IsA("JointInstance") or d:IsA("Constraint") then d:Destroy() end end o.Anchored = true o.CanCollide = true o.Parent = workspace table.insert(made, o) table.insert(r, o) end return touching(r[1]) .. touching(r[2]) .. touching(r[3]) end)
for _, class in { "Glue", "Snap", "ManualWeld", "ManualGlue", "Motor", "VelocityMotor", "Rotate" } do C(`{class} holds`, function() local a, b = box("A", V(0, 0, 0)), box("B", V(0, -4, 0), nil, FREE) local w = Instance.new(class) :: any w.Part0, w.Part1 = a, b w.C0 = a.CFrame:ToObjectSpace(b.CFrame) w.Parent = a task.wait(0.5) return math.round(b.Position.Y - at.Y), w.Active, #a:GetConnectedParts() end) end
C("Glue with faces", function() local a, b = box("A", V(0, 0, 0)), box("B", V(0, -4, 0), nil, FREE) local w = Instance.new("Glue") :: any w.Part0, w.Part1 = a, b w.C0 = a.CFrame:ToObjectSpace(b.CFrame) w.F0, w.F1, w.F2, w.F3 = V(1, -2, 1), V(-1, -2, 1), V(-1, -2, -1), V(1, -2, -1) w.Parent = a task.wait(0.5) return math.round(b.Position.Y - at.Y), w.Active, #a:GetConnectedParts() end)
