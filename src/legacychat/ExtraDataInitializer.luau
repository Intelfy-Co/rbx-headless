-- The color of each name: the team's, or one of eight that the name picks.
local COLORS = { "fd2943", "01a2ff", "02b857", "6b327c", "da8541", "f5cd30", "e8bac8", "d7c59a" }
local function colorOf(name)
	local sum = 0
	for i = 1, #name do
		local left = #name - i + 1 - (if #name % 2 == 1 then 1 else 0)
		sum += if left % 4 >= 2 then -string.byte(name, i) else string.byte(name, i)
	end
	return Color3.fromHex(COLORS[sum % 8 + 1])
end

return function(ChatService)
	ChatService.SpeakerAdded:Connect(function(name)
		local speaker = ChatService:GetSpeaker(name)
		if not speaker then
			return
		end
		local player = speaker:GetPlayer()
		if not speaker:GetExtraData("NameColor") then
			speaker:SetExtraData("NameColor", colorOf(name))
		end
		if not speaker:GetExtraData("Tags") then
			speaker:SetExtraData("Tags", {})
		end
		if not player then
			return
		end
		local function update()
			speaker:SetExtraData(
				"NameColor",
				if not player.Neutral and player.Team then player.TeamColor.Color else colorOf(name)
			)
		end
		if player.Team then
			update()
		end
		for _, property in { "TeamColor", "Neutral", "Team" } do
			player:GetPropertyChangedSignal(property):Connect(update)
		end
	end)
end
