local me = game:GetService("Players").LocalPlayer
local input = game:GetService("UserInputService")
local ask = game.ReplicatedStorage:WaitForChild("Ask")
local settings = UserSettings():GetService("UserGameSettings")
if not me.Character then
	me.CharacterAdded:Wait()
end
task.wait(2)
game.StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat, false)
local out = {}
local function main()
local cam = workspace.CurrentCamera
local character, root, hum
local O = Vector3.new(0, 500, 0)
local function v3(v)
	return string.format("%.3f,%.3f,%.3f", v.X + 0, v.Y + 0, v.Z + 0):gsub("%-0%.000", "0.000")
end
-- The camera from the root, what it looks at, and what goes with it.
local function tell(name, wait, from)
	task.wait(wait or 1)
	local base = (from or root).CFrame
	local rel = base:ToObjectSpace(cam.CFrame)
	local faded = {}
	for _, p in character:GetDescendants() do
		if p:IsA("BasePart") and p.LocalTransparencyModifier > 0 then
			table.insert(faded, string.format("%s %.2f", p.Name, p.LocalTransparencyModifier))
		end
	end
	table.sort(faded)
	local list = {
		v3(rel.Position),
		v3(rel.LookVector),
		"focus " .. v3(base:PointToObjectSpace(cam.Focus.Position)),
		string.format("far %.3f", (cam.CFrame.Position - cam.Focus.Position).Magnitude),
		input.MouseBehavior.Name,
		settings.RotationType.Name,
		`{#faded} faded{if #faded < 4 then " " .. table.concat(faded, " ") else " to " .. faded[1]:match("%S+$")}`,
	}
	table.insert(out, `{name} = {table.concat(list, " | ")}`)
end
local function load(rig)
	ask:InvokeServer("load", rig)
	repeat
		task.wait()
	until me.Character and me.Character:GetPivot().Position.Y > 400 and me.Character:FindFirstChild("HumanoidRootPart")
	character = me.Character
	root, hum = character.HumanoidRootPart, character:WaitForChild("Humanoid")
	task.wait(1)
end
local function pivot(cf)
	ask:InvokeServer("pivot", cf)
end
local HOME = CFrame.new(O + Vector3.new(0, 3, 0))
load("R15")
tell("R15", 2)
table.insert(out, `subject = {cam.CameraSubject == hum} {cam.CameraType.Name} {cam.FieldOfView} {me.CameraMode.Name} {me.CameraMinZoomDistance} {me.CameraMaxZoomDistance} {me.DevCameraOcclusionMode.Name} {me.DevComputerCameraMode.Name} {root.Size}`)

local function say(name, value)
	table.insert(out, `{name} = {value}`)
end

local function say(name, value)
	table.insert(out, `{name} = {value}`)
end
local render = game:GetService("RunService").RenderStepped
local function near(z)
	me.CameraMinZoomDistance = 0.5
	me.CameraMaxZoomDistance = z
	me.CameraMinZoomDistance = z
	task.wait(1.5)
end
-- The fade of the root, and the camera's distance, as they change.
local function follow(name, seconds, part)
	local seen, start, last = {}, os.clock(), nil
	while os.clock() - start < seconds do
		render:Wait()
		local s = string.format("%.2f:%.2f", (cam.CFrame.Position - cam.Focus.Position).Magnitude, (part or root).LocalTransparencyModifier)
		if s ~= last then
			table.insert(seen, s)
		end
		last = s
	end
	say(name, table.concat(seen, " ", 1, math.min(#seen, 40)))
end
near(1)
say("near", string.format("%.2f", root.LocalTransparencyModifier))
local own = Instance.new("Part")
own.Anchored, own.Position = true, O + Vector3.new(40, 3, 0)
own.Parent = workspace
cam.CameraSubject = own
follow("subject away", 1)
say("the part", string.format("%.2f", own.LocalTransparencyModifier))
cam.CameraSubject = hum
follow("subject back", 1)
for _, t in { "Scriptable", "Custom", "Fixed", "Custom", "Watch", "Custom", "Attach", "Custom", "Orbital", "Custom", "Track", "Custom", "Follow", "Custom" } do
	cam.CameraType = Enum.CameraType[t]
	follow(`{#out} {t}`, 0.7)
end
cam.CameraType = Enum.CameraType.Scriptable
task.wait(0.3)
cam.CameraSubject = own
follow("scriptable, subject away", 0.7)
cam.CameraSubject = hum
follow("scriptable, subject back", 0.7)
cam.CameraType = Enum.CameraType.Custom
follow("custom again", 0.7)
cam.CameraSubject = root
follow("the root as the subject", 0.7)
cam.CameraSubject = character
follow("the model as the subject", 0.7)
cam.CameraSubject = character:FindFirstChild("Head")
follow("the head as the subject", 0.7)
cam.CameraSubject = nil
follow("no subject", 0.7)
cam.CameraSubject = hum
follow("the humanoid as the subject", 0.7)
-- Modifiers of the place's own.
near(12)
root.LocalTransparencyModifier = 0.3
task.wait(0.3)
say("own modifier, away", string.format("%.2f", root.LocalTransparencyModifier))
near(1)
say("own modifier, near", string.format("%.2f", root.LocalTransparencyModifier))
root.LocalTransparencyModifier = 0.3
task.wait(0.3)
say("own modifier set near", string.format("%.2f", root.LocalTransparencyModifier))
near(12)
say("own modifier, away again", string.format("%.2f", root.LocalTransparencyModifier))
local late = Instance.new("Part")
late.LocalTransparencyModifier = 0.4
late.Parent = character
task.wait(0.3)
say("a part with a modifier added, away", string.format("%.2f %.2f", late.LocalTransparencyModifier, root.LocalTransparencyModifier))
late:Destroy()
near(1)
late = Instance.new("Part")
late.LocalTransparencyModifier = 0.4
late.Parent = character
follow("a part with a modifier added, near", 0.3, late)
late:Destroy()
-- Another character.
character.Archivable = true
local other = character:Clone()
other.Name = "Other"
other:PivotTo(HOME * CFrame.new(20, 0, 0))
for _, d in other:GetDescendants() do
	if d:IsA("BasePart") then
		d.LocalTransparencyModifier = 0
	end
end
other.Parent = workspace
cam.CameraSubject = other.Humanoid
follow("another character, its root", 0.7, other.HumanoidRootPart)
say("another character, my root", string.format("%.2f", root.LocalTransparencyModifier))
cam.CameraSubject = other
follow("another character's model, its root", 0.7, other.HumanoidRootPart)
cam.CameraSubject = hum
follow("back from it, its root", 0.7, other.HumanoidRootPart)
say("back from it, my root", string.format("%.2f", root.LocalTransparencyModifier))
-- Changes within a frame.
near(12)
me.CameraMaxZoomDistance, me.CameraMinZoomDistance = 400, 0.5
task.wait(1)
local function far()
	return string.format("%.3f", (cam.CFrame.Position - cam.Focus.Position).Magnitude)
end
say("free", far())
me.CameraMode = Enum.CameraMode.LockFirstPerson
me.CameraMode = Enum.CameraMode.Classic
task.wait(1)
say("first person and back at once", far())
me.CameraMinZoomDistance = 20
me.CameraMinZoomDistance = 0.5
task.wait(1)
say("a minimum and back at once", far())
me.CameraMaxZoomDistance = 5
me.CameraMaxZoomDistance = 400
task.wait(1)
say("a maximum and back at once", far())
-- Straight up and down.
for _, from in { Vector3.new(20, 0, 0), Vector3.new(0, 0, 20) } do
	for _, z in { 0.1, 1, 4, 5, 8, 12, -1, -8 } do
		for _, y in { 40, -40 } do
			cam.CFrame = CFrame.lookAt(root.Position + from, root.Position)
			task.wait(0.2)
			cam.CFrame = CFrame.lookAt(root.Position + Vector3.new(0, y, z), root.Position)
			task.wait(0.2)
			local rel = cam.CFrame
			say(`{#out} from {y} up and {z} after {from}`, `{v3(rel.LookVector)} | {v3(rel.UpVector)}`)
		end
	end
end

end
local ok, err = pcall(main)
if not ok then
	table.insert(out, "error = " .. tostring(err))
end
ask:InvokeServer("tell", table.concat(out, "\n"))
