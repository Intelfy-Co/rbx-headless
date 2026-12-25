-- Tells players in the general channel when a friend of theirs joins.
local Players = game:GetService("Players")
local modules = game:GetService("Chat"):WaitForChild("ClientChatModules")
local settings = require(modules:WaitForChild("ChatSettings"))
local localization = require(modules:WaitForChild("ChatLocalization"))

return function(ChatService)
	local function tell(player, friend)
		local speaker = ChatService:GetSpeaker(player.Name)
		if speaker then
			speaker:SendSystemMessage(
				localization:FormatMessageToSend(
					"GameChat_FriendChatNotifier_JoinMessage",
					`Your friend {friend.DisplayName} has joined the game.`,
					"RBX_NAME",
					friend.DisplayName
				),
				settings.GeneralChannelName or "All"
			)
		end
	end
	Players.PlayerAdded:Connect(function(friend)
		if not settings.ShowFriendJoinNotification then
			return
		end
		for _, player in Players:GetPlayers() do
			if player ~= friend then
				task.spawn(function()
					local ok, friends = pcall(player.IsFriendsWithAsync, player, friend.UserId)
					if ok and friends then
						tell(player, friend)
					end
				end)
			end
		end
	end)
end
