-- What a player hears: headless.record mixes it at 48 kHz on the virtual clock, from the
-- Sounds and the audio instances of the player's client. The samples come from
-- headless.sounds, sound files in the assets folder, headless.waveforms and the files
-- Studio brings; src/sound.rs decodes and mixes them.
return function(host, env)
	local headless = env.headless
	local RATE = 48000
	-- How long the sounds are that every Studio brings, in seconds, so that they last the
	-- same where it isn't installed.
	local BUILT = {
		["action_falling.ogg"] = 10,
		["action_footsteps_plastic.mp3"] = 2.4816326531,
		["action_get_up.mp3"] = 0.5746938776,
		["action_jump.mp3"] = 0.3395918367,
		["action_jump_land.mp3"] = 0.2612244898,
		["action_swim.mp3"] = 4.8848979592,
		["impact_explosion_03.mp3"] = 2.586122449,
		["impact_water.mp3"] = 2.3771428571,
		["oof.ogg"] = 0.3322902494,
		["ouch.ogg"] = 0.3322902494,
		["volume_slider.ogg"] = 0.8454166667,
	}
	-- Older names Studio still plays from the web, by either ending and in any case.
	local OLDER = {
		["bass"] = 1.008,
		["bfsl-minifigfoots1"] = 2.1614,
		["bfsl-minifigfoots2"] = 2.1543,
		["button"] = 0.576,
		["clickfast"] = 0.288,
		["collide"] = 1.2016,
		["electronicpingshort"] = 0.72,
		["flashbulb"] = 0.36,
		["glassbreak"] = 1.5778,
		["halloweenghost"] = 3.1159,
		["halloweenlightning"] = 4.9758,
		["halloweenthunder"] = 3.7103,
		["hit"] = 0.8359,
		["impact_explosion_02"] = 2.1159,
		["kerplunk"] = 0.3657,
		["kid saying ouch"] = 0.648,
		["launching rocket"] = 1.8175,
		["paintball"] = 0.9068,
		["rocket shot"] = 5.3311,
		["rocket whoosh 01"] = 6.1774,
		["short spring sound"] = 0.6217,
		["shoulder fired rocket"] = 1.2481,
		["snap"] = 0.418,
		["splat"] = 0.504,
		["switch"] = 0.2351,
		["switch3"] = 0.3657,
		["swoosh"] = 0.432,
		["swordlunge"] = 0.7837,
		["swordslash"] = 0.6531,
		["unsheath"] = 0.7314,
		["uuhhh"] = 0.3323,
		["victory"] = 1.3061,
	}
	local fixtures, made = {}, {}

	-- The Clip a content ID names, or nil.
	function host.clipOf(uri, seconds)
		if type(uri) ~= "string" or uri == "" then
			return nil
		end
		local id = tonumber(string.match(uri, "^rbxassetid://(%d+)$") or string.match(uri, "[?&]id=(%d+)") or "")
		local all = headless.sounds or {}
		local fixture = all[uri] or (id and all[id])
		if fixture then
			local entry = fixtures[fixture]
			if not entry then
				local channels = fixture.Channels or 1
				if channels ~= 1 and channels ~= 2 then
					error("A sound in headless.sounds has 1 or 2 Channels", 0)
				end
				entry = host.ownSound(fixture.Samples or {}, fixture.Rate or RATE, channels == 2)
				fixtures[fixture] = entry
			end
			return entry
		end
		-- A waveform with a length, taken at the mixer's rate.
		local wave, length = (headless.waveforms or {})[uri], seconds or (headless.soundLengths or {})[uri]
		if type(wave) == "function" and type(length) == "number" and length > 0 then
			local entry = made[wave]
			if not entry or entry.length ~= length then
				local list = table.create(math.ceil(length * RATE), 0)
				for i = 1, #list do
					list[i] = math.clamp(wave((i - 1) / RATE), -1, 1)
				end
				entry = { length = length, clip = host.ownSound(list, RATE, false) }
				made[wave] = entry
			end
			return entry.clip
		end
		local own = string.match(uri, "^rbxasset://(.+)$")
		if own then
			return host.studioSound((string.gsub(own, "\\", "/")))
		end
		return id and host.localSound(id)
	end
	-- How long it lasts, or nil when nothing tells: what headless.soundLengths says first.
	function host.soundLength(uri)
		if type(uri) ~= "string" or uri == "" then
			return nil
		end
		local given = (headless.soundLengths or {})[uri]
		if given ~= nil then
			return given
		end
		local own = string.match(uri, "^rbxasset://sounds[/\\](.+)$")
		if own then
			local stem = string.match(string.lower(own), "^(.+)%.wav$") or string.match(string.lower(own), "^(.+)%.mp3$")
			local known = BUILT[own] or OLDER[stem]
			if known then
				return known
			end
		end
		local clip = host.clipOf(uri)
		return clip and clip:length()
	end

	-- What the ears get of a sound from the side: `s` is how far right it is, from -1 to 1.
	-- The power is the same everywhere. A gain with `place` halves it first.
	function host.ears(s)
		local both = 1 - s * s
		local more = (1 + math.sqrt(math.max(0, 1 - both * both))) / 2
		local near, far = math.sqrt(2 * more), math.sqrt(2 * (1 - more))
		if s < 0 then
			return near, far
		end
		return far, near
	end
	-- An old Sound in the world comes from two places, 18.4 degrees to each side of it, and
	-- 45 from an Attachment with VolumetricAudio Enabled.
	local SPREAD, WIDE = math.rad(18.4), math.rad(45)
	local function pan(ear, from, spread)
		local own = ear:PointToObjectSpace(from)
		if own.Magnitude < 1e-3 then
			return 1, 1
		end
		local dir = own.Unit
		local cos, sin = math.cos(spread), math.sin(spread)
		local a, b = host.ears(math.clamp(dir.X * cos + dir.Z * sin, -1, 1))
		local c, d = host.ears(math.clamp(dir.X * cos - dir.Z * sin, -1, 1))
		return (a + c) / 2, (b + d) / 2
	end
	-- How loud a Sound is from so far, by its RollOffMode.
	local function fade(sound, d, scale)
		local lo, hi = sound.RollOffMinDistance, math.max(sound.RollOffMaxDistance, sound.RollOffMinDistance)
		if d >= hi then
			return 0
		end
		local linear = if d <= lo then 1 else (hi - d) / (hi - lo)
		local inverse = if d <= lo then 1 elseif lo <= 0 then 0 else lo / (lo + (d - lo) * scale)
		local mode = sound.RollOffMode.Name
		if mode == "Linear" then
			return linear
		elseif mode == "LinearSquare" then
			return linear * linear
		elseif mode == "InverseTapered" then
			return math.min(inverse, linear * linear)
		end
		return inverse
	end
	-- How far a Part reaches toward the listener and how broad it seems, by a law fitted to
	-- Studio's levels for cubes, balls and rods. How high it is counts for little.
	local function extent(part, ear)
		local half, cf = part.Size / 2, part.CFrame
		local function along(axis)
			return math.abs(cf.RightVector:Dot(axis)) * half.X
				+ math.abs(cf.UpVector:Dot(axis)) * half.Y
				+ math.abs(cf.LookVector:Dot(axis)) * half.Z
		end
		local to = part.Position - ear.Position
		local up = ear.UpVector
		local side = to:Cross(up)
		side = if side.Magnitude < 1e-4 then ear.RightVector else side.Unit
		local deep, across = along(side:Cross(up)), along(side)
		local more = 0.4 * (across + math.min(along(up), across + deep))
		return deep + more, more + 0.2 * math.min(deep, across)
	end
	-- What each ear hears of a Sound: nothing when it isn't in the world. With
	-- VolumetricAudio Enabled the more of a Part there is in view, the more of a Sound in it
	-- both ears hear alike.
	local function heardFrom(sound, at, ear, scale, volumetric)
		local place
		if not at then
			return nil
		elseif at:IsA("Attachment") then
			place = at.WorldPosition
		elseif at:IsA("BasePart") then
			place = at.Position
		else
			return nil
		end
		local far = (place - ear.Position).Magnitude
		if volumetric and at.ClassName == "Part" then
			local reach, breadth = extent(at, ear)
			local much = fade(sound, math.max(far - reach, 0), scale)
			local wide = if far <= reach then 1 else math.min(1, much * 2 * breadth / far)
			local left, right = pan(ear, place, 0)
			local both = wide * math.sqrt(0.5)
			return much * (left * (1 - wide) + both), much * (right * (1 - wide) + both)
		end
		local much = fade(sound, far, scale)
		if much == 0 then
			return 0, 0
		end
		local left, right = pan(ear, place, if volumetric and at.ClassName == "Attachment" then (if far <= 15 then 2 * WIDE else WIDE) else SPREAD)
		return left * much, right * much
	end

	local function listenerOf(game)
		local service = game:GetService("SoundService")
		local kind, value = service:GetListener()
		if kind == Enum.ListenerType.CFrame then
			return value
		elseif value and kind == Enum.ListenerType.ObjectCFrame then
			return value.CFrame
		end
		local camera = game.Workspace.CurrentCamera
		local eye = camera and camera.CFrame or CFrame.identity
		if value and kind == Enum.ListenerType.ObjectPosition then
			return eye.Rotation + value.Position
		end
		return eye
	end

	-- What each SoundEffect is in src/sound.rs: the same as those of the audio API.
	local EFFECTS = {
		DistortionSoundEffect = function(o)
			return { kind = "distortion", level = o.Level }
		end,
		EqualizerSoundEffect = function(o)
			return { kind = "bands", above = 400, below = 4000, low = o.LowGain, mid = o.MidGain, high = o.HighGain }
		end,
		-- Its Ratio does nothing in Studio, which compresses 2.5 to 1.
		CompressorSoundEffect = function(o)
			return {
				kind = "compressor",
				threshold = o.Threshold,
				ratio = 2.5,
				attack = o.Attack,
				release = o.Release,
				makeup = o.GainMakeup,
			}
		end,
		EchoSoundEffect = function(o)
			return {
				kind = "echo",
				dry = o.DryLevel,
				wet = o.WetLevel,
				feedback = o.Feedback,
				delay = o.Delay,
				ramp = 0,
			}
		end,
		ChorusSoundEffect = function(o)
			return { kind = "sweep", mix = o.Mix, rate = o.Rate, longest = 0.1 * o.Depth ^ 2, chorus = true }
		end,
		FlangeSoundEffect = function(o)
			return { kind = "sweep", mix = o.Mix, rate = o.Rate, longest = 0.01 * o.Depth, chorus = false }
		end,
		TremoloSoundEffect = function(o)
			return { kind = "tremolo", rate = o.Frequency, depth = o.Depth, duty = o.Duty, shape = 0, skew = 0, square = 0 }
		end,
		PitchShiftSoundEffect = function(o)
			return { kind = "pitch", ratio = o.Octave, size = 1024 }
		end,
		ReverbSoundEffect = function(o)
			return {
				kind = "reverb",
				dry = o.DryLevel,
				wet = o.WetLevel,
				decay = o.DecayTime,
				ratio = 0.5,
				density = o.Density,
				diffusion = o.Diffusion,
				early = 0.02,
				late = 0.04,
				cut = 20000,
				low = 0,
				deep = 250,
				reference = 5000,
			}
		end,
	}

	-- What a client's game has that makes or carries sound, and the mixer it goes to.
	local KINDS = { "Sound", "AudioDeviceOutput", "AudioEmitter", "AudioAnalyzer" }
	local rooms = {}

	-- Plays a copy of a Sound where the Sound is or was, for the player alone.
	local function start(r, copy, at)
		local entry = { copy, at }
		table.insert(r.unseen, entry)
		host.playUnseen(copy, function()
			table.remove(r.unseen, table.find(r.unseen, entry))
			r.ids[copy] = nil
		end)
	end
	-- The keys of a set of numbers, from the lowest up, so that a run repeats.
	function host.inOrder(set)
		local list = {}
		for o in set do
			table.insert(list, o)
		end
		table.sort(list, function(a, b)
			return set[a] < set[b]
		end)
		return list
	end
	-- The nodes of src/sound.rs for the next stretch of a client's time.
	local function graph(r)
		local nodes, ids = {}, r.ids
		local function add(key, extra, node)
			local names = ids[key]
			if not names then
				names = {}
				ids[key] = names
			end
			extra = extra or ""
			if not names[extra] then
				r.last += 1
				names[extra] = r.last
			end
			node.id = names[extra]
			table.insert(nodes, node)
			return #nodes
		end
		r.nodeOf, r.wired = {}, host.audioWires()
		-- What goes through the SoundEffects of a Sound or SoundGroup, the lowest Priority
		-- first. Those of a Sound fall silent with it, and those of a group sound on.
		local function through(o, index)
			local list = {}
			for _, e in o:GetChildren() do
				local make = EFFECTS[e.ClassName]
				if make and e.Enabled then
					table.insert(list, e)
				end
			end
			if #list == 0 or not index then
				return index
			end
			if o.ClassName == "SoundGroup" then
				r.met += 1
				r.tails[o] = r.tails[o] or r.met
			end
			table.sort(list, function(a, b)
				return a.Priority < b.Priority
			end)
			for _, e in list do
				local node = EFFECTS[e.ClassName](e)
				node.from = { index }
				if e.ClassName == "CompressorSoundEffect" and e.SideChain then
					local side = r.sideOf[e.SideChain]
					node.side = side and { side }
				end
				index = add(e, nil, node)
			end
			return index
		end
		r.sideOf = {}
		local heard = {}
		local game = r.game
		local ear = listenerOf(game)
		local service = game:GetService("SoundService")
		local rolloff = service.RolloffScale
		-- A setting of the place, which clients have no copy of.
		local setting = host.rawGet(env.game:GetService("SoundService"), "VolumetricAudio")
		local volumetric = setting.Name == "Enabled"
		-- Sounds go into their SoundGroup, or out.
		local groups, named = {}, 0
		local function groupOf(group)
			local g = groups[group]
			if not g then
				local up = group.Parent
				local over = if up and up:IsA("SoundGroup") then groupOf(up) else nil
				named += 1
				g = { from = {}, n = named, deep = if over then over.deep + 1 else 0, up = over and up }
				groups[group] = g
			end
			return g
		end
		local function into(group, index)
			table.insert(if group then groupOf(group).from else heard, index)
		end
		local function mix(sound, at)
			local id = sound.SoundId
			local source
			if sound.Playing and host.soundLoaded(sound) then
				local length = host.soundLength(id)
				local clip = length and length > 0 and host.clipOf(id)
				if clip then
					local _, stop, from, to = host.soundRegions(sound, length)
					source = add(sound, nil, {
						kind = "clip",
						clip = clip,
						at = sound.TimePosition,
						speed = sound.PlaybackSpeed,
						stop = stop,
						loopFrom = from,
						loopTo = to,
						loops = sound.Looped,
						take = host.soundTakes(sound),
					})
				elseif length then
					headless.missingAssets[id] = true
				end
			end
			source = through(sound, source)
			if not source then
				return
			end
			local volume = sound.Volume
			local left, right = heardFrom(sound, at, ear, rolloff, volumetric)
			into(
				sound.SoundGroup,
				add(sound, "gain", {
					kind = "gain",
					from = { source },
					left = volume * (left or 1),
					right = volume * (right or 1),
					place = left ~= nil,
				})
			)
		end
		for _, sound in host.inOrder(r.found.Sound) do
			mix(sound, sound.Parent)
		end
		-- One with PlayOnRemove that left plays, unless it only moved.
		for _, left in r.leaving do
			if not left[3]:IsDescendantOf(game) then
				start(r, left[1], left[2])
			end
		end
		table.clear(r.leaving)
		for _, copy in r.unseen do
			mix(copy[1], copy[2])
		end
		for _, group in host.inOrder(r.tails) do
			if group.ClassName == "SoundGroup" and group.Parent then
				groupOf(group)
			end
		end
		local order = {}
		for group in groups do
			table.insert(order, group)
		end
		table.sort(order, function(a, b)
			a, b = groups[a], groups[b]
			return if a.deep == b.deep then a.n < b.n else a.deep > b.deep
		end)
		for _, group in order do
			local g = groups[group]
			local index = add(group, nil, { kind = "gain", from = g.from, left = group.Volume, right = group.Volume })
			r.sideOf[group] = index
			into(g.up, through(group, index))
		end
		for _, a in host.inOrder(r.found.AudioAnalyzer) do
			local from = host.audioNodes(r, add, a, "Input")
			if #from > 0 then
				add(a, nil, { kind = "tap", from = from })
			end
		end
		if r.keep > 0 then
			for _, output in host.inOrder(r.found.AudioDeviceOutput) do
				local player = output.Player
				if player == nil or player == r.me then
					for _, index in host.audioNodes(r, add, output, "Input") do
						table.insert(heard, index)
					end
				end
			end
		end
		add("out", nil, { kind = "mix", from = heard })
		return nodes
	end

	-- Mixes up to a time.
	local function advance(r, to)
		local n = math.round((to - r.since) * RATE) - r.done
		if n <= 0 then
			return
		end
		r.done += n
		local nodes = graph(r)
		for _, node in nodes do
			if node.kind == "wave" then
				-- A microphone's samples, by the time.
				node.samples = table.create(n, 0)
				for i = 1, n do
					node.samples[i] = math.clamp(node.wave(to - (n - i) / RATE), -1, 1)
				end
			end
		end
		r.mixer:run(n, nodes, r.keep > 0)
	end
	local function hear(to)
		for _, r in rooms do
			advance(r, to)
		end
	end

	-- Starts to listen in a client's game, once.
	function host.listening(game)
		if rooms[game] then
			return rooms[game]
		end
		local r = {
			game = game,
			me = game:GetService("Players").LocalPlayer,
			mixer = host.mixer(),
			since = env.time(),
			done = 0,
			ids = {},
			last = 0,
			tails = {},
			unseen = {},
			leaving = {},
			met = 0,
			keep = 0,
			found = {},
		}
		for _, kind in KINDS do
			r.found[kind] = {}
		end
		local function meet(o)
			local set = r.found[o.ClassName]
			if set then
				r.met += 1
				set[o] = r.met
				if o.ClassName == "Sound" then
					host.meetSound(o)
				end
			end
		end
		for _, o in game:GetDescendants() do
			meet(o)
		end
		game.DescendantAdded:Connect(meet)
		game.DescendantRemoving:Connect(function(o)
			local set = r.found[o.ClassName]
			if set then
				set[o] = nil
				if o.ClassName == "Sound" and o.PlayOnRemove then
					table.insert(r.leaving, { host.clone(o), o.Parent, o })
				end
			end
			if r.ids[o] or r.tails[o] then
				r.ids[o], r.tails[o] = nil, nil
			end
		end)
		rooms[game] = r
		host.phases.hear = hear
		return r
	end
	function host.hearUnseen(game, sound, at)
		local r = rooms[game]
		if r then
			start(r, host.clone(sound), at)
		end
	end
	-- An analyzer's peak and mean over its last n samples, and its spectrum.
	function host.analyzed(game, a, n)
		local r = rooms[game]
		local id = r and r.ids[a]
		if not id then
			return 0, 0
		end
		return r.mixer:heard(id[""], n)
	end
	function host.spectrumOf(game, a, n)
		local r = rooms[game]
		local id = r and r.ids[a]
		return id and r.mixer:spectrum(id[""], n)
	end
	function host.playbackLoudness(sound)
		local dm = sound.Playing and sound:FindFirstAncestorOfClass("DataModel")
		local clip = dm and dm ~= env.game and host.clipOf(sound.SoundId)
		return if clip then 1000 * clip:loudness(sound.TimePosition, sound.PlaybackSpeed) else 0
	end

	-- Records what a player hears until its Stop, which returns {Length, Rate, Samples,
	-- Path} and measures: Samples is a buffer of 32-bit floats, left and right in turn.
	-- With a Path it is saved as a WAV file in the --recordings directory too.
	function headless.record(player, options)
		local path = options and options.Path
		return host.record(player, path and host.recordingFile(path))
	end
	function host.record(player, file)
		local r = host.listening(headless.clientGame(player))
		advance(r, env.time())
		r.keep += 1
		local first = r.mixer:count()
		local result
		return {
			Stop = function()
				if result then
					return result
				end
				advance(r, env.time())
				local mixer = r.mixer:cut(first)
				r.keep -= 1
				if r.keep == 0 then
					r.mixer:clear()
				end
				if file then
					mixer:save(file)
				end
				result = {
					Length = mixer:length(),
					Rate = RATE,
					Samples = mixer:samples(),
					Path = file,
					Level = function(_, from, to)
						return mixer:level(from, to)
					end,
					Tone = function(_, hertz, from, to)
						return mixer:tone(hertz, from, to)
					end,
				}
				return result
			end,
		}
	end
end
