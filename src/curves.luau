-- Animation curves: FloatCurve, RotationCurve and MarkerCurve hold keys sorted by
-- time, and Vector3Curve and EulerRotationCurve group FloatCurves. Sampling, the
-- automatic tangents and the indices the insert methods return, which count from
-- zero, follow Studio's readings on 2026-12-22.
return function(host, env)
	local method, derive = host.method, host.derive
	local Mode = Enum.KeyInterpolationMode
	-- Keys live in the curve's hidden ValuesAndTimes, in the form Studio saves, so
	-- places, clones and clients' copies carry them: a version, a count and the keys,
	-- then a version, a count and the times in ticks of 1/2400 second. A FloatCurve key
	-- is its interpolation, which tangents it sets (1 left, 2 right), its value and both
	-- tangents; a RotationCurve key is its interpolation plus 12, a quaternion and both
	-- tangents; a marker is a zero-terminated string.
	local TICKS = 2400
	local curves = {}
	local function snap(time)
		return math.round(time * TICKS) / TICKS
	end
	local MODES = { [0] = Mode.Constant, Mode.Linear, Mode.Cubic }
	local BYTES = { [Mode.Constant] = 0, [Mode.Linear] = 1, [Mode.Cubic] = 2 }
	local FORMATS = {
		FloatCurve = {
			version = 2,
			read = function(blob, at)
				local mode, flags, value, left, right, after = string.unpack("<BBfff", blob, at)
				local k = env.FloatCurveKey.new(0, value, MODES[mode])
				if flags % 2 == 1 then
					k.LeftTangent = left
				end
				if flags >= 2 and mode == 2 then
					k.RightTangent = right
				end
				return k, after
			end,
			write = function(k)
				local left, right = k.LeftTangent, k.RightTangent
				local flags = (if left then 1 else 0) + (if right then 2 else 0)
				return string.pack("<BBfff", BYTES[k.Interpolation], flags, k.Value, left or 0, right or 0)
			end,
		},
		RotationCurve = {
			version = 1,
			read = function(blob, at)
				local mode, x, y, z, w, left, right, after = string.unpack("<Bffffff", blob, at)
				local k = env.RotationCurveKey.new(0, CFrame.new(0, 0, 0, x, y, z, w), MODES[mode % 4])
				k.LeftTangent = left
				if mode % 4 == 2 then
					k.RightTangent = right
				end
				return k, after
			end,
			write = function(k)
				local axis, angle = host.axisAngle(k.Value)
				local v = axis * math.sin(angle / 2)
				return string.pack("<Bffffff", 12 + BYTES[k.Interpolation], v.X, v.Y, v.Z, math.cos(angle / 2), k.LeftTangent or 0, k.RightTangent or 0)
			end,
		},
		MarkerCurve = {
			version = 2,
			read = function(blob, at)
				local value, after = string.unpack("<z", blob, at)
				return { Time = 0, Value = value }, after
			end,
			write = function(k)
				return string.pack("<z", (string.gsub(k.Value, "%z.*", "")))
			end,
		},
	}
	local function decode(class, blob)
		local format, list = FORMATS[class], {}
		local version, count, at = string.unpack("<I4I4", blob)
		if version ~= format.version then
			return {}
		end
		for i = 1, count do
			list[i], at = format.read(blob, at)
		end
		local _, _, times = string.unpack("<I4I4", blob, at)
		for _, k in list do
			local ticks
			ticks, times = string.unpack("<i4", blob, times)
			k.Time = ticks / TICKS
		end
		return list
	end
	local function encode(class, list)
		local format = FORMATS[class]
		local out, times = { string.pack("<I4I4", format.version, #list) }, { string.pack("<I4I4", 1, #list) }
		for _, k in list do
			table.insert(out, format.write(k))
			table.insert(times, string.pack("<i4", math.round(k.Time * TICKS)))
		end
		return table.concat(out) .. table.concat(times)
	end
	-- A curve's keys, read again when something else, such as replication, wrote them.
	local function keysOf(c)
		local ok, blob = pcall(host.rawGet, c, "ValuesAndTimes")
		blob = if ok and type(blob) == "string" then blob else ""
		local held = curves[c]
		if not held or held.blob ~= blob then
			local fine, list = pcall(decode, c.ClassName, blob)
			held = { blob = blob, list = if fine then list else {} }
			curves[c] = held
		end
		return held.list
	end
	local function store(c, list, before)
		local blob = encode(c.ClassName, list)
		host.rawSet(c, "ValuesAndTimes", blob)
		curves[c] = { blob = blob, list = list }
		if host.replicate then
			host.replicate(c, "ValuesAndTimes")
		end
		if #list ~= before then
			host.propertyChanged(c, "Length")
		end
	end
	local function check(v, want, level)
		if typeof(v) ~= want then
			error(`Unable to cast {typeof(v)} to {want}`, level + 1)
		end
		return v
	end
	local function number(v, level)
		if v == nil then
			error("Argument 1 missing or nil", level + 1)
		end
		return check(v, "number", level + 1)
	end
	-- Puts an entry in time order, replacing one at the same time.
	local function insert(list, entry)
		for i, other in list do
			if other.Time == entry.Time then
				list[i] = entry
				return { false, i - 1 }
			elseif other.Time > entry.Time then
				table.insert(list, i, entry)
				return { true, i - 1 }
			end
		end
		table.insert(list, entry)
		return { true, #list - 1 }
	end
	-- The indices of the entries around a time, counting from one.
	local function around(list, time)
		local before, after = math.min(1, #list), #list
		for i, k in list do
			if k.Time <= time then
				before = i
			end
		end
		for i = #list, 1, -1 do
			if list[i].Time >= time then
				after = i
			end
		end
		return before, after
	end
	local function remove(class, name)
		method(class, name, function(c, first, count)
			first = math.floor(number(first, 2))
			count = if count == nil then 1 else math.floor(check(count, "number", 2))
			if first < 1 then
				error("Invalid argument provided: startingIndex.", 2)
			elseif count < 0 then
				error("Invalid argument provided: count.", 2)
			end
			local list, removed = keysOf(c), 0
			while removed < count and list[first] do
				table.remove(list, first)
				removed += 1
			end
			if removed > 0 then
				store(c, list, #list + removed)
			end
			return removed
		end)
	end
	local function at(class, name, copy)
		method(class, name, function(c, index)
			local k = keysOf(c)[math.floor(number(index, 2))]
			if not k then
				error(`{class} index is out of range`, 2)
			end
			return copy(k)
		end)
	end
	for _, class in { "FloatCurve", "RotationCurve", "MarkerCurve" } do
		derive(class, {
			Length = {
				function(c)
					return #keysOf(c)
				end,
			},
		})
	end

	local function keyed(class, keyType)
		local make = env[keyType].new
		local function copy(k)
			local out = make(k.Time, k.Value, k.Interpolation)
			if k.Interpolation == Mode.Cubic and k.RightTangent then
				out.RightTangent = k.RightTangent
			end
			if k.LeftTangent then
				out.LeftTangent = k.LeftTangent
			end
			return out
		end
		-- A rotation key keeps only its rotation, and times are whole ticks.
		local function take(k)
			local out = copy(k)
			out.Time = snap(k.Time)
			if keyType == "RotationCurveKey" then
				out.Value = k.Value.Rotation
			end
			return out
		end
		method(class, "InsertKey", function(c, key)
			local list = keysOf(c)
			local before = #list
			local result = insert(list, take(check(key, keyType, 2)))
			store(c, list, before)
			return result
		end)
		method(class, "SetKeys", function(c, keys)
			if type(keys) ~= "table" then
				error(`Unable to cast {typeof(keys)} to Array`, 2)
			end
			local list = {}
			for _, k in keys do
				if typeof(k) ~= keyType then
					error("Variant cast failed", 2)
				end
				-- Of keys at the same time the first stays.
				local new, taken = take(k), false
				for _, other in list do
					taken = taken or other.Time == new.Time
				end
				if not taken then
					insert(list, new)
				end
			end
			store(c, list, #keysOf(c))
			return #list
		end)
		method(class, "GetKeys", function(c)
			local out = {}
			for i, k in keysOf(c) do
				out[i] = copy(k)
			end
			return out
		end)
		method(class, "GetKeyIndicesAtTime", function(c, time)
			return { around(keysOf(c), number(time, 2)) }
		end)
		at(class, "GetKeyAtIndex", copy)
		remove(class, "RemoveKeyAtIndex")
	end
	keyed("FloatCurve", "FloatCurveKey")
	keyed("RotationCurve", "RotationCurveKey")

	-- The slope a key without its own tangent gets on one side. It is flat at the
	-- ends, at peaks and beside a constant segment, and follows a linear segment
	-- beside it. Between two cubic segments it is the mean of their slopes, eased
	-- where one rises far less than the other so the curve does not overshoot.
	local function slope(list, i)
		local k, before, after = list[i], list[i - 1], list[i + 1]
		if not before or not after then
			-- A linear neighbor still gives an end key its slope.
			if before and before.Interpolation == Mode.Linear then
				return (k.Value - before.Value) / (k.Time - before.Time)
			end
			return 0
		end
		local rise0, rise1 = k.Value - before.Value, after.Value - k.Value
		local s0, s1 = rise0 / (k.Time - before.Time), rise1 / (after.Time - k.Time)
		if before.Interpolation == Mode.Linear then
			return s0
		elseif k.Interpolation == Mode.Linear then
			return s1
		elseif before.Interpolation == Mode.Constant or k.Interpolation == Mode.Constant or rise0 * rise1 <= 0 then
			return 0
		end
		rise0, rise1 = math.abs(rise0), math.abs(rise1)
		return (s0 + s1) / 2 * math.min(1, 4 * math.min(rise0, rise1) / (rise0 + rise1))
	end
	local function sample(c, time)
		local list = keysOf(c)
		if not list[1] then
			return nil
		end
		local i = around(list, time)
		local a, b = list[i], list[i + 1]
		if time <= a.Time or not b or a.Interpolation == Mode.Constant then
			return a.Value
		end
		local h = b.Time - a.Time
		local t = (time - a.Time) / h
		if a.Interpolation == Mode.Linear then
			return a.Value + (b.Value - a.Value) * t
		end
		local m0, m1 = a.RightTangent or slope(list, i), b.LeftTangent or slope(list, i + 1)
		local t2, t3 = t * t, t * t * t
		return a.Value * (2 * t3 - 3 * t2 + 1)
			+ m0 * h * (t3 - 2 * t2 + t)
			+ b.Value * (3 * t2 - 2 * t3)
			+ m1 * h * (t3 - t2)
	end
	method("FloatCurve", "GetValueAtTime", function(c, time)
		return sample(c, number(time, 2))
	end)
	-- Rotations turn along the shortest arc. A cubic segment's tangents are in shares of
	-- that turn a second, 0 unless set, and may take it past either end.
	-- An empty curve reads nil, as in Studio, though the reference says identity.
	method("RotationCurve", "GetValueAtTime", function(c, time)
		number(time, 2)
		local list = keysOf(c)
		if not list[1] then
			return nil
		end
		local i = around(list, time)
		local a, b = list[i], list[i + 1]
		if time <= a.Time or not b or a.Interpolation == Mode.Constant then
			return a.Value
		end
		local t = (time - a.Time) / (b.Time - a.Time)
		if a.Interpolation == Mode.Cubic then
			local h, t2, t3 = b.Time - a.Time, t * t, t * t * t
			t = 3 * t2 - 2 * t3 + (a.RightTangent or 0) * h * (t3 - 2 * t2 + t) + (b.LeftTangent or 0) * h * (t3 - t2)
			if t < 0 or t > 1 then
				local axis, angle = host.axisAngle(a.Value:Inverse() * b.Value)
				return if angle == 0 then a.Value else a.Value * CFrame.fromAxisAngle(axis, angle * t)
			end
		end
		return a.Value:Lerp(b.Value, t)
	end)

	-- The first child FloatCurve named for a channel, made empty when asked for.
	local function channel(c, name, create)
		for _, child in c:GetChildren() do
			if child.Name == name and child.ClassName == "FloatCurve" then
				return child
			end
		end
		if not create then
			return nil
		end
		local new = Instance.new("FloatCurve")
		new.Name = name
		new.Parent = c
		return new
	end
	local function channels(c, time)
		local out = {}
		for i, name in { "X", "Y", "Z" } do
			local curve = channel(c, name, false)
			out[i] = curve and sample(curve, time) or nil
		end
		return out
	end
	for _, class in { "Vector3Curve", "EulerRotationCurve" } do
		for _, name in { "X", "Y", "Z" } do
			method(class, name, function(c)
				return channel(c, name, true)
			end)
		end
		method(class, if class == "Vector3Curve" then "GetValueAtTime" else "GetAnglesAtTime", function(c, time)
			return channels(c, number(time, 2))
		end)
	end
	method("EulerRotationCurve", "GetRotationAtTime", function(c, time)
		local v = channels(c, number(time, 2))
		return CFrame.fromEulerAngles(v[1] or 0, v[2] or 0, v[3] or 0, c.RotationOrder)
	end)

	local function marker(k)
		return { Time = k.Time, Value = k.Value }
	end
	method("MarkerCurve", "InsertMarkerAtTime", function(c, time, value)
		number(time, 2)
		if value == nil then
			error("Argument 2 missing or nil", 2)
		end
		value = if type(value) == "number" then tostring(value) else check(value, "string", 2)
		if #value > 64 then
			error("Invalid marker passed to InsertMarkerAtTime, max string size is 64", 2)
		end
		local list = keysOf(c)
		local before = #list
		local result = insert(list, { Time = snap(time), Value = value })
		store(c, list, before)
		return result
	end)
	method("MarkerCurve", "GetMarkers", function(c)
		local out = {}
		for i, k in keysOf(c) do
			out[i] = marker(k)
		end
		return out
	end)
	at("MarkerCurve", "GetMarkerAtIndex", marker)
	remove("MarkerCurve", "RemoveMarkerAtIndex")
end
