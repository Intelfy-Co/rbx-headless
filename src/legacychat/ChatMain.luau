-- The legacy chat window: PlayerGui.Chat, with the lines of the general channel and the
-- bar to type in. Names, sizes and colors are those Studio's window has.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local modules = game:GetService("Chat"):WaitForChild("ClientChatModules")
local settings = require(modules:WaitForChild("ChatSettings"))
local constants = require(modules:WaitForChild("ChatConstants"))
local events = ReplicatedStorage:WaitForChild("DefaultChatSystemChatEvents")
local player = Players.LocalPlayer
local GENERAL = settings.GeneralChannelName or "All"
local BACK = 0.6
local GRAY = Color3.fromRGB(163, 162, 165)

local function make(class, name, parent, props)
	local o = Instance.new(class)
	o.Name = name
	if o:IsA("GuiObject") then
		o.BackgroundTransparency, o.BackgroundColor3 = 1, GRAY
		o.Size = UDim2.fromScale(1, 1)
	end
	for k, v in props or {} do
		o[k] = v
	end
	o.Parent = parent
	return o
end

-- The instances ----------------------------------------------------------------------
local gui = make("ScreenGui", "Chat", nil, {
	ResetOnSpawn = false,
	DisplayOrder = settings.ScreenGuiDisplayOrder or 6,
	ZIndexBehavior = Enum.ZIndexBehavior.Global,
})
-- Studio works the size out while its view is still 800 by 600, which gives these.
local view = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(800, 600)
local phone = UserInputService.TouchEnabled and math.min(view.X, view.Y) < 500
local window = make("Frame", "Frame", gui, {
	Position = settings.DefaultWindowPosition or UDim2.new(),
	Size = if phone
		then settings.DefaultWindowSizePhone or UDim2.new(0.5, 0, 0.5, 24)
		else UDim2.fromScale(0.4, 0.34),
	BackgroundColor3 = Color3.new(),
})
local barHolder = make("Frame", "ChatBarParentFrame", window, {
	Position = UDim2.new(0, 0, 1, -42),
	Size = UDim2.new(1, 0, 0, 42),
})
local barBack = make("Frame", "Frame", barHolder, {
	BackgroundColor3 = settings.ChatBarBackGroundColor,
	BorderSizePixel = 0,
})
local barBox = make("Frame", "BoxFrame", barBack, {
	Position = UDim2.fromOffset(7, 7),
	Size = UDim2.new(1, -14, 1, -14),
	BackgroundColor3 = settings.ChatBarBoxColor,
	BorderSizePixel = 0,
})
local barInner = make("Frame", "Frame", barBox, {
	Position = UDim2.fromOffset(5, 5),
	Size = UDim2.new(1, -10, 1, -10),
})
local TYPED = {
	Font = settings.ChatBarFont,
	TextSize = if phone then settings.ChatBarTextSizePhone else settings.ChatBarTextSize,
	TextColor3 = settings.ChatBarTextColor,
	TextTransparency = 0.4,
	TextStrokeTransparency = 1,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Top,
	TextWrapped = true,
	Text = "",
}
local box = make("TextBox", "ChatBar", barInner, TYPED)
box.ClearTextOnFocus, box.MultiLine, box.Active = false, false, true
local mode = make("TextButton", "MessageMode", barInner, TYPED)
mode.Size, mode.TextColor3 = UDim2.new(), settings.DefaultChannelNameColor or Color3.fromRGB(35, 76, 142)
mode.TextYAlignment = Enum.TextYAlignment.Center
local hint = make("TextLabel", "TextLabel", barInner, TYPED)
hint.Text = if phone then "Tap here to chat" else 'To chat click here or press "/" key'

local tabsHolder = make("Frame", "ChannelsBarParentFrame", window, {
	Size = UDim2.new(1, 0, 0, 34),
	Visible = settings.ShowChannelsBar == true,
})
local tabs = make("Frame", "Frame", tabsHolder)
local tabScroller = make(
	"Frame",
	"ScrollerFrame",
	make("Frame", "ScrollerSizer", make("Frame", "ScrollingBase", tabs, { ClipsDescendants = true }))
)
local logHolder = make("Frame", "ChatChannelParentFrame", window, {
	Position = UDim2.fromOffset(0, 2),
	Size = UDim2.new(1, 0, 1, -46),
	BackgroundColor3 = settings.BackGroundColor,
	BorderSizePixel = 0,
})
local scroller = make("ScrollingFrame", "Scroller", make("Frame", "Frame_MessageLogDisplay", logHolder), {
	Position = UDim2.fromOffset(0, 3),
	Size = UDim2.new(1, -4, 1, -6),
	CanvasSize = UDim2.new(),
	ScrollBarThickness = 0,
	Active = true,
})
make("UIListLayout", "UIListLayout", scroller, { SortOrder = Enum.SortOrder.LayoutOrder })
local resizer = make("ImageButton", "ImageButton", window, {
	Position = UDim2.new(1, -42, 1, -42),
	Size = UDim2.fromOffset(42, 42),
	BackgroundColor3 = Color3.new(),
	Visible = settings.WindowResizable == true,
})
make("ImageLabel", "ImageLabel", resizer, {
	Position = UDim2.fromScale(0.2, 0.2),
	Size = UDim2.fromScale(0.8, 0.8),
	ImageTransparency = 1,
})

local function addTab(name)
	if tabScroller:FindFirstChild("Frame_" .. name) then
		return
	end
	local share = 1 / (settings.ChannelsBarFullTabSize or 4)
	local tab = make("Frame", "Frame_" .. name, tabScroller, {
		Size = UDim2.fromScale(share, 1),
		Position = UDim2.fromScale(share * #tabScroller:GetChildren(), 0),
	})
	local back = make("Frame", "BackgroundFrame", tab, {
		Position = UDim2.fromOffset(1, 1),
		Size = UDim2.new(1, -2, 1, -2),
	})
	for _, kind in { "UnselectedFrame", "SelectedFrame" } do
		make("TextButton", "TextButton", make("Frame", kind, back, { Visible = kind == "UnselectedFrame" }), {
			Text = name,
			Font = if kind == "SelectedFrame" then Enum.Font.SourceSansBold else Enum.Font.SourceSans,
			TextSize = settings.ChatChannelsTabTextSize,
			TextColor3 = Color3.new(1, 1, 1),
		})
	end
end

-- Showing and fading -----------------------------------------------------------------
local active, allowed, barOff = true, true, false
local function refresh()
	window.Visible = active and allowed
end
local lines = {}
local fades = 0
local function tween(o, goals)
	TweenService:Create(o, TweenInfo.new(settings.ChatDefaultFadeDuration or 0.8), goals):Play()
end
local function showBack(shown)
	for o, transparency in { [barBack] = BACK, [barBox] = BACK, [logHolder] = BACK, [box] = 0.4, [hint] = 0.4, [mode] = 0.4 } do
		local key = if o:IsA("Frame") then "BackgroundTransparency" else "TextTransparency"
		tween(o, { [key] = if shown then transparency else 1 })
	end
end
local function showLines(shown)
	for _, line in lines do
		local fade = line.view[if shown then "FadeInFunction" else "FadeOutFunction"]
		if fade then
			fade(if shown then 0 else 1)
		end
	end
end
local hovered, backShown, linesShown = false, true, true
-- The back goes a while after the window was last in use, and its lines later.
local function used(byMessage)
	fades += 1
	local mine = fades
	if not linesShown then
		linesShown = true
		showLines(true)
	end
	if not backShown and (not byMessage or settings.ChatShouldFadeInFromNewInformation) then
		backShown = true
		showBack(true)
	end
	if hovered or box:IsFocused() then
		return
	end
	task.delay(settings.ChatWindowBackgroundFadeOutTime or 3.5, function()
		if fades == mine then
			backShown = false
			showBack(false)
		end
	end)
	task.delay(settings.ChatWindowTextFadeOutTime or 30, function()
		if fades == mine then
			linesShown = false
			showLines(false)
		end
	end)
end
window.MouseEnter:Connect(function()
	hovered = true
	used()
end)
window.MouseLeave:Connect(function()
	hovered = false
	used()
end)

-- Lines --------------------------------------------------------------------------------
local creators, creatorUtil = {}, require(modules:WaitForChild("MessageCreatorModules"):WaitForChild("Util"))
for _, module in modules.MessageCreatorModules:GetChildren() do
	if module:IsA("ModuleScript") and module.Name ~= "Util" then
		local ok, creator = pcall(require, module)
		if ok and type(creator) == "table" and creator[creatorUtil.KEY_MESSAGE_TYPE] then
			creators[creator[creatorUtil.KEY_MESSAGE_TYPE]] = creator[creatorUtil.KEY_CREATOR_FUNCTION]
		end
	end
end
local order = 0
local function arrange()
	local width, height = scroller.AbsoluteSize.X, 0
	for _, line in lines do
		local tall = line.view[creatorUtil.KEY_GET_HEIGHT](width)
		line.view[creatorUtil.KEY_BASE_FRAME].Size = UDim2.new(1, 0, 0, tall)
		height += tall
	end
	local atEnd = scroller.CanvasPosition.Y + scroller.AbsoluteWindowSize.Y >= scroller.CanvasSize.Y.Offset - 10
	scroller.CanvasSize = UDim2.fromOffset(0, height)
	if atEnd then
		scroller.CanvasPosition = Vector2.new(0, math.max(0, height - scroller.AbsoluteWindowSize.Y))
	end
end
local function removeLine(index)
	local line = table.remove(lines, index)
	line.view[creatorUtil.KEY_BASE_FRAME]:Destroy()
end
local messagesChanged = Instance.new("BindableEvent")
local function addLine(data)
	if data.OriginalChannel ~= GENERAL and settings.EchoMessagesInGeneralChannel == false then
		return
	end
	local create = creators[data.MessageType] or creators[creatorUtil.DEFAULT_MESSAGE_CREATOR]
	local view = create and create(data, GENERAL)
	if not view then
		return
	end
	order += 1
	view[creatorUtil.KEY_BASE_FRAME].LayoutOrder = order
	view[creatorUtil.KEY_BASE_FRAME].Parent = scroller
	table.insert(lines, { id = data.ID, view = view })
	if #lines > (settings.MessageHistoryLengthPerChannel or 50) then
		removeLine(1)
	end
	arrange()
	used(true)
	messagesChanged:Fire(#lines)
end
window:GetPropertyChangedSignal("AbsoluteSize"):Connect(arrange)
local function systemMessage(text, color)
	addLine({
		ID = -1,
		OriginalChannel = GENERAL,
		MessageLength = #text,
		MessageType = constants.MessageTypeSystem,
		IsFiltered = true,
		Message = text,
		Time = os.time(),
		ExtraData = { ChatColor = color },
	})
end

-- Channels -----------------------------------------------------------------------------
local channels, target = {}, GENERAL
local function setTarget(name)
	target = name
	local color = channels[string.lower(name)] and channels[string.lower(name)].color
	mode.Text = if name == GENERAL then "" else `[{name}] `
	mode.TextColor3 = color or settings.DefaultChannelNameColor or Color3.fromRGB(35, 76, 142)
	local width = if name == GENERAL
		then 0
		else TextService:GetTextSize(mode.Text, mode.TextSize, mode.Font, Vector2.new(1000, 1000)).X
	mode.Size = if width > 0 then UDim2.new(0, width, 1, 0) else UDim2.new()
	for _, o in { box, hint } do
		o.Position, o.Size = UDim2.fromOffset(width, 0), UDim2.new(1, -width, 1, 0)
	end
end
local function channelJoined(name, welcome, history, color, quiet)
	channels[string.lower(name)] = { name = name, color = color }
	addTab(name)
	for _, message in history or {} do
		addLine(message)
	end
	if welcome and welcome ~= "" and not (quiet and name ~= GENERAL) then
		addLine({
			ID = -1,
			OriginalChannel = name,
			MessageLength = #welcome,
			MessageType = constants.MessageTypeWelcome,
			IsFiltered = true,
			Message = welcome,
			Time = os.time(),
			ExtraData = {},
		})
	end
end

-- What command modules are given.
local ChatWindow = {}
local Channel = {}
Channel.__index = Channel
function Channel:ClearMessageLog()
	while lines[1] do
		removeLine(1)
	end
	order = 0
	arrange()
end
function ChatWindow:GetChannel(name)
	local channel = channels[string.lower(name)]
	return if channel then setmetatable({ Name = channel.name }, Channel) else nil
end
function ChatWindow:GetCurrentChannel()
	return self:GetChannel(GENERAL)
end
function ChatWindow:GetTargetMessageChannel()
	return target
end
function ChatWindow:SetTargetChannel(name)
	setTarget(name)
end
function ChatWindow:SystemMessage(text, color)
	systemMessage(text, color)
end

local commands = {}
for _, module in modules:WaitForChild("CommandModules"):GetChildren() do
	if module:IsA("ModuleScript") and module.Name ~= "Util" then
		local ok, command = pcall(require, module)
		if ok and type(command) == "table" and command.ProcessorType == 1 and command.ProcessorFunction then
			table.insert(commands, command.ProcessorFunction)
		end
	end
end

-- The bar --------------------------------------------------------------------------------
local messagePosted = Instance.new("BindableEvent")
local function send(text)
	for _, run in commands do
		if run(text, ChatWindow, settings) then
			return
		end
	end
	text = string.gsub(text, "%s+", " ")
	if text ~= "" then
		messagePosted:Fire(text)
		events.SayMessageRequest:FireServer(text, target)
	end
end
box.Focused:Connect(function()
	hint.Visible = false
	used()
end)
box.FocusLost:Connect(function(entered)
	if entered then
		local text = box.Text
		box.Text = ""
		send(text)
	end
	hint.Visible = box.Text == ""
	used()
end)

-- What the server says -------------------------------------------------------------------
events.OnNewMessage.OnClientEvent:Connect(addLine)
events.OnNewSystemMessage.OnClientEvent:Connect(addLine)
events.OnMessageDoneFiltering.OnClientEvent:Connect(function(data)
	for _, line in lines do
		if line.id == data.ID then
			line.view[creatorUtil.KEY_UPDATE_TEXT_FUNC](data)
			arrange()
			return
		end
	end
end)
events.OnChannelJoined.OnClientEvent:Connect(function(name, welcome, history, color)
	channelJoined(name, welcome, history, color)
end)
events.OnChannelLeft.OnClientEvent:Connect(function(name)
	channels[string.lower(name)] = nil
	local tab = tabScroller:FindFirstChild("Frame_" .. name)
	if tab then
		tab:Destroy()
	end
	if target == name then
		setTarget(GENERAL)
	end
end)
events.OnMainChannelSet.OnClientEvent:Connect(setTarget)
-- These show nothing in the window. Listening keeps them from waiting for a listener.
local function nothing() end
events.OnMuted.OnClientEvent:Connect(nothing)
events.OnUnmuted.OnClientEvent:Connect(nothing)

-- StarterGui's SetCore and GetCore ---------------------------------------------------------
local links = { ChatWindow = {}, SetCore = {}, GetCore = {} }
local function hear(kind, name, fn)
	local event = Instance.new("BindableEvent")
	event.Event:Connect(fn)
	links[kind][name] = event
end
local function answer(name, fn)
	local ask = Instance.new("BindableFunction")
	ask.OnInvoke = fn
	links.GetCore[name] = ask
end
hear("SetCore", "ChatMakeSystemMessage", function(value)
	if type(value) ~= "table" or type(value.Text) ~= "string" then
		return
	end
	addLine({
		ID = -1,
		OriginalChannel = GENERAL,
		MessageLength = #value.Text,
		MessageType = constants.MessageTypeSetCore,
		IsFiltered = true,
		Message = value.Text,
		Time = os.time(),
		ExtraData = { ChatColor = value.Color, Font = value.Font, TextSize = value.TextSize },
	})
end)
hear("SetCore", "ChatWindowPosition", function(value)
	window.Position = value
end)
-- A size becomes whole pixels between the smallest and the largest, and is kept as a
-- share of the screen.
hear("SetCore", "ChatWindowSize", function(value)
	local screen = gui.AbsoluteSize
	local function pixels(size)
		return Vector2.new(
			math.floor(size.X.Scale * screen.X + size.X.Offset),
			math.floor(size.Y.Scale * screen.Y + size.Y.Offset)
		)
	end
	local size = pixels(value):Min(pixels(settings.MaximumWindowSize or UDim2.fromScale(1, 1))):Max(pixels(settings.MinimumWindowSize or UDim2.fromScale(0.3, 0.25)))
	window.Size = UDim2.fromScale(size.X / screen.X, size.Y / screen.Y)
end)
hear("SetCore", "ChatBarDisabled", function(value)
	barOff = value == true
	box.TextEditable = not barOff
end)
answer("ChatWindowPosition", function()
	return window.Position
end)
answer("ChatWindowSize", function()
	return window.Size
end)
answer("ChatBarDisabled", function()
	return barOff
end)
hear("ChatWindow", "SetVisible", function(value)
	active = value == true
	refresh()
end)
hear("ChatWindow", "CoreGuiEnabled", function(value)
	allowed = value == true
	refresh()
end)
hear("ChatWindow", "FocusChatBar", function()
	if window.Visible and not barOff then
		box:CaptureFocus()
	end
end)
hear("ChatWindow", "SpecialKeyPressed", function(key)
	if key == Enum.SpecialKey.ChatHotkey and window.Visible and not barOff then
		box:CaptureFocus()
	end
end)
links.ChatWindow.MessagesChanged = messagesChanged
links.ChatWindow.MessagePosted = messagePosted

gui.Parent = player:WaitForChild("PlayerGui")
local start = events.GetInitDataRequest:InvokeServer()
for _, channel in start.Channels do
	channelJoined(channel[1], channel[2], channel[3], channel[4], true)
end
events.ChannelNameColorUpdated.OnClientEvent:Connect(nothing)
StarterGui:SetCore("CoreGuiChatConnections", links)
used()

return {}
