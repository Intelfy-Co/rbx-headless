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
		elseif typeof(v) ~= kind then
			error(`invalid argument #{n} to '{fname}' ({kind} expected, got {got(v)})`, 3)
		end
	end
	local function num(v)
		return tonumber(v) or 0
	end
	local function g(v, digits)
		return if v ~= v then "nan" else string.format(`%.{digits or 9}g`, v)
	end
	local function list(...)
		local out = { ... }
		for i, v in out do
			out[i] = g(v)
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
	local function guard(sample, kind, quoted, show)
		local old = OLD[kind] or {}
		host.wrapIndex(sample, function(index)
			local lookup = type(index) == "table"
			return function(v, k)
				local r
				if lookup then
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
			return function(_, k)
				if kind == "Vector3" then
					error(`{tostring(k)} cannot be assigned to`, 0)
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
	guard(CFrame.identity, "CFrame", false, function(v)
		return list(v:GetComponents())
	end)
	-- The angle comes from the trace, in 32 bits, and lies between 0 and a half turn.
	-- Too small a turn reads as none, about X.
	local function f32(n)
		return Vector3.new(n, 0, 0).X
	end
	local function axisAngle(...)
		local cf = ...
		if typeof(cf) ~= "CFrame" then
			error("Argument 1 missing or nil", 0)
		end
		local _, _, _, a, b, c, d, e, f, g, h, i = cf:GetComponents()
		local cos = f32(f32(f32(f32(a + e) + i) - 1) * 0.5)
		local angle = f32(math.acos(math.clamp(cos, -1, 1)))
		local axis = Vector3.new(h - f, c - g, d - b)
		if angle == 0 then
			return Vector3.xAxis, 0
		elseif math.pi - angle < 1e-3 then
			-- Near a half turn the axis shows in the diagonal instead.
			local x, y, z = (a + 1) / 2, (e + 1) / 2, (i + 1) / 2
			local near = if x >= y and x >= z
				then Vector3.new(x, (b + d) / 4, (c + g) / 4)
				elseif y >= z then Vector3.new((b + d) / 4, y, (f + h) / 4)
				else Vector3.new((c + g) / 4, (f + h) / 4, z)
			axis = if near:Dot(axis) < -1e-6 then -near else near
		end
		return if axis.Magnitude > 0 then axis.Unit else Vector3.xAxis, angle
	end
	host.wrapIndex(CFrame.identity, function(index)
		return function(cf, k)
			if k == "ToAxisAngle" then
				return axisAngle
			end
			return index(cf, k)
		end
	end)
	guard(UDim.new(), "UDim", true, function(v)
		return list(v.Scale, v.Offset)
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
	guard(Font.new("x"), "Font", true, function(v)
		return `Font \{ Family = {v.Family}, Weight = {v.Weight.Name}, Style = {v.Style.Name} }`
	end)
	guard(Faces.new(), "Faces", true)
	guard(Axes.new(), "Axes", true)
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
	host.wrapIndex(Enum.Material.Wood, function(index)
		return function(v, k)
			local ok, r = pcall(index, v, k)
			if ok then
				return r
			end
			error(`{tostring(k)} is not a valid member of "{tostring(v)}"`, 0)
		end
	end)
	host.wrapIndex(Enum.Material.Wood, function()
		return function(_, k)
			error(`{tostring(k)} is not a valid member of EnumItem`, 0)
		end
	end, "__newindex")
	host.wrapIndex(Enum, function()
		return function(_, k)
			error(`{tostring(k)} is not a valid member of Enums`, 0)
		end
	end, "__newindex")
	host.wrapIndex(Enum.Material, function(index)
		local function fromName(e, ...)
			need("string", 2, "FromName", count(...) + 1, (...))
			return index(e, "FromName")(e, ...)
		end
		local function fromValue(e, ...)
			need("number", 2, "FromValue", count(...) + 1, (...))
			local value = (...)
			return if value >= 0 and value < 2 ^ 31 then index(e, "FromValue")(e, math.floor(value)) else nil
		end
		return function(e, k)
			if k == "FromName" then
				return fromName
			elseif k == "FromValue" then
				return fromValue
			end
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
	-- Colors and Rects have no arithmetic.
	for sample, ops in {
		[black] = { "add", "sub", "mul", "div", "unm" },
		[Rect.new(0, 0, 0, 0)] = { "add", "sub", "mul", "div", "unm" },
	} do
		for _, op in ops do
			host.wrapIndex(sample, function()
				return function(a, b)
					noMath(op, a, b)
				end
			end, "__" .. op)
		end
	end
	-- What a type's operator says to operands it does not take. A Vector3 has no
	-- operators of its own in Roblox, so the other operand's type answers for it.
	local refuse = {}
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
	local function strict(sample, op, takes)
		local kind = typeof(sample)
		host.wrapIndex(sample, function(old)
			local level = 3
			local function checked(a, b)
				local x, y = typeof(a), typeof(b)
				if takes[x] and takes[x][y] then
					return old(a, b)
				end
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
		local make = (getfenv() :: any)[kind].new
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
					table.insert(bricks, { c, math.round(c.R * 255), math.round(c.G * 255), math.round(c.B * 255) })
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
		local copy = table.clone(env[name] or getfenv()[name])
		for key, value in members do
			copy[key] = value
		end
		env[name] = table.freeze(copy)
	end
	extend("Vector3", {
		new = function(x, y, z)
			return Vector3.new(num(x), num(y), num(z))
		end,
	})
	extend("Vector2", {
		new = function(x, y)
			return Vector2.new(num(x), num(y))
		end,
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
			local h, s, v = ...
			return Color3.fromHSV(num(h), num(s), num(v))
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
				return CFrame.new(a, b)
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
				-- A quaternion is made a unit one, and all zeros mean no turn.
				local x, y, z, w = table.unpack(all, 4, 7)
				local size = math.sqrt(x * x + y * y + z * z + w * w)
				if size > 0 then
					all[4], all[5], all[6], all[7] = x / size, y / size, z / size, w / size
				end
			end
			return CFrame.new(table.unpack(all, 1, n))
		end,
	})
	local turns = {}
	for name, n in { Angles = 3, fromEulerAnglesXYZ = 3, fromEulerAnglesYXZ = 3, fromOrientation = 3, fromAxisAngle = 2 } do
		local make = (CFrame :: any)[name]
		turns[name] = function(...)
			for i = 1, n do
				local v = select(i, ...)
				if v == nil then
					error(`Argument {i} missing or nil`, 0)
				elseif not tonumber(v) and typeof(v) ~= "Vector3" then
					error(`Unable to cast {got(v)} to float`, 0)
				end
			end
			return make(...)
		end
	end
	for name, n in { lookAt = 2, lookAlong = 2, fromMatrix = 3 } do
		local make = (CFrame :: any)[name]
		turns[name] = function(...)
			for i = 1, n do
				need("Vector3", i, name, count(...), (select(i, ...)))
			end
			return make(...)
		end
	end
	extend("CFrame", turns)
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
				return (getfenv()[name] :: any).new(a, if typeof(b) == from then b else a)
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
			return (getfenv()[name] :: any).new(a)
		end
	end
	extend("NumberSequence", {
		new = sequence("NumberSequence", "NumberSequenceKeypoint", "number", "table of NumberSequenceKeypoints", ""),
	})
	extend("ColorSequence", {
		new = sequence("ColorSequence", "ColorSequenceKeypoint", "Color3", "table", "."),
	})
	extend("NumberSequenceKeypoint", {
		new = function(...)
			local time, value, envelope = ...
			need("number", 1, "new", count(...), time)
			need("number", 2, "new", count(...), value)
			return NumberSequenceKeypoint.new(time, value, num(envelope))
		end,
	})
	extend("ColorSequenceKeypoint", {
		new = function(...)
			local time, value = ...
			need("number", 1, "new", count(...), time)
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
		local make = getfenv()[name].new
		extend(name, {
			new = function(...)
				local n, a, b = count(...), ...
				if n == 0 then
					return make(Vector3.zero, Vector3.zero)
				end
				need("Vector3", 1, "new", n, a)
				need("Vector3", 2, "new", n, b)
				return make(a, b)
			end,
		})
	end
	extend("BrickColor", {
		new = function(...)
			local n, first = count(...), ...
			if n == 0 then
				return BrickColor.new("Really black")
			elseif n < 3 and type(first) ~= "number" and type(first) ~= "string" and typeof(first) ~= "Color3" then
				error(`invalid argument #1 to 'new' (Color3 expected, got {got(first)})`, 2)
			end
			if typeof(first) == "Color3" then
				return closest(first.R, first.G, first.B)
			elseif n >= 3 then
				local _, green, blue = ...
				return closest(num(first), num(green), num(blue))
			end
			return BrickColor.new(...)
		end,
		palette = function(index)
			if index == nil then
				error("Argument 1 missing or nil", 0)
			elseif index < 0 or index > 127 then
				error(`palette index out of bounds ({index})`, 0)
			end
			return BrickColor.palette(index)
		end,
	})
	-- Whole numbers that wrap around at 16 bits.
	local function short(v)
		v = num(v)
		return ((if v < 0 then math.ceil(v) else math.floor(v)) + 32768) % 65536 - 32768
	end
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
				return physical.new(...)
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
	extend("Font", {
		new = function(...)
			local family = ...
			if count(...) == 0 then
				error("missing argument #1 to 'new' (string expected)", 2)
			end
			return font.new(tostring(family), select(2, ...))
		end,
		fromEnum = function(item)
			if typeof(item) ~= "EnumItem" or item.EnumType ~= Enum.Font then
				error("Invalid value for enum 'Font'", 0)
			end
			return font.fromEnum(item)
		end,
	})
end
