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
-- Which InputObjects are the same one
local ids, count = {}, 0
local function id(o) if not ids[o] then count += 1 ids[o] = count end return "#" .. ids[o] end
local watched, watching = {}, true
local function watch(o)
	if watched[o] then return end
	watched[o] = true
	pcall(function()
		o.Changed:Connect(function(k) if watching then table.insert(rows, id(o) .. "." .. tostring(k) .. "=" .. text((o :: any)[k])) end end)
		o:GetPropertyChangedSignal("UserInputState"):Connect(function() if watching then table.insert(rows, id(o) .. " state") end end)
	end)
end
local A = make("TextButton", "A", 200, 100, 80, 40)
local B = make("TextButton", "B", 300, 100, 80, 40)
local conns = {}
local quiet = rows
for _, e in { "InputBegan", "InputChanged", "InputEnded" } do
	table.insert(conns, UIS[e]:Connect(function(o) table.insert(rows, id(o)) watch(o) end))
	table.insert(conns, A[e]:Connect(function(o) table.insert(rows, "A" .. id(o)) watch(o) end))
end
case("same movement", function() move(at(A)) move(at(A, 3, 0)) move(OFF) end)
case("same button", function() move(at(A)) click(at(A)) click(at(A)) move(OFF) end)
case("same right button", function() move(at(A)) click(at(A), B2) click(at(A), B2) click(at(A), B3) click(at(A)) move(OFF) end)
case("a press dragged off", function() move(at(A)) press(at(A), B1, true) move(at(A, 100, 50)) press(at(A, 100, 50), B1, false) move(OFF) end)
case("same key", function() key(K.Q, true) key(K.Q, false) key(K.Q, true) key(K.Q, false) end)
case("same other key", function() key(K.E, true) key(K.Q, true) key(K.E, false) key(K.Q, false) end)
case("same wheel", function() vi:SendPointerAction(OFF, { Wheel = 1 }) task.wait(0.05) vi:SendPointerAction(OFF, { Wheel = 1 }) task.wait(0.05) vi:SendPointerAction(OFF, { Wheel = -2 }) task.wait(0.05) end)
case("same finger", function() touch(1, T.Begin, OFF) touch(1, T.Change, OFF + Vector2.new(5, 0)) touch(1, T.Change, OFF + Vector2.new(5, 0)) touch(1, T.End, OFF + Vector2.new(5, 0)) touch(1, T.Begin, OFF) touch(1, T.End, OFF) task.wait(0.4) end)
case("same two fingers", function() touch(1, T.Begin, OFF) touch(2, T.Begin, OFF + Vector2.new(9, 0)) touch(1, T.End, OFF) touch(2, T.End, OFF + Vector2.new(9, 0)) touch(7, T.Begin, OFF) touch(7, T.End, OFF) task.wait(0.4) end)
do
	local o = nil
	for k in watched do if (k :: any).UserInputType == B1 then o = k end end
	local got = {}
	for _, f in {
		function() return tostring((o :: any):IsModifierKeyDown(Enum.ModifierKey.Shift)) end,
		function() return tostring((o :: any).Parent) end,
		function() return typeof((o :: any):Clone()) end,
		function() return typeof(Instance.new("InputObject")) end,
		function() local n = Instance.new("InputObject") return text(n) .. " " .. n.Name .. " " .. tostring(n.Archivable) end,
		function() (o :: any).Position = Vector3.new(1, 2, 3) return text(o) end,
		function() (o :: any).UserInputState = Enum.UserInputState.Cancel return text(o) end,
		function() (o :: any).UserInputType = Enum.UserInputType.Touch return text(o) end,
		function() (o :: any).KeyCode = Enum.KeyCode.A return text(o) end,
		function() (o :: any).Delta = Vector3.one return text(o) end,
		function() (o :: any).Name = "mine" return (o :: any).Name end,
		function() (o :: any):SetAttribute("a", 1) return tostring((o :: any):GetAttribute("a")) end,
		function() return (o :: any):GetFullName() end,
		function() (o :: any).Parent = workspace return tostring((o :: any).Parent) end,
	} do
		local ok, v = pcall(f)
		table.insert(got, (ok and "" or "error ") .. tostring(v))
	end
	table.insert(out, "an InputObject's members = " .. table.concat(got, " | "))
end
for _, c in conns do c:Disconnect() end
watching = false
local real = rows

-- Sinking without a button below
local O = make("Frame", "O", 200, 90, 100, 100, nil, { ZIndex = 5 })
A.Visible, B.Visible = false, false
local U = make("TextLabel", "U", 200, 90, 90, 90)
local function around() move(at(U)) click(at(U)) vi:SendPointerAction(at(U), { Wheel = 1 }) task.wait(0.05) touch(1, T.Begin, at(U)) touch(1, T.End, at(U)) task.wait(0.4) move(OFF) vi:SendPointerAction(OFF, { Wheel = 1 }) task.wait(0.05) end
case("a frame over a label", around)
O.Active = true
case("an active frame over a label", around)
O.Active = false
for _, sink in Enum.InputSink:GetEnumItems() do
	O.InputSink = sink
	case("a frame sinking " .. sink.Name .. " over a label", around)
end
O.InputSink = Enum.InputSink.None
U.Active = true
case("a frame over an active label", around)
U.Active = false
O:Destroy() U:Destroy()
A.Visible, B.Visible = true, true
local I = make("ImageButton", "I", 200, 100, 80, 40, nil, { ZIndex = 4, Active = false })
case("an inactive button over a button", function() move(at(I)) click(at(I)) click(at(I), B2) move(OFF) end)
I.Interactable = false
case("a button not interactable over a button", function() move(at(I)) click(at(I)) touch(1, T.Begin, at(I)) touch(1, T.End, at(I)) task.wait(0.4) move(OFF) end)
I.Active = true
case("an active button not interactable over a button", function() move(at(I)) click(at(I)) move(OFF) end)
I:Destroy()
local P = make("Frame", "P", 200, 200, 200, 100)
local C = make("TextButton", "C", 20, 20, 80, 40, P)
P.Interactable = false
case("a button in a frame not interactable", function() move(at(C)) click(at(C)) move(OFF) table.insert(rows, C.GuiState.Name) end)
P.Interactable = true
case("a parent hidden while hovered", function() move(at(C)) P.Visible = false task.wait(0.1) table.insert(rows, "|") P.Visible = true task.wait(0.1) table.insert(rows, "|") move(OFF) end)
case("destroyed while hovered", function() local D = make("TextButton", "D", 200, 350, 80, 40) task.wait(0.1) move(at(D)) D:Destroy() task.wait(0.1) table.insert(rows, "|") move(OFF) end)
case("unparented while pressed", function() local D = make("TextButton", "D", 200, 350, 80, 40) task.wait(0.1) local p = at(D) move(p) press(p, B1, true) D.Parent = nil task.wait(0.1) table.insert(rows, "|") press(p, B1, false) move(OFF) table.insert(rows, D.GuiState.Name) end)
for i = 1, 2 do
	case("gui disabled while hovered " .. i, function() move(at(A)) s.Enabled = false task.wait(0.3) table.insert(rows, "|") s.Enabled = true task.wait(0.1) table.insert(rows, "|") move(OFF) move(at(A)) move(OFF) end)
end
case("shown under the mouse", function() A.Visible = false move(at(A)) A.Visible = true task.wait(0.1) table.insert(rows, "|") move(at(A, 1, 0)) move(OFF) end)
P:Destroy()

-- When clicks count together
local function counts(name, fn)
	task.wait(1.2)
	local got, cs = {}, {}
	for _, o in { A, B } do table.insert(cs, o.Activated:Connect(function(_, n) table.insert(got, o.Name .. n) end)) end
	fn()
	task.wait(0.1)
	for _, c in cs do c:Disconnect() end
	table.insert(out, "clicks: " .. name .. " = " .. table.concat(got, " "))
end
local function quick(p, hold) vi:SendMouseButton(p, B1, true) task.wait(hold or 0.05) vi:SendMouseButton(p, B1, false) end
for _, gap in { 0.2, 0.3, 0.35, 0.4, 0.45, 0.5, 0.55, 0.6 } do
	counts(`{gap} s apart`, function() for _ = 1, 3 do local t = os.clock() quick(at(A)) while os.clock() - t < gap do task.wait() end end end)
end
counts("held 0.4 s each", function() for _ = 1, 3 do quick(at(A), 0.4) task.wait(0.05) end end)
counts("held 0.7 s each", function() for _ = 1, 3 do quick(at(A), 0.7) task.wait(0.05) end end)
for _, d in { 2, 5, 10, 20, 35 } do
	counts(`{d} pixels apart`, function() for k = 0, 3 do quick(at(A, -39 + k * d % 78, 0)) task.wait(0.1) end end)
end
counts("one button then the other", function() quick(at(A)) task.wait(0.1) quick(at(B)) task.wait(0.1) quick(at(A)) task.wait(0.1) quick(at(A)) end)
counts("nothing then a button", function() quick(OFF) task.wait(0.1) quick(at(A)) end)
counts("a right click between", function() quick(at(A)) task.wait(0.1) vi:SendMouseButton(at(A), B2, true) task.wait(0.05) vi:SendMouseButton(at(A), B2, false) task.wait(0.1) quick(at(A)) end)
counts("a movement between", function() quick(at(A)) task.wait(0.05) vi:SendMousePosition(OFF) task.wait(0.05) quick(at(A)) end)
