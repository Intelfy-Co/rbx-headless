-- "/cls" and "/clear" empty the chat window.
local util = require(script.Parent:WaitForChild("Util"))
return {
	[util.KEY_COMMAND_PROCESSOR_TYPE] = util.COMPLETED_MESSAGE_PROCESSOR,
	[util.KEY_PROCESSOR_FUNCTION] = function(message, window)
		local said = string.lower(message)
		if said ~= "/cls" and said ~= "/clear" then
			return false
		end
		local channel = window:GetCurrentChannel()
		if channel then
			channel:ClearMessageLog()
		end
		return true
	end,
}
