-- VideoPlayers and VideoSamplers. A VideoPlayer's VideoContent has the length and
-- resolution headless.videos gives it, as a VideoFrame's does; without an entry it
-- fails to load. It loads on the next frame after Play, or stays unloaded. The server's
-- Play, Pause and Unload reach the copies on clients, which then play on their own, so a
-- LocalScript may play or pause its copy alone. Playback runs on the virtual clock and
-- nothing is shown or heard. LoadAsync is missing: Studio raised "loadAsync is not
-- enabled" on 2026-12-22.
return function(host, env, heartbeat)
	local method, event, headless, task = host.method, host.event, env.headless, env.task
	local get, set = host.rawGet, host.rawSet
	local players, clock = {}, nil
	local function entryOf(v)
		local content = get(v, "VideoContent")
		return host.videoEntry(content and content.Uri)
	end
	local function stateOf(v)
		local s = players[v]
		if not s then
			-- A client's copy starts from what the server's is doing.
			local from = host.original(v)
			local now = from and players[from]
			s = { loaded = now ~= nil and now.loaded, playing = now ~= nil and now.playing, uri = nil }
			players[v] = s
			if s.playing then
				set(v, "TimePosition", get(from, "TimePosition"))
			end
		end
		return s
	end
	local function loaded(v)
		return stateOf(v).loaded and entryOf(v) ~= nil
	end
	local function seek(v, at)
		if get(v, "TimePosition") ~= at then
			set(v, "TimePosition", at)
			host.propertyChanged(v, "TimePosition")
		end
	end
	local function setPlaying(v, on)
		local s = stateOf(v)
		if s.playing ~= on then
			s.playing = on
			host.propertyChanged(v, "IsPlaying")
		end
	end
	local function setLoaded(v, on)
		local s = stateOf(v)
		if s.loaded ~= on then
			s.loaded = on
			for _, key in { "IsLoaded", "TimeLength", "Resolution" } do
				host.propertyChanged(v, key)
			end
		end
	end
	local function tick(dt)
		local busy = false
		for v, s in players do
			if host.isDestroyed(v) then
				players[v] = nil
				continue
			end
			local entry = s.playing and s.loaded and entryOf(v)
			if not entry or entry.length <= 0 then
				continue
			end
			busy = true
			local function step()
				local at = get(v, "TimePosition") + dt * v.PlaybackSpeed
				-- TimePosition is a 32-bit number, which frames add up to just under the length.
				if at >= entry.length - 1e-4 and v.Looping then
					seek(v, math.max(at - entry.length, 0) % entry.length)
					v.DidLoop:fire()
				elseif at >= entry.length then
					seek(v, entry.length)
					setPlaying(v, false)
					v.DidEnd:fire()
				else
					seek(v, at)
				end
			end
			if host.contextOf(v) then
				host.onCopy(v, step)
			else
				step()
			end
		end
		if not busy and clock then
			clock:Disconnect()
			clock = nil
		end
	end
	local function start(v)
		local entry = entryOf(v)
		local at = get(v, "TimePosition")
		if at < 0 or (entry.length > 0 and at >= entry.length) then
			seek(v, 0)
		end
		setPlaying(v, true)
		clock = clock or heartbeat:Connect(tick)
	end
	local function play(v)
		local s = stateOf(v)
		if loaded(v) then
			return start(v)
		elseif s.loading then
			return
		end
		local token = {}
		s.loading = token
		task.defer(function()
			if s.loading ~= token or host.isDestroyed(v) then
				return
			end
			s.loading = nil
			if entryOf(v) then
				setLoaded(v, true)
				start(v)
			else
				host.limit("missingVideo")
				v.PlayFailed:fire(Enum.AssetFetchStatus.Failure)
			end
		end)
	end
	local function pause(v)
		stateOf(v).loading = nil
		setPlaying(v, false)
	end
	local function unload(v)
		pause(v)
		setLoaded(v, false)
		seek(v, 0)
	end
	for name, act in { Play = play, Pause = pause, Unload = unload } do
		method("VideoPlayer", name, function(v)
			act(v)
			for _, copy in host.replicas(v) do
				host.onCopy(copy, function()
					act(copy)
				end)
			end
		end)
	end
	for _, name in { "DidEnd", "DidLoop", "PlayFailed" } do
		host.property("VideoPlayer", name, function(v)
			return event(v, name)
		end)
	end
	-- Other content unloads the old video, and a playing one goes on with the new.
	host.watchChanges(function(o, key)
		if key == "VideoContent" and o.ClassName == "VideoPlayer" and players[o] then
			local going = stateOf(o).playing or stateOf(o).loading ~= nil
			unload(o)
			if going then
				play(o)
			end
		end
	end, { VideoContent = true })
	-- Settings stay within Roblox's ranges, as Studio clamps them.
	local function ranged(key, lo, hi)
		return {
			function(v)
				return get(v, key)
			end,
			function(v, n)
				if type(n) ~= "number" then
					error(`Unable to assign property {key}. number expected, got {typeof(n)}`, 0)
				end
				local kept = math.clamp(n, lo, hi)
				if kept ~= n then
					v[key] = kept
					return true
				end
				return nil
			end,
		}
	end
	host.derive("VideoPlayer", {
		IsLoaded = { loaded },
		IsPlaying = {
			function(v)
				return stateOf(v).playing
			end,
		},
		TimeLength = {
			function(v)
				return if loaded(v) then entryOf(v).length else 0
			end,
		},
		Resolution = {
			function(v)
				local entry = loaded(v) and entryOf(v)
				return if entry and typeof(entry.resolution) == "Vector2" then entry.resolution else Vector2.zero
			end,
		},
		PlaybackSpeed = ranged("PlaybackSpeed", 0, 1),
		Volume = ranged("Volume", 0, 3),
	})

	-- Samplers, on clients. Each sample's Image is a temporary content ID, since nothing
	-- is decoded; Roblox gives an opaque Content.
	local samplers, frames = {}, 0
	host.ownArguments = host.ownArguments or {}
	host.ownArguments["VideoService.CreateVideoSamplerAsync"] = true
	method("VideoService", "CreateVideoSamplerAsync", function(service, content, options)
		if content == nil then
			error("Argument 1 missing or nil", 0)
		elseif not host.contextOf(service) then
			error("VideoSampler can only be created on the Client", 0)
		elseif typeof(content) ~= "Content" then
			error(`Unable to cast {typeof(content)} to Content`, 0)
		elseif options ~= nil and type(options) ~= "table" then
			error(`Unable to cast {typeof(options)} to VideoSamplerOptions`, 0)
		end
		local size = options and options.Size
		if size ~= nil and (typeof(size) ~= "EnumItem" or size.EnumType ~= Enum.VideoSampleSize) then
			error("Size must be a VideoSampleSize", 0)
		end
		task.wait()
		if not content.Uri then
			error("Unable to create VideoSampler: Failed to construct AssetDelivery v3 batch request entry", 0)
		end
		local entry = host.videoEntry(content.Uri)
		if not entry then
			host.limit("missingVideo")
			error(`Failed to load video {content.Uri or ""}`, 0)
		end
		local sampler = Instance.new("VideoSampler")
		samplers[sampler] = { content = content, length = entry.length }
		return sampler
	end)
	method("VideoSampler", "GetSamplesAtTimesAsync", function(sampler, times)
		if type(times) ~= "table" then
			error(`Unable to cast {typeof(times)} to Array`, 2)
		end
		task.wait()
		local out, s = {}, samplers[sampler]
		for i, at in times do
			if s and type(at) == "number" and at >= 0 and at <= s.length then
				frames += 1
				out[i] = { Time = at, Image = env.Content.fromUri(`rbxtemp://videosample{frames}`) }
			end
		end
		return out
	end)
	host.derive("VideoSampler", {
		TimeLength = {
			function(o)
				return if samplers[o] then samplers[o].length else 0
			end,
		},
		VideoContent = {
			function(o)
				return if samplers[o] then samplers[o].content else env.Content.none
			end,
		},
	})
end
