-- UserInputService:CreateVirtualInput and VR head tracking, on a client.
-- VirtualInput drives the same synthetic input as headless.key, headless.moveMouse,
-- headless.wheel and headless.trackpad. Raw touches fire the touch and input
-- events and tap GUI buttons, but no gestures are recognized from them.
return function(host, env)
	local headless, method, event = env.headless, host.method, host.event
	local MOUSE = { MouseButton1 = true, MouseButton2 = true, MouseButton3 = true }
	local TEXT_KEYS = { Backspace = true, Delete = true, Left = true, Right = true, Up = true, Down = true }
	local A = Enum.ScreenInsets
	-- The server Player of a client's service, or nil on the server.
	local function playerOf(service)
		local root = service:FindFirstAncestorOfClass("DataModel")
		if root and root ~= game then
			return host.original(root:GetService("Players").LocalPlayer)
		end
		return nil
	end
	local virtuals = {}
	host.derive("VirtualInput", {
		ScreenInsets = {
			function(o)
				return virtuals[o] and virtuals[o].insets or A.None
			end,
			function(o, v)
				if typeof(v) ~= "EnumItem" or v.EnumType ~= A then
					error(`Unable to assign property ScreenInsets. ScreenInsets expected, got {typeof(v)}`, 0)
				end
				virtuals[o].insets = v
				return true
			end,
		},
	})
	local function cast(v, kind, n, name)
		local ok = if type(kind) == "string" then typeof(v) == kind else typeof(v) == "EnumItem" and v.EnumType == kind
		if not ok then
			error(`invalid argument #{n} to '{name}' ({tostring(kind)} expected, got {typeof(v)})`, 3)
		end
		return v
	end
	local function stateOf(v)
		local s = virtuals[v] or error("Expected ':' not '.' calling member function", 3)
		if not s.player.Parent then
			error("This VirtualInput's experience is not receiving input", 3)
		end
		return s
	end
	local function locked(s)
		return s.input.MouseBehavior ~= Enum.MouseBehavior.Default
	end
	-- A position measured from the ScreenInsets area, as a GUI position, from the
	-- core UI safe area's corner. A locked cursor's events land at the screen's
	-- center. The Roblox buttons at the left of the top bar refuse input.
	local function place(s, position, n, name, unchecked)
		cast(position, "Vector2", n, name)
		local areas = host.screenAreas()
		local screen = position + areas[s.insets].Min
		if s.lockable and locked(s) then
			screen = areas[A.None].Max / 2
		end
		if screen.X ~= screen.X or screen.Y ~= screen.Y or math.abs(screen.X) > 1e6 or math.abs(screen.Y) > 1e6 then
			error("Position must be finite and within 1,000,000 pixels", 3)
		end
		local core, device = areas[A.CoreUISafeInsets], areas[A.DeviceSafeInsets]
		local controls = (headless.guiInsets or {}).Controls or 164
		local inTopbar = screen.Y >= device.Min.Y and screen.Y < core.Min.Y
		if not unchecked and inTopbar and screen.X >= device.Min.X and screen.X < device.Min.X + controls then
			error("Virtual input cannot reach Roblox's top bar buttons", 3)
		end
		return screen - core.Min
	end
	local function moveTo(s, at)
		if headless.mouseLocation ~= at then
			headless.moveMouse(s.player, at)
		end
	end
	method("UserInputService", "CreateVirtualInput", function(service, target)
		local player = playerOf(service)
		if not player then
			error("VirtualInput is not supported on the server", 2)
		elseif target ~= nil then
			if typeof(target) ~= "Instance" or not target:IsA("LayerCollector") then
				error("The target must be a LayerCollector", 2)
			end
			error("Only the main viewport takes virtual input in the simulator", 2)
		end
		local v = Instance.new("VirtualInput")
		virtuals[v] = { player = player, input = service, insets = A.None, fingers = {}, count = 0 }
		return v
	end)
	method("VirtualInput", "SendKey", function(v, down, key, repeated)
		local s = stateOf(v)
		cast(down, "boolean", 1, "SendKey")
		cast(key, Enum.KeyCode, 2, "SendKey")
		if key == Enum.KeyCode.Escape then
			error("Escape is reserved for the Roblox menu", 2)
		elseif repeated and not TEXT_KEYS[key.Name] then
			error("Only Backspace, Delete and the arrow keys can repeat", 2)
		end
		headless.key(s.player, key, down)
	end)
	method("VirtualInput", "SendMouseButton", function(v, position, button, down)
		local s = stateOf(v)
		s.lockable = true
		local at = place(s, position, 1, "SendMouseButton")
		s.lockable = false
		cast(button, Enum.UserInputType, 2, "SendMouseButton")
		cast(down, "boolean", 3, "SendMouseButton")
		if not MOUSE[button.Name] then
			error("Only MouseButton1, MouseButton2 and MouseButton3 can be sent", 2)
		elseif s.input:IsMouseButtonPressed(button) == down then
			error(`{button.Name} is already {if down then "down" else "up"}`, 2)
		end
		moveTo(s, at)
		headless.key(s.player, button, down)
	end)
	method("VirtualInput", "SendMousePosition", function(v, position)
		local s = stateOf(v)
		s.lockable = true
		local at = place(s, position, 1, "SendMousePosition")
		s.lockable = false
		moveTo(s, at)
	end)
	-- GetMouseDelta reports the delta for the frame it was sent in.
	method("VirtualInput", "SendMouseDelta", function(v, delta)
		local s = stateOf(v)
		cast(delta, "Vector2", 1, "SendMouseDelta")
		if not locked(s) then
			error("SendMouseDelta needs a locked cursor", 2)
		end
		headless.mouseDelta = delta
		env.task.delay(0, function()
			if headless.mouseDelta == delta then
				headless.mouseDelta = Vector2.zero
			end
		end)
		local at = headless.mouseLocation or Vector2.zero
		host.onClient(s.player, function()
			s.input.InputChanged:fire(host.inputObject(s.input, {
				KeyCode = Enum.KeyCode:FromValue(0),
				UserInputType = Enum.UserInputType.MouseMovement,
				UserInputState = Enum.UserInputState.Change,
				Position = Vector3.new(at.X, at.Y, 0),
				Delta = Vector3.new(delta.X, delta.Y, 0),
			}), false)
		end)
	end)
	method("VirtualInput", "SendPointerAction", function(v, position, action)
		local s = stateOf(v)
		cast(action, "table", 2, "SendPointerAction")
		local wheel, pan, pinch = action.Wheel or 0, action.Pan or Vector2.zero, action.Pinch or 0
		if type(wheel) ~= "number" or typeof(pan) ~= "Vector2" or type(pinch) ~= "number" then
			error("A pointer action takes a number Wheel, a Vector2 Pan and a number Pinch", 2)
		end
		if wheel == 0 and pan == Vector2.zero and pinch == 0 then
			return
		end
		s.lockable = true
		local at = place(s, position, 1, "SendPointerAction")
		s.lockable = false
		moveTo(s, at)
		if wheel ~= 0 then
			headless.wheel(s.player, wheel)
		end
		if pan ~= Vector2.zero or pinch ~= 0 then
			headless.trackpad(s.player, pan, pinch)
		end
	end)
	-- Text goes into the focused TextBox at its cursor, or nowhere.
	method("VirtualInput", "SendTextInput", function(v, text)
		local s = stateOf(v)
		cast(text, "string", 1, "SendTextInput")
		local box = s.input:GetFocusedTextBox()
		if box then
			local current = box.Text
			local cursor = box.CursorPosition
			if cursor < 1 or cursor > #current + 1 then
				cursor = #current + 1
			end
			box.Text = string.sub(current, 1, cursor - 1) .. text .. string.sub(current, cursor)
			box.CursorPosition = cursor + #text
		end
	end)
	-- Each finger is one InputObject from Begin to End, processed on the next frame.
	local TOUCH_EVENTS = {
		[Enum.UserInputState.Begin] = { "TouchStarted", "InputBegan" },
		[Enum.UserInputState.Change] = { "TouchMoved", "InputChanged" },
		[Enum.UserInputState.End] = { "TouchEnded", "InputEnded" },
	}
	local function touch(s, id, state, at)
		local finger = s.fingers[id]
		if state == Enum.UserInputState.Begin then
			finger = { data = host.inputObject(s.input, { KeyCode = Enum.KeyCode:FromValue(0), UserInputType = Enum.UserInputType.Touch }) }
			s.fingers[id] = finger
			s.count += 1
		elseif state == Enum.UserInputState.End then
			s.fingers[id] = nil
			s.count -= 1
		end
		local from = finger.at or at
		finger.at = at
		env.task.delay(0, function()
			host.onClient(s.player, function()
				local data = finger.data
				data.UserInputState = state
				data.Position = Vector3.new(at.X, at.Y, 0)
				data.Delta = Vector3.new(at.X - from.X, at.Y - from.Y, 0)
				local list, _, sunk = host.guiUnderMouse(s.input, at)
				local names = TOUCH_EVENTS[state]
				s.input[names[1]]:fire(data, sunk)
				if state == Enum.UserInputState.Begin then
					host.touchScroll.down(s.input, finger, at, list)
				elseif state == Enum.UserInputState.Change then
					host.touchScroll.move(s.input, finger, at)
				else
					host.touchScroll.up(s.input, finger, at)
				end
				if state ~= Enum.UserInputState.Change then
					host.guiClick(s.input, data, state == Enum.UserInputState.Begin, at)
				end
				s.input[names[2]]:fire(data, sunk)
			end)
		end)
	end
	method("VirtualInput", "SendTouch", function(v, id, state, position)
		local s = stateOf(v)
		cast(id, "number", 1, "SendTouch")
		cast(state, Enum.UserInputState, 2, "SendTouch")
		id = math.round(id)
		if id < 1 then
			error("touchId must be positive", 2)
		elseif not TOUCH_EVENTS[state] then
			error("state must be Begin, Change or End", 2)
		elseif state == Enum.UserInputState.Begin and s.fingers[id] then
			error(`Touch {id} is already down`, 2)
		elseif state ~= Enum.UserInputState.Begin and not s.fingers[id] then
			error(`Touch {id} is not down`, 2)
		elseif state == Enum.UserInputState.Begin and s.count >= 32 then
			error("At most 32 touches can be down at once", 2)
		end
		local at = place(s, position, 3, "SendTouch", state ~= Enum.UserInputState.Begin)
		touch(s, id, state, at)
	end)

	-- VR head tracking from headless.vr(player, {Head, LeftHand, RightHand}) on a
	-- client with VREnabled. GetUserCFrame returns readings relative to the origin
	-- RecenterUserHeadCFrame last set, and the identity without a reading.
	local tracking = {}
	local function track(input)
		tracking[input] = tracking[input] or { raw = {}, origin = CFrame.identity }
		return tracking[input]
	end
	local function vrOf(service)
		local root = service:FindFirstAncestorOfClass("DataModel")
		return if root then root:GetService("UserInputService") else service
	end
	local function userCFrame(service, kind)
		local input = vrOf(service)
		local t = tracking[input]
		local raw = t and input.VREnabled and t.raw[kind.Name]
		return if raw then t.origin:Inverse() * raw else CFrame.identity
	end
	local function vrService(input)
		return input.Parent:GetService("VRService")
	end
	for _, class in { "UserInputService", "VRService" } do
		method(class, "GetUserCFrame", function(service, kind)
			return userCFrame(service, cast(kind, Enum.UserCFrame, 1, "GetUserCFrame"))
		end)
		method(class, "RecenterUserHeadCFrame", function(service)
			local input = vrOf(service)
			local t = tracking[input]
			if playerOf(service) and t and input.VREnabled and t.raw.Head then
				t.origin = t.raw.Head
				for name in t.raw do
					local kind = Enum.UserCFrame[name]
					event(vrService(input), "UserCFrameChanged"):fire(kind, userCFrame(input, kind))
				end
			end
		end)
	end
	method("VRService", "GetUserCFrameEnabled", function(service, kind)
		local input = vrOf(service)
		local t = tracking[input]
		return input.VREnabled and t ~= nil and t.raw[cast(kind, Enum.UserCFrame, 1, "GetUserCFrameEnabled").Name] ~= nil
	end)
	for _, key in { "UserCFrameChanged", "UserCFrameEnabled" } do
		host.property("VRService", key, function(o)
			return event(o, key)
		end)
	end
	function headless.vr(player, readings)
		assert(type(readings) == "table", "Expected a table of VR readings")
		local input = headless.clientGame(player):GetService("UserInputService")
		assert(input.VREnabled, "VR readings need VREnabled on the client")
		local t = track(input)
		host.onClient(player, function()
			for name, value in readings do
				local kind = Enum.UserCFrame[name]
				assert(typeof(value) == "CFrame", `{name} must be a CFrame`)
				local fresh = t.raw[name] == nil
				t.raw[name] = value
				if fresh then
					event(vrService(input), "UserCFrameEnabled"):fire(kind, true)
				end
				event(vrService(input), "UserCFrameChanged"):fire(kind, userCFrame(input, kind))
			end
		end)
	end

	-- VR settings and navigation. VRService.VREnabled follows its client's
	-- UserInputService.VREnabled, and is false on the server. GuiInputUserCFrame is
	-- the headset, Head, and ThirdPersonFollowCamEnabled is false, until
	-- headless.vrSettings(player, {GuiInputUserCFrame, ThirdPersonFollowCamEnabled})
	-- changes them, firing their changed signals, as the user's devices and comfort
	-- setting would. Touchpad modes and navigation requests are per client and do
	-- nothing on the server: each touchpad starts in Touch mode, as Roblox does not
	-- document a default (its VR controller switches the left one to
	-- VirtualThumbstick and the right to ABXY), SetTouchpadMode fires
	-- TouchpadModeChanged when the mode changes, and RequestNavigation fires
	-- NavigationRequested. Roblox's VR navigation controller is not simulated.
	;(function()
		local settings, pads = {}, {}
		local function settingsOf(service)
			local input = vrOf(service)
			settings[input] = settings[input] or { gui = Enum.UserCFrame.Head, follow = false }
			return settings[input]
		end
		host.derive("VRService", {
			VREnabled = {
				function(service)
					return vrOf(service).VREnabled == true
				end,
			},
			GuiInputUserCFrame = {
				function(service)
					return settingsOf(service).gui
				end,
			},
			ThirdPersonFollowCamEnabled = {
				function(service)
					return settingsOf(service).follow
				end,
			},
		})
		local function padsOf(service)
			local input = vrOf(service)
			pads[input] = pads[input] or { Left = Enum.VRTouchpadMode.Touch, Right = Enum.VRTouchpadMode.Touch }
			return pads[input]
		end
		method("VRService", "GetTouchpadMode", function(service, pad)
			cast(pad, Enum.VRTouchpad, 1, "GetTouchpadMode")
			return padsOf(service)[pad.Name]
		end)
		method("VRService", "SetTouchpadMode", function(service, pad, mode)
			cast(pad, Enum.VRTouchpad, 1, "SetTouchpadMode")
			cast(mode, Enum.VRTouchpadMode, 2, "SetTouchpadMode")
			if not playerOf(service) then
				return
			end
			local list = padsOf(service)
			if list[pad.Name] ~= mode then
				list[pad.Name] = mode
				event(service, "TouchpadModeChanged"):fire(pad, mode)
			end
		end)
		method("VRService", "RequestNavigation", function(service, cframe, from)
			cast(cframe, "CFrame", 1, "RequestNavigation")
			cast(from, Enum.UserCFrame, 2, "RequestNavigation")
			if playerOf(service) then
				event(service, "NavigationRequested"):fire(cframe, from)
			end
		end)
		for _, key in { "NavigationRequested", "TouchpadModeChanged" } do
			host.property("VRService", key, function(o)
				return event(o, key)
			end)
		end
		function headless.vrSettings(player, values)
			assert(type(values) == "table", "Expected a table of VR settings")
			local service = headless.clientGame(player):GetService("VRService")
			local s = settingsOf(service)
			local gui, follow = values.GuiInputUserCFrame, values.ThirdPersonFollowCamEnabled
			assert(gui == nil or (typeof(gui) == "EnumItem" and gui.EnumType == Enum.UserCFrame), "GuiInputUserCFrame must be a UserCFrame")
			assert(follow == nil or type(follow) == "boolean", "ThirdPersonFollowCamEnabled must be a boolean")
			host.onClient(player, function()
				if gui ~= nil and gui ~= s.gui then
					s.gui = gui
					host.propertyChanged(service, "GuiInputUserCFrame")
				end
				if follow ~= nil and follow ~= s.follow then
					s.follow = follow
					host.propertyChanged(service, "ThirdPersonFollowCamEnabled")
				end
			end)
		end
	end)()

	-- The device camera. headless.deviceCamera(player, view) sets where a mobile
	-- client's camera sees the user, as a CFrame in the space of their character's
	-- Head, as the device's face tracking would; nil turns the camera off.
	-- GetDeviceCameraCFrame returns that view in world space, from the calling side's
	-- copy of the character, for the local player when none is passed on a client. It
	-- returns the identity, as Roblox documents, without TouchEnabled on the player's
	-- client, without a view, without a Head, or for no player on the server.
	;(function()
		local views = {}
		function headless.deviceCamera(player, view)
			assert(typeof(player) == "Instance" and player:IsA("Player"), "Expected a Player")
			assert(view == nil or typeof(view) == "CFrame", "Expected a CFrame or nil")
			views[player] = view and { view = view, input = headless.clientGame(player):GetService("UserInputService") }
		end
		method("PlayerViewService", "GetDeviceCameraCFrame", function(service, player)
			if player ~= nil and not (typeof(player) == "Instance" and player:IsA("Player")) then
				error("Unable to cast value to Object", 2)
			end
			local root = service:FindFirstAncestorOfClass("DataModel")
			if player == nil and root and root ~= game then
				player = root:GetService("Players").LocalPlayer
			end
			local owner = player and (host.original(player) or player)
			local camera = owner and views[owner]
			if not camera or not camera.input.TouchEnabled then
				return CFrame.identity
			end
			local character = player.Character
			local head = character and character:FindFirstChild("Head")
			return if head and head:IsA("BasePart") then head.CFrame * camera.view else CFrame.identity
		end)
	end)()
end
