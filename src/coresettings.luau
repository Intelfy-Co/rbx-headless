-- StarterGui's SetCore and GetCore. The names, the values each keeps and the messages
-- are those of Studio's CoreScripts on 2026-12-22. Nothing is shown: a notification or a
-- system message is taken and forgotten. On the server SetCore does nothing and GetCore
-- never returns, as in Studio, where no CoreScript answers it.
return function(host, env)
	local method = host.method
	local function flag(v, old)
		return if type(v) == "boolean" then v else old
	end
	local function truth(v)
		return if v then true else false
	end
	local function demand(kind, message)
		return function(v)
			if type(v) ~= kind then
				host.logError(host.running() and host.running().game or game, `SetCore: Unexpected error while invoking callback: {message}`)
				return nil, true
			end
			return v
		end
	end
	local function area(v, old)
		if typeof(v) ~= "UDim2" then
			return old
		end
		local screen = host.insetArea(Enum.ScreenInsets.CoreUISafeInsets)
		local size = screen.Max - screen.Min
		local function fit(d, whole)
			return if d.Scale * whole + d.Offset > whole then UDim.new(1, 0) else d
		end
		return UDim2.new(fit(v.X, size.X), fit(v.Y, size.Y))
	end
	local topbar = demand("boolean", "SetCore TopbarEnabled argument must be a boolean")
	local console = demand("boolean", "DevConsoleVisible must be given a boolean value.")
	-- What each name starts at and how it takes a value. One that keeps nothing cannot be read.
	local VALUES = {
		AvatarContextMenuEnabled = { false, truth },
		BadgesNotificationsActive = { true, flag },
		-- The chat window is open. Studio remembers it from one play to the next.
		ChatActive = {
			true,
			function(v)
				return v
			end,
		},
		ChatBarDisabled = { false, truth },
		ChatWindowPosition = { UDim2.new(), area },
		ChatWindowSize = { UDim2.fromScale(0.3, 0.25), area },
		DevConsoleVisible = {
			false,
			function(v, old)
				local new, bad = console(v)
				return if bad then old else new
			end,
		},
		PointsNotificationsActive = { true, flag },
		-- A BindableEvent takes the reset button's place, and reads as true.
		ResetButtonCallback = {
			true,
			function(v, old)
				if type(v) ~= "boolean" and not (typeof(v) == "Instance" and v:IsA("BindableEvent")) then
					host.warn("ResetButtonCallback must be set to a BindableEvent or a boolean")
					return old
				end
				return v ~= false
			end,
		},
		TopbarEnabled = {
			true,
			function(v, old)
				local new, bad = topbar(v)
				return if bad then old else new
			end,
		},
	}
	local function item(kind, message)
		return function(v)
			if type(v) ~= kind and typeof(v) ~= "EnumItem" then
				host.logError(
					host.running() and host.running().game or game,
					`SetCore: Unexpected error while invoking callback: {message}`
				)
			end
		end
	end
	local function ignored() end
	local chats = host.byObject()
	function host.tellChat(s, kind, name, ...)
		local event = chats[s] and type(chats[s][kind]) == "table" and chats[s][kind][name]
		if typeof(event) == "Instance" and event:IsA("BindableEvent") then
			event:Fire(...)
			return true
		end
		return false
	end
	local ACTIONS = {
		AddAvatarContextMenuOption = item(
			"table",
			"AddAvatarContextMenuOption first argument must be a table or Enum.AvatarContextMenuOption"
		),
		AvatarContextMenuTarget = ignored,
		AvatarContextMenuTheme = item("table", "AvatarContextMenuTheme argument must be a table"),
		ChatMakeSystemMessage = function(v, s)
			host.tellChat(s, "SetCore", "ChatMakeSystemMessage", v)
		end,
		-- The legacy chat window hands over what SetCore fires in it and GetCore asks it.
		CoreGuiChatConnections = function(v, s)
			chats[s] = if type(v) == "table" then v else nil
			if chats[s] and host.chatSwitched then
				host.chatSwitched(s)
			end
		end,
		PromptBlockPlayer = ignored,
		PromptSendFriendRequest = ignored,
		PromptUnblockPlayer = ignored,
		PromptUnfriend = ignored,
		RemoveAvatarContextMenuOption = item(
			"string",
			"RemoveAvatarContextMenuOption first argument must be a string or Enum.AvatarContextMenuOption"
		),
		SendNotification = ignored,
		VREnableControllerModels = ignored,
		VRLaserPointerMode = ignored,
	}
	local EVENTS = {
		PlayerBlockedEvent = true,
		PlayerFriendedEvent = true,
		PlayerMutedEvent = true,
		PlayerUnblockedEvent = true,
		PlayerUnfriendedEvent = true,
		PlayerUnmutedEvent = true,
	}
	local kept, events = {}, {}
	local function nameOf(key)
		if type(key) == "table" then
			return "{}"
		end
		return if typeof(key) == "Instance" then "Instance" else tostring(key)
	end
	method("StarterGui", "SetCore", function(s, key, value)
		if key == nil then
			error("Argument 1 missing or nil", 2)
		elseif not (host.contextOf(s) or host.running()) then
			return
		end
		local rule = VALUES[key]
		if rule then
			kept[s] = kept[s] or {}
			local old = kept[s][key]
			if old == nil then
				old = rule[1]
			end
			kept[s][key] = rule[2](value, old)
			host.tellChat(s, "SetCore", key, kept[s][key])
			if key == "ChatActive" and host.chatSwitched then
				host.chatSwitched(s)
			end
		elseif ACTIONS[key] then
			ACTIONS[key](value, s)
		else
			error(`SetCore: {nameOf(key)} has not been registered by the CoreScripts`, 0)
		end
	end)
	function host.chatActive(s)
		local value = (kept[s] or {}).ChatActive
		return if value == nil then VALUES.ChatActive[1] else value
	end
	method("StarterGui", "GetCore", function(s, key)
		if key == nil then
			error("Argument 1 missing or nil", 2)
		elseif not (host.contextOf(s) or host.running()) then
			coroutine.yield()
		end
		local rule = VALUES[key]
		local ask = chats[s] and type(chats[s].GetCore) == "table" and chats[s].GetCore[key]
		if typeof(ask) == "Instance" and ask:IsA("BindableFunction") then
			return ask:Invoke()
		end
		if rule then
			-- Only the old chat has a window of this kind. Without it nothing reads back,
			-- whatever was set.
			if key == "ChatWindowSize" or key == "ChatWindowPosition" then
				local root = s:FindFirstAncestorOfClass("DataModel")
				if root and root:GetService("TextChatService").ChatVersion == Enum.ChatVersion.TextChatService then
					return nil
				end
			end
			local value = (kept[s] or {})[key]
			return if value == nil then rule[1] else value
		elseif EVENTS[key] then
			events[s] = events[s] or {}
			if not events[s][key] then
				events[s][key] = Instance.new("BindableEvent")
				events[s][key].Name = "Event"
			end
			return events[s][key]
		elseif key == "GetBlockedUserIds" then
			return {}
		elseif key == "AvatarContextMenuTarget" then
			return nil
		end
		error(`GetCore: {nameOf(key)} has not been registered by the CoreScripts`, 0)
	end)
end
