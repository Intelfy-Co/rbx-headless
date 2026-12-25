-- A line that somebody said.
local util = require(script.Parent:WaitForChild("Util"))
return {
	[util.KEY_MESSAGE_TYPE] = "Message",
	[util.KEY_CREATOR_FUNCTION] = function(data, channelName)
		local before = {}
		util:ChannelLabel(before, data, channelName)
		util:SpeakerLabels(before, data)
		return util:Line(data, before, data.Message)
	end,
}
