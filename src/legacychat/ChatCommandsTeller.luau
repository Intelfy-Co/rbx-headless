-- "/?" and "/help" list the commands.
local modules = game:GetService("Chat"):WaitForChild("ClientChatModules")
local settings = require(modules:WaitForChild("ChatSettings"))
local localization = require(modules:WaitForChild("ChatLocalization"))

local LINES = {
	{ "Desc", "These are the basic chat commands." },
	{ "MeCommand", "/me <text> : roleplaying command for doing actions." },
	{ "SwitchChannelCommand", "/c <channel> : switch channel menu tabs." },
	{ "WhisperCommand", "/whisper <speaker> or /w <speaker> : open private message channel with speaker." },
	{ "MuteCommand", "/mute <speaker> : mute a speaker." },
	{ "UnMuteCommand", "/unmute <speaker> : unmute a speaker." },
	{ "TeamCommand", "/team <message> or /t <message> : send a team chat to players on your team." },
}

return function(ChatService)
	ChatService:RegisterProcessCommandsFunction("chat_commands_inquiry", function(from, message, channel)
		local said = message:lower()
		if said ~= "/?" and said ~= "/help" then
			return false
		end
		local speaker = ChatService:GetSpeaker(from)
		local player = speaker:GetPlayer()
		for _, line in LINES do
			if
				not (line[1] == "MeCommand" and not settings.AllowMeCommand)
				and not (line[1] == "TeamCommand" and not (player and player.Team))
			then
				speaker:SendSystemMessage(
					localization:FormatMessageToSend("GameChat_ChatCommandsTeller_" .. line[1], line[2]),
					channel
				)
			end
		end
		return true
	end)
end
