-- Guests, whom Roblox no longer has, could not chat.
local util = require(script.Parent:WaitForChild("Util"))
return {
	[util.KEY_COMMAND_PROCESSOR_TYPE] = util.COMPLETED_MESSAGE_PROCESSOR,
	[util.KEY_PROCESSOR_FUNCTION] = function()
		return false
	end,
}
