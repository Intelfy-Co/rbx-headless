-- Particle emitters' live particles and billboards' camera distances, as scripts and tests
-- can observe them; plumes.luau draws them. Change listeners
-- read raw properties, since they run inside whatever code made the change.
return function(host, env, heartbeat)
	local method, headless = host.method, env.headless
	local derive, raw = host.derive, host.rawGet
	local function call(o, name, ...)
		return raw(o, name)(o, ...)
	end
	local function number(key, kind)
		return function(_, v)
			if type(v) ~= "number" then
				error(`Unable to assign property {key}. {kind} expected, got {typeof(v)}`, 0)
			end
		end
	end
	local function stored(key)
		return function(o)
			local ok, v = pcall(raw, o, key)
			return if ok and type(v) == "number" then v else 0
		end
	end

	-- Each emitter keeps its live particles as expiry times on its own clock, which
	-- runs at its TimeScale. Between changes the clock, Rate's emission and expiry are
	-- worked out from the settings the emitter had, so nothing steps each frame.
	local emitters, flowing, flowTick = {}, {}, nil
	local sparks = host.sparks(host, env)
	host.sparks = sparks
	host.embers = host.embers(host, env, heartbeat)
	local rng = env.Random.new(host.seed + 5851)
	local function inWorld(e)
		local parent = raw(e, "Parent")
		-- A 2D emitter needs a GuiObject that is on screen: in a PlayerGui or a Workspace.
		if parent ~= nil and raw(e, "ClassName") == "ParticleEmitter2D" then
			return call(parent, "IsA", "GuiObject")
				and call(parent, "FindFirstAncestorWhichIsA", "LayerCollector") ~= nil
				and (call(parent, "FindFirstAncestorOfClass", "PlayerGui") or call(parent, "FindFirstAncestorOfClass", "Workspace"))
					~= nil
		end
		return parent ~= nil
			and (call(parent, "IsA", "BasePart") or call(parent, "IsA", "Attachment"))
			and call(parent, "FindFirstAncestorOfClass", "Workspace") ~= nil
	end
	local advance
	-- What a write of its own can change, which leaves where it is and what pushes it.
	local OWN = { Enabled = true, Rate = true, TimeScale = true, Lifetime = true }
	local function settings(e, state, key)
		state.enabled, state.rate = raw(e, "Enabled") == true, math.max(raw(e, "Rate"), 0)
		state.scale, state.life = math.clamp(raw(e, "TimeScale"), 0, 1), raw(e, "Lifetime")
		if not OWN[key] then
			state.inWorld = inWorld(e)
		end
		if state.seen then
			if not OWN[key] then
				state.forces = sparks.forces(e)
			end
			-- Particles start where the emitter is at the time.
			flowing[e] = if state.inWorld and state.enabled and state.rate > 0 then state else nil
			if flowing[e] and not flowTick then
				flowTick = heartbeat:Connect(function()
					for e, state in flowing do
						if host.isDestroyed(e) then
							flowing[e] = nil
						elseif state.pose and sparks.pose(e) ~= state.pose then
							advance(e, state)
						end
					end
					if not next(flowing) then
						flowTick:Disconnect()
						flowTick = nil
					end
				end)
			end
		end
	end
	local function lifetime(life)
		return life.Min + rng:NextNumber() * (life.Max - life.Min)
	end
	-- A particle that starts at a time on its emitter's clock.
	local function begin(e, state, born, at, size, moves)
		local p = { dies = born + lifetime(state.life) }
		if at then
			sparks.start(e, p, born, at, size, moves)
		end
		return p
	end
	-- Moves an emitter's state to now with the settings it had, then reads them again.
	function advance(e, state, key)
		-- A destroyed emitter has left its DataModel and holds nothing.
		if host.isDestroyed(e) then
			emitters[e] = nil
			flowing[e] = nil
			table.clear(state.particles)
			state.inWorld = false
			return
		end
		local now = host.clock()
		local step = (now - state.at) * state.scale
		local c0, c1 = state.clock, state.clock + step
		if state.inWorld and state.enabled and state.rate > 0 and step > 0 then
			local rate, life = state.rate, state.life
			local amount = state.carry + rate * step
			local n = math.floor(amount)
			-- Particle j leaves at c0 + (j - carry) / rate; ones already gone are skipped.
			local first = math.max(1, math.ceil(state.carry + rate * (c1 - life.Max - c0)))
			local at, size, moves
			if state.seen and n >= first then
				at, size, moves = sparks.pose(e)
			end
			for j = first, n do
				local born = c0 + (j - state.carry) / rate
				local there = at
				if at and state.pose and state.pose ~= at then
					there = state.pose:Lerp(at, (born - c0) / step)
				end
				table.insert(state.particles, begin(e, state, born, there, size, moves))
			end
			state.carry = amount - n
		end
		state.clock, state.at = c1, now
		local kept = {}
		for _, p in state.particles do
			if p.dies > c1 then
				table.insert(kept, p)
			end
		end
		state.particles = kept
		if state.seen and state.inWorld then
			state.pose = sparks.pose(e)
			if state.moved then
				state.moved = nil
				sparks.settle(kept, state.forces, c1, state.pose)
			end
		end
		settings(e, state, key)
		if not state.inWorld then
			table.clear(state.particles)
		end
	end
	-- An emitter is seen when it or an ancestor gets a parent, or when a script uses
	-- it. One already in a Workspace when first seen has emitted since its DataModel
	-- started.
	local function emitter(e, new)
		local state = emitters[e]
		if state then
			advance(e, state)
			return state
		end
		state = { clock = 0, carry = 0, particles = {}, at = host.clock() }
		if host.isDestroyed(e) then
			state.inWorld = false
			return state
		end
		-- Only clients show them.
		state.seen = raw(e, "ClassName") == "ParticleEmitter" and host.contextOf ~= nil and host.contextOf(e) ~= nil
		settings(e, state)
		if state.inWorld then
			local dm = call(e, "FindFirstAncestorOfClass", "DataModel")
			state.at = if new then host.clock() else (host.connectedAt and dm and host.connectedAt[dm]) or 0
			advance(e, state)
		end
		emitters[e] = state
		return state
	end
	local WATCHED = { Enabled = true, Rate = true, TimeScale = true, Lifetime = true, Parent = true }
	-- What pushes the particles there are, from now on.
	local PUSHES = { Drag = true, Acceleration = true, WindAffectsDrag = true }

	-- A billboard's CurrentDistance signals fire on clients when it moves to another
	-- DistanceStep. Heartbeat is watched only while such a billboard exists.
	local billboards, watching = {}, nil
	local distance
	local function step()
		local any = false
		for gui, state in billboards do
			if host.isDestroyed(gui) then
				billboards[gui] = nil
				continue
			end
			local dm = gui:FindFirstAncestorOfClass("DataModel")
			if dm == nil or dm == game or gui.DistanceStep <= 0 then
				state.last = nil
				continue
			end
			any = true
			local d = distance(gui, gui.DistanceStep)
			if state.last ~= nil and d ~= state.last then
				host.event(gui, "CurrentDistance"):fire()
				host.event(gui, "Changed"):fire("CurrentDistance")
			end
			state.last = d
		end
		if not any and watching then
			watching:Disconnect()
			watching = nil
		end
	end
	local function watchBillboard(gui, last)
		billboards[gui] = { last = last }
		if not watching then
			watching = heartbeat:Connect(step)
		end
	end

	local function see(obj, new)
		if call(obj, "IsA", "ParticleEmitter") or call(obj, "IsA", "ParticleEmitter2D") then
			emitter(obj, new)
		elseif call(obj, "IsA", "BillboardGui") and not billboards[obj] and stored("DistanceStep")(obj) > 0 then
			watchBillboard(obj, nil)
		elseif call(obj, "IsA", "Trail") then
			host.seeTrail(obj)
		end
	end
	local moves = 0
	host.watchChanges(function(o, key)
		local state = emitters[o]
		if state and state.seen and PUSHES[key] then
			state.moved = true
			advance(o, state)
		elseif key == "GlobalWind" then
			for e, s in emitters do
				if s.seen and raw(e, "WindAffectsDrag") then
					s.moved = true
					advance(e, s)
				end
			end
		elseif state and WATCHED[key] then
			advance(o, state, key)
		end
		if key ~= "Parent" then
			return
		end
		-- Now and then those destroyed below another are let go.
		moves += 1
		if moves > 1000 then
			moves = 0
			for e in emitters do
				if host.isDestroyed(e) then
					emitters[e] = nil
				end
			end
		end
		local gone = raw(o, "Parent") == nil
		if gone and next(emitters) == nil then
			return
		elseif not (gone or state) then
			see(o, true)
		end
		if
			call(o, "FindFirstChildWhichIsA", "ParticleEmitter", true)
			or call(o, "FindFirstChildWhichIsA", "ParticleEmitter2D", true)
			or call(o, "FindFirstChildWhichIsA", "BillboardGui", true)
			or call(o, "FindFirstChildWhichIsA", "Trail", true)
		then
			-- Emitters below a moved instance may have left or entered the Workspace.
			for _, d in call(o, "GetDescendants") do
				local s = emitters[d]
				if s then
					advance(d, s)
				elseif not gone then
					see(d, true)
				end
			end
		end
	end, {
		Enabled = true,
		Rate = true,
		TimeScale = true,
		Lifetime = true,
		Parent = true,
		Drag = true,
		Acceleration = true,
		WindAffectsDrag = true,
		GlobalWind = true,
	}, function(class, key)
		return key == "GlobalWind"
			or class == "ParticleEmitter"
			or class == "ParticleEmitter2D"
			or class == "BillboardGui"
			or class == "Trail"
			or key == "Parent" and "inside"
	end)

	-- Emit adds particles, 16 by default, to an emitter in the Workspace, each living
	-- a random time in its Lifetime range on the emitter's clock. headless.emitted
	-- counts them all. The server's Emit and Clear reach every client's copy as well.
	local function emit(e, n)
		local state = emitter(e)
		if state.inWorld then
			local at, size, moves
			if state.seen then
				at, size, moves = sparks.pose(e)
			end
			for _ = 1, n do
				table.insert(state.particles, begin(e, state, state.clock, at, size, moves))
			end
		end
	end
	for _, class in { "ParticleEmitter", "ParticleEmitter2D" } do
		method(class, "Emit", function(e, n)
			n = if n == nil then 16 else n
			if type(n) ~= "number" then
				error(`Unable to cast {typeof(n)} to int`, 2)
			end
			n = math.max(0, math.floor(n))
			headless.emitted = (headless.emitted or 0) + n
			emit(e, n)
			if host.echo then
				host.echo(e, function(copy)
					emit(copy, n)
				end)
			end
		end)
		method(class, "Clear", function(e)
			table.clear(emitter(e).particles)
			if host.echo then
				host.echo(e, function(copy)
					table.clear(emitter(copy).particles)
				end)
			end
		end)
	end
	-- What a camera sees of an emitter's particles.
	function host.particlesOf(e, camera)
		local state = emitter(e)
		if not state.seen or not state.inWorld then
			return {}, {}
		end
		return sparks.quads(e, state.particles, state.forces, state.clock, camera)
	end
	-- How many particles an emitter has alive.
	function headless.particles(e)
		assert(
			typeof(e) == "Instance" and (e:IsA("ParticleEmitter") or e:IsA("ParticleEmitter2D")),
			"Expected a ParticleEmitter"
		)
		return #emitter(e).particles
	end
	derive("ParticleEmitter", {
		LocalTransparencyModifier = { stored("LocalTransparencyModifier"), number("LocalTransparencyModifier", "number") },
	})

	-- CurrentDistance is the distance in studs from the billboard's DataModel's
	-- CurrentCamera to its Adornee, or else its parent part or attachment, rounded
	-- down to a multiple of DistanceStep when that is above 0, and 0 on the server and
	-- without a camera or adornee. Offsets are not added. A write is overwritten by the next reading.
	local function target(gui)
		local adornee = gui.Adornee or gui.Parent
		if adornee == nil then
			return nil
		elseif adornee:IsA("BasePart") then
			return adornee.Position
		elseif adornee:IsA("Attachment") then
			return adornee.WorldPosition
		elseif adornee:IsA("Model") then
			return adornee:GetPivot().Position
		end
		return nil
	end
	function distance(gui, stepSize)
		local dm = gui:FindFirstAncestorOfClass("DataModel")
		-- The server sees through no camera.
		if dm == env.game then
			return 0
		end
		local camera = dm and dm:FindFirstChildOfClass("Workspace")
		camera = camera and camera.CurrentCamera
		local at = target(gui)
		if not camera or not at then
			return 0
		end
		local d = (at - camera.CFrame.Position).Magnitude
		return if stepSize > 0 then math.floor(d / stepSize) * stepSize else d
	end
	local setStep = number("DistanceStep", "float")
	derive("BillboardGui", {
		DistanceStep = {
			stored("DistanceStep"),
			function(o, v)
				setStep(o, v)
				-- The signals report changes from the distance at this step.
				if v > 0 then
					watchBillboard(o, distance(o, v))
				end
			end,
		},
		CurrentDistance = {
			function(gui)
				return distance(gui, gui.DistanceStep)
			end,
			function(o, v)
				number("CurrentDistance", "float")(o, v)
				return true
			end,
		},
	})

	-- Beam texture cycles and trail segments; src/plumes.luau draws them.
	do
		-- A beam's texture offset starts at 0 when the beam is first seen and runs
		-- back TextureSpeed cycles a second, the inverse of the offset Roblox
		-- documents, wrapping at 0 and 1. A speed change keeps the offset reached.
		local beams = {}
		local function beam(b)
			local s = beams[b]
			if not s then
				s = { offset = 0, at = host.clock(), speed = raw(b, "TextureSpeed") }
				beams[b] = s
			end
			return s
		end
		local function offsetOf(b)
			local s = beam(b)
			return (s.offset - s.speed * (host.clock() - s.at)) % 1
		end
		method("Beam", "SetTextureOffset", function(b, offset)
			offset = if offset == nil then 0 else offset
			if type(offset) ~= "number" then
				error(`Unable to cast {typeof(offset)} to float`, 2)
			end
			-- Without a Texture there is no cycle to set.
			if raw(b, "Texture") == "" then
				return
			end
			local s = beam(b)
			s.offset, s.at = offset % 1, host.clock()
		end)
		-- The current offset of a beam's texture cycle, from 0 up to 1.
		function headless.textureOffset(b)
			assert(typeof(b) == "Instance" and b:IsA("Beam"), "Expected a Beam")
			return offsetOf(b)
		end

		-- A trail draws while it is Enabled and it and both attachments are in a
		-- Workspace. Each frame in which either attachment has moved at least
		-- MinLength since the last segment's end adds a segment, as long as the
		-- further of the two moved; segments expire after Lifetime, read live, the
		-- oldest are erased past MaxLength when that is above 0, counting the piece from
		-- the last segment's end to where the attachments are now, and changing an
		-- attachment removes them all. Trails step each frame only while one draws or
		-- has segments.
		local trails, ticking = {}, nil
		local function inWorkspace(o)
			return o ~= nil and call(o, "FindFirstAncestorOfClass", "Workspace") ~= nil
		end
		local function drawing(t)
			local a0, a1 = raw(t, "Attachment0"), raw(t, "Attachment1")
			return raw(t, "Enabled") == true and inWorkspace(t) and inWorkspace(a0) and inWorkspace(a1)
		end
		local function trail(t)
			local s = trails[t]
			if not s then
				s = { segments = {}, a0 = raw(t, "Attachment0"), a1 = raw(t, "Attachment1") }
				trails[t] = s
			end
			return s
		end
		local function ends(t)
			return raw(t, "Attachment0").WorldPosition, raw(t, "Attachment1").WorldPosition
		end
		local function stepTrail(t, s, now)
			local a0, a1 = raw(t, "Attachment0"), raw(t, "Attachment1")
			if a0 ~= s.a0 or a1 ~= s.a1 then
				table.clear(s.segments)
				s.a0, s.a1, s.last, s.live = a0, a1, nil, 0
			end
			local life, kept = raw(t, "Lifetime"), {}
			for _, seg in s.segments do
				if now - seg.born < life then
					table.insert(kept, seg)
				end
			end
			s.segments = kept
			if drawing(t) then
				local p0, p1 = ends(t)
				if s.last then
					local d = math.max((p0 - s.last[1]).Magnitude, (p1 - s.last[2]).Magnitude)
					if d > 0 and d >= raw(t, "MinLength") then
						local new = { p0, p1, born = now, far = s.last.far + d }
						table.insert(s.segments, { born = now, length = d, from = s.last, to = new })
						s.last, d = new, 0
					end
					s.live = d
				else
					s.last, s.live = { p0, p1, born = now, far = 0 }, 0
				end
			else
				s.last, s.live = nil, 0
			end
			local maxLength = raw(t, "MaxLength")
			if maxLength > 0 then
				local total = s.live
				for _, seg in s.segments do
					total += seg.length
				end
				while total > maxLength and #s.segments > 0 do
					total -= table.remove(s.segments, 1).length
				end
			end
			return s.last ~= nil or #s.segments > 0
		end
		local function tick()
			local now, busy = host.clock(), false
			for t, s in trails do
				if host.isDestroyed(t) then
					trails[t] = nil
				elseif stepTrail(t, s, now) then
					busy = true
				end
			end
			if not busy and ticking then
				ticking:Disconnect()
				ticking = nil
			end
		end
		local function wake()
			if ticking then
				return
			end
			for t, s in trails do
				if not host.isDestroyed(t) and (#s.segments > 0 or drawing(t)) then
					ticking = heartbeat:Connect(tick)
					return
				end
			end
		end
		host.seeTrail = function(t)
			trail(t)
			wake()
		end
		method("Trail", "Clear", function(t)
			local s = trail(t)
			table.clear(s.segments)
			if drawing(t) then
				local p0, p1 = ends(t)
				s.last, s.live = { p0, p1, born = host.clock(), far = 0 }, 0
			end
		end)
		-- What a trail is drawn from: lists of places, oldest first, each the two ends, when
		-- it was laid (`born`) and how far the trail had come by then (`far`).
		function host.trailOf(t)
			local s, lists = trail(t), {}
			local before
			for _, seg in s.segments do
				if seg.from ~= before then
					table.insert(lists, { seg.from })
				end
				table.insert(lists[#lists], seg.to)
				before = seg.to
			end
			if s.last and drawing(t) then
				local p0, p1 = ends(t)
				local d = math.max((p0 - s.last[1]).Magnitude, (p1 - s.last[2]).Magnitude)
				if d > 0 then
					if s.last ~= before then
						table.insert(lists, { s.last })
					end
					table.insert(lists[#lists], { p0, p1, born = host.clock(), far = s.last.far + d })
				end
			end
			return lists
		end
		-- How many segments a trail has, and their length in studs.
		function headless.trailSegments(t)
			assert(typeof(t) == "Instance" and t:IsA("Trail"), "Expected a Trail")
			local s, total = trail(t), 0
			for _, seg in s.segments do
				total += seg.length
			end
			return #s.segments, total
		end
		local TRAIL = { Enabled = true, Attachment0 = true, Attachment1 = true, Parent = true }
		host.watchChanges(function(o, key)
			if key == "TextureSpeed" and beams[o] then
				local s = beams[o]
				s.offset, s.at, s.speed = (s.offset - s.speed * (host.clock() - s.at)) % 1, host.clock(), raw(o, "TextureSpeed")
			elseif TRAIL[key] and trails[o] then
				wake()
			elseif key == "Parent" and next(trails) then
				-- An attachment may have entered a Workspace.
				wake()
			end
		end, { TextureSpeed = true, Enabled = true, Attachment0 = true, Attachment1 = true, Parent = true })
	end

	-- Videos. A VideoFrame's Video loads when headless.videos gives it an entry, keyed
	-- by the content ID or the asset number: a length in seconds, or a table with
	-- length and resolution. A Video set during the session loads on the next frame
	-- and fires Loaded; videos already in the place have loaded. Once loaded, IsLoaded
	-- is true and TimeLength and Resolution come from the entry. Play and setting
	-- Playing to true play from TimePosition, or from the start once at the end, and
	-- Pause and setting Playing to false pause; as in Studio, Played and Paused fire
	-- only for a loaded video. Playback runs on the virtual clock: TimePosition
	-- advances each frame, a Looped video wraps and fires DidLoop, and any other stops
	-- at its end and fires Ended. Volume is kept within 0 and 10, as in Studio. Nothing
	-- is shown or heard.
	do
		for _, name in { "Loaded", "Played", "Paused", "Ended", "DidLoop" } do
			host.property("VideoFrame", name, function(o)
				return host.event(o, name)
			end)
		end
		local videos, clock = {}, nil
		local function entryOf(id)
			if type(id) ~= "string" or id == "" then
				return nil
			end
			local list = headless.videos or {}
			local entry = list[id] or list[tonumber(string.match(id, "%d+$") or "")]
			if type(entry) == "number" then
				return { length = entry }
			end
			return if type(entry) == "table" and type(entry.length) == "number" then entry else nil
		end
		host.videoEntry = entryOf
		local function stateOf(v)
			local s = videos[v]
			if not s then
				s = { loaded = entryOf(raw(v, "Video")) ~= nil, playing = raw(v, "Playing") }
				videos[v] = s
			end
			return s
		end
		local function loaded(v)
			return stateOf(v).loaded and entryOf(raw(v, "Video")) ~= nil
		end
		local function signal(v, key)
			host.event(v, key):fire()
			host.event(v, "Changed"):fire(key)
		end
		local function tick(dt)
			local busy = false
			for v, s in videos do
				if host.isDestroyed(v) then
					videos[v] = nil
					continue
				end
				local entry = entryOf(raw(v, "Video"))
				if not (s.playing and s.loaded and entry and entry.length > 0) then
					continue
				end
				busy = true
				local id, length = raw(v, "Video"), entry.length
				local at = v.TimePosition + dt
				if at >= length and v.Looped then
					v.TimePosition = at % length
					v.DidLoop:fire(id)
				elseif at >= length then
					v.TimePosition = length
					s.playing = false
					s.internal = true
					v.Playing = false
					s.internal = nil
					v.Ended:fire(id)
				else
					v.TimePosition = at
				end
			end
			if not busy and clock then
				clock:Disconnect()
				clock = nil
			end
		end
		local function run()
			clock = clock or heartbeat:Connect(tick)
		end
		-- Playing changes from scripts fire Played or Paused for a loaded video.
		local function setPlaying(v, on)
			local s = stateOf(v)
			local was = s.playing
			s.playing = on
			if on and loaded(v) then
				local length = entryOf(raw(v, "Video")).length
				if length > 0 and v.TimePosition >= length then
					v.TimePosition = 0
				end
			end
			if raw(v, "Playing") ~= on then
				s.internal = true
				v.Playing = on
				s.internal = nil
			end
			if was ~= on and loaded(v) then
				local id = raw(v, "Video")
				if on then
					v.Played:fire(id)
				else
					v.Paused:fire(id)
				end
			end
			if on then
				run()
			end
		end
		method("VideoFrame", "Play", function(v)
			setPlaying(v, true)
		end)
		method("VideoFrame", "Pause", function(v)
			setPlaying(v, false)
		end)
		local afterPlaying = host.afterWrite.Playing
		host.afterWrite.Playing = function(o, value, ...)
			if afterPlaying then
				afterPlaying(o, value, ...)
			end
			if o.ClassName == "VideoFrame" and not stateOf(o).internal then
				setPlaying(o, value == true)
			end
		end
		local function reload(o)
			local s = stateOf(o)
			local id = raw(o, "Video")
			local was = s.loaded
			s.loaded, s.pending = false, id
			if was then
				signal(o, "IsLoaded")
				signal(o, "TimeLength")
				signal(o, "Resolution")
			end
			env.task.defer(function()
				if s.pending ~= id or raw(o, "Video") ~= id or host.isDestroyed(o) then
					return
				end
				s.pending = nil
				if id ~= "" and not entryOf(id) then
					host.limit("missingVideo")
				elseif entryOf(id) then
					s.loaded = true
					signal(o, "IsLoaded")
					signal(o, "TimeLength")
					signal(o, "Resolution")
					o.Loaded:fire(id)
					if s.playing then
						run()
					end
				end
			end)
		end
		for _, key in { "Video", "VideoContent" } do
			local before = host.afterWrite[key]
			host.afterWrite[key] = function(o, ...)
				if before then
					before(o, ...)
				end
				if o.ClassName == "VideoFrame" then
					reload(o)
				end
			end
		end
		derive("VideoFrame", {
			IsLoaded = { loaded },
			TimeLength = {
				function(v)
					return if loaded(v) then entryOf(raw(v, "Video")).length else 0
				end,
			},
			Resolution = {
				function(v)
					local entry = loaded(v) and entryOf(raw(v, "Video"))
					return if entry and typeof(entry.resolution) == "Vector2" then entry.resolution else Vector2.zero
				end,
			},
			Volume = {
				function(v)
					return raw(v, "Volume")
				end,
				function(v, n)
					number("Volume", "float")(v, n)
					local clamped = math.clamp(n, 0, 10)
					if clamped ~= n then
						v.Volume = clamped
						return true
					end
					return nil
				end,
			},
		})
	end

	-- Material overrides. Each MaterialService keeps the MaterialVariant name that
	-- overrides each base material, its own name until SetBaseMaterialOverride
	-- changes it, or the (Material)Name property a place saved. A client reads the
	-- server's names until it sets its own, as the properties replicate. Neon, Glass,
	-- ForceField, Air and Water cannot be overridden, as in Studio. Overrides change
	-- nothing else, since nothing is rendered.
	do
		local UNSUPPORTED = { Neon = true, Glass = true, ForceField = true, Air = true, Water = true }
		local names = {}
		local function shown(v)
			return if type(v) == "number" then "double" else typeof(v)
		end
		local function material(v, name)
			local item
			if typeof(v) == "EnumItem" and v.EnumType == Enum.Material then
				item = v
			elseif type(v) == "string" then
				item = (Enum.Material :: any)[v]
			elseif type(v) == "number" then
				item = Enum.Material:FromValue(v)
			end
			if not item then
				error(`Unable to cast {shown(v)} to Material`, 3)
			elseif UNSUPPORTED[item.Name] then
				error(`{name} failed: Material '{item.Name}' is not supported.`, 3)
			end
			return item
		end
		local function override(ms, item)
			local own = names[ms]
			if own and own[item] ~= nil then
				return own[item]
			end
			local original = host.original and host.original(ms)
			if original and original ~= ms then
				return override(original, item)
			end
			local ok, saved = pcall(raw, ms, item.Name .. "Name")
			return if ok and type(saved) == "string" and saved ~= "" then saved else item.Name
		end
		method("MaterialService", "GetBaseMaterialOverride", function(ms, m)
			return override(ms, material(m, "GetBaseMaterialOverride"))
		end)
		method("MaterialService", "SetBaseMaterialOverride", function(ms, m, name)
			local item = material(m, "SetBaseMaterialOverride")
			if type(name) == "number" then
				name = tostring(name)
			elseif type(name) ~= "string" then
				error(`Unable to cast {shown(name)} to string`, 2)
			end
			names[ms] = names[ms] or {}
			names[ms][item] = name
		end)
		-- The first MaterialVariant under the service with that name and BaseMaterial.
		method("MaterialService", "GetMaterialVariant", function(ms, m, name)
			local item = material(m, "GetMaterialVariant")
			name = if type(name) == "number" then tostring(name) else name
			if type(name) ~= "string" then
				error(`Unable to cast {shown(name)} to string`, 2)
			end
			for _, o in ms:GetDescendants() do
				if o:IsA("MaterialVariant") and o.Name == name and o.BaseMaterial == item then
					return o
				end
			end
			return nil
		end)
	end

	-- Path2D splines. Control points are kept per path and written to its hidden
	-- PropertiesSerialize string, so Clone and clients' copies keep them; a place's
	-- saved points do not load, since Roblox does not document their encoding. Each
	-- pair of neighbouring points is a Bezier segment from one Position to the next,
	-- as Studio draws it: cubic through the first's RightTangent and the second's
	-- LeftTangent, quadratic through the one of them that is not zero, or straight
	-- when both are. A Closed path with at least 3 points joins the last to the first. Geometry is in pixels of the
	-- parent GuiBase2d's AbsoluteSize, and positions come back in scale of that size,
	-- as in Studio. t is clamped to 0..1 and spread evenly over the segments; the arc
	-- length forms map it by distance along the path, measured in 64 chords a segment.
	-- Tangents are each segment's derivative in pixels.
	do
		local MAX, CHORDS, TAG = 100, 256, "rbxh-path2d:"
		local paths = {}
		local function encode(list)
			local parts = {}
			for _, c in list do
				for _, u in { c.Position, c.LeftTangent, c.RightTangent } do
					table.insert(parts, string.format("%.17g,%.17g,%.17g,%.17g", u.X.Scale, u.X.Offset, u.Y.Scale, u.Y.Offset))
				end
			end
			return TAG .. table.concat(parts, ";")
		end
		local function decode(text)
			local list = {}
			if type(text) ~= "string" or string.sub(text, 1, #TAG) ~= TAG or #text == #TAG then
				return list
			end
			local udims = {}
			for chunk in string.gmatch(string.sub(text, #TAG + 1), "[^;]+") do
				local a, b, c, d = string.match(chunk, "([^,]+),([^,]+),([^,]+),([^,]+)")
				table.insert(udims, UDim2.new(tonumber(a), tonumber(b), tonumber(c), tonumber(d)))
			end
			for i = 1, #udims - 2, 3 do
				table.insert(list, env.Path2DControlPoint.new(udims[i], udims[i + 1], udims[i + 2]))
			end
			return list
		end
		local function pointsOf(path)
			local list = paths[path]
			if not list then
				local ok, saved = pcall(raw, path, "PropertiesSerialize")
				list = decode(if ok then saved else nil)
				paths[path] = list
			end
			return list
		end
		local function store(path, list)
			paths[path] = list
			pcall(host.rawSet, path, "PropertiesSerialize", encode(list))
			path.ControlPointChanged:fire()
		end
		host.property("Path2D", "ControlPointChanged", function(o)
			return host.event(o, "ControlPointChanged")
		end)
		local function index(v)
			if type(v) ~= "number" then
				error(`Unable to cast {if type(v) == "number" then "double" else typeof(v)} to int`, 3)
			end
			return math.modf(v)
		end
		local function point(v)
			if typeof(v) ~= "Path2DControlPoint" then
				error(`Unable to cast {typeof(v)} to Path2DControlPoint`, 3)
			end
			return v
		end
		local function bounds(name, path, i, last)
			if i < 1 or i > last then
				error(`Path2D:{name}() at index {i} access out of bounds`, 3)
			end
		end
		method("Path2D", "GetMaxControlPoints", function()
			return MAX
		end)
		method("Path2D", "GetControlPoints", function(path)
			return table.clone(pointsOf(path))
		end)
		method("Path2D", "GetControlPoint", function(path, i)
			i = index(i)
			local list = pointsOf(path)
			bounds("GetControlPoint", path, i, #list)
			return list[i]
		end)
		method("Path2D", "SetControlPoints", function(path, list)
			if type(list) ~= "table" then
				error(`Unable to cast {typeof(list)} to Array`, 2)
			end
			local new = {}
			for i, c in list do
				if i > MAX then
					break
				end
				new[i] = point(c)
			end
			store(path, new)
			if #list > MAX then
				error(`Path2D:SetControlPoints() only supports {MAX} control points.`, 2)
			end
		end)
		method("Path2D", "InsertControlPoint", function(path, i, c)
			i, c = index(i), point(c)
			local list = table.clone(pointsOf(path))
			bounds("InsertControlPoint", path, i, #list + 1)
			if #list >= MAX then
				error(`Path2D:InsertControlPoint() only supports {MAX} control points.`, 2)
			end
			table.insert(list, i, c)
			store(path, list)
		end)
		method("Path2D", "RemoveControlPoint", function(path, i)
			i = index(i)
			local list = table.clone(pointsOf(path))
			bounds("RemoveControlPoint", path, i, #list)
			table.remove(list, i)
			store(path, list)
		end)
		method("Path2D", "UpdateControlPoint", function(path, i, c)
			i, c = index(i), point(c)
			local list = table.clone(pointsOf(path))
			bounds("UpdateControlPoint", path, i, #list)
			list[i] = c
			store(path, list)
		end)

		-- Geometry, in pixels of the parent's size.
		local function sizeOf(path)
			local parent = path.Parent
			if not (parent and parent:IsA("GuiBase2d")) then
				error("Attempting to use Path2D with invalid parent", 3)
			end
			return parent.AbsoluteSize
		end
		local function pixels(u, size)
			return Vector2.new(u.X.Scale * size.X + u.X.Offset, u.Y.Scale * size.Y + u.Y.Offset)
		end
		local function segments(path, size)
			local list, out = pointsOf(path), {}
			local n = #list
			local last = if path.Closed and n >= 3 then n else n - 1
			for i = 1, last do
				local a, b = list[i], list[i % n + 1]
				local p0, p3 = pixels(a.Position, size), pixels(b.Position, size)
				local right, left = pixels(a.RightTangent, size), pixels(b.LeftTangent, size)
				local seg = { p0, p0 + right, p3 + left, p3 }
				seg.order = if right.Magnitude > 0 and left.Magnitude > 0 then 3 elseif right.Magnitude > 0 or left.Magnitude > 0 then 2 else 1
				if seg.order == 2 then
					seg.mid = if right.Magnitude > 0 then seg[2] else seg[3]
				end
				table.insert(out, seg)
			end
			return out
		end
		local function at(seg, u)
			local v = 1 - u
			if seg.order == 1 then
				return seg[1] * v + seg[4] * u
			elseif seg.order == 2 then
				return seg[1] * (v * v) + seg.mid * (2 * v * u) + seg[4] * (u * u)
			end
			return seg[1] * (v * v * v) + seg[2] * (3 * v * v * u) + seg[3] * (3 * v * u * u) + seg[4] * (u * u * u)
		end
		local function slope(seg, u)
			local v = 1 - u
			if seg.order == 1 then
				return seg[4] - seg[1]
			elseif seg.order == 2 then
				return (seg.mid - seg[1]) * (2 * v) + (seg[4] - seg.mid) * (2 * u)
			end
			return (seg[2] - seg[1]) * (3 * v * v) + (seg[3] - seg[2]) * (6 * v * u) + (seg[4] - seg[3]) * (3 * u * u)
		end
		local function query(name, path)
			if #pointsOf(path) < 2 then
				error(`Path2D:{name}() attempting to query with zero segments`, 0)
			end
			local size = sizeOf(path)
			local segs = segments(path, size)
			return segs, size
		end
		local function locate(segs, t)
			t = math.clamp(t, 0, 1)
			local scaled = t * #segs
			local i = math.min(math.floor(scaled), #segs - 1)
			return segs[i + 1], scaled - i
		end
		-- Cumulative chord lengths, to map a distance along the path to a segment.
		local function table_(segs)
			local marks, total = {}, 0
			for i, seg in segs do
				local prev = seg[1]
				for k = 1, CHORDS do
					local p = at(seg, k / CHORDS)
					total += (p - prev).Magnitude
					prev = p
					table.insert(marks, { total = total, seg = i, u = k / CHORDS })
				end
			end
			return marks, total
		end
		local function byLength(segs, t)
			local marks, total = table_(segs)
			local want = math.clamp(t, 0, 1) * total
			local before = { total = 0, seg = 1, u = 0 }
			for _, m in marks do
				if m.total >= want then
					local span = m.total - before.total
					local f = if span > 0 then (want - before.total) / span else 0
					if m.seg ~= before.seg then
						return segs[m.seg], f / CHORDS
					end
					return segs[m.seg], before.u + (m.u - before.u) * f
				end
				before = m
			end
			return segs[#segs], 1
		end
		local function asScale(p, size)
			return UDim2.fromScale(if size.X ~= 0 then p.X / size.X else 0, if size.Y ~= 0 then p.Y / size.Y else 0)
		end
		local function param(t)
			if type(t) ~= "number" then
				error(`Unable to cast {typeof(t)} to float`, 3)
			end
			return t
		end
		method("Path2D", "GetPositionOnCurve", function(path, t)
			t = param(t)
			local segs, size = query("GetPositionOnCurve", path)
			return asScale(at(locate(segs, t)), size)
		end)
		method("Path2D", "GetTangentOnCurve", function(path, t)
			t = param(t)
			local segs = query("GetTangentOnCurve", path)
			return slope(locate(segs, t))
		end)
		method("Path2D", "GetPositionOnCurveArcLength", function(path, t)
			t = param(t)
			local segs, size = query("GetPositionOnCurveArcLength", path)
			return asScale(at(byLength(segs, t)), size)
		end)
		method("Path2D", "GetTangentOnCurveArcLength", function(path, t)
			t = param(t)
			local segs = query("GetTangentOnCurveArcLength", path)
			return slope(byLength(segs, t))
		end)
		method("Path2D", "GetLength", function(path)
			if #pointsOf(path) < 2 then
				return 0
			end
			local segs = segments(path, sizeOf(path))
			local _, total = table_(segs)
			return total
		end)
		-- The box around the curve, its extremes included, grown by half the Thickness
		-- and half a pixel, as in Studio; with no points, the widest Rect.
		method("Path2D", "GetBoundingRect", function(path)
			local list = pointsOf(path)
			if #list == 0 then
				local big = 3.4028234663852886e38
				return env.Rect.new(-big, -big, big, big)
			end
			local size = sizeOf(path)
			local lo, hi = pixels(list[1].Position, size), pixels(list[1].Position, size)
			local function add(p)
				lo, hi = lo:Min(p), hi:Max(p)
			end
			for _, seg in segments(path, size) do
				add(seg[4])
				-- Where each axis's derivative is zero inside the segment.
				for _, axis in { "X", "Y" } do
					local qa, qb, qc = 0, 0, 0
					if seg.order == 3 then
						local a, b, c, d = seg[1][axis], seg[2][axis], seg[3][axis], seg[4][axis]
						qa, qb, qc = 3 * (-a + 3 * b - 3 * c + d), 6 * (a - 2 * b + c), 3 * (b - a)
					elseif seg.order == 2 then
						local a, b, c = seg[1][axis], seg.mid[axis], seg[4][axis]
						qb, qc = 2 * (a - 2 * b + c), 2 * (b - a)
					end
					local roots = {}
					if math.abs(qa) < 1e-12 then
						if math.abs(qb) > 1e-12 then
							table.insert(roots, -qc / qb)
						end
					else
						local disc = qb * qb - 4 * qa * qc
						if disc >= 0 then
							local r = math.sqrt(disc)
							table.insert(roots, (-qb + r) / (2 * qa))
							table.insert(roots, (-qb - r) / (2 * qa))
						end
					end
					for _, u in roots do
						if u > 0 and u < 1 then
							add(at(seg, u))
						end
					end
				end
			end
			local grow = path.Thickness / 2 + 0.5
			return env.Rect.new(lo.X - grow, lo.Y - grow, hi.X + grow, hi.Y + grow)
		end)
		derive("Path2D", {
			Thickness = {
				function(path)
					return raw(path, "Thickness")
				end,
				function(path, v)
					number("Thickness", "float")(path, v)
					local n = math.clamp(v, 0, 100)
					if n ~= v and v == v then
						path.Thickness = n
						return true
					end
					return nil
				end,
			},
		})
	end
end
