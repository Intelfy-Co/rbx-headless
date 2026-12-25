local UIS, RunS = game:GetService("UserInputService"), game:GetService("RunService")
local gui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
local out, rows = {}, {}
local s = Instance.new("ScreenGui") s.Name, s.ResetOnSpawn = "S", false s.Parent = gui
local function n(v) return string.format("%g", math.round(v * 100) / 100 + 0) end
local function text(v)
	if typeof(v) == "Instance" or type(v) == "table" and v.UserInputType then
		if v.ClassName == "InputObject" then return "{" .. v.UserInputType.Name .. " " .. v.KeyCode.Name .. " " .. v.UserInputState.Name .. " " .. n(v.Position.X) .. "," .. n(v.Position.Y) .. "," .. n(v.Position.Z) .. " " .. n(v.Delta.X) .. "," .. n(v.Delta.Y) .. "}" end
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
local OBJ = { "InputBegan", "InputChanged", "InputEnded", "MouseEnter", "MouseLeave", "MouseMoved", "MouseWheelForward", "MouseWheelBackward", "TouchTap", "TouchPan", "TouchSwipe", "TouchLongPress" }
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
for _, e in { "InputBegan", "InputChanged", "InputEnded", "TouchStarted", "TouchMoved", "TouchEnded", "TouchTap", "TouchTapInWorld", "TouchPan", "TouchSwipe", "TouchLongPress", "PointerAction" } do hear(UIS, e, "UIS") end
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
local function at(o, dx, dy) return o.AbsolutePosition + o.AbsoluteSize / 2 + inset + Vector2.new(dx or 0, dy or 0) end
local OFF = Vector2.new(700, 400)
local function move(p) vi:SendMousePosition(p) table.insert(rows, "|") task.wait(0.05) end
local function press(p, b, down) vi:SendMouseButton(p, b or B1, down) table.insert(rows, "|") task.wait(0.05) end
local function click(p, b) press(p, b, true) press(p, b, false) end
local function touch(i, state, p) vi:SendTouch(i, state, p) table.insert(rows, "|") task.wait(0.05) end
local function key(k, down) vi:SendKey(down, k, false) table.insert(rows, "|") task.wait(0.05) end
move(OFF)
do
	local seen
	local c = UIS.InputBegan:Connect(function(i) seen = seen or typeof(i) .. " " .. type(i) .. " " .. i.ClassName .. " " .. tostring(i) .. " " .. i.Name .. " " .. tostring(i.Parent) .. " " .. tostring(i:IsA("Instance")) end)
	click(OFF) task.wait(0.1) c:Disconnect()
	table.insert(out, "an InputObject = " .. tostring(seen))
end

local A = make("TextButton", "A", 200, 100, 80, 40)
local B = make("TextButton", "B", 300, 100, 80, 40)
case("hover on and off", function() move(at(A)) move(at(A, 5, 3)) move(OFF) end)
case("hover to a neighbor", function() move(at(A)) move(at(B)) move(OFF) end)
case("click", function() move(at(A)) click(at(A)) move(OFF) end)
case("click without moving first", function() click(at(A)) move(OFF) end)
case("press, drag off, release", function() move(at(A)) press(at(A), B1, true) move(OFF) press(OFF, B1, false) end)
case("press, drag off and back, release", function() move(at(A)) press(at(A), B1, true) move(OFF) move(at(A)) press(at(A), B1, false) move(OFF) end)
case("press outside, release on it", function() press(OFF, B1, true) move(at(A)) press(at(A), B1, false) move(OFF) end)
case("press one, release on the other", function() move(at(A)) press(at(A), B1, true) move(at(B)) press(at(B), B1, false) move(OFF) end)
case("double click", function() move(at(A)) click(at(A)) click(at(A)) move(OFF) end)
case("three clicks and a late one", function() move(at(A)) click(at(A)) click(at(A)) click(at(A)) task.wait(0.8) click(at(A)) move(OFF) end)
case("right click", function() move(at(A)) click(at(A), B2) move(OFF) end)
case("right press, drag off, release", function() move(at(A)) press(at(A), B2, true) move(OFF) press(OFF, B2, false) end)
case("middle click", function() move(at(A)) click(at(A), B3) move(OFF) end)
case("both buttons", function() move(at(A)) press(at(A), B1, true) press(at(A), B2, true) press(at(A), B1, false) press(at(A), B2, false) move(OFF) end)
case("wheel on it", function() move(at(A)) vi:SendPointerAction(at(A), { Wheel = 1 }) task.wait(0.05) vi:SendPointerAction(at(A), { Wheel = -1 }) task.wait(0.05) move(OFF) end)
case("pan and pinch on it", function() move(at(A)) vi:SendPointerAction(at(A), { Pan = Vector2.new(3, 4) }) task.wait(0.05) vi:SendPointerAction(at(A), { Pinch = 0.5 }) task.wait(0.05) move(OFF) end)
case("click nothing", function() click(OFF) end)
case("wheel on nothing", function() vi:SendPointerAction(OFF, { Wheel = 1 }) task.wait(0.05) end)

case("hidden while hovered", function() move(at(A)) A.Visible = false task.wait(0.1) table.insert(rows, "|") A.Visible = true task.wait(0.1) table.insert(rows, "|") move(OFF) end)
case("moved from under the mouse", function() move(at(A)) A.Position = UDim2.fromOffset(200, 300) task.wait(0.1) table.insert(rows, "|") A.Position = UDim2.fromOffset(200, 100) task.wait(0.1) table.insert(rows, "|") move(OFF) end)
case("hidden while pressed", function() local p = at(A) move(p) press(p, B1, true) A.Visible = false task.wait(0.1) table.insert(rows, "|") press(p, B1, false) A.Visible = true move(OFF) end)
case("gui disabled while hovered", function() move(at(A)) s.Enabled = false task.wait(0.1) table.insert(rows, "|") s.Enabled = true task.wait(0.1) table.insert(rows, "|") move(OFF) end)
case("not interactable while hovered", function() move(at(A)) A.Interactable = false task.wait(0.1) table.insert(rows, "|") click(at(A)) A.Interactable = true task.wait(0.1) table.insert(rows, "|") move(OFF) end)
case("not interactable while pressed", function() move(at(A)) press(at(A), B1, true) A.Interactable = false task.wait(0.1) table.insert(rows, "|") press(at(A), B1, false) A.Interactable = true task.wait(0.1) move(OFF) end)
case("not active", function() A.Active = false move(at(A)) click(at(A)) move(OFF) A.Active = true end)
for _, sink in Enum.InputSink:GetEnumItems() do
	case("a button sinking " .. sink.Name, function() A.InputSink = sink move(at(A)) click(at(A)) click(at(A), B2) vi:SendPointerAction(at(A), { Wheel = 1 }) task.wait(0.05) move(OFF) A.InputSink = Enum.InputSink.Activate end)
end

local P = make("Frame", "P", 200, 200, 200, 100)
local C = make("TextButton", "C", 20, 20, 80, 40, P)
local L = make("TextLabel", "L", 10, 10, 20, 20, C)
case("a button in a frame", function() move(at(P, 80, 0)) move(at(C, 20, 10)) move(at(L)) click(at(L)) move(at(P, 80, 0)) click(at(P, 80, 0)) move(OFF) end)
P.Active = true
case("a button in an active frame", function() move(at(P, 80, 0)) move(at(C, 20, 10)) click(at(C, 20, 10)) move(at(P, 80, 0)) click(at(P, 80, 0)) vi:SendPointerAction(at(P, 80, 0), { Wheel = 1 }) task.wait(0.05) move(OFF) end)
P.Active = false
local O = make("Frame", "O", 100, 100, 100, 100, nil, { ZIndex = 5 })
O.Position = UDim2.fromOffset(200, 90)
case("a frame over a button", function() move(at(A)) click(at(A)) move(OFF) end)
O.Active = true
case("an active frame over a button", function() move(at(A)) click(at(A)) click(at(A), B2) move(OFF) end)
O.Active = false
for _, sink in Enum.InputSink:GetEnumItems() do
	case("a frame sinking " .. sink.Name .. " over a button", function() O.InputSink = sink move(at(A)) click(at(A)) vi:SendPointerAction(at(A), { Wheel = 1 }) task.wait(0.05) move(OFF) end)
end
O.InputSink = Enum.InputSink.None
O:Destroy()
local B0 = make("TextButton", "Over", 220, 100, 80, 40, nil, { ZIndex = 3 })
case("two buttons over each other", function() move(at(A, 20, 0)) click(at(A, 20, 0)) move(at(A, -30, 0)) move(at(A, 20, 0)) move(OFF) end)
B0:Destroy()

local X = make("TextBox", "X", 200, 350, 100, 30, nil, { Text = "abc", ClearTextOnFocus = false })
for _, e in { "Focused", "FocusLost" } do hear(X, e, "X") end
for _, k in { "Text", "CursorPosition", "SelectionStart" } do X:GetPropertyChangedSignal(k):Connect(function() table.insert(rows, "X:" .. k .. "=" .. tostring(X[k])) end) end
for _, e in { "TextBoxFocused", "TextBoxFocusReleased" } do hear(UIS, e, "UIS") end
case("typing", function() move(at(X)) click(at(X)) vi:SendTextInput("de") task.wait(0.05) table.insert(rows, "|") key(K.Backspace, true) key(K.Backspace, false) key(K.Left, true) key(K.Left, false) key(K.Q, true) key(K.Q, false) click(OFF) end)
case("enter", function() click(at(X)) key(K.Return, true) key(K.Return, false) move(OFF) end)
case("focus by script", function() X:CaptureFocus() task.wait(0.05) table.insert(rows, "|") vi:SendTextInput("z") task.wait(0.05) table.insert(rows, "|") X:ReleaseFocus(true) task.wait(0.05) table.insert(rows, "|") X:CaptureFocus() task.wait(0.05) X.Visible = false task.wait(0.05) table.insert(rows, "|") X.Visible = true X:ReleaseFocus() end)
X.ClearTextOnFocus = true
case("cleared on focus", function() click(at(X)) click(at(A)) move(OFF) end)
X.TextEditable = false
case("not editable", function() click(at(X)) vi:SendTextInput("k") task.wait(0.05) click(OFF) end)
case("keys with nothing focused", function() key(K.Q, true) key(K.Q, false) key(K.F1, true) key(K.F1, false) key(K.Return, true) key(K.Return, false) vi:SendTextInput("k") task.wait(0.05) end)

local F = make("ScrollingFrame", "F", 420, 100, 100, 100, nil, { CanvasSize = UDim2.fromOffset(100, 500) })
local G = make("TextButton", "G", 5, 20, 60, 30, F)
F:GetPropertyChangedSignal("CanvasPosition"):Connect(function() if #rows > 0 and not string.find(rows[#rows], "^F:canvas") then table.insert(rows, "F:canvas") end end)
case("wheel on a scrolling frame", function() move(at(F, 0, 30)) vi:SendPointerAction(at(F, 0, 30), { Wheel = -1 }) task.wait(0.3) table.insert(rows, "at " .. n(F.CanvasPosition.Y)) move(OFF) F.CanvasPosition = Vector2.zero end)
case("click in a scrolling frame", function() move(at(F, 0, 30)) click(at(F, 0, 30)) move(OFF) end)
case("wheel moves a button away", function() move(at(G)) vi:SendPointerAction(at(G), { Wheel = -1 }) task.wait(0.4) move(OFF) F.CanvasPosition = Vector2.zero end)

-- Fingers
case("touch a button", function() local p = at(A) touch(1, T.Begin, p) touch(1, T.End, p) task.wait(0.4) end)
case("touch a button twice", function() local p = at(A) touch(1, T.Begin, p) touch(1, T.End, p) touch(1, T.Begin, p) touch(1, T.End, p) task.wait(0.4) end)
case("touch a button and slide off", function() local p = at(A) touch(1, T.Begin, p) touch(1, T.Change, p + Vector2.new(4, 0)) touch(1, T.Change, OFF) touch(1, T.End, OFF) task.wait(0.4) end)
case("slide onto a button", function() local p = at(A) touch(1, T.Begin, OFF) touch(1, T.Change, p) touch(1, T.End, p) task.wait(0.4) end)
case("touch nothing", function() touch(1, T.Begin, OFF) touch(1, T.End, OFF) task.wait(0.4) end)
case("hold a button", function() local p = at(A) touch(1, T.Begin, p) task.wait(1) touch(1, T.End, p) task.wait(0.3) end)
case("hold nothing", function() touch(1, T.Begin, OFF) task.wait(1) touch(1, T.End, OFF) task.wait(0.3) end)
local function slide(from, by, steps, i) for k = 1, steps do vi:SendTouch(i or 1, T.Change, from + by * k / steps) task.wait() end end
case("slow pan", function() touch(1, T.Begin, OFF) slide(OFF, Vector2.new(40, 10), 12) task.wait(0.3) touch(1, T.End, OFF + Vector2.new(40, 10)) task.wait(0.3) end)
case("quick swipe", function() touch(1, T.Begin, OFF) slide(OFF, Vector2.new(-150, 10), 4) vi:SendTouch(1, T.End, OFF + Vector2.new(-150, 10)) task.wait(0.5) end)
case("two fingers", function() touch(1, T.Begin, OFF) touch(2, T.Begin, OFF + Vector2.new(60, 0)) for k = 1, 6 do vi:SendTouch(1, T.Change, OFF - Vector2.new(5 * k, 0)) vi:SendTouch(2, T.Change, OFF + Vector2.new(60 + 5 * k, 0)) task.wait() end touch(1, T.End, OFF - Vector2.new(30, 0)) touch(2, T.End, OFF + Vector2.new(90, 0)) task.wait(0.4) end)
case("touch a button in a scrolling frame", function() local p = at(G) touch(1, T.Begin, p) touch(1, T.End, p) task.wait(0.4) end)
case("drag a button in a scrolling frame", function() local p = at(G) touch(1, T.Begin, p) slide(p, Vector2.new(3, -40), 10) touch(1, T.End, p + Vector2.new(3, -40)) task.wait(0.5) end)
