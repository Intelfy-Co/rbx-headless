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
	local function schedule(a, atTime, play, name)
		if atTime == nil then
			if play then
				start(a)
			else
				setPlaying(a, false)
			end
			return nil
		elseif type(atTime) ~= "number" then
			error(`invalid argument #1 to '{name}' (number expected, got {typeof(atTime)})`, 3)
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
end
