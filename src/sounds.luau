-- Sounds, as Studio playtests showed on 2026-12-25. One loads once it is in the place,
-- when its length is known, from its file or headless.soundLengths: within a frame the
-- first time that its side needs a file, and at once from then on. One that leaves the
-- place is no longer loaded, but goes on from where it was when it is back.
--
-- Sounds play on the virtual clock: TimePosition advances by PlaybackSpeed, a looped sound
-- wraps and fires DidLoop, and any other sound stops at its end and fires Ended. Play
-- starts from the TimePosition a script last set, or 0, and Playing plays on from where it
-- is. With PlaybackRegionsEnabled, PlaybackRegion (unless its ends are equal) bounds where
-- playback starts and stops, within 0 and TimeLength, and LoopRegion (unless its ends are
-- equal) where a looped sound wraps, within the playback region. Every client plays its own
-- copy of what the server plays.
return function(host, env, heartbeat)
	local method = host.method
	local get = host.rawGet
	local sounds = host.byObject()
	-- Sounds that play on by themselves, seen by no script.
	local unseen, met = {}, 0
	local soundClock

	---- Loading
	-- What each sound last heard of its file: its ID, whether that is loaded, and whether
	-- any ever was.
	local loads = host.byObject()
	local placed = host.byObject()
	-- The files each side has had, the server's under true.
	local files = {}
	local function filesOf(sound)
		local side = host.contextOf(sound) or true
		local list = files[side]
		if not list then
			list = table.clone(files.start or {})
			files[side] = list
		end
		return list
	end
	local function known(id)
		return id ~= "" and host.soundLength(id) ~= nil
	end
	local function inPlace(sound)
		return sound:FindFirstAncestorOfClass("DataModel") ~= nil
	end
	local function tell(sound, key)
		host.propertyChanged(sound, key)
	end
	local function isLoaded(sound)
		if unseen[sound] then
			return known(sound.SoundId)
		end
		local id, load = sound.SoundId, loads[sound]
		if load and load.id == id then
			return load.ok
		end
		-- Nobody told: it is a client's copy, or was in the place from the start.
		if load or not (host.original(sound) or placed[sound]) or not inPlace(sound) then
			return false
		elseif not known(id) then
			if id ~= "" and sound.Playing then
				host.limit("missingSoundLength")
			end
			return false
		end
		host.keep(loads, sound, { id = id, ok = true, ever = true })
		return true
	end
	host.soundLoaded = isLoaded
	-- `direct` is for one put into the place by itself: the server still reads it as not
	-- loaded in the handlers of its first Loaded.
	local function load(sound, direct)
		local id = sound.SoundId
		local before = loads[sound]
		local state = { id = id, ok = false, ever = before ~= nil and before.ever }
		host.keep(loads, sound, state)
		if id == "" then
			return
		end
		local list = filesOf(sound)
		local function done()
			local late = direct and not state.ever and not host.contextOf(sound)
			state.ok, state.ever = not late, true
			tell(sound, "IsLoaded")
			tell(sound, "TimeLength")
			sound.Loaded:fire(id)
			state.ok = loads[sound] == state and inPlace(sound)
		end
		if list[id] and known(id) then
			return done()
		end
		env.task.delay(0, function()
			if loads[sound] ~= state or sound.SoundId ~= id or not inPlace(sound) then
				return
			elseif known(id) then
				list[id] = true
				direct = false
				done()
			else
				if sound.Playing then
					host.limit("missingSoundLength")
				end
				tell(sound, "TimeLength")
			end
		end)
	end
	local function unload(sound)
		if isLoaded(sound) then
			loads[sound].ok = false
			tell(sound, "IsLoaded")
		end
	end
	local function each(o, fn, direct)
		if host.classOf(o) == "Sound" then
			fn(o, direct)
		end
		for _, child in get(o, "GetChildren")(o) do
			each(child, fn)
		end
	end
	local function placeOf(o)
		return o and (if host.classOf(o) == "DataModel" then o else o:FindFirstAncestorOfClass("DataModel"))
	end
	-- Before `o` leaves `from` for `to`, or, with `after`, once it is there.
	function host.soundsMoved(o, from, to, after)
		if host.classOf(o) ~= "Sound" and #get(o, "GetChildren")(o) == 0 then
			return
		end
		local old, new = placeOf(from), placeOf(to)
		if old == new then
			return
		elseif after then
			if new and o.Parent == to then
				each(o, load, true)
			end
		elseif old then
			each(o, unload)
		end
	end
	-- The sounds that a place starts with have loaded.
	function host.soundsLoad()
		local start = {}
		files.start = start
		for _, sound in game:QueryDescendants("Sound") do
			start[sound.SoundId] = true
			host.keep(placed, sound, true)
		end
		host.derivedProps.derive("Sound", {
			IsLoaded = { isLoaded },
			IsPaused = {
				function(sound)
					return not sound.Playing
				end,
			},
			PlaybackLoudness = {
				function(sound)
					return host.playbackLoudness(sound)
				end,
			},
		})
	end

	---- Playing
	local function regions(sound, length)
		local start, stop = 0, length
		if sound.PlaybackRegionsEnabled then
			local play = sound.PlaybackRegion
			local from, to = math.clamp(play.Min, 0, length), math.clamp(play.Max, 0, length)
			if from ~= to then
				start, stop = from, to
			end
			local loop = sound.LoopRegion
			if loop.Min ~= loop.Max then
				return start, stop, math.clamp(loop.Min, start, stop), math.clamp(loop.Max, start, stop)
			end
		end
		return start, stop, start, stop
	end
	host.soundRegions = regions
	-- How often it has been started, for src/hearing.luau.
	function host.soundTakes(sound)
		local state = sounds[sound]
		return state and state.takes or 0
	end
	-- Playback moves it on each side by itself, and tells nobody.
	local function put(sound, at)
		host.rawSet(sound, "TimePosition", at)
	end
	-- One that plays before the start of its region goes there.
	local function begin(sound)
		if isLoaded(sound) then
			local from = regions(sound, host.soundLength(sound.SoundId))
			if sound.TimePosition < from then
				put(sound, from)
			end
		end
	end
	local function soundFrame(dt)
		local list = {}
		for sound in next, sounds do
			if sound.Playing and isLoaded(sound) then
				table.insert(list, sound)
			end
		end
		-- The last one to come first, as in Studio.
		table.sort(list, function(a, b)
			return sounds[a].n > sounds[b].n
		end)
		for _, sound in list do
			local state = sounds[sound]
			if not state or not sound.Playing or not isLoaded(sound) then
				continue
			end
			local length = host.soundLength(sound.SoundId)
			if not length or length <= 0 then
				continue
			end
			local start, stop, from, to = regions(sound, length)
			local was = math.max(sound.TimePosition, start)
			local at = was + dt * sound.PlaybackSpeed
			if at >= to and sound.Looped and to > from then
				state.loops += 1
				-- A client starts over when a script put it past the end.
				put(sound, if was > to and host.contextOf(sound) then from else from + (at - to) % (to - from))
				if not state.counted then
					-- A handler reads the count as it is when it is called.
					state.counted = true
					rawset(sound.DidLoop, "latest", function()
						return sound.SoundId, state.loops
					end)
				end
				sound.DidLoop:fire(sound.SoundId, state.loops)
			elseif at >= stop then
				put(sound, 0)
				if unseen[sound] then
					host.rawSet(sound, "Playing", false)
					unseen[sound]()
					unseen[sound], sounds[sound] = nil, nil
				else
					-- It still counts as Playing for the handlers of Ended, though there is
					-- nothing left to stop, and stops after them, unless one stopped it.
					if state.again then
						state.again = nil
						host.rawSet(sound, "Playing", false)
						sound.Ended:fire(sound.SoundId)
						continue
					end
					state.over = true
					sound.Ended:fire(sound.SoundId)
					if state.over then
						state.over = nil
						host.rawSet(sound, "Playing", false)
					end
				end
			else
				put(sound, at)
			end
		end
	end
	local function soundState(sound)
		local state = sounds[sound]
		if not state then
			met += 1
			state = { loops = 0, takes = 0, start = sound.TimePosition, n = met }
			host.keep(sounds, sound, state)
			soundClock = soundClock or heartbeat:Connect(soundFrame)
		end
		return state
	end
	-- One that is Playing moves on, however it came to.
	function host.meetSound(sound)
		if sound.Playing then
			soundState(sound)
		end
	end
	-- Plays a copy no script sees, until it ends; done is told then.
	function host.playUnseen(copy, done)
		unseen[copy] = done
		local state = soundState(copy)
		rawset(sounds, copy, state)
		local length = host.soundLength(copy.SoundId)
		put(copy, if length and length > 0 then (regions(copy, length)) else 0)
		host.rawSet(copy, "Playing", true)
	end
	-- Its own changes, which it takes to the other copies itself.
	local own
	local function changed(sound, key)
		own = sound
		host.propertyChanged(sound, key)
		own = nil
	end
	-- One that a handler of Ended stopped, and plays again.
	local function restart(sound)
		local state = soundState(sound)
		if state.over then
			state.over, state.again = nil, true
		end
	end
	-- Nor does anybody hear that a handler of Ended stops it.
	local report = host.beforeReport.Playing
	function host.beforeReport.Playing(o, value, prior)
		local state = sounds[o]
		if state and state.over and not value then
			return {}
		end
		return report and report(o, value, prior)
	end
	local function playing(sound, value)
		if sound.Playing ~= value then
			local state = soundState(sound)
			if state.over and not value then
				host.rawSet(sound, "Playing", false)
				return
			end
			if value then
				restart(sound)
				begin(sound)
			end
			host.rawSet(sound, "Playing", value)
			changed(sound, "Playing")
		end
	end
	local function move(sound, at, quiet)
		local moved = sound.TimePosition ~= at
		put(sound, at)
		if moved and not quiet then
			changed(sound, "TimePosition")
		end
	end
	-- Does it to the other copies: the server's to those of all clients, and a client's
	-- to the server's and theirs, unless RespectFilteringEnabled is set.
	local function elsewhere(sound, fn)
		if not host.contextOf(sound) then
			host.echo(sound, fn)
		elseif not host.rawGet(game:GetService("SoundService"), "RespectFilteringEnabled") then
			host.relay(sound, function(copy)
				fn(copy, true)
			end)
		end
	end
	local function everywhere(sound, fn)
		fn(sound)
		elsewhere(sound, fn)
	end
	host.watchChanges(function(o, key, same)
		if o.ClassName ~= "Sound" then
			return
		elseif own == o then
			own = nil
			return
		elseif key == "SoundId" or key == "AudioContent" then
			local before = loads[o]
			if before and before.id == o.SoundId or not before and same then
				return
			end
			host.keep(loads, o, { id = o.SoundId, ok = false, ever = before ~= nil and before.ever })
			if before and before.ok then
				tell(o, "IsLoaded")
			end
			if inPlace(o) then
				load(o)
			end
			return
		end
		host.meetSound(o)
		if key == "TimePosition" then
			local at = o.TimePosition
			soundState(o).start = at
			if not host.replicating then
				elsewhere(o, function(copy, quiet)
					soundState(copy).start = at
					move(copy, at, quiet)
				end)
			end
		elseif key == "Playing" then
			local value = o.Playing
			if same then
				return
			elseif value then
				restart(o)
				begin(o)
			end
			if host.contextOf(o) and not host.replicating then
				elsewhere(o, function(copy)
					playing(copy, value)
				end)
			end
		end
	end, { Playing = true, Parent = true, TimePosition = true, SoundId = true, AudioContent = true }, function(class)
		return class == "Sound"
	end)
	-- A Sound outside the place changes, and says no more than that.
	method("Sound", "Play", function(s)
		local at = soundState(s).start
		if s.SoundId ~= "" and not known(s.SoundId) then
			host.limit("missingSoundLength")
		end
		if not inPlace(s) then
			move(s, at)
			playing(s, true)
			return
		end
		everywhere(s, function(copy, quiet)
			local state = soundState(copy)
			met += 1
			state.takes, state.n = state.takes + 1, met
			state.loops = 0
			if not copy.Playing or state.over then
				copy.Played:fire(copy.SoundId)
			end
			move(copy, at, quiet)
			playing(copy, true)
		end)
	end)
	local function stop(copy, quiet)
		local state = soundState(copy)
		playing(copy, false)
		state.start, state.loops = 0, 0
		move(copy, 0, quiet)
	end
	method("Sound", "Stop", function(s)
		if not s.Playing or soundState(s).over then
			return
		elseif not inPlace(s) then
			return stop(s)
		end
		everywhere(s, function(copy, quiet)
			if copy.Playing and not soundState(copy).over then
				copy.Stopped:fire(copy.SoundId)
				stop(copy, quiet)
			end
		end)
	end)
	for name, to in { Pause = false, Resume = true } do
		local event = name .. "d"
		method("Sound", name, function(s)
			if s.Playing == to then
				return
			elseif not inPlace(s) then
				return playing(s, to)
			end
			everywhere(s, function(copy)
				if copy.Playing ~= to then
					copy[event]:fire(copy.SoundId)
					playing(copy, to)
				end
			end)
		end)
	end
end
