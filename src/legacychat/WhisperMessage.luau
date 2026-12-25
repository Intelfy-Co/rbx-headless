-- A line said to one player: "{To Name}" for one's own and "{From Name}" for the other's.
local util = require(script.Parent:WaitForChild("Util"))
local player = game:GetService("Players").LocalPlayer
return {
	[util.KEY_MESSAGE_TYPE] = "Whisper",
	[util.KEY_CREATOR_FUNCTION] = function(data, channelName)
		local before = {}
		util:ChannelLabel(
			before,
			data,
			channelName,
			if data.FromSpeaker ~= player.Name then `From {data.SpeakerDisplayName or data.FromSpeaker}` else nil
		)
		util:SpeakerLabels(before, data)
		return util:Line(data, before, data.Message)
	end,
}
