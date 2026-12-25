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


local own = Instance.new("Part")
own.Name, own.Anchored, own.Position, own.Parent = "Own", true, O + Vector3.new(0, 5, 40), workspace
local log = {}
cam:GetPropertyChangedSignal("CameraSubject"):Connect(function()
	table.insert(log, `subject {cam.CameraSubject and cam.CameraSubject.Name}`)
end)
hum:GetPropertyChangedSignal("SeatPart"):Connect(function()
	table.insert(log, `seat {hum.SeatPart and hum.SeatPart.Name}`)
end)
hum.Seated:Connect(function(on)
	table.insert(log, `seated {on}`)
end)
hum:GetPropertyChangedSignal("Sit"):Connect(function()
	table.insert(log, `sit {hum.Sit}`)
end)
local function flush(name)
	table.insert(out, `{#out} {name} = {table.concat(log, ", ")} | {cam.CameraSubject and cam.CameraSubject.Name} {cam.CameraType.Name}`)
	table.clear(log)
end
local function sit(class)
	ask:InvokeServer("seat", class)
	task.wait(1.5)
	flush("sat")
end
local function stand()
	hum.Sit = false
	task.wait(1)
	flush("stood")
	ask:InvokeServer("drop")
	ask:InvokeServer("hold")
	pivot(HOME)
	task.wait(0.5)
	table.clear(log)
end
sit("VehicleSeat")
stand()
cam.CameraSubject = own
sit("VehicleSeat")
stand()
cam.CameraSubject = hum
sit("VehicleSeat")
cam.CameraSubject = own
stand()
cam.CameraSubject = hum
cam.CameraType = Enum.CameraType.Scriptable
sit("VehicleSeat")
stand()
cam.CameraType = Enum.CameraType.Custom
sit("Seat")
stand()
cam.CameraSubject = own
sit("Seat")
stand()
cam.CameraSubject = hum
sit("VehicleSeat")
workspace.Seat.Name = "Gone"
ask:InvokeServer("drop")
task.wait(1)
flush("the seat destroyed")
sit("VehicleSeat")
ask:InvokeServer("kill")
task.wait(1)
flush("died in it")

end
local ok, err = pcall(main)
if not ok then
	table.insert(out, "error = " .. tostring(err))
end
ask:InvokeServer("tell", table.concat(out, "\n"))
