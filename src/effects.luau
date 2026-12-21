-- Particle emitters' live particles and billboards' camera distances. Nothing is
-- rendered: these keep the state scripts and tests can observe. Change listeners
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
	local emitters = {}
	local rng = env.Random.new(host.seed + 5851)
	local function inWorld(e)
		local parent = raw(e, "Parent")
		return parent ~= nil
			and (call(parent, "IsA", "BasePart") or call(parent, "IsA", "Attachment"))
			and call(parent, "FindFirstAncestorOfClass", "Workspace") ~= nil
	end
	local function settings(e, state)
		state.enabled, state.rate = raw(e, "Enabled") == true, math.max(raw(e, "Rate"), 0)
		state.scale, state.life = math.clamp(raw(e, "TimeScale"), 0, 1), raw(e, "Lifetime")
		state.inWorld = inWorld(e)
	end
	local function lifetime(life)
		return life.Min + rng:NextNumber() * (life.Max - life.Min)
	end
	-- Moves an emitter's state to now with the settings it had, then reads them again.
	local function advance(e, state)
		-- A destroyed emitter has left its DataModel and holds nothing.
		if host.isDestroyed(e) then
			emitters[e] = nil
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
			for j = first, n do
				local born = c0 + (j - state.carry) / rate
				table.insert(state.particles, born + lifetime(life))
			end
			state.carry = amount - n
		end
		state.clock, state.at = c1, now
		local kept = {}
		for _, expiry in state.particles do
			if expiry > c1 then
				table.insert(kept, expiry)
			end
		end
		state.particles = kept
		settings(e, state)
		if not state.inWorld then
			table.clear(state.particles)
		end
	end
	-- An emitter is seen when it or an ancestor gets a parent, or when a script uses
	-- it. One already in a Workspace when first seen has emitted since its DataModel
	-- started.
	local function emitter(e)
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
		settings(e, state)
		if state.inWorld then
			local dm = call(e, "FindFirstAncestorOfClass", "DataModel")
			state.at = (host.connectedAt and dm and host.connectedAt[dm]) or 0
			advance(e, state)
		end
		emitters[e] = state
		return state
	end
	local WATCHED = { Enabled = true, Rate = true, TimeScale = true, Lifetime = true, Parent = true }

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

	local function see(obj)
		if call(obj, "IsA", "ParticleEmitter") then
			emitter(obj)
		elseif call(obj, "IsA", "BillboardGui") and not billboards[obj] and stored("DistanceStep")(obj) > 0 then
			watchBillboard(obj, nil)
		end
	end
	host.watchChanges(function(o, key)
		local state = emitters[o]
		if state and WATCHED[key] then
			advance(o, state)
		end
		if key ~= "Parent" then
			return
		end
		-- Emitters below a moved instance may have left or entered the Workspace.
		for e, s in emitters do
			if host.isDestroyed(e) then
				emitters[e] = nil
			elseif e ~= o and call(o, "IsAncestorOf", e) then
				advance(e, s)
			end
		end
		if raw(o, "Parent") == nil then
			return
		end
		if not state then
			see(o)
		end
		if
			call(o, "FindFirstChildWhichIsA", "ParticleEmitter", true)
			or call(o, "FindFirstChildWhichIsA", "BillboardGui", true)
		then
			for _, d in call(o, "GetDescendants") do
				if not emitters[d] then
					see(d)
				end
			end
		end
	end)

	-- Emit adds particles, 16 by default, to an emitter in the Workspace, each living
	-- a random time in its Lifetime range on the emitter's clock. headless.emitted
	-- counts them all.
	method("ParticleEmitter", "Emit", function(e, n)
		n = if n == nil then 16 else n
		if type(n) ~= "number" then
			error(`Unable to cast {typeof(n)} to int`, 2)
		end
		n = math.max(0, math.floor(n))
		headless.emitted = (headless.emitted or 0) + n
		local state = emitter(e)
		if state.inWorld then
			for _ = 1, n do
				table.insert(state.particles, state.clock + lifetime(state.life))
			end
		end
	end)
	method("ParticleEmitter", "Clear", function(e)
		table.clear(emitter(e).particles)
	end)
	-- How many particles an emitter has alive.
	function headless.particles(e)
		assert(typeof(e) == "Instance" and e:IsA("ParticleEmitter"), "Expected a ParticleEmitter")
		return #emitter(e).particles
	end
	derive("ParticleEmitter", {
		LocalTransparencyModifier = { stored("LocalTransparencyModifier"), number("LocalTransparencyModifier", "number") },
	})

	-- CurrentDistance is the distance in studs from the billboard's DataModel's
	-- CurrentCamera to its Adornee, or else its parent part or attachment, rounded
	-- down to a multiple of DistanceStep when that is above 0, and 0 without a camera
	-- or adornee. Offsets are not added. A write is overwritten by the next reading.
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
end
