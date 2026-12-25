-- One that talks: a player, or a name that a script added.
local Util = require(script.Parent:WaitForChild("Util"))

local Speaker = {}
Speaker.__index = Speaker

function Speaker.new(service, name, player)
	local self = setmetatable({
		ChatService = service,
		Name = name,
		PlayerObj = player,
		ExtraData = {},
		Channels = {},
		MutedSpeakers = {},
		BlockedUserIds = {},
	}, Speaker)
	Util.Events(self, {
		"ReceivedMessage",
		"ReceivedUnfilteredMessage",
		"MessageDoneFiltering",
		"ReceivedSystemMessage",
		"ChannelJoined",
		"ChannelLeft",
		"Muted",
		"Unmuted",
		"SaidMessage",
		"ExtraDataUpdated",
		"MainChannelSet",
		"ChannelNameColorUpdated",
	})
	return self
end

function Speaker:GetPlayer()
	return self.PlayerObj
end
function Speaker:GetNameForDisplay()
	return if self.PlayerObj then self.PlayerObj.DisplayName else self.Name
end

function Speaker:JoinChannel(name)
	if self.Channels[name:lower()] then
		warn(`Speaker is already in channel "{name}"`)
		return
	end
	local channel = self.ChatService:GetChannel(name)
	if not channel then
		error(`Channel "{name}" does not exist!`)
	end
	self.Channels[name:lower()] = channel
	channel:InternalAddSpeaker(self)
	self.eChannelJoined:Fire(channel.Name, channel:GetWelcomeMessageForSpeaker(self))
end
function Speaker:LeaveChannel(name)
	local channel = self.Channels[name:lower()]
	if not channel then
		warn(`Speaker is not in channel "{name}"`)
		return
	end
	self.Channels[name:lower()] = nil
	channel:InternalRemoveSpeaker(self)
	self.eChannelLeft:Fire(channel.Name)
end
function Speaker:IsInChannel(name)
	return self.Channels[name:lower()] ~= nil
end
function Speaker:GetChannelList()
	local list = {}
	for _, channel in self.Channels do
		table.insert(list, channel.Name)
	end
	return list
end
function Speaker:SetMainChannel(name)
	self.eMainChannelSet:Fire(name)
end

-- Commands come first, wherever they are said.
function Speaker:SayMessage(message, channelName, extraData)
	if self.ChatService:InternalDoProcessCommands(self.Name, message, channelName) or not channelName then
		return
	end
	local channel = self.Channels[channelName:lower()]
	if not channel then
		return
	end
	local said = channel:InternalPostMessage(self, message, extraData)
	if said then
		self.eSaidMessage:Fire(table.clone(said), channel.Name)
	end
	return said
end
function Speaker:SendMessage(message, channelName, fromSpeaker, extraData)
	local channel = self.Channels[channelName:lower()]
	if channel then
		channel:SendMessageToSpeaker(message, self.Name, fromSpeaker, extraData)
	else
		warn(`Speaker '{self.Name}' is not in channel '{channelName}' and cannot be sent a message`)
	end
end
function Speaker:SendSystemMessage(message, channelName, extraData)
	local channel = self.Channels[channelName:lower()]
	if channel then
		channel:SendSystemMessageToSpeaker(message, self.Name, extraData)
	else
		warn(`Speaker '{self.Name}' is not in channel '{channelName}' and cannot be sent a system message`)
	end
end

function Speaker:SetExtraData(key, value)
	self.ExtraData[key] = value
	self.eExtraDataUpdated:Fire(key, value)
end
function Speaker:GetExtraData(key)
	return self.ExtraData[key]
end
function Speaker:UpdateChannelNameColor(channelName, color)
	self.eChannelNameColorUpdated:Fire(channelName, color)
end

function Speaker:AddMutedSpeaker(name)
	self.MutedSpeakers[name:lower()] = true
end
function Speaker:RemoveMutedSpeaker(name)
	self.MutedSpeakers[name:lower()] = nil
end
function Speaker:IsSpeakerMuted(name)
	return self.MutedSpeakers[name:lower()]
end
function Speaker:IsUserBlocked(userId)
	return self.BlockedUserIds[userId] == true
end

function Speaker:InternalSendMessage(message, channelName)
	self.eReceivedUnfilteredMessage:Fire(message, channelName)
end
function Speaker:InternalSendFilteredMessage(message, channelName)
	self.eReceivedMessage:Fire(message, channelName)
	self.eMessageDoneFiltering:Fire(message, channelName)
end
function Speaker:InternalSendSystemMessage(message, channelName)
	self.eReceivedSystemMessage:Fire(message, channelName)
end

return Speaker
