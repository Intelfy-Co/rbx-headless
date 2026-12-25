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

local vi = input:CreateVirtualInput()
local log = {}
local function flush(name)
	table.insert(out, `{#out} {name} = {table.concat(log, ", ")} | {v3(cam.CFrame.LookVector)} | {input.MouseBehavior.Name}`)
	table.clear(log)
end
input.InputChanged:Connect(function(o, taken)
	table.insert(log, `{o.UserInputType.Name} {o.Position.X // 1},{o.Position.Y // 1},{o.Position.Z} by {o.Delta.X // 1},{o.Delta.Y // 1} {taken}`)
end)
local B2 = Enum.UserInputType.MouseButton2
local function move(x, y)
	vi:SendMousePosition(Vector2.new(x, y))
	task.wait(0.1)
end
move(800, 400)
flush("first move")
move(850, 420)
flush("moved")
vi:SendMouseButton(Vector2.new(850, 420), B2, true)
task.wait(0.1)
flush("right button down")
move(900, 440)
flush("dragged")
move(950, 460)
flush("dragged on")
vi:SendMouseButton(Vector2.new(950, 460), B2, false)
task.wait(0.1)
flush("right button up")
move(900, 440)
flush("moved back")
for _, b in { "LockCurrentPosition", "LockCenter", "Default" } do
	cam.CameraType = Enum.CameraType.Scriptable
	task.wait(0.1)
	input.MouseBehavior = Enum.MouseBehavior[b]
	task.wait(0.1)
	flush(b)
	move(940, 460)
	flush(b .. " moved")
	move(800, 400)
	flush(b .. " moved on")
	table.insert(out, `{#out} {b}'s place = {v3(Vector3.new(input:GetMouseLocation().X, input:GetMouseLocation().Y, 0))} by {input:GetMouseDelta()}`)
end
cam.CameraType = Enum.CameraType.Custom
-- Keys turn it.
for _, k in { "Left", "Right", "I", "O" } do
	vi:SendKey(true, Enum.KeyCode[k], false)
	task.wait(0.5)
	vi:SendKey(false, Enum.KeyCode[k], false)
	task.wait(0.5)
	local l = cam.CFrame.LookVector
	table.insert(out, string.format("held %s = turned about %d, far about %d", k, math.round(math.deg(math.atan2(-l.X, -l.Z)) / 10) * 10, math.round((cam.CFrame.Position - cam.Focus.Position).Magnitude)))
end
-- A seat that leans and drives off.
for _, class in { "VehicleSeat", "Seat" } do
	ask:InvokeServer("seat", class)
	task.wait(2)
	local seat = workspace.Seat
	tell("in a " .. class, 1, seat)
	vi:SendPointerAction(Vector2.new(700, 400), { Wheel = 1 })
	tell("wheel in a " .. class, 1, seat)
	vi:SendPointerAction(Vector2.new(700, 400), { Wheel = -2 })
	tell("wheel back in a " .. class, 1, seat)
	hum.Sit = false
	task.wait(1)
	table.insert(out, `subject out of a {class} = {cam.CameraSubject == hum} {cam.CameraType.Name}`)
	ask:InvokeServer("scrap")
end

end
local ok, err = pcall(main)
if not ok then
	table.insert(out, "error = " .. tostring(err))
end
ask:InvokeServer("tell", table.concat(out, "\n"))
