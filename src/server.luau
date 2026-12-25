local host, scheduler, setupStores, setupClients, agent = ...
-- The instance model keeps enums in hash order, which changes between runs. Roblox
-- lists enums by name and an enum's items by value.
do
	local listed = {}
	local function sorted(list, key)
		table.sort(list, function(a, b)
			return key(a) < key(b)
		end)
		return list
	end
	local function ordered(sample, name, key)
		local read
		local function list(e)
			local items = listed[tostring(e)]
			if not items then
				items = sorted(read(e, name)(e), key)
				listed[tostring(e)] = items
			end
			return table.clone(items)
		end
		host.wrapIndex(sample, function(index)
			read = if type(index) == "function" then index else function(_, k)
				return index[k]
			end
			return function(e, k)
				if k == name then
					return list
				end
				return read(e, k)
			end
		end)
	end
	ordered(Enum.Material, "GetEnumItems", function(item)
		return item.Value
	end)
	ordered(Enum, "GetEnums", tostring)
end
-- The names of every member the simulator adds, events included, so a Collection
-- can refuse a callback for an event no class has.
host.memberNames = {}
do
	local addProperty = host.property
	function host.property(class, key, fn)
		host.memberNames[key] = true
		return addProperty(class, key, fn)
	end
end
local method, property = host.method, host.property
-- A script that builds or clears a place in one go leaves garbage faster than Luau
-- collects it, so whatever goes over many instances counts them here.
do
	local since = 0
	function host.tidied()
		since += 1
		if since == 500 then
			since = 0
			host.tidy()
		end
	end
end
local task, signal, heartbeat, run, clock, testTask, sleep, within, setSampler, invoke, phases, beatTime =
	scheduler(host.tidy, host.tidied)
host.heartbeatTime = beatTime
-- Every DataModel starts with the services Studio creates for a place, with the
-- Workspace's Camera and Terrain and StarterPlayer's script containers, so
-- `game.Lighting` and the like resolve at startup. A new place (no project) also
-- has the Teams service, as Studio's templates do.
do
	local core = {
		"Workspace",
		"Players",
		"Lighting",
		"MaterialService",
		"ReplicatedFirst",
		"ReplicatedStorage",
		"ServerScriptService",
		"ServerStorage",
		"StarterGui",
		"StarterPack",
		"StarterPlayer",
		"SoundService",
		"Chat",
		"TextChatService",
		"LocalizationService",
		"TestService",
	}
	if host.newPlace then
		table.insert(core, "Teams")
	end
	for _, name in core do
		game:GetService(name)
	end
	local ws = game:GetService("Workspace")
	local _ = ws.CurrentCamera, ws.Terrain
	local starter = game:GetService("StarterPlayer")
	for _, class in { "StarterPlayerScripts", "StarterCharacterScripts" } do
		if not starter:FindFirstChildOfClass(class) then
			Instance.new(class).Parent = starter
		end
	end
	-- Studio gives them to a place that lacks them, with either ChatVersion.
	local chat = game:GetService("TextChatService")
	if host.newPlace then
		chat.ChatVersion = Enum.ChatVersion.TextChatService
	end
	for _, class in {
		"ChatWindowConfiguration",
		"ChatInputBarConfiguration",
		"BubbleChatConfiguration",
		"ChannelTabsConfiguration",
	} do
		if not chat:FindFirstChildOfClass(class) then
			Instance.new(class).Parent = chat
		end
	end
end
local workspace = game:GetService("Workspace")
local players = game:GetService("Players")
local headless = { seed = host.seed, messages = {} }
host.clock, host.setSampler, host.invoke, host.phases = clock, setSampler, invoke, phases
host.running = phases.running
host.view = function()
	return headless.camera, #players:GetPlayers(), #headless.messages, headless.datastore.stats()
end
game.Name = "Game"
game.GameId = 0
game.PlaceId = 0
game.PlaceVersion = 0
game.PrivateServerId = ""
game.JobId = "headless-" .. host.seed
-- A seed outside 32 bits becomes the nearest one, whatever the processor's own cast
-- would make of it.
do
	local seed = math.randomseed
	function host.seedOf(n)
		n = tonumber(n)
		return if n == nil then nil elseif n ~= n then 0 else math.clamp(n, -2147483648, 2147483647)
	end
	local whole = table.clone(math)
	function whole.randomseed(...)
		local n = host.seedOf((...))
		if n then
			seed(n)
		else
			seed(...)
		end
	end
	host.mathLibrary = table.freeze(whole)
end
math.randomseed(host.seed)

-- Shutting down runs the BindToClose callbacks and waits up to 30 seconds for
-- them to return, as Roblox does. Close then fires, and shutdown waits for its
-- handlers within the same 30 seconds. The DataModel then tears down, firing
-- ServiceRemoving for each service.
local closing, closers = signal(), 0
method("DataModel", "BindToClose", function(root, fn)
	if root ~= game then
		error("BindToClose can only be called on the server.", 0)
	end
	closing:Connect(function(reason)
		closers += 1
		fn(reason)
		closers -= 1
	end)
end)
function headless.close()
	closing:fire(Enum.CloseReason.DeveloperShutdown)
	local waited = 0
	while closers > 0 and waited < 30 do
		waited += task.wait()
	end
	local function running(threads)
		for _, co in threads do
			if coroutine.status(co) ~= "dead" then
				return true
			end
		end
		return false
	end
	local handlers = game.Close:fireThreads()
	while running(handlers) and waited < 30 do
		waited += task.wait()
	end
	for _, child in game:GetChildren() do
		local _, service = host.classInfo(child.ClassName)
		if service then
			game.ServiceRemoving:fire(child)
		end
	end
end
-- A Studio playtest by default. --no-studio, or a test setting
-- headless.studio = false, reports a live server instead.
headless.studio = host.studio ~= false
method("RunService", "IsStudio", function()
	return headless.studio == true
end)
method("RunService", "IsRunning", function()
	return true
end)
property("RunService", "Heartbeat", function()
	return phases.beat
end)
local epoch = host.epoch or os.time()
-- The clocks that go on while a script runs. The time of the frames stands still for the
-- first reads in a frame, so scripts get even times. From then on each read takes what it
-- took in Studio on 2026-12-25, so a loop that watches a clock ends. With --real-clock a
-- script's own work counts from the frame's first read, and runs are no longer equal.
-- The work in a frame stays on the clocks after it, so no wait seems shorter than it was.
local stopwatch = os.clock
local offset, work, frameAt, reads, began = 0, 0, 0, 0, stopwatch()
local function frame()
	local at = clock()
	if at ~= frameAt then
		offset += work
		frameAt, work, reads, began = at, 0, 0, stopwatch()
	end
	return at + offset
end
-- What takes long in Studio puts the clocks ahead within a frame.
function host.spend(seconds)
	frame()
	if not host.realClock then
		work += seconds
	end
end
local function now(cost)
	local at = frame()
	if host.realClock then
		work = math.max(work, stopwatch() - began)
	else
		reads += 1
		if reads > 1000 then
			work += cost
		end
	end
	return at + work
end
method("Workspace", "GetServerTimeNow", function()
	return epoch + now(1.17e-7)
end)
local waits = {}
method("Instance", "WaitForChild", function(self, name, timeout)
	if name == nil then
		error("Argument 1 missing or nil", 0)
	elseif type(timeout) ~= "number" then
		-- Roblox ignores any other timeout and waits on.
		timeout = nil
	elseif not (timeout > 0) then
		error("illegal argument #2 (timeOut must be greater than 0)", 0)
	end
	local start = clock()
	local key = coroutine.running()
	local warned = false
	while true do
		local child = self:FindFirstChild(name)
		if child then
			waits[key] = nil
			return child
		end
		if clock() - start >= (timeout or (if host.playing then 30 else 5)) then
			waits[key] = nil
			if timeout then
				return nil
			end
			error("Missing child " .. self:GetFullName() .. "." .. name, 2)
		end
		if not timeout and not warned and clock() - start >= 5 and host.running then
			warned = true
			host.warn(`Infinite yield possible on '{self:GetFullName()}:WaitForChild("{name}")'`)
			local c = host.running()
			host.logStack(if c and c.game then c.game else game, debug.traceback(nil, 2))
		end
		if not waits[key] then
			waits[key] = { path = self:GetFullName() .. "." .. name, start = start, timeout = timeout }
		end
		task.wait()
	end
end)

-- Events kept outside the shared table, by instance, to disconnect on Destroy.
-- A copying event gives each handler its own copy of the tables it carries, and a
-- check may refuse to hand the event out.
host.guises(host, phases)
host.copies(host, function(value)
	return host.typeName(value)
end)
-- What is kept by object: strongly while it is in a tree, and as long as Lua holds it
-- otherwise.
do
	local all, enters = {}, {}
	-- Going through one lists those in a tree; entered() is told when one comes in.
	function host.byObject(entered)
		local loose = setmetatable({}, { __mode = "k" })
		local kept = setmetatable({}, { __index = loose })
		all[kept], enters[kept] = loose, entered
		return kept
	end
	function host.keep(kept, o, state)
		-- Some are listened to before the simulator has set up its own reads.
		local get = host.rawGet or function(from, key)
			return from[key]
		end
		local treed = get(o, "Parent") ~= nil or get(o, "ClassName") == "DataModel"
		rawset(kept, o, if treed then state else nil)
		all[kept][o] = if treed then nil else state
	end
	-- Everything kept, as a new table, so the objects may change meanwhile.
	function host.eachKept(kept)
		local out = table.clone(all[kept])
		setmetatable(out, nil)
		for o, state in next, kept do
			out[o] = state
		end
		return out
	end
	function host.rehome(o, parent)
		for kept, loose in all do
			local state = kept[o]
			if state then
				rawset(kept, o, if parent then state else nil)
				loose[o] = if parent then nil else state
				if parent and enters[kept] then
					enters[kept]()
				end
			end
		end
	end
	host.signals, host.ownSignals = host.byObject(), host.byObject()
end
local function eventProperty(class, name, limit, copy, check)
	property(class, name, function(self)
		if check then
			check(self, name)
		end
		local own = host.ownSignals[self]
		if not own then
			own = {}
			host.keep(host.ownSignals, self, own)
		end
		if not own[name] then
			local s = signal(limit)
			s.name, s.class, s.copy = name, class, copy
			own[name] = s
		end
		return own[name]
	end)
end
eventProperty("BindableEvent", "Event", nil, host.copyArgs)
method("BindableEvent", "Fire", function(self, ...)
	self.Event:fire(...)
end)
eventProperty("Players", "PlayerAdded")
eventProperty("Players", "PlayerRemoving")
method("Players", "GetPlayers", function(self)
	local list = {}
	for _, p in self:GetChildren() do
		if p:IsA("Player") and not (host.hasLeft and host.hasLeft(p)) then
			table.insert(list, p)
		end
	end
	return list
end)
method("Players", "GetPlayerByUserId", function(self, id)
	if host.userIdOf then
		id = host.userIdOf(id)
	end
	for _, p in self:GetPlayers() do
		if p.UserId == id then
			return p
		end
	end
	return nil
end)
-- Each spawn replaces the Backpack with a new one, filled from StarterPack and then
-- the player's StarterGear.
function host.refillBackpack(player)
	local gear = player:FindFirstChildOfClass("StarterGear")
	if not gear then
		gear = Instance.new("StarterGear")
		gear.Parent = player
	end
	for _, o in player:GetChildren() do
		if o:IsA("Backpack") then
			o:Destroy()
		end
	end
	local backpack = Instance.new("Backpack")
	backpack.Parent = player
	for _, from in { game:GetService("StarterPack"), gear } do
		for _, o in from:GetChildren() do
			local copy = o:Clone()
			if copy then
				copy.Parent = backpack
			end
		end
	end
end
-- Each spawn empties the PlayerGui, on the server and of what the client made itself,
-- and copies StarterGui into it again. LayerCollectors whose ResetOnSpawn is false stay,
-- and are copied on the first spawn alone.
local dressed = {}
local function resets(o)
	return not o:IsA("LayerCollector") or o.ResetOnSpawn
end
function host.resetGui(player)
	local gui = player:FindFirstChildOfClass("PlayerGui")
	local starter = game:GetService("StarterGui")
	if not gui or (dressed[player] and not starter.ResetPlayerGuiOnSpawn) then
		return
	end
	local copy = dressed[player] and host.clientCopy(player, gui)
	if copy then
		host.onClient(player, function()
			for _, o in copy:GetChildren() do
				if resets(o) and not host.original(o) then
					o:Destroy()
				end
			end
		end)
	end
	for _, o in if dressed[player] then gui:GetChildren() else {} do
		if resets(o) then
			o:Destroy()
		end
	end
	for _, o in starter:GetChildren() do
		if not dressed[player] or resets(o) then
			local new = o:Clone()
			if new then
				new.Parent = gui
			end
		end
	end
	dressed[player] = true
end
function headless.join(id, name)
	assert(not players:GetPlayerByUserId(id), "Duplicate user id")
	if host.refused and host.refused(id) then
		return nil
	end
	local player = Instance.new("Player")
	player.UserId = id
	player.Name = name or ("Player" .. id)
	player.DisplayName = player.Name
	if host.playerJoining then
		host.playerJoining(player)
	end
	if host.playing then
		for _, class in { "PlayerGui", "Backpack", "StarterGear" } do
			Instance.new(class).Parent = player
		end
	end
	player.Parent = players
	if host.connected then
		host.connected(player)
	end
	if host.assignTeam then
		host.assignTeam(player)
	end
	if host.syncClients then
		host.syncClients()
		headless.playerEvent("PlayerAdded", player)
	end
	players.PlayerAdded:fire(player)
	-- What a deferred handler sets, such as CharacterAutoLoads, counts already.
	if host.playing and host.phases.deferred then
		host.phases.flush()
	end
	if host.retryReceipts then
		host.retryReceipts(player)
	end
	if host.playing and player.Parent == players then
		if players.CharacterAutoLoads and not player.Character then
			host.loadCharacter(player)
		end
		if not host.noClients and not host.joining then
			host.launchClient(player)
		end
	end
	return player
end
for i = 1, if host.play then 0 else host.players do
	headless.join(i)
end

-- Allow server modules to register callbacks without connecting to Roblox.
-- An invocation can wait on callbackAssigned until a callback is set.
local assigned = {}
function host.callbackAssigned(instance, name)
	assigned[instance] = assigned[instance] or {}
	assigned[instance][name] = assigned[instance][name] or signal()
	return assigned[instance][name]
end
-- Scripts can set a callback but not read it.
local callbacks = {}
function host.callbackOf(instance, name)
	return callbacks[instance] and callbacks[instance][name]
end
host.isCallback = {}
local function callbackProperty(class, name, check)
	host.isCallback[name] = true
	property(class, name, function()
		error(`{name} is a callback member of {class}; you can only set the callback value, get is not available`, 0)
	end)
	host.setter(class, name, function(self, fn)
		if check then
			check(self, name)
		end
		fn = if type(fn) == "function" then fn else nil
		callbacks[self] = callbacks[self] or {}
		callbacks[self][name] = fn
		local waiting = assigned[self] and assigned[self][name]
		if fn and waiting then
			waiting:fire()
		end
	end)
end
callbackProperty("MarketplaceService", "ProcessReceipt", function(self)
	if host.contextOf(self) then
		error("Can only register ProcessReceipt callback on server", 0)
	end
end)
eventProperty("MarketplaceService", "PromptGamePassPurchaseFinished")
callbackProperty("BindableFunction", "OnInvoke")
-- An invocation waits until a callback is set. Values are copied on their way in and
-- out, and an error that is a table arrives as an empty message.
local function answer(ok, ...)
	if not ok then
		error(if type((...)) == "string" or type((...)) == "number" then (...) else "", 0)
	end
	return host.copyArgs(...)
end
method("BindableFunction", "Invoke", function(self, ...)
	local args = table.pack(host.copyArgs(...))
	while not host.callbackOf(self, "OnInvoke") do
		host.callbackAssigned(self, "OnInvoke"):Wait()
	end
	local trace, at = nil, clock()
	local results = table.pack(xpcall(host.callbackOf(self, "OnInvoke"), function(err)
		trace = debug.traceback(nil, 2)
		return err
	end, table.unpack(args, 1, args.n)))
	if trace and clock() == at then
		-- The log has it too, whoever catches it, unless the function yielded before.
		local dm = self:FindFirstAncestorOfClass("DataModel") or game
		local err = if type(results[2]) == "string" then host.translate(results[2]) else results[2]
		host.recordError(dm, err, trace)
	end
	return answer(table.unpack(results, 1, results.n))
end)
setupStores(host, headless, clock, sleep, task.cancel, signal, function()
	return epoch + clock()
end)

-- Independent, repeatable streams that draw what Studio draws for the same seed.
local Random = {}
local streams = setmetatable({}, { __mode = "k" })
local rolls = {}
local RandomMeta = {
	__tostring = function()
		return "Random"
	end,
	__eq = function(a, b)
		return streams[a]:same(streams[b])
	end,
	__index = function(_, key)
		if type(key) ~= "string" then
			error(`invalid argument #2 (string expected, got {host.typeName(key)})`, 2)
		end
		return rolls[key] or error(`{key} is not a valid member of Random`, 0)
	end,
	__newindex = function(_, key)
		if type(key) ~= "string" and type(key) ~= "number" then
			error(`invalid argument #2 (string expected, got {host.typeName(key)})`, 2)
		end
		error(`{tostring(key)} is not a valid member of Random`, 0)
	end,
}
phases.Random = RandomMeta
phases.opaque(RandomMeta, "Random")
local function fromStream(draw)
	local rng = setmetatable({}, RandomMeta)
	streams[rng] = draw
	return rng
end
local function streamOf(rng, name)
	return streams[rng]
		or error(
			if rng == nil
				then `missing argument #1 to '{name}' (Random expected)`
				else `invalid argument #1 to '{name}' (Random expected, got {host.typeName(rng)})`,
			3
		)
end
-- The two bounds a script gave.
local function bounds(...)
	for i = 1, 2 do
		local bound = select(i, ...)
		if i > select("#", ...) then
			error(`missing argument #{i + 1} (number expected)`, 3)
		elseif type(bound) == "boolean" or not tonumber(bound) then
			error(`invalid argument #{i + 1} (number expected, got {host.typeName(bound)})`, 3)
		end
	end
	local a, b = ...
	return tonumber(a), tonumber(b)
end
-- The copy continues the same sequence and advances on its own.
function rolls.Clone(rng)
	return fromStream(streamOf(rng, "Clone"):copy())
end
function rolls.NextNumber(rng, ...)
	local draw = streamOf(rng, "NextNumber")
	local n = select("#", ...)
	if n == 0 then
		return draw()
	elseif n == 1 then
		error("Random:NextNumber requires 0 or 2 arguments", 2)
	end
	local a, b = bounds(...)
	local r = draw()
	return math.min(a, b) * (1 - r) + math.max(a, b) * r
end
function rolls.NextInteger(rng, ...)
	return streamOf(rng, "NextInteger"):integer(bounds(...))
end
function rolls.Shuffle(rng, ...)
	local draw, items = streamOf(rng, "Shuffle"), ...
	if select("#", ...) == 0 then
		error("missing argument #2 (table expected)", 2)
	elseif type(items) ~= "table" then
		error(`invalid argument #2 (table expected, got {host.typeName(items)})`, 2)
	elseif table.isfrozen(items) then
		error("attempt to modify a readonly table", 0)
	end
	for i = 1, #items do
		if items[i] == nil then
			error(
				"Attempted to shuffle table containing nil values. This is not allowed because the table length may change.",
				0
			)
		end
	end
	for i = #items, 2, -1 do
		local j = draw:integer(1, i)
		items[i], items[j] = items[j], items[i]
	end
end
function rolls.NextUnitVector(rng)
	return Vector3.new(streamOf(rng, "NextUnitVector"):direction())
end
function Random.new(...)
	local seed = ...
	if seed ~= nil and (type(seed) == "boolean" or not tonumber(seed)) then
		error(`invalid argument #1 to 'new' (number expected, got {host.typeName(seed)})`, 2)
	end
	return fromStream(host.stream(tonumber(seed) or math.random(1, 2147483646)))
end

local base = host.environment()
local osLib = table.clone(os)
osLib.clock = function()
	return now(2.67e-8)
end
osLib.time = function(date)
	if date then
		return os.time(date)
	end
	return epoch + math.floor(clock())
end
-- Local time is UTC, as on a Roblox server, and now is the virtual clock's.
local date = os.date
osLib.date = function(...)
	local form, at = ...
	if type(form) == "string" and string.sub(form, 1, 1) ~= "!" then
		form = "!" .. form
	elseif form == nil then
		form = "!%c"
	end
	-- Local times before 1970 have no date.
	if type(at) == "number" and at < 0 and string.sub((...) or "%c", 1, 1) ~= "!" then
		return nil
	end
	local ok, answer = pcall(date, form, if at == nil then osLib.time() else at)
	if not ok then
		error(string.gsub(answer, "^[^:]*:%d+: ", ""), 2)
	end
	return answer
end
local shared = {
	task = phases.task,
	wait = phases.wait,
	spawn = phases.spawn,
	delay = phases.delay,
	workspace = workspace,
	headless = headless,
	Random = Random,
	os = osLib,
	math = host.mathLibrary,
	time = clock,
	shared = {},
	_G = {},
}
-- Test helpers for server events Roblox raises.
function headless.scheduleRestart(seconds, source, attributes)
	seconds = seconds or 0
	assert(type(seconds) == "number" and seconds >= 0, "Expected a number of seconds")
	source = source or Enum.CloseReason.DeveloperUpdate
	assert(typeof(source) == "EnumItem" and source.EnumType == Enum.CloseReason, "Expected a CloseReason")
	local DateTime = shared.DateTime
	local at = DateTime.fromUnixTimestampMillis(DateTime.now().UnixTimestampMillis + math.floor(seconds * 1000))
	game.ServerRestartScheduled:fire(at, source, table.clone(attributes or {}))
end
function headless.lowMemory()
	game.ServerLowMemoryWarning:fire()
end
-- A legacy AutoTest driver can report a failure without raising an error.
local sawCheck, sawSummary, failed = false, false, false
local function writePrint(...)
	local text = ...
	if type(text) == "string" and text:match("^%[AUTOTEST%] ") then
		if text:match("^%[AUTOTEST%] FAIL") or text:match("^%[AUTOTEST%] .-module failed") then
			failed = true
		end
		if text:match("^%[AUTOTEST%] PASS") then
			sawCheck = true
		end
		if text:match("^%[AUTOTEST%] SUMMARY") then
			sawSummary = true
			local count = text:match("failed=(%d+)")
			if tonumber(count) ~= 0 then
				failed = true
			end
		end
	end
	print(...)
end
local warnings = 0
local function writeWarn(...)
	warnings += 1
	local text = ...
	if type(text) == "string" and (text:match("^%[AUTOTEST%] .-failed:") or text:match("^%[AUTOTEST%] FAIL")) then
		failed = true
	end
	local args = table.pack(...)
	for i = 1, args.n do
		args[i] = tostring(args[i])
	end
	warn(table.concat(args, " ", 1, args.n))
end
-- print and warn also append to the DataModel's log; see logs.luau.
local logPrint, logWarn = writePrint, writeWarn
function shared.print(...)
	logPrint(...)
end
function shared.warn(...)
	logWarn(...)
end
host.writePrint, host.writeWarn = writePrint, writeWarn
-- What physics does with the instances a place starts with waits until every module has
-- given them their events and defaults.
local placed = {}
function host.oncePlaced(fn)
	table.insert(placed, fn)
end
host.physics(host, shared, workspace, heartbeat, signal)
-- What Studio gives a place file that says nothing about them.
do
	local lighting, players = game:FindFirstChildOfClass("Lighting"), game:FindFirstChildOfClass("Players")
	if lighting and math.abs(lighting.Brightness - 1.98125) < 1e-4 then
		lighting.Brightness = 1
	end
	if players and players.PreferredPlayers == 0 then
		host.rawSet(players, "PreferredPlayers", 1)
	end
end
host.accessories(host, shared)
host.dressing(host, shared)
host.bodyrig(host, shared)
host.avatarRules(host)
host.characterScripts(host)
host.playerScripts(host)
host.dataStoreOptions()
-- While the layout, a picture or a click is worked out, an instance's properties read as
-- styled, through the index below, and it has the components its styles give it.
host.styling = { on = false, of = {} }
function host.stylesAnything() -- until styles.luau loads
	return false
end
function host.asStyled(fn)
	return function(...)
		if host.styling.on or not host.stylesAnything() then
			return fn(...)
		end
		host.styling.on = true
		local r = table.pack(pcall(fn, ...))
		host.styling.on = false
		if not r[1] then
			error(r[2], 0)
		end
		return table.unpack(r, 2, r.n)
	end
end
host.services(host, shared, heartbeat, signal)
host.tools(host, shared)
host.bodies(host, shared, host.bodiesText)
host.globals(host, shared, function()
	return epoch + now(3.03e-7)
end)
host.watchChanges(host.styles(host, shared, host.isDestroyed))
host.csg(host, shared)
host.webstreams(host, shared)
host.virtualinput(host, shared)
host.touchScrolling(host, shared, heartbeat)
host.assets(host, shared)
host.images(host, shared)
host.meshes(host, shared)
host.calls(host, shared)
host.logs(host, shared)
host.inputActions(host, shared)
host.hearing(host, shared)
host.audio(host, shared, heartbeat)
host.effects(host, shared, heartbeat)
host.captures(host, shared)
host.commerce(host, shared)
host.generation(host, shared)
host.avatarCreation(host, shared, signal)
host.properties(host)
host.wraps(host, shared)
host.encoding(host)
host.sensors(host, shared)
host.dragDetectors(host, shared, heartbeat, signal)
host.adornments(host, shared)
host.chatWindow(host, shared, heartbeat)
host.coreGui(host, shared)
host.modelScale(host, shared)
host.controllers(host, shared)
host.movers(host, shared)
host.skateboards(host, shared)
host.bins(host)
host.animationCurves(host, shared)
host.constrainedValues(host)
host.matchmaking(host, shared)
host.joints(host, shared, heartbeat)
host.configs(host, shared, signal)
host.content(host, shared, signal)
host.stats(host, shared)
host.platform(host, shared)
host.avatarEditor(host, shared)
host.keyframes(host, shared)
host.ik(host, shared, heartbeat)
logPrint, logWarn = host.printers(game, writePrint, writeWarn)
host.handles(host, shared)
host.archivable(host)
host.touches(host, shared)
host.status(host)
host.descriptions(host)
host.unreleased(host, shared)
host.legacyChat(host, headless, shared)
host.composition(host, shared)
-- Events wait for the next resumption point where the place asks for it, as Studio's
-- templates do.
do
	local function read()
		local behavior = workspace.SignalBehavior.Name
		phases.deferred = behavior == "Deferred" or behavior == "AncestryDeferred"
	end
	read()
	host.afterWrite.SignalBehavior = read
end
host.links(host, shared)
host.leavers(host, shared, players)
host.testing(host, shared, phases)
host.engineErrors(host, shared, phases)
host.libraries(host, shared, phases)
phases.translate = host.translate
function phases.logError(text, owner)
	host.logError(if owner and owner.game then owner.game else game, text)
end
-- An error that ends a thread is reported on the DataModel that ran it.
function phases.onError(err, trace, co, owner)
	local dm = if owner and owner.game then owner.game else game
	return host.scriptError(dm, err, trace, co, function(env)
		return rawget(env, "task") == testTask
	end)
end
shared.tick = function()
	return epoch + now(2.67e-8)
end
function shared.elapsedTime()
	return now(2.67e-8)
end
-- The capitalized ones are functions of their own.
function shared.Wait(...)
	return phases.wait(...)
end
function shared.Spawn(...)
	phases.spawn(...)
end
function shared.Delay(...)
	phases.delay(...)
end
function shared.ElapsedTime()
	return now(2.67e-8)
end
shared.Workspace = workspace
shared.Game = game
if host.plain then
	host.plain._G = {}
	host.plain.warn = shared.warn
	host.plain.print = shared.print
end
local server = { cache = {}, loading = {}, globals = host.plain or shared }
-- Require by string inside a place, as Roblox resolves it: "./" starts at script.Parent, "../" at
-- script.Parent.Parent, "@self/" at script and "@game/" at game; then "." stays, ".." goes up, a name is a child.
local FAILED = "Requested module experienced an error while loading"
local function locate(target, script, root)
	if typeof(script) ~= "Instance" then
		error(`Cannot require "{target}" from code with no script: pass a ModuleScript instead`, 0)
	end
	local function fail(why)
		error(`error requiring "{target}": {why}`, 0)
	end
	local head, rest = string.match(target, "^([^/]*)/?(.*)$")
	local node = script
	if string.sub(target, 1, 2) == "./" or string.sub(target, 1, 3) == "../" then
		node, rest = script.Parent or fail('could not get parent of component "."'), target
	elseif string.lower(head) == "@game" then
		node = root
	elseif string.lower(head) ~= "@self" then
		fail(
			if string.sub(target, 1, 1) == "@"
				then `{head} is not a valid alias`
				else "require path must start with a valid prefix: ./, ../, or @"
		)
	end
	for part in string.gmatch(rest, "[^/]+") do
		if part == ".." then
			node = node.Parent or fail('could not get parent of component ".."')
		elseif part ~= "." then
			node = node:FindFirstChild(part) or fail(`could not resolve child component "{part}"`)
		end
	end
	if not node:IsA("ModuleScript") then
		error(`Unable to require module from given path '{target}'`, 0)
	end
	return node
end
local function compile(src, name, script, path, isTest, context)
	context = context or server
	local group = host.memoryGroup and host.memoryGroup(script, src)
	local cache, loading = context.cache, context.loading
	local env = setmetatable({ script = script }, { __index = context.globals })
	-- The default PlayerModule answers with the simulator's own controls.
	if context.controls and script == context.controls then
		env.__controls = context.controlState
	end
	-- Loaded code runs with the globals of the script that loads it. Tests always may;
	-- game scripts need ServerScriptService.LoadStringEnabled, on the server.
	function env.loadstring(...)
		if select("#", ...) == 0 then
			error("missing argument #1 to 'loadstring' (string expected)", 2)
		end
		local text, name = ...
		host.unsafeEnvironment(env)
		if not (isTest or path) then
			local service = game:GetService("ServerScriptService")
			local ok, allowed = pcall(host.rawGet, service, "LoadStringEnabled")
			if env.game ~= game or not (ok and allowed) then
				error("loadstring() is not available", 0)
			end
		end
		return host.loadstring(tostring(text), if name ~= nil then tostring(name) else tostring(text), env)
	end
	if isTest then
		env.task, env.spawn, env.delay = testTask, phases.test.spawn, phases.test.delay
	end
	function env.require(target)
		local key, source, label, module, file
		if type(target) == "string" and not path then
			target = locate(target, script, env.game)
		end
		if type(target) == "string" then
			file, source = host.resolve(path, target)
			key, label = file, file
		else
			if type(target) == "number" then
				error(
					`Downloading asset failed for asset id {target}.  Is the asset id correct and is the asset type "Model"?`,
					0
				)
			elseif typeof(target) ~= "Instance" or not target:IsA("ModuleScript") then
				error("Attempted to call require with invalid argument(s).", 0)
			end
			key, module, label = target, target, target:GetFullName()
		end
		-- One that another thread is still loading is waited for, unless it waits for
		-- this very module itself.
		local waits = context.waits
		if not waits then
			waits = {}
			context.waits = waits
		end
		local me = path or script
		while cache[key] == nil and loading[key] do
			local at = key
			while at do
				if at == me then
					error("Requested module was required recursively", 0)
				end
				at = waits[at]
			end
			table.insert(loading[key], coroutine.running())
			coroutine.yield()
		end
		local result = cache[key]
		if not result then
			local threads = {}
			loading[key] = threads
			if me then
				waits[me] = key
			end
			local trace
			result = table.pack(xpcall(function()
				return compile(source or module.Source, label, module, file, false, context)()
			end, function(err)
				trace = debug.traceback(nil, 2)
				return err
			end))
			loading[key] = nil
			if me then
				waits[me] = nil
			end
			-- A test hears the cause again each time. In the game the cause is logged, and
			-- every require of the module says only that it failed, as in Studio.
			if not result[1] and not (isTest or path) then
				host.logError(context.game or game, tostring(host.translate(result[2])), trace)
				result = { false, FAILED, n = 2 }
			end
			if result[1] or not (isTest or path) then
				cache[key] = result
			end
			-- After the one that loaded it.
			for _, co in threads do
				task.defer(co)
			end
		end
		if not result[1] then
			error(if isTest or path then label .. ": " .. tostring(result[2]) else FAILED, if isTest or path then 2 else 0)
		elseif result.n ~= 2 then
			error("Module code did not return exactly one value", 0)
		end
		return result[2]
	end
	local thread = coroutine.create(function()
		setfenv(0, env)
		if group then
			host.setMemoryGroup(group)
		end
		return host.compile(src, name, env)
	end)
	local ok, result = coroutine.resume(thread)
	if not ok then
		error(result, 0)
	end
	if group and type(result) == "function" then
		return function(...)
			host.setMemoryGroup(group)
			return result(...)
		end
	end
	return result
end
setmetatable(shared, { __index = base })

-- Parallel Luau. The scripts of one Actor share a script context of their own, as
-- they share a Luau VM in Roblox: their own module cache, _G and shared, and a task
-- library whose desynchronize and synchronize switch the running thread's phase.
-- The context is that of the closest Actor, on the server or one client.
local actorKey, actorContexts = {}, {}
function host.actorContext(actor, base)
	local ctx = actorContexts[actor]
	if not ctx then
		local actorTask = table.clone(phases.task)
		actorTask.desynchronize, actorTask.synchronize = phases.desynchronize, phases.synchronize
		local globals = setmetatable(
			{ task = actorTask, _G = {}, shared = {}, [actorKey] = actor },
			{ __index = base.globals }
		)
		ctx = { cache = {}, loading = {}, globals = globals, controls = base.controls, controlState = base.controlState }
		actorContexts[actor] = ctx
	end
	return ctx
end
-- The Actor whose context a function was compiled in, or nil.
local function actorOf(fn)
	local ok, env = pcall(host.environment, fn)
	return if ok and type(env) == "table" then env[actorKey] else nil
end
function phases.inActor(fn)
	return actorOf(fn) ~= nil
end
host.inParallel = phases.inParallel
method("Instance", "GetActor", function(o)
	local node = o
	while node do
		if node:IsA("Actor") then
			return node
		end
		node = node.Parent
	end
	return nil
end)
-- Messages go to the callbacks bound when they arrive, a moment after SendMessage.
-- Tables are copied, as between VMs; instances, SharedTables and other values are not.
local topics = {}
local function topic(actor, name)
	topics[actor] = topics[actor] or {}
	topics[actor][name] = topics[actor][name] or signal()
	return topics[actor][name]
end
local function bind(parallel)
	return function(actor, name, fn)
		if type(name) ~= "string" then
			error(`Unable to cast {typeof(name)} to string`, 2)
		elseif type(fn) ~= "function" then
			error(`Unable to cast {typeof(fn)} to function`, 2)
		end
		local mine = actorOf(fn)
		if not mine or not (mine == actor or mine:IsDescendantOf(actor)) then
			error("Only scripts that are descendants of an Actor can bind to its messages", 2)
		end
		return topic(actor, name):Connect(if parallel
			then function(...)
				phases.desynchronize()
				fn(...)
			end
			else fn)
	end
end
method("Actor", "BindToMessage", bind(false))
method("Actor", "BindToMessageParallel", bind(true))
local function copyMessage(v, seen)
	if type(v) == "function" or type(v) == "thread" then
		error(`{type(v)} values cannot be sent to an Actor`, 0)
	elseif type(v) ~= "table" then
		return v
	elseif seen[v] then
		return seen[v]
	end
	local t = {}
	seen[v] = t
	for k, x in v do
		t[copyMessage(k, seen)] = copyMessage(x, seen)
	end
	return t
end
method("Actor", "SendMessage", function(actor, name, ...)
	if not actor:IsDescendantOf(game) then
		error("Actor:SendMessage may only be called on Actors attached to the DataModel.", 0)
	end
	local args = table.pack(...)
	local ok, err = pcall(function()
		for i = 1, args.n do
			args[i] = copyMessage(args[i], {})
		end
	end)
	if not ok then
		error(err, 2)
	end
	task.defer(function()
		topic(actor, name):fire(table.unpack(args, 1, args.n))
	end)
end)
-- One registry of named SharedTables for each DataModel.
local registries = {}
method("SharedTableRegistry", "GetSharedTable", function(registry, name)
	if type(name) ~= "string" then
		error(`Unable to cast {typeof(name)} to string`, 2)
	end
	registries[registry] = registries[registry] or {}
	registries[registry][name] = registries[registry][name] or shared.SharedTable.new()
	return registries[registry][name]
end)
method("SharedTableRegistry", "SetSharedTable", function(registry, name, st)
	if type(name) ~= "string" then
		error(`Unable to cast {typeof(name)} to string`, 2)
	elseif st ~= nil and not host.sharedTable(st) then
		error(`Unable to cast {typeof(st)} to SharedTable`, 2)
	end
	registries[registry] = registries[registry] or {}
	registries[registry][name] = st
end)
setupClients(host, headless, compile, shared, task, testTask, within, signal, eventProperty, callbackProperty)
-- A generator module compiled for the DataModel holding `o`. Procedural models in the
-- place generate once scripts can run.
function host.compileModule(module, o)
	return compile(module.Source, module:GetFullName(), module, nil, false, host.contextOf(o))
end
host.procedural(host, shared)
-- The sounds saved as Playing.
for _, sound in game:QueryDescendants("Sound") do
	host.meetSound(sound)
end
host.videos(host, shared, heartbeat)
host.gamepadCursorSetup(host, shared)
host.serialization(host, shared)
host.recommendations(host, shared, signal)
host.reflection(host, shared)
host.rigs(host, shared)
host.drawings(host, shared)
host.retired(host)
host.groupIds(host)
host.standingServices(game)
host.legacy(host, shared, heartbeat)
host.haptics(host, shared)
host.viewports(host)
for _, fn in placed do
	fn()
end
-- Scripts read enums and their items in their innermost loops, so each is looked up once.
do
	local enums, items = {}, {}
	local function named(k)
		if type(k) ~= "string" and type(k) ~= "number" then
			error(`invalid argument #2 (string expected, got {host.typeName(k)})`, 3)
		end
	end
	host.wrapIndex(Enum.Material, function(index)
		return function(e, k)
			local known = items[e]
			local item = known and known[k]
			if item then
				return item
			end
			named(k)
			item = index(e, k)
			if known and typeof(item) == "EnumItem" then
				known[k] = item
			end
			return item
		end
	end)
	host.wrapIndex(Enum, function(index)
		return function(all, k)
			local enum = enums[k]
			if not enum then
				named(k)
				enum = index(all, k)
				if typeof(enum) == "Enum" then
					enums[k], items[enum] = enum, {}
				end
			end
			return enum
		end
	end)
end
local started = {}
function headless.start(script)
	assert(script:IsA("Script"), "Expected a server Script")
	started[script] = true
	local actor = script:GetActor()
	local context = if actor then host.actorContext(actor, server) else nil
	return task.spawn(compile(script.Source, script:GetFullName(), script, nil, false, context))
end

function headless.boot()
	local scripts = {}
	local storage = game:GetService("ReplicatedStorage")
	for _, root in { game:GetService("ServerScriptService"), workspace, storage } do
		for _, obj in root:GetDescendants() do
			if
				obj.ClassName == "Script"
				and not obj.Disabled
				and not started[obj]
				and (root ~= storage or obj.RunContext == Enum.RunContext.Server)
				and (obj.RunContext == Enum.RunContext.Legacy or obj.RunContext == Enum.RunContext.Server)
			then
				table.insert(scripts, obj)
			end
		end
	end
	table.sort(scripts, function(a, b)
		return a:GetFullName() < b:GetFullName()
	end)
	local names = {}
	for _, obj in scripts do
		if obj.Parent and not obj.Disabled then
			table.insert(names, obj:GetFullName())
			headless.start(obj)
		end
	end
	return names
end
function headless.play(count, serverOnly)
	assert(
		not host.playing and not next(started) and #players:GetPlayers() == 0,
		"Play needs a fresh zero-player session"
	)
	host.playing, host.noClients = true, serverOnly
	if not workspace:FindFirstChildOfClass("Terrain") then
		Instance.new("Terrain").Parent = workspace
	end
	if not serverOnly then
		host.defaultPlayerScripts()
	end
	local names = headless.boot()
	host.oldChat(serverOnly)
	host.joining = true
	-- StarterCharacterScripts can contain ordinary server scripts as well.
	workspace.DescendantAdded:Connect(function(obj)
		if
			obj.ClassName == "Script"
			and obj.RunContext ~= Enum.RunContext.Client
			and not obj.Disabled
			and not started[obj]
		then
			task.defer(function()
				if obj.Parent and obj:IsDescendantOf(workspace) and not obj.Disabled and not started[obj] then
					headless.start(obj)
				end
			end)
		end
	end)
	for i = 1, count do
		headless.join(i)
	end
	host.joining = false
	if not serverOnly then
		host.autoSync(heartbeat)
		for _, p in players:GetPlayers() do
			host.launchClient(p)
		end
	end
	assert(
		#names > 0 or #host.clientScripts > 0 or host.scriptsWait,
		"No enabled scripts started. Check the script locations, client mode and player count."
	)
end
function headless.status()
	local names, pending = {}, {}
	for co, name in waits do
		if coroutine.status(co) ~= "dead" then
			table.insert(pending, name.path)
		end
	end
	table.sort(pending)
	for obj in started do
		if obj.Parent and not host.defaultScript(obj) then
			table.insert(names, obj:GetFullName())
		end
	end
	table.sort(names)
	return {
		scripts = names,
		waiting = pending,
		clientScripts = table.clone(host.clientScripts),
		limits = table.clone(headless.limits),
		missingAssets = table.clone(headless.missingAssets),
		messages = #headless.messages,
		seed = headless.seed,
		warmup = host.warmup,
		warnings = warnings,
		physics = table.clone(headless.physics),
		analytics = #headless.analytics,
		players = #players:GetPlayers(),
		time = clock(),
	}
end
host.status = function()
	return host.encode(headless.status())
end
host.checks = function()
	assert(not failed, "AutoTest reported failures")
end
-- The commonest members have nothing to add to what the instance holds, so a read of
-- one skips the checks and computed values above unless a phase guards its members.
do
	local native, phases = host.nativeGet, host.phases
	local classes = host.classes
	local routes, readSlot, slow, derivedNil = host.routes, host.readSlot, host.slowRead, host.derivedNil
	-- What a part holds is what it reads, and a class has one function for a method.
	local SOLID =
		{ Anchored = true, CFrame = true, CanCollide = true, CanQuery = true, Massless = true, Material = true, Reflectance = true, RootPriority = true, Size = true }
	local PLAIN = { MeshPart = SOLID, UnionOperation = SOLID, WedgePart = SOLID, CornerWedgePart = SOLID, TrussPart = SOLID, Part = table.clone(SOLID) }
	PLAIN.Part.Shape = true
	local methods = {}
	for _, name in
		{
			"FindFirstAncestorOfClass",
			"FindFirstAncestorWhichIsA",
			"FindFirstChild",
			"GetAttribute",
			"GetAttributeChangedSignal",
			"GetPropertyChangedSignal",
			"SetAttribute",
			"FindFirstChildOfClass",
			"FindFirstChildWhichIsA",
			"GetChildren",
			"GetDescendants",
			"IsA",
			"IsDescendantOf",
		}
	do
		methods[name] = {}
	end
	local styling = host.styling
	host.wrapIndex(game, function(index)
		return function(o, k)
			if phases.guarded then
				return index(o, k)
			elseif k == "Parent" or k == "Name" then
				return native(o, k)
			elseif styling.on then
				local st = styling.of[o]
				local v = st and st.shown[k]
				if v ~= nil then
					return v
				end
			end
			local class = classes[o]
			if not class then
				class = native(o, "ClassName")
				classes[o] = class
			end
			if k == "ClassName" then
				return class
			end
			local plain = PLAIN[class]
			if plain and plain[k] then
				return native(o, k)
			elseif plain and k == "Position" then
				return native(o, "CFrame").Position
			end
			local known = methods[k]
			if known then
				local fn = known[class]
				if not fn then
					fn = index(o, k)
					known[class] = fn
				end
				return fn
			end
			local of = routes[class]
			local route = of and of[k]
			if route == nil then
				route = host.routeOf(o, class, k)
			end
			if type(route) == "number" then
				local v = readSlot(o, route)
				if v ~= nil and v ~= slow then
					return v
				end
			elseif route then
				-- What it raises, and nil, are for the functions above to deal with.
				local ok, v = pcall(route, o)
				if ok and v ~= nil and type(v) ~= "function" then
					return if v == derivedNil then nil else v
				end
			end
			return index(o, k)
		end
	end)
end
if host.session then
	return agent(host, headless, compile, run, sleep, clock)
end

return function(src, name)
	host.testSource = name
	host.watchMemory(src)
	local test = compile(src, name, nil, name, true)
	run(function()
		if host.play then
			if host.warmup > 0 then
				sleep(host.warmup)
			end
			headless.play(host.players, host.serverOnly)
		elseif host.boot then
			local names = headless.boot()
			assert(#names > 0, "No enabled server scripts found")
			print("Started", table.concat(names, ", "))
		end
		if not host.play then
			host.autoSync(heartbeat)
		end
		local result = test()
		if type(result) == "function" then
			result = result()
		end
		if host.duration > 0 then
			task.wait(host.duration)
		end
		assert(result == nil or result == true, "Test must assert, return true or return a test function")
	end)
	if host.boot or host.play then
		print("Simulation", host.encode(headless.status()))
	end
	if host.play then
		for co, w in waits do
			if not w.timeout and coroutine.status(co) ~= "dead" and clock() - w.start >= 5 then
				error("Unresolved WaitForChild at end of Play: " .. w.path)
			end
		end
	end
	if host.strict then
		local status = headless.status()
		assert(not next(status.limits), "Play used approximations or missing fixtures: " .. host.encode(status.limits))
		assert(#status.waiting == 0, "Unresolved WaitForChild: " .. table.concat(status.waiting, ", "))
	end
	if host.failOnWarn then
		assert(warnings == 0, tostring(warnings) .. " warning(s) emitted")
	end
	assert(not failed, "AutoTest reported failures")
	assert(not sawCheck or sawSummary, "Missing AutoTest summary")
end
