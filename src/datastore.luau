-- Every worker owns a private store and an independent fault generator.
return function(host, headless, clock, sleep, cancel)
	local stores, requests = {}, {}
	local cfg = { errorRate = 0, latencyMs = 0, outage = 0, budget = 0 }
	local untilTime = 0
	local state = host.seed % 2147483646 + 1
	-- Mix consecutive seeds before making the first fault decision.
	for _ = 1, 4 do
		state = state * 48271 % 2147483647
	end
	local stats = { attempts = 0, succeeded = 0, outage = 0, throttled = 0, injected = 0 }
	local planned = {}
	local api = {}
	headless.datastore = api

	function api.configure(options)
		local nextConfig = table.clone(cfg)
		for key, value in options do
			assert(cfg[key] ~= nil, "Unknown DataStore setting: " .. key)
			assert(type(value) == "number" and value >= 0 and value < math.huge, "Invalid " .. key)
			nextConfig[key] = value
		end
		assert(nextConfig.errorRate <= 1, "errorRate must be between 0 and 1")
		assert(nextConfig.budget % 1 == 0, "budget must be an integer")
		if options.outage ~= nil then
			untilTime = clock() + options.outage
		end
		cfg = nextConfig
	end
	api.configure(host.faults)

	function api.failNext(operation, count)
		assert(
			table.find(
				{ "GetAsync", "SetAsync", "UpdateAsync", "RemoveAsync", "IncrementAsync", "GetSortedAsync" },
				operation
			),
			"Unknown operation"
		)
		count = count or 1
		assert(count >= 0 and count % 1 == 0, "Expected a nonnegative integer")
		planned[operation] = count
	end
	function api.stats()
		return table.clone(stats)
	end
	local function prune()
		while requests[1] and requests[1] <= clock() - 60 do
			table.remove(requests, 1)
		end
	end
	local function remaining()
		prune()
		if cfg.budget == 0 then
			return math.huge
		end
		return math.max(0, cfg.budget - #requests)
	end
	local function request(op)
		stats.attempts += 1
		local reason
		if clock() < untilTime then
			reason = "outage"
		elseif remaining() == 0 then
			reason = "throttled"
		else
			if cfg.budget > 0 then
				table.insert(requests, clock())
			end
			state = state * 48271 % 2147483647
			if (planned[op] or 0) > 0 then
				planned[op] -= 1
				reason = "injected"
			elseif state / 2147483647 < cfg.errorRate then
				reason = "injected"
			end
		end
		if cfg.latencyMs > 0 then
			sleep(cfg.latencyMs / 1000)
		end
		if reason then
			stats[reason] += 1
			error("DataStore " .. op .. " failed: " .. reason, 3)
		end
	end

	local function copy(v, seen)
		if type(v) == "buffer" then
			local clone = buffer.create(buffer.len(v))
			buffer.copy(clone, 0, v)
			return clone
		end
		if type(v) ~= "table" then
			return v
		end
		seen = seen or {}
		assert(not seen[v], "Cyclic DataStore value")
		seen[v] = true
		local result = {}
		for k, x in v do
			result[k] = copy(x, seen)
		end
		seen[v] = nil
		return result
	end

	-- Roblox turns a number key into a string and limits the key to 50 bytes.
	local function key(k)
		if type(k) == "number" then
			k = tostring(k)
		end
		assert(type(k) == "string", "Key name must be a string")
		if k == "" then
			error("101: Key name can't be empty.", 3)
		end
		if #k > 50 then
			error("102: Key name exceeds the 50 character limit.", 3)
		end
		return k
	end
	-- Return the value as a JSON round trip stores it, or the name Roblox
	-- reports when it cannot. A table with a length keeps only its sequence;
	-- one without gets string keys. A failure names the outermost table.
	local function encode(v, seen)
		local t = type(v)
		if t == "boolean" or t == "number" then
			return v
		elseif t == "string" then
			if utf8.len(v) then
				return v
			end
			return nil, "string"
		elseif t == "buffer" then
			return copy(v)
		elseif t ~= "table" then
			return nil, if t == "function" then "Function" else typeof(v)
		end
		assert(not seen[v], "Cyclic DataStore value")
		seen[v] = true
		local result = {}
		if #v > 0 then
			for i, item in ipairs(v) do
				local stored, rejected = encode(item, seen)
				if rejected then
					return nil, "Array"
				end
				result[i] = stored
			end
		else
			for k, item in v do
				if type(k) == "number" then
					k = tostring(k)
				elseif type(k) ~= "string" then
					error("Invalid table key type used", 0)
				end
				local stored, rejected = encode(item, seen)
				if rejected or not utf8.len(k) then
					return nil, "Dictionary"
				end
				result[k] = stored
			end
		end
		seen[v] = nil
		return result
	end
	local function serialize(value)
		local stored, rejected = encode(value, {})
		if rejected then
			error(
				"104: Cannot store " .. rejected .. " in data store. Data stores can only accept valid UTF-8 characters.",
				3
			)
		end
		return stored
	end

	host.method("DataStoreService", "GetRequestBudgetForRequestType", function(self)
		assert(self.Parent == game, "DataStores are server-only")
		return remaining()
	end)
	-- Libraries such as ProfileStore configure DataStoreOptions before
	-- creating a store. Record the requested features; the in-memory store
	-- does not simulate experimental (v2) semantics.
	local experimentalFeatures = setmetatable({}, { __mode = "k" })
	host.method("DataStoreOptions", "SetExperimentalFeatures", function(self, features)
		assert(type(features) == "table", "SetExperimentalFeatures expects a table")
		experimentalFeatures[self] = copy(features)
	end)
	host.method("DataStoreService", "GetDataStore", function(self, name, scope, options)
		assert(self.Parent == game, "DataStores are server-only")
		assert(
			options == nil or (typeof(options) == "Instance" and options:IsA("DataStoreOptions")),
			"GetDataStore options must be a DataStoreOptions"
		)
		scope = scope or "global"
		stores[scope] = stores[scope] or {}
		if stores[scope][name] then
			return stores[scope][name]
		end
		local values, store = {}, {}
		function store:GetAsync(k)
			k = key(k)
			request("GetAsync")
			stats.succeeded += 1
			return copy(values[k])
		end
		function store:SetAsync(k, v)
			k = key(k)
			if v == nil then
				error("Argument 2 missing or nil", 2)
			end
			local snapshot = serialize(v)
			request("SetAsync")
			values[k] = snapshot
			stats.succeeded += 1
		end
		function store:RemoveAsync(k)
			k = key(k)
			request("RemoveAsync")
			local old = values[k]
			values[k] = nil
			stats.succeeded += 1
			return old
		end
		function store:UpdateAsync(k, fn)
			k = key(k)
			request("UpdateAsync")
			-- A yielding transform could otherwise overwrite a concurrent update.
			local co = coroutine.create(fn)
			local ok, value = coroutine.resume(co, copy(values[k]))
			if not ok then
				error(value, 2)
			end
			if coroutine.status(co) ~= "dead" then
				cancel(co)
				error("UpdateAsync transform cannot yield", 2)
			end
			-- Return what was stored, as a later GetAsync would, not the transform's table.
			if value ~= nil then
				values[k] = serialize(value)
				value = copy(values[k])
			end
			stats.succeeded += 1
			return value
		end
		function store:IncrementAsync(k, delta)
			k = key(k)
			request("IncrementAsync")
			values[k] = (values[k] or 0) + (delta or 1)
			stats.succeeded += 1
			return values[k]
		end
		stores[scope][name] = store
		return store
	end)

	-- Ordered stores hold integers only and are separate from standard stores
	-- of the same name. They share the budget, outage, latency and faults.
	local orderedStores = {}
	local function isInteger(v)
		return type(v) == "number" and v % 1 == 0
	end
	local function checkInteger(v, what)
		if not isInteger(v) then
			error(what .. " must be an integer, got " .. (if type(v) == "number" then tostring(v) else typeof(v)), 3)
		end
	end
	host.method("DataStoreService", "GetOrderedDataStore", function(self, name, scope)
		assert(self.Parent == game, "DataStores are server-only")
		scope = scope or "global"
		orderedStores[scope] = orderedStores[scope] or {}
		if orderedStores[scope][name] then
			return orderedStores[scope][name]
		end
		local values, store = {}, {}
		function store:GetAsync(k)
			k = key(k)
			request("GetAsync")
			stats.succeeded += 1
			return values[k]
		end
		function store:SetAsync(k, v)
			k = key(k)
			checkInteger(v, "OrderedDataStore value")
			request("SetAsync")
			values[k] = v
			stats.succeeded += 1
		end
		function store:RemoveAsync(k)
			k = key(k)
			request("RemoveAsync")
			local old = values[k]
			values[k] = nil
			stats.succeeded += 1
			return old
		end
		function store:UpdateAsync(k, fn)
			k = key(k)
			request("UpdateAsync")
			local co = coroutine.create(fn)
			local ok, value = coroutine.resume(co, values[k])
			if not ok then
				error(value, 2)
			end
			if coroutine.status(co) ~= "dead" then
				cancel(co)
				error("UpdateAsync transform cannot yield", 2)
			end
			if value ~= nil then
				checkInteger(value, "OrderedDataStore value")
				values[k] = value
			end
			stats.succeeded += 1
			return value
		end
		function store:IncrementAsync(k, delta)
			k = key(k)
			delta = if delta == nil then 1 else delta
			checkInteger(delta, "IncrementAsync delta")
			request("IncrementAsync")
			values[k] = (values[k] or 0) + delta
			stats.succeeded += 1
			return values[k]
		end
		-- Pages are a snapshot taken by this call. Equal values sort by key,
		-- ascending in both directions.
		function store:GetSortedAsync(ascending, pageSize, minValue, maxValue)
			pageSize = if pageSize == nil then 50 else pageSize
			if not isInteger(pageSize) or pageSize < 1 or pageSize > 100 then
				error("106: PageSize must be within a predefined range.", 2)
			elseif minValue ~= nil and not isInteger(minValue) then
				error("106: MinValue must be an integer.", 2)
			elseif maxValue ~= nil and not isInteger(maxValue) then
				error("106: MaxValue must be an integer.", 2)
			elseif minValue ~= nil and maxValue ~= nil and maxValue < minValue then
				error("107: MaxValue must be greater than or equal to MinValue.", 2)
			end
			request("GetSortedAsync")
			local entries = {}
			for k, v in values do
				if (minValue == nil or v >= minValue) and (maxValue == nil or v <= maxValue) then
					table.insert(entries, { key = k, value = v })
				end
			end
			table.sort(entries, function(a, b)
				if a.value ~= b.value then
					return if ascending then a.value < b.value else a.value > b.value
				end
				return a.key < b.key
			end)
			local first = 1
			local function finished()
				return first + pageSize > #entries
			end
			local pages = { IsFinished = finished() }
			function pages:GetCurrentPage()
				local page = {}
				for i = first, math.min(first + pageSize - 1, #entries) do
					table.insert(page, table.clone(entries[i]))
				end
				return page
			end
			-- Each further page is another GetSortedAsync request.
			function pages:AdvanceToNextPageAsync()
				if finished() then
					error("No pages to advance to.", 2)
				end
				request("GetSortedAsync")
				first += pageSize
				pages.IsFinished = finished()
				stats.succeeded += 1
			end
			stats.succeeded += 1
			return pages
		end
		orderedStores[scope][name] = store
		return store
	end)
end
