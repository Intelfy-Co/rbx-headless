-- Which parts come along, and what a returning instance keeps.
local Players, RS = game:GetService("Players"), game:GetService("ReplicatedStorage")
Players.CharacterAutoLoads = false
workspace.Gravity = 0
local ask = Instance.new("RemoteFunction") ask.Name = "Ask"
local ready = Instance.new("RemoteEvent") ready.Name = "Ready"
local function part(name, at, parent, size, loose)
	local p = Instance.new("Part") p.Name, p.Anchored, p.CanCollide, p.Size, p.Position = name, not loose, false, size or Vector3.one, at p.Parent = parent return p
end
local function new(class, name, parent, props) local o = Instance.new(class) o.Name = name for k, v in props or {} do o[k] = v end o.Parent = parent return o end
local V = Vector3.new
-- Edges: regions -3..3 around the focus run from -192 to 256.
local at = V(0, 50, 4096)
local edges = new("Folder", "Edges", workspace)
for name, x in { a1 = -192.5, a2 = -192.51, a3 = -192.501, a4 = -192.49, b1 = 256.5, b2 = 256.51, b3 = 256.501, b4 = 256.49 } do part(name, at + V(x, 0, 0), edges) end
local s = part("ball", at + V(260, 0, 0), edges, V(8, 8, 8)) s.Shape = Enum.PartType.Ball
s = part("ballCorner", at + V(259, 0, 259), edges, V(8, 8, 8)) s.Shape = Enum.PartType.Ball
s = part("ballCornerIn", at + V(258, 0, 258), edges, V(8, 8, 8)) s.Shape = Enum.PartType.Ball
s = part("turned", at + V(260, 0, 0), edges, V(7, 7, 7)) s.CFrame *= CFrame.Angles(0, math.rad(45), 0)
s = part("turnedShort", at + V(260, 0, 0), edges, V(5, 5, 5)) s.CFrame *= CFrame.Angles(0, math.rad(45), 0)
s = part("plank", at + V(290, 0, 290), edges, V(100, 1, 1)) s.CFrame *= CFrame.Angles(0, math.rad(45), 0)
s = part("plankCorner", at + V(290, 0, 290), edges, V(60, 1, 1)) s.CFrame *= CFrame.Angles(0, math.rad(45), 0)
part("huge", at + V(0, 0, 0), edges, V(2000, 1, 1))
-- Links, near A and far B.
local kinds = new("Folder", "Kinds", workspace)
at = V(0, 50, -4096)
local near, far = at + V(12, 0, 0), at + V(700, 0, 0)
local function pair(name, looseA, looseB, link)
	local a, b = part(name .. "A", near, kinds, nil, looseA), part(name .. "B", far, kinds, nil, looseB) link(a, b)
end
local function attached(class, props) return function(a, b)
	local c = Instance.new(class) c.Name = "c" for k, v in props or {} do c[k] = v end
	c.Attachment0 = new("Attachment", "at", a) c.Attachment1 = new("Attachment", "at", b) c.Parent = a
end end
local function parts(class) return function(a, b) new(class, "c", a, { Part0 = a, Part1 = b }) end end
local long = { Length = 5000 }
pair("weldLL", true, true, parts("Weld")) pair("weldLF", true, false, parts("Weld")) pair("weldFL", false, true, parts("Weld")) pair("weldFF", false, false, parts("Weld"))
pair("wcLF", true, false, parts("WeldConstraint")) pair("motorLL", true, true, parts("Motor6D"))
pair("ropeLL", true, true, attached("RopeConstraint", long)) pair("ropeLF", true, false, attached("RopeConstraint", long)) pair("ropeFL", false, true, attached("RopeConstraint", long)) pair("ropeFF", false, false, attached("RopeConstraint", long))
pair("springLL", true, true, attached("SpringConstraint", { FreeLength = 688, Stiffness = 0, Damping = 0 }))
pair("springLF", true, false, attached("SpringConstraint", { FreeLength = 688, Stiffness = 0, Damping = 0 }))
pair("alignLL", true, true, attached("AlignOrientation")) pair("noCollide", true, true, parts("NoCollisionConstraint"))
pair("ropeOff", true, true, attached("RopeConstraint", { Length = 5000, Enabled = false }))
pair("beamLL", true, true, attached("Beam"))
do local a, b, c = part("chainA", near, kinds, nil, true), part("chainB", at + V(400, 0, 0), kinds, nil, true), part("chainC", far, kinds, nil, true) attached("RopeConstraint", long)(a, b) attached("RopeConstraint", long)(b, c) end
do local a, b, c = part("viaA", near, kinds, nil, true), part("viaB", at + V(400, 0, 0), kinds), part("viaC", far, kinds, nil, true) attached("RopeConstraint", long)(a, b) attached("RopeConstraint", long)(c, b) end
local function model(name, mode, parent) local m = Instance.new("Model") m.Name = name m.ModelStreamingMode = Enum.ModelStreamingMode[mode] m.Parent = parent return m end
local m = model("Values", "Default", kinds) part("near", near, m) part("far", far, m) new("StringValue", "value", m) new("Folder", "sub", m)
m = model("Nested", "Default", kinds) m = model("in", "Default", m) part("near", near, m) new("StringValue", "value", m)
m = model("OnlyFar", "Default", kinds) part("far", far, m) new("StringValue", "value", m)
m = model("NoParts", "Default", kinds) new("StringValue", "value", m)
m = model("DeepFolder", "Default", kinds) part("near", near, new("Folder", "f", m)) new("StringValue", "value", m)
m = model("Atomic", "Atomic", kinds) part("far", far, m) part("near", near, m) new("StringValue", "value", m)
m = model("Player", "PersistentPerPlayer", kinds) part("far", far, m) new("StringValue", "value", m)
do local a = part("carrier", near, kinds) local f = new("Folder", "f", a) part("farIn", far, f) part("nearIn", near, f) new("StringValue", "value", f) end
-- Returning state.
local back = new("Folder", "Back", workspace) local other = new("Folder", "Other", workspace)
local bk = {}
for _, n in { "props", "renamed", "moved", "nilled", "destroyed", "attr", "child", "serverMoved", "serverGone", "serverNear", "stay" } do
	local p = part(n, near, back) p:SetAttribute("N", 1) new("StringValue", "value", p, { Value = "one" }) new("Folder", "kid", p) bk[n] = p
end
local focus = part("Focus", V(0, 50, -20000), workspace)
-- What comes and goes at once does so in an order that changes from run to run.
local function sorted(s) local t = s:split(" ") table.sort(t) return table.concat(t, " ") end
ask.Parent = RS
ready.Parent = RS
local player = ready.OnServerEvent:Wait()
local function call(...) return ask:InvokeClient(player, ...) end
player.ReplicationFocus = focus task.wait(2)
P("before", call("each", "Kinds"))
call("watch")
focus.Position = V(0, 50, 4096) task.wait(0.2)
P("edges", call("tree", "Edges"))
focus.Position = at task.wait(0.5)
call("log")
local s = call("each", "Kinds") P("near", s)
player.Parent.Parent.Workspace.Kinds.Player:AddPersistentPlayer(player) P("persistent player", sorted(call("log")))
workspace.Kinds.Player:RemovePersistentPlayer(player) P("no longer", sorted(call("log")))
call("meddle")
P("meddled", call("back"))
call("log")
focus.Position = V(0, 50, -20000) task.wait(7)
P("out", call("each", "Kinds"))
P("back out", call("back")) P("log out", sorted(call("log")))
bk.props.Color = Color3.new(1, 0, 0) bk.props:SetAttribute("N", 2) bk.props.value.Value = "two" bk.props.kid:Destroy() new("Folder", "added", bk.props)
bk.serverMoved.Parent = other bk.serverGone:Destroy() bk.serverNear.Position = V(0, 50, -20000) task.wait(1)
P("back changed", call("back")) P("log changed", sorted(call("log")))
focus.Position = at task.wait(1)
P("back in", call("back")) P("log in", sorted(call("log")))
bk.stay.Parent = nil task.wait(0.5) P("stay out", sorted(call("log"))) bk.stay.Parent = back task.wait(0.5) P("stay in", sorted(call("log")))
