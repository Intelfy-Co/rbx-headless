-- Tweens, as Studio plays them (playtests of 2026-12-22). A Tween steps after
-- Heartbeat's handlers with the frame's time, starting with the frame it is played
-- in; a client's steps after PreRender's. Its PlaybackState goes from Begin to Delayed while DelayTime runs, then
-- Playing, and ends Completed or Cancelled; Pause holds its progress. Played again, it
-- waits as long as the first time but says Playing while it does. One playback
-- runs to the goals and, when Reverses is set, back again; RepeatCount more follow,
-- forever when negative, each after DelayTime. The instance need not be in the tree,
-- or still exist.
return function(host, eased)
	local tweens, method, late = host.tweenStates, host.method, host.phases.late
	local P = Enum.PlaybackState
	-- Each handler gets the state the tween has when it is called, which another one may
	-- have changed.
	local function send(tween, state)
		local event = host.event(tween, "Completed")
		if not rawget(event, "latest") then
			local box = setmetatable({ tween }, { __mode = "v" })
			rawset(event, "latest", function()
				local t = tweens[box[1]]
				return if t then t.state else state
			end)
		end
		event:fire(state)
	end
	local function active(t)
		return t.state == P.Playing or t.state == P.Delayed or t.state == P.Paused
	end
	local function setState(tween, t, state)
		if t.state ~= state then
			t.state = state
			host.propertyChanged(tween, "PlaybackState")
		end
	end
	-- The tweens under way, by what they move.
	local moving = setmetatable({}, { __mode = "k" })
	local function halt(tween, t, state)
		if state ~= P.Paused or not t.waited then
			late(t)
		end
		if state ~= P.Paused and moving[t.obj or t] then
			moving[t.obj or t][tween] = nil
			if not next(moving[t.obj or t]) then
				moving[t.obj or t] = nil
			end
		end
		setState(tween, t, state)
		if state ~= P.Paused then
			send(tween, state)
		end
	end
	local function mix(a, b, alpha)
		local kind = typeof(a)
		if kind == "number" then
			return a + (b - a) * alpha
		elseif kind == "boolean" or kind == "EnumItem" then
			return a
		elseif kind == "Rect" then
			return Rect.new(a.Min:Lerp(b.Min, alpha), a.Max:Lerp(b.Max, alpha))
		elseif kind == "UDim" then
			return UDim.new(mix(a.Scale, b.Scale, alpha), math.round(mix(a.Offset, b.Offset, alpha)))
		elseif kind == "Vector2int16" then
			return Vector2int16.new(math.round(mix(a.X, b.X, alpha)), math.round(mix(a.Y, b.Y, alpha)))
		end
		return a:Lerp(b, alpha)
	end
	-- A tween takes its properties over from older ones in its first frame, even when
	-- it only waits then, and before any of them steps. An older one, paused or not,
	-- goes on with the properties it has left until it is played afresh, and is
	-- cancelled when it has none.
	local fresh = {}
	local function takeOver(tween, t)
		for other in table.clone(moving[t.obj or t] or {}) do
			local o = tweens[other]
			if other ~= tween and o and active(o) and o.serial < t.serial then
				local lost = false
				for k in t.goals do
					if o.live[k] ~= nil then
						o.live[k], lost = nil, true
					end
				end
				if lost and next(o.live) == nil then
					halt(other, o, P.Cancelled)
				end
			end
		end
	end
	-- Where a playback starts from: read when it is played, or when its first delay ends.
	local function begin(t)
		t.initial = {}
		for k in t.goals do
			t.initial[k] = t.obj[k]
		end
	end
	local function frame(tween, t, dt)
		local obj, info = t.obj, t.info
		if t.waited then
			if t.waited < info.DelayTime - 1e-7 then
				t.waited += dt
				return
			end
			-- What the delay ran over is lost, and this step only sets the start, unless
			-- the tween said it was playing already.
			t.waited, dt = nil, if t.state == P.Playing then dt else 0
		end
		if not t.initial then
			begin(t)
		end
		t.elapsed += dt
		setState(tween, t, P.Playing)
		local legs = if info.Reverses then 2 else 1
		local x = if info.Time <= 0 then legs else math.min(legs, if t.elapsed > 0 then t.elapsed / info.Time + 1e-7 else 0)
		local p = if x <= 1 then x else 2 - x
		local alpha = eased(p, info.EasingStyle, info.EasingDirection)
		for k, goal in t.live do
			local a = t.initial[k]
			local v = if p >= 1 then goal elseif p <= 0 then a else mix(a, goal, alpha)
			obj[k] = if t.whole[k] and p < 1 then math.round(v) else v
		end
		if x < legs or t.state ~= P.Playing then
			return
		end
		t.played += 1
		if info.RepeatCount >= 0 and t.played > info.RepeatCount then
			halt(tween, t, P.Completed)
			return
		end
		-- What a repeat ran over is lost.
		t.elapsed = 0
		if info.DelayTime > 0 then
			t.waited = 0
			setState(tween, t, P.Delayed)
		end
	end
	local serial = 0
	method("TweenBase", "Play", function(tween)
		local t = tweens[tween]
		if not t then
			-- One made with Instance.new plays the default TweenInfo on nothing.
			t = { info = tween.TweenInfo, goals = {}, whole = {}, state = P.Begin, serial = 0 }
			tweens[tween] = t
		elseif t.state == P.Playing or t.state == P.Delayed then
			return
		end
		if t.state ~= P.Paused then
			t.elapsed, t.played, t.live, t.initial = 0, 0, table.clone(t.goals), nil
			t.waited = if t.info.DelayTime > 0 then 0 else nil
			if not t.waited then
				begin(t)
			end
		end
		serial += 1
		t.serial = serial
		moving[t.obj or t] = moving[t.obj or t] or setmetatable({}, { __mode = "k" })
		moving[t.obj or t][tween] = true
		table.insert(fresh, tween)
		setState(tween, t, if t.waited and not t.again then P.Delayed else P.Playing)
		t.again = true
		late(t, function(dt)
			while fresh[1] do
				local new = table.remove(fresh, 1)
				if active(tweens[new]) then
					takeOver(new, tweens[new])
				end
			end
			-- Another tween may have ended it.
			if t.state == P.Playing or t.state == P.Delayed or t.state == P.Paused and t.waited then
				frame(tween, t, dt)
			end
		end, host.running() ~= nil)
	end)
	-- Only a tween that says Playing pauses, and one that is waiting plays all the same
	-- when its delay is over.
	method("TweenBase", "Pause", function(tween)
		local t = tweens[tween]
		if t and t.state == P.Playing then
			halt(tween, t, P.Paused)
		end
	end)
	method("TweenBase", "Cancel", function(tween)
		local t = tweens[tween]
		if t and (active(t) or t.state == P.Completed) then
			halt(tween, t, P.Cancelled)
		end
	end)

	-- The types TweenService can tween.
	local TWEENS = {
		number = true,
		boolean = true,
		CFrame = true,
		Rect = true,
		Color3 = true,
		UDim = true,
		UDim2 = true,
		Vector2 = true,
		Vector2int16 = true,
		Vector3 = true,
	}
	local GIVEN = { number = "double", boolean = "bool", EnumItem = "token" }
	-- Enum properties the engine keeps as whole numbers, which its error names.
	local AS_INT = { Material = true, Shape = true }
	method("TweenService", "Create", function(_, obj, info, goals)
		local kind = typeof(info)
		if obj == nil and info == nil then
			error("Argument 1 missing or nil", 0)
		elseif obj ~= nil and typeof(obj) ~= "Instance" then
			error("Unable to cast value to Object", 0)
		elseif info == nil then
			error("Argument 2 missing or nil", 0)
		elseif kind ~= "TweenInfo" then
			error(`Unable to cast {if kind == "number" then "double" else kind} to TweenInfo`, 0)
		elseif goals == nil then
			error("Argument 3 missing or nil", 0)
		elseif type(goals) ~= "table" then
			error("Unable to cast value to Dictionary", 0)
		end
		if #goals > 0 then
			error("Unable to cast Array to Dictionary", 0)
		end
		for key in goals do
			if type(key) == "boolean" then
				error("Invalid table key type used", 0)
			end
		end
		local ends, whole = {}, {}
		for key, goal in if obj then goals else {} do
			local function fail(text)
				error(`TweenService:Create {text}`, 0)
			end
			local member, ty, _, writable = nil, nil, nil, nil
			if type(key) == "string" then
				member, ty, _, writable = host.member(obj.ClassName, key)
			end
			local found, now = pcall(function()
				return obj[key]
			end)
			local named = if typeof(key) == "Instance" then `<Instance> ({key.Name})` elseif type(key) == "number" then key // 1 else key
			if member ~= "P" and (member or not found or typeof(now) == "RBXScriptSignal" or type(now) == "function") then
				fail(`no property named '{named}' for object '{obj.Name}'`)
			elseif member and not writable and not (key == "Scale" and obj:IsA("Model")) then
				fail(`property named '{key}' on object '{obj.Name}' is read only`)
			end
			local parts = string.split(ty or "", "/")
			local have, want = typeof(goal), typeof(now)
			local instance = parts[2] == "Instance" or want == "Instance"
			if want == "nil" and parts[2] and parts[2] ~= "" then
				want = parts[2]
			end
			local simple = { number = true, boolean = true }
			if have ~= want and not (simple[have] and simple[want]) or instance or want == "EnumItem" and AS_INT[key] then
				local named = if instance
					then "DescribedBase"
					elseif want == "EnumItem" then "int"
					elseif parts[1] and parts[1] ~= "" and (want == "number" or want == "boolean" or want == "string") then parts[1]
					else GIVEN[want] or want
				fail(`property named '{key}' cannot be tweened due to type mismatch (property is a '{named}', but given type is '{if have == "BrickColor" then "int" else GIVEN[have] or have}')`)
			elseif not TWEENS[want] or (obj:IsA("Model") and key == "Scale") then
				fail(`property named '{key}' on object '{obj.Name}' is not a data type that can be tweened`)
			end
			-- A number given for a boolean, or the reverse, counts as nothing.
			if have ~= want then
				goal = if want == "number" then 0 else false
			end
			whole[key] = want == "number" and (string.sub(parts[1] or "", 1, 3) == "int")
			ends[key] = if whole[key] then (if goal < 0 then math.ceil(goal) else math.floor(goal)) else goal
		end
		local tween = Instance.new("Tween")
		if host.made then
			host.made(tween)
		end
		tweens[tween] = { obj = obj, info = info, goals = ends, whole = whole, state = P.Begin, serial = 0 }
		return tween
	end)
end
