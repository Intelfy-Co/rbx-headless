-- Where the default chat window, its input bar and its tabs are on each client, as their
-- configurations' AbsolutePosition and AbsoluteSize tell. The sizes are Studio's, read in
-- 13 screen sizes on 2026-12-24. They are 0, 0 on the server and with LegacyChatService.
return function(host, env, heartbeat)
	local headless = env.headless
	local SIDES = {
		ChatWindowConfiguration = "window",
		ChatInputBarConfiguration = "bar",
		ChannelTabsConfiguration = "tabs",
	}
	local MARGIN, PADDING, TABS = 4, 8, 40
	-- What moves it, by name: a change to anything else is not looked at.
	local MOVES = {
		Enabled = true,
		TextSize = true,
		WidthScale = true,
		HeightScale = true,
		HorizontalAlignment = true,
		VerticalAlignment = true,
	}
	-- By TextChatService copy: the places, and how many frames until it is laid out again.
	local laid, waiting, count = host.byObject(), {}, 1
	local function child(service, class)
		return service:FindFirstChildOfClass(class)
	end
	local function layOut(service)
		local world = service.Parent
		if not world or service.ChatVersion ~= Enum.ChatVersion.TextChatService then
			return nil
		end
		local window = child(service, "ChatWindowConfiguration")
		local bar = child(service, "ChatInputBarConfiguration")
		local tabs = child(service, "ChannelTabsConfiguration")
		local screen = headless.viewport or Vector2.new(1280, 720)
		local before, after = host.guiInset(service)
		local width, height = screen.X - before.X - after.X, screen.Y - before.Y - after.Y
		local starter = world:GetService("StarterGui")
		local open = host.chatActive(starter) and starter:GetCoreGuiEnabled(Enum.CoreGuiType.Chat)
		local hasWindow = open and window ~= nil and window.Enabled
		local hasBar = open and bar ~= nil and bar.Enabled
		local hasTabs = open and tabs ~= nil and tabs.Enabled
		local w = math.min(475, 0.4 * width * (if window then window.WidthScale else 1))
		local h = math.min(275, 0.25 * height * (if window then window.HeightScale else 1))
		local barHeight = math.max(37, (if bar then bar.TextSize else 14) + 21) + if hasWindow then PADDING else 0
		local total = (if hasTabs then TABS else 0)
			+ PADDING
			+ (if hasWindow then h else 0)
			+ (if hasBar then barHeight else 0)
			+ PADDING
		local x, y = PADDING, MARGIN
		if window and window.HorizontalAlignment == Enum.HorizontalAlignment.Center then
			x = (width - w) / 2
		elseif window and window.HorizontalAlignment == Enum.HorizontalAlignment.Right then
			x = width - PADDING - w
		end
		if window and window.VerticalAlignment == Enum.VerticalAlignment.Center then
			y = (height - total) / 2
		elseif window and window.VerticalAlignment == Enum.VerticalAlignment.Bottom then
			y = height - MARGIN - total
		end
		-- What is not shown stays where it was last. The bar still follows the width.
		local old = laid[service]
		local new = {
			tabs = if hasTabs then { Vector2.new(x, y), Vector2.new(w, TABS) } else old and old.tabs,
			window = old and old.window,
			y = if old then old.y else MARGIN,
			n = if old then old.n else count,
		}
		if not old then
			count += 1
		end
		y += PADDING + if hasTabs then TABS else 0
		if hasWindow then
			new.window = { Vector2.new(x, y), Vector2.new(w, h) }
			y += h
		end
		if hasWindow or hasBar then
			new.y = y
		end
		new.bar = { Vector2.new(x + PADDING, new.y), Vector2.new(w - 2 * PADDING, barHeight) }
		host.keep(laid, service, new)
		return new, old
	end
	local function placeOf(config, i)
		local service = config.Parent
		if not service or not host.contextOf(config) or service.ClassName ~= "TextChatService" then
			return Vector2.zero
		end
		if service.ChatVersion ~= Enum.ChatVersion.TextChatService then
			return Vector2.zero
		end
		local found = (laid[service] or layOut(service) or {})[SIDES[config.ClassName]]
		return if found then found[i] else Vector2.zero
	end
	for class in SIDES do
		host.derivedProps.derive(class, {
			AbsolutePosition = {
				function(config)
					return placeOf(config, 1)
				end,
			},
			AbsoluteSize = {
				function(config)
					return placeOf(config, 2)
				end,
			},
		})
	end
	-- Studio's window follows a change two frames later.
	local function moved(service)
		for _, entry in waiting do
			if entry.service == service then
				return
			end
		end
		table.insert(waiting, { service = service, frames = 2 })
	end
	-- StarterGui's ChatActive or its chat was switched.
	function host.chatSwitched(starter)
		local world = starter.Parent
		if world and host.contextOf(starter) then
			moved(world:GetService("TextChatService"))
		end
	end
	host.watchChanges(function(o, key)
		if MOVES[key] and SIDES[o.ClassName] and host.contextOf(o) then
			local service = o.Parent
			if service and laid[service] then
				moved(service)
			end
		end
	end, MOVES)
	local function tell(config, key)
		host.event(config, key):fire()
		host.event(config, "Changed"):fire(key)
	end
	local seen, watching = headless.viewport, false
	local function watch()
		local screen = headless.viewport
		if screen ~= seen then
			seen = screen
			local list = {}
			for service, state in host.eachKept(laid) do
				table.insert(list, { service = service, n = state.n })
			end
			table.sort(list, function(a, b)
				return a.n < b.n
			end)
			for _, entry in list do
				moved(entry.service)
			end
		end
		if #waiting == 0 then
			return
		end
		local due = waiting
		waiting = {}
		for _, entry in due do
			entry.frames -= 1
			local service = entry.service
			if entry.frames > 0 then
				table.insert(waiting, entry)
			elseif service.Parent then
				host.onCopy(service, function()
					local new, old = layOut(service)
					for class, side in SIDES do
						local config = new and child(service, class)
						local now, was = new and new[side], old and old[side]
						if config and now then
							if not was or was[1] ~= now[1] then
								tell(config, "AbsolutePosition")
							end
							if not was or was[2] ~= now[2] then
								tell(config, "AbsoluteSize")
							end
						end
					end
				end)
			end
		end
	end
	-- The window is there when a client starts. Only then are frames watched, so that a
	-- test without clients still stalls when nothing is left to run.
	local started = host.clientStarted
	function host.clientStarted(p, ...)
		if started then
			started(p, ...)
		end
		if not watching then
			watching = true
			heartbeat:Connect(watch)
		end
		local copy = host.clientCopy(p, p)
		local world = copy and copy:FindFirstAncestorOfClass("DataModel")
		if world and world ~= game then
			moved(world:GetService("TextChatService"))
		end
	end
end
