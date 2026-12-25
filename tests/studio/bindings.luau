-- InputActions: their states, how bindings combine, and what contexts keep.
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
for _, t in AT:GetEnumItems() do
	case("at rest " .. t.Name, function()
		local a = action(context(), t)
		return v(a:GetState()), a.Enabled, a.Type.Name
	end)
end
case("defaults", function()
	local c, b = Instance.new("InputContext"), Instance.new("InputBinding")
	return c.Enabled, c.Priority, c.Sink, b.KeyCode.Name, b.Scale, b.PressedThreshold, b.ReleasedThreshold, b.ClampMagnitudeToOne, b.ResponseCurve, v(b.Vector2Scale), v(b.Vector3Scale), b.PrimaryModifier.Name, b.SecondaryModifier.Name, b.Up.Name
end)
case("a key", function()
	local a = hear(action(context(), AT.Bool))
	binding(a, { KeyCode = K.E })
	task.wait(0.1)
	key(K.E, true) local x = said() local st = v(a:GetState())
	key(K.E, false)
	return x, st, said(), v(a:GetState())
end)
case("two keys", function()
	local a = hear(action(context(), AT.Bool))
	binding(a, { KeyCode = K.E }) binding(a, { KeyCode = K.Q })
	task.wait(0.1)
	key(K.E, true) local x = said()
	key(K.Q, true) local y = said()
	key(K.E, false) local z = said()
	key(K.Q, false)
	return x, y, z, said()
end)
case("one key bound twice", function()
	local a = hear(action(context(), AT.Bool))
	binding(a, { KeyCode = K.E }) binding(a, { KeyCode = K.E })
	task.wait(0.1)
	key(K.E, true) local x = said()
	key(K.E, false)
	return x, said()
end)
local function wasd(a, props)
	local all = { Up = K.W, Down = K.S, Left = K.A, Right = K.D }
	for k, x in props or {} do all[k] = x end
	return binding(a, all)
end
case("composite, 2D", function()
	local a = hear(action(context(), AT.Direction2D))
	wasd(a) task.wait(0.1)
	local r = {}
	for _, step in { { "W", true }, { "D", true }, { "S", true }, { "A", true }, { "W", false }, { "D", false }, { "S", false }, { "A", false } } do
		key(K[step[1]], step[2]) table.insert(r, step[1] .. said())
	end
	return table.concat(r, " ")
end)
case("composite, 2D, unclamped", function()
	local a = hear(action(context(), AT.Direction2D))
	wasd(a, { ClampMagnitudeToOne = false }) task.wait(0.1)
	key(K.W, true) key(K.D, true)
	return said(), v(a:GetState())
end)
case("composite, 2D, scaled", function()
	local a = hear(action(context(), AT.Direction2D))
	wasd(a, { Scale = 3, Vector2Scale = Vector2.new(2, 5) }) task.wait(0.1)
	key(K.W, true) local x = said() key(K.D, true)
	return x, said()
end)
case("composite, 1D", function()
	local a = hear(action(context(), AT.Direction1D))
	wasd(a) task.wait(0.1)
	local r = {}
	for _, step in { { "W", true }, { "S", true }, { "W", false }, { "S", false }, { "A", true }, { "D", true }, { "A", false }, { "D", false } } do
		key(K[step[1]], step[2]) table.insert(r, step[1] .. said())
	end
	return table.concat(r, " ")
end)
case("composite, 3D", function()
	local a = hear(action(context(), AT.Direction3D))
	binding(a, { Forward = K.W, Backward = K.S, Left = K.A, Right = K.D, Up = K.E, Down = K.Q }) task.wait(0.1)
	local r = {}
	for _, step in { { "W", true }, { "D", true }, { "E", true }, { "W", false }, { "D", false }, { "E", false }, { "S", true }, { "Q", true } } do
		key(K[step[1]], step[2]) table.insert(r, step[1] .. said())
	end
	return table.concat(r, " ")
end)
case("composite, Bool", function()
	local a = hear(action(context(), AT.Bool))
	wasd(a) task.wait(0.1)
	key(K.W, true) local x = said() key(K.D, true) local y = said() key(K.W, false) local z = said() key(K.D, false)
	return x, y, z, said()
end)
for _, t in { "Direction1D", "Direction2D", "Direction3D", "ViewportPosition" } do
	case("a plain key, " .. t, function()
		local a = hear(action(context(), AT[t]))
		binding(a, { KeyCode = K.E, Scale = 2 }) task.wait(0.1)
		key(K.E, true) local x = said() key(K.E, false)
		return x, said()
	end)
end
-- How several bindings of a direction combine.
for _, t in { "Direction1D", "Direction2D" } do
	case("two composites, " .. t, function()
		local a = hear(action(context(), AT[t]))
		binding(a, { Up = K.W, Down = K.S, Right = K.D, Left = K.A })
		binding(a, { Up = K.E, Down = K.Q, Right = K.R, Left = K.LeftControl, Scale = 2 })
		task.wait(0.1)
		local r = {}
		for _, step in { { "W", true }, { "E", true }, { "W", false }, { "Q", true }, { "E", false }, { "D", true }, { "Q", false }, { "R", true }, { "D", false }, { "R", false } } do
			key(K[step[1]], step[2]) table.insert(r, step[1] .. said())
		end
		return table.concat(r, " ")
	end)
	case("two composites the other way, " .. t, function()
		local a = hear(action(context(), AT[t]))
		binding(a, { Up = K.E, Down = K.Q, Scale = 2 })
		binding(a, { Up = K.W, Down = K.S })
		task.wait(0.1)
		local r = {}
		for _, step in { { "W", true }, { "E", true }, { "W", false }, { "W", true }, { "E", false }, { "S", true } } do
			key(K[step[1]], step[2]) table.insert(r, step[1] .. said())
		end
		return table.concat(r, " ")
	end)
end
-- Modifiers.
case("a modifier first", function()
	local a = hear(action(context(), AT.Bool))
	binding(a, { KeyCode = K.E, PrimaryModifier = K.LeftShift }) task.wait(0.1)
	key(K.LeftShift, true) local w = said() key(K.E, true) local x = said() key(K.LeftShift, false) local y = said() key(K.E, false)
	return w, x, y, said()
end)
case("a modifier second", function()
	local a = hear(action(context(), AT.Bool))
	binding(a, { KeyCode = K.E, PrimaryModifier = K.LeftShift }) task.wait(0.1)
	key(K.E, true) local w = said() key(K.LeftShift, true) local x = said() key(K.E, false)
	return w, x, said()
end)
case("two modifiers", function()
	local a = hear(action(context(), AT.Bool))
	binding(a, { KeyCode = K.E, PrimaryModifier = K.LeftShift, SecondaryModifier = K.LeftControl }) task.wait(0.1)
	key(K.LeftShift, true) key(K.E, true) local w = said() key(K.E, false) key(K.LeftControl, true) key(K.E, true) local x = said() key(K.LeftControl, false)
	return w, x, said()
end)
case("a key alone and with a modifier", function()
	local c = context()
	local a, b = hear(action(c, AT.Bool, "Plain")), hear(action(c, AT.Bool, "Held"))
	binding(a, { KeyCode = K.E }) binding(b, { KeyCode = K.E, PrimaryModifier = K.LeftShift }) task.wait(0.1)
	key(K.E, true) key(K.E, false) local x = said()
	key(K.LeftShift, true) key(K.E, true) local y = said() key(K.E, false)
	return x, y, said()
end)
case("a modifier alone", function()
	local a = hear(action(context(), AT.Bool))
	binding(a, { PrimaryModifier = K.LeftShift }) task.wait(0.1)
	key(K.LeftShift, true)
	return said()
end)
-- Contexts.
local function pair(p1, p2)
	local a = hear(action(context(p1), AT.Bool, "One"))
	local b = hear(action(context(p2), AT.Bool, "Two"))
	binding(a, { KeyCode = K.E }) binding(b, { KeyCode = K.E })
	task.wait(0.1)
	return a, b
end
case("two contexts", function()
	pair({ Priority = 100 }, { Priority = 200 })
	key(K.E, true) local x = said() key(K.E, false)
	return x, said()
end)
case("two equal contexts", function()
	pair({}, {})
	key(K.E, true) local x = said() key(K.E, false)
	return x, said()
end)
case("the higher sinks", function()
	pair({ Priority = 100 }, { Priority = 200, Sink = true })
	key(K.E, true) local x = said() key(K.E, false)
	return x, said()
end)
case("the lower sinks", function()
	pair({ Priority = 100, Sink = true }, { Priority = 200 })
	key(K.E, true) local x = said() key(K.E, false)
	return x, said()
end)
case("equals, one sinks", function()
	pair({ Sink = true }, {})
	key(K.E, true) local x = said() key(K.E, false)
	return x, said()
end)
case("equals, the later sinks", function()
	pair({}, { Sink = true })
	key(K.E, true) local x = said() key(K.E, false)
	return x, said()
end)
case("two actions in a sinking context", function()
	local c = context({ Sink = true })
	local a, b = hear(action(c, AT.Bool, "One")), hear(action(c, AT.Bool, "Two"))
	binding(a, { KeyCode = K.E }) binding(b, { KeyCode = K.E }) task.wait(0.1)
	key(K.E, true) local x = said() key(K.E, false)
	return x, said()
end)
case("a sinking context with a disabled action", function()
	local _, b = pair({ Priority = 100 }, { Priority = 200, Sink = true })
	b.Enabled = false
	key(K.E, true) local x = said() key(K.E, false)
	return x, said()
end)
case("a sinking context whose modifier is not held", function()
	local a = hear(action(context({ Priority = 100 }), AT.Bool, "One"))
	local b = hear(action(context({ Priority = 200, Sink = true }), AT.Bool, "Two"))
	binding(a, { KeyCode = K.E }) binding(b, { KeyCode = K.E, PrimaryModifier = K.LeftShift }) task.wait(0.1)
	key(K.E, true) local x = said() key(K.E, false)
	return x, said()
end)
case("a sinking context and UserInputService", function()
	local a = action(context({ Sink = true }), AT.Bool) binding(a, { KeyCode = K.E }) task.wait(0.1)
	local got = {}
	local c = UIS.InputBegan:Connect(function(io, done) table.insert(got, io.KeyCode.Name .. " " .. tostring(done)) end)
	key(K.E, true) task.wait(0.1) c:Disconnect()
	return table.concat(got, ", ")
end)
case("a plain context and UserInputService", function()
	local a = action(context(), AT.Bool) binding(a, { KeyCode = K.E }) task.wait(0.1)
	local got = {}
	local c = UIS.InputBegan:Connect(function(io, done) table.insert(got, io.KeyCode.Name .. " " .. tostring(done)) end)
	key(K.E, true) task.wait(0.1) c:Disconnect()
	return table.concat(got, ", ")
end)
local CAS = game:GetService("ContextActionService")
for _, sink in { false, true } do
	case("a bound action and a context that " .. (if sink then "sinks" else "does not"), function()
		local a = hear(action(context({ Sink = sink }), AT.Bool)) binding(a, { KeyCode = K.E }) task.wait(0.1)
		CAS:BindAction("x", function(_, s) table.insert(log, "bound " .. s.Name) end, false, K.E)
		key(K.E, true) local x = said() key(K.E, false) local y = said()
		CAS:UnbindAction("x")
		table.clear(log)
		return x, y
	end)
end
-- Turning off, moving and removing while held.
local function held(name, fn)
	case("while held, " .. name, function()
		local c = context()
		local a = hear(action(c, AT.Bool))
		local b = binding(a, { KeyCode = K.E })
		task.wait(0.1)
		key(K.E, true) said()
		local after = fn(a, b, c)
		local x = said() local st = v(a:GetState())
		if after then after() end
		local y = said()
		key(K.E, false)
		return x, st, y, said()
	end)
end
held("the action off and on", function(a) a.Enabled = false return function() a.Enabled = true end end)
held("the context off and on", function(_, _, c) c.Enabled = false return function() c.Enabled = true end end)
held("the binding destroyed", function(_, b) b:Destroy() end)
held("the binding unparented and back", function(a, b) b.Parent = nil return function() b.Parent = a end end)
held("the binding's key changed", function(_, b) b.KeyCode = K.Q end)
held("the action unparented and back", function(a, _, c) a.Parent = nil return function() a.Parent = c end end)
held("the context unparented and back", function(_, _, c) c.Parent = nil return function() c.Parent = PG end end)
held("the type changed", function(a) a.Type = AT.Direction1D end)
held("the action destroyed", function(a) a:Destroy() end)
held("another context sinks", function()
	local b = action(context({ Priority = 5000, Sink = true }), AT.Bool, "Over") binding(b, { KeyCode = K.E })
end)
held("another binding added", function(a) binding(a, { KeyCode = K.E }) end)
case("a binding added while its key is held", function()
	local a = hear(action(context(), AT.Bool))
	key(K.E, true) task.wait(0.1)
	binding(a, { KeyCode = K.E })
	local x = said() key(K.E, false)
	return x, said()
end)
case("a scale changed while held", function()
	local a = hear(action(context(), AT.Direction1D))
	local b = binding(a, { KeyCode = K.E }) task.wait(0.1)
	key(K.E, true) said()
	b.Scale = 4
	local x = said() key(K.E, false)
	return x, said()
end)
-- Fire.
case("Fire on a Bool", function()
	local a = hear(action(context(), AT.Bool))
	a:Fire(true) local x = said() a:Fire(true) local y = said() a:Fire(false) local z = said() a:Fire(false)
	return x, y, z, said()
end)
case("Fire while held", function()
	local a = hear(action(context(), AT.Bool)) binding(a, { KeyCode = K.E }) task.wait(0.1)
	key(K.E, true) said()
	a:Fire(false) local x = said() a:Fire(true) local y = said() key(K.E, false)
	return x, y, said(), v(a:GetState())
end)
case("Fire on directions", function()
	local c = context()
	local a, b, d = hear(action(c, AT.Direction1D, "1")), hear(action(c, AT.Direction2D, "2")), hear(action(c, AT.Direction3D, "3"))
	a:Fire(5) b:Fire(Vector2.new(3, 4)) d:Fire(Vector3.new(1, 2, 3))
	return said(), v(a:GetState()), v(b:GetState()), v(d:GetState())
end)
case("Fire on a disabled one", function()
	local a = hear(action(context(), AT.Bool)) a.Enabled = false
	local ok, err = pcall(a.Fire, a, true)
	return said(), ok, err, v(a:GetState())
end)
case("Fire in a disabled context", function()
	local a = hear(action(context({ Enabled = false }), AT.Bool))
	local ok, err = pcall(a.Fire, a, true)
	return said(), ok, err, v(a:GetState())
end)
case("Fire outside the game", function()
	local a = hear(Instance.new("InputAction"))
	local ok, err = pcall(a.Fire, a, true)
	return said(), ok, err, v(a:GetState())
end)
for i, x in { "yes", 1, Vector2.one, false } do
	case(`Fire with {typeof(x)} {i}`, function()
		local c, r = context(), {}
		for _, t in { "Bool", "Direction1D", "Direction2D", "Direction3D" } do
			local a = action(c, AT[t])
			local ok, err = pcall(a.Fire, a, x)
			table.insert(r, t .. " " .. tostring(ok) .. " " .. tostring(err) .. " " .. v(a:GetState()))
		end
		return table.concat(r, "; ")
	end)
end
-- Where actions work.
for _, where in { "PlayerGui", "PlayerScripts", "ReplicatedStorage", "Workspace", "SoundService", "StarterGui", "Lighting" } do
	case("a context in " .. where, function()
		local c = Instance.new("InputContext")
		c.Parent = if where == "PlayerGui" then PG elseif where == "PlayerScripts" then PG.Parent.PlayerScripts else game:GetService(where)
		table.insert(contexts, c)
		local a = hear(action(c, AT.Bool)) binding(a, { KeyCode = K.E }) task.wait(0.1)
		key(K.E, true)
		return said()
	end)
end
case("an action without a context", function()
	local a = hear(action(PG, AT.Bool)) binding(a, { KeyCode = K.E }) task.wait(0.1)
	key(K.E, true) local x = said()
	a:Destroy()
	return x
end)
case("an action in a folder in a context", function()
	local f = Instance.new("Folder") f.Parent = context()
	local a = hear(action(f, AT.Bool)) binding(a, { KeyCode = K.E }) task.wait(0.1)
	key(K.E, true)
	return said()
end)
case("a context in a context", function()
	local c = context({ Enabled = false })
	local d = context() d.Parent = c
	local a = hear(action(d, AT.Bool)) binding(a, { KeyCode = K.E }) task.wait(0.1)
	key(K.E, true)
	return said()
end)
-- The mouse and a button of the interface.
local function mouse(at) vi:SendMousePosition(at - GS:GetInsetArea(Enum.ScreenInsets.None).Min) end
case("the mouse button", function()
	local a = hear(action(context(), AT.Bool)) binding(a, { KeyCode = K.MouseLeftButton }) task.wait(0.1)
	mouse(Vector2.new(600, 300)) task.wait(0.1)
	vi:SendMouseButton(Vector2.new(600, 400), Enum.UserInputType.MouseButton1, true) local x = said()
	vi:SendMouseButton(Vector2.new(600, 400), Enum.UserInputType.MouseButton1, false)
	return x, said()
end)
local sg = Instance.new("ScreenGui") sg.ResetOnSpawn = false sg.Parent = PG
local button = Instance.new("TextButton") button.Size = UDim2.fromOffset(100, 50) button.Position = UDim2.fromOffset(300, 200) button.Parent = sg
task.wait(0.3)
local onIt = Vector2.new(350, 225) - GS:GetInsetArea(Enum.ScreenInsets.None).Min
case("a button of the interface", function()
	local a = hear(action(context(), AT.Bool)) binding(a, { UIButton = button }) task.wait(0.1)
	vi:SendMousePosition(onIt) task.wait(0.1)
	vi:SendMouseButton(onIt, Enum.UserInputType.MouseButton1, true) local x = said()
	vi:SendMouseButton(onIt, Enum.UserInputType.MouseButton1, false)
	return x, said()
end)
case("a button of the interface, left", function()
	local a = hear(action(context(), AT.Bool)) binding(a, { UIButton = button }) task.wait(0.1)
	vi:SendMouseButton(onIt, Enum.UserInputType.MouseButton1, true) local x = said()
	vi:SendMousePosition(onIt + Vector2.new(200, 100)) local y = said()
	vi:SendMouseButton(onIt + Vector2.new(200, 100), Enum.UserInputType.MouseButton1, false)
	return x, y, said()
end)
case("the mouse button over a button", function()
	local a = hear(action(context(), AT.Bool)) binding(a, { KeyCode = K.MouseLeftButton }) task.wait(0.1)
	vi:SendMousePosition(onIt)
	vi:SendMouseButton(onIt, Enum.UserInputType.MouseButton1, true) local x = said()
	vi:SendMouseButton(onIt, Enum.UserInputType.MouseButton1, false)
	return x, said()
end)
case("a key while typing", function()
	local box = Instance.new("TextBox") box.Size = UDim2.fromOffset(100, 50) box.Parent = sg
	local a = hear(action(context(), AT.Bool)) binding(a, { KeyCode = K.E }) task.wait(0.2)
	box:CaptureFocus() task.wait(0.1)
	key(K.E, true) local x = said() key(K.E, false) local y = said()
	box:ReleaseFocus() task.wait(0.1)
	box:Destroy()
	return x, y
end)
case("MousePosition", function()
	local a = hear(action(context(), AT.ViewportPosition)) binding(a, { KeyCode = K.MousePosition }) task.wait(0.1)
	local st = v(a:GetState())
	vi:SendMousePosition(Vector2.new(500, 300)) local x = said()
	vi:SendMousePosition(Vector2.new(520, 310))
	return st, x, said(), v(a:GetState())
end)
case("MouseDelta", function()
	local a = hear(action(context(), AT.Direction2D)) binding(a, { KeyCode = K.MouseDelta }) task.wait(0.1)
	vi:SendMousePosition(Vector2.new(500, 300)) local x = said()
	vi:SendMousePosition(Vector2.new(520, 310))
	return x, said(), v(a:GetState())
end)
case("the wheel", function()
	local ok, code = pcall(function() return K.MouseWheel end)
	if not ok then return "no MouseWheel" end
	local a = hear(action(context(), AT.Direction1D)) binding(a, { KeyCode = code }) task.wait(0.1)
	vi:SendPointerAction(Vector2.new(500, 300), { Wheel = 1 }) local x = said()
	vi:SendPointerAction(Vector2.new(500, 300), { Wheel = -2 })
	return x, said()
end)
-- Thresholds.
case("a threshold above one", function()
	local a = hear(action(context(), AT.Bool)) binding(a, { KeyCode = K.E, PressedThreshold = 1.5 }) task.wait(0.1)
	key(K.E, true) local x = said() key(K.E, false)
	return x, said()
end)
case("a small scale", function()
	local a = hear(action(context(), AT.Bool)) binding(a, { KeyCode = K.E, Scale = 0.1 }) task.wait(0.1)
	key(K.E, true)
	return said()
end)
case("a scale of zero or less", function()
	local a = hear(action(context(), AT.Bool)) local b = binding(a, { KeyCode = K.E, Scale = 0 }) task.wait(0.1)
	key(K.E, true) local x = said() key(K.E, false) said() b.Scale = -1 key(K.E, true)
	return x, said()
end)
case("a scale of less than zero, 1D", function()
	local a = hear(action(context(), AT.Direction1D)) binding(a, { KeyCode = K.E, Scale = -2 }) task.wait(0.1)
	key(K.E, true)
	return said()
end)
