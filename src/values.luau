-- Datatypes as Roblox prints, builds and guards them: tostring, constructors that read
-- a wrong argument as 0 or name it, unknown and read-only members, and arithmetic a
-- type does not have. Everything follows Studio's answers on 2026-12-22.
return function(host, env)
	local function count(...)
		return select("#", ...)
	end
	local function got(v)
		return env.typeof(v)
	end
	-- level counts from the constructor that checks its argument.
	local function need(kind, n, fname, passed, v)
		if n > passed then
			error(`missing argument #{n} to '{fname}' ({kind} expected)`, 3)
		elseif typeof(v) ~= kind and not (kind == "string" and type(v) == "number") then
			error(`invalid argument #{n} to '{fname}' ({kind} expected, got {got(v)})`, 3)
		end
	end
	local function num(v)
		return tonumber(v) or 0
	end
	local function g(v, digits)
		return if v ~= v then "nan" else string.format(`%.{digits or 9}g`, v)
	end
	-- Most types print the numbers that are none in capitals.
	local function loud(v)
		return string.upper(g(v))
	end
	local function list(...)
		local out = { ... }
		for i, v in out do
			out[i] = if v ~= v or math.abs(v) == math.huge then loud(v) else g(v)
		end
		return table.concat(out, ", ")
	end
	local function vec(v)
		return list(v.X, v.Y, v.Z)
	end

	---- Members and printing
	local OLD = {
		Vector3 = { x = "X", y = "Y", z = "Z", magnitude = "Magnitude", unit = "Unit" },
		Vector2 = { x = "X", y = "Y", magnitude = "Magnitude", unit = "Unit" },
		Color3 = { r = "R", g = "G", b = "B" },
		Ray = { unit = "Unit" },
		CFrame = {
			p = "Position",
			x = "X",
			y = "Y",
			z = "Z",
			lookVector = "LookVector",
			rightVector = "RightVector",
			upVector = "UpVector",
		},
	}
	-- Types that name what they expected when indexed with a number.
	local NAMED = {
		Vector3 = true,
		Vector2 = true,
		CFrame = true,
		Color3 = true,
		UDim2 = true,
		Ray = true,
		Region3 = true,
		DateTime = true,
	}
	-- What a script indexes a value with is a name, for which a number will do.
	local function member(k, level)
		if type(k) ~= "string" and type(k) ~= "number" then
			error(`invalid argument #2 (string expected, got {got(k)})`, level)
		end
	end
	local methods = {}
	-- An item of an enum as datatypes take one: never by name or value.
	function host.itemOf(enum, v)
		local name = string.gsub(tostring(enum), "^Enum%.", "")
		if typeof(v) ~= "EnumItem" then
			error(`Invalid value for enum '{name}'`, 0)
		elseif v.EnumType ~= enum then
			error(`Invalid type '{host.castName(v)}' for enum '{name}'`, 0)
		end
		return v
	end
	host.argumentRules(host, env, methods)
	local function guard(sample, kind, quoted, show)
		local old = OLD[kind] or {}
		local checked, named = methods[kind] or {}, NAMED[kind]
		-- The library's own additions.
		local hidden = if kind == "BrickColor" then { R = true, G = true, B = true } else nil
		-- Its channels are whole numbers times one 255th, in 32 bits.
		local step = Vector3.new(1 / 255, 0, 0).X
		host.wrapIndex(sample, function(index)
			local lookup = type(index) == "table"
			return function(v, k)
				if hidden and hidden[k] then
					error(`'{k}' is not a valid member of {kind}`, 0)
				elseif hidden and k == "Color" then
					local c = index(v, k)
					return Color3.new(
						math.round(c.R * 255) * step,
						math.round(c.G * 255) * step,
						math.round(c.B * 255) * step
					)
				end
				local r = checked[k]
				if r then
					return r
				elseif type(k) ~= "string" and (named or type(k) ~= "number") then
					error(`invalid argument #2 (string expected, got {got(k)})`, 2)
				elseif lookup then
					r = index[k]
				elseif quoted then
					-- These raise for an unknown field instead of giving nil.
					local ok, found = pcall(index, v, k)
					r = if ok then found else nil
				else
					r = index(v, k)
				end
				if r == nil and old[k] then
					return index(v, old[k])
				elseif r == nil then
					error(`{if quoted then `'{tostring(k)}'` else tostring(k)} is not a valid member of {kind}`, 0)
				end
				return r
			end
		end)
		host.wrapIndex(sample, function()
			return function(v, k)
				member(k, 3)
				if kind == "Vector3" then
					error(`{tostring(k)} cannot be assigned to`, 0)
				elseif
					not pcall(function()
						return v[k]
					end)
				then
					error(`{tostring(k)} is not a valid member of {kind}`, 0)
				end
				error(`{tostring(k)} member of {kind} is read-only and cannot be assigned to`, 0)
			end
		end, "__newindex")
		if show then
			host.wrapIndex(sample, function()
				return show
			end, "__tostring")
		end
	end
	local black = Color3.new()
	-- Vector3 holds 32-bit numbers and prints them in full.
	guard(Vector3.zero, "Vector3", false, function(v)
		return `{tostring(v.X)}, {tostring(v.Y)}, {tostring(v.Z)}`
	end)
	guard(Vector2.zero, "Vector2", false, function(v)
		return list(v.X, v.Y)
	end)
	host.axisAngle = host.math.CFrame.ToAxisAngle
	guard(CFrame.identity, "CFrame", false, function(v)
		return list(v:GetComponents())
	end)
	guard(UDim.new(), "UDim", true, function(v)
		return `{list(v.Scale)}, {string.format("%d", v.Offset)}`
	end)
	guard(UDim2.new(), "UDim2", false, function(v)
		return `\{{tostring(v.X)}}, \{{tostring(v.Y)}}`
	end)
	guard(black, "Color3", false, function(v)
		return `{g(v.R, 6)}, {g(v.G, 6)}, {g(v.B, 6)}`
	end)
	guard(BrickColor.new(1), "BrickColor", true)
	guard(NumberRange.new(0), "NumberRange", true, function(v)
		return `{g(v.Min, 6)} {g(v.Max, 6)} `
	end)
	local function numberKey(v)
		return `{g(v.Time, 6)} {g(v.Value, 6)} {g(v.Envelope, 6)} `
	end
	local function colorKey(v)
		local c = v.Value
		return `{g(v.Time, 6)} {g(c.R, 6)} {g(c.G, 6)} {g(c.B, 6)} 0 `
	end
	local function keys(show)
		return function(v)
			local out = {}
			for i, key in v.Keypoints do
				out[i] = show(key)
			end
			return table.concat(out)
		end
	end
	guard(NumberSequenceKeypoint.new(0, 0), "NumberSequenceKeypoint", true, numberKey)
	guard(ColorSequenceKeypoint.new(0, black), "ColorSequenceKeypoint", true, colorKey)
	guard(NumberSequence.new(0), "NumberSequence", true, keys(numberKey))
	guard(ColorSequence.new(black), "ColorSequence", true, keys(colorKey))
	guard(Rect.new(0, 0, 0, 0), "Rect", true, function(v)
		return list(v.Min.X, v.Min.Y, v.Max.X, v.Max.Y)
	end)
	guard(Ray.new(Vector3.zero, Vector3.zero), "Ray", false, function(v)
		return `\{{vec(v.Origin)}}, \{{vec(v.Direction)}}`
	end)
	guard(Region3.new(Vector3.zero, Vector3.zero), "Region3", false, function(v)
		return `{tostring(v.CFrame)}; {vec(v.Size)}`
	end)
	guard(Vector2int16.new(), "Vector2int16", true)
	guard(Vector3int16.new(), "Vector3int16", true)
	guard(Region3int16.new(Vector3int16.new(), Vector3int16.new()), "Region3int16", true, function(v)
		return `{tostring(v.Min)}; {tostring(v.Max)}`
	end)
	guard(PhysicalProperties.new(1, 1, 1), "PhysicalProperties", true, function(v)
		return list(v.Density, v.Friction, v.Elasticity, v.FrictionWeight, v.ElasticityWeight, v.AcousticAbsorption)
	end)
	local sampleFont = Font.new("x")
	guard(sampleFont, "Font", true, function(v)
		return `Font \{ Family = {v.Family}, Weight = {v.Weight.Name}, Style = {v.Style.Name} }`
	end)
	-- The one datatype whose fields can be set.
	host.wrapIndex(sampleFont, function()
		return function(v, k, to)
			member(k, 3)
			local make = {
				Family = function()
					if type(to) ~= "string" and type(to) ~= "number" then
						error(`invalid argument #3 (string expected, got {got(to)})`, 3)
					end
					return Font.new(tostring(to), v.Weight, v.Style)
				end,
				Weight = function()
					return Font.new(v.Family, host.itemOf(Enum.FontWeight, to), v.Style)
				end,
				Style = function()
					return Font.new(v.Family, v.Weight, host.itemOf(Enum.FontStyle, to))
				end,
				Bold = function()
					return Font.new(v.Family, if to then Enum.FontWeight.Bold else Enum.FontWeight.Regular, v.Style)
				end,
			}
			if not make[k] then
				error(`{tostring(k)} is not a valid member of Font`, 0)
			end
			host.copyFont(v, make[k]())
		end
	end, "__newindex")
	guard(Faces.new(), "Faces", true)
	guard(Axes.new(), "Axes", true)
	host.wrapIndex(Content.none, function(index)
		return function(v, k)
			if type(k) ~= "string" then
				error(`invalid argument #2 (string expected, got {got(k)})`, 2)
			end
			local ok, r = pcall(index, v, k)
			return if ok then r else error(`{k} is not a valid member of Content`, 0)
		end
	end)
	host.wrapIndex(Content.none, function()
		return function(v, k)
			member(k, 3)
			local known = type(k) == "string" and pcall(function()
				return v[k]
			end)
			error(
				if known
					then `{k} member of Content is read-only and cannot be assigned to`
					else `{k} is not a valid member of Content`,
				0
			)
		end
	end, "__newindex")
	host.wrapIndex(Content.none, function()
		return function(v)
			local uri = v.Uri
			return `Content\{SourceType={v.SourceType.Name}{if uri then `, Uri={uri}` else ""}}`
		end
	end, "__tostring")
	host.wrapIndex(Enum.Material, function(old)
		return function(v)
			return (string.gsub(old(v), "^Enum%.", ""))
		end
	end, "__tostring")
	host.wrapIndex(Enum, function()
		return function()
			return "Enums"
		end
	end, "__tostring")
	-- Whether an item is of the enum with a name.
	local function isItem(item, ...)
		need("string", 2, "IsA", count(...) + 1, (...))
		return host.castName(item) == tostring((...))
	end
	local function isA(...)
		need("EnumItem", 1, "IsA", count(...), (...))
		return isItem(...)
	end
	host.wrapIndex(Enum, function(index)
		local native = Enum.GetEnums
		local function getEnums(...)
			need("Enums", 1, "GetEnums", count(...), (...))
			return native(...)
		end
		return function(e, k)
			member(k, 3)
			return if k == "GetEnums" then getEnums else index(e, k)
		end
	end)
	host.wrapIndex(Enum.Material.Wood, function(index)
		return function(v, k)
			local ok, r = pcall(index, v, k)
			if ok then
				return r
			elseif k == "IsA" then
				return isA
			end
			member(k, 3)
			error(`{tostring(k)} is not a valid member of "{tostring(v)}"`, 0)
		end
	end)
	host.wrapIndex(Enum.Material.Wood, function()
		return function(_, k)
			member(k, 3)
			error(`{tostring(k)} is not a valid member of EnumItem`, 0)
		end
	end, "__newindex")
	host.wrapIndex(Enum, function()
		return function(_, k)
			member(k, 3)
			error(`{tostring(k)} is not a valid member of Enums`, 0)
		end
	end, "__newindex")
	host.wrapIndex(Enum.Material, function()
		return function(_, k)
			member(k, 3)
			error(`{tostring(k)} is not a valid member of Enum`, 0)
		end
	end, "__newindex")
	-- The old names of items that Studio still takes: [name] = {[enum] = its name now}.
	local OLD = {
		Unknown = { KeyCode = "None" },
		Touch = { KeyCode = "TouchPosition" },
		Front = { Axis = "Z" },
		Back = { Axis = "Z" },
		Left = { Axis = "X" },
		Right = { Axis = "X" },
		Top = { Axis = "Y" },
		Bottom = { Axis = "Y" },
		Default = { ContextActionPriority = "Medium" },
		EXPERIENCE = { DomainType = "Experience" },
		OAUTH = { DomainType = "OAuth" },
		Enabled = { FluidForces = "Experimental" },
		Block = { FormFactor = "Brick" },
		Action2 = { InputType = "NoInput" },
		Action3 = { InputType = "NoInput" },
		Action4 = { InputType = "NoInput" },
		Aluminum = { Material = "Foil" },
		Spawn = { SurfaceType = "Smooth" },
	}
	host.wrapIndex(Enum.Material, function(index)
		local function byName(e, ...)
			if type((...)) == "number" then
				error("invalid argument #2 to 'FromName' (string expected, got number)", 2)
			end
			need("string", 2, "FromName", count(...) + 1, (...))
			local renamed = OLD[(...)]
			local now = renamed and renamed[tostring(e)]
			if now then
				return index(e, now)
			end
			return index(e, "FromName")(e, ...)
		end
		local function byValue(e, ...)
			need("number", 2, "FromValue", count(...) + 1, (...))
			local value = (...)
			return if value >= 0 and value < 2 ^ 31 then index(e, "FromValue")(e, math.floor(value)) else nil
		end
		local items = index(Enum.Material, "GetEnumItems")
		local function getItems(...)
			need("Enum", 1, "GetEnumItems", count(...), (...))
			return items(...)
		end
		local function fromName(...)
			need("Enum", 1, "FromName", count(...), (...))
			return byName(...)
		end
		local function fromValue(...)
			need("Enum", 1, "FromValue", count(...), (...))
			return byValue(...)
		end
		return function(e, k)
			local renamed = OLD[k]
			local now = renamed and renamed[tostring(e)]
			if now then
				return index(e, now)
			elseif k == "FromName" then
				return fromName
			elseif k == "FromValue" then
				return fromValue
			elseif k == "GetEnumItems" then
				return getItems
			end
			member(k, 3)
			return index(e, k)
		end
	end)
	---- Arithmetic
	-- Errors carry the script's position, two levels up from these, or three past the
	-- native operators below.
	local function noMath(op, a, b, level)
		local x, y = got(a), got(b)
		error(`attempt to perform arithmetic ({op}) on {x}{if op == "unm" or x == y then "" else ` and {y}`}`, level or 3)
	end
	-- What each type's operators say to operands they do not take.
	local refuse = {}
	-- Colors and Rects have no arithmetic, so the other operand's type answers.
	for sample, ops in {
		[black] = { "add", "sub", "mul", "div", "unm" },
		[Rect.new(0, 0, 0, 0)] = { "add", "sub", "mul", "div", "unm" },
	} do
		for _, op in ops do
			host.wrapIndex(sample, function()
				return function(a, b)
					local other = refuse[typeof(b)]
					if other and other[op] then
						return other[op](op, a, b, 3)
					end
					return noMath(op, a, b)
				end
			end, "__" .. op)
		end
	end
	local function both(kind)
		return function(_, a, b, level)
			local n = if typeof(a) ~= kind then 1 else 2
			error(`invalid argument #{n} ({kind} expected, got {got(if n == 1 then a else b)})`, level)
		end
	end
	for _, kind in { "Vector2", "UDim", "UDim2", "Vector2int16", "Vector3int16" } do
		refuse[kind] = { add = both(kind), sub = both(kind) }
	end
	local WORDS = { mul = "multiply", div = "divide", idiv = "floor divide" }
	for op, word in WORDS do
		refuse.Vector2[op] = function()
			error(`attempt to {word} a Vector2 with an incompatible value type or nil`, 0)
		end
	end
	local function frame(_, a, b, level)
		if typeof(a) ~= "CFrame" then
			error(`invalid argument #1 (CFrame expected, got {got(a)})`, level)
		end
		error(`invalid argument #2 (Vector3 expected, got {got(b)})`, level)
	end
	refuse.CFrame = { add = frame, sub = frame, mul = frame }
	-- Whole numbers that hold 16 bits: the low half of what a 32-bit one keeps.
	local function short(v)
		v = num(v)
		v = if v ~= v then 0 else math.clamp(v, -2 ^ 31, 2 ^ 31 - 1)
		return ((if v < 0 then math.ceil(v) else math.floor(v)) + 32768) % 65536 - 32768
	end
	-- The 16-bit vectors multiply and divide by anything, reading what is no number as 0.
	local function scalar(v)
		return host.strictNumber(v) or 0
	end
	function refuse.Vector3int16.mul(_, a, b)
		local v, n = a, b
		if typeof(a) ~= "Vector3int16" then
			v, n = b, a
		end
		n = scalar(n)
		return Vector3int16.new(short(v.X * n), short(v.Y * n), short(v.Z * n))
	end
	function refuse.Vector3int16.div(_, a, b)
		if typeof(a) ~= "Vector3int16" then
			local n = scalar(a)
			return Vector3int16.new(short(n / b.X), short(n / b.Y), short(n / b.Z))
		end
		local n = scalar(b)
		return Vector3int16.new(short(a.X / n), short(a.Y / n), short(a.Z / n))
	end
	function refuse.Vector2int16.mul(_, a, b)
		local v, n = a, b
		if typeof(a) ~= "Vector2int16" then
			v, n = b, a
		end
		n = scalar(n)
		return Vector2int16.new(short(v.X * n), short(v.Y * n))
	end
	function refuse.Vector2int16.div(_, a, b)
		local x, y, p, q
		if typeof(a) == "Vector2int16" then
			x, y, p, q = a.X, a.Y, scalar(b), scalar(b)
		else
			x, y, p, q = scalar(a), scalar(a), b.X, b.Y
		end
		if short(p) == 0 or short(q) == 0 then
			error("Divide by zero exception", 0)
		end
		return Vector2int16.new(short(x / p), short(y / q))
	end
	local function strict(sample, op, takes)
		local kind = typeof(sample)
		host.wrapIndex(sample, function(old)
			local level = 3
			local function checked(a, b)
				local x, y = typeof(a), typeof(b)
				if takes[x] and takes[x][y] then
					return old(a, b)
				end
				-- Texts of numbers scale these as numbers do.
				if takes.number then
					local n = if x == "string" then tonumber(a) elseif y == "string" then tonumber(b) else nil
					if n and (if x == "string" then takes.number[y] else takes[x] and takes[x].number) then
						return old(if x == "string" then n else a, if x == "string" then b else n)
					end
				end
				-- A Vector3 has no operators of its own in Roblox, so the other operand's
				-- type answers for it.
				local own = refuse[kind] or refuse[if x == "Vector3" then y else x]
				if own and own[op] then
					return own[op](op, a, b, level)
				end
				return noMath(op, a, b, level)
			end
			-- Vector3 and CFrame operators are hot, so theirs only come here to fail.
			local native = host.operator(kind, op, checked)
			if native then
				level = 4
			end
			return native or checked
		end, "__" .. op)
	end
	for _, sample in {
		Vector2.zero,
		Vector3.zero,
		UDim.new(),
		UDim2.new(),
		Vector2int16.new(),
		Vector3int16.new(),
	} do
		local kind = typeof(sample)
		for _, op in { "add", "sub" } do
			strict(sample, op, { [kind] = { [kind] = true } })
		end
	end
	for _, sample in { Vector2.zero, Vector3.zero } do
		local kind = typeof(sample)
		local make = (host.environment() :: any)[kind].new
		for _, op in { "div", "idiv" } do
			-- The library takes no number on the left.
			host.wrapIndex(sample, function(old)
				return function(a, b)
					return old(if type(a) == "number" then make(a, a, a) else a, b)
				end
			end, "__" .. op)
		end
		for op in WORDS do
			strict(sample, op, { [kind] = { [kind] = true, number = true }, number = { [kind] = true } })
		end
	end
	for _, sample in { Vector3int16.new(), Vector2int16.new() } do
		local kind = typeof(sample)
		strict(sample, "mul", { [kind] = { [kind] = true } })
		strict(sample, "div", { [kind] = { [kind] = true } })
	end
	strict(CFrame.identity, "add", { CFrame = { Vector3 = true } })
	strict(CFrame.identity, "sub", { CFrame = { Vector3 = true } })
	strict(CFrame.identity, "mul", { CFrame = { Vector3 = true, CFrame = true } })

	-- The BrickColor closest to a color: the least sum of differences of its red, green
	-- and blue, and among equals the lowest number.
	local bricks
	local function closest(r, g, b)
		if not bricks then
			bricks = {}
			for n = 1, 1032 do
				local c = BrickColor.new(n)
				if c.Number == n then
					local rgb = c.Color
				table.insert(bricks, { c, math.round(rgb.R * 255), math.round(rgb.G * 255), math.round(rgb.B * 255) })
				end
			end
		end
		r, g, b = math.clamp(r, 0, 1) * 255, math.clamp(g, 0, 1) * 255, math.clamp(b, 0, 1) * 255
		local best, least = nil, math.huge
		for _, row in bricks do
			local off = math.abs(row[2] - r) + math.abs(row[3] - g) + math.abs(row[4] - b)
			if off < least then
				best, least = row[1], off
			end
		end
		return best or BrickColor.new(194)
	end
	function host.brickColor(color)
		return closest(color.R, color.G, color.B)
	end

	---- Constructors
	local function extend(name, members)
		local copy = table.clone(env[name] or host.environment()[name])
		for key, value in members do
			copy[key] = value
		end
		env[name] = table.freeze(copy)
	end
	-- An item of an enum, or its number, turned into what the library makes of it.
	local function direction(enum, make)
		local name = string.gsub(tostring(enum), "^Enum%.", "")
		return function(v)
			if v == nil then
				error("Argument 1 missing or nil", 0)
			elseif type(v) == "number" then
				local item = enum:FromValue(if v ~= v then 0 else v)
				if item then
					return make(item)
				end
			elseif typeof(v) == "EnumItem" and v.EnumType == enum then
				return make(v)
			end
			error(`Unable to cast {host.castName(v)} to {name}`, 0)
		end
	end
	-- Vector3.max and min take one or more vectors, like the Max and Min methods.
	local function extreme(kind, fname, methodName)
		return function(...)
			local n = count(...)
			for i = 1, math.max(n, 1) do
				need(kind, i, fname, n, (select(i, ...)))
			end
			local first = ...
			return first[methodName](...)
		end
	end
	local fromAxis = direction(Enum.Axis, Vector3.fromAxis)
	local fromNormalId = direction(Enum.NormalId, function(side)
		return Vector3.fromNormalId(side) + Vector3.zero
	end)
	extend("Vector3", {
		new = function(x, y, z)
			return Vector3.new(num(x), num(y), num(z))
		end,
		fromAxis = fromAxis,
		FromAxis = fromAxis,
		fromNormalId = fromNormalId,
		FromNormalId = fromNormalId,
		max = extreme("Vector3", "max", "Max"),
		min = extreme("Vector3", "min", "Min"),
	})
	extend("Vector2", {
		new = function(x, y)
			return Vector2.new(num(x), num(y))
		end,
		max = extreme("Vector2", "max", "Max"),
		min = extreme("Vector2", "min", "Min"),
	})
	extend("UDim", {
		new = function(scale, offset)
			return UDim.new(num(scale), num(offset))
		end,
	})
	extend("UDim2", {
		new = function(a, b, c, d)
			if typeof(a) == "UDim" then
				return UDim2.new(a, if typeof(b) == "UDim" then b else UDim.new())
			end
			return UDim2.new(num(a), num(b), num(c), num(d))
		end,
		fromScale = function(x, y)
			return UDim2.new(num(x), 0, num(y), 0)
		end,
		fromOffset = function(x, y)
			return UDim2.new(0, num(x), 0, num(y))
		end,
	})
	extend("Color3", {
		new = function(r, g, b)
			return Color3.new(num(r), num(g), num(b))
		end,
		fromRGB = function(r, g, b)
			return Color3.fromRGB(num(r), num(g), num(b))
		end,
		fromHSV = function(...)
			if count(...) < 3 then
				error("Color3.fromHSV requires three arguments", 0)
			end
			local h, s, v = num((...)), num((select(2, ...))), num((select(3, ...)))
			if h < 0 then
				return Color3.new()
			elseif h > 1 then
				-- Past the last of its six parts, the wheel's own arithmetic goes on.
				local past = Vector3.new(h * 6, 0, 0).X - 5
				return Color3.new(v, v * (1 - s), v * (1 - s * past))
			end
			return Color3.fromHSV(h, s, v)
		end,
		fromHex = function(...)
			if count(...) == 0 then
				error("Color3.fromHex requires one argument", 0)
			end
			local text = tostring((...))
			local ok, color = pcall(Color3.fromHex, text)
			local digits = string.gsub(text, "^#", "")
			if not ok or string.find(digits, "%X") or (#digits ~= 3 and #digits ~= 6) then
				error("Unable to convert characters to hex value", 0)
			end
			return color
		end,
		toHSV = function(...)
			local color = ...
			if count(...) == 0 then
				error("Color3.toHSV requires a Color3 argument", 0)
			end
			need("Color3", 1, "toHSV", 1, color)
			return color:ToHSV()
		end,
	})
	extend("CFrame", {
		new = function(...)
			local n = count(...)
			if n == 0 then
				return CFrame.identity
			elseif n <= 2 then
				local a, b = ...
				need("Vector3", 1, "new", n, a)
				if n == 1 then
					return CFrame.new(a)
				end
				need("Vector3", 2, "new", n, b)
				return host.math.make.facing(a, b)
			elseif n ~= 3 and n ~= 7 and n ~= 12 then
				error(`Invalid number of arguments: {n}`, 0)
			elseif n == 3 then
				local x, y, z = ...
				return CFrame.new(num(x), num(y), num(z))
			end
			local all = { ... }
			for i = 1, n do
				all[i] = num(all[i])
			end
			if n == 7 then
				return host.math.make.quaternion(table.unpack(all, 1, 7))
			end
			return CFrame.new(table.unpack(all, 1, n))
		end,
	})
	local turns = {}
	for _, name in { "Angles", "fromEulerAnglesXYZ", "fromEulerAnglesYXZ", "fromOrientation" } do
		local make = host.math.make[name]
		turns[name] = function(a, b, c)
			a = host.castArgument(1, "number", a)
			b = host.castArgument(2, "number", b)
			return make(a, b, host.castArgument(3, "number", c))
		end
	end
	function turns.fromAxisAngle(axis, angle)
		axis = host.castArgument(1, "Vector3", axis)
		return CFrame.fromAxisAngle(axis, host.castArgument(2, "number", angle))
	end
	function turns.fromEulerAngles(...)
		local n, given = count(...), { ... }
		for i = 1, 3 do
			given[i] = host.strictNumber(given[i]) or need("number", i, "fromEulerAngles", n, given[i])
		end
		local order = if n > 3 then host.itemOf(Enum.RotationOrder, given[4]).Name else nil
		return host.math.make.fromEulerAngles(given[1], given[2], given[3], order)
	end
	for name, n in { lookAt = 2, lookAlong = 2, fromMatrix = 3, fromRotationBetweenVectors = 2 } do
		local make = host.math.make[name]
		turns[name] = function(...)
			for i = 1, n do
				need("Vector3", i, name, count(...), (select(i, ...)))
			end
			if n == 2 and count(...) > 2 and name ~= "fromRotationBetweenVectors" then
				need("Vector3", 3, name, count(...), (select(3, ...)))
			end
			return make(...)
		end
	end
	extend("CFrame", turns)
	-- Content takes one argument, checked by its type.
	local function sole(...)
		if count(...) ~= 1 then
			error("Invalid number of arguments.", 0)
		end
		return ...
	end
	extend("Content", {
		fromUri = function(...)
			local uri = sole(...)
			need("string", 1, "fromUri", 1, uri)
			return if uri == "" then Content.none else Content.fromUri(tostring(uri))
		end,
		fromAssetId = function(...)
			local given = sole(...)
			local id = host.strictNumber(given) or need("number", 1, "fromAssetId", 1, given)
			if id ~= id or math.abs(id) == math.huge then
				error("Invalid id. Expected a finite value.", 0)
			end
			id = math.round(id)
			return Content.fromUri(
				`rbxassetid://{if id >= 2 ^ 63
					then "9223372036854775807"
					elseif id <= -2 ^ 63 then "-9223372036854775808"
					else string.format("%d", id)}`
			)
		end,
		fromObject = function(...)
			local object = sole(...)
			if object == nil then
				error("Expected Object, got nil.", 0)
			end
			local ok, content = pcall(Content.fromObject, object)
			return if ok then content else error(`invalid argument #1 to 'fromObject' (Object expected, got {got(object)})`, 2)
		end,
	})
	extend("NumberRange", {
		new = function(...)
			local min, max = ...
			if type(min) ~= "number" then
				min = tonumber(min) or need("number", 1, "new", count(...), min)
			end
			max = tonumber(max) or min
			if min > max then
				error("NumberRange: invalid range", 0)
			end
			return NumberRange.new(min, max)
		end,
	})
	local function sequence(name, point, from, plain, atIndex)
		return function(...)
			local a, b = ...
			if typeof(a) == from then
				return (host.environment()[name] :: any).new(a, if typeof(b) == from then b else a)
			elseif type(a) ~= "table" then
				error(`{name}.new(): {plain} expected.`, 0)
			end
			for i, key in a do
				if typeof(key) ~= point then
					error(`{name}.new(): expected '{point}' at index {i}{atIndex}`, 0)
				end
			end
			local last = -math.huge
			if #a < 2 then
				error(`{name}: requires at least 2 keypoints`, 0)
			elseif a[1].Time ~= 0 then
				error(`{name} must start at time=0.0`, 0)
			elseif a[#a].Time ~= 1 then
				error(`{name} must end at time=1.0`, 0)
			end
			for _, key in a do
				if key.Time < last then
					error(`{name}: all keypoints must be ordered by time`, 0)
				end
				last = key.Time
			end
			return (host.environment()[name] :: any).new(a)
		end
	end
	local ramp = sequence("NumberSequence", "NumberSequenceKeypoint", "number", "table of NumberSequenceKeypoints", "")
	local function bounded(v)
		return if math.abs(v) > 1e22 then 1e22 * math.sign(v) else v
	end
	extend("NumberSequence", {
		new = function(...)
			local a, b = ...
			local from, to = host.strictNumber(a), host.strictNumber(b)
			if not from then
				return ramp(...)
			elseif b ~= nil and type(b) ~= "number" then
				error("NumberSequence.new() arg #2: Number expected.", 0)
			end
			return NumberSequence.new(bounded(from), bounded(to or from))
		end,
	})
	extend("ColorSequence", {
		new = sequence("ColorSequence", "ColorSequenceKeypoint", "Color3", "table", "."),
	})
	extend("NumberSequenceKeypoint", {
		new = function(...)
			local time, value, envelope = ...
			time = host.strictNumber(time) or need("number", 1, "new", count(...), time)
			value = host.strictNumber(value) or need("number", 2, "new", count(...), value)
			return NumberSequenceKeypoint.new(time, value, num(envelope))
		end,
	})
	extend("ColorSequenceKeypoint", {
		new = function(...)
			local time, value = ...
			time = host.strictNumber(time) or need("number", 1, "new", count(...), time)
			if typeof(value) ~= "Color3" then
				error("could not parse arg #2 to ColorSequenceKeypoint.new(), Color3 expected.", 0)
			end
			return ColorSequenceKeypoint.new(time, value)
		end,
	})
	extend("Rect", {
		new = function(...)
			local n, a, b, c, d = count(...), ...
			if n == 0 then
				a, b, c, d = 0, 0, 0, 0
			elseif n == 2 then
				need("Vector2", 1, "new", n, a)
				need("Vector2", 2, "new", n, b)
				a, b, c, d = a.X, a.Y, b.X, b.Y
			elseif n ~= 4 then
				error(`Invalid number of arguments: {n}`, 0)
			end
			a, b, c, d = num(a), num(b), num(c), num(d)
			return Rect.new(math.min(a, c), math.min(b, d), math.max(a, c), math.max(b, d))
		end,
	})
	for _, name in { "Ray", "Region3" } do
		local make = host.environment()[name].new
		extend(name, {
			new = function(...)
				local n, a, b = count(...), ...
				if n == 0 then
					return make(Vector3.zero, Vector3.zero)
				end
				need("Vector3", 1, "new", n, a)
				if n == 1 then
					return make(a, Vector3.zero)
				end
				need("Vector3", 2, "new", n, b)
				return make(a, b)
			end,
		})
	end
	local function brick(fname)
		return function(...)
			local n, first = count(...), ...
			if n == 0 then
				return BrickColor.new("Really black")
			elseif n > 1 then
				-- Red, green and blue, with 0 for what is missing or no number.
				local _, green, blue = ...
				return closest(num(first), num(green), num(blue))
			elseif typeof(first) == "Color3" then
				return closest(first.R, first.G, first.B)
			elseif type(first) ~= "number" and type(first) ~= "string" then
				error(`invalid argument #1 to '{fname}' (Color3 expected, got {got(first)})`, 2)
			end
			return BrickColor.new(first)
		end
	end
	extend("BrickColor", {
		new = brick("new"),
		New = brick("New"),
		palette = function(index)
			if index == nil then
				error("Argument 1 missing or nil", 0)
			end
			local at = host.castWhole(index) or error(`Unable to cast {host.castName(index)} to int`, 0)
			at = math.clamp(at, -2 ^ 31, 2 ^ 31 - 1)
			if at < 0 or at > 127 then
				error(`palette index out of bounds ({string.format("%d", at)})`, 0)
			end
			return BrickColor.palette(at)
		end,
	})
	-- Axes and Faces skip whatever is no enum item.
	local function sides(name, enums, wording)
		local make = host.environment()[name].new
		extend(name, {
			new = function(...)
				local items = {}
				for i = 1, count(...) do
					local v = select(i, ...)
					if typeof(v) == "EnumItem" then
						if not table.find(enums, v.EnumType) then
							error(`{name}.new expects {wording} inputs`, 0)
						end
						table.insert(items, v)
					end
				end
				return make(table.unpack(items))
			end,
		})
	end
	sides("Axes", { Enum.Axis, Enum.NormalId }, "Enum.Axis or Enum.NormalId")
	sides("Faces", { Enum.NormalId }, "Enum.NormalId")
	extend("Vector3int16", {
		new = function(x, y, z)
			return Vector3int16.new(short(x), short(y), short(z))
		end,
	})
	extend("Vector2int16", {
		new = function(x, y)
			return Vector2int16.new(short(x), short(y))
		end,
	})
	extend("Region3int16", {
		new = function(...)
			local n, a, b = count(...), ...
			if n == 0 then
				a, b, n = Vector3int16.new(), Vector3int16.new(), 2
			end
			need("Vector3int16", 1, "new", n, a)
			need("Vector3int16", 2, "new", n, b)
			return Region3int16.new(a, b)
		end,
	})
	local physical = env.PhysicalProperties or PhysicalProperties
	-- What PhysicalProperties.new gives for a lone value that is no material: it reads 0
	-- throughout, prints "default", and clears the property it is assigned to. Its own
	-- density is not a number, which no other has.
	local unset = physical.new(0 / 0, 0, 0, 0, 0, 0)
	host.unsetPhysical = unset
	host.wrapIndex(unset, function(old)
		return function(v, k)
			return if k == "Density" and rawequal(v, unset) then 0 else old(v, k)
		end
	end)
	host.wrapIndex(unset, function(old)
		return function(v)
			return if rawequal(v, unset) then "default" else old(v)
		end
	end, "__tostring")
	host.wrapIndex(unset, function(old)
		return function(a, b)
			return rawequal(a, b) or old(a, b)
		end
	end, "__eq")
	extend("PhysicalProperties", {
		new = function(...)
			local n = count(...)
			if n == 0 or n == 2 or n == 4 then
				error(
					`Invalid number of arguments: {n}. Four ways to call PhysicalProperties.new:`
						.. "\n\t\t\t\t\t1. new(material: Material)  -- returns default properties for the given material"
						.. "\n\t\t\t\t\t2. new(density: number, friction: number, elasticity: number)"
						.. "\n\t\t\t\t\t3. new(density: number, friction: number, elasticity: number, frictionWeight: number, elasticityWeight: number)"
						.. "\n\t\t\t\t\t4. new(density: number, friction: number, elasticity: number, frictionWeight: number, elasticityWeight: number, acousticAbsorption: number)\n",
					0
				)
			elseif n < 3 then
				local material = ...
				if typeof(material) ~= "EnumItem" then
					return unset
				elseif material.EnumType ~= Enum.Material then
					error("PhysicalProperties.new with 1 argument expects Enum.Material inputs", 0)
				end
				return physical.new(material)
			end
			local density, friction, elasticity = ...
			return physical.new(
				math.clamp(num(density), 0.0001, 100),
				math.clamp(num(friction), 0, 2),
				math.clamp(num(elasticity), 0, 1),
				select(4, ...)
			)
		end,
	})
	local font = env.Font or Font
	-- The weight and style after a family, which count once given.
	local function typeface(make, family, ...)
		local n, weight, style = count(...), ...
		return make(
			family,
			if n > 0 then host.itemOf(Enum.FontWeight, weight) else Enum.FontWeight.Regular,
			if n > 1 then host.itemOf(Enum.FontStyle, style) else Enum.FontStyle.Normal
		)
	end
	extend("Font", {
		new = function(...)
			local family = ...
			need("string", 1, "new", count(...), family)
			return typeface(font.new, tostring(family), select(2, ...))
		end,
		fromName = function(...)
			local name = ...
			need("string", 1, "fromName", count(...), name)
			if string.find(tostring(name), "[^%w_%-]") then
				error(
					"Name passed to Font.fromName must only contain alphanumeric characters, underscores, and hyphens.",
					0
				)
			end
			return typeface(font.fromName, tostring(name), select(2, ...))
		end,
		fromId = function(...)
			local id = ...
			id = host.strictNumber(id) or need("number", 1, "fromId", count(...), id)
			if not (id > 0) then
				error("ID passed to Font.fromId must be greater than zero.", 0)
			end
			return typeface(font.fromId, id, select(2, ...))
		end,
		fromEnum = function(item)
			return font.fromEnum(host.itemOf(Enum.Font, item))
		end,
	})
end
