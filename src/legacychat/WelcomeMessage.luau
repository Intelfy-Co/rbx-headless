-- What a channel tells one who joins it.
local util = require(script.Parent:WaitForChild("Util"))
return {
	[util.KEY_MESSAGE_TYPE] = "Welcome",
	[util.KEY_CREATOR_FUNCTION] = function(data, channelName)
		local before = {}
		util:ChannelLabel(before, data, channelName)
		return util:Line(data, before, data.Message)
	end,
}
