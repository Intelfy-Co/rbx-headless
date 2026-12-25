-- A line of a type that no module shows.
local util = require(script.Parent:WaitForChild("Util"))
return {
	[util.KEY_MESSAGE_TYPE] = "UnknownMessage",
	[util.KEY_CREATOR_FUNCTION] = function(data, channelName)
		local before = {}
		util:ChannelLabel(before, data, channelName)
		return util:Line(data, before, data.Message)
	end,
}
