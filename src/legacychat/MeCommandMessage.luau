-- "/me waves" reads "Name waves".
local util = require(script.Parent:WaitForChild("Util"))
return {
	[util.KEY_MESSAGE_TYPE] = "MeCommand",
	[util.KEY_CREATOR_FUNCTION] = function(data, channelName)
		local before = {}
		util:ChannelLabel(before, data, channelName)
		local function text(message)
			local name = data.SpeakerDisplayName or data.FromSpeaker
			return `{name} {string.sub(message or string.rep("_", data.MessageLength), 5)}`
		end
		local line = util:Line(data, before, text(data.Message))
		local update = line[util.KEY_UPDATE_TEXT_FUNC]
		line[util.KEY_UPDATE_TEXT_FUNC] = function(message)
			update({ Message = text(message.Message) })
		end
		return line
	end,
}
