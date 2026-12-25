-- Roblox globals and datatypes that lune-roblox does not provide: DateTime,
-- PathWaypoint, the curve keys, Path2DControlPoint, SecurityCapabilities,
-- CatalogSearchParams, Instance.fromExisting, settings() and UserSettings(), and the
-- older spellings of datatype members.
-- Behavior not in the API reference follows Roblox Studio's answers.
return function(host, env, now)
	local method = host.method
	local headless = env.headless

	-- level counts from the function that checks its argument, as in error().
	local function argument(value, n, fname, expected, level)
		error(`invalid argument #{n} to '{fname}' ({expected} expected, got {typeof(value)})`, level + 1)
	end
	local function number(value, n, fname, default, level)
		if value == nil then
			return default
		end
		return tonumber(value) or argument(value, n, fname, "number", level + 1)
	end
	local function truncate(x)
		return (if x < 0 then math.ceil(x) else math.floor(x)) + 0
	end

	-- DateTime keeps whole milliseconds since the Unix epoch. Local time is UTC,
	-- as on Roblox servers; a real client would use the player's time zone.
	local MIN, MAX = -17987443200000, 253402300799999
	local DAY = 86400000
	local function civil(days)
		local z = days + 719468
		local era = z // 146097
		local doe = z - era * 146097
		local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
		local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
		local mp = (5 * doy + 2) // 153
		local d = doy - (153 * mp + 2) // 5 + 1
		local m = if mp < 10 then mp + 3 else mp - 9
		return yoe + era * 400 + (if m <= 2 then 1 else 0), m, d
	end
	local function daysFrom(y, m, d)
		y -= if m <= 2 then 1 else 0
		local era = y // 400
		local yoe = y - era * 400
		local doy = (153 * ((m + 9) % 12) + 2) // 5 + d - 1
		return era * 146097 + yoe * 365 + yoe // 4 - yoe // 100 + doy - 719468
	end
	local function monthDays(y, m)
		if m == 2 then
			return if (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0 then 29 else 28
		end
		return if m == 4 or m == 6 or m == 9 or m == 11 then 30 else 31
	end
	local function validDate(y, m, d)
		return y >= 1400 and y <= 9999 and m >= 1 and m <= 12 and d >= 1 and d <= monthDays(y, m)
	end
	local function parts(ms)
		local days = ms // DAY
		local rest = ms - days * DAY
		local y, m, d = civil(days)
		return {
			Year = y,
			Month = m,
			Day = d,
			Hour = rest // 3600000,
			Minute = rest // 60000 % 60,
			Second = rest // 1000 % 60,
			Millisecond = rest % 1000,
		}, days
	end

	local MONTHS = {
		"January",
		"February",
		"March",
		"April",
		"May",
		"June",
		"July",
		"August",
		"September",
		"October",
		"November",
		"December",
	}
	local WEEKDAYS = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
	-- en-us forms of the composite tokens. Every locale formats as en-us.
	local COMPOSITE = {
		LT = "h:mm A",
		LTS = "h:mm:ss A",
		L = "MM/DD/YYYY",
		l = "M/D/YYYY",
		LL = "MMMM D, YYYY",
		ll = "MMM D, YYYY",
		LLL = "MMMM D, YYYY h:mm A",
		lll = "MMM D, YYYY h:mm A",
		LLLL = "dddd, MMMM D, YYYY h:mm A",
		llll = "ddd, MMM D, YYYY h:mm A",
	}
	local TOKENS = {
		"LLLL",
		"llll",
		"YYYY",
		"MMMM",
		"DDDD",
		"dddd",
		"LTS",
		"LLL",
		"lll",
		"MMM",
		"DDD",
		"ddd",
		"SSS",
		"LL",
		"ll",
		"LT",
		"YY",
		"MM",
		"DD",
		"dd",
		"HH",
		"hh",
		"mm",
		"ss",
		"SS",
		"L",
		"l",
		"M",
		"D",
		"d",
		"H",
		"h",
		"m",
		"s",
		"S",
		"A",
		"a",
	}
	local function pad(n, width)
		return string.format("%0" .. width .. "d", n)
	end
	local function format(ms, pattern)
		local t, days = parts(ms)
		local hour12 = if t.Hour % 12 == 0 then 12 else t.Hour % 12
		local weekday = (days + 4) % 7
		local yearDay = days - daysFrom(t.Year, 1, 1) + 1
		local values = {
			YYYY = tostring(t.Year),
			YY = pad(t.Year % 100, 2),
			MMMM = MONTHS[t.Month],
			MMM = MONTHS[t.Month]:sub(1, 3),
			MM = pad(t.Month, 2),
			M = tostring(t.Month),
			DDDD = pad(yearDay, 3),
			DDD = tostring(yearDay),
			DD = pad(t.Day, 2),
			D = tostring(t.Day),
			dddd = WEEKDAYS[weekday + 1],
			ddd = WEEKDAYS[weekday + 1]:sub(1, 3),
			dd = WEEKDAYS[weekday + 1]:sub(1, 2),
			d = tostring(weekday),
			HH = pad(t.Hour, 2),
			H = tostring(t.Hour),
			hh = pad(hour12, 2),
			h = tostring(hour12),
			mm = pad(t.Minute, 2),
			m = tostring(t.Minute),
			ss = pad(t.Second, 2),
			s = tostring(t.Second),
			SSS = pad(t.Millisecond, 3),
			SS = pad(t.Millisecond // 10, 2),
			S = tostring(t.Millisecond // 100),
			A = if t.Hour < 12 then "AM" else "PM",
			a = if t.Hour < 12 then "am" else "pm",
		}
		local function expand(text)
			local out, i = {}, 1
			while i <= #text do
				local c = text:sub(i, i)
				local close = c == "[" and text:find("]", i + 1, true)
				if close then
					table.insert(out, text:sub(i + 1, close - 1))
					i = close + 1
				else
					local token
					for _, candidate in TOKENS do
						if text:sub(i, i + #candidate - 1) == candidate then
							token = candidate
							break
						end
					end
					if token then
						table.insert(out, if COMPOSITE[token] then expand(COMPOSITE[token]) else values[token])
						i += #token
					else
						table.insert(out, c)
						i += 1
					end
				end
			end
			return table.concat(out)
		end
		return expand(pattern)
	end

	local makeDate, getDate
	local function fromMillis(ms, kind)
		if not (ms >= MIN and ms <= MAX) then
			if kind == "timestamp" then
				error(
					"Error interpreting timestamp as a precise point in time. Fields out of range. UnixTimestamp should be between -17987443200 and 253402300799.",
					3
				)
			end
			error(
				"Error interpreting timestampMillis as a precise point in time. Fields out of range. UnixTimestampMillis should be between -17987443200000 and 253402300799999.",
				3
			)
		end
		return makeDate({ ms = ms })
	end
	local function fromFields(fname, ...)
		local n, args = select("#", ...), { ... }
		local f = { 1970, 1, 1, 0, 0, 0, 0 }
		for i = math.min(n, 7), 1, -1 do
			local v = (tonumber(args[i]) or argument(args[i], i, fname, "number", 3)) // 1
			f[i] = if v == v then v else 0
		end
		-- The year holds 16 bits.
		f[1] = (f[1] + 32768) % 65536 - 32768
		local ms = (daysFrom(f[1], f[2], f[3]) * DAY) + f[4] * 3600000 + f[5] * 60000 + f[6] * 1000 + f[7]
		if not validDate(f[1], f[2], f[3]) or not (ms >= MIN and ms <= MAX) then
			error(
				"Error interpreting year, month, day, hour, minute, second as a precise point in time. Fields out of range.",
				3
			)
		end
		return makeDate({ ms = ms })
	end
	-- ISO 8601 in UTC, with optional seconds, fraction and offset. A date alone is midnight.
	local function parseIso(text)
		if type(text) ~= "string" then
			return nil
		end
		local y, m, d, rest = text:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)(.*)$")
		if not y then
			return nil
		end
		y, m, d = tonumber(y), tonumber(m), tonumber(d)
		if not validDate(y, m, d) then
			return nil
		end
		local ms = daysFrom(y, m, d) * DAY
		if rest == "" then
			return ms
		end
		local h, mi, tail = rest:match("^[Tt ](%d%d):(%d%d)(.*)$")
		if not h then
			return nil
		end
		local s, fraction = 0, 0
		local sec, after = tail:match("^:(%d%d)(.*)$")
		if sec then
			s, tail = tonumber(sec), after
			local digits, after2 = tail:match("^[.,](%d+)(.*)$")
			if digits then
				fraction, tail = tonumber((digits .. "00"):sub(1, 3)), after2
			end
		end
		h, mi = tonumber(h), tonumber(mi)
		if h > 23 or mi > 59 or s > 59 then
			return nil
		end
		ms += h * 3600000 + mi * 60000 + s * 1000 + fraction
		if tail == "" or tail == "Z" or tail == "z" then
			return ms
		end
		local sign, oh, om = tail:match("^([+-])(%d%d):?(%d%d)$")
		if not sign then
			return nil
		end
		local offset = (tonumber(oh) * 60 + tonumber(om)) * 60000
		return if sign == "+" then ms - offset else ms + offset
	end

	local dateMethods = {}
	local function own(value)
		local s = getDate(value)
		if value == nil then
			error("Argument 1 missing or nil", 0)
		elseif not s then
			error(`Unable to cast {host.castName(value)} to DateTime`, 0)
		end
		return s
	end
	function dateMethods.ToUniversalTime(value)
		return (parts(own(value).ms))
	end
	dateMethods.ToLocalTime = dateMethods.ToUniversalTime
	function dateMethods.ToIsoDate(value)
		local t = parts(own(value).ms)
		return string.format("%04d-%02d-%02dT%02d:%02d:%02dZ", t.Year, t.Month, t.Day, t.Hour, t.Minute, t.Second)
	end
	local function formats(value, ...)
		local s, n = own(value), select("#", ...)
		for i = 1, 2 do
			local v = select(i, ...)
			if i > n then
				error(`missing argument #{i + 1} (string expected)`, 3)
			elseif type(v) ~= "string" and type(v) ~= "number" then
				error(`invalid argument #{i + 1} (string expected, got {host.typeName(v)})`, 3)
			end
		end
		return format(s.ms, tostring((...)))
	end
	for _, name in { "FormatUniversalTime", "FormatLocalTime" } do
		dateMethods[name] = function(...)
			if typeof((...)) ~= "DateTime" then
				if select("#", ...) == 0 then
					error(`missing argument #1 to '{name}' (DateTime expected)`, 2)
				end
				argument((...), 1, name, "DateTime", 2)
			end
			return (formats(...))
		end
	end
	local function dateIndex(s, key)
		if key == "UnixTimestampMillis" then
			return s.ms
		elseif key == "UnixTimestamp" then
			return truncate(s.ms / 1000)
		end
		return dateMethods[key] or error(`{key} is not a valid member of DateTime`, 0)
	end
	makeDate, getDate = host.datatype("DateTime", {
		index = dateIndex,
		eq = function(a, b)
			return a.ms == b.ms
		end,
		tostring = function(s)
			return string.format("%d", s.ms)
		end,
	})
	-- A moment a script gave, in whole units. None is the epoch, as is no number.
	local function instant(fname, ...)
		local given = ...
		if select("#", ...) == 0 then
			return 0
		end
		local x = tonumber(given) or argument(given, 1, fname, "number", 3)
		return if x ~= x then 0 else truncate(x)
	end
	env.DateTime = table.freeze({
		now = function()
			return fromMillis(now() * 1000 // 1)
		end,
		fromUnixTimestamp = function(...)
			return fromMillis(instant("fromUnixTimestamp", ...) * 1000, "timestamp")
		end,
		fromUnixTimestampMillis = function(...)
			return fromMillis(instant("fromUnixTimestampMillis", ...))
		end,
		fromUniversalTime = function(...)
			return fromFields("fromUniversalTime", ...)
		end,
		fromLocalTime = function(...)
			return fromFields("fromLocalTime", ...)
		end,
		fromIsoDate = function(...)
			local text = ...
			if select("#", ...) > 0 and type(text) ~= "string" and type(text) ~= "number" then
				argument(text, 1, "fromIsoDate", "string", 2)
			end
			local ms = parseIso(text)
			return if ms and ms >= MIN and ms <= MAX then makeDate({ ms = ms }) else nil
		end,
	})

	local function waypointIndex(s, key)
		if key == "Position" or key == "Action" or key == "Label" then
			return s[key]
		end
		error(`'{key}' is not a valid member of PathWaypoint`, 0)
	end
	local makeWaypoint, getWaypoint = host.datatype("PathWaypoint", {
		index = waypointIndex,
		eq = function(a, b)
			return a.Position == b.Position and a.Action == b.Action and a.Label == b.Label
		end,
		tostring = function(s)
			local p = s.Position
			return `\{{p.X}, {p.Y}, {p.Z}}, {s.Action.Name}, {s.Label}`
		end,
	})
	env.PathWaypoint = table.freeze({
		new = function(...)
			local position, action, label = ...
			if select("#", ...) > 0 and typeof(position) ~= "Vector3" then
				argument(position, 1, "new", "Vector3", 2)
			end
			-- Anything but an action walks.
			if typeof(action) ~= "EnumItem" or action.EnumType ~= Enum.PathWaypointAction then
				action = nil
			end
			if label ~= nil and type(label) ~= "string" and type(label) ~= "number" then
				argument(label, 3, "new", "string", 2)
			end
			return makeWaypoint({
				Position = position or Vector3.zero,
				Action = action or Enum.PathWaypointAction.Walk,
				Label = if label == nil then "" else tostring(label),
			})
		end,
	})

	-- Member lookups and writes run in Luau, so their errors reach pcall as plain
	-- text, as Roblox's do.
	-- A member's name, which is no other value. Some types take a number for one.
	local function named(key, strict, level)
		if type(key) ~= "string" and (strict or type(key) ~= "number") then
			error(`invalid argument #2 (string expected, got {host.typeName(key)})`, (level or 2) + 1)
		end
	end
	local function luauMembers(name, sample, get, index, strict)
		host.wrapIndex(sample, function()
			return function(value, key)
				named(key, strict)
				return index(get(value), key)
			end
		end)
		host.wrapIndex(sample, function()
			return function(value, key)
				named(key)
				if not pcall(index, get(value), key) then
					error(`{tostring(key)} is not a valid member of {name}`, 0)
				end
				error(`{key} member of {name} is read-only and cannot be assigned to`, 0)
			end
		end, "__newindex")
	end
	luauMembers("DateTime", makeDate({ ms = 0 }), getDate, dateIndex, true)
	luauMembers("PathWaypoint", env.PathWaypoint.new(), getWaypoint, waypointIndex)

	-- Curve keys are mutable values. Setting Interpolation to anything but Cubic
	-- clears RightTangent, which only a Cubic key may set. Unset tangents read nil.
	local Cubic = Enum.KeyInterpolationMode.Cubic
	local Mode = Enum.KeyInterpolationMode
	local function count(name, ...)
		local n = select("#", ...)
		if n < 2 or n > 3 then
			error(`{name}.new expects 2 or 3 input arguments`, 0)
		end
		return n
	end
	-- A time or value a script gave, in 32 bits. What is no number is 0 to a new key.
	local function single(v)
		return Vector3.new(tonumber(v) or 0 / 0, 0, 0).X
	end
	local function curveKey(name, valueType, defaultMode)
		local members = { Time = true, Value = true, Interpolation = true, LeftTangent = true, RightTangent = true }
		local make, get = host.datatype(name, {
			index = function() end,
			eq = function(a, b)
				for key in members do
					if a[key] ~= b[key] then
						return false
					end
				end
				return true
			end,
			tostring = function(s)
				-- Studio writes nothing for a ValueCurveKey.
				if valueType == nil then
					return ""
				end
				local left, right = s.LeftTangent, s.RightTangent
				local function shown(v)
					if type(v) ~= "number" then
						return tostring(v)
					end
					local text = string.format("%.9g", v)
					return if v ~= v then "NAN" elseif math.abs(v) == math.huge then string.upper(text) else text
				end
				return `\{{s.Interpolation.Name}, {shown(s.Time)}, {shown(s.Value)}, {shown(left)}, {shown(right)}}`
			end,
		})
		-- A value of another type counts as none.
		local function valueOf(v, none)
			if valueType == "number" then
				v = tonumber(v)
				return if v then single(v) else none
			elseif valueType == "CFrame" then
				return if typeof(v) == "CFrame" then v.Rotation else CFrame.identity
			end
			return v
		end
		local function new(...)
			local n, time, value, interpolation = count(name, ...), ...
			if valueType == nil and value == nil then
				error("Failed to get value for second argument in ValueCurveKey", 0)
			end
			if n == 3 then
				host.itemOf(Mode, interpolation)
			end
			local tangent = if valueType == "CFrame" then 0 else nil
			return make({
				Time = single(tonumber(time) or 0),
				Value = valueOf(value, 0),
				Interpolation = interpolation or defaultMode,
				LeftTangent = tangent,
				RightTangent = tangent,
			})
		end
		if valueType == nil then
			-- What a curve gives for a key it does not have, which no script can make.
			function host.noValueKey()
				return make({ Time = 0, Interpolation = defaultMode })
			end
		end
		local sample = new(0, 0)
		host.wrapIndex(sample, function()
			return function(value, key)
				if members[key] then
					local v = get(value)[key]
					-- A time or value that is not a number reads as nil.
					return if v ~= v and (key == "Time" or key == "Value" and valueType) then nil else v
				end
				named(key)
				error(`'{key}' is not a valid member of {name}`, 0)
			end
		end)
		host.wrapIndex(sample, function()
			return function(value, key, v)
				local s = get(value)
				if key == "Time" then
					s.Time = single(v)
				elseif key == "Value" then
					if valueType == nil and v == nil then
						error("Failed to get input value for setValue of ValueCurveKey", 0)
					end
					s.Value = valueOf(v, 0 / 0)
				elseif key == "Interpolation" then
					s.Interpolation = host.itemOf(Mode, v)
					if v ~= Cubic then
						s.RightTangent = nil
					end
				elseif key == "LeftTangent" then
					s.LeftTangent = if v == nil then nil else single(v)
				elseif key == "RightTangent" then
					if v ~= nil and s.Interpolation ~= Cubic then
						error(
							`Attempting to set a right tangent value on a curve key {if valueType == "CFrame" then "but" else "for which"} the interpolation mode is not Cubic`,
							0
						)
					end
					s.RightTangent = if v == nil then nil else single(v)
				else
					named(key)
					error(`{key} is not a valid member of {name}`, 0)
				end
			end
		end, "__newindex")
		env[name] = table.freeze({ new = new })
	end
	curveKey("FloatCurveKey", "number", Cubic)
	curveKey("RotationCurveKey", "CFrame", Cubic)
	curveKey("ValueCurveKey", nil, Enum.KeyInterpolationMode.Constant)

	-- A Path2D control point has a position and two tangents, which a script can set.
	local pointMembers = { Position = true, LeftTangent = true, RightTangent = true }
	local function pointIndex(s, key)
		if pointMembers[key] then
			return s[key]
		end
		error(`'{key}' is not a valid member of Path2DControlPoint`, 0)
	end
	local makePoint, getPoint = host.datatype("Path2DControlPoint", {
		index = pointIndex,
		eq = function(a, b)
			return a.Position == b.Position and a.LeftTangent == b.LeftTangent and a.RightTangent == b.RightTangent
		end,
		tostring = function(s)
			return `Path2DControlPoint \{ Position = {s.Position}, LeftTangent = {s.LeftTangent}, RightTangent = {s.RightTangent} }`
		end,
	})
	env.Path2DControlPoint = table.freeze({
		new = function(...)
			local count, position, left, right = select("#", ...), ...
			if count > 3 or count == 2 then
				error("Trying to create a Path2DControlPoint with wrong number of arguments", 0)
			end
			for n = 1, count do
				local v = select(n, ...)
				if typeof(v) ~= "UDim2" then
					argument(v, n, "new", "UDim2", 2)
				end
			end
			return makePoint({
				Position = position or UDim2.new(),
				LeftTangent = left or UDim2.new(),
				RightTangent = right or UDim2.new(),
			})
		end,
	})
	local samplePoint = env.Path2DControlPoint.new()
	luauMembers("Path2DControlPoint", samplePoint, getPoint, pointIndex)
	host.wrapIndex(samplePoint, function()
		return function(value, key, v)
			named(key)
			if not pointMembers[key] then
				error(`{key} is not a valid member of Path2DControlPoint`, 0)
			elseif typeof(v) ~= "UDim2" then
				error(`invalid argument #3 (UDim2 expected, got {host.typeName(v)})`, 2)
			end
			getPoint(value)[key] = v
		end
	end, "__newindex")

	-- SecurityCapabilities is an immutable set of SecurityCapability items. Scripts
	-- here run outside any sandbox, so fromCurrent holds the capabilities Studio gives
	-- a place's scripts: all but those of plugins, Studio and the engine itself.
	local capabilityItems = Enum.SecurityCapability:GetEnumItems()
	-- Two items name the same capability as another, which sets hold in their place.
	local S = Enum.SecurityCapability
	local SAME = { [S.Avatar] = S.AvatarAppearance, [S.AssetRequire] = S.LoadUnownedAsset }
	local WITHHELD = {}
	for _, name in {
		"Assistant",
		"InternalTest",
		"LocalUser",
		"Plugin",
		"PluginOrOpenCloud",
		"RemoteCommand",
		"RobloxEngine",
		"RobloxScript",
		"WritePlayer",
	} do
		WITHHELD[name] = true
	end
	local capsMethods = {}
	local capsMembers = { Add = true, Remove = true, Contains = true }
	local function capsIndex(_, key)
		if capsMembers[key] then
			return capsMethods[key]
		end
		error(`{key} is not a valid member of SecurityCapabilities`, 0)
	end
	local makeCaps, getCaps = host.datatype("SecurityCapabilities", {
		index = capsIndex,
		eq = function(a, b)
			for item in a.set do
				if not b.set[item] then
					return false
				end
			end
			for item in b.set do
				if not a.set[item] then
					return false
				end
			end
			return true
		end,
		tostring = function(s)
			local names = {}
			for _, item in capabilityItems do
				if s.set[item] then
					table.insert(names, item.Name)
				end
			end
			return table.concat(names, " | ")
		end,
	})
	-- The items given as SecurityCapability values, or as one SecurityCapabilities.
	local function capabilityArgs(...)
		local first = ...
		local caps = getCaps(first)
		if caps and select("#", ...) == 1 then
			return table.clone(caps.set)
		end
		local set = {}
		for i = 1, select("#", ...) do
			local item = select(i, ...)
			host.itemOf(Enum.SecurityCapability, item)
			set[SAME[item] or item] = true
		end
		return set
	end
	local function capsOf(value, fname)
		return getCaps(value)
			or error(
				if value == nil
					then `missing argument #1 to '{fname}' (SecurityCapabilities expected)`
					else `invalid argument #1 to '{fname}' (SecurityCapabilities expected, got {host.typeName(value)})`,
				3
			)
	end
	function capsMethods.Add(value, ...)
		local set = table.clone(capsOf(value, "Add").set)
		for item in capabilityArgs(...) do
			set[item] = true
		end
		return makeCaps({ set = set })
	end
	function capsMethods.Remove(value, ...)
		local set = table.clone(capsOf(value, "Remove").set)
		for item in capabilityArgs(...) do
			set[item] = nil
		end
		return makeCaps({ set = set })
	end
	function capsMethods.Contains(value, ...)
		local set = capsOf(value, "Contains").set
		for item in capabilityArgs(...) do
			if not set[item] then
				return false
			end
		end
		return true
	end
	env.SecurityCapabilities = table.freeze({
		new = function(...)
			return makeCaps({ set = capabilityArgs(...) })
		end,
		fromCurrent = function()
			local set = {}
			for _, item in capabilityItems do
				set[SAME[item] or item] = not WITHHELD[item.Name] or nil
			end
			return makeCaps({ set = set })
		end,
	})
	luauMembers("SecurityCapabilities", env.SecurityCapabilities.new(), getCaps, capsIndex, true)
	-- The instance model cannot hold this datatype, so Instance.Capabilities is
	-- kept here. Nothing is sandboxed: capabilities restrict no script.
	local capabilities = {}
	local readCapabilities, writeCapabilities = host.default, host.deviceWrite
	host.defaultsFor({ "Capabilities" })
	function host.default(obj, k)
		if k == "Capabilities" then
			return capabilities[obj] or env.SecurityCapabilities.new()
		end
		return readCapabilities(obj, k)
	end
	host.deviceKeys.Capabilities = true
	function host.deviceWrite(obj, k, v)
		if k == "Capabilities" then
			if not getCaps(v) then
				error(`Unable to assign property Capabilities. SecurityCapabilities expected, got {typeof(v)}`, 3)
			end
			capabilities[obj] = v
			return true
		end
		return writeCapabilities(obj, k, v)
	end

	-- CatalogSearchParams is a mutable value. Its type arrays come back as
	-- read-only copies.
	local catalogFields = {
		SearchKeyword = { "string", "" },
		MinPrice = { "number", 0 },
		MaxPrice = { "number", 2147483647 },
		SortType = { Enum.CatalogSortType, Enum.CatalogSortType.Relevance },
		SortAggregation = { Enum.CatalogSortAggregation, Enum.CatalogSortAggregation.AllTime },
		CategoryFilter = { Enum.CatalogCategoryFilter, Enum.CatalogCategoryFilter.None },
		SalesTypeFilter = { Enum.SalesTypeFilter, Enum.SalesTypeFilter.All },
		BundleTypes = { Enum.BundleType, {} },
		AssetTypes = { Enum.AvatarAssetType, {} },
		IncludeOffSale = { "boolean", false },
		CreatorName = { "string", "" },
		CreatorType = { Enum.CreatorTypeFilter, Enum.CreatorTypeFilter.All },
		CreatorId = { "number", 0 },
		Limit = { "number", 30 },
	}
	local makeSearch, getSearch = host.datatype("CatalogSearchParams", {
		index = function() end,
		eq = rawequal,
		tostring = function(s)
			local parts = {}
			for _, key in string.split("SearchKeyword MinPrice MaxPrice CategoryFilter SortType SortAggregation SalesTypeFilter CreatorName Limit CreatorId CreatorType BundleTypes AssetTypes IncludeOffSale", " ") do
				local v, usual = s[key], catalogFields[key][2]
				if type(v) == "table" then
					local values = {}
					for i, item in v do
						values[i] = item.Value
					end
					v = table.concat(values, ",")
				elseif typeof(v) == "EnumItem" then
					v = v.Name
				elseif key == "CreatorId" or string.find(key, "Price") then
					-- Listed once set.
					v = if v ~= usual then v else nil
				end
				if v ~= nil then
					table.insert(parts, `{key}={v}`)
				end
			end
			return `CatalogSearchParams\{{table.concat(parts, ", ")}}`
		end,
	})
	local function search()
		local state = {}
		for key, field in catalogFields do
			state[key] = if type(field[2]) == "table" then {} else field[2]
		end
		return makeSearch(state)
	end
	env.CatalogSearchParams = table.freeze({ new = search })
	local searchSample = search()
	host.wrapIndex(searchSample, function()
		return function(value, key)
			if not catalogFields[key] then
				error(`{key} is not a valid member of CatalogSearchParams`, 0)
			end
			local v = getSearch(value)[key]
			return if type(v) == "table" then table.freeze(table.clone(v)) else v
		end
	end)
	host.wrapIndex(searchSample, function()
		return function(value, key, v)
			local field = catalogFields[key]
			if not field then
				error(`{key} is not a valid member of CatalogSearchParams`, 0)
			end
			local want = field[1]
			local function fail(expected)
				error(`Unable to assign property {key}. {expected} expected, got {typeof(v)}`, 0)
			end
			if type(field[2]) == "table" then
				if type(v) ~= "table" then
					fail("Array")
				end
				local list = {}
				for i, item in v do
					if typeof(item) ~= "EnumItem" or item.EnumType ~= want then
						fail(tostring(want))
					end
					list[i] = item
				end
				v = list
			elseif type(want) == "string" then
				if typeof(v) ~= want then
					fail(want)
				end
			elseif typeof(v) ~= "EnumItem" or v.EnumType ~= want then
				fail(tostring(want))
			end
			getSearch(value)[key] = v
		end
	end, "__newindex")

	-- The older spellings Roblox keeps for datatype members, such as CFrame:inverse
	-- and BrickColor.name, are the members of their current names.
	local function aliases(sample, names)
		host.wrapIndex(sample, function(index)
			local get = if type(index) == "table" then function(_, key)
				return index[key]
			end else index
			return function(value, key)
				return get(value, names[key] or key)
			end
		end)
	end
	local lerp = { lerp = "Lerp" }
	aliases(CFrame.new(), {
		components = "GetComponents",
		inverse = "Inverse",
		lerp = "Lerp",
		pointToObjectSpace = "PointToObjectSpace",
		pointToWorldSpace = "PointToWorldSpace",
		toAxisAngle = "ToAxisAngle",
		toEulerAngles = "ToEulerAngles",
		toEulerAnglesXYZ = "ToEulerAnglesXYZ",
		toEulerAnglesYXZ = "ToEulerAnglesYXZ",
		toObjectSpace = "ToObjectSpace",
		toOrientation = "ToOrientation",
		toWorldSpace = "ToWorldSpace",
		vectorToObjectSpace = "VectorToObjectSpace",
		vectorToWorldSpace = "VectorToWorldSpace",
	})
	aliases(Vector3.zero, { lerp = "Lerp", isClose = "FuzzyEq" })
	aliases(Vector2.zero, lerp)
	aliases(Color3.new(), lerp)
	aliases(UDim2.new(), lerp)
	aliases(BrickColor.new(1), { name = "Name", number = "Number" })
	aliases(Vector2int16.new(), { x = "X", y = "Y" })
	aliases(Vector3int16.new(), { x = "X", y = "Y", z = "Z" })

	local function extend(global, members)
		local copy = table.clone(global)
		for key, value in members do
			copy[key] = value
		end
		return table.freeze(copy)
	end
	env.BrickColor = extend(BrickColor, { New = BrickColor.new, Random = BrickColor.random })

	-- A copy of the instance's class, name and properties, attributes and tags
	-- included, without its children and even when it is not Archivable. The source
	-- is not touched, and references keep pointing where the source's do.
	local function fromExisting(...)
		local existing = ...
		if select("#", ...) == 0 then
			error("missing argument #1 to 'fromExisting' (Instance expected)", 2)
		elseif typeof(existing) ~= "Instance" then
			argument(existing, 1, "fromExisting", "Instance", 2)
		end
		if existing == game or existing.Parent == game then
			error(`Unable to create an Instance of type "{existing.ClassName}"`, 2)
		end
		return host.copyInstance(existing)
	end
	-- The parent argument is set after the instance is made, as in Roblox. A Path
	-- comes only from PathfindingService:CreatePath, as Roblox does not create one.
	local function new(className, parent)
		if className == "Path" then
			error(`Unable to create an Instance of type "Path"`, 2)
		end
		local o = Instance.new(className)
		if parent ~= nil then
			o.Parent = parent
		end
		return o
	end
	env.Instance = table.freeze(setmetatable({ new = new, fromExisting = fromExisting }, { __index = Instance }))

	-- UserSettings() returns the UserSettings of a
	-- server or client, with the child names Roblox uses. UserGameSettings starts at
	-- Roblox's defaults. No user features exist unless a test lists them
	-- in headless.userFeatures.
	local providers = {}
	local function provide(root, services)
		providers[root] = services
		for class, name in services do
			local child = Instance.new(class)
			child.Name = name
			child.Parent = root
		end
		return root
	end
	local function lookup(root, class)
		local name = providers[root] and providers[root][class]
		return name and root:FindFirstChild(name)
	end
	-- As ServiceProvider documents: GetService returns nil for a class that exists
	-- but is not a service, and both methods raise for a name that is no service.
	-- A service these providers do not hold raises from GetService and is nil from
	-- FindService.
	local serviceMethods = {
		GetService = function(root, class)
			local found = lookup(root, class)
			if found then
				return found
			end
			local exists, service = host.classInfo(tostring(class))
			if exists and not service then
				return nil
			end
			error(`'{class}' is not a valid Service name`, 2)
		end,
		FindService = function(root, class)
			local found = lookup(root, class)
			if found then
				return found
			end
			-- Any class's name passes.
			if not host.classInfo(tostring(class)) then
				error(`'{class}' is not a valid Service name`, 2)
			end
			return nil
		end,
	}
	-- What Roblox puts in a service, as classes, added on its first use.
	host.serviceContents = {
		ControllerService = { "HumanoidController" },
		CoreGuiConfiguration = { "PlayerListConfiguration", "CapturesViewConfiguration", "SelfViewConfiguration" },
		GuiService = { "ScreenshotHud" },
	}
	local filled = setmetatable({}, { __mode = "k" })
	function host.fillService(service, classes)
		if not filled[service] then
			filled[service] = true
			for _, class in classes do
				if not service:FindFirstChildOfClass(class) then
					Instance.new(class).Parent = service
				end
			end
		end
	end
	-- Services whose names are not their classes'.
	local NAMED = { RunService = "Run Service", ScriptContext = "Script Context", TeleportService = "Teleport Service" }
	-- A DataModel's GetService fires ServiceAdded when it creates the service.
	local nativeGet, nativeFind
	-- A class that is no service gives nil, its name with a small first letter too.
	local function classExists(name)
		name = tostring(name)
		return host.classInfo(string.upper(string.sub(name, 1, 1)) .. string.sub(name, 2))
	end
	-- Services that Studio keeps from a place's scripts, which get nil.
	local KEPT = {}
	for name in
		string.gmatch(
			"CoreGui CorePackages ExperienceAuthService PlayerEmulatorService PluginGuiService RobloxReplicatedStorage ScriptEditorService StudioService",
			"%a+"
		)
	do
		KEPT[name] = true
	end
	local function findService(root, class)
		if KEPT[class] and host.scripted and host.scripted(3) then
			return nil
		end
		local ok, service = pcall(nativeFind, root, class)
		if ok then
			return service
		elseif classExists(class) then
			return nil
		end
		error(service, 0)
	end
	local known = host.byObject()
	local function getService(root, class)
		if class == "Player" and host.scripted and host.scripted(3) then
			error("The current thread cannot create 'Player' (lacking capability WritePlayer)", 0)
		end
		if class == "NetworkClient" and host.scripted and host.scripted(3) then
			error("The current thread cannot create 'NetworkClient' (lacking capability Plugin)", 0)
		end
		if KEPT[class] and host.scripted and host.scripted(3) then
			return nil
		end
		local of = known[root]
		local last = of and of[class]
		-- One that has its own name was seen to before.
		if last and host.nativeGet(last, "Parent") == root and not (NAMED[class] and host.nativeGet(last, "Name") == class) then
			return last
		end
		local ok, before = pcall(nativeFind, root, class)
		local found, service = pcall(nativeGet, root, class)
		if not found then
			if classExists(class) then
				return nil
			end
			error(service, 0)
		end
		if NAMED[class] and service and (ok and before == nil or host.nativeGet(service, "Name") == class) then
			host.rawSet(service, "Name", NAMED[class])
		end
		if ok and before == nil and service ~= nil and host.event then
			host.event(root, "ServiceAdded"):fire(service)
		end
		if service and host.serviceContents[class] then
			host.fillService(service, host.serviceContents[class])
		end
		if service then
			if not of then
				of = {}
				host.keep(known, root, of)
			end
			of[class] = service
		end
		return service
	end
	-- The services that Studio's servers and clients both hold before any script asks
	-- for them, so that game.Debris is there at once. Its own tools' are left out.
	local STANDING = "RunService GuiService Stats TimerService CollectionService SoundService VideoCaptureService"
		.. " LogService ContentProvider KeyframeSequenceProvider AnimationClipProvider Chat ScriptContext"
		.. " MarketplaceService PointsService NotificationService ReplicatedFirst TweenService MaterialService"
		.. " TextChatService TextService PermissionsService SharedTableRegistry StarterPlayer StarterPack StarterGui"
		.. " LocalizationService PolicyService TeleportService JointsService PhysicsService BadgeService FriendService"
		.. " InsertService GamePassService Debris UserInputService VRService ContextActionService AssetService"
		.. " TouchInputService BrowserService CaptureService AnalyticsService ReplicatedStorage ServerScriptService"
		.. " ServerStorage PathfindingService HttpService Lighting SerializationService TestService VideoService"
		.. " VoiceChatService CommerceService RecommendationService AdService SocialService ProximityPromptService"
		.. " AvatarCreationService AvatarEditorService GenerationService ModerationService GroupService StylingService"
		.. " EncodingService UserService ReflectionService"
	function host.standingServices(root)
		for class in string.gmatch(STANDING, "%a+") do
			getService(root, class)
		end
		if root ~= game then
			getService(root, "HapticService")
		end
	end
	host.property("DataModel", "RunService", function(o)
		return getService(o, "RunService")
	end)
	host.property("DataModel", "lighting", function(o)
		return getService(o, "Lighting")
	end)
	host.wrapIndex(game, function(index)
		return function(o, key)
			if key == "GetService" or key == "FindService" then
				if providers[o] then
					return serviceMethods[key]
				elseif key == "GetService" and index(o, "ClassName") == "DataModel" then
					nativeGet = nativeGet or index(o, "GetService")
					nativeFind = nativeFind or index(o, "FindService")
					return getService
				elseif index(o, "ClassName") == "DataModel" then
					nativeFind = nativeFind or index(o, "FindService")
					return findService
				end
			end
			return index(o, key)
		end
	end)
	method("UserSettings", "IsUserFeatureEnabled", function(_, name)
		local value = headless.userFeatures and headless.userFeatures[name]
		if type(name) ~= "string" or name:sub(1, 4) ~= "User" or value == nil then
			error(`Flag {name} does not exist`, 2)
		end
		return value == true
	end)

	local DEFAULTS = {
		ComputerCameraMovementMode = Enum.ComputerCameraMovementMode.Default,
		ComputerMovementMode = Enum.ComputerMovementMode.Default,
		ControlMode = Enum.ControlMode.Classic,
		GamepadCameraSensitivity = 1,
		MouseSensitivity = 1,
		RCCProfilerRecordFrameRate = 1,
		RCCProfilerRecordTimeFrame = 1,
		RotationType = Enum.RotationType.MovementRelative,
		SavedQualityLevel = Enum.SavedQualitySetting.Automatic,
		TouchCameraMovementMode = Enum.TouchCameraMovementMode.Default,
		TouchMovementMode = Enum.TouchMovementMode.Default,
		VignetteEnabled = true,
		VRSmoothRotationEnabled = false,
	}
	local onboarded, clientSide = {}, {}
	local function reset(gameSettings)
		for key, value in DEFAULTS do
			gameSettings[key] = value
		end
	end
	method("UserSettings", "Reset", function(root)
		if clientSide[root] then
			error("Reset cannot restore UserGameSettings from a LocalScript", 2)
		end
		reset(root:FindFirstChild("GameSettings"))
	end)
	local function onboarding(id)
		if id ~= "DynamicThumbstick" then
			error(`{tostring(id)} is not a valid onboarding ID`, 3)
		end
	end
	method("UserGameSettings", "GetOnboardingCompleted", function(s, id)
		onboarding(id)
		return onboarded[s] ~= nil and onboarded[s][id] == true
	end)
	method("UserGameSettings", "SetOnboardingCompleted", function(s, id)
		onboarding(id)
		onboarded[s] = onboarded[s] or {}
		onboarded[s][id] = true
	end)
	method("UserGameSettings", "GetCameraYInvertValue", function()
		return 1
	end)
	method("UserGameSettings", "InFullScreen", function()
		return false
	end)
	method("UserGameSettings", "InStudioMode", function()
		return headless.studio == true
	end)
	-- These toggle options in the Roblox menu, which a headless player never opens.
	method("UserGameSettings", "SetCameraYInvertVisible", function() end)
	method("UserGameSettings", "SetGamepadCameraSensitivityVisible", function() end)
	for _, name in { "FullscreenChanged", "StudioModeChanged" } do
		host.property("UserGameSettings", name, function(o)
			return host.event(o, name)
		end)
	end

	-- Returns settings and UserSettings for one server or client.
	function host.settingsGlobals(client)
		local user
		-- Studio's settings answer its plugins only.
		local function settings()
			error("The current thread cannot call 'settings' (lacking capability Plugin)", 0)
		end
		local function userSettings()
			if not user then
				user = Instance.new("UserSettings")
				user.Name = "GlobalBasicSettings"
				clientSide[user] = client or nil
				provide(user, { UserGameSettings = "GameSettings" })
				reset(user.GameSettings)
			end
			return user
		end
		return settings, userSettings
	end
	env.settings, env.UserSettings = host.settingsGlobals(false)

	-- SharedTable. Keys are strings or whole numbers from 0 to 2^32 - 1, and values
	-- are booleans, numbers, strings, SharedTables or other Roblox datatypes. Every
	-- actor runs in this one Lua state, so values are shared by reference and each
	-- operation is atomic by construction.
	do
		local makeShared, getShared
		local stored = {
			boolean = true,
			number = true,
			string = true,
			vector = true,
			Instance = false,
			RBXScriptSignal = false,
			RBXScriptConnection = false,
		}
		local function checkKey(k, level)
			if type(k) == "string" or (type(k) == "number" and k >= 0 and k < 2 ^ 32 and k % 1 == 0) then
				return k
			end
			error("SharedTable keys can only be strings or numbers.", level + 1)
		end
		local function checkValue(v, level)
			local kind = typeof(v)
			if stored[kind] or (stored[kind] == nil and type(v) == "userdata") then
				return v
			end
			error(`invalid SharedTable value: {kind}`, level + 1)
		end
		local function state(fname, ...)
			local st = ...
			if select("#", ...) == 0 then
				error(`missing argument #1 to '{fname}' (SharedTable expected)`, 3)
			end
			return getShared(st) or argument(st, 1, fname, "SharedTable", 3)
		end
		-- The deep argument of a copy, which is a boolean once given.
		local function whole(fname, ...)
			if select("#", ...) < 2 then
				return false
			end
			local deep = select(2, ...)
			if type(deep) ~= "boolean" then
				argument(deep, 2, fname, "boolean", 3)
			end
			return deep
		end
		local function writable(s, level)
			if s.frozen then
				error("attempt to modify a frozen SharedTable", level + 1)
			end
		end
		local function copy(s, deep, frozen)
			local data = {}
			for k, v in s.data do
				data[k] = if deep and getShared(v) then copy(getShared(v), true, frozen) else v
			end
			return makeShared({ data = data, frozen = frozen })
		end
		makeShared, getShared = host.datatype("SharedTable", {
			index = function(s, k)
				return s.data[checkKey(k, 1)]
			end,
			eq = rawequal,
			tostring = function(s)
				return "Shared" .. string.gsub(tostring(s.data), "^t", "T")
			end,
		})
		local sample = makeShared({ data = {}, frozen = false })
		host.wrapIndex(sample, function()
			return function(st, k, v)
				local s = getShared(st)
				writable(s, 2)
				s.data[checkKey(k, 2)] = if v == nil then nil else checkValue(v, 2)
			end
		end, "__newindex")
		host.wrapIndex(sample, function()
			return function(st)
				return next, getShared(st).data
			end
		end, "__iter")
		local function convert(t, seen)
			if seen[t] then
				error("SharedTable.new cannot convert a table that contains itself", 4)
			end
			seen[t] = true
			local data = {}
			for k, v in t do
				data[checkKey(k, 3)] = if type(v) == "table" then convert(v, seen) else checkValue(v, 3)
			end
			seen[t] = nil
			return makeShared({ data = data, frozen = false })
		end
		env.SharedTable = table.freeze({
			new = function(...)
				local t = ...
				if select("#", ...) == 0 then
					return makeShared({ data = {}, frozen = false })
				elseif type(t) ~= "table" then
					argument(t, 1, "new", "table", 2)
				end
				return convert(t, {})
			end,
			clear = function(...)
				local s = state("clear", ...)
				writable(s, 2)
				table.clear(s.data)
			end,
			clone = function(...)
				local deep = whole("clone", ...)
				return copy(state("clone", ...), deep, false)
			end,
			cloneAndFreeze = function(...)
				local deep = whole("cloneAndFreeze", ...)
				return copy(state("cloneAndFreeze", ...), deep, true)
			end,
			increment = function(...)
				local s = state("increment", ...)
				local _, k, delta = ...
				writable(s, 2)
				k = checkKey(k, 2)
				local old = s.data[k]
				if delta == nil then
					error("Failed to get value for insertion into SharedTable", 0)
				elseif old == nil then
					error(`Unable to increment the value for key "{k}" because it does not exist in the SharedTable.`, 0)
				elseif type(old) ~= "number" or type(delta) ~= "number" then
					error("Variant cast failed", 0)
				end
				s.data[k] = old + delta
				return old
			end,
			isFrozen = function(...)
				return state("isFrozen", ...).frozen
			end,
			size = function(...)
				local n = 0
				for _ in state("size", ...).data do
					n += 1
				end
				return n
			end,
			update = function(...)
				local s = state("update", ...)
				local _, k, f = ...
				writable(s, 2)
				k = checkKey(k, 2)
				if type(f) ~= "function" then
					error("Third argument to SharedTable::Update should be a function.", 0)
				end
				local v = f(s.data[k])
				s.data[k] = if v == nil then nil else checkValue(v, 2)
			end,
		})
		host.sharedTable = getShared
	end

	-- CellId and DockWidgetPluginGuiInfo, which a script can make though nothing takes
	-- them outside a plugin. Studio's answers on 2026-12-22.
	do
		local function guarded(sample, name, readonly)
			host.wrapIndex(sample, function()
				return function(_, key)
					named(key)
					if readonly[key] then
						error(`{key} member of {name} is read-only and cannot be assigned to`, 0)
					end
					error(`{key} is not a valid member of {name}`, 0)
				end
			end, "__newindex")
		end
		local FIELDS = { IsNil = "isNil", Location = "location", TerrainPart = "part" }
		local makeCell, getCell
		makeCell, getCell = host.datatype("CellId", {
			index = function(s, key)
				named(key, false, 3)
				return if FIELDS[key] then s[FIELDS[key]] else error(`'{key}' is not a valid member of CellId`, 0)
			end,
			eq = function(a, b)
				return a.isNil == b.isNil and a.location == b.location and a.part == b.part
			end,
			tostring = function(s)
				return `\{{s.isNil}}, \{{string.format("%g, %g, %g", s.location.X, s.location.Y, s.location.Z)}}`
			end,
		})
		env.CellId = table.freeze({
			new = function(...)
				local isNil, x, y, z, part = ...
				if isNil ~= nil and type(isNil) ~= "boolean" then
					argument(isNil, 1, "new", "boolean", 2)
				end
				return makeCell({
					isNil = isNil or false,
					location = Vector3.new(number(x, 2, "new", 0, 1), number(y, 3, "new", 0, 1), number(z, 4, "new", 0, 1)),
					part = part,
				})
			end,
		})
		guarded(env.CellId.new(), "CellId", FIELDS)
		local ORDER = { "InitialEnabled", "InitialEnabledShouldOverrideRestore", "FloatingXSize", "FloatingYSize", "MinWidth", "MinHeight" }
		local PLACES = { "second arg", "third arg", "fourth argument", "fifth argument", "sixth argument", "seventh argument" }
		local makeInfo
		makeInfo = host.datatype("DockWidgetPluginGuiInfo", {
			index = function(_, key)
				named(key, false, 3)
				error(`'{key}' is not a valid member of DockWidgetPluginGuiInfo`, 0)
			end,
			eq = function(a, b)
				return a.text == b.text
			end,
			tostring = function(s)
				return s.text
			end,
		})
		env.DockWidgetPluginGuiInfo = table.freeze({
			new = function(...)
				local dock = ...
				if type(dock) == "number" then
					dock = Enum.InitialDockState:FromValue(if dock ~= dock then 0 else truncate(dock))
				end
				if select("#", ...) == 0 then
					dock = Enum.InitialDockState.Right
				elseif typeof(dock) ~= "EnumItem" or dock.EnumType ~= Enum.InitialDockState then
					error("DockWidgetPluginGuiInfo.new first argument expects InitialDockState input", 0)
				end
				local parts = { `InitialDockState:{dock.Name}` }
				for i, name in ORDER do
					local v = select(i + 1, ...)
					local given = i < select("#", ...)
					if i <= 2 then
						if given and type(v) ~= "boolean" then
							error(`DockWidgetPluginGuiInfo.new {PLACES[i]} should be a boolean for {name}.`, 0)
						end
						v = if v then 1 else 0
					elseif given and type(v) ~= "number" then
						error(`DockWidgetPluginGuiInfo.new {PLACES[i]} expects an int for {name}.`, 0)
					end
					table.insert(parts, `{name}:{truncate(v or 0)}`)
				end
				return makeInfo({ text = table.concat(parts, " ") })
			end,
		})
		guarded(env.DockWidgetPluginGuiInfo.new(), "DockWidgetPluginGuiInfo", {})
	end

	-- User: a domain-scoped user ID. Roblox does not document how a player's domain user
	-- ID relates to their UserId. Here it is headless.domainUserIds[userId] or userId +
	-- 2^52, outside the range of global user IDs. Its text is Studio's: "U1." and then,
	-- in base64 for URLs, one byte for the DomainType and eight each for the DomainId
	-- and the Id, highest byte first.
	do
		local DomainType = Enum.DomainType
		local offset = 2 ^ 52
		local makeUser, getUser
		local DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
		-- A whole number as eight bytes, and back.
		local function wide(n)
			if n >= 2 ^ 63 then
				return string.pack(">I4I4", 0x7fffffff, 0xffffffff)
			end
			return string.pack(">I4I4", (n // 2 ^ 32) % 2 ^ 32, n % 2 ^ 32)
		end
		local function narrow(bytes, at)
			local high, low = string.unpack(">i4I4", bytes, at)
			return high * 2 ^ 32 + low
		end
		local function encode(bytes)
			local out, bits, held = {}, 0, 0
			for i = 1, #bytes do
				held = held * 256 + string.byte(bytes, i)
				bits += 8
				while bits >= 6 do
					bits -= 6
					local digit = held // 2 ^ bits
					held -= digit * 2 ^ bits
					table.insert(out, string.sub(DIGITS, digit + 1, digit + 1))
				end
			end
			local digit = held * 2 ^ (6 - bits)
			return table.concat(out) .. string.sub(DIGITS, digit + 1, digit + 1)
		end
		local function decode(text)
			local out, bits, held = {}, 0, 0
			text = string.gsub(string.gsub(string.gsub(text, "=+$", ""), "%+", "-"), "/", "_")
			for i = 1, #text do
				local digit = string.find(DIGITS, string.sub(text, i, i), 1, true)
				if not digit then
					return ""
				end
				held = held * 64 + digit - 1
				bits += 6
				if bits >= 8 then
					bits -= 8
					local byte = held // 2 ^ bits
					held -= byte * 2 ^ bits
					table.insert(out, string.char(byte))
				end
			end
			return table.concat(out)
		end
		local function user(id, domainType, domainId)
			local bytes = string.char(domainType.Value) .. wide(domainId) .. wide(id)
			return makeUser({ id = id, domainType = domainType, domainId = domainId, text = `U1.{encode(bytes)}` })
		end
		-- An ID a script gave: whole, within 64 bits.
		local function integer(v, n)
			local x = if type(v) == "boolean" then nil else tonumber(v)
			if not x then
				argument(v, n, "fromId", "number", 3)
			end
			return if x ~= x then 0 else math.clamp(truncate(x), -2 ^ 63, 2 ^ 63)
		end
		local methods = {
			ToString = function(...)
				local u = ...
				if select("#", ...) == 0 then
					error("missing argument #1 to 'ToString' (User expected)", 2)
				end
				return (getUser(u) or argument(u, 1, "ToString", "User", 2)).text
			end,
		}
		local FIELDS = { Id = "id", DomainType = "domainType", DomainId = "domainId" }
		local function userIndex(s, key)
			return if FIELDS[key]
				then s[FIELDS[key]]
				else methods[key] or error(`{key} is not a valid member of User`, 0)
		end
		makeUser, getUser = host.datatype("User", {
			index = userIndex,
			eq = function(a, b)
				return a.text == b.text
			end,
			tostring = function(s)
				return s.text
			end,
		})
		local function experience(id)
			return user(id, DomainType.Experience, game.GameId)
		end
		-- The user no one is, as reflected default values hold it.
		host.nullUser = user(0, DomainType.Experience, 0)
		luauMembers("User", host.nullUser, getUser, userIndex, true)
		env.User = table.freeze({
			fromId = function(...)
				local n, id, domainType, domainId = select("#", ...), ...
				if n ~= 1 and n ~= 3 then
					error(
						"Invalid number of arguments. Expected either (domainUserId) or (domainUserId, domainType, domainId).",
						0
					)
				end
				id = integer(id, 1)
				if n == 1 then
					return experience(id)
				end
				host.itemOf(DomainType, domainType)
				if domainType ~= DomainType.Experience and domainType ~= DomainType.OAuth then
					error(`{domainType} is not supported yet.`, 0)
				end
				return user(id, domainType, integer(domainId, 3))
			end,
			fromString = function(text)
				if text ~= nil and type(text) ~= "string" and type(text) ~= "number" then
					argument(text, 1, "fromString", "string", 2)
				end
				local payload = string.match(tostring(text), "^U1%.(.+)$")
				if not payload then
					error("User string is missing required prefix", 0)
				end
				local bytes = decode(payload)
				if #bytes ~= 17 then
					error("User string has invalid payload length", 0)
				end
				local domainType = DomainType:FromValue(string.byte(bytes))
				if domainType ~= DomainType.Experience and domainType ~= DomainType.OAuth then
					error("User string has invalid domain type", 0)
				end
				return user(narrow(bytes, 10), domainType, narrow(bytes, 2))
			end,
		})
		-- The User of a player's UserId in this experience.
		function host.userOf(userId)
			return experience((headless.domainUserIds or {})[userId] or userId + offset)
		end
		-- The global user ID that a User of this experience stands for, so methods
		-- that take a user ID can take a User. Other values pass through.
		function host.userIdOf(value)
			local s = getUser(value)
			if not s then
				return value
			end
			if s.domainType == DomainType.Experience and s.domainId == game.GameId then
				for userId, id in headless.domainUserIds or {} do
					if id == s.id then
						return userId
					end
				end
				if s.id > offset then
					return s.id - offset
				end
			end
			return s.id
		end
	end
end
