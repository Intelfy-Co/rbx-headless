-- What Roblox answers when a script gets something wrong: the messages of failed
-- property, member, method and datatype accesses, the values properties convert to
-- their type, and what pcall hands back. The instance library underneath raises
-- error objects with its own wording; game code only ever sees Roblox's strings.
-- Messages and conversions follow a Studio probe on 2026-12-22.
return function(host, env, phases)
	local FITS = {}
	local rawpcall, rawtypeof, rawtype = pcall, typeof, type
	local raw = host.rawGet
	local INT = 2147483647
	local signal = phases.signal
	-- The ScrollingFrames a finger has pulled past an end.
	host.pulled = {}

	---- Translating what the libraries raise
	local TYPES = { integer = "number", String = "string", bool = "bool", CFrame = "CoordinateFrame" }
	local ENGINE = {
		"^The current thread cannot ",
		"^Unable to cast ",
		"^Unable to assign property ",
		"^Setting Player%.Team failed",
		"^cannot close running coroutine",
		"^Error interpreting year, month",
		"^Argument %d+ missing or nil",
		"^[^\n]- is not a valid member of ",
		"^Attempt to set ",
		"^The Parent property of ",
	}
	local MATH = { add = true, sub = true, mul = true, div = true, idiv = true, mod = true, pow = true, unm = true }
	-- An argument's problem, from the name of the method that refused it.
	local function badArgument(n, name, rest)
		local class, member = string.match(name, "^(.-)%.(.+)$")
		if n == "`self`" then
			return if member and string.sub(member, 1, 2) == "__"
				then nil
				else `Expected ':' not '.' calling member function {member or name}`
		end
		local got, want = string.match(rest, "^error converting Lua (%S+) to (%S+)")
		if not got then
			return nil
		end
		got = TYPES[got] or got
		if member and MATH[string.sub(member, 3)] and string.sub(member, 1, 2) == "__" then
			return if class == "Vector3"
				then `attempt to perform arithmetic ({string.sub(member, 3)}) on Vector3 and {got}`
				else `invalid argument #2 ({if class == "CFrame" then "Vector3" else class} expected, got {got})`
		end
		-- Datatype methods count the value itself as an argument, and instances do not.
		local at = tonumber(string.match(n, "%d+")) - (if class == "Instance" then 1 else 0)
		if class == "Instance" and at == 0 then
			return `Expected ':' not '.' calling member function {member}`
		elseif class == "Vector3" then
			return if got == "nil"
				then `missing argument #{at} (Vector3 expected)`
				else `invalid argument #{at} (Vector3 expected, got {got})`
		elseif got == "nil" then
			return `Argument {at} missing or nil`
		elseif want == "userdata" and class == "Instance" then
			return "Unable to cast value to Object"
		elseif want == "userdata" then
			want = class
		end
		return `Unable to cast {if got == "number" then "double" else got} to {TYPES[want] or want}`
	end
	local function translate(err)
		local kind = rawtypeof(err)
		if kind == "error" then
			local text = string.match(tostring(err), "^(.-)\nstack traceback:") or tostring(err)
			while string.sub(text, 1, 15) == "runtime error: " do
				text = string.sub(text, 16)
			end
			local n, name, rest = string.match(text, "^bad argument (%S+) to `(.-)`: (.*)$")
			err = n and badArgument(n, name, rest) or text
			local value, target = string.match(err, "^error converting Lua (%S+) to lune_roblox.-::(%w+) %(")
			if value then
				err = `invalid argument #2 ({target} expected, got {TYPES[value] or value})`
			end
			value = string.match(err, "%(Expected CFrame or Vector3, got (%w+)%)")
			if value then
				err = `invalid argument #2 (Vector3 expected, got {TYPES[value] or value})`
			end
			value, target = string.match(err, "^error converting Lua (%S+) to userdata %(expected userdata of type lune_roblox.-::(%w+)%)")
			if value then
				value = TYPES[value] or value
				err = if value == "nil"
					then "Argument 1 missing or nil"
					else `Unable to cast {if value == "number" then "double" else value} to {TYPES[target] or target}`
			end
			err = string.gsub(err, "^The enum '(.-)' does not exist$", '%1 is not a valid member of "Enum"')
			err = string.gsub(
				err,
				"^The enum item '(.-)' does not exist for enum '(.-)'$",
				'%1 is not a valid member of "Enum.%2"'
			)
			err = string.gsub(err, "^('.-' is not a valid )service name$", "%1Service name")
		elseif kind ~= "string" then
			return err
		end
		-- A position means nothing where Roblox's engine raised the message, nor does
		-- one inside this file.
		local rest = string.match(err, "^[^\n]-:%d+: (.*)$")
		if rest then
			if string.match(err, "^faults:%d+: ") then
				return rest
			end
			for _, pattern in ENGINE do
				if string.find(rest, pattern) then
					return rest
				end
			end
		end
		return err
	end
	host.translate = translate

	local function finish(ok, ...)
		if ok then
			return true, ...
		end
		return false, translate((...))
	end
	-- A wrong argument is the caller's, so its place comes with the message.
	local function wrong(n, name, want, count, v, level)
		if count < n then
			error(`missing argument #{n} to '{name}' ({want} expected)`, level or 3)
		end
		error(`invalid argument #{n} to '{name}' ({want} expected, got {env.typeof(v)})`, level or 3)
	end
	function env.pcall(...)
		if select("#", ...) == 0 then
			error("missing argument #1", 2)
		end
		return finish(rawpcall(...))
	end
	function env.xpcall(fn, ...)
		local handler = ...
		if rawtype(handler) ~= "function" then
			wrong(2, "xpcall", "function", select("#", ...) + 1, handler)
		end
		return xpcall(fn, function(err)
			return handler(translate(err))
		end, select(2, ...))
	end
	local threads = table.clone(coroutine)
	function threads.resume(...)
		if rawtype((...)) ~= "thread" then
			wrong(1, "resume", "thread", select("#", ...), (...))
		end
		return finish(coroutine.resume(...))
	end
	function threads.wrap(...)
		if rawtype((...)) ~= "function" then
			wrong(1, "wrap", "function", select("#", ...), (...))
		end
		return coroutine.wrap(...)
	end
	env.coroutine = table.freeze(threads)

	---- Signals and connections, which are tables here
	local KINDS = { [phases.Signal] = "RBXScriptSignal", [phases.Connection] = "RBXScriptConnection", [phases.Random] = "Random", [phases.RaycastResult] = "RaycastResult" }
	local OBJECTS = host.plainObjects()
	function host.typeName(v)
		return env.typeof(v)
	end
	phases.typeName = host.typeName
	function env.typeof(...)
		if select("#", ...) == 0 then
			error("missing argument #1", 2)
		end
		local v = ...
		local kind = rawtypeof(...)
		if kind == "Instance" then
			return if OBJECTS[raw(v, "ClassName")] then "Object" else kind
		end
		return if kind == "table" then KINDS[getmetatable(v)] or kind else kind
	end
	function env.type(...)
		if select("#", ...) == 0 then
			error("missing argument #1", 2)
		end
		local v = ...
		local kind = rawtype(...)
		if kind == "userdata" and rawtypeof(v) == "Vector3" then
			return "vector"
		end
		return if kind == "table" and KINDS[getmetatable(v)] then "userdata" else kind
	end

	-- Roblox locks the metatables of its own types and of strings.
	function env.getmetatable(...)
		if select("#", ...) == 0 then
			error("missing argument #1", 2)
		end
		local v = ...
		local meta = getmetatable(v)
		if type(v) == "string" or KINDS[meta] or meta ~= nil and type(meta) ~= "table" and rawtypeof(v) ~= "userdata" and type(v) ~= "table" then
			return "The metatable is locked"
		end
		return meta
	end
	function env.setmetatable(...)
		local v = ...
		if select("#", ...) == 0 then
			error("missing argument #1 to 'setmetatable' (table expected)", 2)
		elseif type(v) ~= "table" or KINDS[getmetatable(v)] then
			error(`invalid argument #1 to 'setmetatable' (table expected, got {host.typeName(v)})`, 2)
		end
		local meta = select(2, ...)
		if meta == nil and select("#", ...) == 1 or meta ~= nil and type(meta) ~= "table" then
			wrong(2, "setmetatable", "nil or table", select("#", ...), meta)
		elseif type(getmetatable(v)) ~= "table" and getmetatable(v) ~= nil or rawget(getmetatable(v) or {}, "__metatable") ~= nil then
			error("cannot change a protected metatable", 2)
		end
		return setmetatable(...)
	end

	---- Instances
	local function is(o, class)
		return raw(o, "IsA")(o, class)
	end
	local function where(o)
		local ok, name = rawpcall(raw, o, "Name")
		if not ok then
			return raw(o, "ClassName")
		elseif raw(o, "ClassName") ~= "DataModel" then
			name = raw(o, "GetFullName")(o)
		end
		return name
	end
	local function missing(o, k)
		if rawtype(k) ~= "string" and rawtype(k) ~= "number" then
			-- Blames the script, past the simulator's own functions.
			local level = 2
			while true do
				local source = debug.info(level, "s")
				if not source or source ~= "[C]" and not string.match(source, "^%l+$") then
					break
				end
				level += 1
			end
			error(`invalid argument #2 (string expected, got {host.typeName(k)})`, level)
		end
		if OBJECTS[raw(o, "ClassName")] then
			error(`{tostring(k)} is not a valid member of {raw(o, "ClassName")}`, 0)
		end
		error(`{tostring(k)} is not a valid member of {raw(o, "ClassName")} "{where(o)}"`, 0)
	end
	-- Deprecated spellings that are not the current name in lower case.
	local OLD = {
		children = "GetChildren",
		getMass = "GetMass",
		size = "Size",
		shape = "Shape",
		style = "Style",
		value = "Value",
		players = "GetPlayers",
		playerFromCharacter = "GetPlayerFromCharacter",
		service = "GetService",
		lastForce = "GetLastForce",
		CoordinateFrame = "CFrame",
	}
	local READS = {
		WorldRotation = function(o)
			return host.math.degrees(o.WorldCFrame, "XYZ")
		end,
		BackgroundColor = function(o)
			return host.brickColor(o.BackgroundColor3)
		end,
		BorderColor = function(o)
			return host.brickColor(o.BorderColor3)
		end,
	}
	-- An instance's class never changes, so it is asked for once.
	local classes = setmetatable({}, { __mode = "k" })
	local function classOf(o)
		local class = classes[o]
		if not class then
			class = raw(o, "ClassName")
			classes[o] = class
		end
		return class
	end
	local function twin(o, k)
		local kind, _, readable = host.member(raw(o, "ClassName"), k)
		if OLD[k] and kind then
			return OLD[k]
		elseif not kind or not readable then
			return nil
		end
		return host.memberTwin(raw(o, "ClassName"), k)
	end
	local function objectIsA(o, class)
		return class ~= "Instance" and raw(o, "IsA")(o, class)
	end
	local function descendantOf(o, ...)
		if select("#", ...) == 0 then
			error("Argument 1 missing or nil", 0)
		end
		local other = ...
		if other == nil then
			-- Every instance is under nil.
			return true
		elseif rawtypeof(other) ~= "Instance" then
			error("Unable to cast value to Object", 0)
		end
		return raw(o, "IsDescendantOf")(o, other)
	end
	local function ancestorOf(o, ...)
		if select("#", ...) == 0 then
			error("Argument 1 missing or nil", 0)
		end
		local other = ...
		if other == nil then
			return false
		elseif rawtypeof(other) ~= "Instance" then
			error("Unable to cast value to Object", 0)
		end
		return raw(o, "IsAncestorOf")(o, other)
	end
	-- Properties the engine keeps from scripts, by name and then class. The simulator's
	-- own scripts, named by one plain word, still use them.
	local HIDDEN = host.hiddenNames()
	for k in HIDDEN do
		HIDDEN[k] = {}
	end
	-- Whether one of the place's scripts asked for a property, past the functions that
	-- forward. The test sees and sets all that the simulator holds, to arrange a place.
	local function scripted(level)
		while host.forwarders[debug.info(level, "f")] do
			level += 1
		end
		local from = debug.info(level, "s") or ""
		return not (string.match(from, "^%l+$") or from == host.testSource or string.match(from, "^client%-%-?%d+$"))
	end
	host.scripted = scripted
	-- Properties that take a capability to read or write, which the scripts lack.
	local LOCKED = host.lockedNames()
	LOCKED.MaxItems, LOCKED.CoreGuiNavigationEnabled = true, nil
	for k in LOCKED do
		LOCKED[k] = {}
	end
	local SHUT = {
		Debris = { MaxItems = "LocalUser" },
		Humanoid = { UsesAvatarCollider = "NotAccessible" },
		Player = { GameplayPaused = "NotAccessible" },
		UserGameSettings = { VignetteEnabled = "RobloxScript", VRSmoothRotationEnabled = "RobloxScript" },
		MeshPart = {
			HasJointOffset = "NotAccessible",
			HasSkinnedMesh = "NotAccessible",
			JointOffset = "NotAccessible",
			MeshContent = "NotAccessible",
			MeshId = "NotAccessible",
		},
	}
	-- What UserGameSettings, which ReflectionService does not list, keeps to itself.
	local PRIVATE = {
		AllTutorialsDisabled = true,
		CameraMode = true,
		CameraYInverted = true,
		ChatVisible = true,
		Fullscreen = true,
		GraphicsQualityLevel = true,
		HasEverUsedVR = true,
		MasterVolume = true,
		OnboardingsCompleted = true,
		PreferredTransparency = true,
		ReducedMotion = true,
		UsedCoreGuiIsVisibleToggle = true,
		UsedCustomGuiIsVisibleToggle = true,
		UsedHideHudShortcut = true,
		VREnabled = true,
	}
	for _, keys in { PRIVATE, SHUT.UserGameSettings } do
		for k in keys do
			LOCKED[k] = LOCKED[k] or {}
		end
	end
	local function locked(o, k, write, spelled)
		local known, class = LOCKED[k], classOf(o)
		local lock = known[class]
		if not lock then
			lock = { host.lacking(class, k) }
			-- This one says so itself.
			if class == "VoiceChatInternal" then
				lock = {}
			end
			if class == "UserGameSettings" and PRIVATE[k] then
				lock = { "RobloxScript", "RobloxScript" }
			end
			for owner, keys in SHUT do
				if keys[k] and is(o, owner) then
					lock[2] = keys[k]
				end
			end
			known[class] = lock
		end
		local need = lock[if write then 2 else 1]
		if need and scripted(4) then
			if need == "" then
				-- Studio looks at the value's type first.
				return true
			elseif k == "MaxItems" then
				error("The current thread cannot access 'DebrisService MaxItems is restricted' (lacking capability LocalUser)", 0)
			end
			error(`The current thread cannot {if write then "write" else "read"} '{k}' (lacking capability {need})`, 0)
		end
	end
	local function hidden(o, k, further)
		local known, class = HIDDEN[k], classOf(o)
		local is = known[class]
		if is == nil then
			local kind, _, readable = host.member(class, k)
			is = kind == "P" and not readable
			known[class] = is
		end
		if not is then
			return false
		end
		return scripted(4 + (further or 0))
	end
	-- What a script gets for a method or event that takes a capability it lacks: Studio
	-- hands both out, and refuses the call or the connection.
	local refusals = {}
	local function refusal(o, k)
		local kind, need = host.restricted(raw(o, "ClassName"), k)
		if not need then
			return nil
		end
		local id = `{kind}{k} {need}`
		if kind == "M" then
			refusals[id] = refusals[id]
				or function()
					error(`The current thread cannot call '{k}' (lacking capability {need})`, 0)
				end
		elseif not refusals[id] then
			local s = signal()
			s.name = k
			s.shut = function(verb)
				return `The current thread cannot {verb} '{k}' (lacking capability {need})`
			end
			refusals[id] = s
		end
		return refusals[id]
	end
	local function member(o, k)
		return o[k]
	end
	local function recover(index, o, k, err)
		local text = tostring(err)
		if
			rawtype(k) ~= "string"
			or string.find(text, "is not a valid member of", 1, true)
			or string.find(text, "missing default value", 1, true)
			or string.find(text, "malformed property info", 1, true)
		then
			if rawtype(k) == "string" then
				if k == "name" or k == "parent" then
					if raw(o, "ClassName") == "AnimationRigData" then
						return if k == "name" then raw(o, "Name") else o.Parent
					end
					return index(o, if k == "name" then "Name" else "Parent")
				elseif k == "Sandboxed" and host.member(raw(o, "ClassName"), k) then
					return false
				elseif READS[k] and host.member(raw(o, "ClassName"), k) then
					return READS[k](o)
				end
				local current = twin(o, k)
				if current then
					local v = refusal(o, current) or index(o, current)
					return if rawtype(v) == "function" then host.checkedMethod(o, current, v) else v
				end
				local refused = refusal(o, k)
				if refused then
					return refused
				end
				-- Roblox reads any member by its name with a small first letter too, but
				-- writes none that way.
				local first = string.byte(k)
				if first and first >= 97 and first <= 122 then
					local name = string.upper(string.sub(k, 1, 1)) .. string.sub(k, 2)
					if host.member(raw(o, "ClassName"), name) and not (HIDDEN[name] and hidden(o, name, 1)) and not (LOCKED[name] and not rawpcall(locked, o, name)) then
						local ok, v = rawpcall(member, o, name)
						if ok then
							return v
						end
					end
				end
			end
			missing(o, k)
		end
		error(translate(err), 0)
	end

	-- A value as Roblox converts it to a property of a type, or nil if it does not.
	local function convert(ty, v)
		local part = string.split(ty, "/")
		local engine, enum = part[1], part[3]
		local kind = rawtypeof(v)
		if engine == "bool" then
			return v ~= nil and v ~= false
		elseif engine == "float" or engine == "double" then
			return if kind == "number" then v elseif kind == "string" then tonumber(v) or 0 else 0
		elseif engine == "int" or engine == "int64" then
			local n = if kind == "number" then v elseif kind == "string" then tonumber(v) or 0 else 0
			if n ~= n then
				return 0
			elseif engine == "int" then
				return math.clamp(if n < 0 then math.ceil(n) else math.floor(n), -INT - 1, INT)
			end
			return if n < 0 then math.ceil(n - 0.5) else math.floor(n + 0.5)
		elseif engine == "string" or engine == "ContentId" then
			return if kind == "number" then tostring(v) else nil
		elseif engine == "Enum" and enum ~= "" then
			local number = if kind == "string" then tonumber(v) elseif kind == "number" then v else nil
			if number then
				return Enum[enum]:FromValue(convert("int", number))
			elseif kind == "string" then
				return Enum[enum]:FromName(v)
			end
		end
		return nil
	end
	local function refuse(ty, k, v)
		local part = string.split(ty, "/")
		local engine, enum, class = part[1], part[3], part[4]
		local got = env.typeof(v)
		if engine == "Enum" then
			local number = if got == "string" then tonumber(v) elseif got == "number" then v else nil
			if number then
				error(`Unable to assign property {k}. Invalid value {convert("int", number)} for enum {enum}`, 0)
			elseif got == "string" then
				error(`Unable to assign property {k}. Invalid value "{v}" for enum {enum}`, 0)
			elseif got == "EnumItem" then
				local other = string.gsub(tostring(v.EnumType), "^Enum%.", "")
				error(
					`Unable to assign property {k}. EnumItem of type {enum} expected, got an EnumItem of type {other}`,
					0
				)
			end
			error(`Unable to assign property {k}. EnumItem, number, or string expected, got {got}`, 0)
		end
		local want = if engine == "RefType" then class elseif engine == "Color3uint8" then "Color3" else engine
		error(`Unable to assign property {k}. {want} expected, got {got}`, 0)
	end
	-- What a property takes, by class and name; false when any check is left to the
	-- write itself.
	local takes = {}
	local WANTS = {
		bool = "boolean",
		float = "number",
		double = "number",
		int = "number",
		int64 = "number",
		string = "string",
		ContentId = "string",
		Enum = "EnumItem",
		RefType = "Instance",
	}
	for _, name in
		{
			"Axes",
			"BrickColor",
			"Color3",
			"ColorSequence",
			"DateTime",
			"Faces",
			"Font",
			"NumberRange",
			"NumberSequence",
			"PhysicalProperties",
			"TweenInfo",
			"UDim",
			"UDim2",
			"Vector2",
			"Vector3",
		}
	do
		WANTS[name] = name
	end
	WANTS.CoordinateFrame, WANTS.Rect2D = "CFrame", "Rect"
	WANTS.Content = "Content"
	-- Properties an engine setting has retired answer a script's old number with the
	-- default, as the items themselves are gone.
	local GONE = { ["HopperBin.BinType"] = { 5, 7, "Script" } }
	local function taken(o, k)
		local class = classOf(o)
		local list = takes[class]
		if not list then
			list = {}
			takes[class] = list
		end
		local rule = list[k]
		if rule == nil then
			local kind, ty = host.member(class, k)
			local part = kind == "P" and string.split(ty, "/")
			local want = part and WANTS[part[1]]
			rule = if want and not (want == "EnumItem" and part[3] == "") then { want = want, ty = ty } else false
			if rule then
				rule.gone = GONE[`{class}.{k}`]
				rule.empty = want == "Instance" or want == "PhysicalProperties"
				rule.holds = want == "Instance" and part[4] ~= "" and part[4] or nil
				rule.class = class
			end
			if rule and want == "EnumItem" then
				rule.enum = Enum[part[3]]
			end
			list[k] = rule
		end
		return rule
	end
	-- Whether an error is the library refusing a value's type.
	local function mistyped(text)
		return string.find(text, "Failed to convert from", 1, true)
			or string.find(text, "error converting Lua", 1, true)
			or string.find(text, "expected Enum.", 1, true)
			or string.find(text, "Unable to assign property .* expected, got")
			or string.find(text, "Invalid value .* for enum")
	end
	local function recoverWrite(newindex, o, k, v, err, spelled)
		if rawtype(k) ~= "string" then
			error(`invalid argument #2 (string expected, got {env.typeof(k)})`, 3)
		end
		local text = tostring(err)
		if k == "ClassName" or string.find(text, "read-only", 1, true) and not string.find(text, "Unable", 1, true) then
			error(`Unable to assign property {k}. Property is read only`, 0)
		elseif string.find(text, "is not a valid member of", 1, true) then
			missing(o, spelled or k)
		elseif mistyped(text) then
			if k == "Name" then
				if rawtype(v) == "number" then
					return newindex(o, k, tostring(v))
				end
				refuse("string", k, v)
			end
			local kind, ty, _, writable = host.member(raw(o, "ClassName"), k)
			if kind == "P" and not writable then
				error(`Unable to assign property {k}. Property is read only`, 0)
			elseif kind == "P" then
				local value = convert(ty, v)
				if value ~= nil and value ~= v then
					local ok, again = rawpcall(newindex, o, k, value)
					if not ok then
						error(translate(again), 0)
					end
					return nil
				end
				refuse(ty, k, v)
			end
		end
		error(translate(err), 0)
	end

	-- The class an Instance property holds, by class and name; false for any other.
	local held = {}
	local function holds(class, k)
		local list = held[class]
		if not list then
			list = {}
			held[class] = list
		end
		if list[k] == nil then
			local kind, ty = host.member(class, k)
			local want = kind == "P" and string.match(ty, "^RefType/[^/]*/[^/]*/(.+)$")
			list[k] = want or false
		end
		return list[k]
	end
	-- The ranges Roblox keeps the numbers scripts write in, by property and class.
	-- By property, then class: what happens to the numbers assigned to it.
	local LIMITS = {}
	for line in string.gmatch(host.limits, "[^\r\n]+") do
		if string.sub(line, 1, 1) ~= "#" then
			local engine, lo, hi, nan, inf, list = unpack(string.split(line, "\t"))
			local function bound(text)
				local mark, number = string.match(text, "^([<>]=?)(.+)$")
				return tonumber(number or text), mark
			end
			local rule = { engine = engine, nan = tonumber(nan) or nan, inf = tonumber(inf) or inf }
			rule.lo, rule.above = bound(lo)
			rule.hi, rule.below = bound(hi)
			for class, key in string.gmatch(list, "(%w+)%.([%w_]+)") do
				LIMITS[key] = LIMITS[key] or { owners = {} }
				LIMITS[key].owners[class] = rule
			end
		end
	end
	local function limitOf(o, k)
		local known, class = LIMITS[k], classOf(o)
		local rule = known[class]
		if rule == nil then
			rule = false
			for owner, r in known.owners do
				if is(o, owner) then
					rule = r
				end
			end
			known[class] = rule
		end
		return rule
	end
	-- What a number becomes, or nil when the property keeps what it had.
	local function limited(rule, v)
		local engine = rule.engine
		if engine == "fixed" then
			return nil
		elseif engine == "whole" then
			v = math.floor(v)
		elseif engine == "float" then
			v = Vector2.new(v, 0).X
		end
		if engine == "int" or engine == "int64" then
			v = convert(engine .. "//", v)
		elseif v ~= v then
			local to = rule.nan
			return if to == "=" then v elseif to == "P" then nil else to
		elseif v == math.huge or v == -math.huge then
			local to = rule.inf
			if to == "P" then
				return nil
			elseif to ~= "=" and v > 0 then
				return to
			end
		end
		local lo, hi = rule.lo, rule.hi
		if rule.above then
			if v < lo or (v == lo and rule.above == ">") then
				return nil
			end
		elseif lo and v < lo then
			v = lo
		end
		if hi and v > hi then
			if rule.below then
				return nil
			end
			v = hi
		end
		return v
	end
	-- The same for each of a value's numbers. One that is ignored loses the whole value.
	local PARTS = {
		Vector3 = function(rule, v)
			local x, y, z = limited(rule, v.X), limited(rule, v.Y), limited(rule, v.Z)
			return if x and y and z then Vector3.new(x, y, z) else nil
		end,
		Vector2 = function(rule, v)
			local x, y = limited(rule, v.X), limited(rule, v.Y)
			return if x and y then Vector2.new(x, y) else nil
		end,
		Color3 = function(rule, v)
			return Color3.new(limited(rule, v.R), limited(rule, v.G), limited(rule, v.B))
		end,
		NumberRange = function(rule, v)
			local lo, hi = limited(rule, v.Min), limited(rule, v.Max)
			return if lo and hi then NumberRange.new(lo, hi) else nil
		end,
	}
	-- Properties with rules of their own: what a value becomes, or nil to ignore it.
	local FILTERS
	do
		local function direction(_, v)
			local u = v.Unit
			return if (u - u) == Vector3.zero then u else nil
		end
		-- Studio's movers and drag detectors take a direction to length 1 twice over.
		local function twice(v)
			local u = v * (1 / v.Magnitude)
			return u * (1 / u.Magnitude)
		end
		host.math.twice = twice
		-- The part of `v` square to a unit axis.
		function host.math.square(axis, v)
			local z = axis:Cross(v)
			z *= 1 / z.Magnitude
			local y = z:Cross(axis)
			return y * (1 / y.Magnitude) + Vector3.zero
		end
		-- The IDs of an accessory list, dropping what is no ID.
		local function caret(o, v)
			return if v == -1 or host.typing == o then v else math.clamp(convert("int//", v), 1, #raw(o, "Text") + 1)
		end
		-- A part packs its color into one integer, so a channel out of range spills
		-- into the ones above it.
		local function pack(x)
			x *= 255
			return if x ~= x then 0 else math.clamp(if x < 0 then math.ceil(x) else math.floor(x), -INT - 1, INT) % 2 ^ 32
		end
		-- Icon tints keep the low 8 bits of a negative channel.
		local function tint(x)
			return if x ~= x then 0 elseif x < 0 then math.max(math.floor(x * 256), -INT) % 256 else math.min(math.floor(x * 256), 255)
		end
		FILTERS = {
			SourceLocaleId = {
				LocalizationTable = function(_, v)
					return (string.gsub(string.lower(v), "_", "-"))
				end,
			},
			-- An action's CFrame type is not switched on yet.
			Type = {
				InputAction = function(_, v)
					return if v == Enum.InputActionType.CFrame then Enum.InputActionType.Bool else v
				end,
			},
			-- What the engine keeps from a place's scripts of a Player.
			Name = {
				-- The name of a place's Terrain stays.
				Terrain = function(o, v)
					return if scripted(3) then nil else v
				end,
				Status = function(_, v)
					if scripted(3) then
						error("The current thread cannot set 'Character's name' (lacking capability WritePlayer)", 0)
					end
					return v
				end,
				Player = function(_, v)
					if scripted(3) then
						error("The current thread cannot set 'Player's name' (lacking capability WritePlayer)", 0)
					end
					return v
				end,
			},
			DisplayName = {
				Player = function(o, v)
					if scripted(3) and v ~= o.DisplayName then
						error("The current thread cannot set 'Player's display name' (lacking capability WritePlayer)", 0)
					end
					return v
				end,
			},
			UserId = {
				Player = function(o, v)
					if scripted(3) and v ~= o.UserId then
						error("The current thread cannot set 'Player's ID' (lacking capability WritePlayer)", 0)
					end
					return v
				end,
			},
			HasVerifiedBadge = {
				Player = function(o, v)
					if scripted(3) and v ~= o.HasVerifiedBadge then
						error(
							if host.copies[o]
								then "setHasVerifiedBadge can only be called by the backend server"
								else "The current thread cannot set 'Player's Verified Badge Status' (lacking capability WritePlayer)",
							0
						)
					end
					return v
				end,
			},
			CameraSubject = {
				Camera = function(_, v)
					return if is(v, "Humanoid") or is(v, "PVInstance") or is(v, "Accoutrement") then v else nil
				end,
			},
			SideChain = {
				CompressorSoundEffect = function(_, v)
					return if is(v, "Sound") or is(v, "SoundGroup") then v else nil, true
				end,
			},
			PlayerToHideFrom = {
				BillboardGui = function(_, v)
					return if is(v, "Player") then v else error("HideFromPlayer can only be of type Player", 0)
				end,
			},
			CustomPhysicalProperties = {
				Instance = function(_, v)
					return if rawequal(v, host.unsetPhysical) then nil else v, true
				end,
			},
			-- Studio has these switched off, or kept only for old scripts.
			ProjectionType = {
				Camera = function()
					return nil
				end,
			},
			OrthographicMode = {
				Camera = function()
					return nil
				end,
			},
			FormFactor = {
				BasePart = function()
					return nil
				end,
			},
			CollisionGroup = {
				-- No name changes nothing.
				BasePart = function(_, v)
					return if v == "" then nil else v
				end,
			},
			FlipbookIncompatible = {
				ParticleEmitter = function()
					return nil
				end,
			},
			Color = {
				BasePart = function(_, v)
					local r, g, b = pack(v.R), pack(v.G), pack(v.B)
					if r <= 255 and g <= 255 and b <= 255 then
						return Color3.fromRGB(r, g, b)
					end
					local all = bit32.bor(r, bit32.lshift(g, 8), bit32.lshift(b, 16))
					return Color3.fromRGB(all % 256, bit32.extract(all, 8, 8), bit32.extract(all, 16, 8))
				end,
			},
			IconTint = {
				Folder = function(_, v)
					return Color3.fromRGB(tint(v.R), tint(v.G), tint(v.B))
				end,
			},
			CanvasPosition = {
				ScrollingFrame = function(o, v)
					if host.pulled[o] then
						return v
					end
					local most = host.canvasLimit(o)
					local function hold(x, hi)
						return if x == x then math.clamp(x, 0, hi) else 0
					end
					return Vector2.new(hold(v.X, most.X), hold(v.Y, most.Y))
				end,
			},
			CursorPosition = { TextBox = caret },
			SelectionStart = { TextBox = caret },
			AspectRatio = {
				UIAspectRatioConstraint = function(_, v)
					if v <= 0 then
						error("UIAspectRatioConstraint.AspectRatio set to a non-positive value. Value must be a positive.", 0)
					end
					return v
				end,
			},
			FillDirectionMaxCells = {
				UIGridLayout = function(_, v)
					v = convert("int//", v)
					if v < 0 then
						error("UIGridLayout.FillDirectionMaxCells must be set to a non-negative number", 0)
					end
					return v
				end,
			},
			MaxItems = {
				Debris = function(_, v)
					v = convert("int//", v)
					if v < 0 then
						error("DebrisService MaxItems must be greater than 0", 0)
					end
					return v
				end,
			},
			UpDirection = { ControllerManager = direction },
			FacingDirection = { ControllerManager = direction },
			MovingDirection = {
				ControllerManager = function(o, v)
					return if v == Vector3.zero then v else direction(o, v)
				end,
			},
			HitNormal = { ControllerPartSensor = direction },
			LineDirection = {
				LinearVelocity = function(o, v)
					return direction(o, v) and twice(v)
				end,
			},
			-- The second tangent stays square to the first.
			PrimaryTangentAxis = {
				LinearVelocity = function(o, v)
					local x = direction(o, v)
					if x then
						local y = raw(o, "SecondaryTangentAxis")
						y = if x:Cross(y).Magnitude < 1e-6 then -raw(o, "PrimaryTangentAxis") else y
						host.rawSet(o, "SecondaryTangentAxis", host.math.square(x, y))
						if host.replicate then
							host.replicate(o, "SecondaryTangentAxis")
						end
					end
					return x
				end,
			},
			SecondaryTangentAxis = {
				LinearVelocity = function(o, v)
					local x = raw(o, "PrimaryTangentAxis")
					return direction(o, v - v:Dot(x) * x) and host.math.square(x, v * (1 / v.Magnitude))
				end,
			},
			LightDirection = {
				ViewportFrame = function(_, v)
					return if v == Vector3.zero then -Vector3.one else v
				end,
			},
		}
		-- These name body parts and take no other.
		for _, name in { "LeftLeg", "RightLeg", "Torso" } do
			FILTERS[name] = {
				Humanoid = function()
					return nil
				end,
			}
		end
	end
	local function wired(_, v)
		return if host.member(raw(v, "ClassName"), "GetConnectedWires") then v else nil, true
	end
	FILTERS.SourceInstance, FILTERS.TargetInstance = { Wire = wired }, { Wire = wired }
	local TAKES = {
		SourceLocaleId = "string",
		Type = "EnumItem",
		ProjectionType = "EnumItem",
		OrthographicMode = "EnumItem",
		FormFactor = "EnumItem",
		CustomPhysicalProperties = "PhysicalProperties",
		LeftLeg = "Instance",
		RightLeg = "Instance",
		Torso = "Instance",
		CameraSubject = "Instance",
		Name = "string",
		DisplayName = "string",
		UserId = "number",
		HasVerifiedBadge = "boolean",
		SideChain = "Instance",
		PlayerToHideFrom = "Instance",
		SourceInstance = "Instance",
		TargetInstance = "Instance",
		CollisionGroup = "string",
		FlipbookIncompatible = "string",
		Color = "Color3",
		IconTint = "Color3",
		CanvasPosition = "Vector2",
		CursorPosition = "number",
		SelectionStart = "number",
		AspectRatio = "number",
		FillDirectionMaxCells = "number",
		MaxItems = "number",
	}
	local function gone(o)
		return host.isDestroyed(o)
	end
	local function size(o, v)
		if (v - v) ~= Vector3.zero then
			return nil
		elseif is(o, "TrussPart") then
			-- Only its longest side counts, the first of equal ones: a truss is 2 studs across.
			local n = math.clamp(math.max(v.X, v.Y, v.Z), 2, 2048)
			if v.X >= v.Y and v.X >= v.Z then
				return Vector3.new(n, 2, 2)
			end
			return if v.Y >= v.Z then Vector3.new(2, n, 2) else Vector3.new(2, 2, n)
		elseif math.min(v.X, v.Y, v.Z) < 0.001 or math.max(v.X, v.Y, v.Z) > 2048 then
			return Vector3.new(math.clamp(v.X, 0.001, 2048), math.clamp(v.Y, 0.001, 2048), math.clamp(v.Z, 0.001, 2048))
		end
		return v
	end
	---- Method arguments, from the engine's own parameter lists
	-- What Studio calls a value it cannot cast.
	local CASTS = {
		boolean = "bool",
		number = "double",
		["function"] = "Function",
		CFrame = "CoordinateFrame",
		RBXScriptSignal = "EventInstance",
		Enum = "null",
	}
	local function castName(v)
		local kind = env.typeof(v)
		if kind == "EnumItem" then
			return (string.gsub(tostring(v.EnumType), "^Enum%.", ""))
		elseif kind == "table" then
			return if next(v) ~= nil and rawlen(v) == 0 then "Dictionary" else "Array"
		end
		return CASTS[kind] or kind
	end
	-- Datatype parameters by engine name, with the type a script passes.
	local DATATYPES = { CoordinateFrame = "CFrame", Region3Int16 = "Region3int16", Vector3Int16 = "Vector3int16" }
	for _, name in
		{
			"Vector3",
			"Vector2",
			"Color3",
			"UDim2",
			"Ray",
			"Region3",
			"NumberRange",
			"RaycastParams",
			"OverlapParams",
			"TweenInfo",
			"FloatCurveKey",
			"RotationCurveKey",
			"Path2DControlPoint",
			"Font",
		}
	do
		DATATYPES[name] = name
	end
	local function stringOf(v)
		local kind = rawtypeof(v)
		if kind == "number" then
			return if v ~= v then "NAN" else string.format("%.17g", v)
		elseif kind == "Instance" then
			return kind
		elseif kind == "EnumItem" then
			return v.Name
		elseif kind == "table" then
			return "{}"
		end
		return tostring(v)
	end
	local function numberOf(v)
		local kind = rawtype(v)
		return if kind == "number" then v elseif kind == "boolean" then (if v then 1 else 0) elseif kind == "string" then tonumber(v) else nil
	end
	local function whole(v)
		local n = numberOf(v)
		if n and math.abs(n) < 2 ^ 53 then
			return if n < 0 then math.ceil(n - 0.5) else math.floor(n + 0.5)
		end
		return n
	end
	-- A User or Player can stand for a user ID.
	local function userOf(v)
		return if rawtypeof(v) == "User" or (rawtypeof(v) == "Instance" and is(v, "Player")) then v else whole(v)
	end
	local function isTable(v)
		return if rawtype(v) == "table" and env.typeof(v) == "table" then v else nil
	end
	-- For each engine type, how a value converts (nil when it does not) and the name
	-- the refusal gives the type, the engine's own unless listed.
	local READERS = {
		string = stringOf,
		bool = function(v)
			return if rawtype(v) == "boolean" then v elseif rawtype(v) == "number" then v ~= 0 else nil
		end,
		int = whole,
		int64 = userOf,
		float = numberOf,
		double = numberOf,
		User = userOf,
		ContentId = function(v)
			return if rawtype(v) == "string" or rawtypeof(v) == "Content" then v else nil
		end,
		WeakFunctionRef = function(v)
			return if rawtype(v) == "function" then v else nil
		end,
		ValueTable = isTable,
		ValueArray = isTable,
		Instances = isTable,
		Buffer = function(v)
			return if rawtype(v) == "buffer" then v else nil
		end,
	}
	local NAMES = { Buffer = "buffer", WeakFunctionRef = "Function", ValueTable = "Dictionary", ValueArray = "Array", Instances = "Objects" }
	local PLAIN = {
		string = "string",
		bool = "boolean",
		float = "number",
		double = "number",
		Instance = "Instance",
		WeakFunctionRef = "function",
	}
	-- Old enums whose methods take any other string as an item too.
	local UNNAMED = { HumanoidStateType = "None", Status = "Poison", Button = "Jump" }
	local function enumItem(enum, v)
		local kind = rawtypeof(v)
		if kind == "EnumItem" then
			return if v.EnumType == Enum[enum] then v else nil
		elseif kind == "number" then
			return Enum[enum]:FromValue(math.floor(v))
		elseif kind == "string" then
			return Enum[enum]:FromName(v) or (UNNAMED[enum] and Enum[enum]:FromName(UNNAMED[enum]))
		end
		return nil
	end
	-- EncodingService calls a value of another type missing, and ReflectionService counts
	-- itself as the first argument.
	local function convertArgument(spec, i, passed, v)
		local engine = spec.engine
		local object = engine == "Instance" or engine == "Object"
		if v == nil then
			-- An instance can be nil, but not left out.
			if spec.optional or (object and passed and not spec.class) then
				return nil
			end
			if engine == "Instances" and passed then
				error("Expected table argument, got nil", 0)
			end
			error(`Argument {i + (spec.offset or 0)} missing or nil`, 0)
		elseif engine == "Variant" then
			return v
		elseif object then
			if rawtypeof(v) ~= "Instance" then
				error("Unable to cast value to Object", 0)
			elseif spec.class and not is(v, spec.class) then
				error(`Argument {i} is invalid: expected '{spec.class}' instance type`, 0)
			end
			return v
		end
		local value
		if engine == "Enum" then
			value = enumItem(spec.enum, v)
		elseif READERS[engine] then
			value = READERS[engine](v)
		elseif rawtypeof(v) == DATATYPES[engine] then
			value = v
		elseif engine == "TweenInfo" and rawtype(v) == "string" then
			-- Studio reads any string as the default TweenInfo.
			value = TweenInfo.new()
		end
		if value ~= nil then
			return value
		elseif spec.silent then
			error(`Argument {i} missing or nil`, 0)
		elseif engine == "Instances" then
			error(if spec.casts then "Unable to cast value to Objects" else `Expected table argument, got {env.type(v)}`, 0)
		end
		error(`Unable to cast {castName(v)} to {if engine == "Enum" then spec.enum else NAMES[engine] or engine}`, 0)
	end
	-- Variants, tuples and types only Roblox makes pass as they are.
	-- These want a value for theirs.
	local VARIANTS = { ApplyJointVelocities = true, Fire = true, InsertKeyValue = true, SetEntries = true, SetField = true, SmoothDamp = true }
	-- These take anything for a table, which then counts as none.
	local LOOSE = {
		Error = true,
		Info = true,
		Log = true,
		Output = true,
		Warn = true,
		SetAngleAttenuation = true,
		SetDistanceAttenuation = true,
	}
	local function known(spec, k)
		return spec.engine == "Enum"
			or spec.engine == "Instance"
			or spec.engine == "Object"
			or (spec.engine == "Variant" and VARIANTS[k] and not spec.optional)
			or READERS[spec.engine] ~= nil
			or DATATYPES[spec.engine] ~= nil
	end
	local function checkArguments(k, fn, specs)
		local count, checks = #specs, {}
		-- The type each of the first arguments passes with as it is, true for any.
		local plain = {}
		for i, spec in specs do
			-- WaitForChild ignores a timeout that is no number.
			checks[i] = known(spec, k) and not (LOOSE[k] and spec.engine == "ValueTable") and not (k == "WaitForChild" and i == 2) and spec
			plain[i] = if checks[i] then PLAIN[spec.engine] or DATATYPES[spec.engine] or false else true
		end
		local function checked(o, ...)
			if rawtypeof(o) ~= "Instance" then
				error(`Expected ':' not '.' calling member function {k}`, 0)
			end
			local passed = select("#", ...)
			local args = { ... }
			for i = 1, count do
				local spec = checks[i]
				if spec then
					args[i] = convertArgument(spec, i, i <= passed, args[i])
				end
			end
			return fn(o, table.unpack(args, 1, passed))
		end
		host.forwarders[checked] = true
		if count > 3 or plain[1] == false then
			return checked
		end
		-- Most calls pass the right types, and need no conversion. The simulator's own
		-- calls come through here too, so this stays cheap.
		local one, two, three = plain[1], plain[2], plain[3]
		if one == "string" and count == 1 then
			return function(o, ...)
				if type((...)) == "string" then
					return fn(o, ...)
				end
				return checked(o, ...)
			end
		elseif one == "string" and two == "boolean" and count == 2 and specs[2].optional then
			return function(o, ...)
				local a, b = ...
				if type(a) == "string" and (b == nil or b == true or b == false) then
					return fn(o, ...)
				end
				return checked(o, ...)
			end
		end
		local freeOne = specs[1].optional
		local freeTwo, freeThree = count > 1 and specs[2].optional, count > 2 and specs[3].optional
		return function(o, ...)
			local a, b, c = ...
			if
				(one == true or typeof(a) == one or (a == nil and freeOne and typeof(o) == "Instance"))
				and (count < 2 or two == true or (b == nil and freeTwo) or typeof(b) == two)
				and (count < 3 or three == true or (c == nil and freeThree) or typeof(c) == three)
			then
				return fn(o, ...)
			end
			return checked(o, ...)
		end
	end
	-- Instances that only go in some others.
	local function meshOnly(p)
		return raw(p, "ClassName") == "MeshPart"
	end
	local wrap = { why = "BaseWrap must be parented to a MeshPart.", fits = meshOnly }
	FITS.WrapTarget, FITS.WrapLayer, FITS.WrapDeformer = wrap, wrap, wrap
	FITS.SurfaceAppearance = {
		why = "SurfaceAppearance can only be parented to MeshParts.",
		fits = function(p)
			return meshOnly(p) or not p:IsA("BasePart")
		end,
	}
	FITS.Bone = {
		why = "Bones must be parented to a BasePart or another Bone.",
		fits = function(p)
			return p:IsA("BasePart") or raw(p, "ClassName") == "Bone"
		end,
	}
	FITS.Animator = {
		why = "Animator has to be placed under Humanoid or AnimationController!",
		fits = function(p)
			return raw(p, "ClassName") == "Humanoid" or raw(p, "ClassName") == "AnimationController"
		end,
	}
	-- CollectionService's tag methods are also the ones every Instance has: with no
	-- Instance first, or with nothing after it, they act on the service's own tags.
	local OWN_TAGS = {}
	for k, tagged in { AddTag = true, RemoveTag = true, HasTag = true, GetTags = false } do
		OWN_TAGS[k] = function(method, own)
			local function call(cs, ...)
				local a, b = ...
				if select("#", ...) == 0 or (a ~= nil and (rawtypeof(a) ~= "Instance" or (tagged and b == nil))) then
					return own(cs, ...)
				elseif a == nil and (not tagged or b ~= nil) then
					if k == "GetTags" then
						return {}
					elseif k == "HasTag" then
						return false
					end
					return
				end
				return method(cs, ...)
			end
			host.forwarders[call] = true
			return call
		end
	end
	-- The form of each method that checks its arguments, by name and function, or the
	-- function itself when it takes none. A refusal in a parallel phase is a new
	-- function each time, so the list for a name stops growing.
	-- Methods that check their arguments themselves are listed in host.ownChecks.
	host.ownChecks = host.ownChecks or {}
	host.ownArguments = host.ownArguments or {}
	local checkedMethods, sizes = {}, {}
	local function checkedMethod(o, k, fn)
		local class = raw(o, "ClassName")
		local specs = if host.ownChecks[fn] or host.ownArguments[`{class}.{k}`] then nil else host.parameters(class, k)
		for _, spec in specs or {} do
			-- The one class whose methods check it before anything else.
			spec.class = if spec.class == "HumanoidDescription" and class ~= "AvatarEditorService" then spec.class else nil
			spec.silent = class == "EncodingService" and spec.engine == "Buffer"
			spec.casts = class == "TeleportService" and k ~= "TeleportToPrivateServer"
			spec.offset = if class == "ReflectionService" or class == "LogService" then 1 else 0
		end
		local checked = fn
		if specs and #specs > 0 then
			checked = checkArguments(k, fn, specs)
		elseif debug.info(fn, "s") ~= "[C]" and not host.ownArguments[`{class}.{k}`] then
			function checked(o, ...)
				local kind = rawtype(o)
				if kind ~= "userdata" and kind ~= "table" then
					error(`Expected ':' not '.' calling member function {k}`, 0)
				end
				return fn(o, ...)
			end
		end
		if k == "QueryDescendants" then
			-- Its own check counts the object as the first argument.
			function checked(o, ...)
				local query = ...
				if select("#", ...) == 0 then
					error("missing argument #2 to 'QueryDescendants' (string expected)", 0)
				elseif type(query) == "number" then
					query = tostring(query)
				elseif type(query) ~= "string" then
					error(`invalid argument #2 to 'QueryDescendants' (string expected, got {env.typeof(query)})`, 0)
				end
				-- What the library's parser refuses is read by Studio's rules.
				local ok, found = pcall(fn, o, query)
				return if ok then found else host.selected(o, query)
			end
		elseif class == "CollectionService" and OWN_TAGS[k] then
			host.plain = host.plain or Instance.new("Folder")
			checked = OWN_TAGS[k](checked, host.plain[k])
		end
		local size = sizes[k] or 0
		if size < 256 then
			sizes[k] = size + 1
			checkedMethods[k] = checkedMethods[k] or {}
			checkedMethods[k][fn] = checked
			if checked ~= fn then
				host.forwarders[checked] = true
			end
		end
		return checked
	end
	host.checkedMethod = checkedMethod
	local descendants = host.descendants
	local function gameName(o)
		return raw(o, "Name")
	end
	-- An object outside the tree has nothing above its topmost parent, though the library's own
	-- root of a document answers these lookups.
	-- What takes the place of the library's own methods.
	local INSTEAD = host.instead or {}
	local UPWARD = { FindFirstAncestor = true, FindFirstAncestorOfClass = true, FindFirstAncestorWhichIsA = true }
	local function upward(native)
		return function(o, what)
			local found = native(o, what)
			local class = found and raw(found, "ClassName")
			if class == "DataModel" or class == "ROOT" then
				local top = o
				while true do
					local above = raw(top, "Parent")
					if above == nil then
						break
					end
					top = above
				end
				return if top == found then found else nil
			end
			return found
		end
	end
	-- Events that only a client's scripts can listen to, on the server.
	local CLIENT_EVENTS = {}
	for _, k in { "RenderStepped", "DeviceAccelerationChanged", "DeviceGravityChanged", "DeviceRotationChanged" } do
		CLIENT_EVENTS[k] = `{k} event can only be used from local scripts`
	end
	CLIENT_EVENTS.PromptBulkPurchaseFinished = "MarketplaceService.PromptBulkPurchaseFinished can only be subscribed to from a local script"
	local clientEvents = {}
	local function clientEvent(o, k)
		if not CLIENT_EVENTS[k] or host.contextOf(o) then
			return nil
		elseif not clientEvents[k] then
			local s = signal()
			s.name = k
			s.shut = function()
				return CLIENT_EVENTS[k]
			end
			clientEvents[k] = s
		end
		return clientEvents[k]
	end
	local SHUT_TO_SCRIPTS = host.restrictedNames()
	for k in CLIENT_EVENTS do
		SHUT_TO_SCRIPTS[k] = true
	end
	-- Whether scripts may read a member of a class as freely as the simulator does.
	function host.openRead(o, k)
		local class = classOf(o)
		if SHUT_TO_SCRIPTS[k] or class == "UserGameSettings" then
			return false
		elseif HIDDEN[k] then
			local kind, _, readable = host.member(class, k)
			if kind == "P" and not readable then
				return false
			end
		end
		return not LOCKED[k] or (host.lacking(class, k)) == nil
	end
	host.wrapIndex(game, function(index)
		return function(o, k)
			if k == "GetDescendants" then
				return descendants
			elseif k == "GetFullName" and raw(o, "ClassName") == "DataModel" then
				return gameName
			elseif k == "IsDescendantOf" or k == "isDescendantOf" then
				return descendantOf
			elseif k == "IsAncestorOf" then
				return ancestorOf
			elseif k == "IsA" and OBJECTS[raw(o, "ClassName")] then
				return objectIsA
			elseif HIDDEN[k] and hidden(o, k) then
				return recover(index, o, k, "is not a valid member of")
			elseif LOCKED[k] then
				locked(o, k)
			elseif SHUT_TO_SCRIPTS[k] and scripted(3) then
				local stand = refusal(o, k) or clientEvent(o, k)
				if stand then
					return stand
				end
			end
			local ok, v = rawpcall(index, o, k)
			if ok then
				if type(v) == "function" then
					v = INSTEAD[k] or v
					local up = UPWARD[k]
					if up then
						if up == true then
							up = upward(v)
							UPWARD[k] = up
						end
						v = up
					end
					local list = checkedMethods[k]
					return list and list[v] or checkedMethod(o, k, v)
				elseif v == nil and k == "workspace" then
					return index(o, "Workspace")
				elseif v == nil and string.match(k, "^%l") then
					local current = twin(o, k)
					return if current then index(o, current) else nil
				end
				return v
			end
			return recover(index, o, k, v)
		end
	end)
	-- Each class cleans up a CFrame its own way as it takes it in.
	local STORED = {
		CFrame = { BasePart = "part", Attachment = "axes", Camera = "camera" },
		Position = { BasePart = "part" },
		Grip = { Tool = "grip" },
		C0 = { JointInstance = "joint" },
		C1 = { JointInstance = "joint" },
		Transform = { Motor6D = "quaternion", Bone = "pose", AnimationConstraint = "spin" },
	}
	local rules = {}
	local function storage(o, k)
		local known = rules[k]
		if not known then
			known = {}
			rules[k] = known
		end
		local class = raw(o, "ClassName")
		local rule = known[class]
		if rule == nil then
			rule = false
			for base, name in STORED[k] do
				if is(o, base) then
					rule = name
				end
			end
			known[class] = rule
		end
		return rule
	end
	-- Strings that Studio cuts to a length.
	local LONGEST = {
		Name = { 100, "Instance" },
		CollisionGroup = { 100, "BasePart" },
		UserDialog = { 48, "DialogChoice" },
		ToolTip = { 16384, "Tool" },
	}
	-- These end at a zero byte.
	local ENDED = { Name = true, Value = true }
	-- A client's scripts cannot write these of its player, which the server's do, nor
	-- the user's own choices in the menu.
	for class, keys in
		{
			Player = {
				DevCameraOcclusionMode = "EnumItem",
				DevComputerCameraMode = "EnumItem",
				DevComputerMovementMode = "EnumItem",
				DevEnableMouseLock = "boolean",
				DevTouchCameraMode = "EnumItem",
				DevTouchMovementMode = "EnumItem",
			},
			UserGameSettings = {
				ComputerCameraMovementMode = "EnumItem",
				ComputerMovementMode = "EnumItem",
				ControlMode = "EnumItem",
				GamepadCameraSensitivity = "number",
				MouseSensitivity = "number",
				SavedQualityLevel = "EnumItem",
				TouchCameraMovementMode = "EnumItem",
				TouchMovementMode = "EnumItem",
			},
		}
	do
		for key, kind in keys do
			TAKES[key] = kind
			FILTERS[key] = FILTERS[key] or {}
			FILTERS[key][class] = function(o, v)
				if scripted(3) and (class ~= "Player" or host.copies[o]) then
					if class == "Player" then
						local named = if key == "DevEnableMouseLock" then "DevEnableMouseLockOption" else key
						host.logError(host.running() and host.running().game or game, `Insufficent permissions to set {named}`)
					end
					error("std::exception", 0)
				end
				return v
			end
		end
	end
	host.wrapIndex(game, function(newindex)
		return function(o, k, v)
			local kind, spelled = rawtype(v), k
			local first = rawtype(k) == "string" and string.byte(k)
			if first and first >= 97 and first <= 122 then
				-- These older names only read.
				if (k == "size" and not is(o, "Fire") or k == "value" or k == "shape" or k == "style") and OLD[k] then
					missing(o, k)
				end
				k = twin(o, k) or missing(o, k)
			end
			if HIDDEN[k] and hidden(o, k) then
				missing(o, k)
			end
			local shut = LOCKED[k] and locked(o, k, true, spelled)
			if k ~= "Parent" and rawtype(k) == "string" then
				-- A value of another type becomes one that the property takes, or fails
				-- before anything else is looked at.
				local rule = taken(o, k)
				local got = rule and rawtypeof(v)
				if
					rule
					and (
						if got == rule.want
							then rule.enum and v.EnumType ~= rule.enum
							else not (v == nil and rule.empty)
					)
				then
					local value = convert(rule.ty, v)
					local old = rule.gone
					if old and value == nil and tonumber(v) then
						local n = convert("int", tonumber(v))
						value = if n >= old[1] and n <= old[2] then rule.enum[old[3]] else nil
					end
					if value == nil then
						refuse(rule.ty, spelled, v)
					end
					v = value
					kind = rawtype(v)
				elseif got == "Instance" and rule and rule.holds and not is(v, rule.holds) then
					error(`Expected {rule.holds} got {raw(v, "ClassName")} for {rule.class}.{spelled}.`, 0)
				end
			end
			if shut then
				error(`Unable to assign property {spelled}. Property is read only`, 0)
			end
			local filters = FILTERS[k]
			if filters and rawtypeof(v) == (TAKES[k] or "Vector3") then
				for class, filter in filters do
					if is(o, class) then
						local clears
						v, clears = filter(o, v)
						if v == nil and not clears then
							return
						end
					end
				end
			end
			if k == "Parent" then
				local class = classOf(o)
				if class == "InputObject" and v ~= nil then
					error("Cannot change Parent of type InputObject", 0)
				elseif class == "DataModel" and rawtypeof(v) == "Instance" then
					error(`The Parent property of Game is locked, current parent: NULL, new parent {raw(v, "Name")}`, 0)
				elseif
					(class == "Terrain" or class == "PlayerGui")
					and raw(o, "Parent")
					and v ~= raw(o, "Parent")
					and not host.dying[o]
					and not host.replicating
					and scripted(3)
				then
					error(`Cannot change Parent of type {class}`, 0)
				elseif class == "Player" and v ~= nil and raw(o, "Parent") and v ~= raw(o, "Parent") and scripted(3) then
					error("Parent of Player can not be changed", 0)
				end
				local fits = v ~= nil and rawtypeof(v) == "Instance" and FITS[class]
				if fits and not host.dying[o] and not host.replicating and not fits.fits(v) then
					error(fits.why, 0)
				end
				if class == "Status" and raw(o, "Parent") and v ~= raw(o, "Parent") and not host.dying[o] and not host.replicating and (v == nil or rawtypeof(v) == "Instance") then
					error("Cannot change Parent of type Status", 0)
				end
				if class == "TouchTransmitter" and raw(o, "Parent") and not host.dying[o] and not host.replicating and (v == nil or rawtypeof(v) == "Instance") then
					error("Cannot change Parent of type TouchTransmitter", 0)
				end
				if (v == nil or rawtypeof(v) == "Instance") and (host.locked(o) or class == "Dragger") and v ~= raw(o, "Parent") then
					error(
						`The Parent property of {o.Name} is locked, current parent: {if o.Parent then o.Parent.Name else "NULL"}, new parent {if v then v.Name else "NULL"}`,
						0
					)
				end
				if v ~= nil then
					if rawtypeof(v) ~= "Instance" then
						error(`invalid argument #3 (Instance expected, got {env.typeof(v)})`, 2)
					elseif v == o then
						error(`Attempt to set {raw(o, "Name")} as its own parent`, 0)
					elseif gone(o) then
						error(
							`The Parent property of {o.Name} is locked, current parent: NULL, new parent {v.Name}`,
							0
						)
					end
					local ok, under = true, false
					if host.holdsAny(o) then
						ok, under = rawpcall(raw(o, "IsAncestorOf"), o, v)
					end
					if ok and under then
						error(`Attempt to set parent of {where(o)} to {where(v)} would result in circular reference`, 0)
					end
				end
			elseif kind == "number" then
				if LIMITS[k] and not host.unlimited then
					local rule = limitOf(o, k)
					if rule then
						v = limited(rule, v)
						if not v then
							return
						end
					end
				end
				if v ~= v or v > INT or v < -INT - 1 then
					local member, ty = host.member(raw(o, "ClassName"), k)
					if member == "P" and string.sub(ty, 1, 4) == "int/" then
						v = convert("int", v)
					end
				end
			elseif kind == "string" then
				if #v > 48 then
					if #v >= 200000 and host.member(raw(o, "ClassName"), k) == "P" then
						error(
							`Unable to assign property {spelled}. Provided string length ({#v}) is greater than or equal to max length (200000)`,
							0
						)
					end
					local most = LONGEST[k]
					if most and #v > most[1] and is(o, most[2]) then
						v = string.sub(v, 1, most[1])
					end
				end
				if ENDED[k] and string.find(v, "\0", 1, true) then
					v = string.match(v, "^[^%z]*")
				end
			elseif STORED[k] and (rawtypeof(v) == "CFrame" or k == "Position") then
				local rule = storage(o, k)
				if rule and rawtypeof(v) == "CFrame" then
					v = host.math.stored(rule, v)
					if not v then
						return
					end
				elseif rule == "part" and rawtypeof(v) == "Vector3" and (v - v) ~= Vector3.zero then
					k, v = "CFrame", CFrame.new(0, -1e6, 0)
				end
			elseif k == "Size" and rawtypeof(v) == "Vector3" and is(o, "BasePart") then
				v = size(o, v)
				if not v then
					return
				end
			elseif LIMITS[k] and PARTS[rawtypeof(v)] then
				local rule = limitOf(o, k)
				if rule and rule.engine == rawtypeof(v) then
					v = PARTS[rule.engine](rule, v)
					if not v then
						return
					end
				end
			end
			local ok, err = rawpcall(newindex, o, k, v)
			if not ok then
				recoverWrite(newindex, o, k, v, err, spelled)
			end
		end
	end, "__newindex")
	-- Raises for a name that is no property a script can read.
	function host.checkProperty(o, k)
		if k == nil then
			error("Argument 1 missing or nil", 0)
		end
		k = tostring(k)
		local kind = host.member(raw(o, "ClassName"), k)
		if kind == "P" then
			if HIDDEN[k] and hidden(o, k, 1) then
				error(`{k} is not a scriptable property.`, 0)
			elseif k ~= "Name" and twin(o, k) and string.match(k, "^%l") then
				error(`{k} is not a scriptable property.`, 0)
			end
		elseif not (kind == nil and host.isProperty(raw(o, "ClassName"), k)) and not (k == "Name" or k == "Parent") then
			error(`{k} is not a valid property name.`, 0)
		end
	end

	-- Remove, long deprecated, takes an instance and all under it out of the tree.
	host.method("Instance", "Remove", function(o)
		o.Parent = nil
		for _, child in o:GetChildren() do
			child:Remove()
		end
	end)

	---- Creating instances
	local create = env.Instance.new
	local function new(...)
		local class, parent = ...
		if select("#", ...) == 0 then
			error("missing argument #1 to 'new' (string expected)", 2)
		elseif rawtype(class) ~= "string" and rawtype(class) ~= "number" then
			error(`invalid argument #1 to 'new' (string expected, got {env.typeof(class)})`, 2)
		end
		class = tostring(class)
		local allowed, lacking = host.creatable(class)
		if lacking then
			error(`The current thread cannot create '{class}' (lacking capability {lacking})`, 0)
		elseif not allowed then
			error(`Unable to create an Instance of type "{class}"`, 0)
		elseif parent ~= nil and rawtypeof(parent) ~= "Instance" then
			error(`invalid argument #2 to 'new' (Instance expected, got {env.typeof(parent)})`, 2)
		end
		local name = host.startNames[class]
		if not name then
			local o = create(class, parent)
			if host.made then
				host.made(o)
			end
			return o
		end
		local o = create(class)
		if host.made then
			host.made(o)
		end
		o.Name = name
		if parent ~= nil then
			o.Parent = parent
		end
		return o
	end
	local members = table.clone(env.Instance)
	members.new = new
	env.Instance = table.freeze(setmetatable(members, nil))
	-- For tests: any class, such as the PlayerGui Roblox makes for a player.
	host.create = create
	function env.headless.create(class, parent)
		return create(class, parent)
	end

	host.castName, host.castNumber, host.castWhole = castName, numberOf, whole
	host.datatypeRules(host, env)

	---- Services
	host.method("HttpService", "JSONEncode", function(_, ...)
		if select("#", ...) == 0 then
			error("Argument 1 missing or nil", 0)
		end
		return host.toJSON((...))
	end)
	host.method("HttpService", "JSONDecode", function(_, text)
		if text == nil then
			error("Argument 1 missing or nil", 0)
		elseif rawtype(text) == "table" then
			-- Roblox writes a table out and reads it back.
			text = host.toJSON(text)
		elseif rawtype(text) ~= "string" then
			text = tostring(text)
		end
		return host.fromJSON(text)
	end)
end
