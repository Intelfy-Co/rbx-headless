-- The audio API's players. An AudioPlayer's asset, its Asset or AudioContent, has
-- the length headless.soundLengths gives it; with none it never becomes ready.
-- Playback runs on the virtual clock, which is SoundService:GetMixerTime(): the
-- TimePosition advances by PlaybackSpeed within PlaybackRegion, wraps at LoopRegion
-- while Looping and fires Looped, and otherwise stops at the end and fires Ended.
-- Play and Stop with a time are scheduled against the mixer clock. A client's copy of a
-- server AudioPlayer reads the server's playback. src/hearing.luau mixes what is heard.
return function(host, env, heartbeat)
	local method, event, headless = host.method, host.event, env.headless
	local players, pending, scheduled, nextId = {}, {}, {}, 0
	local clock
	local function assetOf(a)
		local content = a.AudioContent
		if typeof(content) == "Content" and content.Uri and content.Uri ~= "" then
			return content.Uri
		end
		return a.Asset
	end
	local function lengthOf(a)
		local id = assetOf(a)
		return host.soundLength(id)
	end
	local function source(a)
		return host.original and host.original(a) or a
	end
	local function stateOf(a)
		local s = players[a]
		if not s then
			s = { playing = false, loaded = lengthOf(a) ~= nil and a.AutoLoad }
			players[a] = s
		end
		return s
	end
	local function ready(a)
		local s = stateOf(source(a))
		return lengthOf(a) ~= nil and s.loaded and pending[source(a)] == nil
	end
	-- Where playback starts and stops, and where a loop wraps, as Roblox documents:
	-- a region whose ends are equal is not used.
	local function regions(a, length)
		local start, stop = 0, length
		local play = a.PlaybackRegion
		if play.Min ~= play.Max then
			start, stop = math.clamp(play.Min, 0, length), math.clamp(play.Max, 0, length)
		end
		local loop = a.LoopRegion
		if loop.Min ~= loop.Max then
			return start, stop, math.clamp(loop.Min, start, stop), math.clamp(loop.Max, start, stop)
		end
		return start, stop, start, stop
	end
	-- Fires an event, or a property's changed signals, here and on clients' copies.
	local function everywhere(a, name, property)
		local function fire(o)
			event(o, name):fire()
			if property then
				event(o, "Changed"):fire(name)
			end
		end
		fire(a)
		if host.replicas then
			for _, copy in host.replicas(a) do
				host.onCopy(copy, function()
					fire(copy)
				end)
			end
		end
	end
	local function setPlaying(a, on)
		local s = stateOf(a)
		if s.playing ~= on then
			s.playing = on
			s.since = if on then env.time() else nil
			everywhere(a, "IsPlaying", true)
		end
	end
	local frame
	local function run()
		clock = clock or heartbeat:Connect(frame)
	end
	local function start(a)
		local s = stateOf(a)
		s.takes = (s.takes or 0) + 1
		s.loaded = s.loaded or lengthOf(a) ~= nil
		local length = lengthOf(a)
		if length and length > 0 then
			local from, stop = regions(a, length)
			local at = a.TimePosition
			if at < from or at >= stop then
				a.TimePosition = from
			end
		end
		setPlaying(a, true)
		run()
	end
	function frame(dt)
		local now = env.time()
		for id, action in scheduled do
			if action.at <= now then
				scheduled[id] = nil
				if action.player.Parent ~= nil or not host.isDestroyed(action.player) then
					if action.play then
						start(action.player)
					else
						setPlaying(action.player, false)
					end
				end
			end
		end
		local busy = next(scheduled) ~= nil
		for a, s in players do
			if host.isDestroyed(a) then
				players[a] = nil
				continue
			end
			local length = lengthOf(a)
			if not s.playing or not length or length <= 0 or not ready(a) then
				-- A player waits for its asset to load; one with no length never plays.
				busy = busy or (s.playing and pending[a] ~= nil)
				if s.playing and not length then
					host.limit("missingSoundLength")
				end
				continue
			end
			busy = true
			local _, stop, from, to = regions(a, length)
			local at = a.TimePosition + dt * a.PlaybackSpeed
			if at >= to and a.Looping and to > from then
				a.TimePosition = from + (at - to) % (to - from)
				everywhere(a, "Looped")
			elseif at >= stop then
				a.TimePosition = stop
				setPlaying(a, false)
				everywhere(a, "Ended")
			else
				a.TimePosition = at
			end
		end
		if not busy and clock then
			clock:Disconnect()
			clock = nil
		end
	end
	local schedule
	function schedule(a, atTime, play, name)
		if atTime == nil then
			if play then
				start(a)
			else
				setPlaying(a, false)
			end
			return nil
		elseif type(atTime) ~= "number" then
			error(`invalid argument #1 to '{name}' (number expected, got {typeof(atTime)})`, 3)
		elseif not (host.contextOf(a) or (not a:FindFirstAncestorOfClass("DataModel") and host.running())) then
			error(`AudioPlayer:{name}(atTime) cannot be used on the server`, 0)
		elseif atTime == math.huge then
			error(`AudioPlayer:{name}(atTime) can only use times based on SoundService:GetMixerTime()`, 0)
		elseif atTime < env.time() then
			return schedule(a, nil, play, name)
		end
		nextId += 1
		scheduled[nextId] = { at = atTime, play = play, player = a }
		run()
		return nextId
	end
	method("AudioPlayer", "Play", function(a, atTime)
		return schedule(a, atTime, true, "Play")
	end)
	method("AudioPlayer", "Stop", function(a, atTime)
		return schedule(a, atTime, false, "Stop")
	end)
	method("AudioPlayer", "Cancel", function(a, id)
		local action = scheduled[id]
		if action and action.player == a then
			scheduled[id] = nil
			return true
		end
		return false
	end)
	-- Waveforms come from headless.waveforms[asset], a function of the time in seconds
	-- returning a sample from -1 to 1; without one the waveform cannot be read and the
	-- result is empty. Samples are taken evenly across the range, from its start.
	method("AudioPlayer", "GetWaveformAsync", function(a, range, samples)
		if typeof(range) ~= "NumberRange" then
			error(`invalid argument #1 to 'GetWaveformAsync' (NumberRange expected, got {typeof(range)})`, 2)
		elseif type(samples) ~= "number" then
			error(`invalid argument #2 to 'GetWaveformAsync' (number expected, got {typeof(samples)})`, 2)
		end
		env.task.wait()
		local wave = (headless.waveforms or {})[assetOf(a)]
		local out = {}
		if type(wave) ~= "function" or lengthOf(a) == nil then
			return out
		end
		local n = math.max(0, math.floor(samples))
		for i = 0, n - 1 do
			local t = range.Min + (range.Max - range.Min) * i / math.max(n, 1)
			table.insert(out, math.clamp(wave(t), -1, 1))
		end
		return out
	end)
	for _, name in { "Ended", "Looped" } do
		host.property("AudioPlayer", name, function(a)
			return event(a, name)
		end)
	end
	host.derive("AudioPlayer", {
		IsPlaying = {
			function(a)
				return stateOf(source(a)).playing
			end,
		},
		IsReady = {
			function(a)
				return ready(a)
			end,
		},
		TimeLength = {
			function(a)
				return if ready(a) then lengthOf(a) else 0
			end,
		},
	})
	-- A new asset loads on the next frame with AutoLoad, or on the first Play.
	local function assetChanged(a)
		if not a:IsA("AudioPlayer") then
			return
		end
		local s = stateOf(a)
		s.loaded = false
		local id = assetOf(a)
		pending[a] = id
		env.task.defer(function()
			if pending[a] == id and assetOf(a) == id then
				pending[a] = nil
				s.loaded = a.AutoLoad or s.loaded
				if ready(a) then
					everywhere(a, "IsReady", true)
				end
			end
		end)
	end
	host.watchChanges(function(o, key)
		if key == "Asset" or key == "AudioContent" then
			assetChanged(o)
		elseif key == "Parent" and o:IsA("AudioPlayer") then
			-- AutoPlay starts a player created here the first time it enters a DataModel.
			local s = stateOf(o)
			if
				not s.entered
				and o.AutoPlay
				and o:FindFirstAncestorOfClass("DataModel")
				and not (host.original and host.original(o))
			then
				s.entered = true
				start(o)
			elseif o:FindFirstAncestorOfClass("DataModel") then
				s.entered = true
			end
		end
	end, { Asset = true, AudioContent = true, Parent = true }, function(class, key)
		return key ~= "Parent" or class == "AudioPlayer"
	end)

	-- Wires connect a source pin to a target pin. A wire is Connected when both
	-- instances are set, both pins exist on them and it closes no cycle; WiringChanged
	-- fires on both ends when that changes. Each wirable class has Roblox's pins.
	local PINS = {
		AudioPlayer = { {}, { "Output" } },
		AudioEmitter = { { "Input" }, {} },
		AudioListener = { {}, { "Output" } },
		AudioDeviceInput = { {}, { "Output" } },
		AudioDeviceOutput = { { "Input" }, {} },
		AudioAnalyzer = { { "Input" }, {} },
		AudioRecorder = { { "Input" }, {} },
		AudioSpeechToText = { { "Input" }, {} },
		AudioTextToSpeech = { {}, { "Output" } },
		AudioCompressor = { { "Input", "Sidechain" }, { "Output" } },
		VideoPlayer = { {}, { "Output" } },
		AudioWindSynthesizer = { {}, { "Output" } },
		VideoDisplay = { { "Input" }, {} },
	}
	for _, name in {
		"AudioChorus",
		"AudioDistortion",
		"AudioEcho",
		"AudioEqualizer",
		"AudioFader",
		"AudioFilter",
		"AudioFlanger",
		"AudioGate",
		"AudioLimiter",
		"AudioPitchShifter",
		"AudioReverb",
		"AudioTremolo",
	} do
		PINS[name] = { { "Input" }, { "Output" } }
	end
	PINS.AudioStreamReader = { { "Input" }, {} }
	PINS.AudioStreamWriter = { {}, { "Output" } }
	-- A mixer's inputs and a splitter's outputs have a pin for every channel, in the
	-- order Studio lists them, whatever the Layout; only the Layout's carry audio.
	local CHANNELS = {
		"BackLeft",
		"BackRight",
		"Center",
		"Left",
		"Right",
		"Sub",
		"SurroundLeft",
		"SurroundRight",
		"TopBackLeft",
		"TopBackRight",
		"TopLeft",
		"TopRight",
	}
	local LAYOUTS = {
		Mono = { "Center" },
		Stereo = { "Left", "Right" },
		Quad = { "Left", "Right", "BackLeft", "BackRight" },
		Surround_5 = { "Left", "Right", "BackLeft", "BackRight", "Center" },
		Surround_5_1 = { "Left", "Right", "BackLeft", "BackRight", "Center", "Sub" },
		Surround_7_1 = { "Left", "Right", "BackLeft", "BackRight", "Center", "Sub", "SurroundLeft", "SurroundRight" },
		Surround_7_1_4 = CHANNELS,
	}
	do
		local function with(name)
			local list = table.clone(CHANNELS)
			table.insert(list, name)
			table.sort(list)
			return list
		end
		PINS.AudioChannelMixer = { with("Input"), { "Output" } }
		PINS.AudioChannelSplitter = { { "Input" }, with("Output") }
	end
	-- Whether a wire's source pin is a channel its splitter's Layout leaves silent.
	local function silent(link)
		return link.source.ClassName == "AudioChannelSplitter"
			and link.sourcePin ~= "Output"
			and not table.find(LAYOUTS[link.source.Layout.Name], link.sourcePin)
	end
	local function pins(o, side)
		local entry = typeof(o) == "Instance" and PINS[o.ClassName]
		return if entry then entry[side] else {}
	end
	-- Wires by when they came, so that a run repeats.
	local wires, links, came, many = {}, {}, 0, 0
	local function number(w)
		if not wires[w] then
			came += 1
			many += 1
			wires[w] = came
		end
	end
	-- The connected wires out of each instance, the wires that name each, and those that
	-- only a loop or another wire between the same pins keeps from connecting.
	local outs, ends, refused = {}, {}, {}
	local function name(w, o, yes)
		if o then
			ends[o] = ends[o] or {}
			ends[o][w] = yes
			if not next(ends[o]) then
				ends[o] = nil
			end
		end
	end
	local function connect(w, new)
		local old = links[w]
		if old and old.connected then
			local list = outs[old.source]
			table.remove(list, table.find(list, old))
			if #list == 0 then
				outs[old.source] = nil
			end
		end
		links[w] = new
		if new and new.connected then
			new.wire = w
			outs[new.source] = outs[new.source] or {}
			table.insert(outs[new.source], new)
		end
	end
	local function linked(w)
		local link = links[w]
		return link ~= nil and link.connected
	end
	-- Whether following connected wires from `from` reaches `to`.
	local function reaches(from, to, skip)
		local seen, queue = { [from] = true }, { from }
		while #queue > 0 do
			local node = table.remove(queue)
			if node == to then
				return true
			end
			for _, link in outs[node] or {} do
				if link.wire ~= skip and not seen[link.target] then
					seen[link.target] = true
					table.insert(queue, link.target)
				end
			end
		end
		return false
	end
	local function wiring(o, connected, pin, w, other)
		event(o, "WiringChanged"):fire(connected, pin, w, other)
	end
	-- Whether another wire already joins these pins.
	local function joined(src, srcPin, dst, dstPin, skip)
		for _, l in outs[src] or {} do
			if l.wire ~= skip and l.target == dst and l.sourcePin == srcPin and l.targetPin == dstPin then
				return true
			end
		end
		return false
	end
	-- A wire connects only with both its ends in the place, as it must be.
	local function inPlace(o)
		return typeof(o) == "Instance" and o:FindFirstAncestorOfClass("DataModel") ~= nil
	end
	-- Whether a wire let go since this was last false.
	local cut = false
	local function evaluate(w)
		local old = links[w] or { connected = false }
		local gone = host.isDestroyed(w)
		local src, dst = if gone then nil else w.SourceInstance, if gone then nil else w.TargetInstance
		local srcPin, dstPin = if gone then nil else w.SourceName, if gone then nil else w.TargetName
		name(w, old.source, nil)
		name(w, old.target, nil)
		name(w, src, true)
		name(w, dst, true)
		local fits = src ~= nil
			and inPlace(w)
			and inPlace(src)
			and inPlace(dst)
			and dst ~= nil
			and not host.isDestroyed(src)
			and not host.isDestroyed(dst)
			and table.find(pins(src, 2), srcPin) ~= nil
			and table.find(pins(dst, 1), dstPin) ~= nil
		local ok = fits and not reaches(dst, src, w) and not joined(src, srcPin, dst, dstPin, w)
		refused[w] = if fits and not ok then true else nil
		local new = { connected = ok, source = src, target = dst, sourcePin = srcPin, targetPin = dstPin }
		if old.connected and (not ok or old.source ~= src or old.target ~= dst or old.sourcePin ~= new.sourcePin or old.targetPin ~= new.targetPin) then
			connect(w, { connected = false })
			cut = true
			wiring(old.source, false, old.sourcePin, w, old.target)
			wiring(old.target, false, old.targetPin, w, old.source)
			old = links[w]
		end
		connect(w, new)
		if ok and not old.connected then
			wiring(src, true, new.sourcePin, w, dst)
			wiring(dst, true, new.targetPin, w, src)
			host.wiredIn(dst)
		end
	end
	local WIRE_KEYS = { SourceInstance = true, TargetInstance = true, SourceName = true, TargetName = true, Parent = true }
	-- Some of the wires, in the order they came.
	local function inTurn(some)
		local list = {}
		for w in some do
			if wires[w] then
				table.insert(list, w)
			end
		end
		table.sort(list, function(a, b)
			return wires[a] < wires[b]
		end)
		return list
	end
	local since = 0
	-- Looks at some wires again, in the order they came, and at those that one of them kept
	-- out if it let go. Every so often all are, which lets go of the destroyed.
	local function settle(some)
		since += 1
		if since > many then
			since, some = 0, wires
		end
		cut = false
		repeat
			for _, w in inTurn(some) do
				evaluate(w)
				if host.isDestroyed(w) then
					connect(w, nil)
					wires[w] = nil
					many -= 1
				end
			end
			local again = cut and some ~= wires and next(refused) ~= nil
			some, cut = refused, false
		until not again
	end
	-- The wires in or named by something in a tree, or all when they are few.
	local function around(o)
		if many < 16 then
			return wires
		end
		local some = {}
		local function see(d)
			some[d] = wires[d]
			for w in ends[d] or {} do
				some[w] = true
			end
		end
		see(o)
		for _, d in o:GetDescendants() do
			see(d)
		end
		return some
	end
	-- A wire reports Connected a moment after each write that could change it, changed
	-- or not: twice for its ends while it is in the place, and on entering it.
	local function report(w, times)
		env.task.defer(function()
			for _ = 1, times do
				event(w, "Connected"):fire()
				event(w, "Changed"):fire("Connected")
			end
		end)
	end
	local told = setmetatable({}, { __mode = "k" })
	host.watchChanges(function(o, key)
		-- Only what a wire names, or has something in it, can bring one in or out.
		if key == "Parent" and next(wires) and not o:IsA("Wire") and (ends[o] or #o:GetChildren() > 0) then
			settle(around(o))
		end
		if WIRE_KEYS[key] and host.classOf(o) == "Wire" then
			number(o)
			local seen = told[o] or { SourceName = "Output", TargetName = "Input" }
			told[o] = seen
			local now = o[key]
			if seen[key] == now then
				return
			end
			seen[key] = now
			local was = linked(o)
			settle({ [o] = true })
			local ends = key == "SourceInstance" or key == "TargetInstance" or key == "Parent"
			report(o, if ends and (now ~= nil or was and key ~= "Parent") and inPlace(o) then 2 else 1)
			-- A destroyed wire is marked so only after its Parent changes.
			if key == "Parent" and o.Parent == nil then
				env.task.defer(settle, { [o] = true })
			end
		end
	end, WIRE_KEYS)
	host.derive("Wire", {
		Connected = {
			function(w)
				if links[w] == nil and not host.isDestroyed(w) and (w.SourceInstance or w.TargetInstance) then
					number(w)
					evaluate(w)
				end
				return linked(w)
			end,
		},
	})
	for class in PINS do
		method(class, "GetInputPins", function()
			return table.clone(PINS[class][1])
		end)
		method(class, "GetOutputPins", function()
			return table.clone(PINS[class][2])
		end)
		method(class, "GetConnectedWires", function(o, pin)
			if type(pin) ~= "string" then
				error(`invalid argument #1 to 'GetConnectedWires' (string expected, got {typeof(pin)})`, 2)
			end
			local out = {}
			for _, w in inTurn(wires) do
				local link = links[w]
				if link and link.connected and ((link.source == o and link.sourcePin == pin) or (link.target == o and link.targetPin == pin)) then
					table.insert(out, w)
				end
			end
			return out
		end)
		host.property(class, "WiringChanged", function(o)
			return event(o, "WiringChanged")
		end)
	end

	-- Attenuation curves map an angle (0 to 180) or a distance (0 or more) to a volume
	-- from 0 to 1, at most 400 points, read by straight lines between points and flat
	-- beyond the ends. An empty curve is the default: a constant 1, except an emitter's
	-- distance curve, which is 4 studs over the distance, tapered to 0 at 10,000 studs.
	local curves = {}
	local function curveOf(o, kind)
		curves[o] = curves[o] or {}
		return curves[o][kind]
	end
	local function setCurve(o, kind, curve, name, top)
		if curve ~= nil and type(curve) ~= "table" then
			curve = nil
		end
		local points, n = {}, 0
		for k, v in curve or {} do
			n += 1
			if type(k) ~= "number" or type(v) ~= "number" or k < 0 or (top and k > top) or v < 0 or v > 1 then
				error(`{name} expects {if top then "angles from 0 to " .. top else "distances of 0 or more"} mapped to volumes from 0 to 1`, 3)
			end
			points[k] = v
		end
		if n > 400 then
			error(`{name} supports at most 400 points`, 3)
		end
		curves[o] = curves[o] or {}
		curves[o][kind] = if n > 0 then points else nil
	end
	local function sample(points, x, fallback)
		if not points then
			return fallback(x)
		end
		local below, above
		for k in points do
			if k <= x and (below == nil or k > below) then
				below = k
			end
			if k >= x and (above == nil or k < above) then
				above = k
			end
		end
		if below == nil then
			return points[above]
		elseif above == nil or above == below then
			return points[below]
		end
		local t = (x - below) / (above - below)
		return points[below] + (points[above] - points[below]) * t
	end
	local function one()
		return 1
	end
	for _, class in { "AudioEmitter", "AudioListener" } do
		method(class, "SetAngleAttenuation", function(o, curve)
			setCurve(o, "angle", curve, "SetAngleAttenuation", 180)
		end)
		method(class, "SetDistanceAttenuation", function(o, curve)
			setCurve(o, "distance", curve, "SetDistanceAttenuation")
		end)
		method(class, "GetAngleAttenuation", function(o)
			return table.clone(curveOf(o, "angle") or {})
		end)
		method(class, "GetDistanceAttenuation", function(o)
			return table.clone(curveOf(o, "distance") or {})
		end)
	end
	-- Where an emitter or listener is: its parent's, or with PositionType Instance its
	-- PositionInstance's, Attachment, Camera or PVInstance frame.
	local function frameOf(o)
		local at = if o.PositionType.Name == "Instance" then o.PositionInstance else o.Parent
		if typeof(at) ~= "Instance" then
			return nil
		elseif at:IsA("Attachment") then
			return at.WorldCFrame
		elseif at:IsA("Camera") then
			return at.CFrame
		elseif at:IsA("PVInstance") then
			return at:GetPivot()
		end
		return nil
	end
	for _, class in { "AudioEmitter", "AudioListener" } do
		method(class, "GetWorldCFrame", frameOf)
	end
	local function angle(cf, toward)
		local dir = toward - cf.Position
		if dir.Magnitude < 1e-9 then
			return 0
		end
		return math.deg(math.acos(math.clamp(cf.LookVector:Dot(dir.Unit), -1, 1)))
	end
	local function faded(mode, d, lo, hi)
		if d >= hi then
			return 0
		end
		local linear = if d <= lo then 1 else (hi - d) / (hi - lo)
		if mode == "Linear" then
			return linear
		elseif mode == "LinearSquared" then
			return linear * linear
		end
		local inverse = if d <= lo then 1 else lo / d
		return if mode == "Inverse" then inverse else math.min(inverse, linear * linear)
	end
	-- What an emitter without a curve does, whatever its DistanceAttenuationBounds.
	local function plain(d)
		return faded("InverseTapered", d, 4, 10000)
	end
	local function emitterVolume(e, d)
		local mode = e.DistanceAttenuationMode.Name
		if mode == "Custom" then
			return sample(curveOf(e, "distance"), d, plain)
		end
		local bounds = e.DistanceAttenuationBounds
		return faded(mode, d, bounds.Min, bounds.Max)
	end
	local function audibility(e, l)
		if e.AudioInteractionGroup ~= l.AudioInteractionGroup then
			return 0
		end
		local ecf, lcf = frameOf(e), frameOf(l)
		if not ecf or not lcf then
			return 0
		end
		local d = (ecf.Position - lcf.Position).Magnitude
		local v = emitterVolume(e, d)
			* sample(curveOf(e, "angle"), angle(ecf, lcf.Position), one)
			* sample(curveOf(l, "distance"), d, one)
			* sample(curveOf(l, "angle"), angle(lcf, ecf.Position), one)
		return math.clamp(v, 0, 1)
	end
	local function checkClass(o, class, name)
		return typeof(o) == "Instance" and o:IsA(class)
	end
	method("AudioEmitter", "GetAudibilityFor", function(e, l)
		return if checkClass(l, "AudioListener") then audibility(e, l) else 0
	end)
	method("AudioListener", "GetAudibilityFor", function(l, e)
		return if checkClass(e, "AudioEmitter") then audibility(e, l) else 0
	end)
	-- Emitters and listeners in the same DataModel that share an AudioInteractionGroup.
	local function sharing(o, class)
		local root = o:FindFirstAncestorOfClass("DataModel")
		local out = {}
		if not root then
			return out
		end
		for _, d in root:GetDescendants() do
			if d:IsA(class) and d.AudioInteractionGroup == o.AudioInteractionGroup then
				table.insert(out, d)
			end
		end
		return out
	end
	method("AudioEmitter", "GetInteractingListeners", function(e)
		return sharing(e, "AudioListener")
	end)
	method("AudioListener", "GetInteractingEmitters", function(l)
		return sharing(l, "AudioEmitter")
	end)
	-- An AudioDeviceInput keeps the user IDs its AccessType allows or denies.
	local access = {}
	method("AudioDeviceInput", "SetUserIdAccessList", function(o, ids)
		if type(ids) ~= "table" then
			error(`invalid argument #1 to 'SetUserIdAccessList' (table expected, got {typeof(ids)})`, 2)
		end
		local list = {}
		for _, id in ids do
			if type(id) ~= "number" then
				error("SetUserIdAccessList expects a list of user IDs", 2)
			end
			table.insert(list, id)
		end
		access[o] = list
	end)
	method("AudioDeviceInput", "GetUserIdAccessList", function(o)
		return table.clone(access[o] or {})
	end)

	-- Text to speech. LoadAsync yields a frame and generates speech for Text (at most
	-- 300 characters) unless a throttle stops it: 4 requests a second per client, and
	-- 1 + 6 a minute for each player per experience. Its length in seconds comes
	-- from headless.speech, a table of lengths by text or a function of the text,
	-- VoiceId and Speed returning a length, or false to fail; without one it is an
	-- estimate of 15 characters a second, divided by Speed, since Roblox's voices are
	-- not simulated. Play starts loading when needed and plays from TimePosition at
	-- PlaybackSpeed; at the end it wraps and fires Looped while Looping, or pauses
	-- and fires Ended. Waveforms come from headless.waveforms[text], as an
	-- AudioPlayer's do. No audio is produced.
	;(function()
		local speech, ticking, recent, perClient = {}, nil, {}, {}
		local function stateOf(t)
			speech[t] = speech[t] or { loaded = false, playing = false, length = 0 }
			return speech[t]
		end
		host.speechState = stateOf
		local function signal(t, key)
			event(t, key):fire()
			event(t, "Changed"):fire(key)
		end
		local function lengthFor(t)
			local text = t.Text
			local fixture = headless.speech
			if type(fixture) == "function" then
				return fixture(text, t.VoiceId, t.Speed)
			elseif type(fixture) == "table" and fixture[text] ~= nil then
				return fixture[text]
			end
			return #text / 15 / math.clamp(t.Speed, 0.5, 2)
		end
		local function throttled(t)
			local now = host.clock()
			while recent[1] and recent[1] <= now - 60 do
				table.remove(recent, 1)
			end
			local dm = t:FindFirstAncestorOfClass("DataModel") or env.game
			local playersService = dm:FindFirstChildOfClass("Players")
			local me = playersService and playersService.LocalPlayer
			local count = #env.game:GetService("Players"):GetPlayers()
			if #recent >= 1 + 6 * count then
				return true
			end
			if me then
				local list = perClient[me.UserId] or {}
				while list[1] and list[1] <= now - 1 do
					table.remove(list, 1)
				end
				perClient[me.UserId] = list
				if #list >= 4 then
					return true
				end
				table.insert(list, now)
			end
			table.insert(recent, now)
			return false
		end
		local function load(t)
			local s = stateOf(t)
			if #t.Text == 0 or #t.Text > 300 or throttled(t) then
				return Enum.AssetFetchStatus.Failure
			end
			local length = lengthFor(t)
			if type(length) ~= "number" or length < 0 then
				host.limit("speechFailed")
				return Enum.AssetFetchStatus.Failure
			end
			local was = s.loaded
			s.loaded, s.length = true, length
			if not was then
				signal(t, "IsLoaded")
			end
			signal(t, "TimeLength")
			return Enum.AssetFetchStatus.Success
		end
		local function setPlaying(t, on)
			local s = stateOf(t)
			if s.playing ~= on then
				s.playing = on
				s.since = if on then env.time() else nil
				signal(t, "IsPlaying")
			end
		end
		local function tick(dt)
			local busy = false
			for t, s in speech do
				if host.isDestroyed(t) then
					speech[t] = nil
					continue
				end
				if not (s.playing and s.loaded) then
					busy = busy or s.loading == true
					continue
				end
				busy = true
				local at = t.TimePosition + dt * t.PlaybackSpeed
				if at >= s.length and t.Looping and s.length > 0 then
					t.TimePosition = at % s.length
					event(t, "Looped"):fire()
				elseif at >= s.length then
					t.TimePosition = s.length
					setPlaying(t, false)
					event(t, "Ended"):fire()
				else
					t.TimePosition = at
				end
			end
			if not busy and ticking then
				ticking:Disconnect()
				ticking = nil
			end
		end
		local function run()
			ticking = ticking or heartbeat:Connect(tick)
		end
		method("AudioTextToSpeech", "LoadAsync", function(t)
			local s = stateOf(t)
			s.loading = true
			env.task.wait()
			s.loading = nil
			return load(t)
		end)
		method("AudioTextToSpeech", "Play", function(t)
			local s = stateOf(t)
			if s.loaded and t.TimePosition >= s.length then
				t.TimePosition = 0
			end
			setPlaying(t, true)
			if not s.loaded and not s.loading then
				s.loading = true
				env.task.defer(function()
					s.loading = nil
					load(t)
				end)
			end
			run()
		end)
		method("AudioTextToSpeech", "Pause", function(t)
			setPlaying(t, false)
		end)
		method("AudioTextToSpeech", "Unload", function(t)
			local s = stateOf(t)
			setPlaying(t, false)
			if s.loaded then
				s.loaded, s.length = false, 0
				signal(t, "IsLoaded")
				signal(t, "TimeLength")
			end
		end)
		method("AudioTextToSpeech", "GetWaveformAsync", function(t, range, samples)
			if typeof(range) ~= "NumberRange" then
				error(`invalid argument #1 to 'GetWaveformAsync' (NumberRange expected, got {typeof(range)})`, 2)
			elseif type(samples) ~= "number" then
				error(`invalid argument #2 to 'GetWaveformAsync' (number expected, got {typeof(samples)})`, 2)
			end
			env.task.wait()
			local wave = (headless.waveforms or {})[t.Text]
			local out = {}
			if type(wave) ~= "function" or not stateOf(t).loaded then
				return out
			end
			local n = math.max(0, math.floor(samples))
			for i = 0, n - 1 do
				table.insert(out, math.clamp(wave(range.Min + (range.Max - range.Min) * i / math.max(n, 1)), -1, 1))
			end
			return out
		end)
		for _, name in { "Ended", "Looped" } do
			host.property("AudioTextToSpeech", name, function(t)
				return event(t, name)
			end)
		end
		host.derive("AudioTextToSpeech", {
			IsLoaded = {
				function(t)
					return stateOf(t).loaded
				end,
			},
			IsPlaying = {
				function(t)
					return stateOf(t).playing
				end,
			},
			TimeLength = {
				function(t)
					return stateOf(t).length
				end,
			},
		})

		-- Recording. RecordAsync yields a frame and records until Stop or the 60-second
		-- limit, TimeLength growing on the virtual clock; it errors when CanRecordAsync
		-- is false, at the limit. Clear empties the recording and a Layout change also
		-- stops it. GetTemporaryContent returns an rbxtemp:// Content that an
		-- AudioPlayer plays for the recorded length. Nothing is heard, so what was
		-- recorded is only its length. AudioDeviceInputs upstream of the Input pin are
		-- unrecordable.
		local recorders, recording, contents = {}, nil, 0
		local LIMIT = 60
		local function rec(r)
			recorders[r] = recorders[r] or { length = 0, at = nil, layout = r.Layout }
			return recorders[r]
		end
		local function lengthOf(s)
			return if s.at then math.min(LIMIT, s.length + host.clock() - s.at) else s.length
		end
		local function stop(r)
			local s = rec(r)
			if s.at then
				s.length, s.at = lengthOf(s), nil
				host.rawSet(r, "IsRecording", false)
				host.propertyChanged(r, "IsRecording")
			end
		end
		local function step()
			local any = false
			for r, s in recorders do
				if host.isDestroyed(r) then
					recorders[r] = nil
				elseif s.at then
					any = true
					if s.layout ~= r.Layout then
						stop(r)
						s.length, s.layout = 0, r.Layout
						host.propertyChanged(r, "TimeLength")
					elseif lengthOf(s) >= LIMIT then
						stop(r)
					end
				elseif s.layout ~= r.Layout then
					s.length, s.layout = 0, r.Layout
				end
			end
			if not any and recording then
				recording:Disconnect()
				recording = nil
			end
		end
		method("AudioRecorder", "CanRecordAsync", function(r)
			env.task.wait()
			return lengthOf(rec(r)) < LIMIT
		end)
		method("AudioRecorder", "RecordAsync", function(r)
			env.task.wait()
			local s = rec(r)
			if s.layout ~= r.Layout then
				s.length, s.layout = 0, r.Layout
			end
			if lengthOf(s) >= LIMIT then
				error("AudioRecorder cannot record: the recording has reached the 60 second limit", 2)
			end
			if not s.at then
				s.at = host.clock()
				host.rawSet(r, "IsRecording", true)
				host.propertyChanged(r, "IsRecording")
				recording = recording or heartbeat:Connect(step)
			end
		end)
		method("AudioRecorder", "Stop", function(r)
			stop(r)
		end)
		method("AudioRecorder", "Clear", function(r)
			local s = rec(r)
			s.length = 0
			if s.at then
				s.at = host.clock()
			end
			host.propertyChanged(r, "TimeLength")
		end)
		method("AudioRecorder", "GetTemporaryContent", function(r)
			if lengthOf(rec(r)) == 0 then
				return env.Content.none
			end
			contents += 1
			local uri = `rbxtemp://recording{contents}`
			headless.soundLengths = headless.soundLengths or {}
			headless.soundLengths[uri] = lengthOf(rec(r))
			return env.Content.fromUri(uri)
		end)
		method("AudioRecorder", "GetUnrecordableInstancesAsync", function(r)
			env.task.wait()
			local out, seen, queue = {}, { [r] = true }, { r }
			while #queue > 0 do
				local node = table.remove(queue, 1)
				for _, pin in node:GetInputPins() do
					for _, w in node:GetConnectedWires(pin) do
						local src = w.SourceInstance
						if src and not seen[src] then
							seen[src] = true
							if src:IsA("AudioDeviceInput") then
								table.insert(out, src)
							end
							table.insert(queue, src)
						end
					end
				end
			end
			return out
		end)
		host.derive("AudioRecorder", {
			TimeLength = {
				function(r)
					return lengthOf(rec(r))
				end,
			},
		})
	end)()

	-- AudioFilter's frequency response, as Studio computes it: Robert Bristow-Johnson's
	-- biquads at 48 kHz, shelves with a slope of 1, the 24 and 48 dB slopes as two or
	-- four biquads with the square or fourth root of Q each, and a one-pole lowpass for
	-- 6 dB. Frequencies are read between 0 and 24 kHz. Where the response is zero (a
	-- notch's center, a lowpass at 24 kHz) each biquad gives -200 dB; Studio's floats
	-- give other large negative values there.
	;(function()
		local RATE = 48000
		local function clamped(key, lo, hi)
			return {
				function(f)
					return host.rawGet(f, key)
				end,
				function(f, v)
					if type(v) ~= "number" then
						error(`Unable to assign property {key}. number expected, got {typeof(v)}`, 0)
					end
					local n = math.clamp(v, lo, hi)
					if n ~= v and v == v then
						f[key] = n
						return true
					end
					return nil
				end,
			}
		end
		host.derive("AudioFilter", {
			Frequency = clamped("Frequency", 20, 22000),
			Q = clamped("Q", 0.1, 10),
			Gain = clamped("Gain", -30, 30),
		})
		local STAGES = {
			Lowpass12dB = { "lowpass", 1 },
			Lowpass24dB = { "lowpass", 2 },
			Lowpass48dB = { "lowpass", 4 },
			Highpass12dB = { "highpass", 1 },
			Highpass24dB = { "highpass", 2 },
			Highpass48dB = { "highpass", 4 },
			Bandpass = { "bandpass", 1 },
			Notch = { "notch", 1 },
			Peak = { "peak", 1 },
			LowShelf = { "lowshelf", 1 },
			HighShelf = { "highshelf", 1 },
		}
		local function coefficients(kind, w0, q, a)
			local c, s = math.cos(w0), math.sin(w0)
			local alpha = s / (2 * q)
			if kind == "lowpass" then
				return (1 - c) / 2, 1 - c, (1 - c) / 2, 1 + alpha, -2 * c, 1 - alpha
			elseif kind == "highpass" then
				return (1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + alpha, -2 * c, 1 - alpha
			elseif kind == "bandpass" then
				return alpha, 0, -alpha, 1 + alpha, -2 * c, 1 - alpha
			elseif kind == "notch" then
				return 1, -2 * c, 1, 1 + alpha, -2 * c, 1 - alpha
			elseif kind == "peak" then
				return 1 + alpha * a, -2 * c, 1 - alpha * a, 1 + alpha / a, -2 * c, 1 - alpha / a
			end
			-- Shelves: slope 1, which makes alpha sin(w0) / sqrt(2).
			local k = 2 * math.sqrt(a) * s / math.sqrt(2)
			if kind == "lowshelf" then
				return a * ((a + 1) - (a - 1) * c + k),
					2 * a * ((a - 1) - (a + 1) * c),
					a * ((a + 1) - (a - 1) * c - k),
					(a + 1) + (a - 1) * c + k,
					-2 * ((a - 1) + (a + 1) * c),
					(a + 1) + (a - 1) * c - k
			end
			return a * ((a + 1) + (a - 1) * c + k),
				-2 * a * ((a - 1) + (a + 1) * c),
				a * ((a + 1) + (a - 1) * c - k),
				(a + 1) - (a - 1) * c + k,
				2 * ((a - 1) - (a + 1) * c),
				(a + 1) - (a - 1) * c - k
		end
		local FLOOR = 1e-10
		method("AudioFilter", "GetGainAt", function(f, hz)
			if hz == nil then
				error("Argument 1 missing or nil", 2)
			end
			local frequency = tonumber(hz)
			if type(hz) ~= "number" and (type(hz) ~= "string" or frequency == nil) then
				error(`Unable to cast {typeof(hz)} to float`, 2)
			end
			local w = 2 * math.pi * math.clamp(frequency, 0, RATE / 2) / RATE
			local w0 = 2 * math.pi * f.Frequency / RATE
			local kind = f.FilterType.Name
			if kind == "Lowpass6dB" then
				local a = 1 - math.exp(-w0)
				local b = 1 - a
				local m = a / math.sqrt(1 - 2 * b * math.cos(w) + b * b)
				return 20 * math.log10(math.max(m, FLOOR))
			end
			local stage = STAGES[kind]
			local count = stage[2]
			local b0, b1, b2, a0, a1, a2 = coefficients(stage[1], w0, f.Q ^ (1 / count), 10 ^ (f.Gain / 40))
			local c1, s1, c2, s2 = math.cos(w), math.sin(w), math.cos(2 * w), math.sin(2 * w)
			local nr, ni = b0 + b1 * c1 + b2 * c2, b1 * s1 + b2 * s2
			local dr, di = a0 + a1 * c1 + a2 * c2, a1 * s1 + a2 * s2
			local m = math.sqrt((nr * nr + ni * ni) / (dr * dr + di * di))
			return count * 20 * math.log10(math.max(m, FLOOR))
		end)
		-- The same designs for src/sound.rs, as b0, b1, b2, a1 and a2 of each biquad.
		function host.biquads(f)
			local w0 = 2 * math.pi * f.Frequency / RATE
			local kind = f.FilterType.Name
			if kind == "Lowpass6dB" then
				local a = 1 - math.exp(-w0)
				return { { a, 0, 0, a - 1, 0 } }
			end
			local stage = STAGES[kind]
			local b0, b1, b2, a0, a1, a2 = coefficients(stage[1], w0, f.Q ^ (1 / stage[2]), 10 ^ (f.Gain / 40))
			return table.create(stage[2], { b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0 })
		end
		-- Runs samples through the filter with the same designs, from rest.
		function host.filterSamples(f, x)
			local w0 = 2 * math.pi * f.Frequency / RATE
			local kind = f.FilterType.Name
			local out = table.create(#x, 0)
			if kind == "Lowpass6dB" then
				local a = 1 - math.exp(-w0)
				local y = 0
				for i, v in x do
					y = a * v + (1 - a) * y
					out[i] = y
				end
				return out
			end
			local stage = STAGES[kind]
			local b0, b1, b2, a0, a1, a2 = coefficients(stage[1], w0, f.Q ^ (1 / stage[2]), 10 ^ (f.Gain / 40))
			b0, b1, b2, a1, a2 = b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0
			table.move(x, 1, #x, 1, out)
			for _ = 1, stage[2] do
				local x1, x2, y1, y2 = 0, 0, 0, 0
				for i, v in out do
					local y = b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
					x2, x1, y2, y1 = x1, v, y1, y
					out[i] = y
				end
			end
			return out
		end
	end)()
	-- What the wires carry, for src/hearing.luau to mix at 48 kHz on the virtual clock:
	-- players and speech while playing, by Volume, from where they are; device inputs,
	-- from headless.microphones, unless Muted; a listener hears the emitters that share
	-- its group, by GetAudibilityFor and by where they are; and every effect does what
	-- Studio's does, unless bypassed.
	-- An AudioAnalyzer measures the mix at its Input pin on clients, as Studio does:
	-- PeakLevel and RmsLevel over the last 512 samples, whatever the WindowSize, and
	-- GetSpectrum over the last 256, 1024 or 4096 samples for Small, Medium and
	-- Large, Hamming-windowed, as 128, 512 or 2048 levels of 2.5 |X[k]| / N from
	-- 0 Hz in steps of 48000 / N, the last one 0. With nothing sounding, or a device
	-- input upstream, the spectrum is empty. While SpectrumEnabled is false it keeps
	-- the spectrum it had when disabled. The server measures nothing.
	;(function()
		local SIZES = { Small = 256, Medium = 1024, Large = 4096 }
		-- What each effect is in src/sound.rs.
		local EFFECTS = {
			AudioFader = function(o)
				return { kind = "gain", left = o.Volume, right = o.Volume }
			end,
			AudioFilter = function(o)
				return { kind = "biquads", list = host.biquads(o) }
			end,
			AudioEqualizer = function(o)
				local range = o.MidRange
				return { kind = "bands", above = range.Min, below = range.Max, low = o.LowGain, mid = o.MidGain, high = o.HighGain }
			end,
			AudioDistortion = function(o)
				return { kind = "distortion", level = o.Level }
			end,
			AudioTremolo = function(o)
				return {
					kind = "tremolo",
					rate = o.Frequency,
					depth = o.Depth,
					duty = o.Duty,
					shape = o.Shape,
					skew = o.Skew,
					square = o.Square,
				}
			end,
			AudioChorus = function(o)
				return { kind = "sweep", mix = o.Mix, rate = o.Rate, longest = 0.1 * o.Depth ^ 2, chorus = true }
			end,
			AudioFlanger = function(o)
				return { kind = "sweep", mix = o.Mix, rate = o.Rate, longest = 0.01 * o.Depth, chorus = false }
			end,
			AudioEcho = function(o)
				return {
					kind = "echo",
					dry = o.DryLevel,
					wet = o.WetLevel,
					feedback = o.Feedback,
					delay = o.DelayTime,
					ramp = o.RampTime,
				}
			end,
			AudioCompressor = function(o)
				return {
					kind = "compressor",
					threshold = o.Threshold,
					ratio = o.Ratio,
					attack = o.Attack,
					release = o.Release,
					makeup = o.MakeupGain,
				}
			end,
			AudioLimiter = function(o)
				return { kind = "limiter", most = o.MaxLevel, release = o.Release }
			end,
			AudioGate = function(o)
				local range = o.Threshold
				return { kind = "gate", low = range.Min, high = range.Max, attack = o.Attack, release = o.Release }
			end,
			AudioPitchShifter = function(o)
				return { kind = "pitch", ratio = o.Pitch, size = SIZES[o.WindowSize.Name] }
			end,
			AudioReverb = function(o)
				return {
					kind = "reverb",
					dry = o.DryLevel,
					wet = o.WetLevel,
					decay = o.DecayTime,
					ratio = o.DecayRatio,
					density = o.Density,
					diffusion = o.Diffusion,
					early = o.EarlyDelayTime,
					late = o.LateDelayTime,
					cut = o.HighCutFrequency,
					low = o.LowShelfGain,
					deep = o.LowShelfFrequency,
					reference = o.ReferenceFrequency,
				}
			end,
		}
		-- Those that sound on after what goes into them.
		local TAILS = { AudioEcho = true, AudioReverb = true, AudioChorus = true, AudioFlanger = true, AudioPitchShifter = true }
		-- Where the channels of a layout end up among left and right, and how loud: the
		-- top ones and the Sub nowhere.
		local HALF = math.sqrt(0.5)
		local SIDES = {
			Left = { 0, 1 },
			Right = { 1, 1 },
			BackLeft = { 0, HALF },
			BackRight = { 1, HALF },
			SurroundLeft = { 0, HALF },
			SurroundRight = { 1, HALF },
		}
		-- What each ear hears of an emitter, by its direction from the listener's side. Near
		-- the head it comes from everywhere.
		local function toward(cf, at)
			local own = cf:PointToObjectSpace(at)
			local far = own.X * own.X + own.Z * own.Z
			local part = math.pi / (1 + far)
			local s = if far < 1e-12 then 0 else math.sin(part) / part * own.X / math.sqrt(far)
			return host.ears(s)
		end
		-- The connected wires into each instance.
		function host.audioWires()
			local into = {}
			for w in wires do
				local link = links[w]
				if link and link.connected then
					local list = into[link.target]
					if not list then
						list = {}
						into[link.target] = list
					end
					table.insert(list, link)
				end
			end
			for _, list in into do
				table.sort(list, function(a, b)
					return wires[a.wire] < wires[b.wire]
				end)
			end
			return into
		end
		-- The nodes of src/sound.rs for what is wired into a pin, for src/hearing.luau: their
		-- places in its list. `r` is what listens: `r.nodeOf` keeps those of what is in the
		-- list already, `r.wired` is what host.audioWires
		-- gave, `r.tails` the effects that have had sound, `r.found.AudioEmitter`
		-- are the client's emitters, and `add` puts a node there.
		function host.audioNodes(r, add, target, pin)
			local nodeOf, carry = r.nodeOf, nil
			local function wired(o, name)
				local list = {}
				for _, link in r.wired[o] or {} do
					if link.targetPin == name and not silent(link) then
						local at = carry(link.source, link.sourcePin)
						if at then
							table.insert(list, at)
						end
					end
				end
				return list
			end
			local function make(o)
				local class = o.ClassName
				if class == "AudioPlayer" or class == "AudioTextToSpeech" then
					local clip, src, s, at
					if class == "AudioPlayer" then
						src = source(o)
						s = stateOf(src)
						local length = lengthOf(o)
						clip = s.playing and ready(o) and length > 0 and host.clipOf(assetOf(o))
						if not clip then
							return nil
						end
						local _, stop, from, to = regions(src, length)
						at = { stop = stop, loopFrom = from, loopTo = to }
					else
						src, s = o, host.speechState(o)
						clip = s.playing and s.loaded and host.clipOf(o.Text, s.length)
						if not clip then
							return nil
						end
						at = { stop = s.length, loopFrom = 0, loopTo = s.length }
					end
					at.kind, at.clip, at.at, at.speed = "clip", clip, src.TimePosition, src.PlaybackSpeed
					at.loops, at.take = src.Looping, s.takes or 0
					return add(o, "gain", { kind = "gain", from = { add(o, nil, at) }, left = src.Volume, right = src.Volume })
				elseif class == "AudioDeviceInput" then
					local mic = o.Player and (headless.microphones or {})[o.Player.UserId]
					if o.Muted or type(mic) ~= "function" then
						return nil
					end
					local wave = add(o, nil, { kind = "wave", wave = mic })
					return add(o, "gain", { kind = "gain", from = { wave }, left = o.Volume, right = o.Volume })
				elseif class == "AudioListener" then
					local list, cf = {}, frameOf(o)
					for _, e in host.inOrder(r.found.AudioEmitter) do
						local gain = audibility(e, o)
						local from = if gain > 0 then wired(e, "Input") else {}
						if #from > 0 then
							local left, right = toward(cf, frameOf(e).Position)
							table.insert(
								list,
								add(e, o, { kind = "gain", from = from, left = left * gain, right = right * gain, place = true })
							)
						end
					end
					return if #list > 0 then add(o, nil, { kind = "mix", from = list }) else nil
				elseif class == "AudioChannelMixer" then
					local layout = LAYOUTS[o.Layout.Name]
					local list = wired(o, "Input")
					for _, name in layout do
						local side = SIDES[name]
						if side and #layout > 6 and string.find(name, "Back") then
							side = { side[1], 0.596 }
						end
						local from = if side or name == "Center" then wired(o, name) else {}
						if #from > 0 then
							table.insert(
								list,
								add(o, name, { kind = "place", from = from, side = side and side[1], much = side and side[2] })
							)
						end
					end
					return if #list > 0
						then add(o, nil, { kind = if #layout == 1 then "join" else "split", from = list })
						else nil
				end
				local from = wired(o, "Input")
				if #from > 0 and TAILS[class] then
					r.met += 1
					r.tails[o] = r.tails[o] or r.met
				elseif #from == 0 and not r.tails[o] then
					return nil
				end
				local effect = EFFECTS[class]
				local node = if effect and not o.Bypass then effect(o) else { kind = "mix" }
				node.from = from
				if class == "AudioCompressor" then
					node.side = wired(o, "Sidechain")
				end
				return add(o, nil, node)
			end
			function carry(o, name)
				local at = nodeOf[o]
				if at == nil then
					at = make(o) or false
					nodeOf[o] = at
				end
				if at and o.ClassName == "AudioChannelSplitter" and name ~= "Output" then
					if #LAYOUTS[o.Layout.Name] == 1 then
						return add(o, name, { kind = "join", from = { at } })
					elseif name ~= "Left" and name ~= "Right" then
						-- A sound has two channels at most: the others are silent.
						return nil
					end
					return add(o, name, { kind = "side", from = { at }, side = SIDES[name][1] })
				end
				return at or nil
			end
			return wired(target, pin)
		end
		local function clientOf(o)
			local dm = o:FindFirstAncestorOfClass("DataModel")
			return if dm ~= nil and dm ~= env.game then dm else nil
		end
		-- A client listens from when something is wired into one of its analyzers.
		function host.wiredIn(o)
			local game = o.ClassName == "AudioAnalyzer" and clientOf(o)
			if game then
				host.listening(game)
			end
		end
		-- Whether a microphone is upstream, which leaves an analyzer without a spectrum.
		local function fromDevice(o, seen)
			if seen[o] then
				return false
			end
			seen[o] = true
			for w in wires do
				local link = links[w]
				if link and link.connected and link.target == o and not silent(link) then
					local up = link.source
					if up.ClassName == "AudioDeviceInput" or fromDevice(up, seen) then
						return true
					elseif up.ClassName == "AudioListener" then
						for _, e in sharing(up, "AudioEmitter") do
							if audibility(e, up) > 0 and fromDevice(e, seen) then
								return true
							end
						end
					end
				end
			end
			return false
		end
		local function heard(a)
			local game = clientOf(a)
			if not game then
				return 0, 0
			end
			return host.analyzed(game, a, 512)
		end
		local function spectrum(a)
			local game = clientOf(a)
			if not game or fromDevice(a, {}) then
				return {}
			end
			return host.spectrumOf(game, a, SIZES[a.WindowSize.Name]) or {}
		end
		host.derive("AudioAnalyzer", {
			PeakLevel = {
				function(a)
					return (heard(a))
				end,
			},
			RmsLevel = {
				function(a)
					return (select(2, heard(a)))
				end,
			},
		})
		local frozen = {}
		method("AudioAnalyzer", "GetSpectrum", function(a)
			if not a.SpectrumEnabled then
				return table.clone(frozen[a] or {})
			end
			return spectrum(a)
		end)
		host.watchChanges(function(o, key)
			if key == "SpectrumEnabled" and o:IsA("AudioAnalyzer") then
				frozen[o] = if o.SpectrumEnabled then nil else spectrum(o)
			end
		end, { SpectrumEnabled = true })

		-- Speech to text, on clients, from what test fixtures say each source says:
		-- headless.transcripts[asset] for an AudioPlayer, in the asset's time, and
		-- headless.transcripts[userId] for that player's AudioDeviceInput, in time(),
		-- each a list of { start, stop, text }; AudioTextToSpeech says its Text for its
		-- whole length. Speech reaches the Input pin along the wires the analyzer
		-- follows, from sources that sound with a Volume above 0, through listeners
		-- that hear their emitters and faders above 0; filters and effects pass it.
		-- VoiceDetected is true while an utterance sounds. A recording starts with
		-- the voice and ends when it ceases or after 10 seconds, and then Text becomes
		-- the words heard during it, each word taking an even share of its utterance
		-- and heard when its middle passes. Conversions past 1 + 5 a minute for each
		-- player in the experience are dropped. Roblox does not document the delay of
		-- its cloud conversion; here Text is set on the frame the recording ends.
		local MAX_RECORDING = 10
		local states, recent, ticking = {}, {}, nil
		-- On a client's DataModel, as RunService:IsClient decides; host code reads no
		-- LocalPlayer there.
		local function clientSide(o)
			local dm = o:FindFirstAncestorOfClass("DataModel")
			return dm ~= nil and dm ~= env.game
		end
		local function wordsOf(u)
			local from, to, words = u[1], u[2], {}
			for w in string.gmatch(tostring(u[3] or ""), "%S+") do
				table.insert(words, w)
			end
			local share = (to - from) / math.max(#words, 1)
			local out = {}
			for i, w in words do
				out[i] = { w, from + (i - 0.5) * share }
			end
			return out
		end
		local spoken
		local function heard(node, pin, out)
			for _, w in inTurn(wires) do
				local link = links[w]
				if link and link.connected and link.target == node and link.targetPin == pin and not silent(link) then
					spoken(link.source, out)
				end
			end
			return out
		end
		-- out[key] = { at, rate, utterances } for each source sounding speech.
		function spoken(o, out)
			local class = o.ClassName
			local fixture = headless.transcripts or {}
			if class == "AudioPlayer" then
				local src = source(o)
				local list = fixture[assetOf(o)]
				if stateOf(src).playing and ready(o) and src.Volume > 0 and type(list) == "table" then
					out[src] = { src.TimePosition, src.PlaybackSpeed, list }
				end
			elseif class == "AudioTextToSpeech" then
				local s = host.speechState(o)
				if s.playing and s.loaded and o.Volume > 0 then
					out[o] = { o.TimePosition, o.PlaybackSpeed, { { 0, s.length, o.Text } } }
				end
			elseif class == "AudioDeviceInput" then
				local list = o.Player and fixture[o.Player.UserId]
				if not o.Muted and o.Volume > 0 and type(list) == "table" then
					out[o] = { env.time(), 1, list }
				end
			elseif class == "AudioListener" then
				for _, e in sharing(o, "AudioEmitter") do
					if audibility(e, o) > 0 then
						heard(e, "Input", out)
					end
				end
			elseif class == "AudioFader" then
				if o.Bypass or o.Volume > 0 then
					heard(o, "Input", out)
				end
			elseif class == "AudioChannelMixer" then
				heard(o, "Input", out)
				for _, pin in LAYOUTS[o.Layout.Name] do
					heard(o, pin, out)
				end
			elseif class == "AudioFilter" or PASS[class] then
				heard(o, "Input", out)
			end
		end
		local function throttled()
			local now = host.clock()
			while recent[1] and recent[1] <= now - 60 do
				table.remove(recent, 1)
			end
			if #recent >= 1 + 5 * #env.game:GetService("Players"):GetPlayers() then
				return true
			end
			table.insert(recent, now)
			return false
		end
		local function finish(o, st)
			local text = table.concat(st.rec.words, " ")
			st.rec = nil
			if text ~= "" and not throttled() then
				o.Text = text
			end
		end
		local function listen(o, st, dt, now)
			local sources = if o.Enabled and clientSide(o) then heard(o, "Input", {}) else {}
			local voice = false
			for _, entry in sources do
				for _, u in entry[3] do
					if type(u) == "table" and entry[1] >= u[1] and entry[1] < u[2] then
						voice = true
					end
				end
			end
			if not o.Enabled then
				st.rec = nil
			elseif voice and not st.rec then
				st.rec = { started = now, words = {} }
			end
			if st.rec then
				for key, entry in sources do
					local at, prev = entry[1], st.last[key]
					if prev == nil or prev > at then
						prev = at - dt * entry[2]
					end
					for _, u in entry[3] do
						if type(u) == "table" then
							for _, word in wordsOf(u) do
								if word[2] > prev and word[2] <= at then
									table.insert(st.rec.words, word[1])
								end
							end
						end
					end
				end
				if not voice then
					finish(o, st)
				elseif now - st.rec.started >= MAX_RECORDING - 1e-9 then
					finish(o, st)
					st.rec = { started = now, words = {} }
				end
			end
			st.last = {}
			for key, entry in sources do
				st.last[key] = entry[1]
			end
			if st.voice ~= voice then
				st.voice = voice
				o.VoiceDetected = voice
			end
		end
		local function frame(dt)
			local now, targets = env.time(), {}
			for w in wires do
				local link = links[w]
				if link and link.connected and link.target.ClassName == "AudioSpeechToText" then
					targets[link.target] = true
				end
			end
			for o, st in states do
				if host.isDestroyed(o) then
					states[o] = nil
				elseif st.rec or st.voice then
					targets[o] = true
				end
			end
			local live = false
			for o in targets do
				states[o] = states[o] or { voice = false, last = {} }
				listen(o, states[o], dt, now)
				live = live or clientSide(o) or states[o].voice
			end
			if not live and ticking then
				ticking:Disconnect()
				ticking = nil
			end
		end
		-- The clock ticks only while a wire leads to an AudioSpeechToText on a client.
		local targeted = {}
		local function arm()
			for t in targeted do
				if host.isDestroyed(t) then
					targeted[t] = nil
				elseif not ticking and clientSide(t) then
					ticking = heartbeat:Connect(frame)
				end
			end
		end
		host.watchChanges(function(o, key)
			if WIRE_KEYS[key] and host.classOf(o) == "Wire" then
				local target = o.TargetInstance
				if target and target.ClassName == "AudioSpeechToText" then
					targeted[target] = true
				end
				arm()
			elseif key == "Parent" and not ticking and next(targeted) then
				arm()
			end
		end, WIRE_KEYS)
		host.derive("AudioSpeechToText", {
			VoiceDetected = {
				host.derivedProps.stored("VoiceDetected", false),
				function(_, v)
					host.derivedProps.expect("VoiceDetected", "boolean", v)
				end,
			},
		})
	end)()
end
