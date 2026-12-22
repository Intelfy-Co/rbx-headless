-- Members Roblox adds to Luau's own libraries: utf8 graphemes and normal forms,
-- buffer vectors, debug's profiler labels and memory categories, and
-- coroutine.finally.
return function(host, env, phases)
	-- Errors name the script that called the library function.
	local function argument(n, name, want, got)
		error(
			if got == nil
				then `missing argument #{n} to '{name}' ({want} expected)`
				else `invalid argument #{n} to '{name}' ({want} expected, got {typeof(got)})`,
			3
		)
	end
	local function extend(name, members)
		local library = table.clone(rawget(env, name) or getfenv(0)[name])
		for key, member in members do
			library[key] = member
		end
		env[name] = table.freeze(library)
	end

	local function text(value, name)
		if type(value) == "number" then
			return tostring(value)
		end
		return value
	end
	local function normalize(name, compose)
		return function(str)
			str = text(str)
			if type(str) ~= "string" then
				argument(1, name, "string", str)
			end
			return host.normalizeText(str, compose) or error("Invalid UTF-8", 2)
		end
	end
	extend("utf8", {
		nfcnormalize = normalize("nfcnormalize", true),
		nfdnormalize = normalize("nfdnormalize", false),
		-- Yields the first and last byte of each grapheme cluster.
		graphemes = function(str, i, j)
			str = text(str)
			if type(str) ~= "string" then
				argument(1, "graphemes", "string", str)
			end
			local function place(value, n, default)
				if value == nil then
					return default
				end
				local at = tonumber(value) or argument(n, "graphemes", "number", value)
				at = if at < 0 then math.ceil(at) + #str + 1 else math.floor(at)
				return math.clamp(at, 0, #str)
			end
			local from, to = math.max(1, place(i, 2, 1)), place(j, 3, #str)
			local spans = if from > to then {} else host.graphemes(str, from, to) or error("Invalid UTF-8", 2)
			local at = -1
			return function()
				at += 2
				return spans[at], spans[at + 1]
			end
		end,
	})

	-- Vectors are read and written as two or three 32-bit floats in a row.
	local function reads(name, count)
		return function(b, offset)
			if type(b) ~= "buffer" then
				argument(1, name, "buffer", b)
			elseif not tonumber(offset) then
				argument(2, name, "number", offset)
			elseif offset < 0 or offset + count * 4 > buffer.len(b) then
				error("buffer access out of bounds", 2)
			end
			return Vector3.new(
				buffer.readf32(b, offset),
				buffer.readf32(b, offset + 4),
				if count == 3 then buffer.readf32(b, offset + 8) else 0
			)
		end
	end
	local function writes(name, count)
		return function(b, offset, value)
			if type(b) ~= "buffer" then
				argument(1, name, "buffer", b)
			elseif not tonumber(offset) then
				argument(2, name, "number", offset)
			elseif typeof(value) ~= "Vector3" and type(value) ~= "vector" then
				argument(3, name, "vector", value)
			elseif offset < 0 or offset + count * 4 > buffer.len(b) then
				error("buffer access out of bounds", 2)
			end
			buffer.writef32(b, offset, value.X)
			buffer.writef32(b, offset + 4, value.Y)
			if count == 3 then
				buffer.writef32(b, offset + 8, value.Z)
			end
		end
	end
	extend("buffer", {
		readvectorf32x2 = reads("readvectorf32x2", 2),
		readvectorf32x3 = reads("readvectorf32x3", 3),
		writevectorf32x2 = writes("writevectorf32x2", 2),
		writevectorf32x3 = writes("writevectorf32x3", 3),
	})

	-- Profiler labels time nothing here. A thread's memory category is its script's
	-- name until the script sets one.
	local categories = setmetatable({}, { __mode = "k" })
	local function category()
		local set = categories[coroutine.running()]
		if set then
			return set
		end
		local source = debug.info(3, "s") or ""
		return string.match(string.gsub(source, "%.luau?$", ""), "([^%./\\]+)$") or source
	end
	extend("debug", {
		profilebegin = function(label)
			label = text(label)
			if type(label) ~= "string" then
				argument(1, "profilebegin", "string", label)
			end
		end,
		profileend = function() end,
		getmemorycategory = function()
			return category()
		end,
		setmemorycategory = function(tag)
			tag = text(tag)
			if type(tag) ~= "string" then
				argument(1, "setmemorycategory", "string", tag)
			end
			local old = category()
			categories[coroutine.running()] = tag
			return old
		end,
		resetmemorycategory = function()
			categories[coroutine.running()] = nil
		end,
		dumpcodesize = function()
			error("dumpcodesize can only be called from CommandBar", 0)
		end,
	})

	-- coroutine.finally's callbacks run once, last registered first, when their
	-- coroutine returns, fails or is closed.
	local finals = setmetatable({}, { __mode = "k" })
	local function settle(co, status, ...)
		local callbacks = finals[co]
		finals[co] = nil
		for i = #callbacks, 1, -1 do
			callbacks[i](status, ...)
		end
	end
	-- What a resume or close returns once the callbacks ran: its own results, or a
	-- callback's error.
	local function after(co, results, status, ...)
		local ran, err = pcall(settle, co, status, ...)
		if not ran then
			return false, err
		end
		return table.unpack(results, 1, results.n)
	end
	local base = rawget(env, "coroutine") or coroutine
	local function resumed(co, results)
		if finals[co] and coroutine.status(co) == "dead" then
			if results[1] then
				return after(co, results, "finished", table.unpack(results, 2, results.n))
			end
			return after(co, results, "error", results[2])
		end
		return table.unpack(results, 1, results.n)
	end
	-- The scheduler tells when a thread it resumed or cancelled ended.
	function phases.settled(co, results)
		if finals[co] then
			env.task.spawn(function()
				if results then
					settle(co, if results[1] then "finished" else "error", table.unpack(results, 2, results.n))
				else
					settle(co, "cancelled")
				end
			end)
		end
	end
	extend("coroutine", {
		finally = function(co, callback)
			if type(co) ~= "thread" then
				argument(1, "finally", "thread", co)
			end
			local meta = type(callback) == "table" and getmetatable(callback)
			if type(callback) ~= "function" and not (type(meta) == "table" and meta.__call) then
				argument(2, "finally", "function", callback)
			elseif coroutine.status(co) == "dead" then
				error("cannot register a callback on a dead coroutine", 2)
			end
			finals[co] = finals[co] or {}
			table.insert(finals[co], callback)
		end,
		resume = function(co, ...)
			return resumed(co, table.pack(base.resume(co, ...)))
		end,
		close = function(co)
			local results = table.pack(base.close(co))
			if finals[co] then
				return after(co, results, "cancelled")
			end
			return table.unpack(results, 1, results.n)
		end,
		wrap = function(fn)
			-- The closure's own thread is known only from inside it.
			local co
			local call = base.wrap(function(...)
				co = coroutine.running()
				return fn(...)
			end)
			return function(...)
				local results = table.pack(pcall(call, ...))
				if co and finals[co] and coroutine.status(co) == "dead" then
					results = table.pack(resumed(co, results))
				end
				if not results[1] then
					-- As Luau's own, a message gains the caller's position.
					error(results[2], if type(results[2]) == "string" then 2 else 0)
				end
				return table.unpack(results, 2, results.n)
			end
		end,
	})
end
