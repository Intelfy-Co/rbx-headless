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
C("falls and rests", function() local floor = box("Floor", V(0, 0, 0), V(20, 2, 20)) local a = box("A", V(0, 6, 0), nil, FREE) hear(floor) hear(a) task.wait(1.5) local r = heard() .. touching(a) .. touching(floor) task.wait(1) r ..= heard() a.CFrame += V(0, 20, 0) task.wait(0.05) r ..= heard() .. touching(a) return r end)
C("falls, heard on one side", function() local floor = box("Floor", V(0, 0, 0), V(20, 2, 20)) local a = box("A", V(0, 4, 0), nil, FREE) hear(a) task.wait(1) return heard() end)
C("is made resting", function() local floor = box("Floor", V(0, 0, 0), V(20, 2, 20)) local a = box("A", V(0, 3, 0), nil, FREE) hear(floor) hear(a) task.wait(0.5) return heard() end)
C("heard once resting", function() local floor = box("Floor", V(0, 0, 0), V(20, 2, 20)) local a = box("A", V(0, 4, 0), nil, FREE) task.wait(1) hear(a) task.wait(0.5) return heard() .. touching(a) end)
C("anchored ones overlap", function() local a, b = box("A", V(0, 0, 0)), box("B", V(2, 0, 0)) hear(a) hear(b) task.wait(0.2) return heard() .. touching(a) .. touching(b) end)
C("an anchored one moves into an anchored one", function() local a, b = box("A", V(0, 0, 0)), box("B", V(20, 0, 0)) hear(a) hear(b) task.wait(0.1) a.CFrame = b.CFrame task.wait(0.2) return heard() .. touching(a) end)
C("an anchored one moves into a loose one", function() box("Floor", V(0, -3, 0), V(60, 2, 20)) local a, b = box("A", V(20, 0, 0)), box("B", V(0, 0, 0), nil, FREE) task.wait(0.3) hear(a) hear(b) a.CFrame = b.CFrame + V(2, 0, 0) task.wait(0.3) return heard() end)
for _, k in { "CanCollide", "CanTouch", "CanQuery" } do
	C(`a zone without {k}`, function() local z = box("Zone", V(0, 0, 0), V(10, 10, 10), { [k] = false }) hear(z) local a = float(box("A", V(30, 0, 0), V(2, 2, 2), GHOST)) hear(a) task.wait(0.1) local r = heard() a.BodyPosition.Position = z.Position a.CFrame = z.CFrame task.wait(0.2) r ..= heard() .. touching(z) .. touching(a) a.BodyPosition.Position += V(30, 0, 0) a.CFrame += V(30, 0, 0) task.wait(0.2) return r .. heard() end)
	C(`one without {k} in a zone`, function() local z = box("Zone", V(0, 0, 0), V(10, 10, 10), { CanCollide = false }) hear(z) local a = float(box("A", V(30, 0, 0), V(2, 2, 2), { Anchored = false, [k] = false })) hear(a) task.wait(0.1) a.BodyPosition.Position = z.Position a.CFrame = z.CFrame task.wait(0.2) return heard() .. touching(z) .. touching(a) end)
end
-- How a touch ends.
local function inside(props) local z = box("Zone", V(0, 0, 0), V(10, 10, 10), { CanCollide = false }) local a = float(box("A", V(0, 0, 0), V(2, 2, 2), props or GHOST)) hear(z) hear(a) task.wait(0.2) return z, a, heard() end
C("ends when one is destroyed", function() local z, a, r = inside() a:Destroy() task.wait(0.1) return r .. heard() end)
C("ends when the zone is destroyed", function() local z, a, r = inside() z:Destroy() task.wait(0.1) return r .. heard() end)
C("ends when one leaves the Workspace", function() local z, a, r = inside() a.Parent = game.ReplicatedStorage task.wait(0.1) r ..= heard() a.Parent = workspace task.wait(0.1) return r .. heard() end)
C("ends when CanTouch goes", function() local z, a, r = inside() a.CanTouch = false task.wait(0.1) r ..= heard() a.CanTouch = true task.wait(0.1) return r .. heard() end)
C("CanCollide changes inside", function() local z, a, r = inside() a.CanCollide = true task.wait(0.1) r ..= heard() z.CanCollide = true task.wait(0.05) return r .. heard() end)
C("anchored inside", function() local z, a, r = inside() a.Anchored = true task.wait(0.1) r ..= heard() a.CFrame += V(30, 0, 0) task.wait(0.1) r ..= heard() a.CFrame -= V(30, 0, 0) task.wait(0.1) return r .. heard() end)
C("the zone moves away", function() local z, a, r = inside() z.CFrame += V(30, 0, 0) task.wait(0.1) r ..= heard() z.CFrame -= V(30, 0, 0) task.wait(0.1) return r .. heard() end)
C("resized inside", function() local z, a, r = inside() z.Size = V(1, 1, 1) z.CFrame += V(3, 0, 0) task.wait(0.1) r ..= heard() z.Size = V(12, 12, 12) task.wait(0.1) return r .. heard() end)
C("in and out in one frame", function() local z, a, r = inside() a.CFrame += V(30, 0, 0) a.CFrame -= V(30, 0, 0) task.wait(0.1) return r .. heard() end)
-- Joined parts.
C("welded parts", function() local z = box("Zone", V(0, 0, 0), V(10, 10, 10), { CanCollide = false }) local a, b = box("A", V(30, 0, 0), V(2, 2, 2), GHOST), box("B", V(32, 0, 0), V(2, 2, 2), GHOST) local w = Instance.new("WeldConstraint") w.Part0, w.Part1 = a, b w.Parent = a float(a) hear(z) hear(a) hear(b) task.wait(0.1) local r = heard() .. touching(a) a.BodyPosition.Position = z.Position a.CFrame = z.CFrame task.wait(0.2) return r .. heard() end)
C("overlapping welded parts", function() local a, b = box("A", V(0, 0, 0), nil, GHOST), box("B", V(1, 0, 0), nil, GHOST) local w = Instance.new("WeldConstraint") w.Part0, w.Part1 = a, b w.Parent = a float(a) hear(a) hear(b) task.wait(0.2) local r = heard() .. touching(a) w:Destroy() float(b) task.wait(0.2) return r .. heard() .. touching(a) end)
C("NoCollisionConstraint", function() local a, b = float(box("A", V(0, 0, 0), nil, FREE)), float(box("B", V(1, 0, 0), nil, FREE)) local n = Instance.new("NoCollisionConstraint") n.Part0, n.Part1 = a, b n.Parent = a hear(a) hear(b) task.wait(0.2) return heard() .. touching(a) end)
C("collision groups", function() local PS = game:GetService("PhysicsService") PS:RegisterCollisionGroup("Ghosts") PS:CollisionGroupSetCollidable("Ghosts", "Default", false) local z = box("Zone", V(0, 0, 0), V(10, 10, 10)) z.CollisionGroup = "Ghosts" local a = float(box("A", V(0, 0, 0), V(2, 2, 2), FREE)) hear(z) hear(a) task.wait(0.2) return heard() .. touching(a) .. touching(z) end)
C("two loose ones", function() local a, b = float(box("A", V(0, 0, 0), nil, GHOST)), float(box("B", V(1, 0, 0), nil, GHOST)) hear(a) hear(b) task.wait(0.2) return heard() .. touching(a) .. touching(b) end)
C("three in one place", function() local z = box("Zone", V(0, 0, 0), V(10, 10, 10), { CanCollide = false }) hear(z) for _, n in { "A", "B", "C" } do float(box(n, V(0, 0, 0), V(1, 1, 1), GHOST)) end task.wait(0.2) return heard() end)
C("a corner of the bounds", function() local z = box("Zone", V(0, 0, 0), V(10, 10, 10), { CanCollide = false, Shape = Enum.PartType.Ball }) hear(z) local a = float(box("A", V(4.4, 4.4, 4.4), V(0.5, 0.5, 0.5), GHOST)) task.wait(0.2) return heard() .. touching(a) end)
for _, gap in { -0.1, -0.01, 0, 0.01, 0.04, 0.06, 0.1 } do C(`a gap of {gap}`, function() local z = box("Zone", V(0, 0, 0), V(10, 10, 10), { CanCollide = false }) hear(z) local a = float(box("A", V(6 + gap, 0, 0), V(2, 2, 2), GHOST)) task.wait(0.2) return heard() .. touching(a) end) end
C("flies through a thin zone", function() local r = "" for _, v in { 50, 200, 1000 } do local z = box("Zone", V(0, 0, 0), V(0.2, 10, 10), { CanCollide = false }) hear(z) local a = box("A", V(-10, 0, 0), V(1, 1, 1), GHOST) a.AssemblyLinearVelocity = V(v, 0, 0) task.wait(0.5) r ..= heard() a:Destroy() z:Destroy() end return r end)
-- Terrain and characters.
C("Terrain", function() workspace.Terrain:FillBlock(CFrame.new(at), V(20, 8, 20), Enum.Material.Grass) local a = box("A", V(0, 8, 0), nil, FREE) hear(a) task.wait(1) local r = heard() .. touching(a) workspace.Terrain:Clear() return r end)
C("a character walks through", function()
	local c = p.Character local h, root = c:FindFirstChildOfClass("Humanoid"), c.HumanoidRootPart box("Floor", V(0, -1, 0), V(60, 2, 20)) local z = box("Zone", V(10, 5, 0), V(4, 10, 20), { CanCollide = false }) c:PivotTo(CFrame.new(at + V(-10, 4, 0))) task.wait(0.5)
	local names = {} local ended = {} table.insert(links, z.Touched:Connect(function(o) names[o.Name] = (names[o.Name] or 0) + 1 end)) table.insert(links, z.TouchEnded:Connect(function(o) ended[o.Name] = (ended[o.Name] or 0) + 1 end))
	c:PivotTo(CFrame.new(at + V(10, 4, 0))) task.wait(0.3) local function l(t) local r, n = {}, 0 for k in t do n += 1 if k == "HumanoidRootPart" or k == "Head" or k == "UpperTorso" or k == "LeftFoot" then table.insert(r, k) end end table.sort(r) return table.concat(r, " ") end
	local r = l(names) .. " / " .. l(ended) names, ended = {}, {} c:PivotTo(CFrame.new(at + V(-10, 4, 0))) task.wait(0.3) return r .. " / " .. l(names) .. " / " .. l(ended)
end)
C("GetTouchingParts of a standing character", function() local c = p.Character box("Floor", V(0, -1, 0), V(60, 2, 20)) c:PivotTo(CFrame.new(at + V(-10, 4, 0))) task.wait(0.8) return touching(c.HumanoidRootPart), touching(c.LeftFoot), touching(c.Head) end)
-- TouchInterests.
C("TouchInterests", function() local a = box("A", V(0, 0, 0)) local r = {} local function say() local t = a:FindFirstChildOfClass("TouchTransmitter") table.insert(r, if t then t.Name else "none") end say() local l = a.Touched:Connect(function() end) say() local m = a.TouchEnded:Connect(function() end) l:Disconnect() say() m:Disconnect() say() a.Touched:Once(function() end) say() task.spawn(function() a.TouchEnded:Wait() end) say() local c2 = a:Clone() table.insert(r, tostring(c2:FindFirstChildOfClass("TouchTransmitter"))) l = a.Touched:Connect(function() end) local t = a:FindFirstChildOfClass("TouchTransmitter") pcall(function() t:Destroy() end) say() return table.concat(r, " ") end)
C("a destroyed TouchInterest", function() local z, a, r = inside() local t = z:FindFirstChildOfClass("TouchTransmitter") if t then t:Destroy() end a.BodyPosition.Position += V(30, 0, 0) a.CFrame += V(30, 0, 0) task.wait(0.1) return r .. heard() end)
C("GetTouchingParts without a listener", function() local z = box("Zone", V(0, 0, 0), V(10, 10, 10), { CanCollide = false }) local a = float(box("A", V(0, 0, 0), V(2, 2, 2), FREE)) task.wait(0.1) local r = touching(a) .. touching(z) z.CanCollide = true a.Anchored = true task.wait(0.1) r ..= touching(a) .. touching(z) z.CanCollide = false local l = z.Touched:Connect(function() end) r ..= touching(a) .. touching(z) l:Disconnect() local m = a.Touched:Connect(function() end) r ..= touching(a) .. touching(z) m:Disconnect() return r .. touching(a) end)
C("GetTouchingParts out of the Workspace", function() local a, b = box("A", V(0, 0, 0)), box("B", V(0, 0, 0)) a.Parent = nil b.Parent = nil return touching(a) end)
C("GetConnectedParts and GetJoints", function() local a, b, c = box("A", V(0, 0, 0)), box("B", V(4, 0, 0)), box("C", V(8, 0, 0)) for _, q in { { a, b }, { b, c } } do local w = Instance.new("WeldConstraint") w.Part0, w.Part1 = q[1], q[2] w.Parent = q[1] end local function l(x) local r = {} for _, o in x do table.insert(r, o.Name) end table.sort(r) return table.concat(r, "") end return l(a:GetConnectedParts()), l(a:GetConnectedParts(true)), l(b:GetConnectedParts()), #b:GetJoints(), #a:GetJoints() end)
C("Touched:Wait", function() local floor = box("Floor", V(0, 0, 0), V(20, 2, 20)) local a = box("A", V(0, 5, 0), nil, FREE) local got = a.Touched:Wait() return got.Name, a.Position.Y - at.Y < 3.3 end)
C("in a handler, one is destroyed", function() local z = box("Zone", V(0, 0, 0), V(10, 10, 10), { CanCollide = false }) table.insert(links, z.Touched:Connect(function(o) note("hit " .. o.Name .. " " .. tostring(o.Parent)) o:Destroy() end)) hear(z) local a = float(box("A", V(0, 0, 0), V(2, 2, 2), GHOST)) hear(a) task.wait(0.2) return heard() end)
C("MoveTo into one that does not collide", function() local r = {} for _, solid in { true, false } do local b = box("Wall", V(0, 0, 0), V(10, 10, 10), { CanCollide = solid }) local m = Instance.new("Model") local a = box("A", V(30, 0, 0)) a.Parent = m m.PrimaryPart = a m.Parent = workspace m:MoveTo(at) table.insert(r, a.Position.Y - at.Y) m:Destroy() b:Destroy() end return r[1], r[2] end)
