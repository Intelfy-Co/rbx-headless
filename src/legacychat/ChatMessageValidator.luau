-- Refuses messages that are too long or hold line breaks and tabs.
local modules = game:GetService("Chat"):WaitForChild("ClientChatModules")
local settings = require(modules:WaitForChild("ChatSettings"))
local localization = require(modules:WaitForChild("ChatLocalization"))
local constants = require(modules:WaitForChild("ChatConstants"))

return function(ChatService)
	ChatService:RegisterProcessCommandsFunction("message_validation", function(from, message, channel)
		local key, text
		if message:len() > (settings.MaximumMessageLength or 200) then
			key, text = "MaxLengthError", "Your message exceeds the maximum message length."
		end
		for _, space in settings.DisallowedWhiteSpace or {} do
			if not key and string.find(message, space, 1, true) then
				key, text = "WhitespaceError", "Your message contains whitespace that is not allowed."
			end
		end
		if key then
			ChatService:GetSpeaker(from):SendSystemMessage(
				localization:FormatMessageToSend("GameChat_ChatMessageValidator_" .. key, text),
				channel
			)
		end
		return key ~= nil
	end, constants.VeryHighPriority)
end
