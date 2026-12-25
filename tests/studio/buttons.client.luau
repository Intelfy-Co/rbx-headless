local me = game:GetService("Players").LocalPlayer
local input, area, cas = game:GetService("UserInputService"), game:GetService("GuiService"), game:GetService("ContextActionService")
local ask = game.ReplicatedStorage:WaitForChild("Ask")
if not me.Character then
	me.CharacterAdded:Wait()
end
local pg = me:WaitForChild("PlayerGui")
task.wait(9)
local out, heard = {}, {}
local function note(text)
	table.insert(heard, text)
end
local function flush(name)
	task.wait(0.2)
	table.insert(out, `{name} = {table.concat(heard, ", ")}`)
	table.clear(heard)
end
local function fmt(v)
	if type(v) == "number" then
		return string.format("%.4g", v)
	elseif typeof(v) == "Vector2" then
		return string.format("%.4g,%.4g", v.X, v.Y)
	elseif typeof(v) == "Vector3" then
		return string.format("%.4g,%.4g,%.4g", v.X, v.Y, v.Z)
	elseif typeof(v) == "UDim2" then
		return string.format("%.4g,%.4g,%.4g,%.4g", v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset)
	elseif typeof(v) == "Color3" then
		return string.format("%.3g,%.3g,%.3g", v.R, v.G, v.B)
	elseif typeof(v) == "EnumItem" then
		return v.Name
	end
	return tostring(v)
end
local COMMON = { "Active", "AnchorPoint", "AutomaticSize", "BackgroundColor3", "BackgroundTransparency", "BorderSizePixel", "ClipsDescendants", "LayoutOrder", "Position", "Size", "SizeConstraint", "Visible", "ZIndex", "Selectable", "AbsolutePosition", "AbsoluteSize" }
local IMAGE = { "Image", "ImageColor3", "ImageTransparency", "ImageRectOffset", "ImageRectSize", "ScaleType", "ResampleMode" }
local MORE = {
	ScreenGui = { "ResetOnSpawn", "DisplayOrder", "IgnoreGuiInset", "ScreenInsets", "ZIndexBehavior", "Enabled", "AbsolutePosition", "AbsoluteSize" },
	ImageButton = { "AutoButtonColor", "HoverImage", "PressedImage", "Modal", "Style" },
	TextLabel = { "Text", "TextSize", "TextScaled", "TextWrapped", "TextColor3", "TextTransparency", "TextStrokeTransparency", "TextStrokeColor3", "TextXAlignment", "TextYAlignment", "FontFace", "RichText", "TextTruncate" },
}
local function tell(o, name)
	local list = {}
	for _, keys in { if o:IsA("GuiObject") then COMMON else {}, if o:IsA("ImageLabel") or o:IsA("ImageButton") then IMAGE else {}, MORE[o.ClassName] or {} } do
		for _, k in keys do
			if k == "FontFace" then
				local f = (o :: any)[k]
				table.insert(list, `font {f.Family} {f.Weight.Name}`)
			else
				table.insert(list, `{k} {fmt((o :: any)[k])}`)
			end
		end
	end
	table.insert(out, `{name}, {o.Name}, {o.ClassName} = {table.concat(list, "; ")}`)
end
local function tree(name)
	local g = pg:FindFirstChild("ContextActionGui")
	if not g then
		table.insert(out, `{name} = none`)
		return
	end
	tell(g, name)
	for i, d in g:GetDescendants() do
		tell(d, `{name} {i} in {d.Parent.Name}`)
	end
end
local function places(name)
	local list = {}
	local g = pg:FindFirstChild("ContextActionGui")
	for _, d in if g then g:GetDescendants() else {} do
		if d:IsA("ImageButton") then
			table.insert(list, `{d.Name} {fmt(d.Position)} {fmt(d.Size)} {d.Visible}`)
		end
	end
	table.insert(out, `{name} = {table.concat(list, "; ")}`)
end
local log = true
local function act(result)
	return function(name, state, io)
		if log then
			note(`{name} {state.Name} {io.UserInputType.Name} {io.UserInputState.Name} {io.KeyCode.Name} {fmt(io.Position)} {fmt(io.Delta)}`)
		end
		return result
	end
end
tree("before")
pg.DescendantAdded:Connect(function(o)
	if o:FindFirstAncestor("ContextActionGui") or o.Name == "ContextActionGui" then
		note(`+ {o.Name}`)
	end
end)
cas:BindAction("jumpy", act(), true)
note("bound")
flush("bound with a button")
tree("one button")
local b = cas:GetButton("jumpy")
note(tostring(b) .. " " .. tostring(b and b.Parent))
flush("GetButton")
cas:SetTitle("jumpy", "Go")
cas:SetDescription("jumpy", "Goes")
flush("titled")
tree("titled")
cas:SetImage("jumpy", "rbxasset://textures/ui/GuiImagePlaceholder.png")
tree("with an image")
cas:SetPosition("jumpy", UDim2.new(0.5, -20, 0.25, 10))
places("placed")
cas:SetTitle("jumpy", "A rather long title for a button")
tree("a long title")
cas:SetTitle("jumpy", "")
local vi = input:CreateVirtualInput()
local Begin, Change, End = Enum.UserInputState.Begin, Enum.UserInputState.Change, Enum.UserInputState.End
local function touch(id, state, at)
	vi:SendTouch(id, state, at - area:GetInsetArea(Enum.ScreenInsets.None).Min)
	task.wait(0.05)
end
local function mid(o)
	return (o.AbsolutePosition + o.AbsoluteSize / 2) // 1
end
local function shade(o)
	local icon = o:FindFirstChildWhichIsA("ImageLabel")
	return `{o.Image} {fmt(o.ImageColor3)} {fmt(o.ImageTransparency)}{if icon then ` {icon.Image} {fmt(icon.ImageColor3)}` else ""}`
end
input.InputBegan:Connect(function(io, sunk) note(`began {io.UserInputType.Name} {sunk}`) end)
input.InputEnded:Connect(function(io, sunk) note(`ended {io.UserInputType.Name} {sunk}`) end)
if b then
	b.Activated:Connect(function() note("activated") end)
	local at = mid(b)
	touch(1, Begin, at)
	note(shade(b))
	flush("pressed")
	touch(1, End, at)
	note(shade(b))
	flush("let go")
	touch(1, Begin, at)
	touch(1, Change, at + Vector2.new(5, 0))
	flush("moved on it")
	touch(1, Change, at + Vector2.new(80, 0))
	flush("moved off it")
	touch(1, Change, at)
	flush("moved back")
	touch(1, Change, at + Vector2.new(80, 0))
	touch(1, End, at + Vector2.new(80, 0))
	flush("let go off it")
	touch(1, Begin, at + Vector2.new(80, 0))
	touch(1, Change, at)
	flush("moved onto it")
	touch(1, End, at)
	flush("let go on it")
	touch(1, Begin, at)
	touch(2, Begin, at + Vector2.new(4, 4))
	flush("two fingers")
	touch(1, End, at)
	flush("the first gone")
	touch(2, End, at + Vector2.new(4, 4))
	flush("both gone")
	cas:BindAction("other", act(), false, Enum.KeyCode.K)
	touch(1, Begin, at)
	flush("pressed again")
	cas:UnbindAction("jumpy")
	flush("unbound while pressed")
	touch(1, End, at)
	flush("and let go")
	tree("after")
end
cas:UnbindAllActions()
log = false
for i = 1, 9 do
	cas:BindAction("n" .. i, act(), true, Enum.KeyCode.K)
	places(`with {i}`)
end
table.clear(heard)
cas:UnbindAction("n2")
places("without n2")
cas:BindAction("n2", act(), true)
places("n2 again")
cas:BindAction("n1", act(), true)
places("n1 again")
cas:BindAction("n1", act(), false)
places("n1 with no button")
cas:BindAction("n9", act(), true)
places("n9 once more")
note(tostring(cas:GetButton("n9")))
note(tostring(cas:GetButton("n1")))
note(tostring(cas:GetButton("nothing")))
flush("GetButton of others")
cas:SetPosition("n3", UDim2.fromOffset(10, 10))
cas:UnbindAction("n3")
cas:BindAction("n3", act(), true)
places("n3 after it was placed")
cas:BindActionAtPriority("n4", act(), true, 5000, Enum.KeyCode.K)
places("n4 first")
ask:InvokeServer("respawn")
task.wait(2)
places("respawned")
cas:UnbindAllActions()
places("all unbound")
tree("all unbound, the rest")
-- BindActivate.
log = true
table.clear(heard)
ask:InvokeServer("tool")
local tool = me.Backpack:WaitForChild("One")
tool.Activated:Connect(function() note("activated") end)
tool.Deactivated:Connect(function() note("deactivated") end)
tool.Equipped:Connect(function(m)
	m.Button1Down:Connect(function() note("tool mouse down") end)
	m.Button1Up:Connect(function() note("tool mouse up") end)
end)
local mouse = me:GetMouse()
mouse.Button1Down:Connect(function() note("mouse down") end)
mouse.Button1Up:Connect(function() note("mouse up") end)
me.Character:WaitForChild("Humanoid"):EquipTool(tool)
cas:BindActivate(Enum.UserInputType.Keyboard, Enum.KeyCode.K)
local function key(code)
	vi:SendKey(true, code, false)
	task.wait(0.05)
	flush(`{#out} {code.Name} down`)
	vi:SendKey(false, code, false)
	task.wait(0.05)
	flush(`{#out} {code.Name} up`)
end
key(Enum.KeyCode.K)
key(Enum.KeyCode.J)
cas:BindAction("k", act(), false, Enum.KeyCode.K)
key(Enum.KeyCode.K)
cas:UnbindAction("k")
tool.ManualActivationOnly = true
key(Enum.KeyCode.K)
cas:UnbindActivate(Enum.UserInputType.Keyboard, Enum.KeyCode.K)
key(Enum.KeyCode.K)
ask:InvokeServer("tell", table.concat(out, "\n"))
