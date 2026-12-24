-- Joints and constraints kept away from what they join.
local Players, RS = game:GetService("Players"), game:GetService("ReplicatedStorage")
Players.CharacterAutoLoads = false
workspace.Gravity = 0
local ask = Instance.new("RemoteFunction") ask.Name = "Ask"
local ready = Instance.new("RemoteEvent") ready.Name = "Ready"
Instance.new("RemoteEvent", RS).Name = "Say"
local function part(name, at, parent, size, loose)
	local p = Instance.new("Part") p.Name, p.Anchored, p.CanCollide, p.Size, p.Position = name, not loose, false, size or Vector3.one, at p.Parent = parent return p
end
local function new(class, name, parent, props) local o = Instance.new(class) o.Name = name for k, v in props or {} do o[k] = v end o.Parent = parent return o end
local V = Vector3.new
local at = V(0, 50, -4096)
local near, far = at + V(12, 0, 0), at + V(700, 0, 0)
new("Folder", "Start", workspace)
new("Folder", "Refs", workspace)
local box = new("Folder", "Links", workspace)
local host = part("host", near, box)
local farHost = part("farHost", far, box)
local function wc(a, b, parent, name) new("WeldConstraint", name, parent, { Part0 = a, Part1 = b }) end
local function rope(a, b, parent, name) new("RopeConstraint", name, parent, { Attachment0 = new("Attachment", "at", a), Attachment1 = new("Attachment", "at", b), Length = 5000 }) end
local function ropeOff(a, b, parent, name) new("RopeConstraint", name, parent, { Attachment0 = new("Attachment", "at", a), Attachment1 = new("Attachment", "at", b), Length = 5000, Enabled = false }) end
local function motor(a, b, parent, name) new("Motor6D", name, parent, { Part0 = a, Part1 = b, C0 = a.CFrame:ToObjectSpace(b.CFrame) }) end
local function align(a, b, parent, name) new("AlignOrientation", name, parent, { Attachment0 = new("Attachment", "at", a), Attachment1 = new("Attachment", "at", b) }) end
local function none(a, b, parent, name) new("NoCollisionConstraint", name, parent, { Part0 = a, Part1 = b }) end
for kind, link in { wc = wc, rope = rope, off = ropeOff, motor = motor, align = align, none = none } do
	for _, c in { { "LnLn", true, near, true, near }, { "LfLf", true, far, true, far }, { "LnLf", true, near, true, far }, { "FnLf", false, near, true, far }, { "LnFf", true, near, false, far }, { "FnFf", false, near, false, far }, { "FfFf", false, far, false, far }, { "LfFf", true, far, false, far } } do
		local n = kind .. c[1]
		local f = new("Folder", n, box)
		local a, b = part("A", c[3], f, nil, c[2]), part("B", c[5], f, nil, c[4])
		link(a, b, f, "inFolder")
		local a2, b2 = part("A2", c[3], f, nil, c[2]), part("B2", c[5], f, nil, c[4])
		link(a2, b2, host, n .. "inHost")
		local a3, b3 = part("A3", c[3], f, nil, c[2]), part("B3", c[5], f, nil, c[4])
		link(b3, a3, a3, "inA")
	end
end
new("WeldConstraint", "half", box, { Part0 = host }) new("WeldConstraint", "bare", box)
local focus = part("Focus", V(0, 50, -20000), workspace)
ask.Parent = RS
ready.Parent = RS
local player = ready.OnServerEvent:Wait()
local function call(...) return ask:InvokeClient(player, ...) end
local function all(name)
	local s = call("tree", "Links")
	for w in string.gmatch(string.sub(s, 7, -2), "[^{} ]+%b{}") do local k, v = string.match(w, "^(%w+)(%b{})$") if k then P(name .. " " .. k, v) end end
	P(name .. " rest", (string.gsub(s, "[^{} ]+%b{}", "")))
end
player.ReplicationFocus = focus task.wait(1.5)
all("before")
focus.Position = at task.wait(1)
all("near")
focus.Position = V(0, 50, -20000) task.wait(6.5)
all("away")
