-- "/version" tells the chat's version.
local util = require(script.Parent:WaitForChild("Util"))
local constants = require(script.Parent.Parent:WaitForChild("ChatConstants"))
return {
	[util.KEY_COMMAND_PROCESSOR_TYPE] = util.COMPLETED_MESSAGE_PROCESSOR,
	[util.KEY_PROCESSOR_FUNCTION] = function(message, window)
		if string.sub(message, 1, 8):lower() ~= "/version" then
			return false
		end
		window:SystemMessage(
			`This experience is running chat version [{constants.MajorVersion}.{constants.MinorVersion}.{constants.BuildVersion}].`
		)
		return true
	end,
}
