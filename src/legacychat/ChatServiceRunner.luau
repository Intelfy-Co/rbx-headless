-- Starts the legacy chat on the server: the channels everybody is in, the players'
-- speakers, the remotes, /join and /leave, and then every module in ChatModules.
local Chat = game:GetService("Chat")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local clientModules = Chat:WaitForChild("ClientChatModules")
local settings = require(clientModules:WaitForChild("ChatSettings"))
local localization = require(clientModules:WaitForChild("ChatLocalization"))
local ChatService = require(script:WaitForChild("ChatService"))

local events = Instance.new("Folder")
events.Name, events.Archivable = "DefaultChatSystemChatEvents", false
local remote = {}
local function add(class, names)
	for _, name in names do
		remote[name] = Instance.new(class)
		remote[name].Name = name
		remote[name].Parent = events
	end
end
add("RemoteEvent", {
	"OnNewMessage",
	"OnMessageDoneFiltering",
	"OnNewSystemMessage",
	"OnChannelJoined",
	"OnChannelLeft",
	"OnMuted",
	"OnUnmuted",
	"OnMainChannelSet",
	"ChannelNameColorUpdated",
	"SayMessageRequest",
	"SetBlockedUserIdsRequest",
})
add("RemoteFunction", { "GetInitDataRequest", "MutePlayerRequest", "UnMutePlayerRequest" })

local function speakerOf(player)
	return ChatService:GetSpeaker(player.Name)
end

local all = ChatService:AddChannel(settings.GeneralChannelName or "All")
all.Leavable, all.AutoJoin = false, true
all.WelcomeMessage = localization:FormatMessageToSend(
	"GameChat_ChatCommandsTeller_AllChannelWelcomeMessage",
	"Chat '/?' or '/help' for a list of chat commands."
)
local system = ChatService:AddChannel("System")
system.Leavable, system.AutoJoin = false, true
system.WelcomeMessage = localization:FormatMessageToSend(
	"GameChat_ChatServiceRunner_SystemChannelWelcomeMessage",
	"This channel is for system and game notifications."
)

-- Nobody talks in it but scripts.
system.SpeakerJoined:Connect(function(name)
	system:MuteSpeaker(name)
end)

-- "/join Room" and "/leave Room", or /j and /l.
local function tell(speaker, channel, key, text, name)
	speaker:SendSystemMessage(localization:FormatMessageToSend(key, text, "RBX_NAME", name), channel)
end
ChatService:RegisterProcessCommandsFunction("default_commands", function(from, message, channelName)
	local command, name = string.match(message, "^/(%a+)%s+(.+)$")
	command = command and string.lower(command)
	local speaker = ChatService:GetSpeaker(from)
	if command == "join" or command == "j" then
		local channel = ChatService:GetChannel(name)
		if not channel then
			tell(speaker, channelName, "GameChat_ChatServiceRunner_ChannelDoesNotExist", `Channel '{name}' does not exist.`, name)
		elseif speaker:IsInChannel(name) then
			speaker:SetMainChannel(channel.Name)
			tell(speaker, channel.Name, "GameChat_SwitchChannel_NowInChannel", `You are now chatting in channel: '{channel.Name}'`, channel.Name)
		elseif not channel.Joinable then
			tell(speaker, channelName, "GameChat_ChatServiceRunner_YouCannotJoinChannel", `You cannot join channel '{name}'.`, name)
		else
			speaker:JoinChannel(channel.Name)
		end
		return true
	elseif command == "leave" or command == "l" then
		local channel = ChatService:GetChannel(name)
		if not speaker:IsInChannel(name) then
			tell(speaker, channelName, "GameChat_ChatServiceRunner_YouAreNotInChannel", `You are not in channel '{name}'.`, name)
		elseif not channel.Leavable then
			tell(speaker, channelName, "GameChat_ChatServiceRunner_YouCannotLeaveChannel", `You cannot leave channel '{name}'.`, name)
		else
			speaker:LeaveChannel(channel.Name)
			tell(speaker, "System", "GameChat_ChatService_YouHaveLeftChannel", `You have left channel '{name}'`, channel.Name)
		end
		return true
	end
	return false
end)

for _, module in Chat:WaitForChild("ChatModules"):GetChildren() do
	if module:IsA("ModuleScript") then
		local ok, run = pcall(require, module)
		if ok and type(run) == "function" then
			ok, run = pcall(run, ChatService)
		end
		if not ok then
			warn(`Error running module {module.Name}: {run}`)
		end
	end
end

local function welcome(player)
	if speakerOf(player) then
		return
	end
	local speaker = ChatService:InternalAddSpeakerWithPlayerObject(player.Name, player, false)
	local function pass(event, name)
		speaker[event]:Connect(function(...)
			remote[name]:FireClient(player, ...)
		end)
	end
	pass("ReceivedUnfilteredMessage", "OnNewMessage")
	pass("MessageDoneFiltering", "OnMessageDoneFiltering")
	pass("ReceivedSystemMessage", "OnNewSystemMessage")
	pass("ChannelLeft", "OnChannelLeft")
	pass("Muted", "OnMuted")
	pass("Unmuted", "OnUnmuted")
	pass("MainChannelSet", "OnMainChannelSet")
	pass("ChannelNameColorUpdated", "ChannelNameColorUpdated")
	speaker.ChannelJoined:Connect(function(name, text)
		local channel = ChatService:GetChannel(name)
		if channel and speaker.ready then
			remote.OnChannelJoined:FireClient(
				player,
				name,
				text,
				channel:GetHistoryLogForSpeaker(speaker),
				channel.ChannelNameColor
			)
		end
	end)
	for _, channel in ChatService:GetAutoJoinChannelList() do
		speaker:JoinChannel(channel.Name)
	end
	ChatService:InternalFireSpeakerAdded(speaker.Name)
	task.defer(function()
		speaker.ready = true
	end)
end

remote.SayMessageRequest.OnServerEvent:Connect(function(player, message, channel)
	local speaker = speakerOf(player)
	if
		speaker
		and type(message) == "string"
		and type(channel) == "string"
		and #message <= (settings.MaximumMessageLength or 200)
	then
		speaker:SayMessage(message, channel)
	end
end)
remote.SetBlockedUserIdsRequest.OnServerEvent:Connect(function(player, userIds)
	local speaker = speakerOf(player)
	if speaker and type(userIds) == "table" then
		speaker.BlockedUserIds = {}
		for _, id in userIds do
			if type(id) == "number" then
				speaker.BlockedUserIds[id] = true
			end
		end
	end
end)
local function mute(change)
	return function(player, name)
		local speaker = speakerOf(player)
		local other = type(name) == "string" and ChatService:GetSpeaker(name)
		if not speaker or not other then
			return false
		end
		speaker[change](speaker, other.Name)
		return true
	end
end
remote.MutePlayerRequest.OnServerInvoke = mute("AddMutedSpeaker")
remote.UnMutePlayerRequest.OnServerInvoke = mute("RemoveMutedSpeaker")
remote.GetInitDataRequest.OnServerInvoke = function(player)
	welcome(player)
	local speaker = speakerOf(player)
	local data = { Channels = {}, SpeakerExtraData = {} }
	for _, channel in speaker.Channels do
		table.insert(data.Channels, {
			channel.Name,
			channel:GetWelcomeMessageForSpeaker(speaker),
			channel:GetHistoryLogForSpeaker(speaker),
			channel.ChannelNameColor,
		})
	end
	for _, other in ChatService.Speakers do
		data.SpeakerExtraData[other.Name] = other.ExtraData
	end
	return data
end

events.Parent = ReplicatedStorage
Players.PlayerAdded:Connect(welcome)
Players.PlayerRemoving:Connect(function(player)
	if speakerOf(player) then
		ChatService:RemoveSpeaker(player.Name)
	end
end)
for _, player in Players:GetPlayers() do
	welcome(player)
end
