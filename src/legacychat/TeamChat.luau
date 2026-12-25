-- The "Team" channel: a player on a team is in it, and hears only the same team there.
local modules = game:GetService("Chat"):WaitForChild("ClientChatModules")
local settings = require(modules:WaitForChild("ChatSettings"))
local localization = require(modules:WaitForChild("ChatLocalization"))
local TEAM = "Team"

local function teamOf(speaker)
	local player = speaker and speaker:GetPlayer()
	return if player and not player.Neutral then player.Team else nil
end

return function(ChatService)
	local channel = ChatService:AddChannel(TEAM)
	channel.Joinable, channel.Leavable, channel.AutoJoin, channel.Private = false, false, false, true
	channel.WelcomeMessage = localization:FormatMessageToSend(
		"GameChat_TeamChat_WelcomeMessage",
		"This is a private channel between you and your team members."
	)
	channel:RegisterProcessCommandsFunction("replication_function", function(from, message)
		local team = teamOf(ChatService:GetSpeaker(from))
		if team then
			local color = team.TeamColor.Color
			for _, name in channel:GetSpeakerList() do
				if teamOf(ChatService:GetSpeaker(name)) == team then
					channel:SendMessageToSpeaker(
						message,
						name,
						from,
						{ NameColor = color, ChatColor = color, ChannelColor = color }
					)
				end
			end
		end
		return true
	end)
	ChatService.SpeakerAdded:Connect(function(name)
		local speaker = ChatService:GetSpeaker(name)
		local player = speaker and speaker:GetPlayer()
		if not player then
			return
		end
		local function update(named)
			local team = teamOf(speaker)
			speaker:UpdateChannelNameColor(
				TEAM,
				if team then team.TeamColor.Color else settings.DefaultChannelNameColor or Color3.fromRGB(35, 76, 142)
			)
			if team and not speaker:IsInChannel(TEAM) then
				speaker:JoinChannel(TEAM)
			elseif not team and speaker:IsInChannel(TEAM) then
				speaker:LeaveChannel(TEAM)
			end
			if team and named then
				speaker:SendSystemMessage(
					localization:FormatMessageToSend(
						"GameChat_TeamChat_NowInTeam",
						`You are now on the '{team.Name}' team.`,
						"RBX_NAME",
						team.Name
					),
					TEAM
				)
			end
		end
		update(false)
		player:GetPropertyChangedSignal("Neutral"):Connect(function()
			update(false)
		end)
		player:GetPropertyChangedSignal("Team"):Connect(function()
			update(true)
		end)
	end)
	ChatService:RegisterProcessCommandsFunction("team_commands", function(from, message, said)
		if message == nil then
			error("Message is nil")
		end
		local lower = message:lower()
		local text = if lower == "/t" or lower == "/team" or lower == "%"
			then ""
			else string.match(message, "^/[tT]%s+(.*)$")
				or string.match(message, "^/[tT][eE][aA][mM]%s+(.*)$")
				or string.match(message, "^%%%s*(.*)$")
		if not text then
			return false
		end
		local speaker = ChatService:GetSpeaker(from)
		if not teamOf(speaker) then
			speaker:SendSystemMessage(
				localization:FormatMessageToSend(
					"GameChat_TeamChat_CannotTeamChatIfNotInTeam",
					"You cannot team chat if you are not on a team!"
				),
				said,
				{ ChatColor = settings.ErrorMessageTextColor }
			)
			return true
		end
		if not speaker:IsInChannel(TEAM) then
			speaker:JoinChannel(TEAM)
		end
		if text ~= "" then
			speaker:SayMessage(text, TEAM)
		end
		speaker:SetMainChannel(TEAM)
		return true
	end)
end
