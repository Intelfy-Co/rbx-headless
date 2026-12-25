-- Scrolling a ScrollingFrame with a finger, as measured in Studio's device simulator
-- on 2026-12-25. The canvas follows the finger once it is 12 pixels from where it
-- touched down, without those pixels, on each render step. Lifted, it coasts at the
-- speed of its last moves.
return function(host, env, heartbeat)
	local method = host.method
	-- How far a finger goes before it scrolls, the slowest release that coasts, how long
	-- a finger can rest and still throw, and the speed at which coasting ends.
	local START, SLOWEST, REST, STOP = 12, 100, 0.3, 18
	-- Coasting loses this much of its speed a second, and springs back this fast.
	local DRAG, OMEGA = 2.3724, 18.85
	-- Fingers by client and ID, the frames in motion, and the finger holding each.
	local fingers, moving, held = {}, {}, {}
	local conn
	local AXES = { "X", "Y" }

	local function along(sf, axis)
		return sf.ScrollingEnabled
			and sf.ScrollingDirection ~= (if axis == "Y" then Enum.ScrollingDirection.X else Enum.ScrollingDirection.Y)
	end
	local function elastic(sf, limit)
		local how = sf.ElasticBehavior
		return how == Enum.ElasticBehavior.Always or (how == Enum.ElasticBehavior.WhenScrollable and limit > 0)
	end
	local function scrolls(sf)
		local most = host.canvasLimit(sf)
		for _, axis in AXES do
			if along(sf, axis) and (most[axis] > 0 or elastic(sf, most[axis])) then
				return true
			end
		end
		return false
	end
	-- Only these moves may leave the canvas past its ends.
	local function put(sf, x, y)
		local at, most = Vector2.new(x, y), host.canvasLimit(sf)
		host.pulled[sf] = if x < 0 or y < 0 or x > most.X or y > most.Y then true else nil
		if sf.CanvasPosition ~= at then
			sf.CanvasPosition = at
		end
	end

	-- The canvas along one axis under a finger that moved it by `by` over dt seconds.
	-- Past its start the canvas lags behind the finger; past its end it does not.
	local function drag(sf, a, axis, by, dt)
		local now, most = sf.CanvasPosition[axis], host.canvasLimit(sf)[axis]
		if now ~= a.shown then
			a.raw, a.free = now, 0
		end
		if not along(sf, axis) then
			return now
		end
		a.raw += by
		if not elastic(sf, most) then
			a.raw = math.clamp(a.raw, 0, most)
		end
		local at = a.raw
		if at < 0 then
			local size = math.max(sf.AbsoluteSize[axis], 1)
			a.free = math.max(a.free, 0.07 * math.abs(by) / dt)
			local lag = -0.55 * at
			at = -math.max(math.min(-at, a.free), lag / (1 + lag / size))
		else
			a.free = 0
		end
		a.shown = at
		return at
	end

	-- One step of an axis that nothing holds: coasting, up to a distance past the end
	-- that grows with the speed, then back on a critically damped spring.
	local function coast(sf, a, axis, dt)
		local now, most = sf.CanvasPosition[axis], host.canvasLimit(sf)[axis]
		if a.speed ~= 0 and not along(sf, axis) then
			a.speed = 0
		end
		local over = if now < 0 then now elseif now > most then now - most else 0
		if a.speed ~= 0 and not a.back then
			now -= a.speed * dt * (1 - 36.7 * dt * dt)
			over = if now < 0 then now elseif now > most then now - most else 0
			if over ~= 0 and not elastic(sf, most) then
				a.speed = 0
				return now - over
			elseif over ~= 0 then
				local far = 0.07 * math.abs(a.speed)
				far /= 1 + far / math.max(sf.AbsoluteSize[axis], 1)
				if math.abs(over) < far then
					return now
				end
				now += math.sign(over) * far - over
				a.back = -8 * math.sign(over) * far
			end
			return now
		end
		if over == 0 then
			a.back = nil
			return now
		end
		local push = (a.back or 0) + OMEGA * over
		local decay = math.exp(-OMEGA * dt)
		local left = (over + push * dt) * decay
		a.back = (push - OMEGA * (over + push * dt)) * decay
		if math.abs(left) < 1 then
			left, a.back = 0, nil
		end
		return now - over + left
	end

	local function rest(sf)
		moving[sf], host.pulled[sf] = nil, nil
	end
	local function state(sf)
		local m = moving[sf]
		if not m then
			m = { X = { speed = 0, free = 0 }, Y = { speed = 0, free = 0 }, moves = {} }
			moving[sf] = m
		end
		return m
	end

	-- The speed a frame is let go at: 1.28 times the average of its last five moves.
	local function release(sf, finger, now)
		local m = state(sf)
		local moves, by, time = m.moves, Vector2.zero, 0
		if #moves == 0 and (finger.at - finger.start).Magnitude >= START then
			table.insert(moves, { by = finger.at - finger.start, dt = finger.dt })
		end
		for _, move in moves do
			by += move.by
			time += move.dt
		end
		m.moves = {}
		if time > 0 and now - finger.moved < REST then
			local speed = by / (0.78 * time)
			if speed.Magnitude >= SLOWEST then
				m.X.speed = if along(sf, "X") then speed.X else 0
				m.Y.speed = if along(sf, "Y") then speed.Y else 0
			end
		end
	end

	local function follow(finger, dt, now)
		local sf = finger.frame
		if finger.glide then
			local g = finger.glide
			local part = math.clamp((now - g.from) / g.time, 0, 1)
			finger.at = g.start:Lerp(g.finish, part)
		end
		finger.dt = dt
		if finger.at ~= finger.seen then
			finger.moved = now
		end
		if finger.scrolling then
			local by = finger.at - finger.seen
			if by ~= Vector2.zero then
				local m = state(sf)
				table.insert(m.moves, { by = by, dt = dt })
				if #m.moves > 5 then
					table.remove(m.moves, 1)
				end
				put(sf, drag(sf, m.X, "X", -by.X, dt), drag(sf, m.Y, "Y", -by.Y, dt))
			end
		elseif not finger.lifted and (finger.at - finger.start).Magnitude >= START then
			finger.scrolling = true
		end
		finger.seen = finger.at
	end

	local function step(dt)
		local now = env.time()
		local lifted = {}
		for sf, finger in held do
			if host.isDestroyed(sf) then
				held[sf] = nil
				rest(sf)
				continue
			end
			follow(finger, dt, now)
			if finger.lifted then
				table.insert(lifted, sf)
			end
		end
		for _, sf in lifted do
			release(sf, held[sf], now)
			held[sf] = nil
		end
		for sf, m in moving do
			if held[sf] then
				continue
			elseif host.isDestroyed(sf) then
				rest(sf)
				continue
			end
			put(sf, coast(sf, m.X, "X", dt), coast(sf, m.Y, "Y", dt))
			local decay = math.exp(-DRAG * dt)
			for _, axis in AXES do
				m[axis].speed = if m[axis].back then 0 else m[axis].speed * decay
			end
			if Vector2.new(m.X.speed, m.Y.speed).Magnitude < STOP then
				m.X.speed, m.Y.speed = 0, 0
				if not host.pulled[sf] then
					rest(sf)
				end
			end
		end
		if not next(held) and not next(moving) and conn then
			conn:Disconnect()
			conn, host.phases.scroll = nil, nil
		end
	end

	-- A finger touches down, moves and lifts. It holds the innermost ScrollingFrame
	-- under it that can scroll, and stops it from coasting.
	host.touchScroll = {}
	function host.touchScroll.down(input, id, at, list)
		local best, depth = nil, -1
		for _, obj in list do
			-- An Active object other than a button or TextBox keeps the finger.
			if obj.Active and not (obj:IsA("ScrollingFrame") or obj:IsA("GuiButton") or obj:IsA("TextBox")) then
				break
			end
			local node = obj
			while node and node:IsA("GuiObject") do
				if node:IsA("ScrollingFrame") and scrolls(node) then
					local n, up = 0, node.Parent
					while up do
						n, up = n + 1, up.Parent
					end
					if n > depth then
						best, depth = node, n
					end
					break
				end
				node = node.Parent
			end
		end
		if not best or held[best] then
			return
		end
		local m = state(best)
		m.moves = {}
		for _, axis in AXES do
			local a = m[axis]
			a.speed, a.back, a.free, a.shown = 0, nil, 0, nil
		end
		local finger = { frame = best, start = at, at = at, seen = at, moved = env.time(), dt = 1 / 60 }
		fingers[input] = fingers[input] or {}
		fingers[input][id] = finger
		held[best] = finger
		if not conn then
			-- Listening keeps the frames coming.
			conn, host.phases.scroll = heartbeat:Connect(function() end), step
		end
	end
	function host.touchScroll.move(input, id, at)
		local finger = fingers[input] and fingers[input][id]
		if finger then
			finger.at, finger.glide = at, nil
		end
	end
	-- Moves a finger evenly over some seconds, for headless.gesture.
	function host.touchScroll.glide(input, id, to, time)
		local finger = fingers[input] and fingers[input][id]
		if finger and time > 0 then
			finger.glide = { start = finger.at, finish = to, from = env.time(), time = time }
		end
	end
	function host.touchScroll.scrolling(input, id)
		local finger = fingers[input] and fingers[input][id]
		return finger ~= nil and finger.scrolling == true
	end
	-- Takes the finger from the frame it was to scroll.
	function host.touchScroll.leave(input, id)
		local finger = fingers[input] and fingers[input][id]
		if finger then
			fingers[input][id], held[finger.frame] = nil, nil
		end
	end
	function host.touchScroll.up(input, id, at)
		local finger = fingers[input] and fingers[input][id]
		if finger then
			finger.at, finger.glide, finger.lifted = at, nil, true
			fingers[input][id] = nil
		end
	end

	-- The finger's speed while coasting: up is negative, and the canvas goes the other way.
	method("ScrollingFrame", "GetScrollVelocity", function(sf)
		local m = moving[sf]
		return if m and not held[sf] then Vector2.new(m.X.speed, m.Y.speed) else Vector2.zero
	end)
	method("ScrollingFrame", "ResetScrollVelocity", function(sf)
		local m = moving[sf]
		if m then
			m.X.speed, m.Y.speed = 0, 0
		end
	end)
end
