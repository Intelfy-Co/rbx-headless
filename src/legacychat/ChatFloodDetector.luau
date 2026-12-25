-- A player may say seven messages in fifteen seconds. Runs after the other commands, so
-- what they take does not count.
local modules = game:GetService("Chat"):WaitForChild("ClientChatModules")
local localization = require(modules:WaitForChild("ChatLocalization"))
local constants = require(modules:WaitForChild("ChatConstants"))
local COUNT, SPAN = 7, 15

return function(ChatService)
	local said = {}
	ChatService.SpeakerRemoved:Connect(function(name)
		said[name] = nil
	end)
	ChatService:RegisterProcessCommandsFunction("flood_detection", function(from, _, channel)
		local speaker = ChatService:GetSpeaker(from)
		if not speaker or not speaker:GetPlayer() then
			return false
		end
		local now, times = time(), said[from] or {}
		said[from] = times
		while times[1] and now - times[1] >= SPAN do
			table.remove(times, 1)
		end
		if #times < COUNT then
			table.insert(times, now)
			return false
		end
		local left = math.ceil(SPAN - (now - times[1]))
		speaker:SendSystemMessage(
			localization:FormatMessageToSend(
				"GameChat_ChatFloodDetector_MessageDisplaySeconds",
				`You must wait {left} seconds before sending another message!`,
				"RBX_NUMBER",
				tostring(left)
			),
			channel
		)
		return true
	end, constants.LowPriority)
end
