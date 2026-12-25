-- On a floor.
local Run = game:GetService("RunService")
local me = game.Players.LocalPlayer
if not me.Character then me.CharacterAdded:Wait() end
local hum = me.Character:WaitForChild("Humanoid")
task.wait(3)
local c = require(me.PlayerScripts.PlayerModule):GetControls()
local k = c:GetClickToMoveController()
local NAMES = { "ShowPath", "WaypointTexture", "WaypointRadius", "EndWaypointTexture", "WaypointsAlwaysOnTop", "FailureAnimationEnabled", "IgnoredPartsTag", "UseDirectPath", "AgentSizeIncreaseFactor", "UnreachableWaypointTimeout", "UserJumpEnabled" }
local SET = { ShowPath = { false, true }, WaypointTexture = { "rbxassetid://5" }, WaypointRadius = { 3 }, EndWaypointTexture = { "rbxassetid://6" }, WaypointsAlwaysOnTop = { true }, FailureAnimationEnabled = { false }, IgnoredPartsTag = { "Tagged", "" }, UseDirectPath = { true, false }, AgentSizeIncreaseFactor = { 2, 1.4 }, UnreachableWaypointTimeout = { 3, 8 }, UserJumpEnabled = { false, true } }
local ok, why = pcall(function()
	for _, n in NAMES do
		local was = k["Get" .. n](k)
		local r = { tostring(was) }
		for _, v in SET[n] do local ok2, e = pcall(k["Set" .. n], k, v) table.insert(r, tostring(ok2 and tostring(k["Get" .. n](k)) or e)) end
		pcall(k["Set" .. n], k, was)
		P(n, table.concat(r, " "))
	end
	local r = {} for name, v in k do if not name:find("Time$") and type(v) ~= "function" and type(v) ~= "table" then table.insert(r, name .. "=" .. tostring(v)) end end table.sort(r) P("click fields", table.concat(r, " "))
	r = {} for name, v in c.activeController do if type(v) ~= "function" and type(v) ~= "table" then table.insert(r, name .. "=" .. tostring(v)) end end table.sort(r) P("keyboard fields", table.concat(r, " "))
	r = {} for name, v in c.vehicleController do table.insert(r, name .. "=" .. (if type(v) == "table" then "table" else tostring(v))) end table.sort(r) P("vehicle fields", table.concat(r, " "))
	r = {} for name, v in c.vehicleController.autoPilot do table.insert(r, name .. "=" .. tostring(v)) end table.sort(r) P("autopilot", table.concat(r, " "))
	P("torso", c:GetEstimatedVRTorsoFrame())
	P("vr", c:updateVRMoveVector(V(0, 0, -1)))
	-- Walks by its own MoveTo.
	local root = me.Character.HumanoidRootPart
	local ok3, e = pcall(k.MoveTo, k, root.Position + V(12, 0, 0), true) task.wait(1.5) P("MoveTo", ok3, e and tostring(e):sub(-60), root.Position.X > 8)
	-- Jump, as scripts read it.
	c:Disable() root.CFrame = CFrame.new(0, 4, 0) task.wait(1)
	for _, where in { "ground", "air", "sit", "no jump" } do
		if where == "air" then root.CFrame = CFrame.new(0, 60, 0) task.wait(0.5) elseif where == "sit" then root.CFrame = CFrame.new(0, 4, 0) task.wait(1) hum.Sit = true task.wait(0.3) elseif where == "no jump" then hum.JumpPower = 0 hum.UseJumpPower = true hum:SetStateEnabled(Enum.HumanoidStateType.Jumping, false) task.wait(0.5) end
		local log = {}
		hum.Jump = true table.insert(log, tostring(hum.Jump))
		for i = 1, 4 do Run.RenderStepped:Wait() table.insert(log, "r" .. tostring(hum.Jump)) Run.Heartbeat:Wait() table.insert(log, "h" .. tostring(hum.Jump) .. hum:GetState().Name) end
		P("Jump on " .. where, table.concat(log, " ")) task.wait(1.2)
	end
end)
P("ran", ok, why)
