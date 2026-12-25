-- Every worker owns a private store and an independent fault generator.
return function(host, headless, clock, sleep, cancel, signal, serverTime)
	local stores, allScopes, requests = {}, {}, {}
	local cfg = { errorRate = 0, latencyMs = 0, outage = 0, budget = 0, defaultLimits = 1 }
	local untilTime = 0
	local state = host.seed % 2147483646 + 1
	-- Mix consecutive seeds before making the first fault decision.
	for _ = 1, 4 do
		state = state * 48271 % 2147483647
	end
	local stats = { attempts = 0, succeeded = 0, outage = 0, throttled = 0, injected = 0, queued = 0 }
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
		assert(nextConfig.defaultLimits == 0 or nextConfig.defaultLimits == 1, "defaultLimits must be 0 or 1")
		if options.outage ~= nil then
			untilTime = clock() + options.outage
		end
		cfg = nextConfig
	end
	api.configure(host.faults)

	function api.failNext(operation, count)
		assert(
			table.find(
				{
					"GetAsync",
					"SetAsync",
					"UpdateAsync",
					"RemoveAsync",
					"RemoveVersionAsync",
					"IncrementAsync",
					"GetSortedAsync",
					"GetVersionAsync",
					"GetVersionAtTimeAsync",
					"ListVersionsAsync",
					"ListKeysAsync",
					"ListDataStoresAsync",
					"BatchGetAsync",
				},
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
	-- The request types each operation counts against, by store kind: Roblox's
	-- current types and the legacy ones. UpdateAsync counts as a read and a write.
	local STANDARD = {
		GetAsync = { "GetAsync", "StandardRead" },
		GetVersionAsync = { "GetVersionAsync", "StandardRead" },
		GetVersionAtTimeAsync = { "GetVersionAsync", "StandardRead" },
		UpdateAsync = { "UpdateAsync", "StandardRead", "StandardWrite" },
		SetAsync = { "SetIncrementAsync", "StandardWrite" },
		IncrementAsync = { "SetIncrementAsync", "StandardWrite" },
		RemoveAsync = { "SetIncrementAsync", "StandardRemove" },
		RemoveVersionAsync = { "RemoveVersionAsync" },
		ListKeysAsync = { "ListAsync", "StandardList" },
		ListVersionsAsync = { "ListAsync", "StandardList" },
		ListDataStoresAsync = { "ListAsync", "StandardList" },
	}
	local ORDERED = {
		GetAsync = { "GetAsync", "OrderedRead" },
		BatchGetAsync = { "GetAsync", "OrderedRead" },
		UpdateAsync = { "UpdateAsync", "OrderedRead", "OrderedWrite" },
		SetAsync = { "SetIncrementSortedAsync", "OrderedWrite" },
		IncrementAsync = { "SetIncrementSortedAsync", "OrderedWrite" },
		RemoveAsync = { "SetIncrementSortedAsync", "OrderedRemove" },
		GetSortedAsync = { "GetSortedAsync", "OrderedList" },
	}
	-- OnUpdate runs its callback for each change this server makes to a key, with a
	-- copy of the new value, or nil once it is removed. Roblox also polls once a minute
	-- for other servers' changes; a worker has no other servers.
	local listeners = {}
	local copy
	local function onUpdate(values, k, fn)
		listeners[values] = listeners[values] or {}
		listeners[values][k] = listeners[values][k] or signal()
		return listeners[values][k]:Connect(function(value)
			fn(copy(value))
		end)
	end
	local function updated(values, k, value)
		local changed = listeners[values] and listeners[values][k]
		if changed then
			changed:fire(value)
		end
	end
	-- Limits from SetRateLimitForRequestType, or else Roblox's default limits per
	-- minute for the current request types, unless defaultLimits is 0, and each
	-- type's requests in the last minute. A type without a limit has only the
	-- shared budget. Roblox's one-time startup burst is undocumented and left out.
	local DEFAULTS = {
		StandardRead = { 60, 40 },
		StandardWrite = { 60, 40 },
		StandardList = { 5, 2 },
		StandardRemove = { 60, 40 },
		RemoveVersionAsync = { 5, 2 },
		OrderedRead = { 60, 40 },
		OrderedWrite = { 30, 5 },
		OrderedList = { 5, 2 },
		OrderedRemove = { 30, 5 },
	}
	local limits, byType = {}, {}
	local function limitOf(name)
		local limit = limits[name]
		if limit then
			return limit
		end
		local default = cfg.defaultLimits ~= 0 and DEFAULTS[name]
		return if default then { base = default[1], perPlayer = default[2] } else nil
	end
	local function window(name)
		local list = byType[name] or {}
		byType[name] = list
		while list[1] and list[1] <= clock() - 60 do
			table.remove(list, 1)
		end
		return list
	end
	local function typeRemaining(name)
		local limit = limitOf(name)
		if not limit then
			return math.huge
		end
		local list = window(name)
		return math.max(0, limit.base + limit.perPlayer * #game:GetService("Players"):GetPlayers() - #list)
	end
	-- A request over a type's limit waits in its queue, as Roblox queues it, in the
	-- order requests arrive. Each queue holds 30; past that a request is dropped
	-- with Roblox's error: the GameServerThrottled message for a current type, or
	-- the 301-306 one for a legacy type.
	local QUEUES = {
		StandardRead = "Get",
		StandardList = "Get",
		StandardWrite = "Set",
		StandardRemove = "Set",
		RemoveVersionAsync = "Set",
		OrderedRead = "OrderedGet",
		OrderedList = "OrderedGet",
		OrderedWrite = "OrderedSet",
		OrderedRemove = "OrderedSet",
	}
	local DROPPED = {
		GetAsync = 301,
		SetAsync = 302,
		IncrementAsync = 303,
		UpdateAsync = 304,
		GetSortedAsync = 305,
		RemoveAsync = 306,
	}
	local queues = {}
	local function short(types, units)
		local wait, first = nil, nil
		for _, name in types do
			if typeRemaining(name) < units then
				local list = window(name)
				local free = (list[units] or list[#list] or clock()) + 60 - clock()
				wait, first = math.max(wait or 0, free), first or name
			end
		end
		return wait, first
	end
	local function queue(op, types, units)
		local _, blocked = short(types, units)
		if not blocked then
			return
		end
		local name = QUEUES[types[#types]] or "Get"
		local list = queues[name] or {}
		queues[name] = list
		if #list >= 30 then
			stats.throttled += 1
			if DEFAULTS[blocked] then
				error(`{blocked} request was throttled by game server limits or the request queue was full.`, 4)
			end
			local code = DROPPED[op]
			if code then
				error(`{code}: {op} request dropped. Request was throttled but queue was full.`, 4)
			end
			error(`{op} request dropped. Request was throttled.`, 4)
		end
		warn("DataStore request was added to queue. If request queue fills, further requests will be dropped. Try sending fewer requests.")
		stats.queued += 1
		local me = {}
		table.insert(list, me)
		while true do
			local wait = short(types, units)
			if list[1] == me and not wait then
				break
			end
			sleep(math.max(1 / 60, if list[1] == me then wait else 0))
		end
		table.remove(list, 1)
	end
	-- A request takes `units` budget slots, one unless given.
	local function request(op, units, ordered)
		units = units or 1
		stats.attempts += 1
		local types = (if ordered then ORDERED else STANDARD)[op] or {}
		queue(op, types, units)
		local reason
		if clock() < untilTime then
			reason = "outage"
		elseif remaining() < units then
			reason = "throttled"
		else
			if cfg.budget > 0 then
				for _ = 1, units do
					table.insert(requests, clock())
				end
			end
			for _, name in types do
				if limitOf(name) then
					local list = window(name)
					for _ = 1, units do
						table.insert(list, clock())
					end
				end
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

	function copy(v, seen)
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
	local function key(k, level)
		if type(k) == "number" then
			k = tostring(k)
		end
		assert(type(k) == "string", "Key name must be a string")
		if k == "" then
			error("101: Key name can't be empty.", level or 3)
		end
		if #k > 50 then
			error("102: Key name exceeds the 50 character limit.", level or 3)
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
	-- A key holds at most 4,194,304 characters of serialized value.
	local function checkSize(stored)
		if jsonSize(stored) > 4194304 then
			error("105: Serialized value exceeds 4MB limit.", 3)
		end
	end
	-- Each key may read 25 MB and write 4 MB a minute. A request counts its data
	-- rounded up to the kilobyte, at least one, and is approved while the last
	-- minute's usage with it stays within the limit; past it, the request fails
	-- with KeyThrottled and uses none of the key's throughput. A key is its
	-- entries table and name.
	local THROUGHPUT = { read = 25 * 1024, write = 4 * 1024 }
	local throughput = {}
	local function keyThroughput(op, entries, k, kind, bytes)
		local byKey = throughput[entries] or {}
		throughput[entries] = byKey
		local usage = byKey[k] or { read = {}, write = {} }
		byKey[k] = usage
		local list, used = usage[kind], 0
		while list[1] and list[1].time <= clock() - 60 do
			table.remove(list, 1)
		end
		for _, item in list do
			used += item.kb
		end
		local kb = math.max(1, math.ceil(bytes / 1024))
		if used + kb > THROUGHPUT[kind] then
			stats.throttled += 1
			error(`KeyThrottled: {op} request exceeded the key's throughput limit.`, 3)
		end
		table.insert(list, { time = clock(), kb = kb })
	end

	host.method("DataStoreService", "GetRequestBudgetForRequestType", function(self, requestType)
		local own = if typeof(requestType) == "EnumItem" then typeRemaining(requestType.Name) else math.huge
		return math.min(remaining(), own)
	end)
	-- Per-minute limits a server sets for itself: baseLimit plus perPlayerLimit for
	-- each player in the server, within Roblox's range for the type.
	local RANGES = {
		GetAsync = { 60, 40 },
		SetIncrementAsync = { 60, 40 },
		GetSortedAsync = { 5, 2 },
		SetIncrementSortedAsync = { 30, 5 },
		ListAsync = { 5, 2 },
		GetVersionAsync = { 5, 2 },
		RemoveVersionAsync = { 5, 2 },
	}
	for _, name in { "Standard", "Ordered" } do
		for _, kind in { "Read", "Write", "List", "Remove" } do
			RANGES[name .. kind] = { 10000, 200 }
		end
	end
	host.method("DataStoreService", "SetRateLimitForRequestType", function(self, requestType, base, perPlayer)
		if self.Parent ~= game then
			error("DataStore can't be accessed from client", 0)
		end
		if typeof(requestType) ~= "EnumItem" or requestType.EnumType ~= Enum.DataStoreRequestType then
			error("Unable to cast value to DataStoreRequestType", 2)
		end
		local range = RANGES[requestType.Name]
		if not range then
			error(`The rate limit for {requestType.Name} cannot be configured`, 2)
		end
		for i, v in { base, perPlayer } do
			local what = if i == 1 then "baseLimit" else "perPlayerLimit"
			if type(v) ~= "number" or v % 1 ~= 0 or v < 0 or v > range[i] then
				error(`{what} for {requestType.Name} must be an integer from 0 to {range[i]}`, 2)
			end
		end
		limits[requestType.Name] = { base = base, perPlayer = perPlayer }
	end)
	-- Libraries such as ProfileStore configure DataStoreOptions before
	-- creating a store. Record the requested features; the in-memory store
	-- does not simulate experimental (v2) semantics.
	local experimentalFeatures = setmetatable({}, { __mode = "k" })
	host.method("DataStoreOptions", "SetExperimentalFeatures", function(self, features)
		assert(type(features) == "table", "SetExperimentalFeatures expects a table")
		experimentalFeatures[self] = copy(features)
	end)
	-- Standard stores keep every version of a key, with the time it was written in
	-- Unix milliseconds on the virtual clock, its UserIds and its metadata. A removed
	-- key gets a deleted version. Version identifiers are opaque and sort in the
	-- order they were written.
	local function nowMs()
		return math.floor(serverTime() * 1000)
	end
	local versionCount = 0
	local function versionId(ms)
		versionCount += 1
		return string.format("%016X.%010d.%016X.01", ms, versionCount, ms)
	end
	local function userIdList(ids)
		if ids == nil then
			return {}
		elseif type(ids) ~= "table" then
			error("UserIds must be an array of numbers", 3)
		end
		local out = {}
		for i, id in ipairs(ids) do
			if type(id) ~= "number" then
				error("UserIds must be an array of numbers", 3)
			end
			out[i] = id
		end
		return out
	end
	local optionMetadata = {}
	for _, class in { "DataStoreSetOptions", "DataStoreIncrementOptions" } do
		host.method(class, "SetMetadata", function(self, attributes)
			if type(attributes) ~= "table" then
				error("Argument 1 missing or nil", 2)
			end
			optionMetadata[self] = serialize(attributes)
		end)
		host.method(class, "GetMetadata", function(self)
			return copy(optionMetadata[self] or {})
		end)
	end
	local function metadataOf(options, class)
		if options == nil then
			return {}
		elseif typeof(options) ~= "Instance" or not options:IsA(class) then
			error(`Options must be a {class}`, 3)
		end
		return copy(optionMetadata[options] or {})
	end
	local function keyInfo(entry, v)
		local info = { Version = v.id, CreatedTime = entry.created, UpdatedTime = v.ms }
		function info:GetUserIds()
			return table.clone(v.userIds)
		end
		function info:GetMetadata()
			return copy(v.metadata)
		end
		return host.guise(info, "DataStoreKeyInfo")
	end
	-- Page sizes of 0 or nil take the default; others must be positive integers.
	local function pageSize(size, default)
		if size == nil or size == 0 then
			return default
		elseif type(size) ~= "number" or size % 1 ~= 0 or size < 0 then
			error("106: PageSize must be within a predefined range.", 3)
		end
		return size
	end
	-- Pages over a list taken when the listing ran. Each further page is another
	-- request of `op`. Cursor names where the next page starts, or is empty.
	local function listing(op, list, size, cursorOf, class, item)
		local first = 1
		local pages = {}
		local function update()
			pages.IsFinished = first + size > #list
			if cursorOf then
				pages.Cursor = if pages.IsFinished then "" else cursorOf(list[first + size])
			end
		end
		update()
		function pages:GetCurrentPage()
			local page = {}
			for i = first, math.min(first + size - 1, #list) do
				table.insert(page, host.guise(table.clone(list[i]), item))
			end
			return page
		end
		function pages:AdvanceToNextPageAsync()
			if pages.IsFinished then
				error("No pages to advance to.", 2)
			end
			request(op)
			first += size
			update()
			stats.succeeded += 1
		end
		return host.guise(pages, class)
	end
	-- Keys of each named store by scope, and a record per scope that holds a key,
	-- for ListDataStoresAsync.
	local named, spaces, records = {}, {}, {}
	local function space(name, scope)
		spaces[name] = spaces[name] or {}
		spaces[name][scope] = spaces[name][scope] or {}
		return spaces[name][scope]
	end
	local function recordOf(name, scope)
		records[name] = records[name] or {}
		local record = records[name][scope]
		if not record then
			record = { name = name }
			records[name][scope] = record
			table.insert(named, record)
		end
		return record
	end
	-- A store of one scope, of every scope when scope is nil, or with no name the
	-- default store. Keys of an all-scopes store are "scope/key".
	-- DataStoreGetOptions.UseCache, which the instance model lists without a
	-- value, defaults to true. Registered once derived properties exist.
	local useCache = {}
	function host.dataStoreOptions()
		host.derive("DataStoreGetOptions", {
			UseCache = {
				function(o)
					return useCache[o] ~= false
				end,
				function(o, v)
					if type(v) ~= "boolean" then
						error(`Unable to assign property UseCache. bool expected, got {typeof(v)}`, 0)
					end
					useCache[o] = v
					return true
				end,
			},
		})
	end
	-- Each store object caches a key for 4 seconds after GetAsync reads it or a
	-- write changes it. A cached read makes no request, so it counts against no
	-- budget and meets no fault; UseCache false always reads the store.
	local CACHE_SECONDS = 4
	local function standardStore(name, scope)
		local store = {}
		local own = if name == nil then {} else nil
		local cache = {}
		local function remember(entries, k, value, info)
			cache[entries] = cache[entries] or {}
			cache[entries][k] = { value = value, info = info, expires = clock() + CACHE_SECONDS }
		end
		local function locate(k)
			if own then
				return own, key(k, 4), nil
			elseif scope then
				return space(name, scope), key(k, 4), recordOf(name, scope)
			end
			k = if type(k) == "number" then tostring(k) else k
			assert(type(k) == "string", "Key name must be a string")
			local prefix, rest = string.match(k, "^([^/]*)/(.*)$")
			if not prefix then
				error("Key name must start with a scope and a slash when AllScopes is set", 3)
			end
			return space(name, prefix), key(rest, 4), recordOf(name, prefix)
		end
		-- A version expires 30 days after a later write replaced it; the latest
		-- version never expires.
		local EXPIRY = 30 * 86400 * 1000
		local function prune(entry)
			if not entry then
				return nil
			end
			local now, list = nowMs(), entry.versions
			for i = #list - 1, 1, -1 do
				local v = list[i]
				if v.replaced and now >= v.replaced + EXPIRY then
					table.remove(list, i)
				end
			end
			return entry
		end
		local function latest(entries, k)
			local entry = entries[k]
			local v = entry and entry.versions[#entry.versions]
			return entry, if v and not v.deleted then v else nil
		end
		local function write(entries, record, k, value, userIds, metadata)
			local ms = nowMs()
			local entry = entries[k]
			if not entry then
				entry = { created = ms, versions = {} }
				entries[k] = entry
			end
			-- The version this write replaces starts its 30 days to expiry.
			local last = entry.versions[#entry.versions]
			if last then
				last.replaced = last.replaced or ms
			end
			local v = {
				id = versionId(ms),
				value = value,
				ms = ms,
				deleted = value == nil,
				userIds = userIds or {},
				metadata = metadata or {},
			}
			table.insert(entry.versions, v)
			if record then
				record.created = record.created or ms
				record.updated = ms
			end
			updated(entries, k, value)
			return entry, v
		end
		function store:GetAsync(k, options)
			local entries, k = locate(k)
			if options ~= nil and (typeof(options) ~= "Instance" or not options:IsA("DataStoreGetOptions")) then
				error("Unable to cast value to DataStoreGetOptions", 2)
			end
			local cached = cache[entries] and cache[entries][k]
			if cached and clock() < cached.expires and (options == nil or options.UseCache) then
				return copy(cached.value), cached.info
			end
			request("GetAsync")
			local entry, v = latest(entries, k)
			keyThroughput("GetAsync", entries, k, "read", if v then jsonSize(v.value) else 0)
			stats.succeeded += 1
			if not v then
				remember(entries, k, nil, nil)
				return nil, nil
			end
			local info = keyInfo(entry, v)
			remember(entries, k, v.value, info)
			return copy(v.value), info
		end
		function store:SetAsync(k, v, userIds, options)
			local entries, k, record = locate(k)
			if v == nil then
				error("Argument 2 missing or nil", 2)
			end
			local snapshot = serialize(v)
			checkSize(snapshot)
			local ids = userIdList(userIds)
			local metadata = metadataOf(options, "DataStoreSetOptions")
			request("SetAsync")
			keyThroughput("SetAsync", entries, k, "write", jsonSize(snapshot))
			local written, version = write(entries, record, k, snapshot, ids, metadata)
			stats.succeeded += 1
			remember(entries, k, snapshot, keyInfo(written, version))
			return version.id
		end
		function store:RemoveAsync(k)
			local entries, k, record = locate(k)
			request("RemoveAsync")
			keyThroughput("RemoveAsync", entries, k, "write", 0)
			stats.succeeded += 1
			local entry, v = latest(entries, k)
			if not v then
				return nil, nil
			end
			write(entries, record, k, nil)
			remember(entries, k, nil, nil)
			return copy(v.value), keyInfo(entry, v)
		end
		-- The transform gets the value and its DataStoreKeyInfo, and may return
		-- UserIds and metadata after the new value.
		function store:UpdateAsync(k, fn)
			local entries, k, record = locate(k)
			request("UpdateAsync")
			local entry, current = latest(entries, k)
			keyThroughput("UpdateAsync", entries, k, "read", if current then jsonSize(current.value) else 0)
			-- A yielding transform could otherwise overwrite a concurrent update.
			local co = coroutine.create(fn)
			local ok, value, ids, metadata = coroutine.resume(
				co,
				if current then copy(current.value) else nil,
				if current then keyInfo(entry, current) else nil
			)
			if not ok then
				error(value, 2)
			end
			if coroutine.status(co) ~= "dead" then
				cancel(co)
				error("UpdateAsync transform cannot yield", 2)
			end
			stats.succeeded += 1
			if value == nil then
				return nil, nil
			end
			-- Return what was stored, as a later GetAsync would, not the transform's table.
			local stored = serialize(value)
			checkSize(stored)
			keyThroughput("UpdateAsync", entries, k, "write", jsonSize(stored))
			local written, v =
				write(entries, record, k, stored, userIdList(ids), if metadata == nil then {} else serialize(metadata))
			local info = keyInfo(written, v)
			remember(entries, k, stored, info)
			return copy(stored), info
		end
		function store:IncrementAsync(k, delta, userIds, options)
			local entries, k, record = locate(k)
			local ids = userIdList(userIds)
			local metadata = metadataOf(options, "DataStoreIncrementOptions")
			request("IncrementAsync")
			local _, v = latest(entries, k)
			local value = (if v then v.value else 0) + (delta or 1)
			keyThroughput("IncrementAsync", entries, k, "write", jsonSize(value))
			local written, version = write(entries, record, k, value, ids, metadata)
			stats.succeeded += 1
			remember(entries, k, value, keyInfo(written, version))
			return value
		end
		function store:BatchGetAsync()
			error("BatchGetAsync is only supported on OrderedDataStore", 2)
		end
		function store:GetVersionAsync(k, version)
			local entries, k = locate(k)
			if type(version) ~= "string" then
				error("Argument 2 missing or nil", 2)
			end
			request("GetVersionAsync")
			local entry, found = prune(entries[k]), nil
			for _, v in if entry then entry.versions else {} do
				if v.id == version then
					found = v
				end
			end
			keyThroughput("GetVersionAsync", entries, k, "read", if found then jsonSize(found.value) else 0)
			stats.succeeded += 1
			if found then
				return copy(found.value), keyInfo(entry, found)
			end
			return nil, nil
		end
		function store:OnUpdate(k, fn)
			local entries, k = locate(k)
			return onUpdate(entries, k, fn)
		end
		-- Deletes one version for good. Without its latest version, a key has the value
		-- of the one before, which Roblox does not document.
		function store:RemoveVersionAsync(k, version)
			local entries, k = locate(k)
			if type(version) ~= "string" then
				error("Argument 2 missing or nil", 2)
			end
			request("RemoveVersionAsync")
			local entry = prune(entries[k])
			for i, v in if entry then entry.versions else {} do
				if v.id == version then
					table.remove(entry.versions, i)
					break
				end
			end
			if entry then
				local last = entry.versions[#entry.versions]
				if last then
					last.replaced = nil
				else
					entries[k] = nil
				end
			end
			stats.succeeded += 1
		end
		function store:GetVersionAtTimeAsync(k, timestamp)
			local entries, k = locate(k)
			if type(timestamp) ~= "number" or timestamp <= 0 then
				error("Timestamp must be greater than zero", 2)
			elseif timestamp > nowMs() + 600000 then
				error("Timestamp must not be more than ten minutes in the future", 2)
			end
			request("GetVersionAtTimeAsync")
			local entry, found = prune(entries[k]), nil
			for _, v in if entry then entry.versions else {} do
				if v.ms <= timestamp then
					found = v
				end
			end
			keyThroughput(
				"GetVersionAtTimeAsync",
				entries,
				k,
				"read",
				if found and not found.deleted then jsonSize(found.value) else 0
			)
			stats.succeeded += 1
			if not found or found.deleted then
				return nil, nil
			end
			return copy(found.value), keyInfo(entry, found)
		end
		function store:ListVersionsAsync(k, direction, minDate, maxDate, size)
			local entries, k = locate(k)
			direction = direction or Enum.SortDirection.Ascending
			if typeof(direction) ~= "EnumItem" or direction.EnumType ~= Enum.SortDirection then
				error("Unable to cast value to SortDirection", 2)
			end
			minDate, maxDate = minDate or 0, maxDate or 0
			size = pageSize(size, 1024)
			request("ListVersionsAsync")
			local list = {}
			local entry = prune(entries[k])
			for _, v in if entry then entry.versions else {} do
				if (minDate == 0 or v.ms >= minDate) and (maxDate == 0 or v.ms <= maxDate) then
					table.insert(list, { Version = v.id, CreatedTime = v.ms, IsDeleted = v.deleted })
				end
			end
			if direction == Enum.SortDirection.Descending then
				for i = 1, #list // 2 do
					list[i], list[#list + 1 - i] = list[#list + 1 - i], list[i]
				end
			end
			keyThroughput("ListVersionsAsync", entries, k, "read", jsonSize(list))
			stats.succeeded += 1
			return listing("ListVersionsAsync", list, size, nil, "DataStoreVersionPages", "DataStoreObjectVersionInfo")
		end
		-- Keys come in ascending order, from the cursor on when one is given.
		function store:ListKeysAsync(prefix, size, cursor, excludeDeleted)
			prefix, cursor = prefix or "", cursor or ""
			size = pageSize(size, 50)
			request("ListKeysAsync")
			local list = {}
			local function add(entries, label)
				for k, entry in entries do
					k = label .. k
					if
						k:sub(1, #prefix) == prefix
						and k >= cursor
						and not (excludeDeleted and entry.versions[#entry.versions].deleted)
					then
						table.insert(list, { KeyName = k })
					end
				end
			end
			if own or scope then
				add(own or space(name, scope), "")
			else
				for each, entries in spaces[name] or {} do
					add(entries, each .. "/")
				end
			end
			table.sort(list, function(a, b)
				return a.KeyName < b.KeyName
			end)
			stats.succeeded += 1
			return listing("ListKeysAsync", list, size, function(item)
				return item.KeyName
			end, "DataStoreKeyPages", "DataStoreKey")
		end
		return host.guise(store, if name == nil then "GlobalDataStore" else "DataStore")
	end
	-- Names and scopes hold 1 to 50 bytes.
	local function checkName(what, text)
		if text ~= nil and tostring(text) == "" then
			error(`DataStore {what} can't be empty string`, 0)
		elseif text ~= nil and #tostring(text) > 50 then
			error(`DataStore {what} is too long`, 0)
		end
	end
	-- With headless.published false they answer as in a place that was never published.
	local function published(text)
		if headless.published == false then
			error(text or "You must publish this place to the web to access DataStore.", 0)
		end
	end
	host.method("DataStoreService", "GetDataStore", function(self, name, scope, options)
		checkName("name", name)
		if self.Parent ~= game then
			error("DataStore can't be accessed from client", 0)
		end
		published()
		assert(
			options == nil or (typeof(options) == "Instance" and options:IsA("DataStoreOptions")),
			"GetDataStore options must be a DataStoreOptions"
		)
		if options and options.AllScopes then
			if scope ~= nil and scope ~= "" then
				error("GetDataStore scope must be empty when AllScopes is set", 2)
			end
			allScopes[name] = allScopes[name] or standardStore(tostring(name), nil)
			return allScopes[name]
		end
		checkName("scope", scope)
		scope = scope or "global"
		stores[scope] = stores[scope] or {}
		if not stores[scope][name] then
			stores[scope][name] = standardStore(tostring(name), scope)
		end
		return stores[scope][name]
	end)
	-- The default store, scope "u", is a store of its own and is not listed.
	local globalStore
	host.method("DataStoreService", "GetGlobalDataStore", function(self)
		if self.Parent ~= game then
			error("DataStore can't be accessed from client", 0)
		end
		published()
		globalStore = globalStore or standardStore(nil, nil)
		return globalStore
	end)
	-- Data stores that hold at least one key, by name across scopes.
	host.method("DataStoreService", "ListDataStoresAsync", function(self, prefix, size, cursor)
		if self.Parent ~= game then
			error("DataStore can't be accessed from client", 0)
		end
		published()
		prefix, cursor = prefix or "", cursor or ""
		size = pageSize(size, 32)
		request("ListDataStoresAsync")
		local byName = {}
		for _, record in named do
			local name = record.name
			if record.created and name:sub(1, #prefix) == prefix and name >= cursor then
				local info = byName[name]
				if not info then
					byName[name] = { DataStoreName = name, CreatedTime = record.created, UpdatedTime = record.updated }
				else
					info.CreatedTime = math.min(info.CreatedTime, record.created)
					info.UpdatedTime = math.max(info.UpdatedTime, record.updated)
				end
			end
		end
		local list = {}
		for _, info in byName do
			table.insert(list, info)
		end
		table.sort(list, function(a, b)
			return a.DataStoreName < b.DataStoreName
		end)
		stats.succeeded += 1
		return listing("ListDataStoresAsync", list, size, function(info)
			return info.DataStoreName
		end, "DataStoreListingPages", "DataStoreInfo")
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
		if self.Parent ~= game then
			error("DataStore can't be accessed from client", 0)
		end
		checkName("name", name)
		checkName("scope", scope)
		published()
		scope = scope or "global"
		orderedStores[scope] = orderedStores[scope] or {}
		if orderedStores[scope][name] then
			return orderedStores[scope][name]
		end
		local values, store = {}, {}
		function store:GetAsync(k)
			k = key(k)
			request("GetAsync", nil, true)
			stats.succeeded += 1
			return values[k]
		end
		function store:SetAsync(k, v)
			k = key(k)
			checkInteger(v, "OrderedDataStore value")
			request("SetAsync", nil, true)
			values[k] = v
			stats.succeeded += 1
			updated(values, k, v)
		end
		function store:OnUpdate(k, fn)
			return onUpdate(values, key(k), fn)
		end
		function store:RemoveAsync(k)
			k = key(k)
			request("RemoveAsync", nil, true)
			local old = values[k]
			values[k] = nil
			stats.succeeded += 1
			if old ~= nil then
				updated(values, k, nil)
			end
			return old
		end
		function store:UpdateAsync(k, fn)
			k = key(k)
			request("UpdateAsync", nil, true)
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
				updated(values, k, value)
			end
			stats.succeeded += 1
			return value
		end
		function store:IncrementAsync(k, delta)
			k = key(k)
			delta = if delta == nil then 1 else delta
			checkInteger(delta, "IncrementAsync delta")
			request("IncrementAsync", nil, true)
			values[k] = (values[k] or 0) + delta
			stats.succeeded += 1
			updated(values, k, values[k])
			return values[k]
		end
		-- Values of up to 100 keys as {[key] = {value = ...}}, leaving out missing
		-- keys. Each key takes one budget slot.
		function store:BatchGetAsync(keys)
			if type(keys) ~= "table" or #keys < 1 or #keys > 100 then
				error("BatchGetAsync takes an array of 1 to 100 keys", 2)
			end
			local names = {}
			for i, k in ipairs(keys) do
				names[i] = key(k)
			end
			request("BatchGetAsync", #names, true)
			local out = {}
			for _, k in names do
				if values[k] ~= nil then
					out[k] = { value = values[k] }
				end
			end
			stats.succeeded += 1
			return out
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
			request("GetSortedAsync", nil, true)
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
				request("GetSortedAsync", nil, true)
				first += pageSize
				pages.IsFinished = finished()
				stats.succeeded += 1
			end
			stats.succeeded += 1
			return host.guise(pages, "DataStorePages")
		end
		orderedStores[scope][name] = host.guise(store, "OrderedDataStore")
		return orderedStores[scope][name]
	end)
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

	-- Cross-server messages stay in the worker. PublishAsync yields one frame and
	-- then delivers the message to this server's subscribers, and to the other
	-- servers a test stands in for with headless.messaging.subscribe(topic, fn).
	-- headless.messaging.publish(topic, data) delivers one from another server.
	-- Deliveries take headless.messaging.delay more seconds, 0 by default; Roblox
	-- typically delivers within 1-2 seconds. Roblox's per-minute limits apply; a
	-- message over a receive limit is dropped and counted.
	local messaging = { published = {}, dropped = 0, delay = 0 }
	headless.messaging = messaging
	local topics, subscriptions, publishes, subscribes, received, receivedAll = {}, {}, {}, {}, {}, {}
	local function serverOnly(service)
		if service.Parent ~= game then
			error("MessagingService can only be executed by game server", 0)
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
	-- After the delay, in a thread of its own.
	local function later(fn)
		local wait = messaging.delay
		if type(wait) ~= "number" or wait <= 0 then
			return fn()
		end
		local co = coroutine.create(function()
			sleep(wait)
			fn()
		end)
		coroutine.resume(co)
	end
	local elsewhere = {}
	function messaging.subscribe(topic, fn)
		message(topic)
		if type(fn) ~= "function" then
			error("headless.messaging.subscribe expects a callback function", 2)
		end
		elsewhere[topic] = elsewhere[topic] or signal()
		return elsewhere[topic]:Connect(fn)
	end
	function messaging.publish(topic, data)
		data = message(topic, data)
		local sent = game:GetService("Workspace"):GetServerTimeNow()
		later(function()
			deliver(topic, data, sent)
		end)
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
		later(function()
			deliver(topic, data, sent)
			if elsewhere[topic] then
				elsewhere[topic]:fire({ Data = copy(data), Sent = sent })
			end
		end)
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
	-- codes. The request unit quota (1000 + 120 per concurrent user a minute), the
	-- memory quota (64 KB + 1.2 KB per user seen this session) and the structure,
	-- partition and key limits apply.
	local memoryStore, memoryPlanned = {}, {}
	local memoryStats = { requests = 0, throttled = 0, injected = 0, conflicts = 0 }
	local spent, peakUsers = {}, 0
	local sortedMaps, hashMaps, queues = {}, {}, {}
	local objects, structState = {}, {}
	local pagesState = {}
	local maxExpiration = 3888000
	headless.memoryStore = memoryStore
	local function fail(code, text)
		error("Code: " .. code .. ", Error: " .. text, 0)
	end
	-- The experience's concurrent users: headless.memoryStore.users, standing in for
	-- players on other servers, or else this server's players.
	local function users()
		local n = memoryStore.users
		return if type(n) == "number" then math.max(n, players()) else players()
	end
	-- Request units in the last minute for each structure, and for each hash map key
	-- its read and write units. A sorted map or queue lives on one partition.
	local windows = {}
	local function recent(list)
		while list[1] and list[1].at <= clock() - 60 do
			table.remove(list, 1)
		end
		local total = 0
		for _, entry in list do
			total += entry.units
		end
		return total
	end
	local function windowOf(state)
		local w = windows[state]
		if not w then
			w = { units = {}, reads = {}, writes = {} }
			windows[state] = w
		end
		return w
	end
	local function charge(kind, state, k, mode, units)
		if not state or units <= 0 then
			return
		end
		local w = windowOf(state)
		local entry = { at = clock(), units = units }
		table.insert(w.units, entry)
		if kind == "hash" and k then
			if mode ~= "write" then
				w.reads[k] = w.reads[k] or {}
				table.insert(w.reads[k], entry)
			end
			if mode == "write" or mode == "both" then
				w.writes[k] = w.writes[k] or {}
				table.insert(w.writes[k], entry)
			end
		end
	end
	-- Roblox documents the partition and key limits as estimates that can change.
	local function overLimit(kind, state, k, mode)
		local w = state and windows[state]
		if not w then
			return
		end
		local units = recent(w.units)
		if kind ~= "hash" and units >= 30000 then
			fail("PartitionRequestsOverLimit", "Exceeds a per-partition or per-key request unit limit.")
		elseif units >= 100000 then
			fail("DataStructureRequestsOverLimit", "Exceeds data structure level request unit limit (100,000 request units per minute).")
		elseif kind == "hash" and k then
			local reads, writes = recent(w.reads[k] or {}), recent(w.writes[k] or {})
			if (mode ~= "write" and reads >= 15000) or ((mode == "write" or mode == "both") and writes >= 5000) then
				fail("PartitionRequestsOverLimit", "Exceeds a per-partition or per-key request unit limit.")
			end
		end
	end
	-- A sorted map or queue holds at most a million items and 100 MB.
	local function structureRoom(count, total, added, fresh)
		if fresh and count >= 1000000 then
			fail("DataStructureItemsOverLimit", "Exceeds data structure level item count limit (1M).")
		elseif added > 0 and total + added > 100 * 1024 * 1024 then
			fail("DataStructureMemoryOverLimit", "Exceeds data structure level memory size limit (100 MB).")
		end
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
	-- Units count toward the experience's quota and, given a structure, toward its
	-- structure, partition and key limits.
	local function spend(units, kind, state, k, mode)
		while spent[1] and spent[1].at <= clock() - 60 do
			table.remove(spent, 1)
		end
		if units > 0 then
			table.insert(spent, { at = clock(), units = units })
		end
		charge(kind, state, k, mode, units)
	end
	-- Check the quota, the structure's limits and planned faults, charge one unit
	-- and yield. mode says whether a hash map key is read, written or both.
	local function begin(op, kind, state, k, mode)
		peakUsers = math.max(peakUsers, users())
		memoryStats.requests += 1
		if unitsUsed() >= 1000 + 120 * users() then
			memoryStats.throttled += 1
			fail("RequestThrottled", "Recent MemoryStores requests hit one or more limits.")
		end
		local ok, err = pcall(overLimit, kind, state, k, mode)
		if not ok then
			memoryStats.throttled += 1
			error(err, 0)
		end
		if (memoryPlanned[op] or 0) > 0 then
			memoryPlanned[op] -= 1
			memoryStats.injected += 1
			fail("InternalError", "Internal Error.")
		end
		-- The unit counts when the request is made, so a burst counts in full.
		spend(1, kind, state, k, mode)
		sleep(1 / 60)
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
	-- An update's write reaches the store a frame after its read, and is saved only
	-- if no other request, from this server or a test standing in for another,
	-- changed the key in between; otherwise the transform runs again on the newest
	-- value, as Roblox documents.
	local function committed(items, k, read)
		sleep(1 / 60)
		if items[k] == read then
			return true
		end
		memoryStats.conflicts += 1
		return false
	end
	local function setItem(items, k, value, seconds, sortKey, limited)
		local size = sizeOf(k, value, sortKey)
		local old = live(items, k)
		if limited then
			local count, total = 0, 0
			for key in items do
				local item = live(items, key)
				if item then
					count, total = count + 1, total + item.size
				end
			end
			structureRoom(count, total, size - (if old then old.size else 0), old == nil)
		end
		reserve(size, old and old.size)
		items[k] = { value = value, sortKey = sortKey, expires = clock() + seconds, size = size }
		return old ~= nil
	end
	local function structure(service, kind, list, name, class)
		if headless.published == false then
			error("You must publish this place to use MemoryStoreService.", 0)
		end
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
			conflicts = memoryStats.conflicts,
			units = unitsUsed(),
			memory = memoryUsed(),
			quota = 64 * 1024 + 1.2 * 1024 * math.max(peakUsers, users()),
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
		begin("GetAsync", "sorted", structState[map])
		local item = live(structState[map], k)
		if item then
			return copy(item.value), item.sortKey
		end
		return nil, nil
	end)
	host.method("MemoryStoreSortedMap", "SetAsync", function(map, k, v, seconds, sortKey)
		k, v, seconds, sortKey = memoryKey(k), memoryValue(v), expiration(seconds), sortKeyOf(sortKey)
		begin("SetAsync", "sorted", structState[map])
		return setItem(structState[map], k, v, seconds, sortKey, true)
	end)
	host.method("MemoryStoreSortedMap", "UpdateAsync", function(map, k, fn, seconds)
		k, seconds = memoryKey(k), expiration(seconds)
		if type(fn) ~= "function" then
			fail("InvalidRequest", "UpdateAsync expects a transform function.")
		end
		begin("UpdateAsync", "sorted", structState[map])
		local items = structState[map]
		while true do
			local read = items[k]
			local item = live(items, k)
			local value, sortKey = transform(fn, copy(item and item.value), item and item.sortKey)
			if value == nil then
				return nil
			end
			value, sortKey = memoryValue(value), sortKeyOf(sortKey)
			if committed(items, k, read) then
				setItem(items, k, value, seconds, sortKey, true)
				return copy(value), sortKey
			end
		end
	end)
	host.method("MemoryStoreSortedMap", "RemoveAsync", function(map, k)
		k = memoryKey(k)
		begin("RemoveAsync", "sorted", structState[map])
		structState[map][k] = nil
	end)
	host.method("MemoryStoreSortedMap", "GetSizeAsync", function(map)
		begin("GetSizeAsync", "sorted", structState[map])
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
		begin("GetRangeAsync", "sorted", structState[map])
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
		spend(#result - 1, "sorted", items)
		return result
	end)

	host.method("MemoryStoreHashMap", "GetAsync", function(map, k)
		k = memoryKey(k)
		begin("GetAsync", "hash", structState[map], k, "read")
		local item = live(structState[map], k)
		return if item then copy(item.value) else nil
	end)
	host.method("MemoryStoreHashMap", "SetAsync", function(map, k, v, seconds)
		k, v, seconds = memoryKey(k), memoryValue(v), expiration(seconds)
		begin("SetAsync", "hash", structState[map], k, "write")
		return setItem(structState[map], k, v, seconds)
	end)
	-- A hash map update costs at least two request units.
	host.method("MemoryStoreHashMap", "UpdateAsync", function(map, k, fn, seconds)
		k, seconds = memoryKey(k), expiration(seconds)
		if type(fn) ~= "function" then
			fail("InvalidRequest", "UpdateAsync expects a transform function.")
		end
		begin("UpdateAsync", "hash", structState[map], k, "both")
		spend(1, "hash", structState[map], k, "both")
		local items = structState[map]
		while true do
			local read = items[k]
			local item = live(items, k)
			local value = transform(fn, copy(item and item.value))
			if value == nil then
				return nil
			end
			value = memoryValue(value)
			if committed(items, k, read) then
				setItem(items, k, value, seconds)
				return copy(value)
			end
		end
	end)
	host.method("MemoryStoreHashMap", "RemoveAsync", function(map, k)
		k = memoryKey(k)
		begin("RemoveAsync", "hash", structState[map], k, "write")
		structState[map][k] = nil
	end)
	-- Pages are a snapshot in key order. Each page costs one unit plus its items.
	host.method("MemoryStoreHashMap", "ListItemsAsync", function(map, count)
		if type(count) ~= "number" or count % 1 ~= 0 or count < 1 or count > 200 then
			fail("InvalidRequest", "The count must be an integer from 1 to 200.")
		end
		begin("ListItemsAsync", "hash", structState[map])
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
		pagesState[pages] = { entries = entries, first = 1, size = count, state = items }
		spend(math.min(count, #entries), "hash", items)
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
		begin("ListItemsAsync", "hash", p.state)
		p.first += p.size
		pages.IsFinished = p.first + p.size > #p.entries
		spend(math.min(p.size, #p.entries - p.first + 1), "hash", p.state)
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
		local queue = structState[object].queue
		begin("AddAsync", "queue", queue)
		local size = jsonSize(v)
		local count, total = 0, 0
		for _, item in queue.items do
			if clock() < item.expires then
				count, total = count + 1, total + item.size
			end
		end
		structureRoom(count, total, size, true)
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
		local info = structState[object]
		local queue, waited = info.queue, 0
		begin("ReadAsync", "queue", queue)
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
				spend(#values - 1, "queue", queue)
				return values, id
			end
			if waitTimeout ~= -1 and waited + 2 > waitTimeout then
				return {}, nil
			end
			sleep(2)
			waited += 2
			spend(1, "queue", queue)
		end
	end)
	-- Removing after the invisibility timeout has no effect.
	host.method("MemoryStoreQueue", "RemoveAsync", function(object, id)
		if type(id) ~= "string" then
			fail("InvalidRequest", "The id must be a string returned by ReadAsync.")
		end
		local queue = structState[object].queue
		begin("RemoveAsync", "queue", queue)
		for i = #queue.items, 1, -1 do
			local item = queue.items[i]
			if item.readId == id and clock() < item.hiddenUntil then
				table.remove(queue.items, i)
			end
		end
	end)
	host.method("MemoryStoreQueue", "GetSizeAsync", function(object, excludeInvisible)
		local queue = structState[object].queue
		begin("GetSizeAsync", "queue", queue)
		local count = #visible(queue)
		if not excludeInvisible then
			for _, item in queue.items do
				count += if clock() < item.hiddenUntil then 1 else 0
			end
		end
		return count
	end)
end
