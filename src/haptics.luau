-- HapticEffect, on clients with a device that vibrates (see headless.haptics).
return function(host, env)
	local method, event, headless = host.method, host.event, env.headless
	local CUSTOM = Enum.HapticEffectType.Custom
	local Mode = Enum.KeyInterpolationMode
	local BYTES = { [Mode.Constant] = 0, [Mode.Cubic] = 2, [Mode.Linear] = 4 }
	local MODES = { [0] = Mode.Constant, [1] = Mode.Linear, [2] = Mode.Cubic, [4] = Mode.Linear }
	local TICKS = 2400

	-- The keys live in the effect's hidden WaveformData, in the form Studio saves, so
	-- places, clones and clients' copies carry them: a version, a count and each key's
	-- interpolation, value and tangents, then a version, a count and the times.
	local function keysOf(o)
		local ok, blob = pcall(host.rawGet, o, "WaveformData")
		local list = {}
		if not ok or type(blob) ~= "string" or #blob < 8 then
			return list
		end
		pcall(function()
			local _, count, at = string.unpack("<I4I4", blob)
			local times = at + count * 14 + 8
			for i = 1, count do
				local mode, flags, value, left, right
				mode, flags, value, left, right, at = string.unpack("<BBfff", blob, at)
				local key = env.FloatCurveKey.new(string.unpack("<i4", blob, times + (i - 1) * 4) / TICKS, value, MODES[mode])
				if mode == 2 and flags % 2 == 1 then
					key.LeftTangent = left
				end
				if mode == 2 and flags >= 2 then
					key.RightTangent = right
				end
				list[i] = key
			end
		end)
		return list
	end
	local function store(o, list)
		local out, times = { string.pack("<I4I4", 2, #list) }, { string.pack("<I4I4", 4, #list) }
		for _, k in list do
			local left, right = k.LeftTangent, k.RightTangent
			local flags = (if left then 1 else 0) + (if right then 2 else 0)
			table.insert(out, string.pack("<BBfff", BYTES[k.Interpolation], flags, k.Value, left or 0, right or 0))
			table.insert(times, string.pack("<i4", math.round(k.Time * TICKS)))
		end
		host.rawSet(o, "WaveformData", table.concat(out) .. table.concat(times))
		if host.replicate then
			host.replicate(o, "WaveformData")
		end
	end
	method("HapticEffect", "GetWaveformKeys", function(o)
		if o.Type ~= CUSTOM then
			error("HapticEffect.Type is not Custom", 2)
		end
		return keysOf(o)
	end)
	method("HapticEffect", "SetWaveformKeys", function(o, keys)
		if keys == nil then
			error("Argument 1 missing or nil", 2)
		elseif type(keys) ~= "table" then
			error(`Unable to cast {typeof(keys)} to Array`, 2)
		end
		local list, seen = {}, {}
		for _, k in keys do
			if typeof(k) ~= "FloatCurveKey" then
				error("Variant cast failed", 2)
			end
		end
		if o.Type ~= CUSTOM then
			error("Cannot modify non-custom haptic effect!", 2)
		end
		-- Of keys at the same time the first stays.
		for _, k in keys do
			if not seen[k.Time] then
				seen[k.Time] = true
				table.insert(list, k)
			end
		end
		table.sort(list, function(a, b)
			return a.Time < b.Time
		end)
		store(o, list)
	end)
	-- Another Type drops the waveform.
	local after = host.afterWrite.Type
	host.afterWrite.Type = function(o, ...)
		if after then
			after(o, ...)
		end
		if o.ClassName == "HapticEffect" and o.Type ~= CUSTOM and #keysOf(o) > 0 then
			store(o, {})
		end
	end

	-- Playing appends {player, effect, type} to headless.hapticEffects. A custom
	-- waveform lasts until its last key, whose time is in milliseconds. Roblox does not
	-- document how long the built-in effects last, so headless.hapticLengths gives that
	-- in seconds by type name; without it one plays on and never fires Ended. Nothing
	-- plays on the server or without a device, as in Studio.
	headless.hapticEffects = {}
	local playing = {}
	host.property("HapticEffect", "Ended", function(o)
		return event(o, "Ended")
	end)
	method("HapticEffect", "Play", function(o)
		local dm = o:FindFirstAncestorOfClass("DataModel")
		local me = dm and dm ~= game and dm:GetService("Players").LocalPlayer
		if not me then
			return
		end
		local service, able = dm:GetService("HapticService"), false
		for _, kind in Enum.UserInputType:GetEnumItems() do
			able = able or service:IsVibrationSupported(kind)
		end
		if not able then
			return
		end
		table.insert(headless.hapticEffects, { player = host.original(me) or me, effect = o, type = o.Type })
		local length
		if o.Type == CUSTOM then
			local keys = keysOf(o)
			length = if #keys > 0 then keys[#keys].Time / 1000 else 0
		else
			length = (headless.hapticLengths or {})[o.Type.Name]
			if length == nil then
				host.limit("missingHapticLength")
			end
		end
		local token = {}
		playing[o] = token
		if length == nil then
			return
		end
		env.task.delay(length, function()
			-- A looped effect plays on; it ends with the pass in which Looped goes off.
			while playing[o] == token and o.Looped and length > 0 do
				env.task.wait(length)
			end
			if playing[o] == token and not o.Looped then
				playing[o] = nil
				event(o, "Ended"):fire()
			end
		end)
	end)
	method("HapticEffect", "Stop", function(o)
		playing[o] = nil
	end)
end
