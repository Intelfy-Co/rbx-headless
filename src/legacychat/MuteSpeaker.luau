-- "/mute Name" and "/unmute Name".
local modules = game:GetService("Chat"):WaitForChild("ClientChatModules")
local settings = require(modules:WaitForChild("ChatSettings"))
local localization = require(modules:WaitForChild("ChatLocalization"))

return function(ChatService)
	ChatService:RegisterProcessCommandsFunction("mute_commands", function(from, message, channel)
		local command, name = string.match(string.sub(message, 1), "^/(%a+)%s+(.+)$")
		command = command and command:lower()
		if command ~= "mute" and command ~= "unmute" then
			return false
		end
		name = string.match(name, '^"([^"]+)"') or string.match(name, "^(%S+)")
		local speaker = ChatService:GetSpeaker(from)
		local other = ChatService:GetSpeakerByUserOrDisplayName(name)
		local key, text, extra = nil, nil, { ChatColor = settings.ErrorMessageTextColor }
		if not other then
			key, text = "GameChat_MuteSpeaker_SpeakerDoesNotExist", `Speaker '{name}' does not exist.`
		elseif other == speaker then
			speaker:SendSystemMessage(
				localization:FormatMessageToSend("GameChat_DoMuteCommand_CannotMuteSelf", "You cannot mute yourself."),
				channel,
				extra
			)
			return true
		elseif command == "mute" then
			speaker:AddMutedSpeaker(other.Name)
			key, text, extra = "GameChat_ChatMain_SpeakerHasBeenMuted", `Speaker '{name}' has been muted.`, nil
		else
			speaker:RemoveMutedSpeaker(other.Name)
			key, text, extra = "GameChat_ChatMain_SpeakerHasBeenUnMuted", `Speaker '{name}' has been unmuted.`, nil
		end
		speaker:SendSystemMessage(localization:FormatMessageToSend(key, text, "RBX_NAME", name), channel, extra)
		return true
	end)
end
