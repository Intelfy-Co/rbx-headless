-- The mouse and fingers on a client's GUI, and the InputObjects that tell of them.
-- Which events fire, in what order and with what, was recorded in Studio with its
-- VirtualInput on 2026-12-25 (tests/studio/clicks.luau and gestures.luau).
return function(host, env, parts)
	local headless, mouseEvent = parts.headless, parts.mouseEvent
	local method = host.method
	local derive, expect = host.derivedProps.derive, host.derivedProps.expect
	local Type, State, Look = Enum.UserInputType, Enum.UserInputState, Enum.GuiState
	local NO_KEY = Enum.KeyCode:FromValue(0)

	-- What each client's mouse is over and holds, and its InputObjects.
	local clients = {}
	local function of(input)
		local s = clients[input]
		if not s then
			s = { objects = {}, over = {}, hover = {}, wheel = {}, held = {}, target = {}, tapped = {}, keys = {} }
			clients[input] = s
		end
		return s
	end

	---- InputObjects
	-- A client has one InputObject for the mouse's movement, one for its wheel, one for
	-- each button and one for each key, which change as they are used; a finger has one
	-- from its touch to its lift. They have no parent, and a script's writes to their
	-- properties are dropped without an error.
	local info = host.byObject()
	local none = { Delta = Vector3.zero, KeyCode = NO_KEY, Position = Vector3.zero, UserInputState = State.None, UserInputType = Type.None }
	local props = {}
	for key in none do
		props[key] = {
			function(o)
				return (info[o] or none)[key]
			end,
			function()
				return true
			end,
		}
	end
	derive("InputObject", props)
	local MODIFIERS = {
		[Enum.ModifierKey.Shift] = { Enum.KeyCode.LeftShift, Enum.KeyCode.RightShift },
		[Enum.ModifierKey.Ctrl] = { Enum.KeyCode.LeftControl, Enum.KeyCode.RightControl },
		[Enum.ModifierKey.Alt] = { Enum.KeyCode.LeftAlt, Enum.KeyCode.RightAlt },
		[Enum.ModifierKey.Meta] = { Enum.KeyCode.LeftMeta, Enum.KeyCode.RightMeta, Enum.KeyCode.LeftSuper, Enum.KeyCode.RightSuper },
	}
	method("InputObject", "IsModifierKeyDown", function(o, modifier)
		if type(modifier) == "string" then
			modifier = Enum.ModifierKey:FromName(modifier)
		end
		local keys = MODIFIERS[modifier] or error(`Unable to cast {typeof(modifier)} to ModifierKey`, 2)
		local input = (info[o] or none).input
		for _, held in if input then parts.inputs(input).keys else {} do
			if table.find(keys, held.KeyCode) then
				return true
			end
		end
		return false
	end)
	local MOUSE_ORDER, TOUCH_ORDER = { "Delta", "Position", "UserInputState" }, { "Position", "UserInputState", "Delta" }
	local function change(o, data)
		local mine, changed = info[o], {}
		for _, key in if mine.UserInputType == Type.Touch then TOUCH_ORDER else MOUSE_ORDER do
			if data[key] ~= nil and data[key] ~= mine[key] then
				mine[key] = data[key]
				table.insert(changed, key)
			end
		end
		for _, key in changed do
			host.propertyChanged(o, key)
		end
	end
	local FRESH = { [Type.Touch] = true, [Type.Accelerometer] = true, [Type.Gyro] = true }
	-- The InputObject of an input, with what is new about it.
	function host.inputObject(input, data)
		local kind, own = data.UserInputType, if input then of(input).objects else nil
		local id = if data.KeyCode == nil or data.KeyCode == NO_KEY then kind else `{kind.Name} {data.KeyCode.Name}`
		local o = own and not FRESH[kind] and own[id]
		if o then
			change(o, data)
			return o
		end
		o = Instance.new("InputObject")
		local mine = table.clone(none)
		for key, value in data do
			mine[key] = value
		end
		mine.input = input
		host.keep(info, o, mine)
		if own and not FRESH[kind] then
			own[id] = o
		end
		return o
	end
	-- A mouse button's InputObject. Its Delta is how far the mouse is from where the
	-- button last went down or up.
	function host.mouseButton(input, kind, state)
		local at = headless.mouseLocation or Vector2.zero
		local o, inset = of(input).objects[kind], host.guiInset(input)
		local last = if o then o.Position else Vector3.new(-inset.X, -inset.Y, 0)
		local position = Vector3.new(at.X, at.Y, 0)
		return host.inputObject(input, { UserInputType = kind, UserInputState = state, Position = position, Delta = position - last })
	end
	-- A key's Position is the mouse's or the last finger's, counted from the corner of
	-- the whole screen.
	function host.keyPosition(input)
		-- The mouse is nowhere until it first moves, as in Studio.
		if host.unpointed() then
			return Vector3.zero
		end
		local at = host.pointed() + host.guiInset(input) + host.safeArea().Min
		return Vector3.new(at.X, at.Y, 0)
	end

	---- What is under a pointer
	-- An object that is not Interactable, or is in one that is not, takes no input and
	-- lets it through.
	local function usable(o)
		while o and not o:IsA("LayerCollector") do
			if o:IsA("GuiObject") and o.Interactable == false then
				return false
			end
			o = o.Parent
		end
		return true
	end
	local function under(input, at)
		local player = input.Parent:GetService("Players").LocalPlayer
		local gui = player and player:FindFirstChildOfClass("PlayerGui")
		local list = {}
		for _, o in if gui then parts.objectsAt(gui, at.X // 1, at.Y // 1) else {} do
			if usable(o) then
				table.insert(list, o)
			end
		end
		return list
	end
	local function takes(o)
		return o:IsA("GuiButton") or o:IsA("TextBox")
	end
	-- An Active object anywhere under the pointer makes input processed, as does a
	-- button or TextBox for a press. InputSink makes no difference in Studio.
	local function sunk(list, moving)
		for _, o in list do
			if o.Active or (not moving and takes(o)) then
				return true
			end
		end
		return false
	end
	-- The objects a press reaches: from the top down to the first button or TextBox, or
	-- for a finger to the first Active object.
	local function reached(list, touch)
		local out = {}
		for _, o in list do
			table.insert(out, o)
			if if touch then o.Active else takes(o) then
				break
			end
		end
		return out
	end
	local function buttonOf(took)
		for _, o in took do
			if o:IsA("GuiButton") then
				return o
			end
		end
		return nil
	end
	-- A pointer's events count pixels from the top of the screen.
	local function pointOf(input, at)
		return at.X // 1, (at.Y + host.guiInset(input).Y) // 1
	end
	local function fire(o, name, ...)
		if not host.isDestroyed(o) then
			host.event(o, name):fire(...)
		end
	end
	function host.guiUnderMouse(input, at, moving)
		at = at or headless.mouseLocation or Vector2.zero
		local list = under(input, at)
		return list, buttonOf(reached(list)), sunk(list, moving), at.X // 1, at.Y // 1
	end

	---- GuiState
	-- Input leaves each object Idle, Hover or Press, and an object that is not
	-- interactable is NonInteractable, and Idle once it is again.
	local looks = host.byObject()
	local function lookOf(o)
		return if not usable(o) then Look.NonInteractable else looks[o] or Look.Idle
	end
	local function announce(o)
		host.event(o, "GuiState"):fire()
		host.event(o, "Changed"):fire("GuiState")
		host.noteChange(o, "GuiState")
	end
	local function look(o, want)
		if host.isDestroyed(o) or (looks[o] or Look.Idle) == want or not usable(o) then
			return
		end
		host.keep(looks, o, want)
		announce(o)
	end
	local changing = {}
	derive("GuiObject", {
		GuiState = { lookOf },
		InputSink = {
			function(o)
				local ok, v = pcall(host.rawGet, o, "InputSink")
				return if ok then v elseif takes(o) then Enum.InputSink.Activate else Enum.InputSink.None
			end,
			function(o, v)
				if typeof(v) ~= "EnumItem" or v.EnumType ~= Enum.InputSink then
					local item = if type(v) == "string" then Enum.InputSink:FromName(v)
						elseif type(v) == "number" then Enum.InputSink:FromValue(v)
						else nil
					if not item then
						error(`Unable to assign property InputSink. Invalid value {tostring(v)} for enum InputSink`, 0)
					end
					o.InputSink = item
					return true
				end
				return nil
			end,
		},
		Interactable = {
			host.derivedProps.stored("Interactable", true),
			function(o, v)
				expect("Interactable", "boolean", v)
				changing[o] = lookOf(o)
			end,
		},
	})
	local function settle(o)
		local was = changing[o]
		changing[o] = nil
		if was ~= nil then
			if looks[o] and not usable(o) then
				host.keep(looks, o, nil)
			end
			if lookOf(o) ~= was then
				announce(o)
			end
		end
	end
	host.beforeReport.Interactable = settle
	local afterInteractable, afterVisible, afterEnabled = host.afterWrite.Interactable, host.afterWrite.Visible, host.afterWrite.Enabled
	function host.afterWrite.Interactable(o, ...)
		if afterInteractable then
			afterInteractable(o, ...)
		end
		settle(o)
	end
	-- An object that is hidden is Idle at once, though the mouse only leaves it when it
	-- next moves.
	function host.afterWrite.Visible(o, v, ...)
		if afterVisible then
			afterVisible(o, v, ...)
		end
		if v == false and looks[o] then
			look(o, Look.Idle)
		end
	end
	-- The mouse forgets the objects of a ScreenGui that is turned off, after one last
	-- MouseMoved, and they keep their GuiState.
	function host.afterWrite.Enabled(o, v, ...)
		if afterEnabled then
			afterEnabled(o, v, ...)
		end
		if v == false and next(clients) and o:IsA("LayerCollector") then
			for input, s in clients do
				local over = {}
				for _, inside in s.over do
					if not host.isDestroyed(inside) and inside:IsDescendantOf(o) then
						s.hover[inside] = nil
						fire(inside, "MouseMoved", pointOf(input, headless.mouseLocation or Vector2.zero))
					else
						table.insert(over, inside)
					end
				end
				s.over = over
			end
		end
	end

	---- The mouse
	local BUTTONS = {
		[Type.MouseButton1] = { down = "MouseButton1Down", up = "MouseButton1Up", click = "MouseButton1Click" },
		[Type.MouseButton2] = { down = "MouseButton2Down", up = "MouseButton2Up", click = "MouseButton2Click" },
	}
	-- Activated counts the clicks of a button that came within half a second of each other.
	local clicks = host.byObject()
	local function activated(button, data)
		if host.isDestroyed(button) then
			return
		end
		local last, now = clicks[button], env.time()
		local count = if last and now - last.at < 0.5 - 1e-6 then last.count + 1 else 0
		host.keep(clicks, button, { at = now, count = count })
		if button.Active then
			fire(button, "Activated", data, count)
		end
	end
	-- Drops from a list what a finger or the mouse no longer reaches, telling each.
	local function left(input, list, over, data, x, y, begun)
		local now = {}
		for _, o in list do
			now[o] = true
		end
		for _, o in over do
			if not now[o] then
				fire(o, "MouseLeave", x, y)
				if not begun or begun[o] then
					fire(o, "InputEnded", data)
				end
				look(o, Look.Idle)
			end
		end
	end
	local function press(input, data, at)
		local s, kind = of(input), data.UserInputType
		local list, names, primary = under(input, at), BUTTONS[kind], kind == Type.MouseButton1
		local took, x, y = reached(list), pointOf(input, at)
		local top, button = took[#took], buttonOf(took)
		local box = if primary and top and top:IsA("TextBox") then top else nil
		local drags = primary and host.guiDrag.target(input, at)
		if primary then
			host.focusLeaves(input, box, data)
		end
		-- A press on a button inside a Draggable object only drags that object.
		if drags and button and button:IsDescendantOf(drags) then
			button = nil
		end
		if button and names then
			fire(button, names.down, x, y)
		end
		if drags then
			host.guiDrag.press(input, drags, at.X // 1, at.Y // 1)
		end
		if box then
			host.focusAt(input, box, at)
		end
		for _, o in took do
			fire(o, "InputBegan", data)
			look(o, Look.Press)
		end
		s.held[kind], s.target[kind] = took, button
		return sunk(list)
	end
	local function lift(input, data, at)
		local s, kind = of(input), data.UserInputType
		local list, names, primary = under(input, at), BUTTONS[kind], kind == Type.MouseButton1
		local took, x, y = reached(list), pointOf(input, at)
		local button, was, held = buttonOf(took), s.target[kind], s.held[kind]
		s.target[kind], s.held[kind] = nil, nil
		if primary and host.guiDrag.release(input, at.X // 1, at.Y // 1) then
			was = nil
		end
		if button and names then
			-- Lifting either mouse button ends the press of both.
			local clicked = was == button and looks[button] == Look.Press
			if clicked then
				fire(button, names.click)
				if not primary then
					fire(button, "SecondaryActivated", data)
				end
			end
			fire(button, names.up, x, y)
			if clicked and primary then
				activated(button, data)
			end
		end
		if primary and held and #held > 0 then
			host.focusLifted(input, held[#held])
		end
		if held and #held > 0 then
			for _, o in held do
				fire(o, "InputEnded", data)
				if s.hover[o] or table.find(list, o) then
					look(o, Look.Hover)
				end
			end
		else
			for _, o in took do
				fire(o, "InputEnded", data)
				look(o, Look.Idle)
			end
		end
		return sunk(list)
	end
	-- A mouse button on the GUI. Returns whether the GUI processed it.
	function host.guiClick(input, data, down, at)
		at = at or headless.mouseLocation or Vector2.zero
		return if down then press(input, data, at) else lift(input, data, at)
	end
	local function hoverAt(input, data, at)
		local s = of(input)
		local list, x, y = under(input, at), pointOf(input, at)
		local old, over = s.hover, s.over
		s.hover, s.over = {}, list
		for _, o in list do
			s.hover[o] = true
			fire(o, "MouseMoved", x, y)
		end
		for _, o in list do
			if old[o] then
				fire(o, "InputChanged", data)
			end
		end
		left(input, list, over, data, x, y)
		for _, o in list do
			if not old[o] then
				fire(o, "MouseEnter", x, y)
				fire(o, "InputBegan", data)
				local held = false
				for _, took in s.held do
					held = held or table.find(took, o) ~= nil
				end
				look(o, if held then Look.Press else Look.Hover)
			end
		end
		return sunk(list, true)
	end
	-- Moves the mouse to a position on the player's client, for its GUI and its
	-- UserInputService. A locked cursor stays where it is and reports the movement as
	-- its delta, which GetMouseDelta returns for that frame; a free cursor's delta is
	-- zero, as GetMouseDelta documents. Under LockCenter, the movement counts from where
	-- the mouse was before the lock.
	local centred = {}
	function headless.moveMouse(player, position)
		assert(typeof(position) == "Vector2", "Expected a Vector2 position")
		local world = headless.clientGame(player)
		local input = world:GetService("UserInputService")
		local from = headless.mouseLocation or Vector2.zero
		host.active(player)
		host.onClient(player, function()
			host.interacted(input, false)
		end)
		host.mouseLeaves(player, world, headless.mouseLocation)
		if input.MouseBehavior ~= Enum.MouseBehavior.Default then
			host.mouseDelta(player, input, position - (centred[input] or from))
			return
		end
		headless.mouseLocation = position
		host.onClient(player, function()
			host.guiDrag.move(input, position.X // 1, position.Y // 1)
			local data = host.inputObject(input, {
				UserInputType = Type.MouseMovement,
				UserInputState = State.Change,
				Position = Vector3.new(position.X, position.Y, 0),
				Delta = Vector3.zero,
			})
			local sunk = hoverAt(input, data, position)
			input.InputChanged:fire(data, sunk or host.boundInput(input, data, State.Change))
			mouseEvent(player, "Move")
		end)
	end
	-- LockCenter takes the mouse to the middle of the screen, with a movement of its own,
	-- and it is there when the lock ends.
	function host.mouseLocks(input, mode)
		local center = mode == Enum.MouseBehavior.LockCenter
		if center == (centred[input] ~= nil) or not input.MouseEnabled then
			return
		end
		centred[input] = if center then headless.mouseLocation or Vector2.zero else nil
		local world = input:FindFirstAncestorOfClass("DataModel")
		local player = world and world ~= game and host.original(world:GetService("Players").LocalPlayer)
		if player then
			host.nextInput(player, input, function()
				if center then
					local areas = host.screenAreas()
					headless.mouseLocation = areas[Enum.ScreenInsets.None].Max / 2 - areas[Enum.ScreenInsets.CoreUISafeInsets].Min
				end
				host.mouseDelta(player, input, Vector2.zero)
			end)
		end
	end
	-- A locked cursor's movement.
	function host.mouseDelta(player, input, delta)
		headless.mouseDelta = delta
		env.task.delay(0, function()
			if headless.mouseDelta == delta then
				headless.mouseDelta = Vector2.zero
			end
		end)
		local at = headless.mouseLocation or Vector2.zero
		host.onClient(player, function()
			input.InputChanged:fire(host.inputObject(input, {
				UserInputType = Type.MouseMovement,
				UserInputState = State.Change,
				Position = Vector3.new(at.X, at.Y, 0),
				Delta = Vector3.new(delta.X, delta.Y, 0),
			}), false)
			mouseEvent(player, "Move")
		end)
	end
	-- A turn of the wheel on the GUI and UserInputService. Its InputObject begins on an
	-- object with the first turn over it and ends with the first that is not.
	local function turn(input, delta)
		local s, at = of(input), headless.mouseLocation or Vector2.zero
		local list, x, y = under(input, at), pointOf(input, at)
		local processed = sunk(list, true)
		for _, o in list do
			for _ = 1, math.ceil(math.abs(delta)) do
				fire(o, if delta > 0 then "MouseWheelForward" else "MouseWheelBackward", x, y)
			end
		end
		local data = host.inputObject(input, {
			UserInputType = Type.MouseWheel,
			UserInputState = State.Change,
			Position = Vector3.new(at.X, at.Y, delta),
			Delta = Vector3.zero,
		})
		local old = s.wheel
		s.wheel = list
		for _, o in list do
			if table.find(old, o) then
				fire(o, "InputChanged", data)
			end
		end
		for _, o in old do
			if not table.find(list, o) then
				fire(o, "InputEnded", data)
				look(o, Look.Idle)
			end
		end
		for _, o in list do
			if not table.find(old, o) then
				fire(o, "InputBegan", data)
			end
		end
		if host.wheelScroll(list, delta) then
			processed = true
		end
		input.InputChanged:fire(data, processed)
		return processed
	end
	-- Turns the mouse wheel on the player's client: a positive delta scrolls forward.
	function headless.wheel(player, delta)
		assert(type(delta) == "number" and delta ~= 0, "Expected a nonzero wheel delta")
		local input = headless.clientGame(player):GetService("UserInputService")
		host.active(player)
		host.onClient(player, function()
			host.interacted(input, false)
			local processed = turn(input, delta)
			host.pointerMoves(input, delta, Vector2.zero, 0)
			input.PointerAction:fire(delta, Vector2.zero, 0, processed)
			mouseEvent(player, if delta > 0 then "WheelForward" else "WheelBackward")
		end)
	end
	-- A trackpad gesture on the player's client: a pan in pixels and a pinch delta. It
	-- also turns the wheel, by a pan's pixels down over 2.5 or by a pinch's delta, and
	-- over an Active object PointerAction tells a pan's two directions apart. Touch
	-- gestures go through headless.gesture instead.
	function headless.trackpad(player, pan, pinch, wheel)
		pan, pinch = pan or Vector2.zero, pinch or 0
		assert(typeof(pan) == "Vector2" and type(pinch) == "number", "Expected a Vector2 pan and a number pinch")
		local input = headless.clientGame(player):GetService("UserInputService")
		host.active(player)
		host.onClient(player, function()
			-- A VirtualInput's action may hold more than one, which make one event.
			if wheel and (if wheel ~= 0 then 1 else 0) + (if pan ~= Vector2.zero then 1 else 0) + (if pinch ~= 0 then 1 else 0) > 1 then
				local all = wheel + pan.Y / 2.5 + pinch
				local processed = all ~= 0 and turn(input, all)
				host.pointerMoves(input, wheel, pan, pinch)
				input.PointerAction:fire(wheel, pan, pinch, processed)
				return
			end
			if pan ~= Vector2.zero then
				local processed = select(3, host.guiUnderMouse(input, nil, true))
				if pan.Y ~= 0 then
					turn(input, pan.Y / 2.5)
				end
				host.pointerMoves(input, 0, pan, 0)
				if processed and pan.X ~= 0 and pan.Y ~= 0 then
					input.PointerAction:fire(0, Vector2.new(pan.X, 0), 0, false)
					pan = Vector2.new(0, pan.Y)
				end
				input.PointerAction:fire(0, pan, 0, processed and pan.Y ~= 0)
			end
			if pinch ~= 0 then
				local processed = turn(input, pinch)
				host.pointerMoves(input, 0, Vector2.zero, pinch)
				input.PointerAction:fire(0, Vector2.zero, pinch, processed)
			end
		end)
	end

	---- Fingers
	-- What a script has read a gesture's event of. A gesture counts as processed when an
	-- Active object is under it and some GuiObject in that ScreenGui has heard of any
	-- gesture; a TouchTap needs the Active object alone.
	local listened = host.byObject()
	for _, key in { "TouchTap", "TouchLongPress", "TouchPan", "TouchPinch", "TouchRotate", "TouchSwipe" } do
		host.property("GuiObject", key, function(o)
			if not listened[o] then
				host.keep(listened, o, true)
			end
			return host.event(o, key)
		end)
	end
	local function heard(o)
		local screen = not host.isDestroyed(o) and o:FindFirstAncestorOfClass("ScreenGui")
		for _, other in if screen then screen:GetDescendants() else {} do
			if listened[other] then
				return true
			end
		end
		return false
	end
	local function touchClient(player)
		local input = headless.clientGame(player):GetService("UserInputService")
		assert(input.TouchEnabled, "Touch input needs a client whose UserInputService.TouchEnabled is true")
		return input
	end
	-- The objects that hear a finger: down to the first Active object or ScrollingFrame.
	local function hearing(list)
		local set = {}
		for _, o in list do
			set[o] = true
			if o.Active or (o:IsA("ScrollingFrame") and o.ScrollingEnabled) then
				break
			end
		end
		return set
	end
	local function setOf(list)
		local set = {}
		for _, o in list do
			set[o] = true
		end
		return set
	end
	local function firstActive(list)
		for _, o in list do
			if o.Active then
				return o
			end
		end
		return nil
	end
	-- Where the player's Mouse is: the mouse, or the last finger since it moved. The
	-- Mouse hears fingers as button 1, but no press or lift over what takes one. Then
	-- actions bound to touches hear of what no GUI took.
	local byFinger, mouseThen
	function host.pointed()
		local mouse = headless.mouseLocation
		return if byFinger and mouse == mouseThen then byFinger else mouse or Vector2.zero
	end
	function host.unpointed()
		return headless.mouseLocation == nil and byFinger == nil
	end
	local function touchesMouse(finger, at, name)
		byFinger, mouseThen = at, headless.mouseLocation
		if name then
			mouseEvent(finger.player, name)
		end
	end
	local function bound(input, finger, state, processed)
		local took = not processed and host.boundInput(input, finger.data, state)
		finger.bound = finger.bound or took
		return processed or took
	end
	local function touchDown(input, finger, at)
		local list, x, y = under(input, at), pointOf(input, at)
		local took = reached(list, true)
		local button, drags = buttonOf(took), host.guiDrag.target(input, at)
		if drags and button and button:IsDescendantOf(drags) then
			button = nil
		end
		finger.at, finger.start, finger.from = at, at, env.time()
		finger.over, finger.took, finger.button = list, hearing(list), button
		finger.box = took[#took]
		finger.sink = firstActive(list)
		finger.first = finger.sink
		finger.data = host.inputObject(input, {
			UserInputType = Type.Touch,
			UserInputState = State.Begin,
			Position = Vector3.new(at.X, at.Y, 0),
			Delta = Vector3.zero,
		})
		finger.origin = setOf(list)
		local held = not finger.told and host.touchScroll.down(input, finger, at, list)
		-- An inactive button takes a mouse but not a finger.
		local processed = held or finger.sink ~= nil
		finger.kept, finger.second = not held, not processed
		if button then
			of(input).tapped[button] = true
			fire(button, "MouseButton1Down", x, y)
		end
		if drags then
			host.guiDrag.press(input, drags, at.X // 1, at.Y // 1)
		end
		for _, o in list do
			fire(o, "MouseEnter", x, y)
			if finger.took[o] then
				fire(o, "InputBegan", finger.data)
				look(o, Look.Press)
			end
		end
		touchesMouse(finger, at, not sunk(list) and "Button1Down")
		processed = bound(input, finger, State.Begin, processed)
		input.InputBegan:fire(finger.data, processed)
		input.TouchStarted:fire(finger.data, processed)
		return list
	end
	local function touchMove(input, finger, at)
		local list, x, y = under(input, at), pointOf(input, at)
		local from, data = finger.at, finger.data
		finger.at, finger.sink = at, firstActive(list)
		change(data, {
			Position = Vector3.new(at.X, at.Y, 0),
			UserInputState = State.Change,
			Delta = Vector3.new(at.X - from.X, at.Y - from.Y, 0),
		})
		host.guiDrag.move(input, at.X // 1, at.Y // 1)
		for _, o in list do
			fire(o, "MouseMoved", x, y)
		end
		-- What a frame scrolls by is not told to the objects under the finger.
		finger.scrolling = host.touchScroll.scrolling(input, finger)
		if finger.scrolling then
			finger.scrolled = true
			host.touchScroll.move(input, finger, at)
			touchesMouse(finger, at, "Move")
			input.InputChanged:fire(data, true)
			input.TouchMoved:fire(data, true)
			return
		end
		local took, was, over = hearing(list), finger.took, finger.over
		local old = setOf(over)
		for o in finger.passed or {} do
			took[o] = true
		end
		finger.over, finger.took = list, took
		for _, o in list do
			if old[o] and took[o] then
				fire(o, "InputChanged", data)
			end
		end
		local held, between = host.touchScroll.move(input, finger, at)
		for _, o in between or {} do
			finger.passed = finger.passed or {}
			finger.passed[o], took[o] = true, true
			fire(o, "InputChanged", data)
		end
		-- A finger that touched down over a frame is its once nothing else keeps it.
		if finger.kept and not finger.told then
			for _, o in list do
				if o:IsA("ScrollingFrame") and took[o] and finger.origin[o] and o.ScrollingEnabled then
					-- One that came second waits for the first to go, and for one move.
					if finger.second and host.touchScroll.free(o) then
						finger.second = nil
					elseif host.touchScroll.meet(input, finger, at, o) then
						finger.kept, held = false, true
					end
					break
				end
			end
		end
		left(input, list, over, data, x, y, was)
		for _, o in list do
			if not old[o] then
				fire(o, "MouseEnter", x, y)
				if took[o] then
					fire(o, "InputBegan", data)
				end
			end
		end
		touchesMouse(finger, at, "Move")
		local processed = bound(input, finger, State.Change, held or finger.sink ~= nil)
		input.InputChanged:fire(data, processed)
		input.TouchMoved:fire(data, processed)
	end
	local function touchUp(input, finger, at)
		local list, x, y = under(input, at), pointOf(input, at)
		local took = reached(list, true)
		local button, data = buttonOf(took), finger.data
		change(data, { Position = Vector3.new(at.X, at.Y, 0), UserInputState = State.End, Delta = Vector3.zero })
		if host.guiDrag.release(input, at.X // 1, at.Y // 1) then
			finger.button = nil
		end
		if button then
			fire(button, "MouseButton1Up", x, y)
			-- The first of a button's fingers to lift clicks it, and one that has scrolled
			-- does not.
			local tapped = of(input).tapped
			if finger.button == button and tapped[button] and not finger.scrolled then
				if not finger.pressed then
					activated(button, data)
				end
				fire(button, "MouseButton1Click")
			end
			tapped[button] = nil
		end
		-- A tap focuses a TextBox, and one elsewhere takes the focus away.
		local box = took[#took]
		if (at - finger.start).Magnitude < 5 then
			box = if box and box == finger.box and box:IsA("TextBox") then box else nil
			host.focusLeaves(input, box, data)
			if box then
				host.focusAt(input, box, at)
			end
		end
		for _, o in finger.over do
			fire(o, "MouseLeave", x, y)
			if finger.took[o] then
				fire(o, "InputEnded", data)
			end
			look(o, Look.Idle)
		end
		local processed = finger.scrolling or host.touchScroll.swallowed(input, finger) or firstActive(list) ~= nil
		touchesMouse(finger, at, not sunk(list) and "Button1Up")
		processed = bound(input, finger, State.End, processed)
		input.InputEnded:fire(data, processed)
		input.TouchEnded:fire(data, processed)
	end

	---- Gestures
	-- A speed is the sum of the last nine moves over the time from the first of them to
	-- the last. A move within 16 ms of the one before takes its place.
	local function sample(list, value)
		local now, last = env.time(), list[#list]
		if last and now - last.at < 0.016 then
			last.at, last.value = now, value
			return
		end
		table.insert(list, { at = now, value = value })
		if #list > 9 then
			table.remove(list, 1)
		end
	end
	local function speed(list, zero)
		local total = zero
		for _, s in list do
			total += s.value
		end
		return if #list < 2 then zero else total / (list[#list].at - list[1].at)
	end
	-- How far fingers go before they pan or pinch, how far they turn before they rotate,
	-- the speed of a swipe, and what a tap and a long press may be.
	local START, TURN, SWIPE, TAP, TAP_TIME, WORLD_TIME, HOLD = 11, math.rad(5), 200, 5, 0.2, 0.25, 0.5
	-- Fires a gesture on the Active object under every finger, then on UserInputService.
	local function gesture(input, key, sink, positions, ...)
		local processed = sink ~= nil and (key == "TouchTap" or heard(sink))
		if processed then
			if positions then
				local inset, own = host.guiInset(input), {}
				for i, at in positions do
					own[i] = at + inset
				end
				fire(sink, key, own, ...)
			else
				fire(sink, key, ...)
			end
		end
		local args = table.pack(...)
		args.n += 1
		args[args.n] = processed
		if positions then
			input[key]:fire(table.clone(positions), table.unpack(args, 1, args.n))
		else
			input[key]:fire(table.unpack(args, 1, args.n))
		end
	end
	local function sinkOf(g)
		local sink = g.fingers[1] and g.fingers[1].sink
		for _, f in g.fingers do
			if f.sink ~= sink then
				return nil
			end
		end
		return sink
	end
	local function positionsOf(g)
		local list = {}
		for i, f in g.fingers do
			list[i] = f.at
		end
		return list
	end
	local function apart(g)
		local d = g.fingers[1].at - g.fingers[2].at
		return d.Magnitude, math.atan2(d.Y, d.X)
	end
	-- Tells what the frame's moves came to.
	local function flush(input)
		local g = of(input).gestures
		if not g or not g.moved then
			return
		end
		g.moved = false
		local sink, at = sinkOf(g), positionsOf(g)
		if g.long and g.long.changed then
			g.long.changed = nil
			gesture(input, "TouchLongPress", g.long.sink, { g.long.at }, State.Change)
		end
		local state
		if #at == 2 then
			local size, angle = apart(g)
			local scale = size / math.max(g.size, 1e-3)
			g.widened, g.scale = scale - g.scale, scale
			if not g.pinching and math.abs(size - g.size) >= START then
				g.pinching, g.pinches, state = true, {}, State.Begin
			end
			if g.pinching then
				sample(g.pinches, g.widened)
				gesture(input, "TouchPinch", sink, at, scale, speed(g.pinches, 0), state or State.Change)
			end
			g.turned, g.angle = angle - g.first - g.angle, angle - g.first
		end
		if not g.panning and g.pan.Magnitude >= START then
			g.panning, g.pans = true, {}
			sample(g.pans, g.last)
			gesture(input, "TouchPan", sink, at, g.pan, Vector2.zero, State.Begin)
		elseif g.panning then
			gesture(input, "TouchPan", sink, at, g.pan, speed(g.pans, Vector2.zero), State.Change)
		end
		if #at == 2 then
			state = State.Change
			if not g.rotating and math.abs(g.angle) >= TURN then
				g.rotating, state = true, State.Begin
			end
			if g.rotating then
				-- Studio never forgets the turns of earlier rotations.
				sample(g.turns, g.turned)
				gesture(input, "TouchRotate", sink, at, g.angle, speed(g.turns, 0), state)
			end
		end
	end
	local function centre(fingers)
		local sum = Vector2.zero
		for _, f in fingers do
			sum += f.at
		end
		return sum / math.max(#fingers, 1)
	end
	-- Two fingers make a pair that can pinch and rotate until one is added or lifted.
	local function pair(g)
		g.base, g.anchor = g.pan, centre(g.fingers)
		if #g.fingers == 2 then
			g.size, g.first = apart(g)
			g.scale, g.angle, g.widened, g.turned = 1, 0, 0, 0
		end
	end
	local function stopPinch(input, g, sink, at)
		if g.pinching then
			g.pinching = false
			sample(g.pinches, 0)
			gesture(input, "TouchPinch", sink, at, g.scale, speed(g.pinches, 0), State.End)
		end
	end
	local function stopTurn(input, g, sink, at)
		if g.rotating then
			g.rotating = false
			sample(g.turns, 0)
			gesture(input, "TouchRotate", sink, at, g.angle, speed(g.turns, 0), State.End)
		end
	end
	-- A long press is the first finger's that stays where it is for half a second.
	local function hold(player, input, g, finger)
		if g.long or finger.lifted or g.fingers[1] ~= finger or (finger.at - finger.start).Magnitude >= START then
			return
		end
		g.long, finger.pressed = finger, true
		if finger.button and finger.button.Active then
			fire(finger.button, "SecondaryActivated", finger.data)
		end
		gesture(input, "TouchLongPress", finger.sink, { finger.at }, State.Begin)
	end
	local function watch(player, input, g, finger)
		local function check()
			host.onClient(player, function()
				hold(player, input, g, finger)
			end)
		end
		local rest = HOLD - (env.time() - finger.from)
		if rest > 0 then
			finger.waits = env.task.delay(rest, check)
		else
			hold(player, input, g, finger)
		end
	end
	local function began(player, input, finger)
		local s = of(input)
		local g = s.gestures
		if not g or #g.fingers == 0 then
			g = { fingers = {}, taps = {}, pan = Vector2.zero, last = Vector2.zero, turns = if g then g.turns else {} }
			s.gestures = g
		end
		if #g.fingers == 2 then
			local sink, at = sinkOf(g), positionsOf(g)
			stopPinch(input, g, sink, at)
			stopTurn(input, g, sink, at)
		end
		local was = centre(g.fingers)
		table.insert(g.fingers, finger)
		table.insert(g.taps, finger)
		-- One finger at a time can tap the world.
		g.world = g.world or finger
		if g.panning then
			sample(g.pans, centre(g.fingers) - was)
			g.moved = true
		end
		pair(g)
		if #g.fingers == 1 then
			watch(player, input, g, finger)
		end
	end
	local function movedBy(input, finger, delta)
		local g = of(input).gestures
		delta /= math.max(#g.fingers, 1)
		g.pan = g.base + centre(g.fingers) - g.anchor
		g.last, g.moved = delta, true
		if g.world == finger and not finger.first and (finger.at - finger.start).Magnitude > TAP then
			g.world = nil
		end
		if g.panning then
			sample(g.pans, delta)
		end
		if g.long == finger then
			finger.changed = true
		end
	end
	local function ended(player, input, finger)
		flush(input)
		local g = of(input).gestures
		local sink, at, was = sinkOf(g), positionsOf(g), centre(g.fingers)
		local now, still = env.time(), (finger.at - finger.start).Magnitude
		finger.lifted = true
		if g.long == finger then
			g.long = nil
			gesture(input, "TouchLongPress", finger.sink, { finger.at }, State.End)
		end
		-- The fingers that stayed where they touched down and were not down for long tap.
		local taps = {}
		for _, f in if #g.fingers == 1 then g.taps else {} do
			if (f.at - f.start).Magnitude < TAP and now - f.from < TAP_TIME then
				table.insert(taps, f.at)
			end
		end
		if taps[1] then
			gesture(input, "TouchTap", finger.sink, taps)
		end
		stopPinch(input, g, sink, at)
		table.remove(g.fingers, table.find(g.fingers, finger))
		local last = #g.fingers == 0
		if g.panning then
			sample(g.pans, if last then Vector2.zero else centre(g.fingers) - was)
			local v = speed(g.pans, Vector2.zero)
			gesture(input, "TouchPan", sink, at, g.pan, v, if last then State.End else State.Change)
			stopTurn(input, g, sink, at)
			if last and v.Magnitude >= SWIPE then
				local side = if math.abs(v.X) > math.abs(v.Y)
					then (if v.X > 0 then Enum.SwipeDirection.Right else Enum.SwipeDirection.Left)
					else (if v.Y > 0 then Enum.SwipeDirection.Down else Enum.SwipeDirection.Up)
				-- A finger that has scrolled swipes nothing under it.
				gesture(input, "TouchSwipe", if finger.scrolled then nil else finger.first, nil, side, 1)
			end
		end
		stopTurn(input, g, sink, at)
		local time = now - finger.from
		if g.world == finger then
			g.world = nil
			if if finger.first then time < HOLD else time < WORLD_TIME and still <= TAP then
				input.TouchTapInWorld:fire(finger.at + host.guiInset(input), finger.first ~= nil or finger.bound == true)
			end
		end
		pair(g)
		if g.fingers[1] then
			watch(player, input, g, g.fingers[1])
		end
	end

	-- What VirtualInput sends arrives in order on the next frame, and the frame's
	-- touches make one step of a gesture.
	local waiting = {}
	local function arrive()
		local queues = waiting
		waiting, host.phases.input = {}, nil
		for input, queue in queues do
			host.arriving = true
			for _, send in ipairs(queue) do
				send()
			end
			host.arriving = nil
			if of(input).gestures then
				host.onClient(queue.player, function()
					flush(input)
				end)
			end
		end
	end
	function host.nextInput(player, input, fn)
		local queue = waiting[input]
		if not queue then
			queue = {}
			waiting[input] = queue
			queue.player = player
			env.task.delay(0, arrive)
			-- A frame that runs takes its input before anything else.
			host.phases.input = arrive
		end
		table.insert(queue, fn)
	end
	-- One finger's touch, move or lift.
	function host.touch(player, input, finger, state, at)
		if state == State.Begin then
			finger.player = player
			touchDown(input, finger, at)
			began(player, input, finger)
		elseif state == State.Change then
			local from = finger.at
			if at == from then
				return
			end
			touchMove(input, finger, at)
			movedBy(input, finger, at - from)
		else
			-- One that lifts elsewhere moves there first.
			if at ~= finger.at then
				host.touch(player, input, finger, State.Change, at)
			end
			touchUp(input, finger, at)
			host.touchScroll.up(input, finger, at)
			finger.at = at
			ended(player, input, finger)
		end
	end
	-- Taps one or more fingers at once: the touches, TouchTap, TouchTapInWorld and
	-- GuiObject.TouchTap, and a tap on a GuiButton clicks and activates it.
	function headless.tap(player, ...)
		local positions = { ... }
		assert(positions[1] and typeof(positions[1]) == "Vector2", "Expected Vector2 positions")
		local input = touchClient(player)
		host.active(player)
		host.onClient(player, function()
			local fingers = {}
			for i, at in positions do
				fingers[i] = {}
				host.touch(player, input, fingers[i], State.Begin, at)
			end
			for i, at in positions do
				host.touch(player, input, fingers[i], State.End, at)
			end
		end)
	end
	local GESTURES = { Pan = true, Pinch = true, Rotate = true, LongPress = true, Swipe = true, Drag = true }
	local SIDES = { Up = Vector2.new(0, -1), Down = Vector2.new(0, 1), Left = Vector2.new(-1, 0), Right = Vector2.new(1, 0) }
	-- Performs a gesture over options.duration seconds (0.25 by default) from
	-- options.positions, or options.position for one finger. The gesture is told once as
	-- it begins, once as it has moved and once as it ends, by just what was asked.
	function headless.gesture(player, kind, options)
		assert(GESTURES[kind], "Expected a gesture: Pan, Pinch, Rotate, LongPress, Swipe or Drag")
		options = options or {}
		local input = touchClient(player)
		host.active(player)
		local start = options.positions or { options.position or Vector2.zero }
		local duration = options.duration or 0.25
		local center = Vector2.zero
		for _, at in start do
			center += at / #start
		end
		local finish, velocity, amount, before = {}, nil, nil, nil
		for i, at in start do
			local offset = at - center
			if kind == "Pan" then
				assert(typeof(options.translation) == "Vector2", "A pan needs a Vector2 translation")
				finish[i] = at + options.translation
			elseif kind == "Pinch" then
				assert(type(options.scale) == "number", "A pinch needs a scale")
				finish[i] = center + offset * options.scale
			elseif kind == "Rotate" then
				assert(type(options.rotation) == "number", "A rotation needs a number of degrees")
				local r = math.rad(options.rotation)
				finish[i] = center
					+ Vector2.new(offset.X * math.cos(r) - offset.Y * math.sin(r), offset.X * math.sin(r) + offset.Y * math.cos(r))
			elseif kind == "Swipe" or kind == "Drag" then
				assert(
					typeof(options.direction) == "EnumItem" and options.direction.EnumType == Enum.SwipeDirection,
					"A swipe or drag needs a SwipeDirection"
				)
				finish[i] = at + (SIDES[options.direction.Name] or Vector2.zero) * 100
			else
				finish[i] = at
			end
		end
		if kind == "Pan" then
			amount, velocity, before = options.translation, options.translation / duration, Vector2.zero
		elseif kind == "Pinch" then
			amount, velocity, before = options.scale, (options.scale - 1) / duration, 1
		elseif kind == "Rotate" then
			amount, velocity, before = options.rotation, options.rotation / duration, 0
		end
		local sink
		local function tell(state, positions)
			if kind == "Drag" then
				input.TouchDrag:fire(options.direction, #start, false)
			elseif kind == "Swipe" then
				gesture(input, "TouchSwipe", sink, nil, options.direction, #start)
			elseif kind == "LongPress" then
				gesture(input, "TouchLongPress", sink, positions, state)
			elseif state == State.Begin then
				gesture(input, "Touch" .. kind, sink, positions, before, before * 0, state)
			else
				gesture(input, "Touch" .. kind, sink, positions, amount, velocity, state)
			end
		end
		local fingers = {}
		host.onClient(player, function()
			for i, at in start do
				-- Only one finger scrolls.
				fingers[i] = { player = player, told = #start > 1 or kind == "LongPress" }
				touchDown(input, fingers[i], at)
			end
			if not fingers[1].told then
				host.touchScroll.glide(input, fingers[1], finish[1], duration)
			end
			sink = fingers[1].first
			if kind ~= "Swipe" and kind ~= "Drag" then
				tell(State.Begin, start)
			end
		end)
		env.task.wait(duration)
		host.onClient(player, function()
			fingers[1].scrolled = host.touchScroll.scrolling(input, fingers[1])
			host.touchScroll.up(input, fingers[1], finish[1])
			if kind ~= "LongPress" then
				for i, at in finish do
					touchMove(input, fingers[i], at)
				end
				if kind == "Drag" then
					tell(nil, finish)
				elseif kind ~= "Swipe" then
					tell(State.Change, finish)
				end
			end
			for i, at in finish do
				fingers[i].pressed = kind == "LongPress"
				touchUp(input, fingers[i], at)
			end
			if kind ~= "Drag" then
				tell(State.End, finish)
			end
		end)
	end
end
