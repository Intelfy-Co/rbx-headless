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

	-- VoiceChatService. IsVoiceEnabledForUserIdAsync yields a frame and returns
	-- whether headless.voice[userId] is true, on a client for the LocalPlayer only and
	-- on the server for its players; while headless.voiceUnavailable is true it raises
	-- an error, as a failed HTTP call does. GetChatGroupsAsync runs on the server and,
	-- as in Studio, only in a Team Test, so it raises an error while headless.studio
	-- is true. Otherwise it yields a frame and returns each player's sorted chat group
	-- IDs from headless.chatGroups[userId]. Calls are appended to headless.voiceLookups.
	headless.voiceLookups = {}
	method("VoiceChatService", "IsVoiceEnabledForUserIdAsync", function(service, user)
		local id = tonumber(host.userIdOf(user))
		if not id then
			error(`Unable to cast {typeof(user)} to int64`, 2)
		end
		local me = sideOf(service)
		local dm = service:FindFirstAncestorOfClass("DataModel") or game
		if dm ~= game and (not me or me.UserId ~= id) then
			error("IsVoiceEnabledForUserIdAsync can only check the local player on the client", 2)
		elseif dm == game and not players:GetPlayerByUserId(id) then
			error("IsVoiceEnabledForUserIdAsync can only check players in this server", 2)
		end
		table.insert(headless.voiceLookups, { method = "IsVoiceEnabledForUserIdAsync", userId = id })
		env.task.wait()
		if headless.voiceUnavailable then
			error("IsVoiceEnabledForUserIdAsync: HTTP 503 (Service Unavailable)", 2)
		end
		return (headless.voice or {})[id] == true
	end)
	method("VoiceChatService", "GetChatGroupsAsync", function(service, list)
		if (service:FindFirstAncestorOfClass("DataModel") or game) ~= game then
			error("GetChatGroupsAsync can only be called from the server", 2)
		elseif type(list) ~= "table" then
			error(`Unable to cast {typeof(list)} to Instances`, 2)
		end
		for _, p in list do
			if typeof(p) ~= "Instance" or not p:IsA("Player") or p.Parent ~= players then
				error("GetChatGroupsAsync expects players in this server", 2)
			end
		end
		if headless.studio then
			error("GetChatGroupsAsync is only available in Team Test", 2)
		end
		table.insert(headless.voiceLookups, { method = "GetChatGroupsAsync", players = table.clone(list) })
		env.task.wait()
		local out = {}
		for i, p in list do
			local groups = {}
			for _, g in (headless.chatGroups or {})[p.UserId] or {} do
				table.insert(groups, tostring(g))
			end
			table.sort(groups)
			out[i] = groups
		end
		return out
	end)
end
