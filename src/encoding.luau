-- EncodingService: Base64, hashes and Zstandard compression of buffers, on the
-- byte helpers in encoding.rs. Nothing yields.
return function(host)
	local method = host.method
	local function bufferArg(v, n)
		if type(v) ~= "buffer" then
			error(`Unable to cast {typeof(v)} to buffer`, 3)
		end
		return v
	end
	local function enumArg(v, enum)
		if typeof(v) == "EnumItem" and v.EnumType == enum then
			return v
		end
		for _, item in enum:GetEnumItems() do
			if item.Name == v or item.Value == v then
				return item
			end
		end
		error(`Unable to cast {typeof(v)} to token`, 3)
	end
	method("EncodingService", "Base64Encode", function(_, input)
		return host.base64Encode(bufferArg(input))
	end)
	method("EncodingService", "Base64Decode", function(_, input)
		local out = host.base64Decode(bufferArg(input))
		if out == nil then
			error("Failed to decode Base64 data", 2)
		end
		return out
	end)
	method("EncodingService", "ComputeStringHash", function(_, input, algorithm)
		if type(input) == "number" then
			input = tostring(input)
		elseif type(input) ~= "string" then
			error(`Unable to cast {typeof(input)} to string`, 2)
		end
		return host.hashBytes(input, enumArg(algorithm, Enum.HashAlgorithm).Name)
	end)
	method("EncodingService", "ComputeBufferHash", function(_, input, algorithm)
		local name = enumArg(algorithm, Enum.HashAlgorithm).Name
		return buffer.fromstring(host.hashBytes(buffer.tostring(bufferArg(input)), name))
	end)
	-- Zstandard takes levels -7 to 22; the default is 1.
	method("EncodingService", "CompressBuffer", function(_, input, algorithm, level)
		bufferArg(input)
		enumArg(algorithm, Enum.CompressionAlgorithm)
		if level == nil then
			level = 1
		elseif type(level) ~= "number" then
			error(`Unable to cast {typeof(level)} to int`, 2)
		end
		level = math.floor(level)
		if level < -7 or level > 22 then
			error(`Compression level {level} is out of range for Zstd: use -7 to 22`, 2)
		end
		return host.zstdCompress(input, level)
	end)
	method("EncodingService", "GetDecompressedBufferSize", function(_, input, algorithm)
		bufferArg(input)
		enumArg(algorithm, Enum.CompressionAlgorithm)
		return host.zstdSize(input)
	end)
	method("EncodingService", "DecompressBuffer", function(_, input, algorithm)
		bufferArg(input)
		enumArg(algorithm, Enum.CompressionAlgorithm)
		local out = host.zstdDecompress(input)
		if out == nil then
			error("Failed to decompress buffer: the data is invalid, has no decompressed size or is larger than 1GB", 2)
		end
		return out
	end)
end
