-- Whispers. Each speaker has a private channel "To Name". What A says in "To B" goes to A
-- there and to B in "To A".
local modules = game:GetService("Chat"):WaitForChild("ClientChatModules")
local settings = require(modules:WaitForChild("ChatSettings"))
local localization = require(modules:WaitForChild("ChatLocalization"))
local names = require(script.Parent:WaitForChild("Utility"):WaitForChild("DisplayNameHelpers"))
local PREFIX = "To "

return function(ChatService)
	ChatService.SpeakerAdded:Connect(function(name)
		local speaker = ChatService:GetSpeaker(name)
		if not speaker or ChatService:GetChannel(PREFIX .. name) then
			return
		end
		local channel = ChatService:AddChannel(PREFIX .. name)
		channel.Joinable, channel.Leavable, channel.AutoJoin, channel.Private = false, true, false, true
		channel.IsWhisper = true
		channel.ChannelNameColor = settings.WhisperChannelNameColor
		local shown = names.Label(speaker)
		channel.WelcomeMessage = localization:FormatMessageToSend(
			"GameChat_PrivateMessaging_NowChattingWith",
			`You are now privately chatting with {shown}.`,
			"RBX_NAME",
			shown
		)
		channel:RegisterProcessCommandsFunction("replication_function", function(from, message)
			local to, back = ChatService:GetSpeaker(name), ChatService:GetChannel(PREFIX .. from)
			if to and back then
				channel:SendMessageToSpeaker(message, from, from)
				if not to:IsInChannel(back.Name) then
					to:JoinChannel(back.Name)
				end
				back:SendMessageToSpeaker(message, name, from)
			end
			return true
		end)
	end)
	ChatService.SpeakerRemoved:Connect(function(name)
		if ChatService:GetChannel(PREFIX .. name) then
			ChatService:RemoveChannel(PREFIX .. name)
		end
	end)
	ChatService:RegisterProcessCommandsFunction("whisper_commands", function(from, message, channel)
		local command, rest = string.match(string.sub(message, 1), "^/(%a+)%s+(.+)$")
		command = command and command:lower()
		if command ~= "w" and command ~= "whisper" then
			return false
		end
		local name, text = string.match(rest, '^"([^"]+)"%s*(.*)$')
		if not name then
			name, text = string.match(rest, "^(%S+)%s*(.*)$")
		end
		local speaker = ChatService:GetSpeaker(from)
		local other = ChatService:GetSpeakerByUserOrDisplayName(name)
		local function refuse(key, says, ...)
			speaker:SendSystemMessage(
				localization:FormatMessageToSend(key, says, ...),
				channel,
				{ ChatColor = settings.ErrorMessageTextColor }
			)
			return true
		end
		if not other then
			return refuse(
				"GameChat_MuteSpeaker_SpeakerDoesNotExist",
				`Speaker '{name}' does not exist.`,
				"RBX_NAME",
				name
			)
		elseif other == speaker then
			return refuse("GameChat_PrivateMessaging_CannotWhisperToSelf", "You cannot whisper to yourself.")
		end
		local private = PREFIX .. other.Name
		if not speaker:IsInChannel(private) then
			speaker:JoinChannel(private)
		end
		if text ~= "" then
			speaker:SayMessage(text, private)
		end
		speaker:SetMainChannel(private)
		return true
	end)
end
