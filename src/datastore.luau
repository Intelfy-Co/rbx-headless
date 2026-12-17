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
			table.find({ "GetAsync", "SetAsync", "UpdateAsync", "RemoveAsync", "IncrementAsync" }, operation),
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
end
