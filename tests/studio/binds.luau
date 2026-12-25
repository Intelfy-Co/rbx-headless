-- On a floor.
local UIS, Players = game:GetService("UserInputService"), game:GetService("Players")
local CAS = game:GetService("ContextActionService")
local me = Players.LocalPlayer
game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.Chat, false)
if not me.Character then me.CharacterAdded:Wait() end
local ev = game.ReplicatedStorage:WaitForChild("Do")
task.wait(4)
local last = {}
local function list(name)
	local lines, now = {}, {}
	for k, i in CAS:GetAllBoundActionInfo() do
		local inputs = {} for _, x in i.inputTypes do table.insert(inputs, tostring(x)) end
		local s = `{k}: {i.priorityLevel} {i.stackOrder ~= nil} {i.createTouchButton} {tostring(i.title)} {tostring(i.description)} {tostring(i.image)} [{table.concat(inputs, ",")}]`
		now[k] = s
		if last[k] ~= s then table.insert(lines, "+" .. s) end
	end
	for k in last do if not now[k] then table.insert(lines, "-" .. k) end end
	last = now table.sort(lines)
	P(name, #lines, "\n   " .. table.concat(lines, "\n   "))
end
local ok, why = pcall(function()
	list("start")
	local order = {} for k, i in CAS:GetAllBoundActionInfo() do table.insert(order, { k, i.priorityLevel, i.stackOrder }) end
	table.sort(order, function(a, b) return a[2] < b[2] or a[2] == b[2] and a[3] < b[3] end)
	local names = {} for _, o in order do table.insert(names, o[1]) end P("stack order", table.concat(names, " "))
	local c = require(me.PlayerScripts.PlayerModule):GetControls()
	c:Disable() task.wait(0.1) list("disabled")
	c:Enable() task.wait(0.1) list("enabled")
	ev:FireServer("mode", Enum.DevComputerMovementMode.Scriptable) task.wait(0.5) list("Scriptable") P("active controller", c.activeController ~= nil, c.controlsEnabled)
	ev:FireServer("mode", Enum.DevComputerMovementMode.ClickToMove) task.wait(0.5) list("ClickToMove") P("active is click", c.activeController == c:GetClickToMoveController())
	ev:FireServer("mode", Enum.DevComputerMovementMode.UserChoice) task.wait(0.5) list("UserChoice")
	ev:FireServer("lock", false) task.wait(0.5) list("no mouse lock")
	ev:FireServer("lock", true) task.wait(0.5) list("mouse lock")
	workspace.CurrentCamera.CameraType = Enum.CameraType.Scriptable task.wait(0.3) list("Scriptable camera")
	workspace.CurrentCamera.CameraType = Enum.CameraType.Custom task.wait(0.3) list("Custom camera")
	ev:FireServer("sit") task.wait(1) list("in a vehicle seat")
	me.Character.Humanoid.Sit = false task.wait(0.5) list("out of it")
	me.Character.Humanoid:EquipTool(me.Backpack:FindFirstChild("T")) task.wait(0.3) list("tool in hand")
	me.Character.Humanoid:UnequipTools() task.wait(0.3) list("tool put away")
	me.CameraMode = Enum.CameraMode.LockFirstPerson task.wait(0.5) list("first person")
	me.CameraMode = Enum.CameraMode.Classic task.wait(0.5) list("third person")
	game:GetService("GuiService").TouchControlsEnabled = false task.wait(0.2) list("no touch controls")
end)
P("ran", ok, why)
