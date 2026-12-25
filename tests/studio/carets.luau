-- Where clicks and arrow keys put the cursor of a TextBox.
local Players, UIS, GuiService = game:GetService("Players"), game:GetService("UserInputService"), game:GetService("GuiService")
local gui = Players.LocalPlayer:WaitForChild("PlayerGui")
local out = {}
local s = Instance.new("ScreenGui") s.Name, s.ResetOnSpawn = "S", false s.Parent = gui
Players.LocalPlayer.CameraMinZoomDistance = 12
while GuiService:GetGuiInset().Y == 0 do task.wait() end
task.wait(3)
local inset = GuiService:GetGuiInset()
local vi = UIS:CreateVirtualInput()
local AX, AY = Enum.TextXAlignment, Enum.TextYAlignment
local LONG = "Hello there all of you people ok"
local LINES = "one\ntwo words\n\nfour of them\nfive"
local boxes = {
	{ "short", { Text = "Hello there" } },
	{ "short left", { Text = "Hello there", TextXAlignment = AX.Left } },
	{ "short right", { Text = "Hello there", TextXAlignment = AX.Right } },
	{ "space after", { Text = "Hello there all  " } },
	{ "space after right", { Text = "Hello there all  ", TextXAlignment = AX.Right } },
	{ "long space after", { Text = "Hello there all of you " } },
	{ "long", { Text = LONG } },
	{ "long left", { Text = LONG, TextXAlignment = AX.Left } },
	{ "long right", { Text = LONG, TextXAlignment = AX.Right } },
	{ "accents", { Text = "Zoë é 日本 ok" } },
	{ "lines", { Text = LINES, MultiLine = true, TextSize = 14 } },
	{ "lines top left", { Text = LINES, MultiLine = true, TextSize = 14, TextXAlignment = AX.Left, TextYAlignment = AY.Top } },
	{ "lines bottom right", { Text = LINES, MultiLine = true, TextSize = 14, TextXAlignment = AX.Right, TextYAlignment = AY.Bottom } },
	{ "lines apart", { Text = "one\ntwo words\nfour", MultiLine = true, TextSize = 14, LineHeight = 1.8 } },
	{ "wrapped", { Text = LONG, TextWrapped = true, TextSize = 18 } },
	{ "wrapped lines", { Text = LONG, TextWrapped = true, MultiLine = true, TextSize = 18, TextXAlignment = AX.Left } },
	{ "scaled", { Text = "Hello there", TextScaled = true } },
	{ "rich", { Text = "A <b>bold</b> one", RichText = true } },
	{ "cut", { Text = LONG, TextTruncate = Enum.TextTruncate.AtEnd } },
	{ "empty", { Text = "", PlaceholderText = "Type here" } },
}
local AT = {}
for y = 5, 75, 14 do for x = 4, 176, 43 do table.insert(AT, Vector2.new(x, y)) end end
for x = 10, 170, 16 do table.insert(AT, Vector2.new(x, 40)) end
local function press(at)
	vi:SendMousePosition(at)
	vi:SendMouseButton(at, Enum.UserInputType.MouseButton1, true)
	vi:SendMouseButton(at, Enum.UserInputType.MouseButton1, false)
	task.wait(0.04)
end
local K = Enum.KeyCode
local function key(k)
	vi:SendKey(true, k, false) vi:SendKey(false, k, false)
	task.wait(0.04)
end
local KEYS = { K.Up, K.Up, K.Down, K.Down, K.Down, K.Home, K.Down, K.End, K.Up, K.Left, K.Up, K.Right, K.Down, K.Up, K.Up, K.Up, K.Up }
for i, c in boxes do
	local o = Instance.new("TextBox")
	o.Name, o.Size, o.Position = "Box", UDim2.fromOffset(180, 80), UDim2.fromOffset(300, 200)
	o.TextSize, o.ClearTextOnFocus, o.Font, o.BorderSizePixel = 24, false, Enum.Font.Arial, 0
	for k, v in c[2] do o[k] = v end
	o.Parent = s
	task.wait(0.1)
	local corner = o.AbsolutePosition + inset
	local list = {}
	for _, d in AT do
		press(corner + d)
		table.insert(list, o.CursorPosition)
		o:ReleaseFocus()
	end
	table.insert(out, c[1] .. ", clicks = " .. table.concat(list, " "))
	-- Clicks while it has the focus and shows its end or its start.
	for _, from in if o.Text == "" then { 1 } else { #o.Text + 1, 1 } do
		list = {}
		for x = 10, 170, 16 do
			o:CaptureFocus() o.CursorPosition = from task.wait(0.04)
			press(corner + Vector2.new(x, 40))
			table.insert(list, o.CursorPosition)
			o:ReleaseFocus() task.wait(0.02)
		end
		table.insert(out, c[1] .. ", clicks after " .. (if from == 1 then "start" else "end") .. " = " .. table.concat(list, " "))
	end
	list = {}
	o:CaptureFocus() task.wait(0.04)
	for _, k in KEYS do key(k) table.insert(list, k.Name .. " " .. o.CursorPosition) end
	o:ReleaseFocus()
	table.insert(out, c[1] .. ", keys = " .. table.concat(list, ", "))
	o:Destroy()
end
