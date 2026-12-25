-- "/e wave" and "/emote wave" play an emote and send nothing.
local util = require(script.Parent:WaitForChild("Util"))
local player = game:GetService("Players").LocalPlayer
return {
	[util.KEY_COMMAND_PROCESSOR_TYPE] = util.COMPLETED_MESSAGE_PROCESSOR,
	[util.KEY_PROCESSOR_FUNCTION] = function(message, window, settings)
		local name = string.match(message, "^/e (.*)$") or string.match(message, "^/emote (.*)$")
		if not name then
			return false
		end
		local animate = player.Character and player.Character:FindFirstChild("Animate")
		local play = animate and animate:FindFirstChild("PlayEmote")
		task.spawn(function()
			local ok, played = pcall(function()
				return play and play:Invoke(name)
			end)
			if not ok or not played then
				window:SystemMessage("You can't use that Emote.", settings.ErrorMessageTextColor)
			end
		end)
		return true
	end,
}
