-- The chat's settings. Setting one fires SettingsChanged with its name and value.
local Players = game:GetService("Players")
local function flag(name)
	local ok, value = pcall(function()
		return (Players :: any)[name]
	end)
	return ok and value == true
end

local values = {
	WindowDraggable = false,
	WindowResizable = false,
	ShowChannelsBar = false,
	GamepadNavigationEnabled = false,
	AllowMeCommand = false,
	ShowUserOwnFilteredMessage = true,
	ChatOnWithTopBarOff = false,
	ScreenGuiDisplayOrder = 6,
	ShowFriendJoinNotification = true,
	PlayerDisplayNamesEnabled = true,
	BubbleChatEnabled = flag("BubbleChat"),
	ClassicChatEnabled = flag("ClassicChat"),
	ChatWindowTextSize = 18,
	ChatChannelsTabTextSize = 18,
	ChatBarTextSize = 18,
	ChatWindowTextSizePhone = 14,
	ChatChannelsTabTextSizePhone = 18,
	ChatBarTextSizePhone = 14,
	DefaultFont = Enum.Font.SourceSansBold,
	ChatBarFont = Enum.Font.SourceSansBold,
	BackGroundColor = Color3.new(0, 0, 0),
	DefaultMessageColor = Color3.new(1, 1, 1),
	DefaultNameColor = Color3.new(1, 1, 1),
	ChatBarBackGroundColor = Color3.new(0, 0, 0),
	ChatBarBoxColor = Color3.new(1, 1, 1),
	ChatBarTextColor = Color3.new(0, 0, 0),
	ChannelsTabUnselectedColor = Color3.new(0, 0, 0),
	ChannelsTabSelectedColor = Color3.fromRGB(30, 30, 30),
	DefaultChannelNameColor = Color3.fromRGB(35, 76, 142),
	WhisperChannelNameColor = Color3.fromRGB(102, 14, 102),
	ErrorMessageTextColor = Color3.fromRGB(245, 50, 50),
	MinimumWindowSize = UDim2.fromScale(0.3, 0.25),
	MaximumWindowSize = UDim2.fromScale(1, 1),
	DefaultWindowPosition = UDim2.new(),
	DefaultWindowSizePhone = UDim2.new(0.5, 0, 0.5, 24),
	DefaultWindowSizeTablet = UDim2.new(0.4, 0, 0.3, 24),
	DefaultWindowSizeDesktop = UDim2.new(0.3, 0, 0.25, 24),
	ChatWindowBackgroundFadeOutTime = 3.5,
	ChatWindowTextFadeOutTime = 30,
	ChatDefaultFadeDuration = 0.8,
	ChatShouldFadeInFromNewInformation = false,
	ChatAnimationFPS = 20,
	GeneralChannelName = "All",
	EchoMessagesInGeneralChannel = true,
	ChannelsBarFullTabSize = 4,
	MaxChannelNameLength = 12,
	RightClickToLeaveChannelEnabled = false,
	MessageHistoryLengthPerChannel = 50,
	MaximumMessageLength = 200,
	DisallowedWhiteSpace = { "\n", "\r", "\t", "\v", "\f" },
	ClickOnPlayerNameToWhisper = true,
	ClickOnChannelNameToSetMainChannel = true,
	BubbleChatMessageTypes = { "Message", "Whisper" },
}
local changed = Instance.new("BindableEvent")
return setmetatable({ SettingsChanged = changed.Event }, {
	__index = values,
	__newindex = function(_, key, value)
		values[key] = value
		changed:Fire(key, value)
	end,
})
