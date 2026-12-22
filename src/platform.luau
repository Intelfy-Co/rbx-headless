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
	-- The older service answers clients only, about their own player.
	method("VoiceChatInternal", "IsVoiceEnabledForUserIdAsync", function(service, id)
		local me = sideOf(service)
		if (service:FindFirstAncestorOfClass("DataModel") or game) == game then
			error("VoiceChatService:IsVoiceEnabledForUserIdAsync() is not yet implemented on the server", 0)
		elseif not me or me.UserId ~= id then
			error("VoiceChatService:IsVoiceEnabledForUserIdAsync() cannot access eligibility info for other users", 0)
		end
		env.task.wait()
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

	-- AdService. Ads never reach Roblox's ad network; fixtures decide what happens.
	-- headless.adAvailability, an AdAvailabilityResult (or its name) for everyone or a
	-- table of them by UserId, answers GetAdAvailabilityNowAsync, NoFill by default.
	-- An IsAvailable answer readies one ad for ShowRewardedVideoAdAsync, which plays it
	-- for headless.adLength virtual seconds (30 by default) and returns the ShowAdResult
	-- headless.adResults gives in the same way, ShowCompleted by default. A completed ad
	-- grants its developer product through the receipt handlers with the AdReward
	-- channel. Shown ads are appended to headless.adsShown. Campaign eligibility comes
	-- from headless.adCampaigns[campaignId], true for everyone or a table of UserIds,
	-- and a placement's campaign from headless.adPlacements[placementId]. Registered
	-- opportunities, disclosure buttons and impression sources are kept in
	-- headless.adOpportunities, headless.adDisclosures and headless.adImpressionSources.
	headless.adsShown, headless.adOpportunities, headless.adDisclosures, headless.adImpressionSources = {}, {}, {}, {}
	local function rewardIndex(_, key)
		error(`{key} is not a valid member of AdReward`, 0)
	end
	local makeReward, getReward = host.datatype("AdReward", {
		index = rewardIndex,
		eq = function(a, b)
			return a.productId == b.productId
		end,
		tostring = function()
			return "AdReward"
		end,
	})
	local function byUser(fixture, player, enum, default)
		local v = fixture
		if type(v) == "table" then
			v = v[player.UserId]
		end
		if v == nil then
			return default
		end
		return enumArg(v, enum, tostring(enum))
	end
	local function clientOnly(service, name)
		local player = sideOf(service)
		if not player then
			error(`{name} can only be called from a client`, 3)
		end
		return player
	end
	-- Eligibility a client found, by its AdService.
	local ready, showing, eligible = {}, {}, {}
	method("AdService", "CreateAdRewardFromDevProductId", function(_, id)
		if type(id) ~= "number" or id ~= math.floor(id) then
			error(`Unable to cast {typeof(id)} to int64`, 2)
		end
		return makeReward({ productId = id })
	end)
	method("AdService", "GetAdAvailabilityNowAsync", function(service, format)
		format = enumArg(format, Enum.AdFormat, "AdFormat")
		local player = clientOnly(service, "GetAdAvailabilityNowAsync")
		env.task.wait()
		local result =
			byUser(headless.adAvailability, player, Enum.AdAvailabilityResult, Enum.AdAvailabilityResult.NoFill)
		ready[player] = result == Enum.AdAvailabilityResult.IsAvailable or nil
		return { AdAvailabilityResult = result }
	end)
	method("AdService", "ShowRewardedVideoAdAsync", function(service, player, reward, placementId)
		if (service:FindFirstAncestorOfClass("DataModel") or game) ~= game then
			error("ShowRewardedVideoAdAsync can only be called from the server", 2)
		elseif typeof(player) ~= "Instance" or not player:IsA("Player") then
			error(`Unable to cast {typeof(player)} to Player`, 2)
		end
		local state = getReward(reward)
		if not state then
			error(`Unable to cast {typeof(reward)} to AdReward`, 2)
		end
		local shown = { player = player, productId = state.productId, placementId = placementId }
		table.insert(headless.adsShown, shown)
		if showing[player] then
			shown.result = Enum.ShowAdResult.AdAlreadyShowing
			return shown.result
		elseif not ready[player] then
			shown.result = Enum.ShowAdResult.AdNotReady
			return shown.result
		end
		ready[player], showing[player] = nil, true
		env.task.wait(tonumber(headless.adLength) or 30)
		showing[player] = nil
		local result = byUser(headless.adResults, player, Enum.ShowAdResult, Enum.ShowAdResult.ShowCompleted)
		if player.Parent ~= players then
			result = Enum.ShowAdResult.ShowInterrupted
		end
		shown.result = result
		if result == Enum.ShowAdResult.ShowCompleted then
			host.adReceipt(player, state.productId)
		end
		return result
	end)
	method("AdService", "GetCampaignEligibilityAsync", function(service, campaignId, player)
		if type(campaignId) ~= "string" then
			error(`Unable to cast {typeof(campaignId)} to string`, 2)
		end
		local me = sideOf(service)
		if player == nil then
			player = me
			if not player then
				error("GetCampaignEligibilityAsync requires a player on the server", 2)
			end
		elseif typeof(player) ~= "Instance" or not player:IsA("Player") then
			error(`Unable to cast {typeof(player)} to Player`, 2)
		else
			player = host.original(player) or player
		end
		env.task.wait()
		local rule = (headless.adCampaigns or {})[campaignId]
		local ok = rule == true or (type(rule) == "table" and table.find(rule, player.UserId) ~= nil)
		-- Only a client's own checks let it register placements.
		if ok and me then
			eligible[service] = eligible[service] or {}
			eligible[service][campaignId] = true
		end
		return { IsEligible = ok }
	end)
	-- Integration placements need a campaign the LocalPlayer was found eligible for.
	local function checkPlacement(service, placementId, name)
		if type(placementId) ~= "string" then
			error(`Unable to cast {typeof(placementId)} to string`, 3)
		end
		local campaign = (headless.adPlacements or {})[placementId]
		if not (campaign and eligible[service] and eligible[service][campaign]) then
			error(`{name}: the LocalPlayer is not eligible for the campaign of placement {placementId}`, 3)
		end
	end
	method("AdService", "RegisterAdOpportunityAsync", function(service, button, placementId)
		local player = clientOnly(service, "RegisterAdOpportunityAsync")
		local screen = typeof(button) == "Instance" and button:FindFirstAncestorOfClass("ScreenGui")
		if typeof(button) ~= "Instance" or not button:IsA("GuiButton") then
			error(`Unable to cast {typeof(button)} to GuiButton`, 2)
		elseif not screen or not screen:FindFirstAncestorOfClass("PlayerGui") then
			error("RegisterAdOpportunityAsync expects a GuiButton in a ScreenGui under PlayerGui", 2)
		end
		env.task.wait()
		for _, entry in headless.adOpportunities do
			if entry.button == button then
				entry.placementId = placementId
				return
			end
		end
		table.insert(headless.adOpportunities, { player = player, button = button, placementId = placementId })
	end)
	method("AdService", "UnregisterAdOpportunity", function(service, button)
		clientOnly(service, "UnregisterAdOpportunity")
		for i, entry in headless.adOpportunities do
			if entry.button == button then
				table.remove(headless.adOpportunities, i)
				return
			end
		end
	end)
	method("AdService", "RegisterDisclosureButton", function(service, button, placementId)
		local player = clientOnly(service, "RegisterDisclosureButton")
		if typeof(button) ~= "Instance" or not button:IsA("GuiButton") then
			error(`Unable to cast {typeof(button)} to GuiButton`, 2)
		end
		checkPlacement(service, placementId, "RegisterDisclosureButton")
		table.insert(headless.adDisclosures, { player = player, button = button, placementId = placementId })
	end)
	method("AdService", "RegisterImpressionSource", function(service, part, placementId)
		local player = clientOnly(service, "RegisterImpressionSource")
		if typeof(part) ~= "Instance" or part.ClassName ~= "Part" or part.Shape ~= Enum.PartType.Block then
			error("RegisterImpressionSource expects a block-shaped Part", 2)
		end
		checkPlacement(service, placementId, "RegisterImpressionSource")
		for _, entry in headless.adImpressionSources do
			if entry.part == part then
				if entry.placementId ~= placementId then
					error("RegisterImpressionSource: the part is registered for another placement", 2)
				end
				return
			end
		end
		table.insert(headless.adImpressionSources, { player = player, part = part, placementId = placementId })
	end)
	players.PlayerRemoving:Connect(function(player)
		ready[player] = nil
	end)

	-- A client is connected before its scripts run, so they hear neither event.
	for _, name in { "ConnectionAccepted", "ConnectionFailed" } do
		host.property("NetworkClient", name, function(o)
			return event(o, name)
		end)
	end
	-- Studio's servers have no session keys and return an empty string, as any server
	-- does for a player who is not connected. A live one (--no-studio) returns text only
	-- that player's client can read, here a digest that differs for each player.
	method("NetworkServer", "EncryptStringForPlayerId", function(_, text, id)
		if text == nil or id == nil then
			error(`Argument {if text == nil then 1 else 2} missing or nil`, 2)
		elseif type(text) ~= "string" then
			error(`Unable to cast {typeof(text)} to string`, 2)
		elseif type(id) ~= "number" then
			error(`Unable to cast {typeof(id)} to int64`, 2)
		end
		if headless.studio == true or not players:GetPlayerByUserId(id) then
			return ""
		end
		local out, key = {}, (id * 31 + headless.seed) % 65521
		for i = 1, #text do
			key = (key * 251 + 13849) % 65521
			table.insert(out, string.format("%02x", bit32.bxor(string.byte(text, i), key % 256)))
		end
		return table.concat(out)
	end)
end
