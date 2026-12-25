-- Studio's changes the chat bar while the command is still being typed. Here the text
-- stays as typed and the server takes the command.
local util = require(script.Parent:WaitForChild("Util"))
return {
	[util.KEY_COMMAND_PROCESSOR_TYPE] = util.IN_PROGRESS_MESSAGE_PROCESSOR,
	[util.KEY_PROCESSOR_FUNCTION] = function()
		return nil
	end,
}
