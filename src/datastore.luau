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
			request("GetAsync")
			stats.succeeded += 1
			return copy(values[k])
		end
		function store:SetAsync(k, v)
			local snapshot = copy(v)
			request("SetAsync")
			values[k] = snapshot
			stats.succeeded += 1
		end
		function store:RemoveAsync(k)
			request("RemoveAsync")
			local old = values[k]
			values[k] = nil
			stats.succeeded += 1
			return old
		end
		function store:UpdateAsync(k, fn)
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
			if value ~= nil then
				values[k] = copy(value)
			end
			stats.succeeded += 1
			return value
		end
		function store:IncrementAsync(k, delta)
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
			request("GetAsync")
			stats.succeeded += 1
			return values[k]
		end
		function store:SetAsync(k, v)
			checkInteger(v, "OrderedDataStore value")
			request("SetAsync")
			values[k] = v
			stats.succeeded += 1
		end
		function store:RemoveAsync(k)
			request("RemoveAsync")
			local old = values[k]
			values[k] = nil
			stats.succeeded += 1
			return old
		end
		function store:UpdateAsync(k, fn)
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
				return tostring(a.key) < tostring(b.key)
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
