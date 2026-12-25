-- InputActions against bound actions and interfaces, and changes while a key is held.
local PG = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.All, false)
local GS = game:GetService("GuiService")
local UIS = game:GetService("UserInputService")
local vi = UIS:CreateVirtualInput()
-- The keys would walk the character off its floor.
local me = game:GetService("Players").LocalPlayer
;((me.Character or me.CharacterAdded:Wait()):WaitForChild("HumanoidRootPart") :: BasePart).Anchored = true
task.wait(3)
local K = Enum.KeyCode
local AT = Enum.InputActionType
local function key(code, down)
	vi:SendKey(down, code, false)
end
local function v(x)
	if typeof(x) == "Vector2" then return string.format("%.3g,%.3g", x.X, x.Y) end
	if typeof(x) == "Vector3" then return string.format("%.3g,%.3g,%.3g", x.X, x.Y, x.Z) end
	if type(x) == "number" then return string.format("%.3g", x) end
	return tostring(x)
end
local contexts = {}
local function context(props)
	local c = Instance.new("InputContext")
	for k, x in props or {} do (c :: any)[k] = x end
	c.Parent = PG
	table.insert(contexts, c)
	return c
end
local function action(ctx, kind, name)
	local a = Instance.new("InputAction")
	a.Name = name or "A"
	a.Type = kind
	a.Parent = ctx
	return a
end
local function binding(a, props)
	local b = Instance.new("InputBinding")
	for k, x in props do (b :: any)[k] = x end
	b.Parent = a
	return b
end
local log = {}
-- What moves gives its speed, which the frame's length turns back into how far it went.
local RATES = { MouseWheel = true, MouseDelta = true, TouchDelta = true, TouchPinch = true, TrackpadPan = true, TrackpadPinch = true }
local rates = {}
game:GetService("RunService").RenderStepped:Connect(function(dt)
	for i, r in rates do
		if log[i] then log[i] = r[1] .. " " .. v(r[2] * dt) end
	end
	table.clear(rates)
end)
local function hear(a)
	a.Pressed:Connect(function(...) table.insert(log, a.Name .. " pressed" .. (if select("#", ...) > 0 then " " .. select("#", ...) else "")) end)
	a.Released:Connect(function(...) table.insert(log, a.Name .. " released" .. (if select("#", ...) > 0 then " " .. select("#", ...) else "")) end)
	a.StateChanged:Connect(function(s)
		table.insert(log, a.Name .. " " .. v(s))
		for _, b in a:GetChildren() do if RATES[b.KeyCode.Name] and a.Type ~= AT.ViewportPosition then rates[#log] = { a.Name, s } end end
	end)
	return a
end
local function said()
	task.wait(0.1)
	local s = table.concat(log, ", ")
	table.clear(log)
	return "[" .. s .. "]"
end
local function case(name, fn)
	T(name, fn)
	for _, k in { "W", "A", "S", "D", "Q", "E", "R", "LeftShift", "LeftControl", "Space" } do pcall(key, K[k], false) end
	task.wait(0.1)
	for _, c in contexts do c:Destroy() end
	table.clear(contexts)
	table.clear(log)
end
for _, n in { "InputBegan", "InputEnded" } do
	(UIS :: any)[n]:Connect(function(io, done) table.insert(log, n .. " " .. io.UserInputType.Name .. " " .. io.KeyCode.Name .. " " .. tostring(done)) end)
end
UIS.PointerAction:Connect(function(w, pan, pinch, done) table.insert(log, "Pointer " .. v(w) .. " " .. v(pan) .. " " .. v(pinch) .. " " .. tostring(done)) end)
UIS.InputChanged:Connect(function(io, done) table.insert(log, "Changed " .. io.UserInputType.Name .. " " .. v(io.Position) .. " " .. v(io.Delta) .. " " .. tostring(done)) end)
P("gamepads", #UIS:GetConnectedGamepads(), UIS.GamepadEnabled)
for _, k in K:GetEnumItems() do if k.Value < 1000 or k.Name == "ButtonR3" then continue end
	local ok, err = pcall(key, k, true)
	if ok then task.wait(0.03) pcall(key, k, false) task.wait(0.03) end
	local list = table.concat(log, ", ") table.clear(log)
	if not ok or k.Value >= 1000 or list ~= `InputBegan Keyboard {k.Name} false, InputEnded Keyboard {k.Name} false` then
		P("key " .. k.Name, ok, if ok then list else (tostring(err):gsub("^[%w%.]*:%d+: ", "")))
	end
	pcall(function() local b = UIS:GetFocusedTextBox() if b then b:ReleaseFocus() end end)
end
for i, p in { { Pan = Vector2.new(3, 2) }, { Pan = Vector2.new(1, 0) }, { Pan = Vector2.new(0, -1) }, { Pinch = 2 }, { Pinch = -1 }, { Wheel = 1, Pan = Vector2.new(1, 1), Pinch = 1 } } do
	case("pointer " .. i, function()
		local c = context()
		for _, code in { "TrackpadPan", "TrackpadPinch", "MouseWheel" } do
			for _, t in { "Direction1D", "Direction2D" } do binding(hear(action(c, AT[t], code .. t)), { KeyCode = (K :: any)[code] }) end
		end
		task.wait(0.1)
		vi:SendPointerAction(Vector2.new(700, 400), p)
				return said()
	end)
end
-- Every key a virtual input can press, on a Bool and on a number.
local pads = {}
for _, k in K:GetEnumItems() do
	if k.Value >= 1000 then table.insert(pads, k) end
end
for _, k in pads do
	-- This one turns on the virtual cursor.
	if k.Name == "ButtonR3" then continue end
	case("a press of " .. k.Name, function()
		local c = context()
		local a, b, d = hear(action(c, AT.Bool, "B")), hear(action(c, AT.Direction1D, "1")), hear(action(c, AT.Direction2D, "2"))
		binding(a, { KeyCode = k }) binding(b, { KeyCode = k }) binding(d, { KeyCode = k }) task.wait(0.05)
		local ok, err = pcall(key, k, true) local x = said() pcall(key, k, false)
		return ok, if ok then nil else (tostring(err):gsub("^[%w%.]*:%d+: ", "")), x, said()
	end)
end
for _, two in { { { Wheel = 1 }, { Wheel = 2 } }, { { Wheel = 1 }, { Pan = Vector2.new(1, 2) } }, { { Pan = Vector2.new(1, 0) }, { Pan = Vector2.new(0, 1) } }, { { Pinch = 1 }, { Pinch = -1 } } } do
	case("two pointer actions, " .. (next(two[1])) .. " " .. (next(two[2])), function()
		vi:SendPointerAction(Vector2.new(700, 400), two[1]) vi:SendPointerAction(Vector2.new(710, 410), two[2])
		return said()
	end)
end
