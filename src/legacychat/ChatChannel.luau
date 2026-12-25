-- One channel: who is in it, who is muted, and how a message gets from one to all.
local Util = require(script.Parent:WaitForChild("Util"))

local ChatChannel = {}
ChatChannel.__index = ChatChannel
Util.Functions(ChatChannel, "FilterMessageFunctions", "FilterMessageFunction")
Util.Functions(ChatChannel, "ProcessCommandsFunctions", "ProcessCommandsFunction")

function ChatChannel.new(service, name)
	local self = setmetatable({
		ChatService = service,
		Name = name,
		WelcomeMessage = "",
		Joinable = true,
		Leavable = true,
		AutoJoin = false,
		Private = false,
		Speakers = {},
		Mutes = {},
		MaxHistory = 200,
		HistoryIndex = 0,
		ChatHistory = {},
		FilterMessageFunctions = Util.List(),
		ProcessCommandsFunctions = Util.List(),
	}, ChatChannel)
	Util.Events(self, {
		"Destroyed",
		"MessagePosted",
		"SpeakerJoined",
		"SpeakerLeft",
		"SpeakerMuted",
		"SpeakerUnmuted",
	})
	return self
end

function ChatChannel:GetSpeakerList()
	local list = {}
	for _, speaker in self.Speakers do
		table.insert(list, speaker.Name)
	end
	return list
end
function ChatChannel:InternalAddSpeaker(speaker)
	self.Speakers[speaker.Name:lower()] = speaker
	self.eSpeakerJoined:Fire(speaker.Name)
end
function ChatChannel:InternalRemoveSpeaker(speaker)
	self.Speakers[speaker.Name:lower()] = nil
	self.eSpeakerLeft:Fire(speaker.Name)
end

local function because(text, reason)
	return if reason then `{text} for the following reason(s): {reason}` else text
end
function ChatChannel:KickSpeaker(name, reason)
	local speaker = self.ChatService:GetSpeaker(name)
	if not speaker then
		error(`Speaker "{name}" does not exist!`)
	end
	speaker:SendSystemMessage(because(`You were kicked from '{self.Name}'`, reason), self.Name)
	speaker:LeaveChannel(self.Name)
	self:SendSystemMessage(because(`{speaker.Name} was kicked`, reason))
end
function ChatChannel:MuteSpeaker(name, reason, length)
	local speaker = self.ChatService:GetSpeaker(name)
	if not speaker then
		error(`Speaker "{name}" does not exist!`)
	end
	self.Mutes[name:lower()] = if length and length > 0 then os.time() + length else 0
	if reason then
		self:SendSystemMessage(because(`{speaker.Name} was muted`, reason))
	end
	self.eSpeakerMuted:Fire(speaker.Name, reason, length)
	if self.Speakers[name:lower()] then
		speaker.eMuted:Fire(self.Name, reason, length)
	end
end
function ChatChannel:UnmuteSpeaker(name)
	local speaker = self.ChatService:GetSpeaker(name)
	if not speaker then
		error(`Speaker "{name}" does not exist!`)
	end
	self.Mutes[name:lower()] = nil
	self.eSpeakerUnmuted:Fire(speaker.Name)
	if self.Speakers[name:lower()] then
		speaker.eUnmuted:Fire(self.Name)
	end
end
function ChatChannel:IsSpeakerMuted(name)
	return self.Mutes[name:lower()] ~= nil
end

-- What a speaker that joins is told: the channel's own text, or what a function says.
function ChatChannel:RegisterGetWelcomeMessageFunction(fn)
	if type(fn) ~= "function" then
		error("RegisterGetWelcomeMessageFunction must provide a function")
	end
	self.WelcomeFunction = fn
end
function ChatChannel:UnRegisterGetWelcomeMessageFunction()
	self.WelcomeFunction = nil
end
function ChatChannel:GetWelcomeMessageFunction()
	return self.WelcomeFunction
end
function ChatChannel:GetWelcomeMessageForSpeaker(speaker)
	return if self.WelcomeFunction then self.WelcomeFunction(speaker) else self.WelcomeMessage
end
function ChatChannel:SetChannelNameColor(color)
	self.ChannelNameColor = color
	for _, speaker in self.Speakers do
		speaker:UpdateChannelNameColor(self.Name, color)
	end
end

-- The messages that a speaker who joins later still gets.
function ChatChannel:GetHistoryLog()
	return table.clone(self.ChatHistory)
end
function ChatChannel:GetHistoryLogForSpeaker(speaker)
	local list = {}
	for _, message in self.ChatHistory do
		if not message.FromSpeaker or self:CanCommunicate(message.FromSpeaker, speaker) then
			table.insert(list, table.clone(message))
		end
	end
	return list
end
function ChatChannel:InternalAddMessageToHistoryLog(message)
	table.insert(self.ChatHistory, message)
	while #self.ChatHistory > self.MaxHistory do
		table.remove(self.ChatHistory, 1)
	end
end
function ChatChannel:CanCommunicate(fromName, to)
	local from = self.ChatService:GetSpeaker(fromName)
	local player = from and from:GetPlayer()
	return not (player and to:IsUserBlocked(player.UserId))
end

function ChatChannel:GetMessageType(_, fromSpeaker)
	return if not fromSpeaker then "System" elseif self.IsWhisper then "Whisper" else "Message"
end
function ChatChannel:InternalCreateMessageObject(message, fromSpeaker, isFiltered, extraData)
	local kind = self:GetMessageType(message, fromSpeaker)
	local speaker = fromSpeaker and self.ChatService:GetSpeaker(fromSpeaker)
	local player = speaker and speaker:GetPlayer()
	local extra = {}
	for k, v in if speaker then speaker.ExtraData else {} do
		extra[k] = v
	end
	for k, v in extraData or {} do
		extra[k] = v
	end
	return {
		ID = self.ChatService:InternalGetUniqueMessageId(),
		FromSpeaker = fromSpeaker,
		SpeakerDisplayName = player and player.DisplayName,
		SpeakerUserId = if player then player.UserId elseif speaker then 0 else -1,
		OriginalChannel = self.Name,
		MessageLength = #message,
		MessageLengthUtf8 = utf8.len(utf8.nfcnormalize(message)) or #message,
		MessageType = kind,
		IsFiltered = isFiltered,
		Message = message,
		Time = os.time(),
		ExtraData = extra,
	}
end
local function with(message, changes, without)
	local copy = table.clone(message)
	for k, v in changes do
		copy[k] = v
	end
	for _, k in without or {} do
		copy[k] = nil
	end
	return copy
end
-- Who said it sees its text at once. The others get that it was said, and its text once
-- it is filtered.
local function announce(message, text, to, channel)
	local own = to.Name == message.FromSpeaker
	to:InternalSendMessage(with(message, { IsFiltered = own, Message = if own then text else nil }), channel)
end
local function deliver(message, text, to, channel)
	to:InternalSendFilteredMessage(
		with(message, { IsFiltered = true, IsFilterResult = false, Message = text }, { "FilterResult" }),
		channel
	)
end

function ChatChannel:InternalPostMessage(fromSpeaker, text, extraData)
	local name = fromSpeaker.Name
	if self.ProcessCommandsFunctions:Run("DoProcessCommands", name, text, self.Name) then
		return false
	end
	local until_ = self.Mutes[name:lower()]
	if until_ and until_ > 0 and os.time() >= until_ then
		self:UnmuteSpeaker(name)
	elseif until_ then
		local localization = require(game:GetService("Chat").ClientChatModules.ChatLocalization)
		self:SendSystemMessageToSpeaker(
			localization:FormatMessageToSend(
				"GameChat_ChatChannel_MutedInChannel",
				"You are muted and cannot talk in this channel"
			),
			name
		)
		return false
	end
	local message = self:InternalCreateMessageObject(text, name, false, extraData)
	self.FilterMessageFunctions:Run("DoMessageFilter", name, message, self.Name)
	self.ChatService:InternalDoMessageFilter(name, message, self.Name)
	text = message.Message
	message.Message = nil
	local heard = {}
	for _, speaker in self.Speakers do
		if not speaker:IsSpeakerMuted(name) and self:CanCommunicate(name, speaker) then
			table.insert(heard, speaker)
			announce(message, text, speaker, self.Name)
		end
	end
	self.eMessagePosted:Fire(table.clone(message))
	text = self.ChatService:InternalApplyRobloxFilter(name, text)
	message.FilterResult, message.IsFilterResult, message.IsFiltered = text, false, true
	self:InternalAddMessageToHistoryLog(with(message, { Message = text }))
	for _, speaker in heard do
		if self.Speakers[speaker.Name:lower()] == speaker then
			deliver(message, text, speaker, self.Name)
		end
	end
	return message
end
-- A message that only one speaker gets. Both have to exist.
function ChatChannel:SendMessageToSpeaker(text, toName, fromName, extraData)
	local to = self.Speakers[toName:lower()]
	local from = fromName and self.ChatService:GetSpeaker(fromName)
	if not to or not from then
		warn(`Speaker '{toName}' is not in channel '{self.Name}' and cannot be sent a message`)
		return
	elseif to:IsSpeakerMuted(fromName) or not self:CanCommunicate(fromName, to) then
		return
	end
	local message = self:InternalCreateMessageObject(text, from.Name, false, extraData)
	message.Message = nil
	announce(message, text, to, self.Name)
	text = self.ChatService:InternalApplyRobloxFilter(from.Name, text)
	deliver(message, text, to, self.Name)
end

function ChatChannel:SendSystemMessage(text, extraData)
	local message = self:InternalCreateMessageObject(text, nil, true, extraData)
	self.eMessagePosted:Fire(table.clone(message))
	self:InternalAddMessageToHistoryLog(message)
	for _, speaker in self.Speakers do
		speaker:InternalSendSystemMessage(table.clone(message), self.Name)
	end
	return message
end
function ChatChannel:SendSystemMessageToSpeaker(text, name, extraData)
	local speaker = self.Speakers[name:lower()]
	if not speaker then
		warn(`Speaker '{name}' is not in channel '{self.Name}' and cannot be sent a system message`)
		return
	end
	speaker:InternalSendSystemMessage(self:InternalCreateMessageObject(text, nil, true, extraData), self.Name)
end

return ChatChannel
