-- The legacy chat of a place whose ChatVersion is LegacyChatService: what Studio puts
-- into the Chat service, ServerScriptService and StarterPlayerScripts as Play starts,
-- after the place's own scripts have begun and before a player joins. A place that has
-- one of them keeps its own. The names and the order are Studio's, measured on
-- 2026-12-25; the sources, in legacychat, are the simulator's own.
return function(host, headless, env)
	local sources = host.legacyChatSources
	local chat = game:GetService("Chat")
	-- { class, name, source or children }; a table of children may follow the source.
	local INNER = [[error(script:GetFullName() .. " is one of Roblox's own modules, which rbx-headless does not have: its chat window is its own", 0)]]
	local function inner(names)
		local list = {}
		for _, name in names do
			table.insert(list, { "ModuleScript", name, INNER })
		end
		return list
	end
	local FLAG = { "BoolValue", "InsertDefaultModules" }
	local function modules(names, rename)
		local list = {}
		for _, name in names do
			table.insert(list, { "ModuleScript", name, sources[rename and rename[name] or name] })
		end
		return list
	end
	local TREE = {
		{ "LocalScript", "ChatScript", sources.ChatScript, {
			{
				"ModuleScript",
				"ChatMain",
				sources.ChatMain,
				inner({
					"ChannelsBar",
					"ChatBar",
					"ChatChannel",
					"MessageLogDisplay",
					"ChatWindow",
					"MessageLabelCreator",
					"CommandProcessor",
					"ChannelsTab",
					"ObjectPool",
					"MessageSender",
					"CurveUtil",
				}),
			},
		} },
		{ "LocalScript", "BubbleChat", sources.BubbleChat },
		{ "Folder", "ClientChatModules", nil, {
			{ "ModuleScript", "ChatSettings", sources.ChatSettings },
			{ "ModuleScript", "ChatConstants", sources.ChatConstants },
			{ "ModuleScript", "ChatLocalization", sources.ChatLocalization },
			{
				"Folder",
				"MessageCreatorModules",
				nil,
				{
					FLAG,
					table.unpack(modules({
						"DefaultChatMessage",
						"MeCommandMessage",
						"SetCoreMessage",
						"SystemMessage",
						"UnknownMessage",
						"Util",
						"WelcomeMessage",
						"WhisperMessage",
					}, { Util = "CreatorUtil" })),
				},
			},
			{
				"Folder",
				"CommandModules",
				nil,
				{
					FLAG,
					table.unpack(modules({
						"ClearMessages",
						"DeveloperConsole",
						"GetVersion",
						"PlayEmote",
						"SwallowGuestChat",
						"SwitchChannel",
						"Team",
						"Util",
						"Whisper",
					}, { Util = "CommandUtil", Team = "InProgress", Whisper = "InProgress" })),
				},
			},
		} },
		{ "LocalizationTable", "ChatLocalization" },
		{ "Script", "ChatServiceRunner", sources.ChatServiceRunner, modules({ "ChatService", "ChatChannel", "Speaker", "Util" }) },
		{
			"Folder",
			"ChatModules",
			nil,
			{
				FLAG,
				{ "Folder", "Utility", nil, modules({ "DisplayNameHelpers" }) },
				table.unpack(modules({
					"ChatCommandsTeller",
					"ChatFloodDetector",
					"ChatMessageValidator",
					"ExtraDataInitializer",
					"FriendJoinNotifier",
					"MeCommand",
					"MuteSpeaker",
					"PrivateMessaging",
					"TeamChat",
				})),
			},
		},
	}
	local FOLDERS = { ClientChatModules = true, MessageCreatorModules = true, CommandModules = true, ChatModules = true }
	local function make(item)
		local o = Instance.new(item[1])
		o.Name = item[2]
		if item == FLAG then
			o.Value = true
		elseif item[3] then
			o.Source = item[3]
		end
		for _, child in item[4] or {} do
			make(child).Parent = o
		end
		-- As in Studio, the folders and what stands in the service itself.
		if FOLDERS[item[2]] then
			o.Archivable = false
		end
		host.markDefault(o)
		return o
	end
	-- A folder of the place's own gets the default modules it lacks, if it has an
	-- InsertDefaultModules that says so. ClientChatModules always gets them.
	local function fill(folder, items, between)
		for _, item in items do
			local own = folder:FindFirstChild(item[2])
			if not own then
				local o = make(item)
				if folder == chat then
					o.Archivable = false
				end
				o.Parent = folder
			elseif FOLDERS[item[2]] then
				local flag = own:FindFirstChild("InsertDefaultModules")
				if item[2] == "ClientChatModules" or flag and flag:IsA("BoolValue") and flag.Value then
					fill(own, item[4])
				end
			end
			if between then
				between(item[2])
			end
		end
	end
	local function used()
		return game:GetService("TextChatService").ChatVersion == Enum.ChatVersion.LegacyChatService
	end
	function host.oldChat(serverOnly)
		if not used() or not chat.LoadDefaultChat then
			return
		end
		local function copy(name, parent)
			local from = chat:FindFirstChild(name)
			if not from or not parent or parent:FindFirstChild(name) then
				return nil
			end
			local o = host.cloneAnyway(from)
			if host.defaultScript(from) then
				host.markDefault(o)
			end
			o.Archivable = false
			o.Parent = parent
			return o
		end
		fill(chat, TREE, function(name)
			if name == "ClientChatModules" and not serverOnly then
				local starter = game:GetService("StarterPlayer"):FindFirstChildOfClass("StarterPlayerScripts")
				copy("ChatScript", starter)
				copy("BubbleChat", starter)
			end
		end)
		local runner = copy("ChatServiceRunner", game:GetService("ServerScriptService"))
		if runner and runner.ClassName == "Script" and not runner.Disabled then
			headless.start(runner)
		end
		-- The players come a frame later, so that scripts that waited for the chat can
		-- hear of each one's speaker.
		env.task.wait()
	end

	-- The window follows StarterGui, and the slash key goes to its bar.
	local switched, key = host.chatSwitched, host.chatBarKey
	function host.chatSwitched(starter)
		switched(starter)
		host.tellChat(starter, "ChatWindow", "SetVisible", host.chatActive(starter))
		host.tellChat(starter, "ChatWindow", "CoreGuiEnabled", starter:GetCoreGuiEnabled(Enum.CoreGuiType.Chat))
	end
	function host.chatBarKey(world, input, code, down)
		if not used() then
			return key(world, input, code, down)
		end
		return down
			and code == Enum.KeyCode.Slash
			and host.tellChat(world:GetService("StarterGui"), "ChatWindow", "SpecialKeyPressed", Enum.SpecialKey.ChatHotkey)
	end
	-- headless.chat types into the window's bar. A chat of the place's own gets the
	-- text through the remote that all of them have.
	local send = host.chatAs
	function host.chatAs(player, text, channel)
		if not used() then
			return send(player, text, channel)
		end
		local world = headless.clientGame(player)
		local gui = player:FindFirstChild("PlayerGui") and host.clientCopy(player, player).PlayerGui:FindFirstChild("Chat")
		local box = gui and gui:FindFirstChild("ChatBar", true)
		if box and not channel then
			box.Text = text
			host.onClient(player, function()
				host.event(box, "FocusLost"):fire(true, nil)
			end)
			return
		end
		local events = world:GetService("ReplicatedStorage"):FindFirstChild("DefaultChatSystemChatEvents")
		assert(events, "The place has no legacy chat")
		host.onClient(player, function()
			events.SayMessageRequest:FireServer(text, channel or "All")
		end)
	end
end
