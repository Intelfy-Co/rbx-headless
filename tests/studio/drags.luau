local UIS, RunS = game:GetService("UserInputService"), game:GetService("RunService")
local gui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
local out, rows = {}, {}
local s = Instance.new("ScreenGui") s.Name, s.ResetOnSpawn = "S", false s.Parent = gui
local function n(v) return string.format("%g", math.round(v * 100) / 100 + 0) end
local function text(v)
	if typeof(v) == "Instance" or type(v) == "table" and v.UserInputType then
		if v.ClassName == "InputObject" then return v.UserInputState.Name .. "@" .. n(v.Position.X) .. "," .. n(v.Position.Y) end
		return v.Name
	end
	if type(v) == "number" then return n(v) end
	if type(v) == "table" then local o = {} for _, x in v do table.insert(o, text(x)) end return "[" .. table.concat(o, " ") .. "]" end
	if typeof(v) == "Vector2" then return n(v.X) .. "," .. n(v.Y) end
	return tostring(v)
end
local SPEEDS = { TouchPan = true, TouchPinch = true, TouchRotate = true }
local function hear(o, name, as)
	o[name]:Connect(function(...) local a = {} for i = 1, select("#", ...) do a[i] = text((select(i, ...))) end if SPEEDS[name] then table.remove(a, 3) end table.insert(rows, as .. "." .. name .. "(" .. table.concat(a, " ") .. ")") end)
end
local OBJ = { "InputBegan", "InputChanged", "InputEnded", "MouseEnter", "MouseLeave" }
local BTN = { "Activated", "SecondaryActivated", "MouseButton1Down", "MouseButton1Up", "MouseButton1Click", "MouseButton2Down", "MouseButton2Up", "MouseButton2Click" }
local function make(class, name, x, y, w, h, parent, props)
	local o = Instance.new(class) o.Name = name o.Position, o.Size = UDim2.fromOffset(x, y), UDim2.fromOffset(w, h)
	for k, v in props or {} do o[k] = v end
	for _, e in OBJ do hear(o, e, name) end
	if o:IsA("GuiButton") then for _, e in BTN do hear(o, e, name) end end
	o:GetPropertyChangedSignal("GuiState"):Connect(function() table.insert(rows, name .. ":" .. o.GuiState.Name) end)
	o.Parent = parent or s
	return o
end
for _, e in { "InputBegan", "InputChanged", "InputEnded", "TouchTap", "TouchTapInWorld", "TouchPan", "TouchSwipe" } do hear(UIS, e, "UIS") end
game:GetService("Players").LocalPlayer.CameraMinZoomDistance = 12
local vi = UIS:CreateVirtualInput()
local function case(name, fn)
	task.wait(0.55) table.clear(rows)
	local ok, e = pcall(fn)
	task.wait(0.15)
	table.insert(out, name .. " = " .. (ok and "" or "error " .. tostring(e) .. " ") .. table.concat(rows, " "))
	table.clear(rows)
end
local B1, B2, B3 = Enum.UserInputType.MouseButton1, Enum.UserInputType.MouseButton2, Enum.UserInputType.MouseButton3
local K, T = Enum.KeyCode, Enum.UserInputState
local inset = Vector2.zero
while inset.Y == 0 do inset = game:GetService("GuiService"):GetGuiInset() task.wait() end
task.wait(3)
local function at(o, dx, dy) return o.AbsolutePosition + o.AbsoluteSize / 2 + inset + Vector2.new(dx or 0, dy or 0) end
local OFF = Vector2.new(700, 400)
local function move(p) vi:SendMousePosition(p) table.insert(rows, "|") task.wait(0.05) end
local function press(p, b, down) vi:SendMouseButton(p, b or B1, down) table.insert(rows, "|") task.wait(0.05) end
local function click(p, b) press(p, b, true) press(p, b, false) end
local function touch(i, state, p) vi:SendTouch(i, state, p) table.insert(rows, "|") task.wait(0.05) end
local function key(k, down) vi:SendKey(down, k, false) table.insert(rows, "|") task.wait(0.05) end
local V = Vector2.new
local F
-- What a frame let go does is in the recording of scrolls.
local thrown
local function scroller(props, x, parent)
	local f = make("ScrollingFrame", parent and "I" or "F", x or 420, 100, 100, 100, parent, { CanvasSize = UDim2.fromOffset(0, 500), BorderSizePixel = 0 })
	for k, v in props or {} do f[k] = v end
	f:GetPropertyChangedSignal("CanvasPosition"):Connect(function() if not thrown then table.insert(rows, f.Name .. "@" .. n(f.CanvasPosition.Y)) end end)
	return f
end
local function drag(name, build, from, by, steps, last)
	thrown = false
	local made = { build() }
	task.wait(0.1)
	case(name, function()
		local p = made[1].AbsolutePosition + inset + from
		touch(1, T.Begin, p)
		for k = 1, steps do vi:SendTouch(1, T.Change, p + by * k) table.insert(rows, "|") task.wait() end
		-- At rest, so that nothing coasts, unless it is to.
		if last then task.wait(0.4) end
		table.insert(rows, "|")
		thrown = true
		vi:SendTouch(1, T.End, p + by * steps) task.wait(if last then 0.1 else 0.03)
		table.insert(rows, "|")
	end)
	made[1]:Destroy() if made[2] then made[2]:Destroy() end
end
local UP, MID = V(0, -6), V(50, 80)
local function with(class, props, ...) local hears = { ... } return function() local f = scroller() local o = make(class, "G", 5, 20, 90, 70, f, props) for _, e in hears do if string.sub(e, 1, 1) == "F" then hear(f, string.sub(e, 2), "F") else hear(o, e, "G") end end return f end end
drag("a button, inside", with("TextButton"), MID, UP, 8, true)
drag("a button, leaving", with("TextButton"), MID, UP, 16, true)
drag("a button, thrown", with("TextButton"), MID, UP, 8)
drag("a button, swipe heard, thrown", with("TextButton", nil, "TouchSwipe", "FTouchSwipe"), MID, UP, 8)
drag("the frame's own TouchPan heard", with("Frame", nil, "FTouchPan"), MID, UP, 16, true)
drag("a button's TouchPan heard, inside", with("TextButton", nil, "TouchPan"), MID, V(0, -5), 10, true)
drag("a button's TouchPan heard, leaving", with("TextButton", nil, "TouchPan"), MID, UP, 16, true)
drag("a frame's TouchPan heard", with("Frame", nil, "TouchPan"), MID, UP, 16, true)
drag("an active frame, leaving", with("Frame", { Active = true }), MID, UP, 16, true)
drag("an active frame's TouchPan heard, leaving", with("Frame", { Active = true }, "TouchPan"), MID, UP, 16, true)
drag("a text box, leaving", with("TextBox"), MID, UP, 16, true)
drag("a text box's TouchPan heard, leaving", with("TextBox", nil, "TouchPan"), MID, UP, 16, true)
drag("a button's TouchTap heard, leaving", with("TextButton", nil, "TouchTap", "TouchLongPress"), MID, UP, 16, true)
drag("from outside", with("TextButton"), V(50, 120), UP, 16, true)
drag("the frame alone, leaving", function() return scroller() end, MID, UP, 16, true)
drag("an inactive frame alone", function() return scroller({ Active = false }) end, MID, UP, 16, true)
local function nested(inner, at)
	return function() local f = scroller() local g = scroller(inner, 5, f) g.Position, g.Size = UDim2.fromOffset(5, 20), UDim2.fromOffset(90, 70) if at then g.CanvasPosition = V(0, at) end return f end
end
drag("a scroller in one", nested(), MID, UP, 8, true)
drag("a scroller in one, at its end", nested(nil, 430), MID, UP, 8, true)
drag("a scroller in one, past its start", nested(), V(50, 40), V(0, 6), 8, true)
drag("one that cannot scroll in one", nested({ CanvasSize = UDim2.new() }), MID, UP, 8, true)
drag("one not enabled in one", nested({ ScrollingEnabled = false }), MID, UP, 8, true)
drag("one that scrolls across in one", nested({ CanvasSize = UDim2.fromOffset(500, 70) }), MID, UP, 8, true)
drag("one that scrolls across in one, sideways", nested({ CanvasSize = UDim2.fromOffset(500, 70) }), MID, V(-6, 0), 6, true)
drag("a button over one beside it", function() local f = scroller() local b = make("TextButton", "B", 420, 150, 100, 60, nil, { ZIndex = 5 }) return f, b end, MID, UP, 12, true)
local INS = { Active = true }
local function plain(props) return function() return scroller(props) end end
drag("outside to the frame alone", plain(), V(50, 120), UP, 12, true)
drag("outside to an active frame in it", with("Frame", INS), V(50, 120), UP, 18, true)
drag("a tap on the frame alone", plain(), MID, V(0, 0), 0, true)
drag("a short drag on the frame alone", plain(), MID, V(0, -3), 3, true)
drag("a short drag on a button", with("TextButton"), MID, V(0, -3), 3, true)
drag("a throw on the frame alone", plain(), MID, UP, 6)
drag("across the frame alone", plain(), V(80, 50), V(-6, 0), 8, true)
drag("a frame with nothing to scroll", plain({ CanvasSize = UDim2.new() }), MID, UP, 6, true)
drag("a frame that is not enabled", plain({ ScrollingEnabled = false }), MID, UP, 6, true)
drag("an active frame with nothing to scroll", plain({ CanvasSize = UDim2.new(), Active = true }), MID, UP, 6, true)
drag("a button that is not active", with("TextButton", { Active = false }), MID, UP, 6, true)
drag("a button that is not interactable", with("TextButton", { Interactable = false }), MID, UP, 6, true)
drag("a list of cards, up", nested({ CanvasSize = UDim2.fromOffset(500, 0), ScrollingDirection = Enum.ScrollingDirection.X }), MID, UP, 10, true)
drag("a list of cards, flat, up", nested({ CanvasSize = UDim2.fromOffset(500, 0) }), MID, UP, 10, true)
drag("a list of cards, aslant", nested({ CanvasSize = UDim2.fromOffset(500, 0), ScrollingDirection = Enum.ScrollingDirection.X }), MID, V(-2, -6), 10, true)
drag("a list of cards, across", nested({ CanvasSize = UDim2.fromOffset(500, 0), ScrollingDirection = Enum.ScrollingDirection.X }), MID, V(-6, 0), 8, true)
drag("three, the inmost with nothing", function()
	local f = nested({ CanvasSize = UDim2.new() })()
	local h = make("ScrollingFrame", "H", 0, 0, 90, 70, f.I, { CanvasSize = UDim2.new() })
	return f
end, MID, UP, 12, true)
drag("a button in a scroller with nothing", function()
	local f = nested({ CanvasSize = UDim2.new() })()
	make("TextButton", "G", 0, 0, 80, 70, f.I) return f
end, MID, UP, 12, true)
drag("onto a button outside", function() local f = scroller() local b = make("TextButton", "B", 420, 30, 100, 60) return f, b end, MID, UP, 18, true)
drag("back into the frame", plain(), V(50, 30), V(0, -6), 12, true)
drag("disabled as it scrolls", function() local f = scroller() f:GetPropertyChangedSignal("CanvasPosition"):Connect(function() if f.CanvasPosition.Y >= 18 then f.ScrollingEnabled = false end end) return f end, MID, UP, 8, true)
drag("the button goes as it scrolls", function() local f = with("TextButton")() f:GetPropertyChangedSignal("CanvasPosition"):Connect(function() if f.CanvasPosition.Y >= 18 and f:FindFirstChild("G") then f.G:Destroy() end end) return f end, MID, UP, 8, true)
drag("the frame hides as it scrolls", function() local f = scroller() f:GetPropertyChangedSignal("CanvasPosition"):Connect(function() if f.CanvasPosition.Y >= 18 then f.Visible = false end end) return f end, MID, UP, 8, true)
drag("a frame that moves with the mouse heard", function() local f = with("TextButton")() hear(f.G, "MouseMoved", "G") hear(f, "MouseMoved", "F") return f end, MID, UP, 6, true)
drag("Modal beneath", function() local f = scroller() local b = make("TextButton", "B", 420, 100, 100, 100, nil, { ZIndex = -5, Active = true }) return f, b end, MID, UP, 6, true)
drag("a button in an active card", function() local f = scroller() local c = make("Frame", "C", 5, 20, 90, 70, f, INS) make("TextButton", "G", 0, 0, 90, 70, c) return f end, MID, UP, 8, true)
drag("a button's TouchSwipe heard", with("TextButton", nil, "TouchSwipe"), MID, UP, 8, true)
drag("a button's TouchTap heard", with("TextButton", nil, "TouchTap"), MID, UP, 8, true)
drag("a button's TouchLongPress heard", with("TextButton", nil, "TouchLongPress"), MID, UP, 8, true)
drag("a button's TouchPinch heard", with("TextButton", nil, "TouchPinch"), MID, UP, 8, true)
drag("another button's TouchPan heard", function() local f = with("TextButton")() hear(make("TextButton", "H", 5, 100, 90, 70, f), "TouchPan", "H") return f end, MID, UP, 8, true)
drag("an active frame's TouchSwipe heard, thrown", with("Frame", INS, "TouchSwipe"), MID, UP, 6)
drag("an active frame's TouchPan and TouchSwipe heard, thrown", with("Frame", INS, "TouchPan", "TouchSwipe"), MID, UP, 6)
drag("a button's TouchPan and TouchSwipe heard, thrown", with("TextButton", nil, "TouchPan", "TouchSwipe"), MID, UP, 8)
drag("nothing to scroll in one that is not enabled", function() local f = nested({ CanvasSize = UDim2.new() })() f.ScrollingEnabled = false return f end, MID, UP, 8, true)
drag("across, in one that goes down", nested({ CanvasSize = UDim2.fromOffset(0, 500) }), MID, V(-6, 0), 8, true)
drag("down, across, in one that goes both ways", function() local f = nested({ CanvasSize = UDim2.fromOffset(0, 500) })() f.CanvasSize = UDim2.fromOffset(500, 500) return f end, MID, V(-6, 0), 8, true)
local function two(name, second, third)
	F = scroller()
	task.wait(0.1)
	case(name, function()
		local p = F.AbsolutePosition + inset
		touch(1, T.Begin, p + V(30, 80))
		for k = 1, 5 do vi:SendTouch(1, T.Change, p + V(30, 80 - 6 * k)) table.insert(rows, "|") task.wait() end
		touch(2, T.Begin, p + second)
		for k = 1, 5 do vi:SendTouch(2, T.Change, p + second + V(0, -6 * k)) table.insert(rows, "|") task.wait() end
		for k = 6, 8 do vi:SendTouch(1, T.Change, p + V(30, 80 - 6 * k)) table.insert(rows, "|") task.wait() end
		task.wait(0.4)
		touch(third, T.End, p + (if third == 1 then V(30, 32) else second + V(0, -30)))
		touch(3 - third, T.End, p + (if third == 2 then V(30, 32) else second + V(0, -30)))
	end)
	F:Destroy()
end
thrown = false
two("two fingers, the first lifts first", V(70, 80), 1)
two("two fingers, the second lifts first", V(70, 80), 2)
