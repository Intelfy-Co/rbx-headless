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
load("R6")
tell("R6", 2)
load("R15")
tell("R15", 2)
table.insert(out, `subject = {cam.CameraSubject == hum} {cam.CameraType.Name} {cam.FieldOfView} {me.CameraMode.Name} {me.CameraMinZoomDistance} {me.CameraMaxZoomDistance} {me.DevCameraOcclusionMode.Name} {me.DevComputerCameraMode.Name} {root.Size}`)
-- The zoom limits.
for _, z in { { 5, 400 }, { 20, 400 }, { 20, 20 }, { 0.5, 8 }, { 0.5, 1 }, { 0.5, 0.9 }, { 0.5, 0.5 }, { 0.5, 400 }, { 3, 400 }, { 0.5, 400 }, { 15, 10 } } do
	me.CameraMinZoomDistance, me.CameraMaxZoomDistance = z[1], z[2]
	tell(`{#out} zoom {z[1]} to {z[2]}`, 2)
end
me.CameraMinZoomDistance, me.CameraMaxZoomDistance = 0.5, 400
me.CameraMode = Enum.CameraMode.LockFirstPerson
tell("first person", 2)
me.CameraMode = Enum.CameraMode.Classic
tell("classic again", 2)
-- Character parts fade as the camera nears.
for _, z in { 1.2, 1.5, 1.8, 2, 2.5, 3, 4, 12.5 } do
	me.CameraMaxZoomDistance, me.CameraMinZoomDistance = z, z
	tell("near " .. z, 2)
end
me.CameraMaxZoomDistance, me.CameraMinZoomDistance = 400, 0.5
-- The offset and the subject.
hum.CameraOffset = Vector3.new(1, 2, 3)
tell("offset")
pivot(HOME * CFrame.Angles(0, 1, 0))
tell("offset, turned")
hum.CameraOffset = Vector3.zero
tell("no offset, turned")
pivot(HOME)
tell("turned back")
local block = Instance.new("Part")
block.Name, block.Anchored, block.Size, block.CFrame = "Block", true, Vector3.new(4, 6, 2), CFrame.new(O + Vector3.new(20, 10, 0)) * CFrame.Angles(0.3, 0.5, 0)
block.Parent = workspace
cam.CameraSubject = block
tell("a part", 1, block)
local model = Instance.new("Model")
model.Parent = workspace
block.Parent = model
cam.CameraSubject = model
tell("a model", 1, block)
model.PrimaryPart = block
block.PivotOffset = CFrame.new(1, 1, 1)
tell("a model with a pivot", 1, block)
cam.CameraSubject = nil
tell("nothing")
cam.CameraSubject = hum
tell("the character again")
-- Types.
local function types(name)
	for _, t in { "Attach", "Watch", "Track", "Follow", "Orbital", "Fixed", "Custom" } do
		cam.CameraType = Enum.CameraType[t]
		tell(`{name} {t}`)
		pivot(HOME * CFrame.new(3, 0, -4) * CFrame.Angles(0, 0.7, 0))
		tell(`{name} {t}, moved`, 1.5)
		pivot(HOME)
		tell(`{name} {t}, back`, 1.5)
	end
end
types("type")
cam.CameraType = Enum.CameraType.Scriptable
cam.CFrame = CFrame.new(O + Vector3.new(30, 30, 30))
tell("scriptable")
cam.CameraType = Enum.CameraType.Custom
tell("custom from elsewhere")
cam.CFrame = CFrame.lookAt(root.Position + Vector3.new(20, 0, 0), root.Position)
tell("set to look from the side")
cam.CFrame = CFrame.lookAt(root.Position + Vector3.new(0, 40, 1), root.Position)
tell("set to look from above")
cam.CFrame = CFrame.lookAt(root.Position + Vector3.new(0, -40, 1), root.Position)
tell("set to look from below")
cam.CFrame = CFrame.lookAt(root.Position + Vector3.new(0, 4, 12), root.Position) * CFrame.Angles(0, 0, 0.5)
tell("set to lean")
for _, mode in { "Classic", "Follow", "Orbital", "CameraToggle", "UserChoice" } do
	ask:InvokeServer("set", { "DevComputerCameraMode", Enum.DevComputerCameraMovementMode[mode] })
	tell("mode " .. mode)
	pivot(HOME * CFrame.new(3, 0, -4) * CFrame.Angles(0, 0.7, 0))
	tell(`mode {mode}, moved`, 1.5)
	pivot(HOME)
	tell(`mode {mode}, back`, 1.5)
end

end
local ok, err = pcall(main)
if not ok then
	table.insert(out, "error = " .. tostring(err))
end
ask:InvokeServer("tell", table.concat(out, "\n"))
