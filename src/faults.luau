-- What Roblox answers when a script gets something wrong: the messages of failed
-- property, member, method and datatype accesses, the values properties convert to
-- their type, and what pcall hands back. The instance library underneath raises
-- error objects with its own wording; game code only ever sees Roblox's strings.
-- Messages and conversions follow a Studio probe on 2026-12-22.
return function(host, env, phases)
	local rawpcall, rawtypeof, rawtype = pcall, typeof, type
	local raw = host.rawGet
	local INT = 2147483647

	---- Translating what the libraries raise
	local TYPES = { integer = "number", String = "string", bool = "bool", CFrame = "CoordinateFrame" }
	local ENGINE = {
		"^The current thread cannot ",
		"^Unable to cast ",
		"^Unable to assign property ",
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
		if class == "Vector3" then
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
	function env.pcall(...)
		return finish(rawpcall(...))
	end
	function env.xpcall(fn, handler, ...)
		if rawtype(handler) ~= "function" then
			return xpcall(fn, handler, ...)
		end
		return xpcall(fn, function(err)
			return handler(translate(err))
		end, ...)
	end
	local threads = table.clone(coroutine)
	function threads.resume(...)
		return finish(coroutine.resume(...))
	end
	env.coroutine = table.freeze(threads)

	---- Signals and connections, which are tables here
	local KINDS = { [phases.Signal] = "RBXScriptSignal", [phases.Connection] = "RBXScriptConnection", [phases.Random] = "Random", [phases.RaycastResult] = "RaycastResult" }
	local OBJECTS = host.plainObjects()
	function host.typeName(v)
		return env.typeof(v)
	end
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
		local v = ...
		local kind = rawtype(...)
		if kind == "userdata" and rawtypeof(v) == "Vector3" then
			return "vector"
		end
		return if kind == "table" and KINDS[getmetatable(v)] then "userdata" else kind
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
		players = "GetPlayers",
		playerFromCharacter = "GetPlayerFromCharacter",
		service = "GetService",
		lastForce = "GetLastForce",
		CoordinateFrame = "CFrame",
	}
	local READS = {
		WorldRotation = function(o)
			return o.WorldOrientation
		end,
		BackgroundColor = function(o)
			return host.brickColor(o.BackgroundColor3)
		end,
		BorderColor = function(o)
			return host.brickColor(o.BorderColor3)
		end,
	}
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
					return index(o, if k == "name" then "Name" else "Parent")
				elseif READS[k] and host.member(raw(o, "ClassName"), k) then
					return READS[k](o)
				end
				local current = twin(o, k)
				if current then
					return index(o, current)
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
				return Enum[enum]:FromValue(math.floor(number))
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
			if got == "number" then
				error(`Unable to assign property {k}. Invalid value {v} for enum {enum}`, 0)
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
	-- Whether an error is the library refusing a value's type.
	local function mistyped(text)
		return string.find(text, "Failed to convert from", 1, true)
			or string.find(text, "error converting Lua", 1, true)
			or string.find(text, "expected Enum.", 1, true)
			or string.find(text, "Unable to assign property .* expected, got")
			or string.find(text, "Invalid value .* for enum")
	end
	local function recoverWrite(newindex, o, k, v, err)
		if rawtype(k) ~= "string" then
			error(`invalid argument #2 (string expected, got {env.typeof(k)})`, 3)
		end
		local text = tostring(err)
		if k == "ClassName" or string.find(text, "read-only", 1, true) and not string.find(text, "Unable", 1, true) then
			error(`Unable to assign property {k}. Property is read only`, 0)
		elseif string.find(text, "is not a valid member of", 1, true) then
			missing(o, k)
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
	local LIMITS = {
		WalkSpeed = { Humanoid = { 0 } },
		JumpPower = { Humanoid = { 0, 1000 } },
		JumpHeight = { Humanoid = { 0 } },
		MaxHealth = { Humanoid = { 0 } },
		MaxSlopeAngle = { Humanoid = { 0, 89.9 } },
		NameDisplayDistance = { Humanoid = { 0 } },
		HealthDisplayDistance = { Humanoid = { 0 } },
		Brightness = { Light = { 0 }, Beam = { 0, 10000 } },
		Range = { PointLight = { 0, 120 }, SpotLight = { 0, 120 }, SurfaceLight = { 0, 120 } },
		Angle = { SpotLight = { 0, 180 }, SurfaceLight = { 0, 180 } },
		Volume = { Sound = { 0, 10 }, SoundGroup = { 0, 10 } },
		PlaybackSpeed = { Sound = { 0, 20 } },
		RollOffMaxDistance = { Sound = { 0 } },
		RollOffMinDistance = { Sound = { 0 } },
		Heat = { Fire = { -25, 25 } },
		Size = { Fire = { 2, 30 }, Smoke = { 0.1, 100 } },
		Opacity = { Smoke = { 0, 1 } },
		RiseVelocity = { Smoke = { -25, 25 } },
		Segments = { Beam = { 1, 1000 } },
		TextureLength = { Beam = { 0.1 } },
		Lifetime = { Trail = { 0.01, 20 } },
		MinLength = { Trail = { 0 } },
		TimeScale = { ParticleEmitter = { 0, 1 } },
		TextSize = { TextLabel = { 1, 100 }, TextButton = { 1, 100 }, TextBox = { 1, 100 } },
		LineHeight = { TextLabel = { 0, 3 }, TextButton = { 0, 3 }, TextBox = { 0, 3 } },
		BorderSizePixel = { GuiObject = { 0, 100 } },
		ScrollBarThickness = { ScrollingFrame = { 0 } },
		Scale = { UIScale = { 1e-7, 1000 } },
		FieldOfView = { Camera = { 1, 120 } },
		FarIntensity = { DepthOfFieldEffect = { 0, 1 } },
		FocusDistance = { DepthOfFieldEffect = { 0, 500 } },
		InFocusRadius = { DepthOfFieldEffect = { -500, 500 } },
		Density = { Atmosphere = { 0, 1 } },
		Offset = { Atmosphere = { 0, 1 } },
		Glare = { Atmosphere = { 0, 10 } },
		Haze = { Atmosphere = { 0, 10 } },
		MotorMaxTorque = { HingeConstraint = { 0 } },
		Stiffness = { SpringConstraint = { 0 } },
		Length = { RopeConstraint = { 0 }, RodConstraint = { 0.2 } },
		Responsiveness = { AlignPosition = { 5, 200 } },
		MaxForce = { AlignPosition = { 0 } },
		BlastRadius = { Explosion = { 0, 100 } },
		DestroyJointRadiusPercent = { Explosion = { 0, 1 } },
		StudsPerTileU = { Texture = { 2 } },
		StudsPerTileV = { Texture = { 2 } },
		PixelsPerStud = { SurfaceGui = { 1, 10000 } },
	}
	local function limit(o, k, v)
		for class, range in LIMITS[k] do
			if is(o, class) then
				return math.clamp(v, range[1], range[2] or math.huge)
			end
		end
		return v
	end
	local function gone(o)
		return host.isDestroyed(o)
	end
	local function size(o, v)
		if v.X ~= v.X or v.Y ~= v.Y or v.Z ~= v.Z then
			return nil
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
			return if next(v) ~= nil and v[1] == nil then "Dictionary" else "Array"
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
		elseif kind == "Instance" or kind == "EnumItem" then
			return v.Name
		elseif kind == "table" and next(v) == nil then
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
	local function enumItem(enum, v)
		local kind = rawtypeof(v)
		if kind == "EnumItem" then
			return if v.EnumType == Enum[enum] then v else nil
		elseif kind == "number" then
			return Enum[enum]:FromValue(math.floor(v))
		elseif kind == "string" then
			return Enum[enum]:FromName(v)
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
			if spec.optional or (object and passed) then
				return nil
			end
			error(`Argument {i + (spec.offset or 0)} missing or nil`, 0)
		elseif object then
			if rawtypeof(v) ~= "Instance" then
				error("Unable to cast value to Object", 0)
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
		end
		error(`Unable to cast {castName(v)} to {if engine == "Enum" then spec.enum else NAMES[engine] or engine}`, 0)
	end
	-- Variants, tuples and types only Roblox makes pass as they are.
	local function known(spec)
		return spec.engine == "Enum"
			or spec.engine == "Instance"
			or spec.engine == "Object"
			or READERS[spec.engine] ~= nil
			or DATATYPES[spec.engine] ~= nil
	end
	local function checkArguments(k, fn, specs)
		local count, checks = #specs, {}
		-- The type each of the first arguments passes with as it is, true for any.
		local plain = {}
		for i, spec in specs do
			-- WaitForChild ignores a timeout that is no number.
			checks[i] = known(spec) and not (k == "WaitForChild" and i == 2) and spec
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
	-- The form of each method that checks its arguments, by name and function, or the
	-- function itself when it takes none. A refusal in a parallel phase is a new
	-- function each time, so the list for a name stops growing.
	-- Methods that check their arguments themselves are listed in host.ownChecks.
	host.ownChecks = host.ownChecks or {}
	local checkedMethods, sizes = {}, {}
	local function checkedMethod(o, k, fn)
		local class = raw(o, "ClassName")
		local specs = if host.ownChecks[fn] then nil else host.parameters(class, k)
		for _, spec in specs or {} do
			spec.silent = class == "EncodingService" and spec.engine == "Buffer"
			spec.offset = if class == "ReflectionService" then 1 else 0
		end
		local checked = if specs and #specs > 0 then checkArguments(k, fn, specs) else fn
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
	local descendants = host.descendants
	local function gameName(o)
		return raw(o, "Name")
	end
	-- An object outside the tree has nothing above its topmost parent, though the library's own
	-- root of a document answers these lookups.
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
	host.wrapIndex(game, function(index)
		return function(o, k)
			if k == "GetDescendants" then
				return descendants
			elseif k == "GetFullName" and raw(o, "ClassName") == "DataModel" then
				return gameName
			elseif k == "IsDescendantOf" then
				return descendantOf
			elseif k == "IsAncestorOf" then
				return ancestorOf
			elseif k == "IsA" and OBJECTS[raw(o, "ClassName")] then
				return objectIsA
			end
			local ok, v = rawpcall(index, o, k)
			if ok then
				if type(v) == "function" then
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
				end
				return v
			end
			return recover(index, o, k, v)
		end
	end)
	host.wrapIndex(game, function(newindex)
		return function(o, k, v)
			local kind = rawtype(v)
			if rawtype(k) == "string" and string.match(k, "^%l") then
				k = twin(o, k) or missing(o, k)
			end
			if k == "Parent" then
				if (v == nil or rawtypeof(v) == "Instance") and host.locked(o) and v ~= raw(o, "Parent") then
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
					local ok, under = rawpcall(raw(o, "IsAncestorOf"), o, v)
					if ok and under then
						error(`Attempt to set parent of {where(o)} to {where(v)} would result in circular reference`, 0)
					end
				end
			elseif kind == "number" then
				if v ~= v then
					-- Falls to the integer check below.
				elseif LIMITS[k] and not host.unlimited then
					v = limit(o, k, v)
				elseif k == "Value" and v % 1 ~= 0 and raw(o, "ClassName") == "IntValue" then
					v = convert("int64", v)
				end
				if v ~= v or v > INT or v < -INT - 1 then
					local member, ty = host.member(raw(o, "ClassName"), k)
					if member == "P" and string.sub(ty, 1, 4) == "int/" then
						v = convert("int", v)
					end
				end
			elseif kind == "string" then
				if k == "Name" and #v > 100 then
					v = string.sub(v, 1, 100)
				end
			elseif rawtypeof(v) == "Instance" then
				local class = raw(o, "ClassName")
				local want = holds(class, k)
				if want and not is(v, want) then
					error(`Expected {want} got {raw(v, "ClassName")} for {class}.{k}.`, 0)
				end
			elseif k == "Size" and rawtypeof(v) == "Vector3" and is(o, "BasePart") then
				v = size(o, v)
				if not v then
					return
				end
			end
			local ok, err = rawpcall(newindex, o, k, v)
			if not ok then
				recoverWrite(newindex, o, k, v, err)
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
			if k ~= "Name" and twin(o, k) and string.match(k, "^%l") then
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
		elseif parent ~= nil and rawtypeof(parent) ~= "Instance" then
			error(`invalid argument #2 to 'new' (Instance expected, got {env.typeof(parent)})`, 2)
		end
		class = tostring(class)
		local allowed, lacking = host.creatable(class)
		if lacking then
			error(`The current thread cannot create '{class}' (lacking capability {lacking})`, 0)
		elseif not allowed then
			error(`Unable to create an Instance of type "{class}"`, 0)
		end
		local name = host.startNames[class]
		if not name then
			return create(class, parent)
		end
		local o = create(class)
		o.Name = name
		if parent ~= nil then
			o.Parent = parent
		end
		return o
	end
	local members = table.clone(env.Instance)
	members.new = new
	env.Instance = table.freeze(setmetatable(members, getmetatable(env.Instance)))
	-- For tests: any class, such as the PlayerGui Roblox makes for a player.
	host.create = create
	function env.headless.create(class, parent)
		return create(class, parent)
	end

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
