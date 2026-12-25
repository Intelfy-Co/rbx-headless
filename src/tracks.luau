-- Animation tracks, as Studio plays them (playtests of 2026-12-22): Animator and
-- AnimationController tracks, their weights, fades, times and events. physics.luau's
-- setupPoses blends the playing tracks' poses into joints.
return function(host, env, headless, signal)
	-- Tracks keep playback state, speed and weight. A track whose animation has a
	-- headless.animations fixture also advances on the virtual clock and fires its
	-- keyframe, marker, loop and stop events, and its keyframes' poses set joints'
	-- Transform. Weights fade in a straight line, and a stopped track stays listed,
	-- its time still running, until its weight has reached 0 and Ended fires.
	local playing, method = {}, host.method
	host.playingTracks = playing
	-- The tracks with something to do in the next frame, and the clips and tracks
	-- that finish loading then: a clip's first track has no Length until it does.
	local running, ready, loading = {}, {}, {}
	local function clip(animation)
		local id = if typeof(animation) == "Instance" then animation.AnimationId else ""
		local registered = host.registeredClip and host.registeredClip(id)
		if registered then
			return registered
		end
		local all = headless.animations or {}
		local data = all[id] or all[tonumber(string.match(id, "%d+$") or "")]
		if typeof(data) == "Instance" then
			host.checkClip(data)
			return host.clipData(data)
		end
		return data
	end
	-- Fade times count down in single precision, as Studio's do, which decides
	-- whether a fade of a whole number of frames takes one more.
	local single = buffer.create(4)
	local function float(x)
		buffer.writef32(single, 0, x)
		return buffer.readf32(single, 0)
	end
	-- The pass a frame makes over the tracks, set below.
	local animate
	local function wake(t)
		if t and not table.find(running, t) then
			table.insert(running, t)
		end
		host.phases.animate = animate
	end
	local function fade(t, target, time)
		t.WeightTarget = target
		t._fade = float(math.max(time, 0))
		wake(t)
	end
	local function halt(t, time)
		if not t.IsPlaying then
			return
		end
		t.IsPlaying = false
		fade(t, 0, time)
		t.Stopped:fire()
	end
	local function finish(t)
		for _, list in { t._list, running } do
			local at = table.find(list, t)
			if at then
				table.remove(list, at)
			end
		end
		if t.IsPlaying then
			t.IsPlaying = false
			t.Stopped:fire()
		end
		t.Ended:fire()
	end
	-- Playback times this close are the same: frames add up to a clip's length only
	-- roughly.
	local NEAR = 1e-6
	-- Fire the cues passed between two playback times, in playback order. A pass that
	-- starts at an end of the clip includes a cue at that end.
	local function sweep(t, a, b, fresh, wraps)
		local cues = t._cues
		if not t.IsPlaying then
			return
		end
		local function tell(c)
			if c.marker then
				local s = t._markers[c.marker]
				if s then
					s:fire(c.value)
				end
			elseif c.keyframe ~= "Keyframe" then
				t.KeyframeReached:fire(c.keyframe)
			end
		end
		-- The keyframe that a pass starts on is told after the markers up to the next one.
		local held = t._over or {}
		t._over = nil
		local function flush()
			for _, c in held do
				tell(c)
			end
			held = {}
		end
		local function hit(c)
			if c.keyframe and wraps and math.abs(c.time - b) <= NEAR then
				flush()
				t._over = { c }
				return
			elseif c.keyframe and fresh and math.abs(c.time - a) <= NEAR then
				table.insert(held, c)
				return
			elseif c.keyframe then
				flush()
			end
			tell(c)
		end
		if b >= a then
			for _, c in cues do
				if (c.time > a + NEAR or (fresh and c.time >= a)) and c.time <= b + NEAR then
					hit(c)
				end
			end
		else
			-- Backward too, markers come before the keyframe they are at.
			local i = #cues
			while i > 0 do
				local first = i
				while first > 1 and cues[first - 1].time == cues[i].time do
					first -= 1
				end
				local at = cues[i].time
				if (at < a - NEAR or (fresh and at <= a)) and at >= b - NEAR then
					for k = first, i do
						hit(cues[k])
					end
				end
				i = first - 1
			end
		end
		flush()
	end
	local function advance(t, dt)
		local length, speed = t.Length, t.Speed
		if length <= 0 then
			return
		end
		local set = t.TimePosition
		-- A position set before the clip loaded may lie outside it. One before the start of
		-- a clip that does not loop begins it once more, and one after its end passes it all.
		if t._fresh and speed > 0 and not t.Looped and (set < 0 or set > length) then
			t._fresh = false
			if set < 0 then
				t.TimePosition = 0
				t.DidLoop:fire()
				sweep(t, 0, 0, true)
			else
				t.TimePosition = length
				sweep(t, 0, length, true)
				if t.IsPlaying then
					halt(t, 0.3)
					t.DidLoop:fire()
				end
			end
			return
		end
		local from = if t.Looped and speed > 0 and set ~= length then set % length else math.clamp(set, 0, length)
		local outside = from ~= set
		if speed == 0 then
			t.TimePosition = from
			if from >= length and t.IsPlaying and not t.Looped then
				halt(t, 0.3)
			end
			return
		end
		local fresh = t._fresh
		t._fresh = false
		local to = from + dt * speed
		if fresh and outside and speed > 0 then
			-- One that loops goes on from what is left of it after whole turns, having
			-- passed all before that.
			sweep(t, 0, math.min(to, length), true)
			t.TimePosition = math.min(to, length)
			if t.IsPlaying then
				t.DidLoop:fire()
			end
			return
		end
		if to > (if speed < 0 then NEAR else -NEAR) and to < length - (if speed > 0 then NEAR else 0) then
			sweep(t, from, to, fresh)
			t.TimePosition = to
			return
		end
		local edge = if speed > 0 then length else 0
		if t.Looped then
			local wrapped = if speed > 0 then math.max(to - length, 0) % length else length - math.max(-to, 0) % length
			t.TimePosition = wrapped
			if math.abs(to - from) > length and (wrapped - from) * speed >= 0 then
				-- A step longer than the clip passes only what lies between.
				sweep(t, from, wrapped, fresh)
			else
				sweep(t, from, edge, fresh, true)
				sweep(t, length - edge, wrapped, true)
			end
			if t.IsPlaying then
				t.DidLoop:fire()
			end
		else
			-- Studio reports the end of a clip that does not loop as a loop too.
			sweep(t, from, edge, fresh)
			t.TimePosition = edge
			if t.IsPlaying then
				halt(t, 0.3)
				t.DidLoop:fire()
			end
		end
	end
	-- A frame's step for one track: its weight, then its time.
	local function play(t, dt)
		if t.WeightTarget == 0 and t._fade <= 0 then
			finish(t)
			return
		end
		if t._fade > 0 then
			local left = float(t._fade - float(dt))
			if left > 0 then
				t.WeightCurrent += (t.WeightTarget - t.WeightCurrent) * dt / t._fade
			else
				t.WeightCurrent = t.WeightTarget
			end
			t._fade = left
		else
			t.WeightCurrent = t.WeightTarget
		end
		advance(t, dt)
		-- With no clip to play and no fade there is nothing more to do.
		if t.Length <= 0 and t._fade <= 0 and t.WeightTarget ~= 0 then
			local at = table.find(running, t)
			if at then
				table.remove(running, at)
			end
		end
	end
	function animate(dt)
		local arrived = loading
		loading = {}
		for _, t in arrived do
			t._load()
		end
		local animators = {}
		for _, t in table.clone(running) do
			-- An animator outside the game holds its tracks still.
			if t._animator:FindFirstAncestorOfClass("DataModel") then
				play(t, dt)
				if t._poses then
					animators[t._animator] = true
				end
			end
		end
		if next(animators) then
			host.pose(animators)
		end
		if not running[1] and not loading[1] then
			host.phases.animate = nil
		end
	end
	-- Every track an animator has loaded, in load order, for GetTrackByAnimationId.
	local loaded = {}
	-- Two content IDs name the same asset when they end in the same number.
	local function sameAsset(a, b)
		local x, y = string.match(a, "%d+$"), string.match(b, "%d+$")
		return a == b or (x ~= nil and x == y)
	end
	method("Animator", "GetTrackByAnimationId", function(animator, id)
		if type(id) ~= "string" then
			error(`Unable to cast {typeof(id)} to ContentId`, 2)
		end
		for _, t in loaded[animator] or {} do
			local animation = t.Animation
			if typeof(animation) == "Instance" and sameAsset(animation.AnimationId, id) then
				return t._face
			end
		end
		return nil
	end)
	-- What Studio says of an ID that cannot name an animation, unless a test gave its own.
	local function unusable(id)
		local scheme, rest = string.match(id, "^(%a+)://(.*)$")
		if scheme == "rbxassetid" then
			return if rest == "" or string.match(rest, "^%d") then nil else " assetid does not start with a number"
		elseif scheme == "http" or scheme == "https" then
			return if string.match(string.lower(string.sub(id, 1, 128)), "[?&]id=")
				then nil
				else "id not found in first 128 char for http AssetId"
		end
		return if scheme and scheme ~= "rbxgameasset" then nil else "unknown AssetId protocol"
	end
	method("Animator", "LoadAnimation", function(animator, animation)
		if typeof(animation) == "Instance" or animation == nil then
			if animation == nil or not animation:IsA("Animation") then
				error("LoadAnimation requires an Animation object", 0)
			elseif animation.AnimationId == "" then
				error("LoadAnimation requires the asset id to not be empty", 0)
			end
			local why = not clip(animation) and unusable(animation.AnimationId)
			if why then
				error(`Invalid animation id '<error: {why}>': `, 0)
			end
		end
		local list = playing[animator] or {}
		playing[animator] = list
		local data = clip(animation)
		local id = if typeof(animation) == "Instance" then animation.AnimationId else ""
		local cues = {}
		-- At one time, markers come before the keyframe.
		for _, m in if data then data.markers or {} else {} do
			table.insert(cues, { time = float(m.time), marker = m.name, value = m.value, order = #cues })
		end
		for _, k in if data then data.keyframes or {} else {} do
			table.insert(cues, { time = float(k.time), keyframe = k.name, order = #cues })
		end
		table.sort(cues, function(a, b)
			return if a.time ~= b.time then a.time < b.time else a.order < b.order
		end)
		local t = {
			IsPlaying = false,
			Animation = animation,
			Speed = 1,
			WeightCurrent = 0,
			WeightTarget = 0,
			TimePosition = 0,
			Length = 0,
			Looped = false,
			-- The priority saved with the animation, or Action, a new KeyframeSequence's.
			Priority = if data and typeof(data.priority) == "EnumItem" then data.priority else Enum.AnimationPriority.Action,
			Stopped = signal(),
			Ended = signal(),
			DidLoop = signal(),
			KeyframeReached = signal(),
			_list = list,
			_cues = cues,
			_markers = {},
			_poses = if data then host.posesOf(data) else nil,
			_animator = animator,
			_fade = 0,
		}
		function t._load()
			ready[id] = true
			t.Length = float(data.length or 0)
			if not t._looped then
				t.Looped = data.looped == true
			end
			if t.IsPlaying then
				wake(t)
			end
		end
		if data and ready[id] then
			t._load()
		elseif data then
			table.insert(loading, t)
			wake()
		end
		loaded[animator] = loaded[animator] or {}
		table.insert(loaded[animator], t)
		function t:Play(time, weight, speed)
			self.Speed = speed or 1
			self.TimePosition = if self.Speed < 0 then self.Length else 0
			self._fresh = true
			self.IsPlaying = true
			if not table.find(list, self) then
				table.insert(list, self)
			end
			fade(self, weight or 1, time or 0.1)
			if not data and not host.defaultAnimation(self.Animation) then
				host.limit("missingAnimation")
			end
			animator.AnimationPlayed:fire(self._face)
			local owner = animator.Parent
			if owner and (owner:IsA("Humanoid") or owner.ClassName == "AnimationController") then
				owner.AnimationPlayed:fire(self._face)
			end
		end
		function t:Stop(time)
			halt(self, time or 0.1)
		end
		function t:AdjustSpeed(speed)
			self.Speed = speed or 1
		end
		function t:AdjustWeight(weight, time)
			if self.IsPlaying then
				fade(self, weight or 1, time or 0.1)
			end
		end
		function t:GetMarkerReachedSignal(name)
			self._markers[name] = self._markers[name] or signal()
			return self._markers[name]
		end
		function t:GetTimeOfKeyframe(name)
			if type(name) ~= "string" then
				error(`Unable to cast {typeof(name)} to string`, 2)
			elseif self.Length <= 0 or data.samples then
				error("Invalid operation for this animation format.", 0)
			end
			local first
			for _, k in data.keyframes or {} do
				if k.name == name and (first == nil or k.time < first) then
					first = k.time
				end
			end
			if first == nil then
				error("Could not find a keyframe by that name!", 0)
			end
			return first
		end
		-- An animation graph's parameters and their defaults come from the fixture's
		-- parameters table; values set on the track are kept but drive no pose.
		local parameters = {}
		local function key(k)
			if type(k) ~= "string" then
				error(`Unable to cast {typeof(k)} to string`, 3)
			end
		end
		for _, name in { "GetTargetInstance", "GetTargetNames", "SetTargetInstance" } do
			t[name] = function()
				error(`AnimationTrack:{name} is not available yet!`, 0)
			end
		end
		function t:GetParameterDefaults()
			return table.clone(data and data.parameters or {})
		end
		function t:GetParameter(k)
			key(k)
			return parameters[k]
		end
		function t:SetParameter(k, value)
			key(k)
			if type(value) == "number" and (value ~= value or math.abs(value) == math.huge) then
				env.warn(`AnimationTrack:SetParameter: {k} must be finite; it was set to 0`)
				value = 0
			end
			parameters[k] = value
		end
		-- A destroyed track plays on, but tells nobody.
		function t._shut()
			for _, s in { t.Stopped, t.Ended, t.DidLoop, t.KeyframeReached } do
				s:close()
			end
			for _, s in t._markers do
				s:close()
			end
		end
		t._face = host.guise(t, "AnimationTrack", if typeof(animation) == "Instance" then animation.Name else nil, {
			Looped = function(self, value)
				self.Looped, self._looped = value, true
			end,
			Priority = function(self, value)
				self.Priority = value
			end,
			-- Once the clip has loaded, one that loops takes what is left after whole turns,
			-- and the next step reports what is at the new position.
			TimePosition = function(self, value)
				local length = float(self.Length)
				value = float(value)
				self.TimePosition = if length <= 0
					then value
					elseif self.Looped then float(value % length)
					else math.clamp(value, 0, length)
				self._fresh = true
			end,
		})
		return t._face
	end)
	method("Animator", "GetPlayingAnimationTracks", function(animator)
		local faces = {}
		for i, t in playing[animator] or {} do
			faces[i] = t._face
		end
		return faces
	end)
	for _, class in { "Humanoid", "AnimationController" } do
		method(class, "GetPlayingAnimationTracks", function(o)
			local animator = o:FindFirstChildOfClass("Animator")
			return if animator then animator:GetPlayingAnimationTracks() else {}
		end)
	end
end
