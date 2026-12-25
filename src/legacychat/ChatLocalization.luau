-- The chat's texts travel with a key and the values in them, and each client turns them
-- into its own language: into English here, with the wording of Roblox's own translation.
local KEY, DEFAULT, PARAMS = "{RBX_LOCALIZATION_KEY}", "{RBX_LOCALIZATION_DEFAULT}", "{RBX_LOCALIZATION_PARAMS}"

local Localization = {}
local ENGLISH = {
	GameChat_ChatServiceRunner_ChannelDoesNotExist = "Channel {RBX_NAME} does not exist.",
	GameChat_ChatServiceRunner_YouAreNotInChannel = "You are not in channel {RBX_NAME}",
	GameChat_ChatServiceRunner_YouCannotJoinChannel = "You cannot join channel {RBX_NAME}",
	GameChat_ChatServiceRunner_YouCannotLeaveChannel = "You cannot leave channel {RBX_NAME}",
	GameChat_ChatService_YouHaveLeftChannel = "You have left channel '{RBX_NAME}'",
	GameChat_PrivateMessaging_NowChattingWith = "You are now privately chatting with {RBX_NAME}",
	GameChat_ChatCommandsTeller_TeamCommand = "/team <message> or /t <message> : send a team chat to people on your team.",
}

function Localization:Get(_, default)
	return default
end
function Localization:FormatMessageToSend(key, default, name, value)
	local text = KEY .. key .. DEFAULT .. default
	return if name then `{text}{PARAMS}{name}={value}` else text
end
function Localization:LocalizeFormattedMessage(message)
	if string.sub(message, 1, #KEY) ~= KEY then
		return message
	end
	local middle = string.find(message, DEFAULT, 1, true)
	if not middle then
		return message
	end
	local key = string.sub(message, #KEY + 1, middle - 1)
	local rest = string.sub(message, middle + #DEFAULT)
	local last = string.find(rest, PARAMS, 1, true)
	local text = ENGLISH[key]
	if not text then
		return if last then string.sub(rest, 1, last - 1) else rest
	end
	-- As in Studio, a value ends at its first space.
	for name, value in string.gmatch(if last then string.sub(rest, last + #PARAMS) else "", "([%w_]+)=(%S+)") do
		text = string.gsub(text, "{" .. name .. "}", (string.gsub(value, "%%", "%%%%")))
	end
	return text
end
return Localization
