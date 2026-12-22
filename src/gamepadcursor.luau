-- The gamepad's virtual cursor, on clients with a gamepad connected; without one,
-- enabling it does nothing, as in Studio. It is the mouse of its client: enabling it
-- moves the mouse there, headless.moveMouse moves it on and ButtonA clicks. The
-- thumbstick does not move it, since Roblox does not document its speed.
return function(host, env)
	local method, headless = host.method, env.headless
	local on = {}
	function host.gamepadCursor(input)
		local service = input.Parent and input.Parent:FindFirstChildOfClass("GamepadService")
		return service ~= nil and on[service] == true
	end
	local function set(service, enabled)
		if (on[service] == true) ~= enabled then
			on[service] = enabled or nil
			host.propertyChanged(service, "GamepadCursorEnabled")
		end
	end
	-- Why a GuiObject cannot start the cursor, as Roblox lists the cases.
	local function unusable(gui, view)
		local node = gui
		while node and not node:IsA("BasePlayerGui") do
			if node:IsA("GuiObject") and not node.Visible then
				return "it is not visible"
			elseif node:IsA("LayerCollector") and not node:IsA("ScreenGui") then
				return `it is in a {node.ClassName}`
			elseif node:IsA("ScreenGui") and not node.Enabled then
				return "its ScreenGui is not enabled"
			end
			node = node.Parent
		end
		local at, size = gui.AbsolutePosition, gui.AbsoluteSize
		if at.X < 0 or at.Y < 0 or at.X + size.X > view.X or at.Y + size.Y > view.Y then
			return "it is not wholly on the screen"
		end
		return nil
	end
	-- Scrolls each clipping ScrollingFrame above an object far enough to show it.
	local function reveal(gui)
		local node = gui.Parent
		while node and node:IsA("GuiObject") do
			if node:IsA("ScrollingFrame") and node.ClipsDescendants then
				local at, size = gui.AbsolutePosition - node.AbsolutePosition, gui.AbsoluteSize
				local window = node.AbsoluteSize
				local function shift(from, length, room)
					return if from < 0 then from elseif from + length > room then from + length - room else 0
				end
				local by = Vector2.new(shift(at.X, size.X, window.X), shift(at.Y, size.Y, window.Y))
				if by ~= Vector2.zero then
					node.CanvasPosition += by
				end
			end
			node = node.Parent
		end
	end
	method("GamepadService", "EnableGamepadCursor", function(service, gui)
		if gui ~= nil and typeof(gui) ~= "Instance" then
			error("Unable to cast value to Object", 2)
		end
		local context = host.contextOf(service)
		local input = context and service.Parent:GetService("UserInputService")
		if not input or not input.GamepadEnabled then
			return
		end
		if gui and not gui:IsA("GuiObject") then
			error(`EnableGamepadCursor expects a GuiObject, got {gui.ClassName}`, 2)
		elseif gui and not gui:FindFirstAncestorWhichIsA("BasePlayerGui") then
			error("EnableGamepadCursor expects a GuiObject in a PlayerGui", 2)
		end
		local camera = service.Parent:GetService("Workspace").CurrentCamera
		local view = if camera then camera.ViewportSize else headless.viewport or Vector2.new(1280, 720)
		local position = view / 2
		if gui then
			reveal(gui)
			local why = unusable(gui, view)
			if why then
				host.onClient(context.player, function()
					context.globals.warn(`EnableGamepadCursor: {gui:GetFullName()} cannot start the cursor, since {why}`)
				end)
			else
				position = gui.AbsolutePosition + gui.AbsoluteSize / 2
			end
		end
		set(service, true)
		headless.moveMouse(context.player, position)
	end)
	method("GamepadService", "DisableGamepadCursor", function(service)
		set(service, false)
	end)
	host.derive("GamepadService", {
		GamepadCursorEnabled = {
			function(service)
				return on[service] == true
			end,
		},
	})
end
