-- Every worker owns a private store and an independent fault generator.
return function(host, headless, clock, sleep, cancel, signal)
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
	-- An approximate JSON size in bytes, counting a buffer as base64.
	local function jsonSize(v)
		local t = type(v)
		if t == "string" then
			return #v + 2
		elseif t == "buffer" then
			return 4 * math.ceil(buffer.len(v) / 3) + 30
		elseif t ~= "table" then
			return #tostring(v)
		end
		local size = 2
		for k, item in v do
			size += jsonSize(item) + 1 + (if type(k) == "string" then #k + 3 else 0)
		end
		return size
	end
	local function players()
		return #game:GetService("Players"):GetPlayers()
	end
	-- Drop times older than a minute; return how many are left.
	local function lastMinute(times)
		while times[1] and times[1] <= clock() - 60 do
			table.remove(times, 1)
		end
		return #times
	end

	-- Cross-server messages stay in the worker, which counts as the only server.
	-- PublishAsync yields one frame and then delivers the message to this
	-- server's subscribers. headless.messaging.publish(topic, data) delivers one
	-- from another server. Roblox's per-minute limits apply; a message over a
	-- receive limit is dropped and counted.
	local messaging = { published = {}, dropped = 0 }
	headless.messaging = messaging
	local topics, subscriptions, publishes, subscribes, received, receivedAll = {}, {}, {}, {}, {}, {}
	local function serverOnly(service, name)
		if service.Parent ~= game then
			error("MessagingService:" .. name .. " can only be called from the server", 3)
		end
	end
	local function message(topic, data)
		if type(topic) ~= "string" or #topic == 0 or (utf8.len(topic) or #topic) > 80 then
			error("MessagingService topic must be a string of 1 to 80 characters", 3)
		end
		if data == nil then
			return nil
		end
		local ok, stored, rejected = pcall(encode, data, {})
		if not ok or rejected then
			error("MessagingService cannot send " .. (rejected or typeof(data)) .. " in a message", 3)
		end
		if jsonSize(stored) > 1024 then
			error("MessagingService message exceeds the 1 kB limit", 3)
		end
		return stored
	end
	local function deliver(topic, data, sent)
		local event = topics[topic]
		if not (event and event:active()) then
			return
		end
		received[topic] = received[topic] or {}
		if lastMinute(received[topic]) >= 40 + 80 or lastMinute(receivedAll) >= 400 + 200 then
			messaging.dropped += 1
			return
		end
		table.insert(received[topic], clock())
		table.insert(receivedAll, clock())
		event:fire(data, sent)
	end
	function messaging.publish(topic, data)
		deliver(topic, message(topic, data), game:GetService("Workspace"):GetServerTimeNow())
	end
	host.method("MessagingService", "PublishAsync", function(service, topic, data)
		serverOnly(service, "PublishAsync")
		data = message(topic, data)
		if lastMinute(publishes) >= 600 + 240 * players() then
			error("MessagingService:PublishAsync exceeded the limit of messages sent per minute", 2)
		end
		table.insert(publishes, clock())
		local sent = game:GetService("Workspace"):GetServerTimeNow()
		sleep(1 / 60)
		table.insert(messaging.published, { topic = topic, data = copy(data), sent = sent })
		deliver(topic, data, sent)
	end)
	-- A subscription ends when it is disconnected or its script stops.
	host.method("MessagingService", "SubscribeAsync", function(service, topic, callback)
		serverOnly(service, "SubscribeAsync")
		message(topic)
		if type(callback) ~= "function" then
			error("MessagingService:SubscribeAsync expects a callback function", 2)
		end
		if lastMinute(subscribes) >= 240 then
			error("MessagingService:SubscribeAsync exceeded the limit of subscribe requests per minute", 2)
		end
		table.insert(subscribes, clock())
		for i = #subscriptions, 1, -1 do
			local c = subscriptions[i]
			if not c.Connected or (c.owner and c.owner.gone) then
				table.remove(subscriptions, i)
			end
		end
		if #subscriptions >= 20 + 8 * players() then
			error("MessagingService:SubscribeAsync exceeded the limit of subscriptions per server", 2)
		end
		sleep(1 / 60)
		topics[topic] = topics[topic] or signal()
		local connection = topics[topic]:Connect(function(data, sent)
			callback({ Data = copy(data), Sent = sent })
		end)
		table.insert(subscriptions, connection)
		return connection
	end)
	-- Memory stores are shared by name within the worker and expire on the
	-- virtual clock. Each call yields one frame. Errors carry Roblox's status
	-- codes. The request unit quota (1000 + 120 per player a minute) and the
	-- memory quota (64 KB + 1.2 KB per player seen this session) apply.
	local memoryStore, memoryPlanned = {}, {}
	local memoryStats = { requests = 0, throttled = 0, injected = 0 }
	local spent, peakUsers = {}, 0
	local sortedMaps, hashMaps, queues = {}, {}, {}
	local objects, structState = {}, {}
	local pagesState = {}
	local maxExpiration = 3888000
	headless.memoryStore = memoryStore
	local function fail(code, text)
		error("Code: " .. code .. ", Error: " .. text, 0)
	end
	local function unitsUsed()
		while spent[1] and spent[1].at <= clock() - 60 do
			table.remove(spent, 1)
		end
		local total = 0
		for _, entry in spent do
			total += entry.units
		end
		return total
	end
	local function spend(units)
		while spent[1] and spent[1].at <= clock() - 60 do
			table.remove(spent, 1)
		end
		if units > 0 then
			table.insert(spent, { at = clock(), units = units })
		end
	end
	-- Check the quota and planned faults, then yield and charge one unit.
	local function begin(op)
		peakUsers = math.max(peakUsers, players())
		memoryStats.requests += 1
		if unitsUsed() >= 1000 + 120 * players() then
			memoryStats.throttled += 1
			fail("RequestThrottled", "Recent MemoryStores requests hit one or more limits.")
		end
		if (memoryPlanned[op] or 0) > 0 then
			memoryPlanned[op] -= 1
			memoryStats.injected += 1
			fail("InternalError", "Internal Error.")
		end
		sleep(1 / 60)
		spend(1)
	end
	local function memoryKey(k)
		if type(k) == "number" then
			k = tostring(k)
		end
		if type(k) ~= "string" or k == "" then
			fail("InvalidRequest", "The key must be a non-empty string.")
		elseif (utf8.len(k) or #k) > 128 then
			fail("InvalidRequest", "The key exceeds the 128 character limit.")
		end
		return k
	end
	local function memoryValue(v)
		if v == nil then
			fail("InvalidRequest", "Unable to convert value to json.")
		end
		local ok, stored, rejected = pcall(encode, v, {})
		if not ok or rejected then
			fail("InvalidRequest", "Unable to convert value to json.")
		end
		if jsonSize(stored) > 32 * 1024 then
			fail("ItemValueSizeTooLarge", "Value size exceeds limit (32 KB).")
		end
		return stored
	end
	local function sortKeyOf(v)
		local t = type(v)
		if v == nil or (t == "number" and v == v and math.abs(v) ~= math.huge) then
			return v
		elseif t ~= "string" then
			fail("InvalidRequest", "Unable to convert sortKey to a valid number or string.")
		elseif (utf8.len(v) or #v) > 128 then
			fail("InvalidRequest", "The sort key exceeds the 128 character limit.")
		end
		return v
	end
	-- Roblox's default expiration is the 45-day maximum.
	local function expiration(seconds)
		if seconds == nil then
			return maxExpiration
		end
		if type(seconds) ~= "number" or seconds < 0 or seconds > maxExpiration then
			fail("InvalidExpirationTime", "The field 'expiration' time must be between 0 and 3,888,000.")
		end
		return math.floor(seconds)
	end
	local function sizeOf(key, value, sortKey)
		return #key + jsonSize(value) + (if sortKey == nil then 0 else #tostring(sortKey))
	end
	local function live(items, k)
		local item = items[k]
		if item and clock() >= item.expires then
			items[k] = nil
			return nil
		end
		return item
	end
	local function memoryUsed()
		local total = 0
		for _, list in { sortedMaps, hashMaps } do
			for _, items in list do
				for k in items do
					local item = live(items, k)
					total += if item then item.size else 0
				end
			end
		end
		for _, queue in queues do
			for i = #queue.items, 1, -1 do
				local item = queue.items[i]
				if clock() >= item.expires then
					table.remove(queue.items, i)
				else
					total += item.size
				end
			end
		end
		return total
	end
	-- A write that adds memory fails past the quota; one that frees memory succeeds.
	local function reserve(size, old)
		local added = size - (old or 0)
		if added > 0 and memoryUsed() + added > 64 * 1024 + 1.2 * 1024 * peakUsers then
			fail("TotalMemoryOverLimit", "Exceeds universe-level memory quota.")
		end
	end
	-- A transform runs once and cannot yield; nil cancels the update.
	local function transform(fn, ...)
		local co = coroutine.create(fn)
		local result = table.pack(coroutine.resume(co, ...))
		if not result[1] or coroutine.status(co) ~= "dead" then
			if coroutine.status(co) ~= "dead" then
				cancel(co)
			end
			fail(
				"TransformCallbackFailed",
				"Failed to invoke transformation callback function. "
					.. (if result[1] then "The transform cannot yield." else tostring(result[2]))
			)
		end
		return table.unpack(result, 2, result.n)
	end
	local function setItem(items, k, value, seconds, sortKey)
		local size = sizeOf(k, value, sortKey)
		local old = live(items, k)
		reserve(size, old and old.size)
		items[k] = { value = value, sortKey = sortKey, expires = clock() + seconds, size = size }
		return old ~= nil
	end
	local function structure(service, kind, list, name, class)
		if service.Parent ~= game then
			fail("InvalidClientAccess", "MemoryStoreService must be called from server.")
		end
		if type(name) ~= "string" or name == "" then
			fail("InvalidRequest", "The name must be a non-empty string.")
		end
		local id = kind .. "\0" .. name
		if not objects[id] then
			list[name] = list[name] or {}
			local object = Instance.new(class)
			object.Name = name
			objects[id], structState[object] = object, list[name]
		end
		return objects[id]
	end
	function memoryStore.failNext(method, count)
		assert(type(method) == "string", "Expected a method name such as SetAsync")
		count = count or 1
		assert(count >= 0 and count % 1 == 0, "Expected a nonnegative integer")
		memoryPlanned[method] = count
	end
	function memoryStore.stats()
		return {
			requests = memoryStats.requests,
			throttled = memoryStats.throttled,
			injected = memoryStats.injected,
			units = unitsUsed(),
			memory = memoryUsed(),
			quota = 64 * 1024 + 1.2 * 1024 * math.max(peakUsers, players()),
		}
	end

	host.method("MemoryStoreService", "GetSortedMap", function(service, name)
		return structure(service, "sorted", sortedMaps, name, "MemoryStoreSortedMap")
	end)
	host.method("MemoryStoreService", "GetHashMap", function(service, name)
		return structure(service, "hash", hashMaps, name, "MemoryStoreHashMap")
	end)
	-- Every queue object of one name shares the items; each has its own invisibility timeout.
	host.method("MemoryStoreService", "GetQueue", function(service, name, invisibilityTimeout)
		invisibilityTimeout = if invisibilityTimeout == nil then 30 else invisibilityTimeout
		if type(invisibilityTimeout) ~= "number" or invisibilityTimeout < 0 then
			fail("InvalidRequest", "The invisibility timeout must be a nonnegative number.")
		end
		local object = structure(service, "queue " .. invisibilityTimeout, {}, name, "MemoryStoreQueue")
		queues[name] = queues[name] or { items = {}, added = 0, reads = 0 }
		structState[object] = { queue = queues[name], timeout = invisibilityTimeout, name = name }
		return object
	end)

	-- Numeric sort keys come first, then string sort keys, then items with none;
	-- equal sort keys order by key.
	local function group(sortKey)
		return if sortKey == nil then 3 elseif type(sortKey) == "number" then 1 else 2
	end
	-- Compare an item with a range bound. A bound without a sort key is in the
	-- last group; a bound without a key sits past every key of its sort key on
	-- the side given by edge, so a bound with only a sort key excludes that sort key.
	local function compare(item, bound, edge)
		local a, b = group(item.sortKey), group(bound.sortKey)
		if a ~= b then
			return a - b
		elseif item.sortKey ~= bound.sortKey then
			return if item.sortKey < bound.sortKey then -1 else 1
		elseif bound.key == nil then
			return edge
		elseif item.key == bound.key then
			return 0
		end
		return if item.key < bound.key then -1 else 1
	end
	local function bound(v)
		if v == nil then
			return nil
		elseif type(v) == "string" or type(v) == "number" then
			return { key = memoryKey(v) }
		elseif type(v) ~= "table" then
			fail("InvalidRequest", "A range bound must be a table with key or sortKey.")
		elseif v.key == nil and v.sortKey == nil then
			return nil
		end
		return { key = if v.key == nil then nil else memoryKey(v.key), sortKey = sortKeyOf(v.sortKey) }
	end
	host.method("MemoryStoreSortedMap", "GetAsync", function(map, k)
		k = memoryKey(k)
		begin("GetAsync")
		local item = live(structState[map], k)
		if item then
			return copy(item.value), item.sortKey
		end
		return nil, nil
	end)
	host.method("MemoryStoreSortedMap", "SetAsync", function(map, k, v, seconds, sortKey)
		k, v, seconds, sortKey = memoryKey(k), memoryValue(v), expiration(seconds), sortKeyOf(sortKey)
		begin("SetAsync")
		return setItem(structState[map], k, v, seconds, sortKey)
	end)
	host.method("MemoryStoreSortedMap", "UpdateAsync", function(map, k, fn, seconds)
		k, seconds = memoryKey(k), expiration(seconds)
		if type(fn) ~= "function" then
			fail("InvalidRequest", "UpdateAsync expects a transform function.")
		end
		begin("UpdateAsync")
		local items = structState[map]
		local item = live(items, k)
		local value, sortKey = transform(fn, copy(item and item.value), item and item.sortKey)
		if value == nil then
			return nil
		end
		value, sortKey = memoryValue(value), sortKeyOf(sortKey)
		setItem(items, k, value, seconds, sortKey)
		return copy(value), sortKey
	end)
	host.method("MemoryStoreSortedMap", "RemoveAsync", function(map, k)
		k = memoryKey(k)
		begin("RemoveAsync")
		structState[map][k] = nil
	end)
	host.method("MemoryStoreSortedMap", "GetSizeAsync", function(map)
		begin("GetSizeAsync")
		local count, items = 0, structState[map]
		for k in items do
			count += if live(items, k) then 1 else 0
		end
		return count
	end)
	-- Bounds are exclusive and refer to ascending order in both directions.
	host.method("MemoryStoreSortedMap", "GetRangeAsync", function(map, direction, count, lower, upper)
		if typeof(direction) ~= "EnumItem" or direction.EnumType ~= Enum.SortDirection then
			fail("InvalidRequest", "The direction must be an Enum.SortDirection.")
		end
		if type(count) ~= "number" or count % 1 ~= 0 or count < 1 or count > 200 then
			fail("InvalidRequest", "The count must be an integer from 1 to 200.")
		end
		lower, upper = bound(lower), bound(upper)
		begin("GetRangeAsync")
		local items, entries = structState[map], {}
		for k in items do
			local item = live(items, k)
			if item then
				local entry = { key = k, sortKey = item.sortKey, value = item.value }
				if (not lower or compare(entry, lower, -1) > 0) and (not upper or compare(entry, upper, 1) < 0) then
					table.insert(entries, entry)
				end
			end
		end
		local ascending = direction == Enum.SortDirection.Ascending
		table.sort(entries, function(a, b)
			local order = compare(a, { key = b.key, sortKey = b.sortKey }, 0) < 0
			return if ascending then order else not order
		end)
		local result = {}
		for i = 1, math.min(count, #entries) do
			local entry = entries[i]
			result[i] = { key = entry.key, value = copy(entry.value), sortKey = entry.sortKey }
		end
		spend(#result - 1)
		return result
	end)

	host.method("MemoryStoreHashMap", "GetAsync", function(map, k)
		k = memoryKey(k)
		begin("GetAsync")
		local item = live(structState[map], k)
		return if item then copy(item.value) else nil
	end)
	host.method("MemoryStoreHashMap", "SetAsync", function(map, k, v, seconds)
		k, v, seconds = memoryKey(k), memoryValue(v), expiration(seconds)
		begin("SetAsync")
		return setItem(structState[map], k, v, seconds)
	end)
	-- A hash map update costs at least two request units.
	host.method("MemoryStoreHashMap", "UpdateAsync", function(map, k, fn, seconds)
		k, seconds = memoryKey(k), expiration(seconds)
		if type(fn) ~= "function" then
			fail("InvalidRequest", "UpdateAsync expects a transform function.")
		end
		begin("UpdateAsync")
		spend(1)
		local items = structState[map]
		local item = live(items, k)
		local value = transform(fn, copy(item and item.value))
		if value == nil then
			return nil
		end
		value = memoryValue(value)
		setItem(items, k, value, seconds)
		return copy(value)
	end)
	host.method("MemoryStoreHashMap", "RemoveAsync", function(map, k)
		k = memoryKey(k)
		begin("RemoveAsync")
		structState[map][k] = nil
	end)
	-- Pages are a snapshot in key order. Each page costs one unit plus its items.
	host.method("MemoryStoreHashMap", "ListItemsAsync", function(map, count)
		if type(count) ~= "number" or count % 1 ~= 0 or count < 1 or count > 200 then
			fail("InvalidRequest", "The count must be an integer from 1 to 200.")
		end
		begin("ListItemsAsync")
		local items, entries = structState[map], {}
		for k in items do
			local item = live(items, k)
			if item then
				table.insert(entries, { key = k, value = copy(item.value) })
			end
		end
		table.sort(entries, function(a, b)
			return a.key < b.key
		end)
		local pages = Instance.new("MemoryStoreHashMapPages")
		pages.IsFinished = count >= #entries
		pagesState[pages] = { entries = entries, first = 1, size = count }
		spend(math.min(count, #entries))
		return pages
	end)
	host.method("MemoryStoreHashMapPages", "GetCurrentPage", function(pages)
		local p, list = pagesState[pages], {}
		for i = p.first, math.min(p.first + p.size - 1, #p.entries) do
			local entry = p.entries[i]
			table.insert(list, { key = entry.key, value = copy(entry.value) })
		end
		return list
	end)
	host.method("MemoryStoreHashMapPages", "AdvanceToNextPageAsync", function(pages)
		local p = pagesState[pages]
		if p.first + p.size > #p.entries then
			error("No pages to advance to.", 2)
		end
		begin("ListItemsAsync")
		p.first += p.size
		pages.IsFinished = p.first + p.size > #p.entries
		spend(math.min(p.size, #p.entries - p.first + 1))
	end)

	-- Higher priority first, then the order of addition.
	local function visible(queue)
		local list = {}
		for i = #queue.items, 1, -1 do
			local item = queue.items[i]
			if clock() >= item.expires then
				table.remove(queue.items, i)
			elseif clock() >= item.hiddenUntil then
				table.insert(list, item)
			end
		end
		table.sort(list, function(a, b)
			if a.priority ~= b.priority then
				return a.priority > b.priority
			end
			return a.order < b.order
		end)
		return list
	end
	host.method("MemoryStoreQueue", "AddAsync", function(object, v, seconds, priority)
		v, seconds = memoryValue(v), expiration(seconds)
		priority = if priority == nil then 0 else priority
		if type(priority) ~= "number" or priority ~= priority then
			fail("InvalidRequest", "The priority must be a number.")
		end
		begin("AddAsync")
		local queue = structState[object].queue
		local size = jsonSize(v)
		reserve(size)
		queue.added += 1
		table.insert(queue.items, {
			value = v,
			priority = priority,
			order = queue.added,
			expires = clock() + seconds,
			hiddenUntil = 0,
			size = size,
		})
	end)
	-- Reads poll every two seconds while the next poll fits in waitTimeout, or
	-- forever when it is -1. Without allOrNothing any visible item ends the wait.
	-- Read items stay hidden for the queue object's invisibility timeout.
	host.method("MemoryStoreQueue", "ReadAsync", function(object, count, allOrNothing, waitTimeout)
		if type(count) ~= "number" or count % 1 ~= 0 or count < 1 or count > 100 then
			fail("InvalidRequest", "The count must be an integer from 1 to 100.")
		end
		waitTimeout = if waitTimeout == nil then -1 else waitTimeout
		if type(waitTimeout) ~= "number" or (waitTimeout < 0 and waitTimeout ~= -1) then
			fail("InvalidRequest", "The wait timeout must be -1 or a nonnegative number.")
		end
		begin("ReadAsync")
		local info = structState[object]
		local queue, waited = info.queue, 0
		while true do
			local list = visible(queue)
			if #list >= count or (#list > 0 and not allOrNothing) then
				queue.reads += 1
				local id = info.name .. ":" .. queue.reads
				local values = {}
				for i = 1, math.min(count, #list) do
					local item = list[i]
					item.hiddenUntil, item.readId = clock() + info.timeout, id
					values[i] = copy(item.value)
				end
				spend(#values - 1)
				return values, id
			end
			if waitTimeout ~= -1 and waited + 2 > waitTimeout then
				return {}, nil
			end
			sleep(2)
			waited += 2
			spend(1)
		end
	end)
	-- Removing after the invisibility timeout has no effect.
	host.method("MemoryStoreQueue", "RemoveAsync", function(object, id)
		if type(id) ~= "string" then
			fail("InvalidRequest", "The id must be a string returned by ReadAsync.")
		end
		begin("RemoveAsync")
		local queue = structState[object].queue
		for i = #queue.items, 1, -1 do
			local item = queue.items[i]
			if item.readId == id and clock() < item.hiddenUntil then
				table.remove(queue.items, i)
			end
		end
	end)
	host.method("MemoryStoreQueue", "GetSizeAsync", function(object, excludeInvisible)
		begin("GetSizeAsync")
		local queue = structState[object].queue
		local count = #visible(queue)
		if not excludeInvisible then
			for _, item in queue.items do
				count += if clock() < item.hiddenUntil then 1 else 0
			end
		end
		return count
	end)
end
