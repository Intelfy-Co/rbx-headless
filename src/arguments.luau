-- How the methods of datatypes check their arguments. Roblox has two styles: some name
-- the type they expected and count the value itself as the first argument, and others
-- say what they could not cast. Wording as Studio gives it for value:Method().
return function(host, env, methods)
	local got, castName = host.typeName, host.castName
	local ENGINE = { CFrame = "CoordinateFrame", number = "float" }

	-- The value a method is called on, which only value.Method(other) can get wrong.
	local function own(kind, name, v)
		if typeof(v) ~= kind then
			error(
				if v == nil
					then `missing argument #1 to '{name}' ({kind} expected)`
					else `invalid argument #1 to '{name}' ({kind} expected, got {got(v)})`,
				3
			)
		end
	end
	-- The same for the methods that cast.
	local function mine(kind, v)
		if v == nil then
			error("Argument 1 missing or nil", 0)
		elseif typeof(v) ~= kind then
			error(`Unable to cast {castName(v)} to {ENGINE[kind] or kind}`, 0)
		end
	end
	local function bad(n, want, given, v)
		if n > given then
			error(`missing argument #{n} ({want} expected)`, 3)
		end
		error(`invalid argument #{n} ({want} expected, got {got(v)})`, 3)
	end
	local function number(v)
		return type(v) ~= "boolean" and tonumber(v) or nil
	end
	host.strictNumber = number
	-- A value as the casting style takes it, or an error.
	local function cast(n, want, v)
		if v == nil then
			error(`Argument {n} missing or nil`, 0)
		elseif want == "number" then
			return host.castNumber(v) or error(`Unable to cast {castName(v)} to float`, 0)
		elseif typeof(v) ~= want then
			error(`Unable to cast {castName(v)} to {ENGINE[want] or want}`, 0)
		end
		return v
	end
	host.castArgument = cast

	-- Each maker takes the library's method and gives the checked one.
	local function none(kind, name, native)
		return function(self)
			own(kind, name, self)
			return native(self)
		end
	end
	local function one(kind, name, native, want)
		return function(self, ...)
			own(kind, name, self)
			local a = ...
			if typeof(a) ~= want then
				bad(2, want, select("#", ...) + 1, a)
			end
			return native(self, a)
		end
	end
	-- Any number of values of one type. Without any, a method gives alone(self).
	local function many(kind, name, native, want, alone)
		return function(self, ...)
			own(kind, name, self)
			local n = select("#", ...)
			for i = 1, n do
				local v = select(i, ...)
				if typeof(v) ~= want then
					bad(i + 1, want, n + 1, v)
				end
			end
			if n == 0 and alone then
				return alone(self)
			end
			return native(self, ...)
		end
	end
	local function casts(kind, name, native, want)
		return function(self, a)
			mine(kind, self)
			return native(self, cast(2, want, a))
		end
	end
	local function lerps(kind, name, native)
		return function(self, other, alpha)
			mine(kind, self)
			return native(self, cast(2, kind, other), cast(3, "number", alpha))
		end
	end
	-- Two or three arguments, counting the value itself. More do no harm.
	local function pair(kind, name, native, wording, third, limit)
		return function(...)
			local self, other, extra = ...
			local n = select("#", ...) - 1
			if n < 1 then
				error(`Invalid number of arguments: {n + 1}, {kind}.{name} {wording}`, 0)
			end
			own(kind, name, self)
			if typeof(other) ~= kind then
				bad(2, kind, n + 1, other)
			elseif third == "number" then
				if n >= 2 then
					extra = number(extra) or bad(3, third, n + 1, extra)
					if limit and (extra < 0 or extra > limit) then
						error("The eps value provided to FuzzyEq should be a small positive value <= 0.1", 0)
					end
				end
			elseif extra ~= nil and typeof(extra) ~= third then
				bad(3, third, n + 1, extra)
			end
			return native(self, other, extra)
		end
	end
	local zero = Vector3.zero

	-- Older spellings are named as they were called.
	local OLD = { Vector3 = { FuzzyEq = "isClose" }, CFrame = { GetComponents = "components" } }
	local function install(kind, sample)
		local list, old = {}, OLD[kind] or {}
		methods[kind] = list
		return function(name, maker, ...)
			local native = host.math[kind] and host.math[kind][name] or (sample :: any)[name]
			list[name] = maker(kind, name, native, ...)
			local before = old[name] or string.lower(string.sub(name, 1, 1)) .. string.sub(name, 2)
			if pcall(function()
				return (sample :: any)[before]
			end) then
				list[before] = maker(kind, before, native, ...)
			end
		end
	end

	local v3 = install("Vector3", zero)
	for _, name in { "Abs", "Ceil", "Floor", "Sign" } do
		v3(name, none)
	end
	v3("Dot", one, "Vector3")
	v3("Cross", one, "Vector3")
	v3("Max", many, "Vector3")
	v3("Min", many, "Vector3")
	v3("Angle", pair, "expect 2 or 3", "Vector3")
	v3("Lerp", function(_, name, native)
		return function(self, ...)
			own("Vector3", name, self)
			local other, alpha = ...
			if typeof(other) ~= "Vector3" then
				bad(2, "Vector3", select("#", ...) + 1, other)
			end
			return native(self, other, number(alpha) or bad(3, "number", select("#", ...) + 1, alpha))
		end
	end)
	-- Any tolerance does, unlike for the other types.
	v3("FuzzyEq", function(_, name, native)
		return function(self, ...)
			own("Vector3", name, self)
			local other, near = ...
			if typeof(other) ~= "Vector3" then
				bad(2, "Vector3", select("#", ...) + 1, other)
			end
			return native(self, other, number(near))
		end
	end)

	local v2 = install("Vector2", Vector2.zero)
	for _, name in { "Abs", "Ceil", "Floor", "Sign" } do
		v2(name, none)
	end
	v2("Dot", casts, "Vector2")
	v2("Cross", casts, "Vector2")
	v2("Lerp", lerps)
	v2("Max", many, "Vector2")
	v2("Min", many, "Vector2")
	v2("Angle", pair, "expects 2 or 3.", "boolean")
	v2("FuzzyEq", pair, "expects 2 or 3.", "number", 0.1)

	local cf = install("CFrame", CFrame.identity)
	cf("Lerp", lerps)
	cf("ToWorldSpace", many, "CFrame", function(self)
		return self
	end)
	cf("ToObjectSpace", many, "CFrame", function(self)
		return self:Inverse()
	end)
	cf("PointToWorldSpace", many, "Vector3", function(self)
		return self.Position
	end)
	cf("PointToObjectSpace", many, "Vector3", function(self)
		return self:Inverse().Position
	end)
	for _, name in { "VectorToWorldSpace", "VectorToObjectSpace" } do
		cf(name, many, "Vector3", function()
			return zero
		end)
	end
	cf("FuzzyEq", pair, "expects 2 or 3.", "number", 0.1)
	cf("AngleBetween", function(kind, name, native)
		return function(...)
			local n, self, other = select("#", ...), ...
			if n ~= 2 then
				error(`Invalid number of arguments. CFrame:AngleBetween expected 2, got {n}.`, 0)
			end
			own(kind, name, self)
			if typeof(other) ~= "CFrame" then
				bad(2, "CFrame", 2, other)
			end
			return native(self, other)
		end
	end)
	cf("ToEulerAngles", function(kind, name, native)
		return function(self, ...)
			own(kind, name, self)
			if select("#", ...) == 0 then
				return native(self)
			end
			return native(self, host.itemOf(Enum.RotationOrder, (...)).Name)
		end
	end)
	for _, name in { "Orthonormalize", "GetComponents", "ToEulerAnglesXYZ", "ToEulerAnglesYXZ", "ToOrientation", "ToAxisAngle" } do
		cf(name, none)
	end
	cf("Inverse", function(kind, _, native)
		return function(self)
			mine(kind, self)
			return native(self)
		end
	end)

	-- The library's arithmetic for these differs from Roblox's in the last digits.
	local mix = host.math.mix
	host.math.Color3 = {
		Lerp = function(a, b, alpha)
			return Color3.new(mix(alpha, a.R, b.R, a.G, b.G, a.B, b.B))
		end,
		ToHSV = function(a)
			return host.math.hsv(a.R, a.G, a.B)
		end,
	}
	host.math.UDim2 = {
		Lerp = function(a, b, alpha)
			local x, y, p, q = a.X, a.Y, b.X, b.Y
			local xs, xo, ys, yo =
				mix(alpha, x.Scale, p.Scale, x.Offset, p.Offset, y.Scale, q.Scale, y.Offset, q.Offset)
			return UDim2.new(xs, math.round(xo), ys, math.round(yo))
		end,
	}
	host.math.Ray = {
		ClosestPoint = function(a, point)
			return (host.math.nearest(a.Origin, a.Direction, point))
		end,
		Distance = function(a, point)
			return select(2, host.math.nearest(a.Origin, a.Direction, point))
		end,
	}
	local color = install("Color3", Color3.new())
	color("Lerp", lerps)
	color("ToHSV", none)
	color("ToHex", none)
	install("UDim2", UDim2.new())("Lerp", lerps)
	local ray = install("Ray", Ray.new(zero, zero))
	ray("ClosestPoint", one, "Vector3")
	ray("Distance", one, "Vector3")
	install("Region3", Region3.new(zero, zero))("ExpandToGrid", function(kind, _, native)
		return function(self, size)
			mine(kind, self)
			size = cast(2, "number", size)
			if not (size > 0 and size < math.huge) then
				error("Resolution has to be a positive number", 0)
			end
			return native(self, size)
		end
	end)
end
