-- On a floor.
local UIS, Players = game:GetService("UserInputService"), game:GetService("Players")
local Run = game:GetService("RunService")
local me = Players.LocalPlayer
game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.Chat, false)
if not me.Character then me.CharacterAdded:Wait() end
local root = me.Character:WaitForChild("HumanoidRootPart")
local hum = me.Character:WaitForChild("Humanoid")
task.wait(3)
local vi = UIS:CreateVirtualInput()
local function key(k, down) vi:SendKey(down, Enum.KeyCode[k], false) end
local module = me.PlayerScripts:WaitForChild("PlayerModule")
local pm = require(module)
local c = pm:GetControls()
local function v3(v) return if typeof(v) == "Vector3" then string.format("%.2f,%.2f,%.2f", v.X, v.Y, v.Z) else tostring(v) end
local function keys(t)
	local out, seen = {}, {}
	local at = t
	while type(at) == "table" do
		for k, v in at do if type(k) == "string" and not seen[k] then seen[k] = true table.insert(out, k .. ":" .. typeof(v)) end end
		local m = getmetatable(at) at = type(m) == "table" and m.__index or nil
		if type(at) ~= "table" then break end
	end
	table.sort(out) return table.concat(out, " ")
end
local ok, why = pcall(function()
	P("same", pm == require(module), pm:GetControls() == c, pm.controls == c, pm:GetCameras() == pm.cameras, #keys(pm:GetCameras()))
	P("active", keys(c.activeController))
	P("vehicle", keys(c.vehicleController))
	P("click", keys(c:GetClickToMoveController()), keys(pm:GetClickToMoveController() or {}) == keys(c:GetClickToMoveController()))
	local kinds = {} for k, v in c.controllers do table.insert(kinds, typeof(k) .. ":" .. typeof(v) .. ":" .. tostring(v == c.activeController)) end table.sort(kinds) P("controllers", table.concat(kinds, " "))
	P("get active", c:GetActiveController() == c.activeController, type(c.activeControlModule))
	P("is move", c.moveFunction == me.Move)
	P("fields", c.controlsEnabled, c.currentTorsoAngle, c.humanoid == hum, typeof(c.humanoidSeatedConn), v3(c.inputMoveVector), c.playerGui == me.PlayerGui)
	P("idle", v3(c:GetMoveVector()), v3(c.activeController:GetMoveVector()), c.activeController:IsMoveVectorCameraRelative(), c.activeController:GetIsJumping())
	for _, set in { { "W" }, { "S" }, { "A" }, { "D" }, { "W", "D" }, { "S", "A" }, { "W", "S" }, { "A", "D" }, { "W", "A", "D" }, { "Up" }, { "Down" }, { "Left" }, { "Right" }, { "Up", "W" }, { "Space" } } do
		for _, k in set do key(k, true) end
		local now = v3(c:GetMoveVector())
		task.wait(0.1)
		P("held " .. table.concat(set, "+"), now, v3(c:GetMoveVector()), v3(c.inputMoveVector), v3(c.activeController.moveVector), c.activeController:GetIsJumping(), v3(hum.MoveDirection))
		for _, k in set do key(k, false) end
		task.wait(0.1)
		P("let go " .. table.concat(set, "+"), v3(c:GetMoveVector()), v3(c.inputMoveVector))
		task.wait(if set[1] == "Space" then 1 else 0)
	end
	key("W", true) task.wait(0.1)
	c:Disable()
	P("disable at once", c.controlsEnabled, c.activeController.enabled, v3(c:GetMoveVector()), v3(hum.MoveDirection))
	task.wait(0.1)
	P("disabled", v3(c:GetMoveVector()), v3(c.inputMoveVector), v3(hum.MoveDirection))
	c:Enable()
	P("enable at once", c.controlsEnabled, c.activeController.enabled, v3(c:GetMoveVector()))
	task.wait(0.1)
	P("enabled, W still held", v3(c:GetMoveVector()), v3(hum.MoveDirection))
	key("W", false) task.wait(0.1)
	key("W", true) task.wait(0.1)
	P("W again", v3(c:GetMoveVector()), v3(hum.MoveDirection))
	c:Enable(false) task.wait(0.1)
	P("Enable(false)", c.controlsEnabled, v3(c:GetMoveVector()), v3(hum.MoveDirection))
	key("W", false) c:Enable(true) task.wait(0.1)
	c:Disable()
	key("D", true) task.wait(0.1)
	P("pressed while disabled", v3(c:GetMoveVector()), v3(hum.MoveDirection))
	c:Enable() task.wait(0.1)
	P("then enabled", v3(c:GetMoveVector()), v3(hum.MoveDirection))
	key("D", false) task.wait(0.1)
	-- Its own move function.
	local calls, args = 0, {}
	local was = c.moveFunction
	c.moveFunction = function(...) calls += 1 args = table.pack(...) end
	task.wait(0.2)
	P("own function, idle", calls > 8, args.n, args[1] == me, v3(args[2]), args[3])
	key("W", true) task.wait(0.2)
	P("own function, W", args.n, args[1] == me, v3(args[2]), args[3], v3(hum.MoveDirection))
	calls = 0 c:Disable() P("own function, disable", calls, v3(args[2]), args[3], args.n) task.wait(0.1) P("own function, disabled", calls)
	key("W", false) c:Enable() c.moveFunction = was
	c.moveFunction = function(player, dir, relative) was(player, -dir, relative) end
	key("W", true) task.wait(0.2) P("backwards", v3(hum.MoveDirection)) key("W", false) c.moveFunction = was task.wait(0.1)
	local cam = workspace.CurrentCamera cam.CameraType = Enum.CameraType.Scriptable cam.CFrame = CFrame.lookAt(V(0, 20, 0), V(10, 20, 0)) task.wait(0.1)
	key("W", true) task.wait(0.1) P("another camera", v3(c:GetMoveVector()), v3(c.inputMoveVector), v3(hum.MoveDirection)) key("W", false) task.wait(0.1)
	-- Writes to an active controller.
	P("new", type(c.new), type(pm.new))
	P("raw", v3(c:calculateRawMoveVector(hum, V(0, 0, -1))), v3(c:calculateRawMoveVector(hum, V(1, 0, 0))))
	c.activeController.moveVector = V(1, 0, 0) task.wait(0.1) P("written", v3(c:GetMoveVector()), v3(hum.MoveDirection)) c.activeController.moveVector = V(0, 0, 0)
	c.activeController.isJumping = true task.wait(0.05) P("jump written", c.activeController:GetIsJumping(), hum:GetState().Name, hum.Jump) c.activeController.isJumping = false task.wait(1)
	hum.Jump = true task.wait(0.03) P("Jump by script", hum:GetState().Name) task.wait(1)
	me.PlayerScripts.PlayerModule.Parent = nil
	key("D", true) task.wait(0.1) P("module taken out", v3(hum.MoveDirection)) key("D", false)
end)
P("ran", ok, why)
