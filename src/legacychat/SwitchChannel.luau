-- "/c Room" sends what is typed next to another channel.
local util = require(script.Parent:WaitForChild("Util"))
return {
	[util.KEY_COMMAND_PROCESSOR_TYPE] = util.COMPLETED_MESSAGE_PROCESSOR,
	[util.KEY_PROCESSOR_FUNCTION] = function(message, window, settings)
		local name = string.match(message, "^/[cC]%s+(.+)$")
		if not name then
			return false
		end
		local channel = window:GetChannel(name)
		if channel then
			window:SetTargetChannel(channel.Name)
			-- The answer goes to that channel's own lines, which the window does not show.
			if channel.Name == window:GetCurrentChannel().Name then
				window:SystemMessage(`You are now chatting in channel: '{name}'`)
			end
		else
			window:SystemMessage(`You are not in channel: '{name}'`, settings.ErrorMessageTextColor)
		end
		return true
	end,
}
