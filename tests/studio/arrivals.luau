-- Order against messages, links of every class, references, the start.
local Players, RS = game:GetService("Players"), game:GetService("ReplicatedStorage")
Players.CharacterAutoLoads = false
workspace.Gravity = 0
local t0 = os.clock()
local order = {}
Players.PlayerAdded:Connect(function(p) table.insert(order, "PlayerAdded") end)
pcall(function() workspace.PersistentLoaded:Connect(function(p) table.insert(order, "PersistentLoaded") end) end)
local ask = Instance.new("RemoteFunction") ask.Name = "Ask"
local ready = Instance.new("RemoteEvent") ready.Name = "Ready"
local say = Instance.new("RemoteEvent") say.Name = "Say" say.Parent = RS
local function part(name, at, parent, size, loose)
	local p = Instance.new("Part") p.Name, p.Anchored, p.CanCollide, p.Size, p.Position = name, not loose, false, size or Vector3.one, at p.Parent = parent return p
end
local function new(class, name, parent, props) local o = Instance.new(class) o.Name = name for k, v in props or {} do o[k] = v end o.Parent = parent return o end
local V = Vector3.new
local at = V(0, 50, -4096)
local near, far = at + V(12, 0, 0), at + V(700, 0, 0)
local function model(name, mode, parent) local m = Instance.new("Model") m.Name = name m.ModelStreamingMode = Enum.ModelStreamingMode[mode] m.Parent = parent return m end
local start = new("Folder", "Start", workspace)
for i = 1, 3 do local m = model("pers" .. i, "Persistent", start) part("p", far, m) new("StringValue", "v", m) end
new("StringValue", "v", model("atomicEmpty", "Atomic", start)) new("StringValue", "v", model("pppEmpty", "PersistentPerPlayer", start)) new("StringValue", "v", model("persEmpty", "Persistent", start))
part("p", far, model("in", "Persistent", new("Folder", "deep", start)))
do local d = model("outer", "Default", start) part("far", far, d) part("p", far, model("in", "Persistent", d)) local a = model("atomicOuter", "Atomic", start) part("far", far, a) part("p", far, model("in", "Persistent", a)) local q = part("carrier", far, start) part("p", far, model("in", "Persistent", q)) end
local links = new("Folder", "Links", workspace)
for _, class in { "BallSocketConstraint", "HingeConstraint", "PrismaticConstraint", "CylindricalConstraint", "RodConstraint", "RopeConstraint", "SpringConstraint", "TorsionSpringConstraint", "UniversalConstraint", "PlaneConstraint", "RigidConstraint", "AlignPosition", "AlignOrientation", "LinearVelocity", "AngularVelocity", "VectorForce", "LineForce", "Torque", "AnimationConstraint", "Beam", "Trail", "ControllerManager" } do
	local ok = pcall(function()
		local a, b = part(class .. "A", near, links, nil, true), part(class .. "B", far, links, nil, true)
		local c = Instance.new(class) c.Name = "c" c.Attachment0 = new("Attachment", "at", a, { Position = V(688, 0, 0) }) c.Attachment1 = new("Attachment", "at", b)
		if class == "RodConstraint" then c.Length = 0 end if class == "SpringConstraint" then c.FreeLength = 0 end if class == "LineForce" then c.Magnitude = 0 end if class == "VectorForce" then c.Force = Vector3.zero end if class == "AlignPosition" then c.MaxForce = 0 end c.Parent = a
	end)
end
do
	local a, b = part("wcFLA", near, links), part("wcFLB", far, links, nil, true) new("WeldConstraint", "c", a, { Part0 = a, Part1 = b })
	a, b = part("wcVF", near, links), part("wcVL", at + V(400, 0, 0), links, nil, true) local c = part("wcVF2", far, links) new("WeldConstraint", "c", a, { Part0 = a, Part1 = b }) new("WeldConstraint", "c", b, { Part0 = b, Part1 = c })
	a, b, c = part("wcMA", at + V(500, 0, 0), links), part("wcML", near, links, nil, true), part("wcMB", far, links) new("WeldConstraint", "c", a, { Part0 = a, Part1 = b }) new("WeldConstraint", "c", b, { Part0 = b, Part1 = c })
	a, b = part("mwL", near, links, nil, true), part("mwF", far, links) new("Motor6D", "c", a, { Part0 = a, Part1 = b, C0 = CFrame.new(688, 0, 0) })
	local m = model("atomicLinked", "Atomic", links) a = part("a", near, links, nil, true) b = part("b", far, m, nil, true) new("WeldConstraint", "c", b, { Part0 = a, Part1 = b })
	m = model("atomicNear", "Atomic", links) a = part("a", near, m, nil, true) b = part("bOut", far, links, nil, true) new("WeldConstraint", "c", b, { Part0 = a, Part1 = b })
end
local refs = new("Folder", "Refs", workspace)
do
	local p = part("p", near, refs) new("ObjectValue", "ov", refs, { Value = p }) local m = model("m", "Default", refs) local q = part("q", near, m) m.PrimaryPart = q
	local s = part("stays", at + V(-4096, 0, 0), refs) new("Beam", "beam", refs, { Attachment0 = new("Attachment", "a", p), Attachment1 = new("Attachment", "a", q) })
	new("ObjectValue", "ov2", refs, { Value = p.a })
end
local box = new("Folder", "Box", workspace) local held = part("held", near, box) local lost = part("lost", far, box) local comer = part("comer", far, box) local comer2 = part("comer2", far, box) new("StringValue", "v", comer2)
local focus = part("Focus", V(0, 50, -20000), workspace)
ask.Parent = RS
ready.Parent = RS
local player, first = ready.OnServerEvent:Wait()
local function call(...) return ask:InvokeClient(player, ...) end
task.wait(1)
P("order", table.concat(order, " "))
P("start", first) call("log")
player.ReplicationFocus = focus task.wait(1)
focus.Position = at task.wait(1)
P("links", call("tree", "Links")) call("log")
P("refs", call("refs"))
-- Against messages in the same frame.
say:FireClient(player, "a") local n = part("new", near, box) say:FireClient(player, "b", n) P("new part", call("log"))
n = part("newKids", near, nil) new("StringValue", "v", n) new("Folder", "f", n.v) n.Parent = box say:FireClient(player, "b", n.v) P("new part with children", call("log"))
n = part("newFar", far, box) say:FireClient(player, "b", n) P("new far part", call("log"))
say:FireClient(player, "a") comer.Position = near say:FireClient(player, "b", comer) P("comes in", call("log"))
say:FireClient(player, "a") comer2.Position = near comer2.v.Value = "x" local v = new("StringValue", "after", comer2) say:FireClient(player, "b", comer2, v) P("comes in with children", call("log"))
say:FireClient(player, "a") comer2.Position = far say:FireClient(player, "b", comer2) P("goes out", call("log"))
say:FireClient(player, "a") v = new("StringValue", "kid", held) say:FireClient(player, "b", v) P("child of held", call("log"))
v = new("StringValue", "kid", lost) say:FireClient(player, "b", v) P("child of lost", call("log"))
local m = model("newModel", "Default", nil) part("p", near, m) part("q", far, m) new("StringValue", "v", m) m.Parent = box say:FireClient(player, "b", m, m.p, m.q) P("new model", call("log"))
m = model("newAtomic", "Atomic", nil) part("p", near, m) part("q", far, m) new("StringValue", "v", m) m.Parent = box say:FireClient(player, "b", m, m.p, m.q) P("new atomic", call("log"))
m = model("newAtomicFar", "Atomic", nil) part("q", far, m) m.Parent = box say:FireClient(player, "b", m, m.q) P("new atomic far", call("log"))
m = model("newPers", "Persistent", nil) part("q", far, m) m.Parent = box say:FireClient(player, "b", m, m.q) P("new persistent", call("log"))
m = model("newBuilt", "Atomic", box) say:FireClient(player, "b", m) part("p", near, m) new("StringValue", "v", m) say:FireClient(player, "c", m) P("built atomic", call("log"))
part("late", far, m) P("part added to atomic", call("log"))
m.p:Destroy() P("near part of atomic gone", call("log"))
box.newModel.p:Destroy() P("near part of model gone", call("log"))
n = part("throughNil", near, box) task.wait(0.3) n.Parent = nil n.Position = far n.Parent = box P("through nil", call("log"))
held.Parent = lost P("into lost", call("log"))
held.Parent = box P("out of lost", call("log"))
focus.Position = V(0, 50, -20000) task.wait(6.5)
P("refs out", call("refs")) call("log")
focus.Position = at task.wait(1)
P("refs in", call("refs"))
