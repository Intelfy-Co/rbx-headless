-- On a floor.
local UIS, Players = game:GetService("UserInputService"), game:GetService("Players")
local me = Players.LocalPlayer
game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.Chat, false)
if not me.Character then me.CharacterAdded:Wait() end
local hum = me.Character:WaitForChild("Humanoid")
local ev = game.ReplicatedStorage:WaitForChild("Do")
task.wait(3)
local vi = UIS:CreateVirtualInput()
local function key(k, down) vi:SendKey(down, Enum.KeyCode[k], false) end
local function v3(v) return string.format("%.2f,%.2f,%.2f", v.X, v.Y, v.Z) end
local cam = workspace.CurrentCamera
local c = require(me.PlayerScripts.PlayerModule):GetControls()
local ok, why = pcall(function()
	P("before", c.vehicleController.enabled, c.vehicleController.autoPilot and "auto", c.humanoidSeatedConn.Connected)
	ev:FireServer("sit") task.wait(1) local seat = hum.SeatPart
	for _, set in { { "W" }, { "S" }, { "A" }, { "D" }, { "Up" }, { "Down" }, { "Left" }, { "Right" }, { "W", "Left" }, { "W", "Right" }, { "W", "D" }, { "A", "Right" }, { "ButtonR2" }, { "ButtonL2" }, { "ButtonLeft" }, { "ButtonRight" }, { "I" } } do
		local before = cam.CFrame.LookVector
		for _, k in set do key(k, true) end task.wait(0.2)
		local vc = c.vehicleController
		P("seat " .. table.concat(set, "+"), seat.Throttle, seat.Steer, string.format("%.2f %.2f", seat.ThrottleFloat, seat.SteerFloat), "turned", (cam.CFrame.LookVector - before).Magnitude > 0.02, vc.enabled, vc.throttle, vc.steer, vc.acceleration, vc.decceleration, vc.turningLeft, vc.turningRight, v3(vc.vehicleMoveVector), v3(c.inputMoveVector), v3(c:GetMoveVector()), v3(hum.MoveDirection))
		for _, k in set do key(k, false) end task.wait(0.2)
	end
	P("let go", seat.Throttle, seat.Steer, v3(c.vehicleController.vehicleMoveVector))
	key("W", true) task.wait(0.1) c:Disable() task.wait(0.1) P("disabled", seat.Throttle, c.vehicleController.enabled) key("W", false) c:Enable() task.wait(0.1) key("W", true) task.wait(0.1) P("enabled", seat.Throttle, c.vehicleController.enabled)
	key("Space", true) task.wait(0.1) key("Space", false) key("W", false) task.wait(0.5) P("jumped out", hum.Sit, c.vehicleController.enabled, seat.Throttle)
	for _, k in { "ButtonLeft", "ButtonRight", "Left", "Right" } do
		local function heading() local l = cam.CFrame.LookVector return math.deg(math.atan2(-l.X, -l.Z)) end
		task.wait(0.3) local from = heading() key(k, true) task.wait(0.5) key(k, false) task.wait(0.2) local by = (heading() - from + 180) % 360 - 180
		P("camera " .. k, math.round(by / 5) * 5)
	end
end)
P("ran", ok, why)
