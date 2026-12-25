-- What a module in MessageCreatorModules returns: [KEY_MESSAGE_TYPE] = the type it shows
-- and [KEY_CREATOR_FUNCTION] = a function(messageData, channelName) that returns the
-- line: its frame, its label and the functions the window calls on it.
local TextService = game:GetService("TextService")
local modules = script.Parent.Parent
local settings = require(modules:WaitForChild("ChatSettings"))
local localization = require(modules:WaitForChild("ChatLocalization"))

local Util = {
	MESSAGE_CREATOR_MODULES_VERSION = 1,
	DEFAULT_MESSAGE_CREATOR = "UnknownMessage",
	KEY_MESSAGE_TYPE = "MessageType",
	KEY_CREATOR_FUNCTION = "MessageCreatorFunc",
	KEY_BASE_FRAME = "BaseFrame",
	KEY_BASE_MESSAGE = "BaseMessage",
	KEY_UPDATE_TEXT_FUNC = "UpdateTextFunction",
	KEY_GET_HEIGHT = "GetHeightFunction",
	KEY_FADE_IN = "FadeInFunction",
	KEY_FADE_OUT = "FadeOutFunction",
	KEY_UPDATE_ANIMATION = "UpdateAnimFunction",
}

local function escape(text)
	text = string.gsub(text, "&", "&amp;")
	text = string.gsub(text, "<", "&lt;")
	return (string.gsub(text, ">", "&gt;"))
end
local function widthOf(text, size, font)
	return TextService:GetTextSize(text, size, font, Vector2.new(1000, 1000)).X
end

-- A line: what stands before the text as { text, color, Button = true, Gap = pixels
-- after it }, then the text itself, which starts behind as many spaces as they take.
function Util:Line(data, before, text)
	local extra = data.ExtraData or {}
	local font = extra.Font or settings.DefaultFont or Enum.Font.SourceSansBold
	local size = extra.TextSize or settings.ChatWindowTextSize or 18
	local color = extra.ChatColor or settings.DefaultMessageColor or Color3.new(1, 1, 1)
	local frame = Instance.new("Frame")
	frame.Size, frame.BackgroundTransparency = UDim2.new(1, 0, 0, size), 1
	local function label(class, parent)
		local o = Instance.new(class)
		o.Selectable, o.BackgroundTransparency = false, 1
		o.Font, o.TextSize = font, size
		o.TextStrokeTransparency = 0.75
		o.TextXAlignment, o.TextYAlignment = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top
		o.Parent = parent
		return o
	end
	local main = label("TextLabel", frame)
	main.Position, main.Size = UDim2.new(0, 8, 0, 0), UDim2.new(1, -14, 1, 0)
	main.TextWrapped, main.ClipsDescendants, main.RichText = true, true, true
	main.TextColor3 = color
	local space, at, count = widthOf(" ", size, font), 0, 0
	for _, item in before do
		local width = widthOf(item[1], size, font)
		local o = label(if item.Button then "TextButton" else "TextLabel", main)
		o.Position, o.Size = UDim2.new(0, at, 0, 0), UDim2.new(0, width, 0, size)
		o.Text, o.TextColor3 = item[1], item[2]
		if item.Pressed and o:IsA("TextButton") then
			o.MouseButton1Click:Connect(item.Pressed)
		end
		at += width + (item.Gap or 0)
		count += math.ceil(width / space) + (if item.Button then 1 else 0)
	end
	local pad = string.rep(" ", count)
	local plain = ""
	local function show(message)
		local shown = localization:LocalizeFormattedMessage(message or string.rep("_", data.MessageLength or 0))
		plain = pad .. shown
		main.Text = if count > 0 then `<font dir="ltr">{pad}</font>{escape(shown)}` else escape(shown)
	end
	show(text)
	local function fade(transparency)
		for _, o in { main, table.unpack(main:GetChildren()) } do
			o.TextTransparency = transparency
			o.TextStrokeTransparency = 0.75 + 0.25 * transparency
		end
	end
	return {
		[self.KEY_BASE_FRAME] = frame,
		[self.KEY_BASE_MESSAGE] = main,
		[self.KEY_UPDATE_TEXT_FUNC] = function(message)
			show(message.Message)
		end,
		[self.KEY_GET_HEIGHT] = function(width)
			return TextService:GetTextSize(plain, size, font, Vector2.new(math.max(1, width - 14), 10000)).Y
		end,
		[self.KEY_FADE_IN] = fade,
		[self.KEY_FADE_OUT] = fade,
	}
end

-- "{Room}" before a line of another channel that the general one shows.
function Util:ChannelLabel(before, data, channelName, name)
	if channelName ~= data.OriginalChannel then
		local extra = data.ExtraData or {}
		table.insert(before, {
			`\{{name or data.OriginalChannel}}`,
			extra.ChannelColor or Color3.new(1, 1, 1),
			Button = true,
			Gap = 3,
		})
	end
end
-- "[VIP] " for each tag, and "[Name]:".
function Util:SpeakerLabels(before, data)
	local extra = data.ExtraData or {}
	for _, tag in extra.Tags or {} do
		table.insert(before, { `[{tag.TagText}] `, tag.TagColor or Color3.new(1, 1, 1) })
	end
	table.insert(before, {
		`[{data.SpeakerDisplayName or data.FromSpeaker}]:`,
		extra.NameColor or settings.DefaultNameColor or Color3.new(1, 1, 1),
		Button = true,
	})
end

return Util
