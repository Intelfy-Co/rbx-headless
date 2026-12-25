-- The server's side of the legacy chat: speakers, channels and what scripts register.
local Players = game:GetService("Players")
local TextService = game:GetService("TextService")
local Util = require(script.Parent:WaitForChild("Util"))
local ChatChannel = require(script.Parent:WaitForChild("ChatChannel"))
local Speaker = require(script.Parent:WaitForChild("Speaker"))

local ChatService = {
	ChatServiceMajorVersion = 0,
	ChatServiceMinorVersion = 5,
	MessageIdCounter = 0,
	ChatChannels = {},
	Speakers = {},
	FilterMessageFunctions = Util.List(),
	ProcessCommandsFunctions = Util.List(),
}
Util.Events(ChatService, { "ChannelAdded", "ChannelRemoved", "SpeakerAdded", "SpeakerRemoved" })
Util.Functions(ChatService, "FilterMessageFunctions", "FilterMessageFunction")
Util.Functions(ChatService, "ProcessCommandsFunctions", "ProcessCommandsFunction")

function ChatService:AddChannel(name, autoJoin)
	local key = name:lower()
	if self.ChatChannels[key] then
		error(`Channel "{name}" alrady exists.`)
	end
	local channel = ChatChannel.new(self, name)
	self.ChatChannels[key] = channel
	self.eChannelAdded:Fire(name)
	if autoJoin then
		channel.AutoJoin = true
		for _, speaker in self.Speakers do
			speaker:JoinChannel(name)
		end
	end
	return channel
end
function ChatService:RemoveChannel(name)
	local channel = self.ChatChannels[name:lower()]
	if not channel then
		warn(`Channel "{name}" does not exist.`)
		return
	end
	for _, speaker in table.clone(channel.Speakers) do
		speaker:LeaveChannel(channel.Name)
	end
	self.ChatChannels[name:lower()] = nil
	self.eChannelRemoved:Fire(channel.Name)
end
function ChatService:GetChannel(name)
	return self.ChatChannels[name:lower()]
end
function ChatService:GetChannelList()
	local list = {}
	for _, channel in self.ChatChannels do
		if not channel.Private then
			table.insert(list, channel.Name)
		end
	end
	return list
end
function ChatService:GetAutoJoinChannelList()
	local list = {}
	for _, channel in self.ChatChannels do
		if channel.AutoJoin then
			table.insert(list, channel)
		end
	end
	return list
end

local function add(self, name, player)
	local key = name:lower()
	if self.Speakers[key] then
		error(`Speaker "{name}" already exists!`, 2)
	end
	local speaker = Speaker.new(self, name, player)
	self.Speakers[key] = speaker
	return speaker
end
function ChatService:AddSpeaker(name)
	local speaker = add(self, name)
	self.eSpeakerAdded:Fire(name)
	return speaker
end
-- A player's: SpeakerAdded waits until it is in its channels.
function ChatService:InternalAddSpeakerWithPlayerObject(name, player, fire)
	local speaker = add(self, name, player)
	if fire then
		self:InternalFireSpeakerAdded(name)
	end
	return speaker
end
function ChatService:InternalFireSpeakerAdded(name)
	self.eSpeakerAdded:Fire(name)
end
function ChatService:RemoveSpeaker(name)
	local speaker = self.Speakers[name:lower()]
	if not speaker then
		warn(`Speaker "{name}" does not exist!`)
		return
	end
	self.Speakers[name:lower()] = nil
	-- The channels hear that it goes. It does not.
	for key, channel in table.clone(speaker.Channels) do
		speaker.Channels[key] = nil
		channel:InternalRemoveSpeaker(speaker)
	end
	self.eSpeakerRemoved:Fire(speaker.Name)
end
function ChatService:GetSpeaker(name)
	return self.Speakers[name:lower()]
end
-- Only the game's players are found by what they are called, not a script's speakers.
function ChatService:GetSpeakerByUserOrDisplayName(name)
	name = name:lower()
	for _, key in { "Name", "DisplayName" } do
		for _, player in Players:GetPlayers() do
			if player[key]:lower() == name then
				return self:GetSpeaker(player.Name)
			end
		end
	end
	return nil
end
function ChatService:GetSpeakerList()
	local list = {}
	for _, speaker in self.Speakers do
		table.insert(list, speaker.Name)
	end
	return list
end
function ChatService:SendGlobalSystemMessage(message)
	for _, speaker in self.Speakers do
		speaker:SendSystemMessage(message, nil)
	end
end

function ChatService:InternalGetUniqueMessageId()
	local id = self.MessageIdCounter
	self.MessageIdCounter = id + 1
	return id
end
function ChatService:InternalDoMessageFilter(speakerName, message, channel)
	self.FilterMessageFunctions:Run("DoMessageFilter", speakerName, message, channel)
end
function ChatService:InternalDoProcessCommands(speakerName, message, channel)
	return self.ProcessCommandsFunctions:Run("DoProcessCommands", speakerName, message, channel)
end
-- Roblox's text filter, which takes a moment. Text of no player is not filtered.
function ChatService:InternalApplyRobloxFilter(speakerName, message)
	local speaker = self:GetSpeaker(speakerName)
	local player = speaker and speaker:GetPlayer()
	if not player or message == "" then
		return message
	end
	local ok, result = pcall(function()
		return TextService:FilterStringAsync(message, player.UserId):GetNonChatStringForBroadcastAsync()
	end)
	return if ok then result else string.rep("#", #message)
end

return ChatService
