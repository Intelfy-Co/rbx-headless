-- Platform services that reach devices or Roblox's web services, from fixtures.
return function(host, env)
	local method, event, headless = host.method, host.event, env.headless
	local players = game:GetService("Players")
	-- The DataModel a service belongs to, and its LocalPlayer's original Player on a
	-- client.
	local function sideOf(service)
		local dm = service:FindFirstAncestorOfClass("DataModel") or game
		if dm == game then
			return nil
		end
		local me = dm:GetService("Players").LocalPlayer
		return me and (host.original(me) or me)
	end
	local function enumArg(value, enum, name)
		if typeof(value) == "EnumItem" and value.EnumType == enum then
			return value
		end
		for _, item in enum:GetEnumItems() do
			if item.Name == value or item.Value == value then
				return item
			end
		end
		error(`Unable to cast {typeof(value)} to {name}`, 3)
	end

	-- HapticService works on clients, for the player's devices. A connected gamepad
	-- supports the Large and Small motors, unless headless.haptics[userId] maps
	-- UserInputType names to the motor names a device supports. SetMotor keeps the
	-- first value for GetMotor and appends {player, inputType, motor, value} to
	-- headless.motors. The server has no devices: nothing is supported, SetMotor does
	-- nothing and GetMotor returns nothing.
	headless.motors = {}
	local values = {}
	local function supports(player, service, kind, motor)
		local fixture = (headless.haptics or {})[player.UserId]
		local list
		if type(fixture) == "table" and fixture[kind.Name] ~= nil then
			list = fixture[kind.Name]
		elseif kind.Name:match("^Gamepad%d+$") then
			local input = service.Parent:GetService("UserInputService")
			list = if input:GetGamepadConnected(kind) then { "Large", "Small" } else {}
		else
			list = {}
		end
		if motor == nil then
			return #list > 0
		end
		return table.find(list, motor.Name) ~= nil
	end
	method("HapticService", "IsVibrationSupported", function(service, kind)
		kind = enumArg(kind, Enum.UserInputType, "UserInputType")
		local player = sideOf(service)
		return player ~= nil and supports(player, service, kind)
	end)
	method("HapticService", "IsMotorSupported", function(service, kind, motor)
		kind = enumArg(kind, Enum.UserInputType, "UserInputType")
		motor = enumArg(motor, Enum.VibrationMotor, "VibrationMotor")
		local player = sideOf(service)
		return player ~= nil and supports(player, service, kind, motor)
	end)
	method("HapticService", "SetMotor", function(service, kind, motor, value)
		kind = enumArg(kind, Enum.UserInputType, "UserInputType")
		motor = enumArg(motor, Enum.VibrationMotor, "VibrationMotor")
		if type(value) ~= "number" then
			error(`Unable to cast {typeof(value)} to float`, 2)
		end
		local player = sideOf(service)
		if not player then
			return
		end
		values[player] = values[player] or {}
		values[player][kind.Name .. "/" .. motor.Name] = value
		table.insert(headless.motors, { player = player, inputType = kind, motor = motor, value = value })
	end)
	method("HapticService", "GetMotor", function(service, kind, motor)
		kind = enumArg(kind, Enum.UserInputType, "UserInputType")
		motor = enumArg(motor, Enum.VibrationMotor, "VibrationMotor")
		local player = sideOf(service)
		local set = player and values[player]
		return if set then set[kind.Name .. "/" .. motor.Name] else nil
	end)
	players.PlayerRemoving:Connect(function(player)
		values[player] = nil
	end)

	-- ExperienceNotificationService works on clients, for the LocalPlayer.
	-- CanPromptOptInAsync yields a frame and is true unless
	-- headless.notificationPrompts[userId] is false or the player has opted in;
	-- while headless.notificationsUnavailable is true it raises an error, as a failed
	-- request does. PromptOptIn shows the prompt when the player can be prompted and
	-- appends the UserId to headless.notificationOptInPrompts. On the next frame the
	-- player closes it, opting in when headless.notificationOptIns[userId] is true,
	-- which records headless.notificationsEnabled[userId], and OptInPromptClosed fires
	-- on the client.
	headless.notificationOptInPrompts, headless.notificationsEnabled = {}, {}
	local function localPlayer(service, name)
		local player = sideOf(service)
		if not player then
			error(`{name} can only be called from a LocalScript`, 3)
		end
		return player
	end
	local function canPrompt(player)
		local id = player.UserId
		return (headless.notificationPrompts or {})[id] ~= false and not headless.notificationsEnabled[id]
	end
	local open = {}
	host.property("ExperienceNotificationService", "OptInPromptClosed", function(o)
		return event(o, "OptInPromptClosed")
	end)
	method("ExperienceNotificationService", "CanPromptOptInAsync", function(service)
		local player = localPlayer(service, "CanPromptOptInAsync")
		env.task.wait()
		if headless.notificationsUnavailable then
			error("CanPromptOptInAsync: HTTP 503 (Service Unavailable)", 2)
		end
		return canPrompt(player)
	end)
	method("ExperienceNotificationService", "PromptOptIn", function(service)
		local player = localPlayer(service, "PromptOptIn")
		if open[player] or not canPrompt(player) then
			return
		end
		open[player] = true
		table.insert(headless.notificationOptInPrompts, player.UserId)
		env.task.defer(function()
			open[player] = nil
			if (headless.notificationOptIns or {})[player.UserId] == true then
				headless.notificationsEnabled[player.UserId] = true
			end
			if not host.isDestroyed(service) then
				event(service, "OptInPromptClosed"):fire()
			end
		end)
	end)
end
