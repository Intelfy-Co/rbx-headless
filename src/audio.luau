-- The audio API's players. An AudioPlayer's asset, its Asset or AudioContent, has
-- the length headless.soundLengths gives it; with none it never becomes ready.
-- Playback runs on the virtual clock, which is SoundService:GetMixerTime(): the
-- TimePosition advances by PlaybackSpeed within PlaybackRegion, wraps at LoopRegion
-- while Looping and fires Looped, and otherwise stops at the end and fires Ended.
-- Play and Stop with a time are scheduled against the mixer clock. No audio is
-- produced. A client's copy of a server AudioPlayer reads the server's playback.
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
		return if id ~= "" then (headless.soundLengths or {})[id] else nil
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
	local wires, links = {}, {}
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
			for w in wires do
				local link = links[w]
				if w ~= skip and link and link.connected and link.source == node and not seen[link.target] then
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
		for w in wires do
			local l = links[w]
			if w ~= skip and l and l.connected and l.source == src and l.target == dst and l.sourcePin == srcPin and l.targetPin == dstPin then
				return true
			end
		end
		return false
	end
	-- A wire connects only with both its ends in the place, as it must be.
	local function inPlace(o)
		return typeof(o) == "Instance" and o:FindFirstAncestorOfClass("DataModel") ~= nil
	end
	local function evaluate(w)
		local old = links[w] or { connected = false }
		local gone = host.isDestroyed(w)
		local src, dst = if gone then nil else w.SourceInstance, if gone then nil else w.TargetInstance
		local srcPin, dstPin = if gone then nil else w.SourceName, if gone then nil else w.TargetName
		local ok = src ~= nil
			and inPlace(w)
			and inPlace(src)
			and inPlace(dst)
			and dst ~= nil
			and not host.isDestroyed(src)
			and not host.isDestroyed(dst)
			and table.find(pins(src, 2), srcPin) ~= nil
			and table.find(pins(dst, 1), dstPin) ~= nil
			and not reaches(dst, src, w)
			and not joined(src, srcPin, dst, dstPin, w)
		local new = { connected = ok, source = src, target = dst, sourcePin = srcPin, targetPin = dstPin }
		if old.connected and (not ok or old.source ~= src or old.target ~= dst or old.sourcePin ~= new.sourcePin or old.targetPin ~= new.targetPin) then
			links[w] = { connected = false }
			wiring(old.source, false, old.sourcePin, w, old.target)
			wiring(old.target, false, old.targetPin, w, old.source)
			old = links[w]
		end
		links[w] = new
		if ok and not old.connected then
			wiring(src, true, new.sourcePin, w, dst)
			wiring(dst, true, new.targetPin, w, src)
		end
	end
	local WIRE_KEYS = { SourceInstance = true, TargetInstance = true, SourceName = true, TargetName = true, Parent = true }
	local function evaluateAll()
		for w in wires do
			evaluate(w)
			if host.isDestroyed(w) then
				wires[w], links[w] = nil, nil
			end
		end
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
		if key == "Parent" and next(wires) and not o:IsA("Wire") then
			evaluateAll()
		end
		if WIRE_KEYS[key] and o:IsA("Wire") then
			wires[o] = true
			local seen = told[o] or { SourceName = "Output", TargetName = "Input" }
			told[o] = seen
			local now = o[key]
			if seen[key] == now then
				return
			end
			seen[key] = now
			local was = linked(o)
			evaluateAll()
			local ends = key == "SourceInstance" or key == "TargetInstance" or key == "Parent"
			report(o, if ends and (now ~= nil or was and key ~= "Parent") and inPlace(o) then 2 else 1)
			-- A destroyed wire is marked so only after its Parent changes.
			if key == "Parent" and o.Parent == nil then
				env.task.defer(evaluateAll)
			end
		end
	end)
	host.derive("Wire", {
		Connected = {
			function(w)
				if links[w] == nil and not host.isDestroyed(w) and (w.SourceInstance or w.TargetInstance) then
					wires[w] = true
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
			for w in wires do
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
	-- distance curve, the inverse-square law, which here is min(1, 1 / d^2) with d in
	-- studs, as Roblox does not document its reference distance.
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
	local function inverseSquare(d)
		return if d <= 1 then 1 else 1 / (d * d)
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
	local function emitterVolume(e, d)
		local mode = e.DistanceAttenuationMode.Name
		if mode == "Custom" then
			return sample(curveOf(e, "distance"), d, inverseSquare)
		end
		local bounds = e.DistanceAttenuationBounds
		local lo, hi = bounds.Min, bounds.Max
		local linear = if d <= lo then 1 elseif d >= hi then 0 else (hi - d) / (hi - lo)
		local inverse = if d <= lo then 1 else lo / d
		if mode == "Linear" then
			return linear
		elseif mode == "LinearSquared" then
			return linear * linear
		elseif mode == "Inverse" then
			return inverse
		end
		return math.min(inverse, linear * linear)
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
	-- Audio analysis, from the signals test fixtures give: headless.waveforms[asset]
	-- for an AudioPlayer and headless.waveforms[text] for an AudioTextToSpeech, as
	-- GetWaveformAsync reads them, and headless.microphones[userId] for the
	-- AudioDeviceInput of that player, each a function of the time in seconds that
	-- returns a sample from -1 to 1. Signals are mixed at 48 kHz on the virtual clock
	-- along connected wires: players and speech while playing, by Volume, from where
	-- they started; device inputs unless Muted, by Volume; a listener hears the
	-- emitters that share its group, by GetAudibilityFor; a fader scales by Volume
	-- and a filter filters with GetGainAt's designs, unless bypassed. Other effects
	-- pass their input through, as Roblox does not document how they process it.
	-- An AudioAnalyzer measures the mix at its Input pin on clients, as Studio does:
	-- PeakLevel and RmsLevel over the last 512 samples, whatever the WindowSize, and
	-- GetSpectrum over the last 256, 1024 or 4096 samples for Small, Medium and
	-- Large, Hamming-windowed, as 128, 512 or 2048 levels of 2.5 |X[k]| / N from
	-- 0 Hz in steps of 48000 / N, the last one 0. With nothing sounding, or a device
	-- input upstream, the spectrum is empty. While SpectrumEnabled is false it keeps
	-- the spectrum it had when disabled. The server measures nothing.
	;(function()
		local RATE, BUFFER, WARMUP = 48000, 512, 2048
		local SIZES = { Small = 256, Medium = 1024, Large = 4096 }
		local PASS = {}
		for _, name in {
			"AudioChorus",
			"AudioCompressor",
			"AudioDistortion",
			"AudioEcho",
			"AudioEqualizer",
			"AudioFlanger",
			"AudioGate",
			"AudioLimiter",
			"AudioPitchShifter",
			"AudioChannelSplitter",
			"AudioReverb",
			"AudioTremolo",
		} do
			PASS[name] = true
		end
		local signal
		local function add(mix, x)
			if not mix then
				return x
			end
			for i, v in x do
				mix[i] += v
			end
			return mix
		end
		-- The sum of the signals wired into a pin, or nil when none sounds.
		local function into(node, pin, n, seen)
			local mix
			for w in wires do
				local link = links[w]
				if link and link.connected and link.target == node and link.targetPin == pin and not silent(link) then
					local x = signal(link.source, n, seen)
					if x then
						mix = add(mix, x)
					end
				end
			end
			return mix
		end
		-- n samples of a function of each sample's age in seconds, oldest first.
		local function sampled(n, fn)
			local out = table.create(n, 0)
			for i = 1, n do
				out[i] = fn((n - i) / RATE)
			end
			return out
		end
		local function played(n, o, s, wave, from, to)
			local now = env.time()
			local since, at, speed, volume = now - (s.since or now), o.TimePosition, o.PlaybackSpeed, o.Volume
			local looping = o.Looping and to > from
			return sampled(n, function(age)
				if age > since then
					return 0
				end
				local t = at - age * speed
				if looping and t < from then
					t = to - (from - t) % (to - from)
				end
				return math.clamp(wave(t), -1, 1) * volume
			end)
		end
		function signal(o, n, seen)
			local class = o.ClassName
			if class == "AudioPlayer" then
				local src = source(o)
				local s, wave, length = stateOf(src), (headless.waveforms or {})[assetOf(o)], lengthOf(o)
				if not (s.playing and ready(o) and type(wave) == "function") then
					return nil
				end
				local _, _, from, to = regions(src, length)
				return played(n, src, s, wave, from, to)
			elseif class == "AudioTextToSpeech" then
				local s, wave = host.speechState(o), (headless.waveforms or {})[o.Text]
				if not (s.playing and s.loaded and type(wave) == "function") then
					return nil
				end
				return played(n, o, s, wave, 0, s.length)
			elseif class == "AudioDeviceInput" then
				seen.device = true
				local mic = o.Player and (headless.microphones or {})[o.Player.UserId]
				if o.Muted or type(mic) ~= "function" then
					return nil
				end
				local now, volume = env.time(), o.Volume
				return sampled(n, function(age)
					return math.clamp(mic(now - age), -1, 1) * volume
				end)
			elseif class == "AudioListener" then
				local mix
				for _, e in sharing(o, "AudioEmitter") do
					local gain = audibility(e, o)
					local x = gain > 0 and into(e, "Input", n, seen)
					if x then
						for i, v in x do
							x[i] = v * gain
						end
						mix = add(mix, x)
					end
				end
				return mix
			elseif class == "AudioFader" then
				local x = into(o, "Input", n, seen)
				if x and not o.Bypass then
					local volume = o.Volume
					for i, v in x do
						x[i] = v * volume
					end
				end
				return x
			elseif class == "AudioFilter" then
				if o.Bypass then
					return into(o, "Input", n, seen)
				end
				-- Filtered from rest a while earlier, so the window holds no start-up.
				local x = into(o, "Input", n + WARMUP, seen)
				return x and table.move(host.filterSamples(o, x), WARMUP + 1, WARMUP + n, 1, table.create(n, 0))
			elseif class == "AudioChannelMixer" then
				-- Signals here have one channel, so the channels count by their mean.
				local mix, layout = into(o, "Input", n, seen), LAYOUTS[o.Layout.Name]
				for _, pin in layout do
					local x = into(o, pin, n, seen)
					if x then
						for i, v in x do
							x[i] = v / #layout
						end
						mix = add(mix, x)
					end
				end
				return mix
			elseif PASS[class] then
				return into(o, "Input", n, seen)
			end
			return nil
		end
		local function onClient(o)
			local dm = o:FindFirstAncestorOfClass("DataModel")
			local service = dm and dm:FindFirstChildOfClass("Players")
			return service ~= nil and service.LocalPlayer ~= nil
		end
		local function measure(a, n)
			local seen = {}
			if not onClient(a) then
				return nil, seen
			end
			return into(a, "Input", n, seen), seen
		end
		-- Radix-2 transforms of n samples, with the bit reversal, twiddles and
		-- Hamming window kept for each size.
		local plans = {}
		local function plan(n)
			local p = plans[n]
			if p then
				return p
			end
			p = { rev = table.create(n, 0), cos = {}, sin = {}, win = table.create(n, 0) }
			local bits = math.round(math.log(n, 2))
			for i = 0, n - 1 do
				local r, v = 0, i
				for _ = 1, bits do
					r, v = r * 2 + v % 2, v // 2
				end
				p.rev[i + 1] = r + 1
				p.win[i + 1] = 0.54 - 0.46 * math.cos(2 * math.pi * i / n)
			end
			for m = 0, n / 2 - 1 do
				p.cos[m + 1], p.sin[m + 1] = math.cos(2 * math.pi * m / n), math.sin(2 * math.pi * m / n)
			end
			plans[n] = p
			return p
		end
		local function levels(x)
			local n = #x
			local p = plan(n)
			local re, im = table.create(n, 0), table.create(n, 0)
			for i, v in x do
				re[p.rev[i]] = v * p.win[i]
			end
			local size = 2
			while size <= n do
				local half, step = size // 2, n // size
				for start = 1, n, size do
					for k = 0, half - 1 do
						local wr, wi = p.cos[k * step + 1], p.sin[k * step + 1]
						local a, b = start + k, start + k + half
						local tr, ti = re[b] * wr + im[b] * wi, im[b] * wr - re[b] * wi
						re[b], im[b] = re[a] - tr, im[a] - ti
						re[a], im[a] = re[a] + tr, im[a] + ti
					end
				end
				size *= 2
			end
			local out = table.create(n // 2, 0)
			for k = 1, n // 2 - 1 do
				out[k] = 2.5 * math.sqrt(re[k] * re[k] + im[k] * im[k]) / n
			end
			return out
		end
		local function spectrum(a)
			local x, seen = measure(a, SIZES[a.WindowSize.Name])
			if not x or seen.device then
				return {}
			end
			return levels(x)
		end
		host.derive("AudioAnalyzer", {
			PeakLevel = {
				function(a)
					local peak = 0
					for _, v in measure(a, BUFFER) or {} do
						peak = math.max(peak, math.abs(v))
					end
					return peak
				end,
			},
			RmsLevel = {
				function(a)
					local sum = 0
					for _, v in measure(a, BUFFER) or {} do
						sum += v * v
					end
					return math.sqrt(sum / BUFFER)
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
		end)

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
			for w in wires do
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
			if WIRE_KEYS[key] and o:IsA("Wire") then
				local target = o.TargetInstance
				if target and target.ClassName == "AudioSpeechToText" then
					targeted[target] = true
				end
				arm()
			elseif key == "Parent" and not ticking and next(targeted) then
				arm()
			end
		end)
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
