-- "/console" opens the developer console.
local util = require(script.Parent:WaitForChild("Util"))
local StarterGui = game:GetService("StarterGui")
return {
	[util.KEY_COMMAND_PROCESSOR_TYPE] = util.COMPLETED_MESSAGE_PROCESSOR,
	[util.KEY_PROCESSOR_FUNCTION] = function(message)
		local said = string.lower(message)
		if said ~= "/console" and said ~= "/newconsole" then
			return false
		end
		pcall(function()
			StarterGui:SetCore("DevConsoleVisible", not StarterGui:GetCore("DevConsoleVisible"))
		end)
		return true
	end,
}
