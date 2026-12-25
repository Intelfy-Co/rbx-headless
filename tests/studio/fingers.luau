-- InputActions of fingers and gamepads.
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
local input = UIS
local function touch(id, state, at)
	vi:SendTouch(id, state, at)
end
local B, C, E = Enum.UserInputState.Begin, Enum.UserInputState.Change, Enum.UserInputState.End
local X = Vector2.new(700, 300)
for _, t in { "Bool", "Direction1D", "Direction2D", "Direction3D", "ViewportPosition" } do
	for _, code in { "TouchDelta", "TouchPosition", "TouchPinch", "TouchTap" } do
		local ok, k = pcall(function() return (K :: any)[code] end)
		if ok and k then
			case(code .. ", " .. t, function()
				local a = hear(action(context(), AT[t])) binding(a, { KeyCode = k }) task.wait(0.1)
				touch(1, B, X) local x = said()
				touch(1, C, X + Vector2.new(6, 3)) local y = said()
				touch(1, C, X + Vector2.new(36, 18)) local z = said()
				touch(1, E, X + Vector2.new(36, 18))
				return x, y, z, said(), v(a:GetState())
			end)
		end
	end
end
case("two moves in a frame", function()
	local a = hear(action(context(), AT.Direction2D)) binding(a, { KeyCode = K.TouchDelta }) task.wait(0.1)
	touch(1, B, X) said()
	touch(1, C, X + Vector2.new(6, 3)) touch(1, C, X + Vector2.new(16, 13)) local y = said()
	touch(1, E, X + Vector2.new(16, 13))
	return y, said()
end)
case("two fingers", function()
	local a = hear(action(context(), AT.Direction2D)) binding(a, { KeyCode = K.TouchDelta }) task.wait(0.1)
	touch(1, B, X) touch(2, B, X + Vector2.new(100, 0)) said()
	touch(1, C, X + Vector2.new(6, 3)) local y = said() touch(2, C, X + Vector2.new(110, 0)) local z = said()
	touch(1, E, X + Vector2.new(6, 3)) touch(2, E, X + Vector2.new(110, 0))
	return y, z, said()
end)
case("a clamped scale", function()
	local a = hear(action(context(), AT.Direction2D)) binding(a, { KeyCode = K.TouchDelta, Scale = 0.01 }) task.wait(0.1)
	touch(1, B, X) said() touch(1, C, X + Vector2.new(6, 3)) local y = said() touch(1, E, X + Vector2.new(6, 3))
	return y, said()
end)
local sg = Instance.new("ScreenGui") sg.ResetOnSpawn = false sg.Parent = PG
case("over a button", function()
	local o = Instance.new("TextButton") o.Size = UDim2.fromOffset(100, 50) o.Position = UDim2.fromOffset(300, 200) o.Parent = sg
	local a = hear(action(context(), AT.Direction2D)) binding(a, { KeyCode = K.TouchDelta })
	local b = hear(action(context(), AT.Bool, "U")) binding(b, { UIButton = o })
	local m = hear(action(context(), AT.Bool, "M")) binding(m, { KeyCode = K.MouseLeftButton }) task.wait(0.2)
	local at = Vector2.new(350, 225) - GS:GetInsetArea(Enum.ScreenInsets.None).Min
	touch(1, B, at) local x = said() touch(1, C, at + Vector2.new(6, 3)) local y = said() touch(1, E, at + Vector2.new(6, 3)) local z = said()
	o:Destroy()
	return x, y, z
end)
local INSET = GS:GetInsetArea(Enum.ScreenInsets.None).Min
local Y = Vector2.new(800, 300)
local where = {}
local send = touch
local function touch(id, state, at)
	where[id] = if state == E then nil else at
	send(id, state, at)
end
local function lift()
	for id, at in table.clone(where) do touch(id, E, at) end
end
local function fingers(name, props, fn)
	case(name, function()
		local a = hear(action(context(), props[1])) binding(a, props[2]) task.wait(0.1)
		local r = {}
		fn(function(...) touch(...) table.insert(r, said()) end)
		lift() table.insert(r, said())
		return table.concat(r, " | ")
	end)
end
for _, n in { 0, 1, 2 } do
	for _, t in { { "TouchDelta", "Direction2D" }, { "TouchPosition", "ViewportPosition" }, { "TouchPosition", "Bool" }, { "TouchPinch", "Direction1D" }, { "TouchPinch", "ViewportPosition" } } do
		fingers(`{t[1]} {t[2]}, index {n}`, { AT[t[2]], { KeyCode = (K :: any)[t[1]], PointerIndex = n } }, function(send)
			send(1, B, X) send(2, B, Y) send(1, C, X + Vector2.new(10, 0)) send(2, C, Y + Vector2.new(0, 20)) send(1, E, X + Vector2.new(10, 0)) send(2, C, Y + Vector2.new(0, 40)) send(1, B, X) send(1, C, X + Vector2.new(0, 10))
		end)
	end
end
fingers("pinches in both", { AT.Direction1D, { KeyCode = K.TouchPinch, Scale = 2 } }, function(send)
	send(1, B, X) send(2, B, Y) send(1, C, X - Vector2.new(20, 0)) send(2, C, Y + Vector2.new(20, 0)) send(1, C, X + Vector2.new(20, 0)) send(3, B, X + Vector2.new(0, 200)) send(1, C, X)
end)
local function put(class, active)
	local o = Instance.new(class) o.Active = active o.Size = UDim2.fromOffset(100, 50) o.Position = UDim2.fromOffset(300, 200) o.Parent = sg
	return o
end
local at = Vector2.new(350, 225) - INSET
for _, over in { { "TextButton", true }, { "Frame", true }, { "Frame", false } } do
	case(`a finger over a {over[1]}, Active {over[2]}`, function()
		local o = put(over[1], over[2])
		local c = context()
		for _, x in { { "Bool", "TouchPosition" }, { "ViewportPosition", "TouchPosition" }, { "Direction2D", "TouchDelta" }, { "Direction1D", "TouchPinch" } } do binding(hear(action(c, AT[x[1]], x[1])), { KeyCode = (K :: any)[x[2]] }) end
		task.wait(0.2)
		touch(1, B, at) local x = said() touch(1, C, at + Vector2.new(6, 0)) local y = said() touch(2, B, X) local z = said() touch(2, C, X + Vector2.new(6, 0)) local w = said() lift() local e = said()
		o:Destroy() task.wait(0.1)
		return x, y, z, w, e
	end)
end
case("a finger from the world onto a button", function()
	local o = put("TextButton", true)
	local a = hear(action(context(), AT.Direction2D)) binding(a, { KeyCode = K.TouchDelta }) task.wait(0.2)
	touch(1, B, X) touch(1, C, at) local x = said() touch(1, C, at + Vector2.new(6, 0)) local y = said() lift() local z = said() o:Destroy()
	return x, y, z
end)
-- Bindings that a script fires, among others.
local S = Enum.InputBindingType.Scriptable
case("a fired binding and a key", function()
	local a = hear(action(context(), AT.Bool)) local b = binding(a, { Type = S }) binding(a, { KeyCode = K.E }) task.wait(0.1)
	b:Fire(true) local x = said() key(K.E, true) local y = said() key(K.E, false) local z = said() b:Fire(true) local w = said() b:Fire(false) local u = said() b:Fire(true)
	return x, y, z, w, u, said()
end)
case("two fired bindings", function()
	local a = hear(action(context(), AT.Direction1D)) local b, c = binding(a, { Type = S }), binding(a, { Type = S }) task.wait(0.1)
	b:Fire(1) local x = said() c:Fire(2) local y = said() c:Fire(0) local z = said() b:Fire(1) local w = said() b:Fire(0)
	return x, y, z, w, said()
end)
case("a fired binding, then the action", function()
	local a = hear(action(context(), AT.Direction1D)) local b = binding(a, { Type = S }) task.wait(0.1)
	b:Fire(1) local x = said() a:Fire(3) local y = said() b:Fire(1) local z = said()
	return x, y, z
end)
case("a fired binding, scaled", function()
	local a = hear(action(context(), AT.Direction2D)) local b = binding(a, { Type = S, Scale = 3 }) task.wait(0.1)
	b:Fire(Vector2.new(3, 4)) return said()
end)
case("a fired binding in a sinking context", function()
	local a = hear(action(context(), AT.Bool)) local b = binding(a, { Type = S }) local c = hear(action(context({ Priority = 5000, Sink = true }), AT.Bool, "C")) binding(c, { Type = S }) task.wait(0.1)
	b:Fire(true) return said()
end)
case("a scriptable binding's key", function()
	local a = hear(action(context(), AT.Bool)) binding(a, { Type = S, KeyCode = K.E }) task.wait(0.1)
	key(K.E, true) return said()
end)
-- One binding with a key and a composite.
for _, t in { "Direction2D", "Direction3D" } do
	case("a key and a composite in one binding, " .. t, function()
		local a = hear(action(context(), AT[t])) binding(a, { KeyCode = K.E, Up = K.W, Left = K.A, Forward = K.Q }) task.wait(0.1)
		local r = {} for _, k in { "E", "W", "A", "Q" } do key(K[k], true) table.insert(r, k .. said()) end
		return table.concat(r, " ")
	end)
end
case("a composite with a key held before it", function()
	key(K.W, true) task.wait(0.1)
	local a = hear(action(context(), AT.Direction2D)) binding(a, { Up = K.W, Right = K.D }) task.wait(0.1)
	key(K.D, true) local x = said() key(K.W, false) return x, said()
end)
case("a composite changed while held", function()
	local a = hear(action(context(), AT.Direction2D)) local b = binding(a, { Up = K.W, Right = K.D }) task.wait(0.1)
	key(K.W, true) local x = said() b.Left = K.A local y = said() key(K.D, true) local z = said() key(K.W, false) return x, y, z, said()
end)
case("two bindings, the released one changed", function()
	local a = hear(action(context(), AT.Bool)) binding(a, { KeyCode = K.E }) local b = binding(a, { KeyCode = K.Q }) task.wait(0.1)
	key(K.E, true) local x = said() b.KeyCode = K.R local y = said() key(K.Q, true) local z = said() key(K.R, true) local w = said() key(K.E, false) return x, y, z, w, said()
end)
case("a sinking composite", function()
	local a = hear(action(context({ Priority = 5000, Sink = true }), AT.Direction2D, "Hi")) binding(a, { Up = K.W, Right = K.D, PrimaryModifier = K.LeftShift })
	local c = context() for _, k in { "W", "LeftShift" } do binding(hear(action(c, AT.Bool, k)), { KeyCode = K[k] }) end task.wait(0.1)
	key(K.W, true) local x = said() key(K.W, false) local y = said() key(K.LeftShift, true) local z = said() key(K.W, true) return x, y, z, said()
end)
-- Modifiers of other kinds.
case("a mouse button as the modifier", function()
	local a = hear(action(context(), AT.Bool)) binding(a, { KeyCode = K.E, PrimaryModifier = K.MouseRightButton }) task.wait(0.1)
	key(K.E, true) key(K.E, false) local x = said() vi:SendMouseButton(X, Enum.UserInputType.MouseButton2, true) key(K.E, true) local y = said() vi:SendMouseButton(X, Enum.UserInputType.MouseButton2, false) return x, y, said()
end)
case("a key modifying the wheel", function()
	local a = hear(action(context(), AT.Direction1D)) binding(a, { KeyCode = K.MouseWheel, PrimaryModifier = K.LeftShift }) task.wait(0.1)
	vi:SendPointerAction(X, { Wheel = 1 }) local x = said() key(K.LeftShift, true) task.wait(0.05) vi:SendPointerAction(X, { Wheel = 1 }) return x, said()
end)
case("a key modifying the mouse's position", function()
	local a = hear(action(context(), AT.ViewportPosition)) binding(a, { KeyCode = K.MousePosition, PrimaryModifier = K.LeftShift }) task.wait(0.1)
	vi:SendMousePosition(X) local x = said() key(K.LeftShift, true) local y = said() vi:SendMousePosition(Y) local z = said() key(K.LeftShift, false) return x, y, z, said()
end)
case("a UIModifier and a key", function()
	local o = put("TextButton", true)
	local a = hear(action(context(), AT.Bool)) binding(a, { KeyCode = K.E, UIModifier = o }) task.wait(0.2)
	key(K.E, true) key(K.E, false) local x = said() vi:SendMousePosition(at) vi:SendMouseButton(at, Enum.UserInputType.MouseButton1, true) local y = said() key(K.E, true) local z = said() vi:SendMouseButton(at, Enum.UserInputType.MouseButton1, false) local w = said() o:Destroy()
	return x, y, z, w
end)
case("a UIButton with a modifier", function()
	local o = put("TextButton", true)
	local a = hear(action(context(), AT.Bool)) binding(a, { UIButton = o, PrimaryModifier = K.LeftShift }) task.wait(0.2)
	local function click() vi:SendMouseButton(at, Enum.UserInputType.MouseButton1, true) local x = said() vi:SendMouseButton(at, Enum.UserInputType.MouseButton1, false) return x .. said() end
	vi:SendMousePosition(at) task.wait(0.1) local x = click() key(K.LeftShift, true) local y = click() o:Destroy()
	return x, y
end)
for _, t in { "Direction1D", "Direction2D", "ViewportPosition" } do
	case("a UIButton, " .. t, function()
		local o = put("TextButton", true)
		local a = hear(action(context(), AT[t])) binding(a, { UIButton = o, Scale = 2 }) task.wait(0.2)
		vi:SendMousePosition(at) task.wait(0.1) vi:SendMouseButton(at, Enum.UserInputType.MouseButton1, true) local x = said() vi:SendMouseButton(at, Enum.UserInputType.MouseButton1, false) local y = said() o:Destroy()
		return x, y
	end)
end
for _, k in { "MouseLeftButton", "MouseDelta", "MouseWheel", "MouseX", "MouseY" } do
	case(k .. " on every type", function()
		local c = context() for _, t in { "Bool", "Direction1D", "Direction2D", "Direction3D", "ViewportPosition" } do binding(hear(action(c, AT[t], t)), { KeyCode = (K :: any)[k] }) end task.wait(0.1)
		vi:SendMousePosition(X) local x = said() vi:SendMousePosition(Y) local y = said() vi:SendMouseButton(Y, Enum.UserInputType.MouseButton1, true) local z = said() vi:SendMouseButton(Y, Enum.UserInputType.MouseButton1, false) return x, y, z, said()
	end)
end
case("firing in StarterGui", function()
	local c = Instance.new("InputContext") table.insert(contexts, c) c.Parent = game:GetService("StarterGui")
	local a = hear(action(c, AT.Bool)) a:Fire(true) return said()
end)
case("a finger's frames", function()
	local a = hear(action(context(), AT.Direction2D)) binding(a, { KeyCode = K.TouchDelta }) task.wait(0.1)
	touch(1, B, X)
	for i = 1, 3 do touch(1, C, X + Vector2.new(6 * i * i, 0)) game:GetService("RunService").RenderStepped:Wait() end
	touch(1, E, X + Vector2.new(54, 0))
	return said()
end)
