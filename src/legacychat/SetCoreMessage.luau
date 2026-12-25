-- A line of StarterGui:SetCore("ChatMakeSystemMessage", ...).
local util = require(script.Parent:WaitForChild("Util"))
return {
	[util.KEY_MESSAGE_TYPE] = "SetCore",
	[util.KEY_CREATOR_FUNCTION] = function(data)
		return util:Line(data, {}, data.Message)
	end,
}
