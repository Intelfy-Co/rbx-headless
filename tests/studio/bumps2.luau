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
for _, class in WELDS do for _, k in { "solid", "heard", "ghosts heard" } do
	C(`joined by {class}, {k}`, function() local pr = if k == "ghosts heard" then GHOST else FREE local a, b = box("A", V(0, 0, 0), nil, pr), box("B", V(1, 0, 0), nil, pr) join(class, a, b) float(a) if class == "NoCollisionConstraint" then float(b) end if k ~= "solid" then hear(a) hear(b) end task.wait(0.2) return heard() .. touching(a) .. touching(b) end)
end end
C("three in a chain", function() local l = {} for i, n in { "A", "B", "C" } do l[i] = box(n, V(i * 0.5, 0, 0), nil, FREE) end join("Weld", l[1], l[2]) join("Weld", l[2], l[3]) float(l[1]) task.wait(0.2) local r = touching(l[1]) .. touching(l[2]) .. touching(l[3]) hear(l[1]) task.wait(0.1) return r .. touching(l[1]) .. touching(l[2]) .. touching(l[3]) .. heard() end)
C("anchored and welded", function() local a, b = box("A", V(0, 0, 0)), box("B", V(1, 0, 0)) join("WeldConstraint", a, b) task.wait(0.1) return touching(a) .. touching(b) end)
C("jointed limbs", function() local c = p.Character local r = {} for _, n in { "HumanoidRootPart", "LowerTorso", "UpperTorso", "Head", "LeftUpperLeg", "LeftLowerLeg", "LeftUpperArm", "LeftHand" } do table.insert(r, n .. touching(c[n])) end return table.concat(r, " ") end)
-- What reads a contact.
for _, k in { "both solid", "one ghost", "both ghosts" } do for _, who in { "none", "A", "B", "both" } do
	C(`GetTouchingParts, {k}, {who} heard`, function() local a, b = float(box("A", V(0, 0, 0), nil, if k == "both solid" then FREE else GHOST)), box("B", V(1, 0, 0), nil, { CanCollide = k ~= "both ghosts" }) if who == "A" or who == "both" then hear(a) end if who == "B" or who == "both" then hear(b) end return touching(a) .. touching(b) end)
end end
for _, who in { "none", "A" } do for _, k in { "CanTouch", "CanQuery" } do for _, one in { "A", "B" } do
	C(`GetTouchingParts, {who} heard, {one} without {k}`, function() local a, b = box("A", V(0, 0, 0)), box("B", V(1, 0, 0)) local w: any = a if one == "B" then w = b end w[k] = false  if who == "A" then hear(a) end return touching(a) .. touching(b) end)
end end end
C("GetTouchingParts in groups that miss", function() local PS = game:GetService("PhysicsService") PS:RegisterCollisionGroup("Ghosts") PS:CollisionGroupSetCollidable("Ghosts", "Default", false) local a, b = box("A", V(0, 0, 0)), box("B", V(1, 0, 0)) a.CollisionGroup = "Ghosts" local r = touching(a) .. touching(b) hear(a) return r .. touching(a) .. touching(b) end)
C("GetTouchingParts with a NoCollisionConstraint", function() local a, b = box("A", V(0, 0, 0)), box("B", V(1, 0, 0)) join("NoCollisionConstraint", a, b) return touching(a) .. touching(b) end)
C("GetTouchingParts with a TouchInterest destroyed", function() local a, b = box("A", V(0, 0, 0), nil, { CanCollide = false }), box("B", V(1, 0, 0), nil, { CanCollide = false }) hear(a) local r = touching(a) local t = a:FindFirstChildOfClass("TouchTransmitter") if t then t:Destroy() end return r .. touching(a) .. touching(b) end)
for _, gap in { -0.1, -0.01, -0.001, 0, 0.001, 0.01, 0.05 } do C(`GetTouchingParts at a gap of {gap}`, function() local a, b = box("A", V(0, 0, 0)), box("B", V(4 + gap, 0, 0)) local r = touching(a) b.CanCollide = false hear(b) return r .. touching(a) end) end
-- What starts a touch over.
local function pair(pa, pz) local z = box("Zone", V(0, 0, 0), V(10, 10, 10), pz or { CanCollide = false }) local a = float(box("A", V(0, 0, 0), V(2, 2, 2), pa or GHOST)) hear(z) hear(a) task.wait(0.2) return z, a, heard() end
local STEPS = {
	["its own CFrame"] = function(z, a) a.CFrame = a.CFrame end, ["a CFrame inside"] = function(z, a) a.CFrame += V(1, 0, 0) end, ["the zone's own CFrame"] = function(z, a) z.CFrame = z.CFrame end,
	["just out and back"] = function(z, a) a.CFrame += V(6.5, 0, 0) a.CFrame -= V(6.5, 0, 0) end, ["still in and back"] = function(z, a) a.CFrame += V(5, 0, 0) a.CFrame -= V(5, 0, 0) end, ["out by 8 and back"] = function(z, a) a.CFrame += V(8, 0, 0) a.CFrame -= V(8, 0, 0) end, ["out by 16 and back"] = function(z, a) a.CFrame += V(16, 0, 0) a.CFrame -= V(16, 0, 0) end,
	["the zone out and back"] = function(z, a) z.CFrame += V(30, 0, 0) z.CFrame -= V(30, 0, 0) end, ["Position out and back"] = function(z, a) a.Position += V(30, 0, 0) a.Position -= V(30, 0, 0) end, ["PivotTo out and back"] = function(z, a) local c = a:GetPivot() a:PivotTo(c + V(30, 0, 0)) a:PivotTo(c) end,
	["bulk moved out and back"] = function(z, a) local c = a.CFrame workspace:BulkMoveTo({ a }, { c + V(30, 0, 0) }) workspace:BulkMoveTo({ a }, { c }) end,
	["resized out and back"] = function(z, a) local s = z.Size z.Size = V(1, 1, 1) z.CFrame += V(8, 0, 0) z.CFrame -= V(8, 0, 0) z.Size = s end, ["resized"] = function(z, a) z.Size = V(12, 12, 12) end, ["one resized"] = function(z, a) a.Size = V(1, 1, 1) end,
	["reparented at once"] = function(z, a) a.Parent = nil a.Parent = workspace end, ["put in a model"] = function(z, a) local m = Instance.new("Model") table.insert(made, m) m.Parent = workspace a.Parent = m end,
	["CanTouch off and on at once"] = function(z, a) a.CanTouch = false a.CanTouch = true end, ["the zone's CanTouch off and on"] = function(z, a) z.CanTouch = false task.wait(0.1) z.CanTouch = true end, ["CanCollide on and off at once"] = function(z, a) a.CanCollide = not a.CanCollide a.CanCollide = not a.CanCollide end,
	["another listener"] = function(z, a) table.insert(links, a.Touched:Connect(function() note("also") end)) end, ["Massless"] = function(z, a) a.Massless = true end, ["CollisionGroup"] = function(z, a) a.CollisionGroup = "Ghosts" end, ["Material"] = function(z, a) a.Material = Enum.Material.Ice end, ["Shape"] = function(z, a) a.Shape = Enum.PartType.Ball end, ["anchored and loosened at once"] = function(z, a) a.Anchored = true a.Anchored = false end,
	["welded to another"] = function(z, a) local o = box("O", V(0, 30, 0), V(1, 1, 1), GHOST) join("WeldConstraint", a, o) end, ["the zone loosened"] = function(z, a) z.CanCollide = false float(z) z.Anchored = false end,
}
local names = {} for k in STEPS do table.insert(names, k) end table.sort(names)
for _, k in names do C(k, function() local z, a, r = pair() STEPS[k](z, a) task.wait(0.1) return r .. heard() end) end
C("new listeners in a zone", function() local z = box("Zone", V(0, 0, 0), V(10, 10, 10), { CanCollide = false }) local a = float(box("A", V(0, 0, 0), V(2, 2, 2), GHOST)) task.wait(0.2) hear(a) task.wait(0.1) local r = heard() hear(z) task.wait(0.1) return r .. heard() end)
C("new listeners at rest", function() local z = box("Floor", V(0, 0, 0), V(20, 2, 20)) local a = box("A", V(0, 3, 0), nil, FREE) task.wait(0.5) hear(a) task.wait(0.1) local r = heard() hear(z) task.wait(0.1) r ..= heard() table.insert(links, z.Touched:Connect(function() note("also") end)) task.wait(0.1) return r .. heard() end)
C("Touched and later TouchEnded at rest", function() local z = box("Floor", V(0, 0, 0), V(20, 2, 20)) local a = box("A", V(0, 3, 0), nil, FREE) task.wait(0.5) hear(a, false) task.wait(0.1) local r = heard() table.insert(links, a.TouchEnded:Connect(function() note("ended") end)) task.wait(0.1) return r .. heard() end)
C("listeners in the frame it is made, a frame later", function() local r = "" for i = 0, 3 do local z = box("Floor", V(0, 0, 0), V(20, 2, 20)) local a = box("A", V(0, 3, 0), nil, FREE) for _ = 1, i do task.wait() end hear(a) task.wait(0.2) r ..= heard() z:Destroy() a:Destroy() end return r end)
-- What MoveTo rises over.
for _, k in { "ghost moved", "ghost wall", "groups", "CanQuery off", "a second part", "a touch deep" } do C(`MoveTo, {k}`, function() local b = box("Wall", V(0, 0, 0), V(10, 10, 10)) local m = Instance.new("Model") table.insert(made, m) local a = box("A", V(30, 0, 0)) a.Parent = m m.PrimaryPart = a m.Parent = workspace if k == "ghost moved" then a.CanCollide = false elseif k == "ghost wall" then b.CanCollide = false elseif k == "groups" then a.CollisionGroup = "Ghosts" elseif k == "CanQuery off" then b.CanQuery = false elseif k == "a second part" then a.CanCollide = false box("S", V(30, 0, 8)).Parent = m b.CFrame += V(0, 0, 8) elseif k == "a touch deep" then m:MoveTo(at + V(0, 6.9, 0)) return a.Position.Y - at.Y end m:MoveTo(at) return a.Position.Y - at.Y end) end
C("a loose zone and an anchored one", function() local r = "" for _, k in { true, false } do local z = box("Zone", V(0, 0, 0), V(10, 10, 10), { CanCollide = false, Anchored = k }) if not k then float(z) end local a = box("A", V(0, 0, 0), V(2, 2, 2), { CanCollide = false }) hear(z) hear(a) task.wait(0.2) r ..= heard() .. touching(z) z:Destroy() a:Destroy() end return r end)
