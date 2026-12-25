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
cam.CFrame = CFrame.lookAt(root.Position + Vector3.new(0, 1.5, 12), root.Position + Vector3.new(0, 1.5, 0))
-- Mouse lock.
ask:InvokeServer("set", { "DevEnableMouseLock", true })
table.insert(out, `control mode = {settings.ControlMode.Name}`)
tell("mouse lock allowed")
local vi = input:CreateVirtualInput()
local function key(code)
	vi:SendKey(true, code, false)
	task.wait(0.05)
	vi:SendKey(false, code, false)
end
key(Enum.KeyCode.LeftShift)
tell("mouse locked")
hum.CameraOffset = Vector3.new(1, 0, 0)
tell("mouse locked with an offset")
hum.CameraOffset = Vector3.zero
key(Enum.KeyCode.LeftShift)
tell("mouse free")
-- Turning with the right button, and the wheel.
vi:SendMousePosition(Vector2.new(800, 400))
task.wait(0.1)
vi:SendMouseButton(Vector2.new(800, 400), Enum.UserInputType.MouseButton2, true)
tell("right button down", 0.3)
vi:SendMousePosition(Vector2.new(850, 400))
tell("dragged across", 0.3)
vi:SendMousePosition(Vector2.new(850, 440))
tell("dragged down", 0.3)
vi:SendMouseButton(Vector2.new(850, 440), Enum.UserInputType.MouseButton2, false)
tell("right button up", 0.3)
vi:SendMousePosition(Vector2.new(700, 400))
tell("moved without it", 0.3)
for _, n in { 1, 1, 3, -1, -5, -30, 40, -2 } do
	vi:SendPointerAction(Vector2.new(700, 400), { Wheel = n })
	tell(`{#out} wheel {n}`, 1.5)
end
me.CameraMinZoomDistance = 12.5
task.wait(1)
me.CameraMinZoomDistance = 0.5
tell("zoom put back", 1)
-- Seats and the end.
for _, class in { "VehicleSeat", "Seat" } do
	ask:InvokeServer("seat", class)
	task.wait(1)
	table.insert(out, `subject in a {class} = {cam.CameraSubject and cam.CameraSubject.ClassName}`)
	tell(`in a {class}`, 3, workspace.Seat)
	hum.Sit = false
	task.wait(0.5)
	workspace.Seat.Name = "Used"
end
load("R15")
tell("a new character", 2)

load("R15")
cam.CFrame = CFrame.lookAt(root.Position + Vector3.new(0, 4, 12), root.Position)
for _, mode in { "Classic", "Follow", "Orbital", "CameraToggle", "UserChoice" } do
	ask:InvokeServer("set", { "DevComputerCameraMode", Enum.DevComputerCameraMovementMode[mode] })
	tell("mode " .. mode)
	pivot(HOME * CFrame.new(3, 0, -4) * CFrame.Angles(0, 0.7, 0))
	tell(`mode {mode}, moved`, 1.5)
	pivot(HOME)
	tell(`mode {mode}, back`, 1.5)
end

-- The same settings written again, by a LocalScript.
for _, name in { "AllTutorialsDisabled", "CameraMode", "CameraYInverted", "ChatVisible", "ComputerCameraMovementMode", "ComputerMovementMode", "ControlMode", "Fullscreen", "GamepadCameraSensitivity", "GraphicsQualityLevel", "HasEverUsedVR", "MasterVolume", "MouseSensitivity", "OnboardingsCompleted", "RCCProfilerRecordFrameRate", "ReducedMotion", "PreferredTransparency", "RotationType", "SavedQualityLevel", "TouchCameraMovementMode", "TouchMovementMode", "UsedCoreGuiIsVisibleToggle", "UsedCustomGuiIsVisibleToggle", "UsedHideHudShortcut", "VignetteEnabled", "VREnabled", "VRSmoothRotationEnabled" } do
	local value
	local ok, err = pcall(function()
		value = settings[name]
	end)
	local okay, other = pcall(function()
		settings[name] = value
	end)
	table.insert(out, `setting {name} = {if ok then "read" else err} | {if okay then "written" else other}`)
end

end
local ok, err = pcall(main)
if not ok then
	table.insert(out, "error = " .. tostring(err))
end
ask:InvokeServer("tell", table.concat(out, "\n"))
