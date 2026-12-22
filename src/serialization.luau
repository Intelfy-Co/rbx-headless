-- SerializationService SerializeValue and DeserializeValue, in the bytes Studio wrote
-- on 2026-12-22: a type byte, then the value, little-endian. Nothing yields.
return function(host, env)
	local method = host.method
	local DEPTH, ENTRIES, BYTES = 100, 250000, 4 * 1024 * 1024
	local PREFIX = "SerializationService:SerializeValue: "

	-- The bit of a SecurityCapabilities value that each capability sets. Two pairs share
	-- one, which reads back as the first.
	local BITS = {
		{ "Plugin", 0 }, { "LocalUser", 1 }, { "WritePlayer", 2 }, { "RobloxScript", 3 }, { "RobloxEngine", 4 },
		{ "RunClientScript", 8 }, { "RunServerScript", 9 }, { "AccessOutsideWrite", 11 }, { "Unassigned", 15 },
		{ "AssetRequire", 16 }, { "LoadUnownedAsset", 16 }, { "LoadString", 17 }, { "ScriptGlobals", 18 },
		{ "CreateInstances", 19 }, { "Basic", 20 }, { "Audio", 21 }, { "DataStore", 22 }, { "Network", 23 },
		{ "Physics", 24 }, { "UI", 25 }, { "CSG", 26 }, { "Chat", 27 }, { "Animation", 28 }, { "Avatar", 29 },
		{ "AvatarAppearance", 29 }, { "Input", 30 }, { "Environment", 31 }, { "RemoteEvent", 32 }, { "LegacySound", 33 },
		{ "Players", 34 }, { "CapabilityControl", 35 }, { "AssetRead", 36 }, { "AssetManagement", 37 },
		{ "DynamicGeneration", 38 }, { "PlatformAvatarEditing", 39 }, { "AssetCreateUpdate", 40 }, { "Capture", 41 },
		{ "SensitiveInput", 42 }, { "Monetization", 43 }, { "LoadOwnedAsset", 44 }, { "Social", 45 },
		{ "ServerCommunication", 46 }, { "Logging", 47 }, { "PromptExternalPurchase", 48 }, { "Groups", 49 },
		{ "Teleport", 50 }, { "Consequences", 51 }, { "Material", 52 }, { "AvatarBehavior", 53 }, { "RemoteCommand", 59 },
		{ "InternalTest", 60 }, { "PluginOrOpenCloud", 61 }, { "Assistant", 62 },
	}
	local function pack(format, ...)
		return string.pack("<" .. format, ...)
	end
	local function vector(v)
		return pack("fff", v.X, v.Y, v.Z)
	end
	local function udim2(v)
		return pack("fi4fi4", v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset)
	end
	local function flags(v, names)
		local n = 0
		for i, name in names do
			if v[name] then
				n += 2 ^ (i - 1)
			end
		end
		return pack("I4", n)
	end
	local AXES = { "X", "Y", "Z" }
	local FACES = { "Right", "Top", "Back", "Left", "Bottom", "Front" }
	-- A rotation onto the axes is one byte, by which way its X and Y axes point.
	local NORMALS = { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis, -Vector3.xAxis, -Vector3.yAxis, -Vector3.zAxis }
	local function numberKey(k)
		return pack("fff", k.Envelope, k.Time, k.Value)
	end
	local function colorKey(k)
		return pack("fffff", 0, k.Time, k.Value.R, k.Value.G, k.Value.B)
	end
	local function keys(list, write)
		local parts = { pack("I4", #list) }
		for _, k in list do
			table.insert(parts, write(k))
		end
		return table.concat(parts)
	end
	-- Each datatype's byte and writer; `text` adds a counted string.
	local WRITE = {
		boolean = { 3, function(v)
			return pack("B", if v then 1 else 0)
		end },
		number = { 6, function(v)
			return pack("d", v)
		end },
		string = { 2, function(v, text)
			return text(v)
		end },
		buffer = { 40, function(v, text)
			return text(buffer.tostring(v))
		end },
		UDim = { 9, function(v)
			return pack("fi4", v.Scale, v.Offset)
		end },
		UDim2 = { 10, udim2 },
		Ray = { 11, function(v)
			return vector(v.Origin) .. vector(v.Direction)
		end },
		Faces = { 12, function(v)
			return flags(v, FACES)
		end },
		Axes = { 13, function(v)
			return flags(v, AXES)
		end },
		BrickColor = { 14, function(v)
			return pack("I4", v.Number)
		end },
		Color3 = { 15, function(v)
			return pack("fff", v.R, v.G, v.B)
		end },
		Vector2 = { 16, function(v)
			return pack("ff", v.X, v.Y)
		end },
		Vector3 = { 17, vector },
		Vector2int16 = { 18, function(v)
			return pack("hh", v.X, v.Y)
		end },
		Vector3int16 = { 19, function(v)
			return pack("hhh", v.X, v.Y, v.Z)
		end },
		CFrame = { 20, function(v)
			local x, y = table.find(NORMALS, v.XVector), table.find(NORMALS, v.YVector)
			if x and y and table.find(NORMALS, v.ZVector) then
				return vector(v.Position) .. pack("B", (x - 1) * 6 + y)
			end
			return pack("fffBfffffffff", v.X, v.Y, v.Z, 0, select(4, v:GetComponents()))
		end },
		EnumItem = { 21, function(v, text)
			return text((string.gsub(tostring(v.EnumType), "^Enum%.", ""))) .. pack("I4", v.Value)
		end },
		NumberSequence = { 23, function(v)
			return keys(v.Keypoints, numberKey)
		end },
		NumberSequenceKeypoint = { 24, numberKey },
		ColorSequence = { 25, function(v)
			return keys(v.Keypoints, colorKey)
		end },
		ColorSequenceKeypoint = { 26, colorKey },
		NumberRange = { 27, function(v)
			return pack("ff", v.Min, v.Max)
		end },
		Rect = { 28, function(v)
			return pack("ffff", v.Min.X, v.Min.Y, v.Max.X, v.Max.Y)
		end },
		PhysicalProperties = { 29, function(v)
			return pack("Bffffff", 1, v.Density, v.Friction, v.Elasticity, v.FrictionWeight, v.ElasticityWeight, v.AcousticAbsorption)
		end },
		Region3 = { 31, function(v)
			local half = v.Size / 2
			return vector(v.CFrame.Position - half) .. vector(v.CFrame.Position + half)
		end },
		Region3int16 = { 32, function(v)
			return pack("hhhhhh", v.Min.X, v.Min.Y, v.Min.Z, v.Max.X, v.Max.Y, v.Max.Z)
		end },
		-- Studio also writes the path of a built-in font's file, empty here.
		Font = { 33, function(v, text)
			return pack("I2B", v.Weight.Value, v.Style.Value) .. text(v.Family) .. text("")
		end },
		SecurityCapabilities = { 34, function(v)
			local words = { 0, 0 }
			for _, pair in BITS do
				if v:Contains(Enum.SecurityCapability[pair[1]]) then
					local word = pair[2] // 32 + 1
					words[word] = bit32.bor(words[word], bit32.lshift(1, pair[2] % 32))
				end
			end
			return pack("I4I4", words[1], words[2])
		end },
		Path2DControlPoint = { 35, function(v)
			return udim2(v.Position) .. udim2(v.LeftTangent) .. udim2(v.RightTangent)
		end },
		TweenInfo = { 36, function(v)
			return pack(
				"ffi4I4I4B",
				v.Time,
				v.DelayTime,
				v.RepeatCount,
				v.EasingStyle.Value,
				v.EasingDirection.Value,
				if v.Reverses then 1 else 0
			)
		end },
	}
	local function formatArg(format)
		if format == nil then
			return
		elseif typeof(format) ~= "EnumItem" or format.EnumType ~= Enum.SerializationFormat then
			error(`Unable to cast {typeof(format)} to SerializationFormat`, 3)
		elseif format ~= Enum.SerializationFormat.Binary then
			error(`SerializationFormat {format.Name} is not supported`, 3)
		end
	end

	local function serialize(root)
		local parts, entries, bytes, open = {}, 0, 0, {}
		local function count(n)
			entries += n
			if entries > ENTRIES then
				error(`{PREFIX}value has more than the maximum of {ENTRIES} table entries`, 0)
			end
		end
		local function text(s)
			bytes += #s
			if bytes > BYTES then
				error(`{PREFIX}value has more than the maximum of {BYTES} bytes of strings, buffers and keys`, 0)
			end
			return pack("I4", #s) .. s
		end
		local function write(v, depth)
			if type(v) ~= "table" then
				local entry = WRITE[typeof(v)]
				if v == nil then
					table.insert(parts, "\1")
				elseif not entry then
					error(PREFIX .. "value contains a type that cannot be serialized", 0)
				else
					table.insert(parts, string.char(entry[1]))
					table.insert(parts, entry[2](v, text))
				end
				return
			elseif open[v] then
				error("tables cannot be cyclic", 0)
			elseif depth > DEPTH then
				error(`{PREFIX}value has tables nested deeper than the maximum of {DEPTH}`, 0)
			end
			open[v] = true
			-- A table with a first entry, or none, is an array and loses its other keys.
			if rawget(v, 1) ~= nil or next(v) == nil then
				local n = rawlen(v)
				count(n)
				table.insert(parts, "\7" .. pack("I4", n))
				for i = 1, n do
					write(rawget(v, i), depth + 1)
				end
			else
				local names, values = {}, {}
				for k, x in next, v do
					if type(k) == "number" then
						k = string.format("%d", if k < 0 then math.ceil(k) else math.floor(k))
					elseif type(k) ~= "string" then
						error("Invalid table key type used", 0)
					end
					if values[k] == nil then
						table.insert(names, k)
					end
					values[k] = x
				end
				table.sort(names)
				count(#names)
				table.insert(parts, "\8" .. pack("I4", #names))
				for _, k in names do
					table.insert(parts, text(k))
					write(values[k], depth + 1)
				end
			end
			open[v] = nil
		end
		write(root, 1)
		return buffer.fromstring(table.concat(parts))
	end

	local function deserialize(data)
		local at, entries, held = 1, 0, 0
		local function read(format)
			format = "<" .. format
			if at + string.packsize(format) - 1 > #data then
				error("Unexpected end of file while reading bytes", 0)
			end
			local out = table.pack(string.unpack(format, data, at))
			at = out[out.n]
			return table.unpack(out, 1, out.n - 1)
		end
		-- A count of things that take at least `size` bytes each.
		local function length(size)
			local n = read("I4")
			if n * size > #data - at + 1 then
				error("VariantSerializer length exceeds remaining data", 0)
			end
			return n
		end
		local function text()
			local n = length(1)
			held += n
			if held > BYTES then
				error("VariantSerializer strings exceed the maximum length", 0)
			end
			local s = string.sub(data, at, at + n - 1)
			at += n
			return s
		end
		local function vec()
			return Vector3.new(read("fff"))
		end
		local function bool()
			local b = read("B")
			if b > 1 then
				error("VariantSerializer bool is not 0 or 1", 0)
			end
			return b == 1
		end
		local function dim2()
			return UDim2.new(read("fi4fi4"))
		end
		local function set(names)
			local n, out = read("I4"), {}
			for i, name in names do
				if bit32.btest(n, 2 ^ (i - 1)) then
					table.insert(out, name)
				end
			end
			return out
		end
		local function item(enum, value)
			local ok, found = pcall(function()
				return (Enum :: any)[enum]:FromValue(value)
			end)
			return if ok then found else nil
		end
		local function numberPoint()
			local envelope, time, value = read("fff")
			return NumberSequenceKeypoint.new(time, value, envelope)
		end
		local function colorPoint()
			local _, time, r, g, b = read("fffff")
			return ColorSequenceKeypoint.new(time, Color3.new(r, g, b))
		end
		local function points(size, fn)
			local list = {}
			for i = 1, length(size) do
				list[i] = fn()
			end
			return list
		end
		local value
		local function entriesOf(size)
			local n = length(size)
			entries += n
			if entries > ENTRIES then
				error("VariantSerializer entries exceed the maximum count", 0)
			end
			return n
		end
		local READ = {
			[1] = function()
				return nil
			end,
			[2] = text,
			[3] = bool,
			[4] = function()
				return (read("i4"))
			end,
			[5] = function()
				return (read("f"))
			end,
			[6] = function()
				return (read("d"))
			end,
			[7] = function(depth)
				local n = entriesOf(1)
				local out = table.create(n)
				for i = 1, n do
					out[i] = value(depth + 1)
				end
				return out
			end,
			[8] = function(depth)
				local out = {}
				for _ = 1, entriesOf(5) do
					local k = text()
					out[k] = value(depth + 1)
				end
				return out
			end,
			[9] = function()
				return UDim.new(read("fi4"))
			end,
			[10] = dim2,
			[11] = function()
				return env.Ray.new(vec(), vec())
			end,
			[12] = function()
				local out = {}
				for i, name in set(FACES) do
					out[i] = (Enum.NormalId :: any)[name]
				end
				return Faces.new(table.unpack(out))
			end,
			[13] = function()
				local out = {}
				for i, name in set(AXES) do
					out[i] = (Enum.Axis :: any)[name]
				end
				return Axes.new(table.unpack(out))
			end,
			[14] = function()
				return BrickColor.new(read("I4"))
			end,
			[15] = function()
				return Color3.new(read("fff"))
			end,
			[16] = function()
				return Vector2.new(read("ff"))
			end,
			[17] = vec,
			[18] = function()
				return Vector2int16.new(read("hh"))
			end,
			[19] = function()
				return Vector3int16.new(read("hhh"))
			end,
			[20] = function()
				local p, id = vec(), read("B")
				if id == 0 then
					return CFrame.new(p.X, p.Y, p.Z, read("fffffffff"))
				end
				local x, y = NORMALS[(id - 1) // 6 + 1], NORMALS[(id - 1) % 6 + 1]
				if not x or x:Dot(y) ~= 0 then
					error("VariantSerializer CFrame orientation is invalid", 0)
				end
				return CFrame.fromMatrix(p, x, y)
			end,
			[21] = function()
				local enum = text()
				return item(enum, read("I4"))
			end,
			[23] = function()
				return NumberSequence.new(points(12, numberPoint))
			end,
			[24] = numberPoint,
			[25] = function()
				return ColorSequence.new(points(20, colorPoint))
			end,
			[26] = colorPoint,
			[27] = function()
				return NumberRange.new(read("ff"))
			end,
			[28] = function()
				return Rect.new(read("ffff"))
			end,
			[29] = function()
				bool()
				return env.PhysicalProperties.new(read("ffffff"))
			end,
			[31] = function()
				return Region3.new(vec(), vec())
			end,
			[32] = function()
				return Region3int16.new(Vector3int16.new(read("hhh")), Vector3int16.new(read("hhh")))
			end,
			[33] = function()
				local weight, style = read("I2B")
				local family = text()
				text()
				return Font.new(family, item("FontWeight", weight), item("FontStyle", style))
			end,
			[34] = function()
				local words, list, taken = { read("I4I4") }, {}, {}
				for _, pair in BITS do
					local bit = pair[2]
					if not taken[bit] and bit32.btest(words[bit // 32 + 1], bit32.lshift(1, bit % 32)) then
						taken[bit] = true
						table.insert(list, Enum.SecurityCapability[pair[1]])
					end
				end
				return env.SecurityCapabilities.new(table.unpack(list))
			end,
			[35] = function()
				return env.Path2DControlPoint.new(dim2(), dim2(), dim2())
			end,
			[36] = function()
				local time, delay, count, style, direction = read("ffi4I4I4")
				return env.TweenInfo.new(time, item("EasingStyle", style), item("EasingDirection", direction), count, bool(), delay)
			end,
			[40] = function()
				return buffer.fromstring(text())
			end,
		}
		function value(depth)
			local kind = read("B")
			local fn = READ[kind]
			if not fn then
				error("Unknown serialization type", 0)
			elseif (kind == 7 or kind == 8) and depth > DEPTH then
				error("VariantSerializer nesting exceeds the maximum depth", 0)
			end
			return fn(depth)
		end
		local result = value(1)
		if at <= #data then
			error("SerializationService:DeserializeValue: buffer has data after the serialized value", 0)
		end
		return result
	end

	method("SerializationService", "SerializeValue", function(_, v, format)
		if v == nil then
			error("Argument 1 missing or nil", 2)
		end
		formatArg(format)
		local ok, out = pcall(serialize, v)
		if not ok then
			error(out, 2)
		end
		return out
	end)
	method("SerializationService", "DeserializeValue", function(_, data, format)
		if data == nil then
			error("Argument 1 missing or nil", 2)
		elseif type(data) ~= "buffer" then
			error(`Unable to cast {typeof(data)} to buffer`, 2)
		end
		formatArg(format)
		local ok, out = pcall(deserialize, buffer.tostring(data))
		if not ok then
			error(out, 2)
		end
		return out
	end)
end
