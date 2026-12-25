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
local OBJ = { "InputBegan", "InputEnded", "MouseEnter", "MouseLeave", "MouseWheelForward", "MouseWheelBackward", "TouchTap", "TouchPan", "TouchSwipe", "TouchLongPress" }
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
for _, e in { "TouchTap", "TouchTapInWorld", "TouchPan", "TouchSwipe", "TouchLongPress", "PointerAction" } do hear(UIS, e, "UIS") end
game:GetService("Players").LocalPlayer.CameraMinZoomDistance = 12
local vi = UIS:CreateVirtualInput()
local function case(name, fn)
	task.wait(0.1) table.clear(rows)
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
for _, e in { "TouchPinch", "TouchRotate" } do hear(UIS, e, "UIS") end
-- Gestures, without the speeds they report, which follow each frame's length
local function steps(name, fn)
	task.wait(0.35) table.clear(rows)
	fn()
	task.wait(0.25)
	table.insert(out, name .. " = " .. table.concat(rows, " "))
end
local function V(x, y) return Vector2.new(x, y) end
local function path(points, hold) touch(1, T.Begin, OFF) for _, p in points do vi:SendTouch(1, T.Change, OFF + p) task.wait() end task.wait(hold or 0) vi:SendTouch(1, T.End, OFF + (points[#points] or Vector2.zero)) end
local function pair(fn, n, start)
	local a, b = fn(0)
	touch(1, T.Begin, OFF + a) touch(2, T.Begin, OFF + b)
	for k = 1, n do a, b = fn(k / n) vi:SendTouch(1, T.Change, OFF + a) vi:SendTouch(2, T.Change, OFF + b) task.wait() end
	touch(1, T.End, OFF + a) touch(2, T.End, OFF + b)
end

for d = 4, 9, 0.5 do steps(`tap moved {d}`, function() path({ V(d, 0) }) end) end
for _, v in { V(3, 3), V(4, 4), V(5, 5), V(7, 7), V(9, 9), V(10, 3), V(10.4, 0), V(10, 0) } do steps(`tap moved {v}`, function() path({ v }) end) end
for _, h in { 0.05, 0.1, 0.3 } do steps(`tap held {h}`, function() path({}, h) end) end
steps("long press then a move", function() touch(1, T.Begin, OFF) task.wait(0.8) for k = 1, 8 do vi:SendTouch(1, T.Change, OFF + V(4 * k, 0)) task.wait() end task.wait(0.3) touch(1, T.End, OFF + V(32, 0)) end)
for _, v in { 1, 2, 8, 12 } do steps(`pan at {v} a frame`, function() local p = {} for k = 1, 16 do p[k] = V(v * k, 0) end path(p) end) end
steps("pan down and left", function() local p = {} for k = 1, 8 do p[k] = V(-9 * k, 10 * k) end path(p) end)
steps("pan left and down", function() local p = {} for k = 1, 8 do p[k] = V(-10 * k, 9 * k) end path(p) end)
steps("small pinch out", function() pair(function(t) return V(-50 - 10 * t, 0), V(50 + 10 * t, 0) end, 20) end)
steps("small pinch of far fingers", function() pair(function(t) return V(-201 - 10 * t, 0), V(201 + 10 * t, 0) end, 20) end)
steps("small rotation", function() pair(function(t) t = t / 5 local v = V(60 * math.cos(t), 60 * math.sin(t)) return v, -v end, 20) end)
steps("small rotation of far fingers", function() pair(function(t) t = t / 5 local v = V(150 * math.cos(t), 150 * math.sin(t)) return v, -v end, 20) end)
steps("pinch and rotate", function() pair(function(t) local v = V((60 + 40 * t) * math.cos(t), (60 + 40 * t) * math.sin(t)) return v, -v end, 10) end)
steps("pan and pinch", function() pair(function(t) return V(-30 - 30 * t, 0), V(30 + 60 * t, 0) end, 10) end)
steps("one finger still", function() touch(1, T.Begin, OFF) touch(2, T.Begin, OFF + V(60, 0)) for k = 1, 8 do vi:SendTouch(2, T.Change, OFF + V(60 + 8 * k, 0)) task.wait() end touch(2, T.End, OFF + V(124, 0)) touch(1, T.End, OFF) end)
steps("second finger during a pan", function() touch(1, T.Begin, OFF) for k = 1, 5 do vi:SendTouch(1, T.Change, OFF + V(8 * k, 0)) task.wait() end touch(2, T.Begin, OFF + V(0, 60)) for k = 6, 10 do vi:SendTouch(1, T.Change, OFF + V(8 * k, 0)) task.wait() end touch(1, T.End, OFF + V(80, 0)) touch(2, T.End, OFF + V(0, 60)) end)
steps("three fingers", function() for i = 1, 3 do touch(i, T.Begin, OFF + V(50 * i, 0)) end for k = 1, 6 do for i = 1, 3 do vi:SendTouch(i, T.Change, OFF + V(50 * i, 8 * k)) end task.wait() end for i = 1, 3 do touch(i, T.End, OFF + V(50 * i, 48)) end end)
steps("two-finger long press", function() touch(1, T.Begin, OFF) touch(2, T.Begin, OFF + V(60, 0)) task.wait(0.8) touch(1, T.End, OFF) touch(2, T.End, OFF + V(60, 0)) end)
for _, d in { 4, 8, 12, 13, 15, 20 } do steps(`moved {d} once`, function() path({ V(d, 0) }) end) end
for _, d in { 4, 13 } do steps(`moved {d} and held`, function() path({ V(d, 0) }, 0.8) end) end
for _, h in { 0.3, 0.6 } do steps(`held {h} s`, function() path({}, h) end) end
for _, d in { 40, 60, 100 } do steps(`swiped {d}`, function() path({ V(d / 3, 0), V(d / 3 * 2, 0), V(d, 0) }) end) end
steps("moved up slowly", function() local p = {} for k = 1, 24 do p[k] = V(0, -40 * k / 24) end path(p) end)
steps("two waits a move", function() touch(1, T.Begin, OFF) for k = 1, 10 do vi:SendTouch(1, T.Change, OFF + V(0, 9 * k)) task.wait() task.wait() end vi:SendTouch(1, T.End, OFF + V(0, 90)) end)
steps("a pan held at its end", function() local p = {} for k = 1, 10 do p[k] = V(8 * k, 0) end path(p, 0.5) end)
steps("pinch in", function() pair(function(t) return V(-90 + 40 * t, 0), V(90 - 40 * t, 0) end, 12) end)
steps("two-finger tap", function() touch(1, T.Begin, OFF) touch(2, T.Begin, OFF + V(60, 0)) touch(1, T.End, OFF) touch(2, T.End, OFF + V(60, 0)) end)
steps("two-finger swipe", function() pair(function(t) return V(-30 + 90 * t, 0), V(30 + 90 * t, 0) end, 4) end)
-- On a label, an active label and a button
local s2 = s
for _, class in { "TextLabel", "TextButton" } do
	for _, active in { false, true } do
		local o = make(class, "W", 600, 300, 300, 200, s2, { Active = active })
		task.wait(0.1)
		for _, e in { "TouchPinch", "TouchRotate" } do hear(o, e, "W") end
		local name = (active and "active " or "inactive ") .. class
		steps("tap on an " .. name, function() path({}) end)
		steps("tap far on an " .. name, function() path({ V(7, 0) }) end)
		steps("long press on an " .. name, function() path({}, 0.6) end)
		steps("swipe on an " .. name, function() path({ V(20, 0), V(40, 0), V(60, 0) }) end)
		steps("swipe off an " .. name, function() path({ V(100, 0), V(300, 0) }) end)
		steps("swipe onto an " .. name, function() local a = OFF - V(200, 0) touch(1, T.Begin, a) for k = 1, 4 do vi:SendTouch(1, T.Change, a + V(50 * k, 0)) task.wait() end vi:SendTouch(1, T.End, OFF) end)
		steps("pinch on an " .. name, function() pair(function(t) return V(-30 - 40 * t, 0), V(30 + 40 * t, 0) end, 4) end)
		steps("rotate on an " .. name, function() pair(function(t) local v = V(60 * math.cos(t), 60 * math.sin(t)) return v, -v end, 4) end)
		o:Destroy()
	end
end
