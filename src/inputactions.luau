-- The Input Action System. An InputAction holds a state of its Type and fires
-- Pressed, Released and StateChanged when it changes. On a client, its Automatic
-- InputBindings follow that client's keys, mouse, gamepads, touches and GUI
-- buttons through the action's nearest InputContext, or as a context of its own at
-- 1000, by Priority and Sink; Scriptable bindings change only through
-- InputBinding:Fire. As recorded in Studio, a binding whose own value changes sets
-- the action to that value, whatever the action's other bindings hold.
return function(host, env)
	local method, event = host.method, host.event
	local T = Enum.InputActionType
	local KeyCode = Enum.KeyCode
	local NONE = KeyCode.None
	local ZERO = {
		[T.Bool] = false,
		[T.Direction1D] = 0,
		[T.Direction2D] = Vector2.zero,
		[T.Direction3D] = Vector3.zero,
		[T.ViewportPosition] = Vector2.new(-1, -1),
		[T.CFrame] = CFrame.identity,
	}
	local KINDS = {
		[T.Bool] = "boolean",
		[T.Direction1D] = "number",
		[T.Direction2D] = "Vector2",
		[T.Direction3D] = "Vector3",
		[T.ViewportPosition] = "Vector2",
		[T.CFrame] = "CFrame",
	}
	-- What actions and bindings hold, but for those at rest.
	local states, values = {}, {}
	local function zeroOf(a)
		return ZERO[a.Type]
	end
	local function stateOf(a)
		local s = states[a]
		return if s ~= nil then s else zeroOf(a)
	end
	local function contextOf(a)
		return a:FindFirstAncestorWhichIsA("InputContext")
	end
	local function live(a)
		local ctx = contextOf(a)
		return a.Enabled and (ctx == nil or ctx.Enabled)
	end
	local function bindingsOf(a)
		local list = {}
		for _, b in a:GetChildren() do
			if b:IsA("InputBinding") then
				table.insert(list, b)
			end
		end
		return list
	end
	local function tell(a, v)
		if a.Type == T.Bool then
			event(a, if v then "Pressed" else "Released"):fire()
		end
		event(a, "StateChanged"):fire(v)
	end
	local function set(a, v)
		if stateOf(a) == v then
			return
		end
		states[a] = if v == zeroOf(a) then nil else v
		tell(a, v)
	end
	-- A binding's own value, which sets the action's when it changes.
	local function give(a, b, v)
		local zero = zeroOf(a)
		local old = values[b]
		if v == (if old == nil then zero else old) then
			return
		end
		values[b] = if v == zero then nil else v
		set(a, v)
	end
	-- Turning an action off, moving it, or changing what binds it lets it go. What is
	-- still held then does nothing until it is pressed again.
	local function reset(a)
		for _, b in bindingsOf(a) do
			values[b] = nil
		end
		set(a, zeroOf(a))
	end

	method("InputAction", "GetState", function(a)
		return stateOf(a)
	end)
	for _, name in { "Pressed", "Released", "StateChanged" } do
		host.property("InputAction", name, function(a)
			return event(a, name)
		end)
	end
	-- Fire takes a state of the action's Type, on an enabled action in an enabled
	-- context, and changes nothing when the state is the same.
	local function checked(a, v, who)
		local want = KINDS[a.Type]
		if typeof(v) ~= want then
			error(
				`{who}:Fire() on InputActionType.{a.Type.Name} should be called with a {if want == "boolean" then "bool" else want} state`,
				0
			)
		end
		return v
	end
	-- The deprecated form sets the action itself, until a binding next changes.
	method("InputAction", "Fire", function(a, v)
		-- Without a context it is no action yet, whatever the state.
		if live(a) and a:FindFirstAncestorOfClass("InputContext") then
			checked(a, v, "Action")
			set(a, v)
		end
	end)
	method("InputBinding", "Fire", function(b, v)
		if b.Type ~= Enum.InputBindingType.Scriptable then
			error("InputBinding:Fire() can only be called when Type is Scriptable", 0)
		end
		local a = b.Parent
		if typeof(a) ~= "Instance" or not a:IsA("InputAction") then
			return
		end
		if not live(a) then
			return
		end
		checked(a, v, "InputBinding")
		give(a, b, v)
	end)

	-- Per client: the keys and buttons held, the sticks, the mouse, the fingers and the
	-- GUI buttons pressed, from its UserInputService.
	local worlds, tracked = {}, {}
	local MOUSE = {
		[Enum.UserInputType.MouseButton1] = KeyCode.MouseLeftButton,
		[Enum.UserInputType.MouseButton2] = KeyCode.MouseRightButton,
		[Enum.UserInputType.MouseButton3] = KeyCode.MouseMiddleButton,
	}
	local BUTTONS = {}
	for _, k in MOUSE do
		BUTTONS[k] = true
	end
	local function side(x, y)
		return function(at)
			return math.max(0, at.X * x + at.Y * y)
		end
	end
	-- A stick's four directions are keys of their own, as far down as it is pushed.
	local STICKS, SIDES = {}, {}
	for _, stick in { "Thumbstick1", "Thumbstick2" } do
		local keys = {
			[(KeyCode :: any)[stick .. "Up"]] = side(0, 1),
			[(KeyCode :: any)[stick .. "Down"]] = side(0, -1),
			[(KeyCode :: any)[stick .. "Left"]] = side(-1, 0),
			[(KeyCode :: any)[stick .. "Right"]] = side(1, 0),
		}
		local code = (KeyCode :: any)[stick]
		STICKS[code] = keys
		for k, of in keys do
			SIDES[k] = { stick = code, of = of }
		end
	end
	-- The keys whose values last one frame, by the type of action they move.
	local RATES = {
		[KeyCode.MouseDelta] = T.Direction2D,
		[KeyCode.TouchDelta] = T.Direction2D,
		[KeyCode.TrackpadPan] = T.Direction2D,
		[KeyCode.MouseWheel] = T.Direction1D,
		[KeyCode.TrackpadPinch] = T.Direction1D,
		[KeyCode.TouchPinch] = T.Direction1D,
	}
	local RATED = { KeyCode.TrackpadPan, KeyCode.TrackpadPinch, KeyCode.MouseWheel, KeyCode.MouseDelta, KeyCode.TouchDelta, KeyCode.TouchPinch }
	local TOUCH = { [KeyCode.TouchDelta] = true, [KeyCode.TouchPosition] = true, [KeyCode.TouchPinch] = true }
	local function level(w, key)
		local s = SIDES[key]
		if s then
			return s.of(w.sticks[s.stick] or Vector2.zero)
		end
		return if key ~= NONE and w.down[key] then 1 else 0
	end
	-- A binding's UIButton may name the StarterGui button whose PlayerGui copy the
	-- player pressed.
	local function held(w, ref)
		if typeof(ref) ~= "Instance" then
			return false
		end
		for button in w.buttons do
			if button == ref then
				return true
			end
			local mine, theirs = button:GetFullName():match("PlayerGui%.(.*)$"), ref:GetFullName():match("StarterGui%.(.*)$")
			if mine and mine == theirs then
				return true
			end
		end
		return false
	end
	local function modified(w, b)
		for _, k in { b.PrimaryModifier, b.SecondaryModifier } do
			if k ~= NONE and (BUTTONS[k] or level(w, k) < 0.5) then
				return false
			end
		end
		return b.UIModifier == nil or held(w, b.UIModifier)
	end
	local function clamp(b, v)
		if b.ClampMagnitudeToOne and v.Magnitude > 1 then
			return v.Unit
		end
		return v
	end
	-- The value a hardware binding gives its action now, or nil when it gives none: its
	-- modifiers are not held, or its key does not suit the action's type. A KeyCode
	-- takes the place of the composite directions.
	local function reading(w, b, a)
		if not modified(w, b) then
			return nil
		end
		local kind, key = a.Type, b.KeyCode
		local function axis(plus, minus)
			return level(w, plus) - level(w, minus)
		end
		if kind == T.ViewportPosition then
			return if key == KeyCode.MousePosition then w.mouse elseif TOUCH[key] then w.touch or ZERO[kind] else nil
		elseif kind == T.Bool then
			if b.UIButton and (key == NONE or held(w, b.UIButton)) then
				return held(w, b.UIButton)
			elseif key == KeyCode.TouchPosition then
				return w.touch ~= nil
			elseif key == NONE or STICKS[key] or RATES[key] or key == KeyCode.MousePosition then
				return nil
			elseif SIDES[key] then
				local v = level(w, key)
				return v > b.PressedThreshold or (values[b] == true and v >= b.ReleasedThreshold)
			end
			return w.down[key] == true
		elseif RATES[key] then
			local v = RATES[key] == kind and (w.rates[key] or ZERO[kind])
			if not v then
				return nil
			end
			return if kind == T.Direction2D then v * b.Scale * b.Vector2Scale else v * b.Scale
		elseif kind == T.Direction1D then
			if STICKS[key] or key == KeyCode.MousePosition or key == KeyCode.TouchPosition then
				return nil
			end
			return (if key ~= NONE then level(w, key) else axis(b.Up, b.Down)) * b.Scale
		elseif kind == T.Direction2D then
			if key ~= NONE then
				return if STICKS[key] then clamp(b, w.sticks[key] or Vector2.zero) * b.Scale * b.Vector2Scale else nil
			end
			return clamp(b, Vector2.new(axis(b.Right, b.Left), axis(b.Up, b.Down))) * b.Scale * b.Vector2Scale
		elseif kind == T.Direction3D and key == NONE then
			local v = clamp(b, Vector3.new(axis(b.Right, b.Left), axis(b.Up, b.Down), axis(b.Backward, b.Forward)))
			return v * b.Scale * b.Vector3Scale
		end
		return nil
	end
	-- Whether an input is one a binding follows, and whether it only modifies it.
	local function involves(b, input)
		if input.ui then
			return b.UIButton ~= nil, b.UIModifier ~= nil
		end
		local function is(k)
			return k ~= NONE and (k == input.key or input.sides ~= nil and input.sides[k] ~= nil)
		end
		local key = b.KeyCode
		if is(key) or input.touch and TOUCH[key] then
			return true, false
		end
		return is(b.Up) or is(b.Down) or is(b.Left) or is(b.Right) or is(b.Forward) or is(b.Backward),
			is(b.PrimaryModifier) or is(b.SecondaryModifier)
	end
	local count = 0
	local function serial(kept, o)
		count += 1
		kept[o] = count
		return count
	end
	-- Delivers an input to the live actions of a client, highest Priority first and
	-- among equals the context that came last. A Sink context that takes a press keeps
	-- it from those of a lower Priority. Releases reach every context. A modifier that
	-- is pressed does nothing, and one that is released lets its bindings go.
	local function deliver(w, input)
		local order = {}
		for a, n in w.actions do
			if live(a) and not a:FindFirstAncestorOfClass("StarterGui") and not a:FindFirstAncestorOfClass("StarterPack") then
				local ctx = contextOf(a)
				local at = if ctx then w.contexts[ctx] or serial(w.contexts, ctx) else n
				table.insert(order, { a = a, ctx = ctx, p = if ctx then ctx.Priority else 1000, at = at, n = n })
			end
		end
		table.sort(order, function(x, y)
			if x.p ~= y.p then
				return x.p > y.p
			elseif x.at ~= y.at then
				return x.at > y.at
			end
			return x.n < y.n
		end)
		local sunk
		for _, entry in order do
			if sunk and entry.p < sunk then
				break
			end
			local a = entry.a
			for _, b in bindingsOf(a) do
				local own, modifies = involves(b, input)
				if (own or modifies and input.release) and b.Type == Enum.InputBindingType.Automatic then
					local v = reading(w, b, a)
					give(a, b, if v == nil then zeroOf(a) else v)
					if v ~= nil and not input.release and entry.ctx and entry.ctx.Sink then
						sunk = entry.p
					end
				end
			end
		end
	end
	local function topButton(world, position)
		local player = world:GetService("Players").LocalPlayer
		local gui = player and player:FindFirstChildOfClass("PlayerGui")
		if not gui then
			return nil
		end
		for _, o in gui:GetGuiObjectsAtPosition(position.X, position.Y) do
			if o:IsA("GuiButton") then
				return o
			end
		end
		return nil
	end
	-- What moves in a frame is one value, over the length of the frame. It is back at
	-- rest in the next frame, unless it moves on.
	local busy = {}
	local settle
	local function rate(w, key, by)
		w.rates[key] = by / host.phases.length()
		w.fresh[key] = host.arriving
		busy[w] = true
		host.phases.settle = settle
		deliver(w, { key = key })
	end
	function settle()
		host.phases.settle = nil
		for w in table.clone(busy) do
			host.onClient(host.original(w.world:GetService("Players").LocalPlayer), function()
				local sums = w.sums
				w.sums = {}
				for _, sum in ipairs(sums) do
					-- A finger rests between one frame and the next.
					if TOUCH[sum.key] and w.rates[sum.key] then
						w.rates[sum.key] = nil
						deliver(w, { key = sum.key, release = true })
					end
					rate(w, sum.key, sum.by)
					w.fresh[sum.key] = true
				end
				for _, key in RATED do
					if w.fresh[key] then
						w.fresh[key] = nil
					elseif w.rates[key] then
						w.rates[key] = nil
						deliver(w, { key = key, release = true })
					end
				end
			end)
			if next(w.rates) then
				host.phases.settle = settle
				-- So that there is a next frame.
				env.task.delay(host.phases.length(), function() end)
			else
				busy[w] = nil
			end
		end
	end
	local function move(w, key, by)
		if not host.arriving then
			rate(w, key, by)
			return
		end
		for _, sum in ipairs(w.sums) do
			if sum.key == key then
				sum.by += by
				return
			end
		end
		table.insert(w.sums, { key = key, by = by })
		busy[w] = true
		host.phases.settle = settle
	end
	local function listen(world)
		local w = worlds[world]
		if w then
			return w
		end
		w = {
			world = world,
			actions = {},
			contexts = {},
			down = {},
			sticks = {},
			rates = {},
			fresh = {},
			sums = {},
			buttons = {},
			pressing = {},
			fingers = {},
			mouse = ZERO[T.ViewportPosition],
		}
		worlds[world] = w
		local uis = world:GetService("UserInputService")
		local Type = Enum.UserInputType
		-- A keyboard may send any KeyCode through a VirtualInput; those that name another
		-- device's inputs do nothing from there.
		local function key(data)
			local k = MOUSE[data.UserInputType] or data.KeyCode
			return if k.Value >= 1000 and data.UserInputType == Type.Keyboard then NONE else k
		end
		local function at(data)
			return Vector2.new(data.Position.X, data.Position.Y)
		end
		-- One finger that no interface took gives its position and how far it goes; two
		-- give how far apart they move.
		local function apart()
			local f = w.fingers
			return if #f == 2 then (at(f[1]) - at(f[2])).Magnitude else nil
		end
		local function touched(release)
			local one = w.fingers[1]
			w.touch = if one and #w.fingers == 1 then at(one) + world:GetService("GuiService"):GetGuiInset() else nil
			w.apart = apart()
			deliver(w, { touch = true, release = release or #w.fingers ~= 1 })
		end
		local function began(data, processed)
			local k = key(data)
			-- What an interface or a bound action took is not the actions'.
			if not processed then
				if k ~= NONE then
					w.down[k] = true
					deliver(w, { key = k })
				elseif data.UserInputType == Type.Touch then
					table.insert(w.fingers, data)
					touched()
				end
			end
			if data.UserInputType == Type.MouseButton1 or data.UserInputType == Type.Touch then
				local button = topButton(world, at(data))
				if button then
					w.buttons[button] = true
					table.insert(w.pressing, { input = data, kind = data.UserInputType, button = button })
					deliver(w, { ui = true })
				end
			end
		end
		-- A press ends with its own input, or the earliest one of the same kind when the
		-- end comes as a new object.
		local function unpress(data)
			local found
			for i, p in w.pressing do
				if p.input == data then
					found = i
					break
				end
			end
			if not found then
				for i, p in w.pressing do
					if p.kind == data.UserInputType then
						found = i
						break
					end
				end
			end
			return if found then table.remove(w.pressing, found) else nil
		end
		local function ended(data)
			local k = key(data)
			if k ~= NONE and w.down[k] then
				w.down[k] = nil
				deliver(w, { key = k, release = true })
			end
			local finger = table.find(w.fingers, data)
			if finger then
				table.remove(w.fingers, finger)
				touched(true)
			end
			local press = (data.UserInputType == Type.MouseButton1 or data.UserInputType == Type.Touch) and unpress(data)
			if press then
				w.buttons[press.button] = nil
				deliver(w, { ui = true, release = true })
			end
		end
		local function changed(data)
			if STICKS[data.KeyCode] and data.UserInputType ~= Type.Keyboard then
				w.sticks[data.KeyCode] = at(data)
				deliver(w, { key = data.KeyCode, sides = STICKS[data.KeyCode], release = data.Position.Magnitude == 0 })
			elseif data.UserInputType == Type.MouseMovement then
				w.mouse = at(data) + world:GetService("GuiService"):GetGuiInset()
				deliver(w, { key = KeyCode.MousePosition })
				if data.Delta.Magnitude > 0 then
					move(w, KeyCode.MouseDelta, Vector2.new(data.Delta.X, data.Delta.Y))
				end
			elseif data.UserInputType == Type.Touch and table.find(w.fingers, data) then
				local was = w.apart
				touched()
				if #w.fingers == 1 and data.Delta.Magnitude > 0 then
					move(w, KeyCode.TouchDelta, Vector2.new(data.Delta.X, data.Delta.Y))
				elseif was and w.apart ~= was then
					move(w, KeyCode.TouchPinch, w.apart - was)
				end
			end
		end
		-- Scripts hear an input from UserInputService before the actions do.
		host.onCopy(uis, function()
			rawset(uis.InputBegan, "after", began)
			rawset(uis.InputEnded, "after", ended)
			rawset(uis.InputChanged, "after", changed)
		end)
		return w
	end
	-- The wheel and the trackpad, which UserInputService tells of together.
	function host.pointerMoves(input, wheel, pan, pinch)
		local w = worlds[input:FindFirstAncestorOfClass("DataModel")]
		if not w then
			return
		end
		if pan ~= Vector2.zero then
			rate(w, KeyCode.TrackpadPan, pan)
		end
		if pinch ~= 0 then
			rate(w, KeyCode.TrackpadPinch, pinch)
		end
		if wheel ~= 0 then
			rate(w, KeyCode.MouseWheel, wheel)
		end
	end
	-- Actions in a client's DataModel are tracked as they arrive there, and a context
	-- takes its turn from when it did.
	local function track(o)
		local world = o:FindFirstAncestorOfClass("DataModel")
		world = if world ~= game then world else nil
		if o:IsA("InputContext") then
			if world then
				serial(listen(world).contexts, o)
			end
			return
		end
		reset(o)
		if tracked[o] then
			tracked[o].actions[o] = nil
		end
		tracked[o] = if world then listen(world) else nil
		if world then
			serial(tracked[o].actions, o)
		end
	end
	host.watchChanges(function(o, key)
		if o:IsA("InputBinding") then
			values[o] = nil
			local a = o.Parent
			if a and a:IsA("InputAction") then
				reset(a)
			end
		elseif o:IsA("InputAction") then
			track(o)
		else
			if o:IsA("InputContext") then
				track(o)
			end
			if o:FindFirstChildWhichIsA("InputAction", true) then
				for _, d in o:GetDescendants() do
					if d:IsA("InputAction") or d:IsA("InputContext") then
						track(d)
					end
				end
			end
		end
	end, { Parent = true }, function(class)
		return class == "InputBinding" or class == "InputAction" or class == "InputContext" or "inside"
	end)
	local BINDS = { Type = true, KeyCode = true, PrimaryModifier = true, SecondaryModifier = true, UIButton = true, UIModifier = true }
	for _, k in { "Up", "Down", "Left", "Right", "Forward", "Backward", "PointerIndex" } do
		BINDS[k] = true
	end
	for k in BINDS do
		host.compared[k] = true
	end
	host.watchChanges(function(o, key, same)
		if same then
			return
		elseif o:IsA("InputBinding") then
			local a = o.Parent
			if a and a:IsA("InputAction") then
				reset(a)
			end
		elseif key == "Type" then
			for _, b in bindingsOf(o) do
				values[b] = nil
			end
			states[o] = nil
			tell(o, zeroOf(o))
		elseif o:IsA("InputAction") then
			if not o.Enabled then
				reset(o)
			end
		elseif not o.Enabled then
			for _, d in o:GetDescendants() do
				if d:IsA("InputAction") then
					reset(d)
				end
			end
		end
	end, nil, function(class, key)
		return class == "InputBinding" and BINDS[key]
			or class == "InputAction" and (key == "Type" or key == "Enabled")
			or class == "InputContext" and key == "Enabled"
	end)

	-- PreferredBinding: the first binding for the client's PreferredInput, by the
	-- kind of input it names.
	local function gamepadKey(k)
		return k ~= NONE and (STICKS[k] ~= nil or SIDES[k] ~= nil or k.Name:match("^Button") ~= nil or k.Name:match("^DPad") ~= nil)
	end
	local function suits(b, preferred)
		local keys = { b.KeyCode, b.Up, b.Down, b.Left, b.Right, b.Forward, b.Backward }
		if preferred == Enum.PreferredInput.Touch then
			return b.UIButton ~= nil or b.KeyCode == KeyCode.TouchDelta
		end
		local pad = preferred == Enum.PreferredInput.Gamepad
		for _, k in keys do
			if k ~= NONE and (gamepadKey(k) == true) == pad and k ~= KeyCode.TouchDelta then
				return true
			end
		end
		return false
	end
	local previous = host.default
	host.defaultsFor({ "PreferredBinding" })
	function host.default(obj, k)
		if k == "PreferredBinding" and obj.ClassName == "InputAction" then
			local world = obj:FindFirstAncestorOfClass("DataModel") or game
			local preferred = world:GetService("UserInputService").PreferredInput
			for _, b in bindingsOf(obj) do
				if suits(b, preferred) then
					return b
				end
			end
			return nil
		end
		return previous(obj, k)
	end
	local previousWrite = host.deviceWrite
	host.deviceKeys.PreferredBinding = true
	function host.deviceWrite(o, k, v)
		if k == "PreferredBinding" and o.ClassName == "InputAction" then
			error("Unable to assign property PreferredBinding. Property is read only", 0)
		end
		return previousWrite(o, k, v)
	end
end
