-- The Input Action System. An InputAction holds a state of its Type and fires
-- Pressed, Released and StateChanged when it changes. On a client, its Automatic
-- InputBindings follow that client's keys, mouse, gamepads, touches and GUI
-- buttons through the action's nearest InputContext, or a default one, by Priority
-- and Sink; Scriptable bindings change only through InputBinding:Fire. Bindings are
-- combined as Roblox does not document: a Bool action is pressed while any binding
-- is, and a directional action takes the latest nonzero binding's value.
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
		[T.ViewportPosition] = Vector2.zero,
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
	local states, values, clock = {}, {}, 0
	local function zeroOf(a)
		return ZERO[a.Type]
	end
	local function stateOf(a)
		local s = states[a]
		return if s ~= nil and typeof(s) == typeof(zeroOf(a)) then s else zeroOf(a)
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
	local function isZero(v)
		return v == false or v == 0 or v == Vector2.zero or v == Vector3.zero or v == CFrame.identity
	end
	local function set(a, v)
		if stateOf(a) == v then
			return
		end
		states[a] = v
		if a.Type == T.Bool then
			event(a, if v then "Pressed" else "Released"):fire()
		end
		event(a, "StateChanged"):fire(v)
	end
	-- An action's state from its bindings' latest values.
	local function refresh(a)
		if not live(a) then
			set(a, zeroOf(a))
			return
		end
		local best, at = zeroOf(a), -1
		for _, b in bindingsOf(a) do
			local entry = values[b]
			if entry and typeof(entry.value) == typeof(best) then
				if a.Type == T.Bool then
					if entry.value then
						best = true
					end
				elseif not isZero(entry.value) and entry.at > at then
					best, at = entry.value, entry.at
				end
			end
		end
		set(a, best)
	end
	local function store(b, v)
		clock += 1
		local old = values[b]
		if old and old.value == v then
			return false
		end
		values[b] = { value = v, at = clock }
		return true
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
	-- The deprecated form sets the action itself, until its bindings next change it.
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
		store(b, v)
		refresh(a)
	end)

	-- Per client: the keys and buttons held, the sticks, the mouse and touch deltas
	-- and positions, and the GUI buttons pressed, from its UserInputService.
	local worlds = {}
	local MOUSE = {
		[Enum.UserInputType.MouseButton1] = KeyCode.MouseLeftButton,
		[Enum.UserInputType.MouseButton2] = KeyCode.MouseRightButton,
		[Enum.UserInputType.MouseButton3] = KeyCode.MouseMiddleButton,
	}
	local STICKS = { [KeyCode.Thumbstick1] = true, [KeyCode.Thumbstick2] = true }
	local function down(w, key)
		return key ~= NONE and w.down[key] == true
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
	local function axis(w, plus, minus)
		return (if down(w, plus) then 1 else 0) - (if down(w, minus) then 1 else 0)
	end
	local function clamp(b, v)
		if b.ClampMagnitudeToOne and v.Magnitude > 1 then
			return v.Unit
		end
		return v
	end
	-- The value a hardware binding gives its action now.
	local function reading(w, b, a)
		local kind = a.Type
		if b.PrimaryModifier ~= NONE and not down(w, b.PrimaryModifier) then
			return ZERO[kind]
		elseif b.SecondaryModifier ~= NONE and not down(w, b.SecondaryModifier) then
			return ZERO[kind]
		elseif b.UIModifier and not held(w, b.UIModifier) then
			return ZERO[kind]
		end
		local key = b.KeyCode
		if kind == T.Bool then
			return down(w, key) or held(w, b.UIButton)
		elseif kind == T.Direction1D then
			local v = (if down(w, key) or down(w, b.Up) then 1 else 0) - (if down(w, b.Down) then 1 else 0)
			return math.clamp(v, -1, 1) * b.Scale
		elseif kind == T.Direction2D then
			local v
			if STICKS[key] then
				v = clamp(b, w.sticks[key] or Vector2.zero)
			elseif key == KeyCode.MouseDelta then
				v = w.mouseDelta
			elseif key == KeyCode.TouchDelta then
				v = w.touchDelta
			else
				v = clamp(b, Vector2.new(axis(w, b.Right, b.Left), axis(w, b.Up, b.Down)))
			end
			return v * b.Scale * b.Vector2Scale
		elseif kind == T.Direction3D then
			local v = clamp(b, Vector3.new(axis(w, b.Right, b.Left), axis(w, b.Up, b.Down), axis(w, b.Backward, b.Forward)))
			return v * b.Scale * b.Vector3Scale
		elseif kind == T.ViewportPosition then
			return if key == KeyCode.MousePosition then w.mouse else ZERO[kind]
		end
		return ZERO[kind]
	end
	local function involves(b, input)
		if input.ui then
			return b.UIButton ~= nil or b.UIModifier ~= nil
		end
		local key = input.key
		return b.KeyCode == key
			or b.PrimaryModifier == key
			or b.SecondaryModifier == key
			or b.Up == key
			or b.Down == key
			or b.Left == key
			or b.Right == key
			or b.Forward == key
			or b.Backward == key
	end
	-- Delivers an input to the live actions of a client, highest Priority first; a
	-- Sink context that has a binding for the input keeps it from lower contexts.
	-- Releases reach every context, so nothing stays held.
	local function deliver(w, input)
		local byPriority, order = {}, {}
		for a in w.actions do
			if not a.Parent or a:FindFirstAncestorOfClass("DataModel") ~= w.world then
				w.actions[a] = nil
			elseif live(a) then
				local ctx = contextOf(a)
				local p = if ctx then ctx.Priority else 1000
				if not byPriority[p] then
					byPriority[p] = {}
					table.insert(order, p)
				end
				table.insert(byPriority[p], a)
			end
		end
		table.sort(order, function(x, y)
			return x > y
		end)
		for _, p in order do
			local sunk = false
			for _, a in byPriority[p] do
				local touched = false
				for _, b in bindingsOf(a) do
					if b.Type == Enum.InputBindingType.Automatic and involves(b, input) then
						store(b, reading(w, b, a))
						touched = true
					end
				end
				if touched then
					refresh(a)
					local ctx = contextOf(a)
					sunk = sunk or (ctx ~= nil and ctx.Sink)
				end
			end
			if sunk and not input.release then
				break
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
	local function listen(world)
		local w = worlds[world]
		if w then
			return w
		end
		w = {
			world = world,
			actions = {},
			down = {},
			sticks = {},
			buttons = {},
			pressing = {},
			mouse = Vector2.zero,
			mouseDelta = Vector2.zero,
			touchDelta = Vector2.zero,
		}
		worlds[world] = w
		local uis = world:GetService("UserInputService")
		local function typing()
			local ok, box = pcall(uis.GetFocusedTextBox, uis)
			return ok and box ~= nil
		end
		local function key(data)
			return MOUSE[data.UserInputType] or data.KeyCode
		end
		local function began(data)
			local k = key(data)
			if data.UserInputType == Enum.UserInputType.Keyboard and typing() then
				return
			end
			if k ~= NONE then
				w.down[k] = true
				deliver(w, { key = k })
			end
			if data.UserInputType == Enum.UserInputType.MouseButton1 or data.UserInputType == Enum.UserInputType.Touch then
				local button = topButton(world, Vector2.new(data.Position.X, data.Position.Y))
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
			local press = (data.UserInputType == Enum.UserInputType.MouseButton1 or data.UserInputType == Enum.UserInputType.Touch)
				and unpress(data)
			if press then
				w.buttons[press.button] = nil
				deliver(w, { ui = true, release = true })
			end
		end
		-- Deltas last one frame.
		local function pulse(field, keyName, delta)
			w[field] = delta
			deliver(w, { key = keyName })
			env.task.delay(0, function()
				if w[field] == delta then
					w[field] = Vector2.zero
					deliver(w, { key = keyName, release = true })
				end
			end)
		end
		local function changed(data)
			if STICKS[data.KeyCode] then
				w.sticks[data.KeyCode] = Vector2.new(data.Position.X, data.Position.Y)
				deliver(w, { key = data.KeyCode, release = data.Position.Magnitude == 0 })
			elseif data.UserInputType == Enum.UserInputType.MouseMovement then
				local top = world:GetService("GuiService"):GetGuiInset()
				w.mouse = Vector2.new(data.Position.X, data.Position.Y) + top
				deliver(w, { key = KeyCode.MousePosition })
				if data.Delta.Magnitude > 0 then
					pulse("mouseDelta", KeyCode.MouseDelta, Vector2.new(data.Delta.X, data.Delta.Y))
				end
			elseif data.UserInputType == Enum.UserInputType.Touch and data.Delta.Magnitude > 0 then
				pulse("touchDelta", KeyCode.TouchDelta, Vector2.new(data.Delta.X, data.Delta.Y))
			end
		end
		host.onCopy(uis, function()
			uis.InputBegan:Connect(began)
			uis.InputEnded:Connect(ended)
			uis.InputChanged:Connect(changed)
		end)
		return w
	end
	-- Actions in a client's DataModel are tracked as they arrive there.
	local function track(a)
		local world = a:FindFirstAncestorOfClass("DataModel")
		if world and world ~= game then
			listen(world).actions[a] = true
		end
	end
	host.watchChanges(function(o, key)
		if key == "Parent" then
			if o:IsA("InputAction") then
				track(o)
			elseif o:FindFirstChildWhichIsA("InputAction", true) then
				for _, d in o:GetDescendants() do
					if d:IsA("InputAction") then
						track(d)
					end
				end
			end
		elseif key == "Enabled" and (o:IsA("InputAction") or o:IsA("InputContext")) then
			-- Disabling resets the state, firing the final release; enabling starts from rest.
			local list = if o:IsA("InputAction") then { o } else {}
			if o:IsA("InputContext") then
				for _, d in o:GetDescendants() do
					if d:IsA("InputAction") then
						table.insert(list, d)
					end
				end
			end
			for _, a in list do
				if not live(a) then
					for _, b in bindingsOf(a) do
						values[b] = nil
					end
				end
				refresh(a)
			end
		end
	end, { Parent = true, Enabled = true })

	-- PreferredBinding: the first binding for the client's PreferredInput, by the
	-- kind of input it names.
	local function gamepadKey(k)
		return k ~= NONE and (STICKS[k] or k.Name:match("^Button") ~= nil or k.Name:match("^DPad") ~= nil)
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
