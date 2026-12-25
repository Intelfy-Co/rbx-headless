-- Scrolling a ScrollingFrame with a finger, as measured in Studio on 2026-12-25. The
-- canvas follows the finger once it is some 12 pixels (more than 11.4) from where it
-- touched down, without those pixels. From then on the finger is the frame's: the
-- objects under it hear nothing until it lifts. Lifted, the frame coasts at the speed
-- of the finger's last moves.
return function(host, env, heartbeat)
	local method = host.method
	-- How far a finger goes before it scrolls, the slowest release that coasts, how long
	-- a finger can rest and still throw, and the speed at which coasting ends.
	local START, SLOWEST, REST, STOP = 11.5, 100, 0.3, 18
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
	-- Whether some axis has canvas beyond the window.
	local function scrolls(sf)
		local most = host.canvasLimit(sf)
		return (along(sf, "X") and most.X > 0) or (along(sf, "Y") and most.Y > 0)
	end
	-- Whether a finger that went mostly along an axis scrolls the frame.
	local function takes(sf, axis)
		local most = host.canvasLimit(sf)[axis]
		return along(sf, axis) and (most > 0 or elastic(sf, most))
	end
	-- How far the canvas shows past an end for a finger d pixels past it, and back.
	local function lag(d, size)
		return 0.55 * d / (1 + 0.55 * d / size)
	end
	local function unlag(shown, size)
		return shown / math.max(0.55 * (1 - shown / size), 1e-3)
	end
	-- Only these moves may leave the canvas past its ends.
	local function put(sf, x, y)
		local at, most = Vector2.new(x, y), host.canvasLimit(sf)
		host.pulled[sf] = if x < 0 or y < 0 or x > most.X or y > most.Y then true else nil
		if sf.CanvasPosition ~= at then
			sf.CanvasPosition = at
		end
	end

	-- The canvas along one axis under a finger that moved it by `by`. Past an end it
	-- follows until it is as far as it lags for all the finger's way there: `over` is
	-- that way, with the whole of the move that crossed the end, and `far` its longest.
	-- `only` counts the way without moving the canvas, as for a finger that has yet to
	-- scroll.
	local function drag(sf, a, axis, by, only)
		local now, most = sf.CanvasPosition[axis], host.canvasLimit(sf)[axis]
		if not along(sf, axis) or by == 0 then
			return now
		end
		local to = now + by
		local past = if to < 0 then -to elseif to > most then to - most else 0
		if past == 0 or not elastic(sf, most) then
			if not only then
				a.over = 0
			end
			return math.clamp(to, 0, most)
		end
		local side = if to < 0 then -1 else 1
		local was = if side < 0 then now < 0 else now > most
		a.over = if was then a.over + by * side else math.abs(by)
		a.far = math.max(a.far, a.over)
		if only then
			return now
		end
		past = math.min(past, lag(a.far, math.max(sf.AbsoluteSize[axis], 1)))
		return if side < 0 then -past else most + past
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
		if over == 0 or (not a.back and math.abs(over) <= 1) then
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
			m = { X = { speed = 0, over = 0, far = 0 }, Y = { speed = 0, over = 0, far = 0 }, moves = {} }
			moving[sf] = m
		end
		return m
	end

	local starts, step

	-- The speed a frame is let go at: 1.28 times the average of its last five moves, over
	-- the time from the finger's event before each. One let go past an end only springs
	-- back, without the speed of either axis.
	local function release(sf, finger, now)
		local m = state(sf)
		local moves, by, time = m.moves, Vector2.zero, 0
		-- A finger that did not scroll it throws it by all its way.
		if #moves == 0 then
			local way = finger.at - finger.start
			local x, y = math.abs(way.X), math.abs(way.Y)
			if way.Magnitude >= START and x ~= y and scrolls(sf) and takes(sf, if x > y then "X" else "Y") then
				table.insert(moves, { by = way, dt = math.max(finger.dt, 1 / 48) })
			end
		end
		for _, move in moves do
			by += move.by
			time += move.dt
		end
		m.moves = {}
		local at, most = sf.CanvasPosition, host.canvasLimit(sf)
		if at.X < 0 or at.Y < 0 or at.X > most.X or at.Y > most.Y then
			return
		end
		if time > 0 and now - finger.moved < REST then
			local speed = by / (0.78 * time)
			if speed.Magnitude >= SLOWEST then
				m.X.speed = if along(sf, "X") then speed.X else 0
				m.Y.speed = if along(sf, "Y") then speed.Y else 0
			end
		end
	end

	-- Whether a finger that is `way` from where it is counted from begins to scroll. It
	-- goes mostly along an axis that scrolls, but a frame whose canvas scrolls both ways
	-- only asks that its way across, added up over its moves, comes to more than 10
	-- pixels, so a finger that moves straight up or down does not scroll it before it
	-- lifts. One less than 11 pixels along either axis when it has gone far enough takes
	-- three more moves. The second result is whether the frame cannot go that way.
	function starts(sf, finger, way)
		local x, y = math.abs(way.X), math.abs(way.Y)
		finger.across += x
		if finger.unsure then
			finger.unsure = if x ~= y then finger.unsure + 1 else 0
			if finger.unsure < 3 then
				return false
			end
		elseif way.Magnitude < START then
			return false
		elseif math.max(x, y) < 11 then
			finger.unsure, finger.from, finger.across = 0, finger.at, 0
			return false
		end
		if not scrolls(sf) then
			return false, true
		elseif x == y then
			return false
		elseif host.canvasLimit(sf).X > 0 and along(sf, "X") and takes(sf, "Y") then
			return finger.across > 10.25
		end
		local go = takes(sf, if x > y then "X" else "Y")
		return go, not go
	end

	local function hold(input, id, sf, at)
		local m = state(sf)
		m.moves = {}
		for _, axis in AXES do
			local a = m[axis]
			a.speed, a.back = 0, nil
			-- One caught past an end goes on from where it is.
			local now, most = sf.CanvasPosition[axis], host.canvasLimit(sf)[axis]
			local past = math.max(-now, now - most, 0)
			a.over = unlag(past, math.max(sf.AbsoluteSize[axis], 1))
			a.far = a.over
		end
		local finger = { id = id, input = input, frame = sf, start = at, at = at, seen = at, from = at, across = 0, by = Vector2.zero, dt = 1 / 60, moved = env.time() }
		fingers[input] = fingers[input] or {}
		fingers[input][id] = finger
		held[sf] = finger
		if not conn then
			-- Listening keeps the frames coming.
			conn, host.phases.scroll = heartbeat:Connect(function() end), step
		end
	end
	-- The nearest ScrollingFrame from an object up, itself included.
	local function above(o)
		while o and o:IsA("GuiObject") do
			if o:IsA("ScrollingFrame") and o.ScrollingEnabled then
				return o
			end
			o = o.Parent
		end
		return nil
	end
	-- A frame that cannot go the finger's way hands it to the nearest one around it that
	-- can. Those between hear the finger from then on. One around it that is not enabled
	-- takes the finger and does nothing with it.
	local function pass(finger)
		local sf, input, id = finger.frame, finger.input, finger.id
		local way = finger.at - finger.from
		local axis = if math.abs(way.X) > math.abs(way.Y) then "X" else "Y"
		local between, o = {}, sf.Parent
		finger.refused = true
		while o and o:IsA("GuiObject") do
			if o:IsA("ScrollingFrame") then
				if not o.ScrollingEnabled then
					finger.refused, finger.swallowed = false, true
					break
				elseif not held[o] and scrolls(o) and takes(o, axis) then
					held[sf] = nil
					hold(input, id, o, finger.at)
					break
				end
				table.insert(between, o)
			end
			o = o.Parent
		end
		return between
	end
	local function follow(finger, now)
		local sf = finger.frame
		if finger.glide then
			local g = finger.glide
			local part = math.clamp((now - g.from) / g.time, 0, 1)
			finger.at = g.start:Lerp(g.finish, part)
		end
		if finger.at == finger.seen then
			return
		end
		local m = state(sf)
		if finger.scrolling then
			local by, last = finger.at - finger.seen, m.moves[#m.moves]
			if last and now == finger.moved then
				last.by += by
			else
				table.insert(m.moves, { by = by, dt = math.max(now - finger.moved, 1e-3) })
			end
			if #m.moves > 5 then
				table.remove(m.moves, 1)
			end
			put(sf, drag(sf, m.X, "X", -by.X), drag(sf, m.Y, "Y", -by.Y))
		elseif not finger.lifted then
			local by, way = finger.at - finger.seen, finger.at - finger.start
			local go, never = starts(sf, finger, finger.at - finger.from)
			local between
			if never and finger.refused == nil then
				between = pass(finger)
				if held[sf] ~= finger then
					return between
				end
			end
			if not finger.unsure then
				drag(sf, m.X, "X", -way.X, true)
				drag(sf, m.Y, "Y", -way.Y, true)
			end
			if now ~= finger.moved then
				finger.dt = math.max(now - finger.moved, 1e-3)
			end
			if go then
				finger.scrolling, finger.refused = true, nil
				-- One that hesitated has only its last two moves behind it.
				local far = if finger.unsure then by + finger.by else way
				m.X.far, m.Y.far = math.max(m.X.far, math.abs(far.X)), math.max(m.Y.far, math.abs(far.Y))
				table.insert(m.moves, { by = far, dt = finger.dt })
			end
			finger.by = by
			finger.seen, finger.moved = finger.at, now
			return between
		end
		finger.seen, finger.moved = finger.at, now
	end

	function step(dt)
		local now = env.time()
		local lifted = {}
		for sf, finger in held do
			if host.isDestroyed(sf) then
				held[sf] = nil
				rest(sf)
				continue
			end
			follow(finger, now)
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

	-- A finger touches down, moves and lifts. It is held by the nearest ScrollingFrame
	-- around the topmost object under it, which stops coasting, but an Active object
	-- other than a button or TextBox keeps the finger. The result is whether one holds it.
	host.touchScroll = {}
	function host.touchScroll.down(input, id, at, list)
		for _, o in list do
			if o.Active and not (o:IsA("ScrollingFrame") or o:IsA("GuiButton") or o:IsA("TextBox")) then
				return false
			end
			local sf = above(o)
			if sf then
				if held[sf] then
					return false
				end
				hold(input, id, sf, at)
				return true
			elseif o.Active then
				return false
			end
		end
		return false
	end
	function host.touchScroll.free(sf)
		return held[sf] == nil
	end
	-- Whether a frame that the finger has come back to takes it, from there.
	function host.touchScroll.meet(input, id, at, sf)
		if held[sf] or not sf.ScrollingEnabled then
			return false
		end
		hold(input, id, sf, at)
		return true
	end
	-- Results are whether the finger is a frame's, and frames that hear it from now on.
	function host.touchScroll.move(input, id, at)
		local finger = fingers[input] and fingers[input][id]
		if not finger then
			return false
		end
		finger.at, finger.glide = at, nil
		local between = follow(finger, env.time())
		finger = fingers[input][id]
		return finger ~= nil and not finger.refused, between
	end
	-- Moves a finger evenly over some seconds, for headless.gesture.
	function host.touchScroll.glide(input, id, to, time)
		local finger = fingers[input] and fingers[input][id]
		if finger and time > 0 then
			finger.glide = { start = finger.at, finish = to, from = env.time(), time = time }
		end
	end
	-- Takes the finger from the frame that holds it.
	function host.touchScroll.leave(input, id)
		local finger = fingers[input] and fingers[input][id]
		if finger then
			fingers[input][id], held[finger.frame] = nil, nil
		end
	end
	function host.touchScroll.swallowed(input, id)
		local finger = fingers[input] and fingers[input][id]
		return finger ~= nil and finger.swallowed == true
	end
	function host.touchScroll.scrolling(input, id)
		local finger = fingers[input] and fingers[input][id]
		if finger and (host.isDestroyed(finger.frame) or not finger.frame.ScrollingEnabled) then
			host.touchScroll.leave(input, id)
			return false
		end
		return finger ~= nil and finger.scrolling == true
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
