-- Experience configs, from fixtures. headless.configs maps keys to the published
-- values (strings, numbers, booleans or JSON tables) and headless.playerConfigs[userId]
-- to the values a player's conditions and experiments give them. After changing
-- them, headless.publishConfigs() makes a new version, as publishing does, and
-- SetTestingValue and ClearTestingValue make one too; each fires UpdateAvailable on
-- older snapshots. Snapshots keep the values of their version until Refresh. While
-- headless.configsUnavailable is true the service cannot load: the Get methods raise
-- an error until a version has loaded, and then return a LoadFailed snapshot of the
-- fixture's values, and Refresh changes nothing.
return function(host, env, signal)
	local method, event, headless = host.method, host.event, env.headless
	local ErrorState = Enum.ConfigSnapshotErrorState
	headless.configs = headless.configs or {}
	headless.playerConfigs = headless.playerConfigs or {}
	local testing, version, loaded = {}, 1, nil
	local snapshots = {}
	local function copy(v)
		return if type(v) == "table" then host.decode(host.encode(v)) else v
	end
	-- The values a snapshot of the current version holds, for a player or for all.
	local function current(player)
		local values = {}
		for k, v in headless.configs do
			values[k] = copy(v)
		end
		if player then
			for k, v in headless.playerConfigs[player.UserId] or {} do
				values[k] = copy(v)
			end
		end
		for k, v in testing do
			values[k] = copy(v)
		end
		return values
	end
	local function announce()
		version += 1
		for snap, s in snapshots do
			if host.isDestroyed(snap) then
				snapshots[snap] = nil
			elseif s.version < version then
				event(snap, "UpdateAvailable"):fire()
				event(snap, "Outdated"):fire()
				event(snap, "Changed"):fire("Outdated")
			end
		end
	end
	function headless.publishConfigs()
		announce()
	end
	local function serverOnly(o, name)
		if o:FindFirstAncestorOfClass("DataModel") ~= game then
			error(`{name} can only be called from the server`, 3)
		end
	end
	local function snapshot(player)
		env.task.wait()
		local snap = Instance.new("ConfigSnapshot")
		if headless.configsUnavailable then
			if not loaded then
				error("ConfigService could not load the experience's configs", 3)
			end
			snapshots[snap] = { values = current(player), player = player, version = loaded, failed = true }
		else
			loaded = version
			snapshots[snap] = { values = current(player), player = player, version = version }
		end
		return snap
	end
	method("ConfigService", "GetConfigAsync", function(cs)
		serverOnly(cs, "GetConfigAsync")
		return snapshot(nil)
	end)
	method("ConfigService", "GetConfigForPlayerAsync", function(cs, player)
		serverOnly(cs, "GetConfigForPlayerAsync")
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			error(`invalid argument #1 to 'GetConfigForPlayerAsync' (Player expected, got {typeof(player)})`, 2)
		end
		return snapshot(host.original and host.original(player) or player)
	end)
	local function key(k, n, name)
		if type(k) ~= "string" then
			error(`invalid argument #{n} to '{name}' (string expected, got {typeof(k)})`, 3)
		end
		return k
	end
	method("ConfigService", "SetTestingValue", function(cs, k, v)
		serverOnly(cs, "SetTestingValue")
		testing[key(k, 1, "SetTestingValue")] = copy(v)
		announce()
	end)
	method("ConfigService", "ClearTestingValue", function(cs, k)
		serverOnly(cs, "ClearTestingValue")
		if testing[key(k, 1, "ClearTestingValue")] ~= nil then
			testing[k] = nil
			announce()
		end
	end)
	local function stateOf(snap)
		return snapshots[snap] or { values = {}, version = version }
	end
	method("ConfigSnapshot", "GetValue", function(snap, k)
		return copy(stateOf(snap).values[key(k, 1, "GetValue")])
	end)
	local changed = {}
	method("ConfigSnapshot", "GetValueChangedSignal", function(snap, k)
		key(k, 1, "GetValueChangedSignal")
		changed[snap] = changed[snap] or {}
		changed[snap][k] = changed[snap][k] or signal()
		return changed[snap][k]
	end)
	-- Refresh takes the latest version, unless the service is unavailable, and fires the
	-- changed signal of each key whose value changed.
	method("ConfigSnapshot", "Refresh", function(snap)
		local s = snapshots[snap]
		if not s or headless.configsUnavailable then
			return
		end
		local old = s.values
		local wasOutdated, hadError = s.version < version, s.failed
		s.values, s.version, s.failed = current(s.player), version, nil
		loaded = version
		for k, v in s.values do
			if host.encode({ v }) ~= host.encode({ old[k] }) and changed[snap] and changed[snap][k] then
				changed[snap][k]:fire(copy(v))
			end
		end
		for k in old do
			if s.values[k] == nil and changed[snap] and changed[snap][k] then
				changed[snap][k]:fire(nil)
			end
		end
		if wasOutdated then
			event(snap, "Outdated"):fire()
			event(snap, "Changed"):fire("Outdated")
		end
		if hadError then
			event(snap, "Error"):fire()
			event(snap, "Changed"):fire("Error")
		end
	end)
	host.property("ConfigSnapshot", "UpdateAvailable", function(snap)
		return event(snap, "UpdateAvailable")
	end)
	host.derive("ConfigSnapshot", {
		Error = {
			function(snap)
				return if stateOf(snap).failed then ErrorState.LoadFailed else ErrorState.None
			end,
		},
		Outdated = {
			function(snap)
				return stateOf(snap).version < version
			end,
		},
	})
end
