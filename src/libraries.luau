-- Members Roblox adds to Luau's own libraries: utf8 graphemes and normal forms,
-- buffer vectors, debug's profiler labels and memory categories, and
-- coroutine.finally. Its vector library works on Vector3, and it has a few globals the
-- reference does not list. Studio showed them on 2026-12-22.
return function(host, env, phases)
	-- Errors name the script that called the library function.
	-- count is how many arguments the script gave.
	local function argument(n, name, want, got, count)
		error(
			if got == nil and (count or 0) < n
				then `missing argument #{n} to '{name}' ({want} expected)`
				else `invalid argument #{n} to '{name}' ({want} expected, got {typeof(got)})`,
			3
		)
	end
	local function extend(name, members)
		local library = table.clone(rawget(env, name) or host.environment()[name])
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
		return function(...)
			local str = text((...))
			if type(str) ~= "string" then
				argument(1, name, "string", str, select("#", ...))
			end
			return host.normalizeText(str, compose) or error("String contains invalid UTF-8", 2)
		end
	end
	extend("utf8", {
		nfcnormalize = normalize("nfcnormalize", true),
		nfdnormalize = normalize("nfdnormalize", false),
		-- Yields the first and last byte of each grapheme cluster.
		graphemes = function(...)
			local str, i, j = ...
			str = text(str)
			if type(str) ~= "string" then
				argument(1, "graphemes", "string", str, select("#", ...))
			end
			local function place(value, n, default)
				if value == nil then
					return default
				end
				local at = tonumber(value) or argument(n, "graphemes", "number", value)
				return if at < 0 then math.ceil(at) + #str + 1 else math.floor(at)
			end
			-- A place before the start of the text leaves nothing to list.
			local from, to = place(i, 2, 1), place(j, 3, #str)
			local spans = if from < 0 or from > to then {} else host.graphemes(str, from, to)
			local at = -1
			return function()
				at += 2
				return spans[at], spans[at + 1]
			end
		end,
	})

	-- Vectors are read and written as two or three 32-bit floats in a row.
	local function reads(name, count)
		return function(...)
			local b, given = ...
			local offset = tonumber(given)
			if type(b) ~= "buffer" then
				argument(1, name, "buffer", b, select("#", ...))
			elseif not offset then
				argument(2, name, "number", given, select("#", ...))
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
		return function(...)
			local b, given, value = ...
			local offset = tonumber(given)
			if type(b) ~= "buffer" then
				argument(1, name, "buffer", b, select("#", ...))
			elseif not offset then
				argument(2, name, "number", given, select("#", ...))
			elseif typeof(value) ~= "Vector3" and type(value) ~= "vector" then
				argument(3, name, "vector", value, select("#", ...))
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
	-- name until the script sets one, which the threads it starts afterwards keep.
	local categories = setmetatable({}, { __mode = "k" })
	function phases.created(co)
		categories[co] = categories[coroutine.running()]
	end
	local function category()
		local set = categories[coroutine.running()]
		if set then
			return set
		end
		-- pcall may stand between a script and this.
		local level = 3
		local source = debug.info(level, "s")
		while (source == "[C]" or source == "faults") and debug.info(level + 1, "s") do
			level += 1
			source = debug.info(level, "s")
		end
		local script = rawget(host.environment(debug.info(level, "f")), "script")
		if typeof(script) == "Instance" then
			return script.Name
		end
		source = source or ""
		return string.match(string.gsub(source, "%.luau?$", ""), "([^%./\\]+)$") or source
	end
	local function off(name)
		return function()
			error(`debug.{name} is not enabled.`, 0)
		end
	end
	-- A stack without the simulator's own functions, whose chunks have no service in
	-- their names.
	local traceback = debug.traceback
	local function scripted(message, trace)
		trace = string.gsub(trace, "[^\n]+\n?", function(line)
			local chunk = string.match(line, "^(.-):%d+") or ""
			return if string.find(chunk, "[%.<]") then nil else ""
		end)
		return if message then message .. "\n" .. trace else trace
	end
	extend("debug", {
		traceback = function(...)
			local first, second, third = ...
			if type(first) == "table" then
				error("invalid argument #1 to 'traceback' (string expected, got table)", 2)
			end
			if type(first) == "thread" then
				return scripted(second, traceback(first, nil, if type(third) == "number" then third else 0))
			end
			return scripted(first, traceback(nil, (if type(second) == "number" then second else 1) + 1))
		end,
		profilebegin = function(label)
			label = text(label)
			if type(label) ~= "string" then
				if label == nil then
					error("debug.profilebegin(string) parameter must be string, got an unexpected type. Not opening profile block.", 0)
				end
				argument(1, "profilebegin", "string", label)
			end
		end,
		profileend = function() end,
		getmemorycategory = function()
			return category()
		end,
		setmemorycategory = function(...)
			local tag = text((...))
			if type(tag) ~= "string" then
				argument(1, "setmemorycategory", "string", tag, select("#", ...))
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
		dumpheap = off("dumpheap"),
		dumprefs = off("dumprefs"),
		loadmodule = off("loadmodule"),
		tracerefs = off("tracerefs"),
	})

	---- vector, whose values are Vector3s
	do
		local base = host.environment().vector
		local library = { zero = Vector3.zero, one = Vector3.one }
		for name, fn in base do
			if type(fn) ~= "function" then
				continue
			end
			library[name] = function(...)
				local args = table.pack(...)
				for i = 1, args.n do
					if typeof(args[i]) == "Vector3" then
						args[i] = base.create(args[i].X, args[i].Y, args[i].Z)
					end
				end
				local ok, result = pcall(fn, table.unpack(args, 1, args.n))
				if not ok then
					error((string.gsub(string.gsub(result, "^[^:]*:%d+: ", ""), "got vector%)$", "got Vector3)")), 2)
				end
				return if type(result) == "vector" then Vector3.new(result.x, result.y, result.z) else result
			end
		end
		env.vector = table.freeze(library)
	end

	---- Globals
	env._VERSION = "Luau"
	function env.version()
		return "0.751.0.7511598"
	end
	function env.Version()
		return env.version()
	end
	for _, name in { "stats", "Stats" } do
		env[name] = function()
			local c = host.running()
			return (if c and c.game then c.game else game):GetService("Stats")
		end
	end
	function env.ypcall(...)
		if select("#", ...) == 0 then
			error("missing argument #1", 2)
		end
		return env.pcall(...)
	end
	-- Prints the last argument in place of its own words.
	function env.printidentity(...)
		local n = select("#", ...)
		local label = "Current identity is"
		if n > 0 then
			label = text((select(n, ...)))
			label = if type(label) == "string" then label else "(null)"
		end
		host.say(`{label} 2`)
	end
	for _, name in { "PluginManager", "DebuggerManager" } do
		env[name] = function()
			error(`The current thread cannot call '{name}' (lacking capability Plugin)`, 0)
		end
	end
	local collect = collectgarbage
	function env.collectgarbage(...)
		local option = ...
		if select("#", ...) == 0 then
			error("missing argument #1 to 'collectgarbage' (string expected)", 2)
		elseif type(option) ~= "string" and type(option) ~= "number" then
			error(`invalid argument #1 to 'collectgarbage' (string expected, got {typeof(option)})`, 2)
		elseif option ~= "count" then
			error("collectgarbage must be called with 'count'; use gcinfo() instead", 2)
		end
		return collect("count")
	end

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
		create = function(fn)
			local co = base.create(fn)
			phases.created(co)
			return co
		end,
		-- What the callback is shows only when it runs.
		finally = function(...)
			local co, callback = ...
			if type(co) ~= "thread" then
				argument(1, "finally", "thread", co, select("#", ...))
			elseif select("#", ...) < 2 then
				error("missing argument #2", 2)
			elseif coroutine.status(co) == "dead" then
				error("cannot register a finalizer on dead coroutine", 0)
			end
			finals[co] = finals[co] or {}
			table.insert(finals[co], callback)
		end,
		resume = function(...)
			local co = ...
			if select("#", ...) == 0 then
				argument(1, "resume", "thread")
			end
			return resumed(co, table.pack(base.resume(...)))
		end,
		close = function(...)
			local co = ...
			if select("#", ...) == 0 then
				argument(1, "close", "thread")
			end
			local results = table.pack(base.close(co))
			if finals[co] then
				return after(co, results, "cancelled")
			end
			return table.unpack(results, 1, results.n)
		end,
		wrap = function(fn)
			-- The closure's own thread is known only from inside it.
			if type(fn) ~= "function" then
				return base.wrap(fn)
			end
			local co
			local made = categories[coroutine.running()]
			local call = base.wrap(function(...)
				co = coroutine.running()
				categories[co] = made
				return fn(...)
			end)
			return function(...)
				local results = table.pack(pcall(call, ...))
				if co and finals[co] and coroutine.status(co) == "dead" then
					finals[co] = nil
					error("cannot run finalizers from a wrapped coroutine", 2)
				end
				if not results[1] then
					-- As Luau's own, a message gains the caller's position.
					error(results[2], if type(results[2]) == "string" then 2 else 0)
				end
				return table.unpack(results, 2, results.n)
			end
		end,
	})

	-- Roblox freezes every library. An AdReward comes from AdService: the table of its
	-- name is empty.
	env.AdReward = {}
	for _, name in { "AdReward", "Random", "os", "task" } do
		local library = rawget(env, name)
		if not table.isfrozen(library) then
			table.freeze(library)
		end
	end
end
