-- How a speaker is called in the chat: a player with the user name behind it.
return {
	Label = function(speaker)
		local player = speaker:GetPlayer()
		return if player then `{player.DisplayName}(@{player.Name})` else speaker.Name
	end,
}
