-- "/me waves" becomes a message of its own kind, when ChatSettings allows it.
local modules = game:GetService("Chat"):WaitForChild("ClientChatModules")
local settings = require(modules:WaitForChild("ChatSettings"))
local constants = require(modules:WaitForChild("ChatConstants"))

return function(ChatService)
	ChatService:RegisterFilterMessageFunction("me_command", function(_, message)
		if settings.AllowMeCommand and message.Message and string.sub(message.Message, 1, 4):lower() == "/me " then
			message.MessageType = constants.MessageTypeMeCommand
		end
	end)
end
