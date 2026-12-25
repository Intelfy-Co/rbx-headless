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
local CAS = game:GetService("ContextActionService")
local function onE(props, name)
	local a = hear(action(context(props), AT.Bool, name))
	binding(a, { KeyCode = K.E })
	return a
end
local function bound(name, priority, result)
	local fn = function(_, s) table.insert(log, name .. " " .. s.Name) return result end
	if priority then CAS:BindActionAtPriority(name, fn, false, priority, K.E) else CAS:BindAction(name, fn, false, K.E) end
end
local function presses()
	task.wait(0.1)
	local c = UIS.InputBegan:Connect(function(io, done) if io.KeyCode == K.E then table.insert(log, "UIS " .. tostring(done)) end end)
	local d = UIS.InputEnded:Connect(function(io, done) if io.KeyCode == K.E then table.insert(log, "UIS end " .. tostring(done)) end end)
	key(K.E, true) local x = said() key(K.E, false) local y = said()
	c:Disconnect() d:Disconnect()
	for _, n in { "x", "y" } do CAS:UnbindAction(n) end
	table.clear(log)
	return x, y
end
for _, p in { 1000, 1999, 2000, 2001, 3000 } do
	for _, sink in { false, true } do
		case(`context at {p}{if sink then ", sinking" else ""}, an action`, function() onE({ Priority = p, Sink = sink }) bound("x") return presses() end)
	end
end
case("the action first, both at 2000", function() bound("x") onE({ Priority = 2000 }) return presses() end)
case("the action first, both at 2000, sinking", function() bound("x") onE({ Priority = 2000, Sink = true }) return presses() end)
case("an action that passes", function() onE() bound("x", nil, Enum.ContextActionResult.Pass) return presses() end)
case("an action that passes, a sinking context", function() onE({ Sink = true }) bound("x", nil, Enum.ContextActionResult.Pass) return presses() end)
case("a high sinking context, an action that passes", function() onE({ Priority = 3000, Sink = true }) bound("x", nil, Enum.ContextActionResult.Pass) return presses() end)
case("an action at 500", function() onE() bound("x", 500) return presses() end)
case("an action at 500, a sinking context", function() onE({ Sink = true }) bound("x", 500) return presses() end)
case("an action between contexts", function() onE({ Priority = 500 }, "Low") onE({ Priority = 3000 }, "High") bound("x") return presses() end)
case("an action between contexts, passing", function() onE({ Priority = 500 }, "Low") onE({ Priority = 3000 }, "High") bound("x", nil, Enum.ContextActionResult.Pass) return presses() end)
case("no action", function() onE() return presses() end)
case("an action bound while held", function()
	local a = onE() task.wait(0.1)
	key(K.E, true) local x = said()
	bound("x") key(K.E, false) local y = said()
	CAS:UnbindAction("x") table.clear(log)
	return x, y, v(a:GetState())
end)
case("an action unbound while held", function()
	local a = onE() bound("x") task.wait(0.1)
	key(K.E, true) local x = said()
	CAS:UnbindAction("x") local y = said() key(K.E, false)
	return x, y, said(), v(a:GetState())
end)
-- Changes to the binding while its key is held.
for _, change in { { "Scale", 2 }, { "PressedThreshold", 0.6 }, { "ReleasedThreshold", 0.1 }, { "PrimaryModifier", K.LeftShift }, { "SecondaryModifier", K.LeftShift }, { "Up", K.R }, { "Vector2Scale", Vector2.new(2, 2) }, { "ClampMagnitudeToOne", false }, { "ResponseCurve", 2 }, { "KeyCode", K.E }, { "Name", "Other" }, { "Type", Enum.InputBindingType.Scriptable } } do
	case("held, " .. change[1], function()
		local a = hear(action(context(), AT.Bool)) local b = binding(a, { KeyCode = K.E }) task.wait(0.1)
		key(K.E, true) said()
		;(b :: any)[change[1]] = change[2]
		local x = said() key(K.E, false)
		return x, said(), v(a:GetState())
	end)
end
for _, change in { { "Priority", 5 }, { "Sink", true }, { "Name", "C" } } do
	case("held, the context's " .. change[1], function()
		local c = context() local a = hear(action(c, AT.Bool)) binding(a, { KeyCode = K.E }) task.wait(0.1)
		key(K.E, true) said()
		;(c :: any)[change[1]] = change[2]
		local x = said() key(K.E, false)
		return x, said()
	end)
end
case("held, a UIButton named", function()
	local a = hear(action(context(), AT.Bool)) local b = binding(a, { KeyCode = K.E }) task.wait(0.1)
	key(K.E, true) said() b.UIButton = Instance.new("TextButton")
	local x = said() key(K.E, false)
	return x, said()
end)
case("held, moved to another context", function()
	local c, d = context(), context()
	local a = hear(action(c, AT.Bool)) binding(a, { KeyCode = K.E }) task.wait(0.1)
	key(K.E, true) said() a.Parent = d
	local x = said() key(K.E, false)
	return x, said()
end)
case("held, the binding moved to another action", function()
	local c = context()
	local a, z = hear(action(c, AT.Bool)), hear(action(c, AT.Bool, "Z")) local b = binding(a, { KeyCode = K.E }) task.wait(0.1)
	key(K.E, true) said() b.Parent = z
	local x = said() key(K.E, false)
	return x, said(), v(a:GetState())
end)
case("types at rest", function()
	local a = hear(action(context(), AT.Bool)) local r = {}
	for _, t in { "Direction1D", "Direction2D", "Direction3D", "ViewportPosition", "Direction1D", "Bool" } do a.Type = AT[t] table.insert(r, t .. said() .. v(a:GetState())) end
	return table.concat(r, " ")
end)
case("types when fired", function()
	local a = hear(action(context(), AT.Direction2D)) a:Fire(Vector2.one) said() a.Type = AT.Bool local x = said() a:Fire(true) said() a.Type = AT.Direction2D
	return x, said()
end)
case("a fired state, then a binding added", function()
	local a = hear(action(context(), AT.Bool)) a:Fire(true) said() binding(a, { KeyCode = K.E })
	return said(), v(a:GetState())
end)
case("a fired state, then the key", function()
	local a = onE() task.wait(0.1) a:Fire(true) said() key(K.E, true) local x = said() key(K.E, false)
	return x, said()
end)
case("a fired state, off and on", function()
	local a = onE() task.wait(0.1) a:Fire(true) said() a.Enabled = false local x = said() a.Enabled = true
	return x, said()
end)
-- Modifiers and composites.
local function steps(list)
	local r = {}
	for _, step in list do key(K[step[1]], step[2]) table.insert(r, (if step[2] then "+" else "-") .. step[1] .. said()) end
	return table.concat(r, " ")
end
case("a composite and its modifier", function()
	local a = hear(action(context(), AT.Direction2D)) binding(a, { Up = K.W, Right = K.D, Down = K.S, Left = K.A, PrimaryModifier = K.LeftShift }) task.wait(0.1)
	return steps { { "W", true }, { "LeftShift", true }, { "D", true }, { "W", false }, { "W", true }, { "LeftShift", false }, { "LeftShift", true }, { "D", false }, { "D", true }, { "W", false }, { "D", false } }
end)
case("a modifier let go and held again", function()
	local a = hear(action(context(), AT.Bool)) binding(a, { KeyCode = K.E, PrimaryModifier = K.LeftShift }) task.wait(0.1)
	return steps { { "LeftShift", true }, { "E", true }, { "LeftShift", false }, { "LeftShift", true }, { "E", false }, { "E", true }, { "E", false } }
end)
case("one key two ways", function()
	local a = hear(action(context(), AT.Direction2D)) binding(a, { Up = K.W, Right = K.W, Left = K.E, Down = K.E }) task.wait(0.1)
	return steps { { "W", true }, { "E", true }, { "W", false }, { "E", false } }
end)
case("a key and a composite in one binding, 1D", function()
	local a = hear(action(context(), AT.Direction1D)) binding(a, { KeyCode = K.E, Up = K.W, Down = K.S }) task.wait(0.1)
	return steps { { "E", true }, { "W", true }, { "E", false }, { "S", true }, { "W", false }, { "E", true } }
end)
case("three bindings of a Bool", function()
	local a = hear(action(context(), AT.Bool)) for _, k in { "E", "Q", "R" } do binding(a, { KeyCode = K[k] }) end task.wait(0.1)
	return steps { { "E", true }, { "Q", true }, { "E", false }, { "R", true }, { "Q", false }, { "R", false } }
end)
-- The order of contexts and actions.
case("three equal contexts", function() onE(nil, "One") onE(nil, "Two") onE(nil, "Three") task.wait(0.1) key(K.E, true) return said() end)
case("three equal contexts, the first off and on", function()
	local a = onE(nil, "One") onE(nil, "Two") onE(nil, "Three") task.wait(0.1)
	a.Parent.Enabled = false a.Parent.Enabled = true task.wait(0.1) key(K.E, true) return said()
end)
case("three equal contexts, the first back again", function()
	local a = onE(nil, "One") onE(nil, "Two") onE(nil, "Three") task.wait(0.1)
	local c = a.Parent c.Parent = nil c.Parent = PG task.wait(0.1) key(K.E, true) return said()
end)
case("three equal contexts, the first's priority there and back", function()
	local a = onE(nil, "One") onE(nil, "Two") onE(nil, "Three") task.wait(0.1)
	a.Parent.Priority = 5 a.Parent.Priority = 1000 task.wait(0.1) key(K.E, true) return said()
end)
case("actions added in turns", function()
	local c, d = context(), context()
	local list = {} for i, x in { c, d, c, d } do list[i] = hear(action(x, AT.Bool, "N" .. i)) end
	for i = 4, 1, -1 do binding(list[i], { KeyCode = K.E }) end
	task.wait(0.1) key(K.E, true) return said()
end)
case("actions with bindings added in turns", function()
	local c, d = context(), context()
	for i, x in { c, d, c, d } do binding(hear(action(x, AT.Bool, "N" .. i)), { KeyCode = K.E }) end
	task.wait(0.1) key(K.E, true) return said()
end)
case("an action without a context among contexts", function()
	onE(nil, "One") local a = hear(action(PG, AT.Bool, "Bare")) binding(a, { KeyCode = K.E }) onE(nil, "Two") onE({ Priority = 999 }, "Low") onE({ Priority = 1001 }, "High")
	task.wait(0.1) key(K.E, true) local x = said() a:Destroy() return x
end)
-- Where.
for _, where in { "StarterPack", "StarterPlayer", "ReplicatedFirst", "Players", "Teams", "TextChatService", "the player", "Backpack", "the character", "a tool in the backpack" } do
	case("a context in " .. where, function()
		local me = PG.Parent
		local c = Instance.new("InputContext") table.insert(contexts, c)
		local tool if where == "a tool in the backpack" then tool = Instance.new("Tool") tool.Parent = me.Backpack end
		c.Parent = if where == "the player" then me elseif where == "Backpack" then me.Backpack elseif where == "the character" then (me.Character or me.CharacterAdded:Wait()) elseif tool then tool else game:GetService(where)
		local a = hear(action(c, AT.Bool)) binding(a, { KeyCode = K.E }) task.wait(0.1)
		key(K.E, true) local x = said() if tool then key(K.E, false) c.Parent = nil tool:Destroy() end
		return x
	end)
end
-- The mouse, over interfaces.
local INSET = GS:GetInsetArea(Enum.ScreenInsets.None).Min
local sg = Instance.new("ScreenGui") sg.ResetOnSpawn = false sg.Parent = PG
local at = Vector2.new(350, 225) - INSET
for _, over in { { "Frame", false }, { "Frame", true }, { "TextLabel", false }, { "TextButton", true }, { "TextButton", false }, { "TextBox", true }, { "ScrollingFrame", true } } do
	for _, which in { "MouseButton1", "MouseButton2" } do
		case(`{which} over a {over[1]}, Active {over[2]}`, function()
			local o = Instance.new(over[1]) o.Active = over[2] o.Size = UDim2.fromOffset(100, 50) o.Position = UDim2.fromOffset(300, 200) o.Parent = sg
			local a = hear(action(context(), AT.Bool)) binding(a, { KeyCode = if which == "MouseButton1" then K.MouseLeftButton else K.MouseRightButton }) task.wait(0.2)
			vi:SendMousePosition(at) task.wait(0.05)
			vi:SendMouseButton(at, Enum.UserInputType[which], true) local x = said()
			vi:SendMouseButton(at, Enum.UserInputType[which], false) local y = said()
			if o:IsA("TextBox") then o:ReleaseFocus() end
			o:Destroy() task.wait(0.1)
			return x, y
		end)
	end
end
case("pressed in the world, let go over a button", function()
	local o = Instance.new("TextButton") o.Size = UDim2.fromOffset(100, 50) o.Position = UDim2.fromOffset(300, 200) o.Parent = sg
	local a = hear(action(context(), AT.Bool)) binding(a, { KeyCode = K.MouseLeftButton }) task.wait(0.2)
	local out = at + Vector2.new(200, 100)
	vi:SendMousePosition(out) vi:SendMouseButton(out, Enum.UserInputType.MouseButton1, true) local x = said()
	vi:SendMousePosition(at) task.wait(0.05) vi:SendMouseButton(at, Enum.UserInputType.MouseButton1, false) local y = said()
	o:Destroy()
	return x, y
end)
-- The wheel and the locked mouse.
for _, n in { 1, 1, 0.5, 2, 3, 5, -1, -3, 10 } do
	case(`{#out} the wheel by {n}`, function()
		local a = hear(action(context(), AT.Direction1D)) binding(a, { KeyCode = K.MouseWheel }) task.wait(0.1)
		local c = UIS.InputChanged:Connect(function(io) if io.UserInputType == Enum.UserInputType.MouseWheel then table.insert(log, "UIS " .. v(io.Position.Z)) end end)
		vi:SendPointerAction(Vector2.new(700, 400), { Wheel = n }) local x = said() c:Disconnect()
		return x
	end)
end
for _, t in { "Bool", "Direction2D" } do
	case("the wheel, " .. t, function()
		local a = hear(action(context(), AT[t])) binding(a, { KeyCode = K.MouseWheel }) task.wait(0.1)
		vi:SendPointerAction(Vector2.new(700, 400), { Wheel = 1 }) return said()
	end)
end
case("the wheel over a ScrollingFrame", function()
	local o = Instance.new("ScrollingFrame") o.Size = UDim2.fromOffset(100, 50) o.Position = UDim2.fromOffset(300, 200) o.CanvasSize = UDim2.fromOffset(0, 500) o.Parent = sg
	local a = hear(action(context(), AT.Direction1D)) binding(a, { KeyCode = K.MouseWheel }) task.wait(0.2)
	vi:SendPointerAction(at, { Wheel = 1 }) local x = said() vi:SendPointerAction(at, { Wheel = -1 }) local y = said() o:Destroy() return x, y
end)
case("MouseDelta when locked", function()
	local a = hear(action(context(), AT.Direction2D)) binding(a, { KeyCode = K.MouseDelta }) 
	UIS.MouseBehavior = Enum.MouseBehavior.LockCenter task.wait(0.3) said()
	vi:SendMouseDelta(Vector2.new(5, 3)) local x = said() vi:SendMouseDelta(Vector2.new(50, 30)) local y = said()
	UIS.MouseBehavior = Enum.MouseBehavior.Default
	return x, y, said()
end)
case("MouseDelta scaled and clamped", function()
	local a = hear(action(context(), AT.Direction2D)) binding(a, { KeyCode = K.MouseDelta, Scale = 0.5, ClampMagnitudeToOne = false }) 
	UIS.MouseBehavior = Enum.MouseBehavior.LockCenter task.wait(0.3) said()
	vi:SendMouseDelta(Vector2.new(5, 3)) local x = said()
	UIS.MouseBehavior = Enum.MouseBehavior.Default
	return x
end)
case("MousePosition, others", function()
	local a = hear(action(context(), AT.Direction2D)) binding(a, { KeyCode = K.MousePosition }) task.wait(0.1)
	vi:SendMousePosition(Vector2.new(510, 310)) return said()
end)
case("a second MousePosition", function()
	local a = hear(action(context(), AT.ViewportPosition)) binding(a, { KeyCode = K.MousePosition }) task.wait(0.1)
	return v(a:GetState())
end)
case("MousePosition over a button", function()
	local o = Instance.new("TextButton") o.Size = UDim2.fromOffset(100, 50) o.Position = UDim2.fromOffset(300, 200) o.Parent = sg
	local a = hear(action(context(), AT.ViewportPosition)) binding(a, { KeyCode = K.MousePosition }) task.wait(0.2)
	vi:SendMousePosition(at) local x = said() o:Destroy() return x
end)
case("GetState when Pressed", function()
	local a = action(context(), AT.Bool) binding(a, { KeyCode = K.E }) task.wait(0.1)
	a.Pressed:Connect(function() table.insert(log, "pressed at " .. v(a:GetState())) end)
	a.Released:Connect(function() table.insert(log, "released at " .. v(a:GetState())) end)
	key(K.E, true) key(K.E, false) return said()
end)
case("a quick press", function() onE() task.wait(0.1) key(K.E, true) key(K.E, false) key(K.E, true) key(K.E, false) return said() end)
for _, n in { 1, 2, 3 } do
	case(`the wheel in {n} frames`, function()
		local a = hear(action(context(), AT.Direction1D)) binding(a, { KeyCode = K.MouseWheel }) task.wait(0.1)
		for i = 1, n do vi:SendPointerAction(Vector2.new(700, 400), { Wheel = i }) game:GetService("RunService").RenderStepped:Wait() end
		return said()
	end)
end
case("the wheel twice in a frame", function()
	local a = hear(action(context(), AT.Direction1D)) binding(a, { KeyCode = K.MouseWheel }) task.wait(0.1)
	for i = 1, 2 do vi:SendPointerAction(Vector2.new(700, 400), { Wheel = i }) end
	return said()
end)
