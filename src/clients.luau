-- A separate public instance tree and script environment per active player.
-- The scheduler interleaves them on the same virtual server clock.
return function(host, headless, compile, shared, task, testTask, within, signal, eventProperty, callbackProperty)
	local players = game:GetService("Players")
	host.clientScripts = {}
	local clients, byGame = {}, {}
	-- Roblox does not publish its queue size. This bound only stops runaway growth.
	local queueLimit = 256
	local early, overflowed = {}, {}
	local clientArgs
	-- The one-way delay between the server and a client: headless.latency in
	-- seconds, or --network-latency.
	local function latency()
		local v = tonumber(headless.latency) or host.networkLatency or 0
		return math.max(0, v)
	end
	local function later(fn, ...)
		local d = latency()
		if d > 0 then
			task.delay(d, fn, ...)
		else
			fn(...)
		end
	end
	host.later = later
	local function deliver(remote, name, ...)
		local event = remote[name]
		if not event:post(...) and not overflowed[event] then
			overflowed[event] = true
			shared.warn(
				"Remote event invocation queue exhausted for "
					.. remote:GetFullName()
					.. "; did you forget to implement "
					.. name
					.. "?"
			)
		end
	end
	-- Hold events sent before the player's client environment exists.
	local function hold(player, remote, args)
		early[player] = early[player] or { counts = {} }
		local queue = early[player]
		local count = queue.counts[remote] or 0
		if count < queueLimit then
			queue.counts[remote] = count + 1
			table.insert(queue, { remote = remote, args = args })
		end
	end
	local function releaseEarly(c)
		local queue = early[c.player]
		early[c.player] = nil
		for _, item in ipairs(queue or {}) do
			local remote = c.forward[item.remote]
			if remote then
				deliver(remote, "OnClientEvent", clientArgs(c, table.unpack(item.args, 1, item.args.n)))
			end
		end
	end
	local services = {
		"Players",
		"ReplicatedStorage",
		"ReplicatedFirst",
		"Workspace",
		"Lighting",
		"StarterPlayer",
		"StarterGui",
		"SoundService",
		"Teams",
		"StarterPack",
		"TextChatService",
		"Chat",
		"MaterialService",
		"LocalizationService",
	}
	local above = host.finds.FindFirstAncestorOfClass
	local function clientOf(instance)
		local place = above(instance, "DataModel")
		return place and byGame[place]
	end
	-- The server never counts as loaded, as in Studio. A client launched for Play loads
	-- once its ReplicatedFirst scripts have started; other clients load as they start.
	host.method("DataModel", "IsLoaded", function(dm)
		local c = byGame[dm]
		return c ~= nil and c.loaded ~= false
	end)
	host.property("DataModel", "Loaded", function(dm)
		return host.event(dm, "Loaded")
	end)
	host.method("RunService", "IsClient", function(self)
		return self.Parent ~= game
	end)
	host.method("RunService", "IsServer", function(self)
		return self.Parent == game
	end)

	function host.original(obj)
		local c = clientOf(obj)
		if c then
			return c.reverse[obj]
		end
	end
	-- The client whose DataModel holds an instance, or nil for the server's.
	function host.contextOf(o)
		return clientOf(o)
	end
	-- Runs fn in the context of the client that holds a copy.
	function host.onCopy(copy, fn)
		local c = clientOf(copy)
		if c and not c.gone then
			within(c, task.spawn, fn)
		end
	end
	function host.replicas(obj)
		local list = {}
		for _, c in clients do
			local copy = c.forward[obj]
			if copy then
				table.insert(list, copy)
			end
		end
		return list
	end
	function host.replica(workspace, part)
		local c = byGame[workspace.Parent]
		if c then
			return c.forward[part]
		end
		return nil
	end
	-- Instance streaming, while the server's Workspace has StreamingEnabled. A client
	-- holds the Workspace's other instances from the start, and each part and Atomic
	-- model once src/regions.luau has it come. With the Improved ModelStreamingBehavior a
	-- model with parts comes with its first part and leaves with its last. What the
	-- server puts into the Workspace streams in after the frame's messages. While
	-- headless.lowMemoryClients[userId] is true (set it with headless.setMemoryLow), the
	-- client is low on memory: whatever the behavior, what lies outside StreamingMinRadius
	-- streams out and stays out, as Roblox's LowMemory behavior frees memory; with no
	-- measure of how much to free, all of it goes.
	local serverWorkspace = game:GetService("Workspace")
	local function persistsFor(c, model)
		local mode = model.ModelStreamingMode.Name
		return mode == "Persistent"
			or (mode == "PersistentPerPlayer" and table.find(model:GetPersistentPlayers(), c.player) ~= nil)
	end
	-- A player's character is always held, whatever it carries.
	local function ofCharacter(o)
		while o and o ~= serverWorkspace do
			if o:IsA("Model") and players:GetPlayerFromCharacter(o) then
				return true
			end
			o = o.Parent
		end
		return false
	end
	local regions = host.regions(host, game, headless, persistsFor, ofCharacter)
	local function improved()
		return serverWorkspace.ModelStreamingBehavior == Enum.ModelStreamingBehavior.Improved
	end
	-- Whether a Workspace descendant waits for its region.
	local function streamedOut(c, child)
		local model = child:IsA("Model")
		if
			not (model or child:IsA("BasePart") or regions.owned(child))
			or child == serverWorkspace
			or child.ClassName == "Terrain"
			or c.streamed[child]
			or not regions.active()
			or not child:IsDescendantOf(serverWorkspace)
			or ofCharacter(child)
		then
			return false
		elseif model then
			local top = regions.outermost(child)
			if top then
				return not c.streamed[top]
			end
			return improved() and child:FindFirstChildWhichIsA("BasePart", true) ~= nil
		end
		return true
	end
	local function hidden(c, child)
		-- Cameras do not replicate: each client has its own.
		if child.ClassName == "Camera" then
			return true
		end
		if child.ClassName == "PlayerGui" or child.ClassName == "Backpack" or child.ClassName == "StarterGear" then
			return child.Parent ~= c.player
		end
		return streamedOut(c, child)
	end
	-- A clone keeps its references to instances outside the cloned tree. On a
	-- client they must point at its own copies, or stay nil until those arrive.
	local refCache = {}
	-- Read-only references the simulator sets and replicates itself, which a clone
	-- would otherwise carry over pointing at the server's instances.
	local HOST_REFS = { Seat = { "Occupant" }, VehicleSeat = { "Occupant" }, Humanoid = { "SeatPart" } }
	local function pointAt(c, copy, key, target)
		local mapped = target and c.forward[target]
		pcall(function()
			-- Sit comes before the seat, and goes before it.
			if key == "SeatPart" and copy[key] ~= mapped then
				local h = c.reverse[copy]
				local sits = h.Sit
				if copy.Sit ~= sits and not (not mapped and host.rises[h]) then
					copy.Sit = sits
				end
			end
			if copy[key] ~= mapped then
				copy[key] = mapped
			end
		end)
		if target and not mapped then
			c.unresolved[target] = c.unresolved[target] or {}
			table.insert(c.unresolved[target], { copy, key })
		end
	end
	local assume
	local function refsOut(c, original, replica)
		local keys = refCache[original.ClassName]
		if not keys then
			keys = host.refProperties(original.ClassName)
			for _, key in HOST_REFS[original.ClassName] or {} do
				table.insert(keys, key)
			end
			refCache[original.ClassName] = keys
		end
		for _, key in keys do
			local ok, target = pcall(function()
				return original[key]
			end)
			if ok and (target ~= nil or replica[key] ~= nil) then
				pointAt(c, replica, key, target)
			end
		end
	end
	local function refsIn(c, original, replica)
		local waiting = c.unresolved[original]
		if waiting then
			c.unresolved[original] = nil
			for _, entry in waiting do
				local copy, key = entry[1], entry[2]
				local source = c.reverse[copy]
				if key == "Character" and source and source.ClassName == "Player" then
					if source.Character == original then
						assume(c, source, original)
					end
				elseif source and source[key] == original then
					pcall(function()
						copy[key] = replica
					end)
				end
			end
		end
	end
	-- A fresh clone already carries the attributes, binary strings included.
	-- Record them so syncNode only sets later changes.
	local function mirror(c, original, replica)
		c.forward[original] = replica
		c.reverse[replica] = original
		host.copies[replica], host.holders[replica] = original, c
		refsOut(c, original, replica)
		refsIn(c, original, replica)
		c.attributes[original] = original:GetAttributes()
		for key, value in c.attributes[original] do
			local own = host.clientHandle(value, c.copyOf)
			if own ~= value then
				host.holdHandle(replica, key, own)
			end
		end
		local children = original:GetChildren()
		local copies = replica:GetChildren()
		for i, child in children do
			local clone = copies[i]
			if not clone then
				-- It came since the copy was made: the next sync brings it.
				break
			elseif hidden(c, child) then
				clone:Destroy()
			else
				mirror(c, child, clone)
			end
		end
	end
	local function syncNode(c, original, replica, visited)
		visited[original] = true
		-- What the client's scripts changed stays until the server changes it again.
		if original:IsA("BasePart") then
			host.replicating = true
			local frame = host.sentFrame(original.CFrame)
			if frame ~= replica.CFrame and not host.keeps(replica, "CFrame") then
				replica.CFrame = frame
			end
			if original.Size ~= replica.Size and not host.keeps(replica, "Size") then
				replica.Size = original.Size
			end
			if original.CanCollide ~= replica.CanCollide and not host.keeps(replica, "CanCollide") then
				replica.CanCollide = original.CanCollide
			end
			if original.CanQuery ~= replica.CanQuery and not host.keeps(replica, "CanQuery") then
				replica.CanQuery = original.CanQuery
			end
			if original.AssemblyAngularVelocity ~= Vector3.zero then
				replica.AssemblyAngularVelocity = original.AssemblyAngularVelocity
			end
			host.replicating = nil
		elseif original:IsA("Humanoid") then
			if original.MaxHealth ~= replica.MaxHealth then
				replica.MaxHealth = original.MaxHealth
			end
			if original.Health ~= replica.Health then
				replica.Health = original.Health
			end
		end
		local attrs = original:GetAttributes()
		local last = c.attributes[original] or {}
		for key in last do
			if attrs[key] == nil then
				replica:SetAttribute(key, nil)
			end
		end
		for key, value in attrs do
			if value ~= last[key] then
				if string.sub(key, 1, 3) == "RBX" then
					-- Studio's own, which scripts cannot set and the model may refuse.
					pcall(host.rawGet(replica, "SetAttribute"), replica, key, value)
				else
					replica:SetAttribute(key, host.clientHandle(value, c.copyOf))
				end
			end
		end
		c.attributes[original] = attrs
		if original:IsA("ValueBase") and not original:IsA("ObjectValue") then
			if original.Value ~= c.values[original] then
				replica.Value = original.Value
			end
			c.values[original] = original.Value
		end
		for _, child in original:GetChildren() do
			if hidden(c, child) then
				continue
			end
			local clone = c.forward[child]
			if not clone then
				clone = host.cloneWhole(child)
				host.sendFrames(clone)
				mirror(c, child, clone)
				clone.Parent = replica
			end
			if host.isDestroyed(clone) then
				-- A client's script destroyed it, and there it stays gone.
				visited[child] = true
				for _, item in child:GetDescendants() do
					visited[item] = true
				end
				continue
			end
			-- So does where a client's script put it, until the server moves it.
			if clone.Parent ~= replica and c.under[child] ~= original then
				clone.Parent = replica
			end
			c.under[child] = original
			if clone.Name ~= child.Name then
				clone.Name = child.Name
			end
			syncNode(c, child, clone, visited)
		end
	end
	-- Each side counts its own DistributedGameTime and has its own CurrentCamera, so
	-- they do not replicate.
	-- Keys each side keeps for itself. A client's copy of a part reads the server's
	-- AssemblyLinearVelocity unless the client sets its own.
	local OWN = { DistributedGameTime = true, CurrentCamera = true, AssemblyLinearVelocity = true }
	-- Sitting down or standing up on the clients: Sit, SeatPart and Seated, in that order.
	-- The engine makes the local character's VehicleSeat the camera's subject, and its
	-- Humanoid again afterwards, whatever the subject was, with CameraType Custom.
	function host.seatedOut(h, on)
		for _, c in clients do
			local copy = c.forward[h]
			if copy and not c.gone then
				local before = host.replicating
				host.replicating = true
				pointAt(c, copy, "SeatPart", h.SeatPart)
				if copy.Sit ~= h.Sit then
					copy.Sit = h.Sit
				end
				host.replicating = before
				local mine = c.watched ~= nil and copy.Parent == c.watched
				local cam = c.game:GetService("Workspace").CurrentCamera
				local seat = copy.SeatPart
				local function back()
					if c.aboard and mine and cam then
						cam.CameraType = Enum.CameraType.Custom
						cam.CameraSubject = copy
					end
					c.aboard = nil
				end
				if on and mine and cam and seat and seat:IsA("VehicleSeat") then
					cam.CameraType = Enum.CameraType.Custom
					cam.CameraSubject, c.aboard, c.boarding = seat, seat, true
				elseif not on and c.aboard and not c.aboard:IsDescendantOf(c.game) then
					back()
				end
				within(c, task.spawn, function()
					copy.Seated:fire(on, if on then seat else nil)
				end)
				if not on then
					back()
				end
			end
		end
	end
	-- The engine points the camera at each new local character's Humanoid.
	local function watch(c)
		local me = c.forward[c.player]
		local current = me and me.Character
		if current and c.watched ~= current then
			local humanoid = current:FindFirstChildOfClass("Humanoid")
			if humanoid then
				c.watched = current
				c.game:GetService("Workspace").CurrentCamera.CameraSubject = humanoid
				c.resetCamera = true
			end
		end
	end
	-- A player's character changes on a client: once the model has come, whose parts
	-- follow one by one. The client clears its own player's interfaces in between.
	function assume(c, player, original)
		local target, current = c.forward[player], c.forward[original]
		if original and not current then
			c.unresolved[original] = c.unresolved[original] or {}
			table.insert(c.unresolved[original], { target, "Character" })
			return
		elseif target.Character == current then
			return
		end
		if target.Character then
			target.CharacterRemoving:fire(target.Character)
		end
		local gui = current and player == c.player and target:FindFirstChildOfClass("PlayerGui")
		for _, item in if gui then gui:GetChildren() else {} do
			local source = c.reverse[item]
			if source and item:IsA("LayerCollector") and item.ResetOnSpawn and source.Parent ~= c.reverse[gui] then
				item.Parent = nil
			end
		end
		host.rawSet(target, "Character", current)
		if host.afterWrite.Character then
			host.afterWrite.Character(target, current)
		end
		if current then
			target.CharacterAdded:fire(current)
		end
		host.propertyChanged(target, "Character")
	end
	local function sync(c)
		local visited = {}
		for _, name in services do
			local source = game:GetService(name)
			local dest = c.game:GetService(name)
			-- A new client starts with each service's own properties as the server
			-- has them; later writes replicate one by one.
			if not c.forward[source] then
				for _, field in host.writableProperties(source.ClassName, true) do
					host.rawSet(dest, field, source[field])
				end
				for _, field in host.writableProperties(source.ClassName) do
					if field ~= "Name" and field ~= "Parent" and not OWN[field] then
						local ok, value = pcall(function()
							return source[field]
						end)
						if ok and typeof(value) ~= "Instance" then
							pcall(function()
								if dest[field] ~= value then
									dest[field] = value
								end
							end)
						end
					end
				end
			end
			c.forward[source], c.reverse[dest] = dest, source
			host.copies[dest] = source
			syncNode(c, source, dest, visited)
		end
		for _, player in players:GetPlayers() do
			local target = c.forward[player]
			if target then
				for _, key in { "TeamColor", "Neutral" } do
					if target[key] ~= player[key] then
						target[key] = player[key]
					end
				end
			end
			if target then
				assume(c, player, player.Character)
			end
		end
		watch(c)
		for original, replica in c.forward do
			if not visited[original] then
				host.replicating = true
				replica.Parent = nil
				host.replicating = nil
				c.forward[original], c.reverse[replica] = nil, nil
				host.copies[replica] = nil
				c.attributes[original], c.values[original], c.under[original] = nil, nil, nil
			end
		end
	end
	function headless.sync(player)
		if host.receive and latency() == 0 then
			host.receive()
		end
		host.syncClients(player)
	end
	function host.syncClients(player)
		for p, c in clients do
			if not player or p == player then
				if host.streamClient then
					host.streamClient(c)
				end
				sync(c)
			end
		end
	end
	-- Player.Idled fires on a client about two minutes after the player's last
	-- input and every 30 seconds after while none comes, with the seconds since
	-- that input, as Roblox documents. A player idle for 20 minutes is
	-- disconnected, as Roblox does, and appended to headless.idleDisconnects,
	-- unless headless.disconnectIdle is false. Roblox does not document when it
	-- classifies a player as idle; here it is at the last input, or when the
	-- client started.
	headless.idleDisconnects = {}
	local function watchIdle(c)
		local from, mark = nil, 120
		local function tick()
			if c.gone or clients[c.player] ~= c then
				return
			end
			if from ~= c.lastInput then
				from, mark = c.lastInput, 120
			end
			local idle = host.clock() - from
			if idle >= mark - 1e-6 then
				local p = c.player
				if mark >= 1200 and headless.disconnectIdle ~= false then
					table.insert(headless.idleDisconnects, { player = p, userId = p.UserId })
					host.onServer(function()
						if p.Parent == players then
							headless.leave(p)
						end
					end)
					return
				end
				local me = c.forward[p]
				if me then
					within(c, task.spawn, function()
						me.Idled:fire(idle)
					end)
				end
				mark += 30
			end
			task.delay(math.max(0, from + mark - host.clock()), tick)
		end
		c.lastInput = host.clock()
		task.delay(120, tick)
	end
	-- Synthetic input to a player's client keeps the player active.
	function host.active(player)
		local c = clients[player]
		if c then
			c.lastInput = host.clock()
		end
	end
	-- Numbers each client's view of the world. The server's is 0.
	local views = 0
	local function ensureClient(p)
		assert(p and p.Parent == players, "Player must be connected")
		local c = clients[p]
		if c then
			return c
		end
		local world = Instance.new("DataModel")
		host.connectedAt[world] = host.clock()
		world.Name = game.Name
		world.GameId, world.PlaceId, world.JobId = game.GameId, game.PlaceId, game.JobId
		world.PlaceVersion, world.PrivateServerId = game.PlaceVersion, game.PrivateServerId
		c = {
			game = world,
			RaycastParams = shared.RaycastParams,
			OverlapParams = shared.OverlapParams,
			TweenInfo = shared.TweenInfo,
			player = p,
			streamed = {},
			-- The parts it holds only for what is in them, and what waits to come.
			carried = {},
			waiting = {},
			pending = {},
			forward = {},
			reverse = {},
			unresolved = {},
			attributes = {},
			values = {},
			-- The parent each original had when it last replicated.
			under = {},
			-- Copies of what left the client's tree, by original, and the way back.
			past = host.byObject(),
			was = setmetatable({}, { __mode = "kv" }),
			-- What streamed out, which the server still tells the end of.
			far = setmetatable({}, { __mode = "k" }),
			-- What it has to tell the server, and what may be lost on the way.
			out = {},
			outLoose = {},
			from = host.journaled and host.journaled() or 0,
			cache = {},
			loading = {},
		}
		c.copyOf = function(original)
			return c.forward[original]
		end
		clients[p], byGame[world] = c, c
		host.standingServices(world)
		host.firstCamera(world:GetService("Workspace"))
		views += 1
		c.view, host.anyClient = views, true
		watchIdle(c)
		if host.clientStarted then
			host.clientStarted(p)
		end
		-- A client's camera starts Custom, for the camera scripts to move.
		world:GetService("Workspace").CurrentCamera.CameraType = Enum.CameraType.Custom
		sync(c)
		host.forkTerrain(c, not serverWorkspace.StreamingEnabled)
		-- In Play what streams in comes once the client runs, as in Studio.
		if not host.playing then
			host.streamClient(c)
		end
		world:GetService("Players").LocalPlayer = c.forward[p]
		host.clientConnected(world, c.forward[p])
		local rng = shared.Random.new(host.seed + p.UserId)
		local clientMath = table.clone(math)
		function clientMath.randomseed(seed)
			rng = shared.Random.new(host.seedOf(seed) or seed)
		end
		function clientMath.random(a, b)
			if a == nil then
				return rng:NextNumber()
			end
			if b == nil then
				return rng:NextInteger(1, a)
			end
			return rng:NextInteger(a, b)
		end
		local env = {
			game = world,
			RaycastParams = shared.RaycastParams,
			OverlapParams = shared.OverlapParams,
			TweenInfo = shared.TweenInfo,
			workspace = world:GetService("Workspace"),
			_G = {},
			shared = {},
			os = table.clone(shared.os),
			time = shared.time,
			tick = shared.tick,
			elapsedTime = shared.elapsedTime,
			Game = world,
			Workspace = world:GetService("Workspace"),
			math = clientMath,
			Random = {
				new = function(seed)
					return shared.Random.new(seed or rng:NextInteger(1, 2147483646))
				end,
			},
			task = table.clone(task),
			wait = shared.wait,
			delay = shared.delay,
			spawn = shared.spawn,
			DateTime = shared.DateTime,
			PathWaypoint = shared.PathWaypoint,
			FloatCurveKey = shared.FloatCurveKey,
			RotationCurveKey = shared.RotationCurveKey,
			ValueCurveKey = shared.ValueCurveKey,
			Path2DControlPoint = shared.Path2DControlPoint,
			SecurityCapabilities = shared.SecurityCapabilities,
			CatalogSearchParams = shared.CatalogSearchParams,
			SharedTable = shared.SharedTable,
			User = shared.User,
			Instance = shared.Instance,
			Vector3 = shared.Vector3,
			Vector2 = shared.Vector2,
			Color3 = shared.Color3,
			BrickColor = shared.BrickColor,
			InstanceHandle = shared.InstanceHandle,
		}
		env.settings, env.UserSettings = host.settingsGlobals(true)
		env.print, env.warn = host.printers(world, host.writePrint, host.writeWarn)
		-- Every other global is the server's own version, not the library's underneath.
		for name, value in shared do
			if name ~= "headless" and rawget(env, name) == nil then
				env[name] = value
			end
		end
		c.globals = setmetatable(env, { __index = host.environment() })
		releaseEarly(c)
		return c
	end
	-- The flat heading a player's character faces while its client's UserGameSettings
	-- RotationType is CameraRelative: the camera's look direction. Nil otherwise.
	function host.cameraFacing(player)
		local c = clients[player]
		if not c or not c.globals then
			return nil
		end
		local gameSettings = c.globals.UserSettings():GetService("UserGameSettings")
		local cam = c.game:GetService("Workspace").CurrentCamera
		if gameSettings.RotationType ~= Enum.RotationType.CameraRelative or not cam then
			return nil
		end
		local look = cam.CFrame.LookVector * Vector3.new(1, 0, 1)
		return if look.Magnitude > 1e-6 then look.Unit else nil
	end
	function host.onClient(player, fn)
		return within(ensureClient(player), task.spawn, fn)
	end
	-- The copy of a server instance on a player's active client, mapped now if
	-- needed, or nil when the player has no client or the instance is private.
	function host.clientView(player)
		local c = clients[player]
		return c and not c.gone and c.view or nil
	end
	function host.clientCopy(player, obj)
		local c = clients[player]
		if c then
			return (clientArgs(c, obj))
		end
		return nil
	end
	-- The client that simulates a loose part which is not in a player's character.
	function host.simulator(part)
		local player = not host.isGrounded(part) and host.ownerOf(host.assembly(part), part)
		local c = player and clients[player]
		if not c or c.started == nil or c.gone then
			return nil
		end
		local model = part:FindFirstAncestorOfClass("Model")
		while model do
			if game:GetService("Players"):GetPlayerFromCharacter(model) then
				return nil
			end
			model = model:FindFirstAncestorOfClass("Model")
		end
		return c
	end
	function host.onServer(fn)
		return within(nil, task.spawn, fn)
	end
	function headless.clientGame(player)
		return ensureClient(player).game
	end
	function headless.playerEvent(event, player)
		for _, c in clients do
			local replica = c.forward[player]
			if replica then
				c.game:GetService("Players")[event]:fire(replica)
			end
		end
	end
	-- A leaving player's client fires Close before its scripts stop.
	function headless.disconnect(player)
		early[player] = nil
		local c = clients[player]
		if c then
			c.game.Close:fire()
			c.gone = true
			clients[player], byGame[c.game] = nil, nil
			regions.forget(c)
			host.dropTerrain(c)
		end
	end
	-- What tests hand to a client's chunk and get back, translated into the recipient's
	-- tree. Tables keep all their keys here, unlike what a remote carries.
	local function transfer(value, map, seen)
		if typeof(value) == "Instance" then
			if map and not host.unguise(value) then
				return map[value]
			end
			return value
		end
		local t = type(value)
		-- Functions and threads arrive as nil.
		if t == "function" or t == "thread" then
			return nil
		end
		if t == "buffer" then
			local copy = buffer.create(buffer.len(value))
			buffer.copy(copy, 0, value)
			return copy
		end
		if t ~= "table" then
			return value
		end
		seen = seen or {}
		assert(not seen[value], "tables cannot be cyclic")
		seen[value] = true
		local result = {}
		-- Keys other than strings and numbers arrive as strings.
		for key, item in value do
			if type(key) ~= "string" and type(key) ~= "number" then
				key = tostring(key)
			end
			result[key] = transfer(item, map, seen)
		end
		seen[value] = nil
		return result
	end
	local function sendArgs(map, ...)
		local args = transfer(table.pack(...), map)
		return table.unpack(args, 1, args.n)
	end
	-- What a remote carries.
	local remoteArgs = host.remoteArgs
	local function call(owner, fn, ...)
		local done, result = signal(), nil
		within(owner, host.invoke, fn, function(...)
			result = table.pack(...)
			done:fire()
		end, ...)
		if not result then
			done:Wait()
		end
		if not result[1] then
			error(result[2], 2)
		end
		return table.unpack(result, 2, result.n)
	end
	local function chunk(c, source)
		if typeof(source) == "Instance" then
			local script = c.forward[source] or source
			assert(
				(
					script:IsA("LocalScript")
					or (script.ClassName == "Script" and script.RunContext == Enum.RunContext.Client)
				) and script:IsDescendantOf(c.game),
				"Expected a replicated LocalScript"
			)
			local actor = script:GetActor()
			return compile(script.Source, script:GetFullName(), script, nil, false, if actor then host.actorContext(actor, c) else c)
		end
		return compile(source, "client-" .. c.player.UserId, nil, nil, false, c)
	end
	-- A test that looks at a client finds the messages sent so far delivered, with the
	-- changes made around them.
	local function exchange()
		if host.messages and host.messages() and latency() == 0 then
			host.receive()
		end
	end
	function headless.client(player, source, ...)
		local c = ensureClient(player)
		exchange()
		local result = table.pack(sendArgs(c.reverse, call(c, chunk(c, source), sendArgs(c.forward, ...))))
		exchange()
		return table.unpack(result, 1, result.n)
	end
	function headless.runClients(source, ...)
		exchange()
		for _, player in players:GetPlayers() do
			local c = ensureClient(player)
			within(c, testTask.spawn, chunk(c, source), sendArgs(c.forward, ...))
		end
	end
	function headless.startClient(player, source, ...)
		local c = ensureClient(player)
		exchange()
		return within(c, task.spawn, chunk(c, source), sendArgs(c.forward, ...))
	end

	local function startCopies(c)
		local p = c.forward[c.player]
		if not p then
			return
		end
		local function under(root, locals)
			local scripts = {}
			if not root then
				return scripts
			end
			for _, s in root:GetDescendants() do
				if
					not c.started[s]
					and ((locals and s.ClassName == "LocalScript") or (s.ClassName == "Script" and s.RunContext == Enum.RunContext.Client))
					and not s.Disabled
				then
					table.insert(scripts, s)
				end
			end
			table.sort(scripts, function(a, b)
				return a:GetFullName() < b:GetFullName()
			end)
			return scripts
		end
		local function startUnder(root, locals)
			for _, s in under(root, locals) do
				if s.Parent and not s.Disabled and not c.started[s] then
					c.started[s] = true
					if not host.defaultScript(s) then
						table.insert(host.clientScripts, tostring(c.player.UserId) .. "/" .. s:GetFullName())
					end
					headless.startClient(c.player, s)
				end
			end
		end
		startUnder(c.game:GetService("ReplicatedFirst"), true)
		if c.loaded == false then
			c.loaded = true
			host.event(c.game, "Loaded"):fire()
			if host.playerLoaded then
				host.playerLoaded(c.player)
			end
		end
		startUnder(c.game:GetService("ReplicatedStorage"), false)
		startUnder(c.game:GetService("Workspace"), false)
		startUnder(p:FindFirstChild("PlayerScripts"), true)
		-- What spawns with the character starts once a frame has been drawn.
		if c.undrawn then
			for _, root in { p:FindFirstChild("PlayerGui") or false, p:FindFirstChild("Backpack") or false, p.Character or false } do
				for _, s in under(root, true) do
					host.scriptsWait = host.scriptsWait or not host.defaultScript(s)
				end
			end
			return
		end
		startUnder(p:FindFirstChild("PlayerGui"), true)
		startUnder(p:FindFirstChild("Backpack"), true)
		startUnder(p.Character, true)
	end
	function host.firstDrawn(c)
		if c.started then
			startCopies(c)
		end
	end
	-- Roblox's default camera scripts, in the Classic camera's Custom mode, bound at
	-- the Camera render priority. The camera follows CameraSubject at the zoom
	-- distance, 12.5 studs clamped to the player's zoom limits (0.5, first person,
	-- below 1 stud or with CameraMode LockFirstPerson), keeping its heading and its
	-- pitch within 80 degrees. With the Zoom occlusion mode the distance eases toward
	-- the zoom distance on a critically damped 4.5 Hz spring, as Roblox's
	-- ZoomController does. After a spawn it starts behind the character, 15 degrees
	-- down. While the camera is not Scriptable it takes input as Roblox's CameraInput
	-- does, through ContextActionService at Medium priority (RbxCameraKeypress for
	-- Left, Right, I and O, RbxCameraThumbstick for Thumbstick2 and
	-- RbxCameraGamepadZoom for ButtonR3) and UserInputService: Left and Right turn it
	-- at 120 degrees a second, the right thumbstick at up to 240, and the right mouse
	-- button held, which locks the cursor in place, turns it half a degree per pixel
	-- across and 0.385 down. The wheel zooms 1 stud a notch and I and O 0.1 a frame,
	-- scaled up with the distance, and ButtonR3 steps through 20, 10 and 0 studs.
	-- First person and mouse lock lock the cursor at the center and set RotationType
	-- to CameraRelative, which turns the local character to face the camera.
	function host.followCamera(c)
		local INITIAL, LIMIT = CFrame.fromOrientation(math.rad(-15), 0, 0), math.rad(80)
		local KEY_SPEED, STICK_SPEED = math.rad(120), Vector2.new(1, 0.77) * math.rad(4) * 60
		local MOUSE_SPEED, PAN_SPEED = Vector2.new(1, 0.77) * math.rad(0.5), Vector2.new(1, 0.77) * math.rad(7)
		local TOUCH_SPEED = Vector2.new(1, 0.66) * math.rad(1)
		local PAD_LEVELS = { 0, 10, 20 }
		local world = c.game
		local input = world:GetService("UserInputService")
		local actions = world:GetService("ContextActionService")
		local gameSettings = c.globals.UserSettings():GetService("UserGameSettings")
		local state = {}
		local toggle = { enabled = false, hold = false, pan = false, down = 0, last = false, changed = 0 }
		c.resetCamera = true
		local function player()
			return c.forward[c.player]
		end
		-- The part a Humanoid subject is followed at, and the offset from it: its root
		-- 1.5 studs up (2 without AutomaticScalingEnabled on R15, plus the root's height
		-- over 2 studs) plus CameraOffset, which mouse lock leaves out, or its head once
		-- it is dead.
		local function humanoidPoint(subject)
			local ok, current = pcall(subject.GetState, subject)
			local dead = ok and current == Enum.HumanoidStateType.Dead
			local part = subject.RootPart
			if dead and subject.Parent and subject.Parent:IsA("Model") then
				part = subject.Parent:FindFirstChild("Head") or part
			end
			if not part or not part:IsA("BasePart") then
				return nil
			end
			local height = Vector3.new(0, 1.5, 0)
			if dead then
				return part, Vector3.zero
			elseif subject.RigType == Enum.HumanoidRigType.R15 then
				if not subject.AutomaticScalingEnabled then
					height = Vector3.new(0, 2, 0)
				elseif part == subject.RootPart then
					height += Vector3.new(0, (part.Size.Y - 2) / 2, 0)
				end
			end
			return part, height + (if state.mouseLocked then Vector3.zero else subject.CameraOffset)
		end
		local function subjectPosition(subject)
			if typeof(subject) ~= "Instance" then
				return nil
			elseif subject:IsA("Humanoid") then
				local part, offset = humanoidPoint(subject)
				if not part then
					return state.last
				end
				return part.Position + part.CFrame:VectorToWorldSpace(offset)
			elseif subject:IsA("VehicleSeat") then
				return subject.Position + subject.CFrame:VectorToWorldSpace(Vector3.new(0, 5, 0))
			elseif subject:IsA("BasePart") then
				return subject.Position
			elseif subject:IsA("Model") then
				return if subject.PrimaryPart then subject.PrimaryPart.Position else subject:GetBoundingBox().Position
			end
			return state.last
		end
		local function subjectFrame(subject, ctl)
			local result = ctl.lastSubjectCFrame or CFrame.new(0, 5, 0)
			if typeof(subject) ~= "Instance" then
				return result
			elseif subject:IsA("Humanoid") then
				local part, offset = humanoidPoint(subject)
				if part then
					result = part.CFrame * CFrame.new(offset)
				end
			elseif subject:IsA("BasePart") then
				result = subject.CFrame
			elseif subject:IsA("Model") then
				result = if subject.PrimaryPart then subject.PrimaryPart.CFrame else CFrame.identity
			end
			ctl.lastSubjectCFrame = result
			return result
		end
		-- Input, held until the frame's camera update has read it, except the keys and
		-- the thumbstick, which hold their last state.
		local function clearInput()
			state.keys = { Left = 0, Right = 0, I = 0, O = 0 }
			state.stick, state.pans = Vector2.zero, 0
			state.movement, state.wheel, state.pan, state.pinch = Vector2.zero, 0, Vector2.zero, 0
			state.touches, state.lastSpread, state.drag, state.spread = {}, nil, Vector2.zero, 0
		end
		clearInput()
		-- The active controller's zoom distance, clamped as SetCameraToSubjectDistance
		-- clamps it, which sets the zoom spring's goal. The Orbital camera keeps between
		-- 10 and 100 studs, never in first person, and leaves the spring alone.
		local spring = { v = 0 }
		local function setDistance(distance)
			local p, ctl = player(), state.ctl
			if ctl.kind == "orbital" then
				ctl.zoom, ctl.firstPerson = math.max(math.clamp(distance, 10, 100), 1), false
				return
			end
			local last = ctl.zoom or distance
			if p.CameraMode == Enum.CameraMode.LockFirstPerson then
				ctl.zoom = 0.5
			else
				local zoom = math.clamp(distance, p.CameraMinZoomDistance, p.CameraMaxZoomDistance)
				ctl.zoom = if zoom < 1 then 0.5 else zoom
			end
			ctl.firstPerson = ctl.zoom < 1
			spring.goal, state.zoomDelta = ctl.zoom, math.sign(distance - last)
		end
		local function padZoom()
			local p = player()
			local most = p.CameraMaxZoomDistance
			local levels = state.ctl.padLevels or PAD_LEVELS
			for i = #levels, 1, -1 do
				local zoom = levels[i]
				if most >= zoom then
					if zoom < p.CameraMinZoomDistance then
						zoom = p.CameraMinZoomDistance
						if most == zoom then
							break
						end
					end
					if state.ctl.zoom > zoom + (most - zoom) / 2 then
						setDistance(zoom)
						return
					end
					most = zoom
				end
			end
			setDistance(levels[#levels])
		end
		local function curve(x)
			local f = (math.abs(x) - 0.1) / 0.9
			return math.sign(x) * math.clamp((math.exp(2 * f) - 1) / (math.exp(2) - 1), 0, 1)
		end
		local enabled, connections = false, {}
		local function setInput(on)
			if enabled == on then
				return
			end
			enabled = on
			clearInput()
			if not on then
				for _, name in { "RbxCameraThumbstick", "RbxCameraDirectionalButtons", "RbxCameraKeypress", "RbxCameraGamepadZoom" } do
					actions:UnbindAction(name)
				end
				for _, connection in connections do
					connection:Disconnect()
				end
				table.clear(connections)
				return
			end
			local medium = Enum.ContextActionPriority.Medium.Value
			actions:BindActionAtPriority("RbxCameraThumbstick", function(_, _, io)
				state.stick = Vector2.new(curve(io.Position.X), -curve(io.Position.Y))
				return Enum.ContextActionResult.Pass
			end, false, medium, Enum.KeyCode.Thumbstick2)
			-- Bound by Roblox's camera too, where these turn nothing.
			actions:BindActionAtPriority("RbxCameraDirectionalButtons", function()
				return Enum.ContextActionResult.Pass
			end, false, medium, Enum.KeyCode.ButtonLeft, Enum.KeyCode.ButtonRight)
			-- Returning nothing sinks the key, as Roblox's handler does.
			actions:BindActionAtPriority("RbxCameraKeypress", function(_, s, io)
				state.keys[io.KeyCode.Name] = if s == Enum.UserInputState.Begin then 1 else 0
				return nil
			end, false, medium, Enum.KeyCode.Left, Enum.KeyCode.Right, Enum.KeyCode.I, Enum.KeyCode.O)
			actions:BindAction("RbxCameraGamepadZoom", function(_, s)
				if s == Enum.UserInputState.Begin then
					padZoom()
				end
				return nil
			end, false, Enum.KeyCode.ButtonR3)
			host.lastCoreActions(c)
			table.insert(
				connections,
				input.InputBegan:Connect(function(io, sunk)
					if io.UserInputType == Enum.UserInputType.Touch then
						-- A finger that starts in the dynamic thumbstick is left to it.
						if not state.thumbFinger and not sunk and host.inThumbstick(c, io.Position) then
							state.thumbFinger = io
							return
						end
						if not sunk then
							state.pans += 1
						end
						state.touches[io] = sunk
					elseif io.UserInputType == Enum.UserInputType.MouseButton2 and not sunk then
						state.pans += 1
						if toggle.enabled then
							toggle.hold, toggle.down = true, host.clock()
						end
					end
				end)
			)
			table.insert(
				connections,
				input.InputEnded:Connect(function(io)
					if io.UserInputType == Enum.UserInputType.Touch then
						if io == state.thumbFinger then
							state.thumbFinger = nil
							return
						end
						if state.touches[io] == false then
							state.lastSpread = nil
							state.pans = math.max(0, state.pans - 1)
						end
						state.touches[io] = nil
					elseif io.UserInputType == Enum.UserInputType.MouseButton2 then
						state.pans = math.max(0, state.pans - 1)
						-- A tap shorter than 0.3 seconds that barely moves the mouse flips
						-- the toggle.
						if toggle.enabled then
							toggle.hold = false
							local tap = host.clock() - toggle.down < 0.3
							if tap and (toggle.pan or input:GetMouseDelta().Magnitude < 2) then
								toggle.pan = not toggle.pan
							end
						end
					end
				end)
			)
			table.insert(
				connections,
				input.InputChanged:Connect(function(io)
					if io.UserInputType == Enum.UserInputType.MouseMovement then
						state.movement = Vector2.new(io.Delta.X, io.Delta.Y)
					elseif io.UserInputType == Enum.UserInputType.Touch then
						if io == state.thumbFinger then
							return
						end
						-- One unsunk finger drags, two pinch; a finger that began before
						-- the camera took input counts as sunk.
						if state.touches[io] == nil then
							state.touches[io] = true
						end
						local free = {}
						for finger, sunk in state.touches do
							if not sunk then
								table.insert(free, finger)
							end
						end
						if #free == 1 and state.touches[io] == false then
							state.drag += Vector2.new(io.Delta.X, io.Delta.Y)
						end
						if #free == 2 then
							local spread = (free[1].Position - free[2].Position).Magnitude
							if state.lastSpread then
								state.spread += spread - state.lastSpread
							end
							state.lastSpread = spread
						else
							state.lastSpread = nil
						end
					end
				end)
			)
			table.insert(
				connections,
				input.PointerAction:Connect(function(wheel, pan, pinch, sunk)
					if not sunk then
						state.wheel, state.pan, state.pinch = wheel, pan, -pinch
					end
				end)
			)
		end
		-- The cursor and rotation overrides of Roblox's CameraUtils: each keeps the value
		-- a script set and restores it unless a script has changed it since.
		local overrides = {}
		local function override(target, key, value)
			local entry = overrides[key] or {}
			overrides[key] = entry
			if target[key] ~= entry.value then
				entry.saved = target[key]
			end
			if target[key] ~= value then
				target[key] = value
			end
			entry.value = value
		end
		local function restore(target, key)
			local entry = overrides[key]
			if entry and entry.value ~= nil and target[key] == entry.value and entry.saved ~= nil then
				target[key] = entry.saved
			end
			if entry then
				entry.value = nil
			end
		end
		-- The CameraToggle movement mode, as Roblox's CameraToggleStateController runs
		-- it while the user's ComputerMovementMode is not ClickToMove: a right-click
		-- tap toggles between free rotation and rotation locked to the mouse, which
		-- centers the cursor with Roblox's cross icon and turns the camera with the
		-- mouse without holding the button, as holding it does. First person turns
		-- the lock on, and leaving it restores the lock from before unless the user
		-- toggled it there.
		local CROSS_ICON = "rbxasset://textures/Cursors/CrossMouseIcon.png"
		local function toggleState(first)
			local now = host.clock()
			if first and toggle.pan ~= toggle.last then
				toggle.dirty = true
			end
			if toggle.last ~= toggle.pan or now - toggle.changed > 3 then
				if toggle.pan then
					toggle.dirty = false
				end
				toggle.changed, toggle.last = now, toggle.pan
			end
			if first ~= toggle.wasFirst then
				if first then
					toggle.saved, toggle.pan = toggle.pan, true
				elseif not toggle.dirty then
					toggle.pan = toggle.saved
				end
			end
			toggle.wasFirst = first
			local mouse = player():GetMouse()
			if toggle.pan then
				override(mouse, "Icon", CROSS_ICON)
				override(input, "MouseBehavior", Enum.MouseBehavior.LockCenter)
			else
				if overrides.Icon then
					restore(mouse, "Icon")
				end
				if not first and toggle.hold then
					override(input, "MouseBehavior", Enum.MouseBehavior.LockCurrentPosition)
				else
					restore(input, "MouseBehavior")
				end
			end
			if first then
				override(gameSettings, "RotationType", Enum.RotationType.CameraRelative)
			elseif toggle.pan or toggle.hold then
				override(gameSettings, "RotationType", Enum.RotationType.MovementRelative)
			else
				restore(gameSettings, "RotationType")
			end
		end
		local function updateMouse()
			if state.ctl.toggle and gameSettings.ComputerMovementMode ~= Enum.ComputerMovementMode.ClickToMove then
				if not toggle.enabled then
					toggle.enabled, toggle.hold, toggle.pan = true, false, false
				end
				toggleState(state.ctl.firstPerson)
				return
			end
			toggle.enabled = false
			if state.ctl.firstPerson or state.mouseLocked then
				override(gameSettings, "RotationType", Enum.RotationType.CameraRelative)
				override(input, "MouseBehavior", Enum.MouseBehavior.LockCenter)
			else
				restore(gameSettings, "RotationType")
				if state.pans > 0 or state.stick.Magnitude > 0 then
					override(input, "MouseBehavior", Enum.MouseBehavior.LockCurrentPosition)
				else
					restore(input, "MouseBehavior")
				end
			end
		end
		-- Mouse lock, as Roblox's MouseLockController offers it: while the player's
		-- DevEnableMouseLock allows it, the user's ControlMode is MouseLockSwitch and
		-- neither DevComputerMovementMode Scriptable nor ClickToMove is in use, on a
		-- keyboard and mouse, MouseLockSwitchAction at Medium priority toggles it with
		-- Left or Right Shift, sinking the press, and the mouse shows Roblox's locked
		-- cursor icon.
		local LOCK_ICON, lockAvailable = "rbxasset://textures/MouseLockedCursor.png", false
		state.mouseLocked = false
		local function lockIcon(p, on)
			if on then
				override(p:GetMouse(), "Icon", LOCK_ICON)
			elseif overrides.Icon then
				restore(p:GetMouse(), "Icon")
			end
		end
		local function updateLock(p)
			local available = input.PreferredInput == Enum.PreferredInput.KeyboardAndMouse
				and p.DevEnableMouseLock
				and gameSettings.ControlMode == Enum.ControlMode.MouseLockSwitch
				and gameSettings.ComputerMovementMode ~= Enum.ComputerMovementMode.ClickToMove
				and p.DevComputerMovementMode ~= Enum.DevComputerMovementMode.Scriptable
			if available == lockAvailable then
				return
			end
			lockAvailable = available
			if available then
				actions:BindActionAtPriority("MouseLockSwitchAction", function(_, s)
					if s ~= Enum.UserInputState.Begin then
						return Enum.ContextActionResult.Pass
					end
					state.mouseLocked = not state.mouseLocked
					lockIcon(p, state.mouseLocked)
					return Enum.ContextActionResult.Sink
				end, false, Enum.ContextActionPriority.Medium.Value, Enum.KeyCode.LeftShift, Enum.KeyCode.RightShift)
			else
				lockIcon(p, false)
				actions:UnbindAction("MouseLockSwitchAction")
				state.mouseLocked = false
			end
		end
		-- A touch drag turns less up and down as the camera nears straight up or down,
		-- down to a quarter at 90 degrees, unless it turns back toward the horizon.
		local function touchDrag()
			local cam = world:GetService("Workspace").CurrentCamera
			local drag = state.drag
			if not cam then
				return drag
			end
			local pitch = cam.CFrame:ToEulerAnglesYXZ()
			if drag.Y * pitch >= 0 then
				return drag
			end
			local curve = 1 - (2 * math.abs(pitch) / math.pi) ^ 0.75
			return Vector2.new(1, curve * 0.75 + 0.25) * drag
		end
		local function rotation(dt)
			local keys = Vector2.new(state.keys.Right - state.keys.Left, 0) * dt
			local stick = state.stick * gameSettings.GamepadCameraSensitivity * dt
			local turn = keys * KEY_SPEED
				+ stick * STICK_SPEED
				+ state.movement * MOUSE_SPEED
				+ state.pan * PAN_SPEED
				+ touchDrag() * TOUCH_SPEED
			return turn * Vector2.new(1, gameSettings:GetCameraYInvertValue())
		end
		local function stepZoom()
			local zoom = state.ctl.zoom
			local delta = (state.keys.O - state.keys.I) * 0.1 - state.wheel + state.pinch - state.spread * 0.04
			if math.abs(delta) > 0 then
				local new
				if delta > 0 then
					new = math.max(zoom + delta * (1 + zoom * 0.5), 1)
				else
					new = math.max((zoom + delta) / (1 - delta * 0.5), 0.5)
				end
				setDistance(if new < 1 then 0.5 else new)
			end
		end
		-- The look direction after turning, as BaseCamera's CalculateNewLookCFrameFromArg
		-- gives it: pitch stays within 80 degrees of level.
		local function turned(look, turn)
			local pitch = math.asin(math.clamp(look.Y, -1, 1))
			local y = math.clamp(turn.Y, pitch - LIMIT, pitch + LIMIT)
			-- The older constructor, whose up is the X axis for a look close to vertical.
			return (CFrame.Angles(0, -turn.X, 0) * shared.CFrame.new(Vector3.zero, look) * CFrame.Angles(-y, 0, 0)).LookVector
		end
		local function ease(dt, most)
			local freq = 4.5 * 2 * math.pi
			local offset = spring.goal - spring.x
			local step = freq * dt
			local decay = math.exp(-step)
			local x = spring.goal + (spring.v * dt - offset * (step + 1)) * decay
			local v = ((offset * freq - spring.v) * step + spring.v) * decay
			if x < 0.5 then
				x, v = 0.5, 0
			elseif x > most then
				x, v = most, 0
			end
			spring.x, spring.v = x, v
			return x
		end
		-- Poppercam, Roblox's Zoom occlusion. Rays from the four corners of a near plane
		-- at the subject, cast back toward the camera, find how far away it can be. A
		-- part the camera would sit inside limits the distance at once. One that only
		-- hides the subject limits it when the camera has just passed through it, or
		-- when it also hides points 0.2 to 0.4 studs around the subject and stays in the
		-- way along the subject's motion over the next 1.25 seconds. Characters, parts
		-- that cannot collide, TrussParts, the subject's own assembly and parts with a
		-- total transparency of 0.25 or more never limit it.
		local workspace = world:GetService("Workspace")
		local excludeParams, includeParams = shared.RaycastParams.new(), shared.RaycastParams.new()
		excludeParams.FilterType, excludeParams.IgnoreWater = Enum.RaycastFilterType.Exclude, true
		excludeParams.RespectCanCollide = true
		includeParams.FilterType, includeParams.IgnoreWater = Enum.RaycastFilterType.Include, true
		local OFFSETS = {
			Vector2.new(0.4, 0),
			Vector2.new(-0.4, 0),
			Vector2.new(0, -0.4),
			Vector2.new(0, 0.4),
			Vector2.new(0, 0.2),
		}
		local excluded, subjectRoot = {}, nil
		local function transparency(part)
			return 1 - (1 - part.Transparency) * (1 - part.LocalTransparencyModifier)
		end
		local function occludes(part)
			return transparency(part) < 0.25
				and part.CanCollide
				and subjectRoot ~= (part:GetRootPart() or part)
				and not part:IsA("TrussPart")
		end
		local function collide(origin, dir)
			excludeParams.FilterDescendantsInstances = excluded
			local hit = workspace:Raycast(origin, dir, excludeParams)
			return if hit then hit.Position else origin + dir
		end
		-- The nearest limits along one ray: soft where a part hides the subject, hard
		-- where the camera would be inside one. 64 parts at most are pierced.
		local function queryPoint(cam, origin, dir, dist, lastPos)
			local near = cam.NearPlaneZ
			dist += near
			local target = origin + dir * dist
			local soft, hard = math.huge, math.huge
			local from, pierced = origin, 0
			excludeParams.FilterDescendantsInstances = excluded
			repeat
				local entry = workspace:Raycast(from, target - from, excludeParams)
				if not entry then
					break
				end
				pierced += 1
				local limit = (entry.Position - origin).Magnitude
				if pierced >= 64 then
					hard = limit
				elseif occludes(entry.Instance) then
					includeParams.FilterDescendantsInstances = { entry.Instance }
					if workspace:Raycast(target, entry.Position - target, includeParams) then
						local passed = lastPos
							and (
								workspace:Raycast(lastPos, target - lastPos, includeParams)
								or workspace:Raycast(target, lastPos - target, includeParams)
							)
						if passed then
							hard = limit
						elseif dist < soft then
							soft = limit
						end
					else
						hard = limit
					end
				end
				excludeParams:AddToFilter(entry.Instance)
				from = entry.Position - dir * 1e-3
			until hard < math.huge
			return soft - near, hard - near
		end
		local function queryViewport(cam, focus, dist)
			local view = cam.ViewportSize
			local projY = 2 * math.tan(math.rad(cam.FieldOfView) / 2)
			local projX = view.X / view.Y * projY
			local soft, hard = math.huge, math.huge
			for x = 0, 1 do
				for y = 0, 1 do
					local corner = focus.RightVector * ((x - 0.5) * projX) + focus.UpVector * ((y - 0.5) * projY)
					local origin = focus.Position + cam.NearPlaneZ * corner
					local last = cam:ViewportPointToRay(view.X * x, view.Y * y).Origin
					local s, h = queryPoint(cam, origin, -focus.LookVector, dist, last)
					soft, hard = math.min(soft, s), math.min(hard, h)
				end
			end
			return soft, hard
		end
		local function promoted(cam, focus, dist, motion)
			local p, back = focus.Position, -focus.LookVector
			local reach = (collide(p, motion.velocity * 1.25) - p).Magnitude
			for t = 0, math.min(1.25, motion.spin.Magnitude + reach / motion.velocity.Magnitude), 0.0625 do
				local ahead = motion.at(t)
				if queryPoint(cam, ahead.Position, -ahead.LookVector, dist) >= dist then
					return false
				end
			end
			for _, offset in OFFSETS do
				local from = collide(p, focus.RightVector * offset.X + focus.UpVector * offset.Y)
				if queryPoint(cam, from, (p + back * dist - from).Unit, dist) == math.huge then
					return false
				end
			end
			return true
		end
		local function popper(cam, focus, dist, motion)
			local subject = cam.CameraSubject
			local part = if typeof(subject) ~= "Instance"
				then nil
				elseif subject:IsA("Humanoid") then subject.RootPart
				elseif subject:IsA("BasePart") then subject
				else nil
			subjectRoot = part and (part:GetRootPart() or part)
			table.clear(excluded)
			for _, other in world:GetService("Players"):GetPlayers() do
				if other.Character then
					table.insert(excluded, other.Character)
				end
			end
			local soft, hard = queryViewport(cam, focus, dist)
			local limit = math.min(dist, hard)
			if soft < limit and promoted(cam, focus, dist, motion) then
				limit = soft
			end
			subjectRoot = nil
			return limit
		end
		-- The focus's velocity and spin since the last frame, to extrapolate it.
		local function motionOf(dt, focus)
			local last = state.lastFocus or focus
			state.lastFocus = focus
			local rotation = focus.Rotation
			local velocity = (focus.Position - last.Position) / dt
			local axis, angle = host.axisAngle(rotation * last.Rotation:Inverse())
			local spin = axis * angle / dt
			return {
				velocity = velocity,
				spin = spin,
				at = function(t)
					local turn = spin * t
					local turned = if turn.Magnitude > 1e-5 then CFrame.fromAxisAngle(turn, turn.Magnitude) else CFrame.identity
					return turned * rotation + (velocity * t + focus.Position)
				end,
			}
		end
		local function stepTarget(z, dz, least, most)
			z = math.clamp(z + dz * (1 + z * 0.0375), least, most)
			if z < 1 then
				z = if dz <= 0 then least else 1
			end
			return z
		end
		-- Invisicam, Roblox's other occlusion mode, in its default SMART_CIRCLE behavior:
		-- parts between the camera and the local character's torso, head and a 2.5-stud
		-- circle around the torso fade through LocalTransparencyModifier, with their
		-- Decals and Textures, so that a stack of them in front of the head and torso
		-- adds up to a transparency of 0.75, and to 0.5 elsewhere. Parts already that
		-- transparent are left alone, and each gets back its own modifier once it is
		-- out of the way. The camera does not move.
		local faded = {}
		local function unfade()
			for obj, original in faded do
				obj.LocalTransparencyModifier = original
			end
			table.clear(faded)
		end
		local function crossing(p0, v0, p1, v1)
			local v2 = v0:Cross(v1)
			local function det(a, b, c, d, e, f, g, h, i)
				return a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
			end
			local denom = det(v0.X, -v1.X, v2.X, v0.Y, -v1.Y, v2.Y, v0.Z, -v1.Z, v2.Z)
			if denom == 0 then
				return Vector3.zero
			end
			local d = p1 - p0
			local t0 = det(d.X, -v1.X, v2.X, d.Y, -v1.Y, v2.Y, d.Z, -v1.Z, v2.Z) / denom
			local t1 = det(v0.X, d.X, v2.X, v0.Y, d.Y, v2.Y, v0.Z, d.Z, v2.Z) / denom
			local s0, s1 = p0 + t0 * v0, p1 + t1 * v1
			return if (s1 - s0).Magnitude < 0.25 then s0 + 0.5 * (s1 - s0) else Vector3.zero
		end
		local function fade(cam, char)
			local humanoid = char:FindFirstChildOfClass("Humanoid")
			local root = humanoid and humanoid.RootPart or char:FindFirstChild("HumanoidRootPart")
			local torso = char:FindFirstChild("Torso") or char:FindFirstChild("UpperTorso") or root
			if not root or not torso then
				return
			end
			local head = char:FindFirstChild("Head")
			local up, right, center = torso.CFrame.UpVector.Unit, torso.CFrame.RightVector.Unit, torso.CFrame.Position
			local points = { center, center + up, center - up, center + right, center - right }
			if head then
				table.insert(points, head.CFrame.Position)
			end
			local eye, orientation = cam.CFrame.Position, cam.CFrame.Rotation
			local middle = Vector3.new(0, 0.5, 0) + torso.Position
			excludeParams.FilterDescendantsInstances = { char }
			local function cast(from, to)
				return workspace:Raycast(from, to - from, excludeParams)
			end
			for i = 1, 24 do
				local angle = 2 * math.pi / 24 * i - 0.5 * math.pi
				local circle = middle + orientation * (2.5 * Vector3.new(math.cos(angle), math.sin(angle), 0))
				local toCircle = circle - eye
				local point = circle
				local hit = cast(middle, circle)
				if hit then
					local off = hit.Position + 0.1 * hit.Normal.Unit
					local out = off - middle
					local along = out:Cross(toCircle).Unit:Cross(hit.Normal).Unit
					if out.Unit:Dot(-along) < out.Unit:Dot((off - eye).Unit) then
						point = crossing(off, along, circle, toCircle)
						if point.Magnitude > 0 then
							local again = cast(off, point)
							if again then
								point = again.Position + 0.1 * again.Normal.Unit
							end
						else
							point = off
						end
					else
						point = off
					end
					local back = cast(middle, point)
					if back then
						point = back.Position - 0.1 * (point - middle).Unit
					end
				end
				table.insert(points, point)
			end
			local ignore = { char }
			local core, count = {}, 0
			for _, part in cam:GetPartsObscuringTarget({ if head then head.CFrame.Position else points[1], center }, ignore) do
				count += 1
				core[part] = true
				for _, child in part:GetChildren() do
					if child:IsA("Decal") or child:IsA("Texture") then
						count += 1
						break
					end
				end
			end
			local coreTarget, otherTarget = 0.75, 0.75
			if count > 0 then
				coreTarget = (0.5 * 0.75 + 0.5 * 0.75 / count) ^ (1 / count)
				otherTarget = (0.5 * 0.5 + 0.5 * 0.5 / count) ^ (1 / count)
			end
			local now, targets = {}, {}
			local function add(obj)
				now[obj] = true
				if faded[obj] == nil then
					faded[obj] = obj.LocalTransparencyModifier
				end
			end
			for _, part in cam:GetPartsObscuringTarget(points, ignore) do
				local target = if core[part] then coreTarget else otherTarget
				targets[part] = target
				if part.Transparency < target then
					add(part)
				end
				for _, child in part:GetChildren() do
					if (child:IsA("Decal") or child:IsA("Texture")) and child.Transparency < target then
						targets[child] = target
						add(child)
					end
				end
			end
			for obj, original in faded do
				if now[obj] then
					obj.LocalTransparencyModifier = if obj.Transparency < 1
						then (targets[obj] - obj.Transparency) / (1 - obj.Transparency)
						else 0
				else
					obj.LocalTransparencyModifier = original
					faded[obj] = nil
				end
			end
		end
		-- The camera controller for the camera's type, as Roblox's CameraModule picks
		-- it: Classic for Custom (Follow or Orbital by the movement mode), Track and
		-- Follow, Legacy for Fixed, Attach and Watch, Orbital for Orbital. Each keeps its
		-- own zoom distance.
		local function standard(item)
			if item == Enum.TouchCameraMovementMode.Default then
				return Enum.ComputerCameraMovementMode.Follow
			elseif item == Enum.ComputerCameraMovementMode.Default then
				return Enum.ComputerCameraMovementMode.Classic
			elseif item.Name == "UserChoice" then
				return "UserChoice"
			end
			return Enum.ComputerCameraMovementMode[item.Name]
		end
		local function movementMode(p)
			if p.CameraMode == Enum.CameraMode.LockFirstPerson then
				return Enum.ComputerCameraMovementMode.Classic
			end
			local dev, user
			if input.PreferredInput == Enum.PreferredInput.Touch then
				dev, user = standard(p.DevTouchCameraMode), standard(gameSettings.TouchCameraMovementMode)
			else
				dev, user = standard(p.DevComputerCameraMode), standard(gameSettings.ComputerCameraMovementMode)
			end
			return if dev == "UserChoice" then user else dev
		end
		local controllers = {}
		local function controllerFor(cam, p)
			local T, M = Enum.CameraType, Enum.ComputerCameraMovementMode
			local kind, mode = cam.CameraType, nil
			if kind == T.Custom then
				mode = movementMode(p)
			elseif kind == T.Track then
				mode = M.Classic
			elseif kind == T.Follow then
				mode = M.Follow
			elseif kind == T.Orbital then
				mode = M.Orbital
			end
			local name = if mode == nil then "legacy" elseif mode == M.Orbital then "orbital" else "classic"
			-- A VehicleSeat subject of a Custom or Follow camera gets the vehicle camera,
			-- unless Invisicam is the occlusion mode.
			local subject = cam.CameraSubject
			if
				(kind == T.Custom or kind == T.Follow)
				and typeof(subject) == "Instance"
				and subject:IsA("VehicleSeat")
				and p.DevCameraOcclusionMode ~= Enum.DevCameraOcclusionMode.Invisicam
			then
				name = "vehicle"
			end
			controllers[name] = controllers[name] or { kind = name, lastPan = state.now }
			return controllers[name], mode
		end
		local function angleBetween(a, b)
			return math.atan2(b.X * a.Z - b.Z * a.X, b.X * a.X + b.Z * a.Z)
		end
		local function finite(x)
			return x == x and x ~= math.huge and x ~= -math.huge
		end
		local TWEEN_ACCELERATION, TWEEN_MAX = math.rad(220), math.rad(250)
		state.tween = 0
		-- Roblox's ClassicCamera. Follow mode turns the camera toward the subject from
		-- where the camera last was, past a dead zone of 0.4 radians a second, unless
		-- the user turned it in the last 2 seconds; in a vehicle seat, or climbing in
		-- Follow mode, it swings round behind the character.
		local function classic(dt, cam, p, ctl, turn)
			local look, override = cam.CFrame.LookVector, nil
			if c.resetCamera then
				c.resetCamera = false
				local humanoid = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
				local root = humanoid and humanoid.RootPart
				override = if root then (root.CFrame * INITIAL).LookVector else INITIAL.LookVector
				c.faced = root and { root = root, look = root.CFrame.LookVector, frames = 2 }
			elseif c.faced then
				-- In Studio a new character comes with what the server did to it in the frame
				-- after, so the camera also follows a turn from then.
				local faced = c.faced
				faced.frames -= 1
				if faced.look:Dot(faced.root.CFrame.LookVector) < 0.97 then
					faced.look = faced.root.CFrame.LookVector
					override = (faced.root.CFrame * INITIAL).LookVector
				end
				c.faced = if faced.frames > 0 then faced else nil
			end
			local humanoid = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
			local subject = cam.CameraSubject
			local inVehicle = typeof(subject) == "Instance" and subject:IsA("VehicleSeat")
			local climbing = humanoid and humanoid:GetState() == Enum.HumanoidStateType.Climbing
			if ctl.lastUpdate == nil or dt > 1 then
				ctl.lastTransform = nil
			end
			stepZoom()
			if turn ~= Vector2.zero then
				state.tween, ctl.lastPan = 0, state.now
			end
			local recentlyPanned = state.now - ctl.lastPan < 2
			local at = subjectPosition(subject)
			if not at then
				return cam.CFrame, cam.Focus
			end
			state.last = at
			if state.mouseLocked and not ctl.firstPerson then
				-- A locked mouse puts the camera over the shoulder, 1.75 studs to the
				-- right plus the Humanoid's CameraOffset, turned with the camera.
				local frame = CFrame.lookAlong(Vector3.zero, turned(override or look, turn))
				local offset = Vector3.new(1.75, 0, 0) + (if humanoid then humanoid.CameraOffset else Vector3.zero)
				local shift = offset.X * frame.RightVector + offset.Y * frame.UpVector + offset.Z * frame.LookVector
				if shift == shift then
					at += shift
				end
			elseif turn == Vector2.zero and ctl.lastTransform then
				local root = humanoid and humanoid.RootPart
				if (inVehicle or (ctl.follow and climbing)) and root then
					if ctl.firstPerson then
						if ctl.lastSubjectCFrame and inVehicle then
							local y = -angleBetween(ctl.lastSubjectCFrame.LookVector, subject.CFrame.LookVector)
							if finite(y) then
								turn += Vector2.new(y, 0)
							end
							state.tween = 0
						end
					elseif not recentlyPanned then
						state.tween = math.clamp(state.tween + TWEEN_ACCELERATION * dt, 0, TWEEN_MAX)
						local y = angleBetween(root.CFrame.LookVector, look)
						if finite(y) and math.abs(y) > 0.0001 then
							turn += Vector2.new(y * math.clamp(state.tween * dt, 0, 1), 0)
						end
					end
				elseif ctl.follow and not (ctl.firstPerson or recentlyPanned) then
					local y = angleBetween(at - ctl.lastTransform.Position, look)
					if finite(y) and math.abs(y) > 0.0001 and math.abs(y) > 0.4 * dt then
						turn += Vector2.new(y, 0)
					end
				end
			end
			local newLook = turned(override or look, turn)
			local cf = CFrame.lookAlong(at - math.max(ctl.zoom, 0.5) * newLook, newLook)
			local focus = CFrame.new(at)
			-- CameraToggle raises the camera and its focus while the rotation is locked,
			-- by 1 to 2 studs as the zoom grows to 64, on a 5 Hz spring.
			if ctl.toggle then
				local lift = ctl.lift or { x = 0, v = 0 }
				ctl.lift = lift
				local goal = if toggle.pan then math.clamp((ctl.zoom - 0.5) / 0.5, 0, 1) else 0
				local f = 5 * 2 * math.pi
				local offset, decay = lift.x - goal, math.exp(-f * dt)
				lift.x = (offset * (1 + f * dt) + lift.v * dt) * decay + goal
				lift.v = (lift.v * (1 - f * dt) - offset * (f * f * dt)) * decay
				local up = Vector3.new(0, lift.x * (math.clamp((ctl.zoom - 0.5) / 63.5, 0, 1) + 1), 0)
				cf, focus = cf + up, focus + up
			end
			ctl.lastTransform, ctl.lastUpdate = cf, state.now
			ctl.lastSubjectCFrame = if inVehicle then subject.CFrame else nil
			return cf, focus
		end
		-- Roblox's LegacyCamera. Fixed turns the camera where it stands, Attach keeps it
		-- behind the subject's heading at the zoom distance, turning only up and down,
		-- and Watch keeps it where it is, looking at the subject.
		local function legacy(dt, cam, p, ctl, turn)
			if ctl.lastUpdate == nil or state.now - ctl.lastUpdate > 1 then
				ctl.lastDistance = nil
			end
			local subject, kind = cam.CameraSubject, cam.CameraType
			local at = subjectPosition(subject)
			local cf, focus = cam.CFrame, cam.Focus
			if kind == Enum.CameraType.Fixed then
				if at then
					cf = CFrame.lookAt(cam.CFrame.Position, cam.CFrame.Position + ctl.zoom * turned(cam.CFrame.LookVector, turn))
				end
			elseif kind == Enum.CameraType.Attach then
				local frame = subjectFrame(subject, ctl)
				local pitch = cam.CFrame:ToEulerAnglesYXZ()
				local _, yaw = frame:ToEulerAnglesYXZ()
				pitch = math.clamp(pitch - turn.Y, -LIMIT, LIMIT)
				focus = CFrame.new(frame.Position) * CFrame.fromEulerAnglesYXZ(pitch, yaw, 0)
				stepZoom()
				cf = focus * CFrame.new(0, 0, spring.x)
			elseif kind == Enum.CameraType.Watch and at then
				if at == cam.CFrame.Position then
					shared.warn("Camera cannot watch subject in same position as itself")
					return cam.CFrame, cam.Focus
				end
				local humanoid = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
				local look = cam.CFrame.LookVector
				if humanoid and humanoid.RootPart then
					local toward = at - cam.CFrame.Position
					look = toward.Unit
					if ctl.lastDistance and ctl.lastDistance == ctl.zoom then
						setDistance(toward.Magnitude)
					end
				end
				focus = CFrame.new(at)
				cf = CFrame.lookAt(at - ctl.zoom * turned(look, turn), at)
				ctl.lastDistance = ctl.zoom
			end
			ctl.lastUpdate = state.now
			return cf, focus
		end
		-- Roblox's OrbitalCamera with its default settings: 35 degrees up, starting at
		-- an azimuth of -45 degrees and turning freely around the subject.
		local function orbital(_, cam, _, ctl, turn)
			local at = subjectPosition(cam.CameraSubject)
			if not at then
				return cam.CFrame, cam.Focus
			end
			ctl.azimuth = (ctl.azimuth or math.rad(-45)) - turn.X
			ctl.azimuth = if ctl.azimuth ~= 0 then math.sign(ctl.azimuth) * (math.abs(ctl.azimuth) % (2 * math.pi)) else 0
			ctl.elevation = math.clamp((ctl.elevation or math.rad(35)) + turn.Y, math.rad(35), math.rad(35))
			local offset = ctl.zoom * (CFrame.fromEulerAnglesYXZ(-ctl.elevation, ctl.azimuth, 0) * Vector3.new(0, 0, 1))
			return CFrame.lookAt(at + offset, at), CFrame.new(at)
		end
		-- Roblox's VehicleCamera, with its default configuration. It starts at three
		-- tenths of the vehicle's radius per stud from a loose bounding sphere around the
		-- seat's connected parts (at least 5 studs), which ButtonR3 steps through with 0
		-- and 0.15, focused 0.33 radii above the sphere's center, or at the local
		-- character's head as it nears first person. The camera keeps an orbit 18
		-- degrees down that input turns. A damped yaw and pitch spring follows the
		-- seat's heading at 2.5 Hz across and 0.5 up and down, ten times faster in
		-- first person, loosening while the seat turns fast; and once the user has not
		-- turned the camera for a second, the orbit eases back behind the seat as the
		-- seat's forward speed rises from 16 to 32 studs a second, leaving the pitch
		-- alone within 12 degrees of its rest.
		local function sanitize(a)
			return (a + math.pi) % (2 * math.pi) - math.pi
		end
		local function mapClamp(x, a, b, c, d)
			return math.clamp((x - a) * (d - c) / (b - a) + c, math.min(c, d), math.max(c, d))
		end
		local function stepSpring(sp, dt)
			local f = sp.freq * 2 * math.pi
			local offset, decay = sp.pos - sp.goal, math.exp(-f * dt)
			sp.pos = (offset * (1 + f * dt) + sp.vel * dt) * decay + sp.goal
			sp.vel = (sp.vel * (1 - f * dt) - offset * (f * f * dt)) * decay
			return sp.pos
		end
		local function stepEdge(sp, dt)
			local f = 2 * math.pi * (if sp.v > 0 then sp.rising else sp.falling)
			local offset, decay = sp.p - sp.g, math.exp(-f * dt)
			sp.p = (offset * (1 + f * dt) + sp.v * dt) * decay + sp.g
			sp.v = (sp.v * (1 - f * dt) - offset * (f * f * dt)) * decay
			return sp.p
		end
		local function stepAxis(dt, f, g, p, v)
			local offset, decay = sanitize(p - g), math.exp(-f * dt)
			return sanitize((offset * (1 + f * dt) + v * dt) * decay + g), (v * (1 - f * dt) - offset * (f * f * dt)) * decay
		end
		local PITCH_BASE, PITCH_DEADZONE = -math.rad(18), math.rad(12)
		local function resetVehicle(ctl, seat)
			local pitch, yaw = seat.CFrame:ToEulerAnglesYXZ()
			ctl.seat = seat
			ctl.core = {
				yawG = sanitize(yaw),
				yawP = sanitize(yaw),
				yawV = 0,
				pitchG = sanitize(pitch),
				pitchP = sanitize(pitch),
				pitchV = 0,
				yawCut = { rising = 1, falling = 3, g = 0, p = 0, v = 0 },
				pitchCut = { rising = 1, falling = 3, g = 0, p = 0, v = 0 },
			}
			ctl.pitch = { freq = 0, goal = PITCH_BASE, pos = PITCH_BASE, vel = 0 }
			ctl.yaw = { freq = 0, goal = 0, pos = 0, vel = 0 }
			ctl.lastPan = -math.huge
			local points = {}
			-- The camera hears of the seat before the weld that holds its driver.
			local driver = c.boarding and c.watched
			c.boarding = nil
			for _, part in seat:GetConnectedParts(true) do
				if not (driver and part:IsDescendantOf(driver)) then
					table.insert(points, part.Position)
				end
			end
			local function farthest(from)
				local best, most = from, 0
				for _, point in points do
					local d = (point - from).Magnitude
					if d > most then
						best, most = point, d
					end
				end
				return best
			end
			local y = farthest(points[1] or seat.Position)
			local z = farthest(y)
			local center, radius = (y + z) * 0.5, (y - z).Magnitude * 0.5
			for _, point in points do
				local d = (point - center).Magnitude
				if d > radius then
					center += (d - radius) * 0.5 * (point - center).Unit
					radius = (d + radius) * 0.5
				end
			end
			ctl.radius = math.max(radius, 5)
			ctl.offset = seat.CFrame:Inverse() * center
			ctl.padLevels = { 0, 1.5 * ctl.radius, 3 * ctl.radius }
			setDistance(ctl.padLevels[3])
		end
		local function vehicle(dt, cam, p, ctl, turn)
			local seat = cam.CameraSubject
			local frame = seat.CFrame
			local speed = math.abs(seat:GetVelocityAtPosition(seat.Position):Dot(frame.ZVector))
			local spin = seat.AssemblyAngularVelocity
			local yawVel, pitchVel = math.abs(frame.YVector:Dot(spin)), math.abs(frame.XVector:Dot(spin))
			stepZoom()
			local zoom = spring.x
			-- The user's orbit, and its autocorrection.
			local yawS, pitchS = ctl.yaw, ctl.pitch
			yawS.pos = sanitize(yawS.pos - turn.X)
			pitchS.pos = sanitize(math.clamp(pitchS.pos - turn.Y, -LIMIT, LIMIT))
			if state.pans > 0 or state.stick.Magnitude > 0 then
				ctl.lastPan = state.now
			end
			if state.now - ctl.lastPan > 1 then
				local response = mapClamp(speed, 16, 32, 0, 0.5)
				yawS.freq, pitchS.freq = response, response
				if response < 1e-3 then
					yawS.vel, pitchS.vel = 0, 0
				end
				pitchS.goal = if math.abs(sanitize(PITCH_BASE - pitchS.pos)) <= PITCH_DEADZONE then pitchS.pos else PITCH_BASE
			else
				yawS.freq, yawS.vel, pitchS.freq, pitchS.vel, pitchS.goal = 0, 0, 0, 0, PITCH_BASE
			end
			local orbit = CFrame.fromEulerAnglesYXZ(stepSpring(pitchS, dt), stepSpring(yawS, dt), 0)
			-- Third and first person offsets, mixed in the seat's space.
			local first = mapClamp(zoom, 0.5, ctl.radius, 1, 0)
			local third = ctl.offset + Vector3.new(0, ctl.radius * 0.33, 0)
			local head = p.Character and p.Character.Parent and p.Character:FindFirstChild("Head")
			local near = if head and head:IsA("BasePart") then frame:Inverse() * head.Position else third
			local localOffset = third:Lerp(near, first)
			-- The core spring that follows the seat's heading.
			local core = ctl.core
			local pitch, yaw = frame:ToEulerAnglesYXZ()
			core.yawG, core.pitchG = sanitize(yaw), sanitize(pitch)
			core.yawCut.g = mapClamp(yawVel + (0 - yawVel) * first, math.rad(60), math.rad(180), 1, 0)
			core.pitchCut.g = mapClamp(pitchVel + (0 - pitchVel) * first, math.rad(15), math.rad(60), 1, 0)
			local response = 1 + 9 * first
			local fYaw = 2 * math.pi * 2.5 * stepEdge(core.yawCut, dt) * response
			local fPitch = 2 * math.pi * 0.5 * stepEdge(core.pitchCut, dt) * response
			core.yawP, core.yawV = stepAxis(dt, fYaw, core.yawG, core.yawP, core.yawV)
			core.pitchP, core.pitchV = stepAxis(dt, fPitch, core.pitchG, core.pitchP, core.pitchV)
			local focus = CFrame.new(frame * localOffset) * CFrame.fromEulerAnglesYXZ(core.pitchP, core.yawP, 0) * orbit
			return focus * CFrame.new(0, 0, zoom), focus
		end
		local update = { classic = classic, legacy = legacy, orbital = orbital, vehicle = vehicle }
		-- The subject's character fades out as the camera comes within 1.25 studs of the
		-- Focus, to 1 at 0.5 studs: its parts and decals, but not those of a tool it
		-- holds. The fade moves by at most 2.8 a second, except out of first person. A
		-- VehicleSeat's is its occupant's.
		local fader = { parts = {}, links = {} }
		function fader.drop(o)
			if fader.parts[o] then
				fader.parts[o] = nil
				o.LocalTransparencyModifier = 0
			end
		end
		function fader.add(o)
			if (o:IsA("BasePart") or o:IsA("Decal")) and not o:FindFirstAncestorOfClass("Tool") then
				fader.parts[o], fader.dirty = true, true
			end
		end
		function fader.follow(subject)
			if fader.subject == subject then
				return
			end
			fader.subject = subject
			for _, link in fader.links do
				link:Disconnect()
			end
			for o in table.clone(fader.parts) do
				fader.drop(o)
			end
			fader.links, fader.last = {}, nil
			local model = if typeof(subject) ~= "Instance"
				then nil
				elseif subject:IsA("VehicleSeat") then subject.Occupant and subject.Occupant.Parent
				elseif subject:IsA("Humanoid") then subject.Parent
				elseif subject:IsA("Model") then subject
				else nil
			if model then
				fader.links = { model.DescendantAdded:Connect(fader.add), model.DescendantRemoving:Connect(fader.drop) }
				for _, o in model:GetDescendants() do
					fader.add(o)
				end
			end
		end
		function fader.step(dt, far)
			local goal = if far < 2 then 1 - (far - 0.5) / 1.5 else 0
			if goal < 0.5 then
				goal = 0
			end
			local last = fader.last
			if last and last < 0.95 then
				goal = last + math.clamp(goal - last, -2.8 * dt, 2.8 * dt)
			else
				fader.dirty = true
			end
			if fader.dirty or goal ~= last then
				local shown = math.clamp(math.round(goal * 100) / 100, 0, 1)
				for o in fader.parts do
					if o.LocalTransparencyModifier ~= shown then
						o.LocalTransparencyModifier = shown
					end
				end
				fader.last, fader.dirty = goal, false
			end
		end
		-- The limits count as they are set, one by one.
		local limited, typed
		-- Input follows CameraType as it changes, not from the next frame.
		local function typing(cam)
			typed = cam
			cam:GetPropertyChangedSignal("CameraType"):Connect(function()
				if typed == cam then
					setInput(cam.CameraType ~= Enum.CameraType.Scriptable)
				end
			end)
		end
		local function limit(p)
			limited = p
			for _, key in { "CameraMode", "CameraMinZoomDistance", "CameraMaxZoomDistance" } do
				p:GetPropertyChangedSignal(key):Connect(function()
					if state.ctl then
						setDistance(state.ctl.zoom)
					end
				end)
			end
		end
		world:GetService("RunService"):BindToRenderStep("cameraRenderUpdate", Enum.RenderPriority.Camera.Value, function(dt)
			local cam = world:GetService("Workspace").CurrentCamera
			local p = player()
			if not cam or not p then
				return
			end
			state.now = (state.now or 0) + dt
			if limited ~= p then
				limit(p)
			end
			if typed ~= cam then
				typing(cam)
			end
			updateLock(p)
			fader.follow(cam.CameraSubject)
			if cam.CameraType == Enum.CameraType.Scriptable then
				setInput(false)
				restore(input, "MouseBehavior")
				-- The Focus stays 20 studs ahead of a camera left to scripts.
				local focus = CFrame.new(cam.CFrame * Vector3.new(0, 0, -20))
				if cam.Focus ~= focus then
					cam.Focus = focus
				end
				return
			end
			setInput(true)
			if not spring.x then
				spring.x = math.clamp(12.5, 0.5, math.max(0.5, p.CameraMaxZoomDistance))
				spring.goal = spring.x
			end
			local ctl, mode = controllerFor(cam, p)
			ctl.follow = mode == Enum.ComputerCameraMovementMode.Follow
			ctl.toggle = ctl.kind == "classic" and mode == Enum.ComputerCameraMovementMode.CameraToggle
			-- A controller clamps its distance again when it starts.
			if state.ctl ~= ctl then
				state.ctl = ctl
				if ctl.kind == "vehicle" then
					resetVehicle(ctl, cam.CameraSubject)
				end
				ctl.zoom = ctl.zoom or math.clamp(12.5, p.CameraMinZoomDistance, p.CameraMaxZoomDistance)
				setDistance(ctl.zoom)
			end
			if ctl.kind == "vehicle" and ctl.seat ~= cam.CameraSubject then
				resetVehicle(ctl, cam.CameraSubject)
			end
			updateMouse()
			local cf, focus = update[ctl.kind](dt, cam, p, ctl, rotation(dt))
			state.movement, state.wheel, state.pan, state.pinch = Vector2.zero, 0, Vector2.zero, 0
			state.drag, state.spread = Vector2.zero, 0
			local occlusion = p.DevCameraOcclusionMode
			if occlusion ~= state.occlusion then
				if state.occlusion == Enum.DevCameraOcclusionMode.Invisicam then
					unfade()
				end
				state.occlusion, state.lastFocus = occlusion, nil
			end
			if occlusion == Enum.DevCameraOcclusionMode.Zoom then
				local rotated = CFrame.lookAlong(focus.Position, cf.LookVector)
				local motion = motionOf(dt, rotated)
				local popped = math.huge
				if spring.goal > 1 then
					local most = math.max(
						spring.x,
						stepTarget(spring.goal, state.zoomDelta or 0, p.CameraMinZoomDistance, p.CameraMaxZoomDistance)
					)
					popped = popper(cam, rotated * CFrame.new(0, 0, 0.5), most - 0.5, motion) + 0.5
				end
				cf = rotated * CFrame.new(0, 0, ease(dt, math.min(p.CameraMaxZoomDistance, popped)))
			elseif occlusion == Enum.DevCameraOcclusionMode.Invisicam and p.Character then
				fade(cam, p.Character)
			end
			cam.Focus = focus
			cam.CFrame = cf
			fader.step(dt, (cf.Position - focus.Position).Magnitude)
		end)
	end
	-- Roblox's default controls, bound at the Input render priority. The controller for
	-- how the player plays (src/playerscripts.luau) hears the actions it binds: W or Up
	-- walks forward, S or Down back, A left and D right, relative to the camera's
	-- heading, and Space jumps, unless DevComputerMovementMode is Scriptable. Roblox's
	-- gamepad controls take over while that is UserChoice and PreferredInput is Gamepad.
	-- They set the move direction and Jump every frame, as Roblox's control script does,
	-- so what another LocalScript set lasts until the next.
	function host.defaultControls(c)
		local K, moving = Enum.KeyCode, false
		local input = c.game:GetService("UserInputService")
		-- Roblox's VehicleController: while the local Humanoid sits in a VehicleSeat,
		-- the move input, before it turns with the camera, sets the seat's
		-- ThrottleFloat (forward positive) and SteerFloat (right positive) every frame,
		-- and Throttle and Steer to the nearest whole value, on the client and, as
		-- the engine sends an occupant's input, on the server. They return to 0 when
		-- the character leaves the seat.
		local driven
		local function setSeat(seat, throttle, steer)
			local server = host.original(seat)
			for _, target in { seat, server } do
				if target and target.Parent then
					local whole = math.clamp(math.round(throttle), -1, 1)
					local turn = math.clamp(math.round(steer), -1, 1)
					if target.ThrottleFloat ~= throttle then
						target.ThrottleFloat = throttle
					end
					if target.SteerFloat ~= steer then
						target.SteerFloat = steer
					end
					if target.Throttle ~= whole then
						target.Throttle = whole
					end
					if target.Steer ~= turn then
						target.Steer = turn
					end
				end
			end
		end
		local function drive(humanoid, dir)
			local seat = humanoid and humanoid.SeatPart
			if not (seat and seat:IsA("VehicleSeat")) then
				seat = nil
			end
			if driven and driven ~= seat then
				setSeat(driven, 0, 0)
			end
			driven = seat
			-- One that drives when the controls go off drives on.
			if seat and dir then
				setSeat(seat, math.clamp(0 - dir.Z, -1, 1), math.clamp(dir.X, -1, 1))
			end
		end
		local click = host.clickToMove(c)
		local touch = host.touchControls(c)
		local jumped = false
		local controls
		-- The controller for how the player plays, or nil when a script moves the character.
		local function choose()
			local player = c.forward[c.player]
			local mode = player and player.DevComputerMovementMode
			local preferred = input.PreferredInput
			if not player then
				return nil
			elseif preferred == Enum.PreferredInput.Touch then
				local kind = touch.module(player)
				return if kind == nil then nil elseif kind == "click" then "click" else "touch"
			elseif preferred == Enum.PreferredInput.Gamepad and mode == Enum.DevComputerMovementMode.UserChoice then
				return "gamepad"
			elseif mode == Enum.DevComputerMovementMode.Scriptable then
				return nil
			end
			return if click.mode(player) then "click" else "keyboard"
		end
		controls = host.controlModule(c, choose, click)
		c.controlState = controls
		controls:UpdateMovementMode()
		local usual = controls.moveFunction
		local wheel = controls.vehicleController
		local function update(dt)
			local player = c.forward[c.player]
			local humanoid = player and player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			controls:UpdateMovementMode()
			if humanoid ~= controls.humanoid then
				if humanoid then
					controls:OnCharacterAdded(player.Character)
				else
					controls:OnCharacterRemoving()
				end
			end
			local on = controls.controlsEnabled
			local controller = on and controls.activeController or nil
			local stick, touchJump = touch.step(player, humanoid, on)
			if controller and choose() == "touch" then
				controller.moveVector, controller.isJumping = stick or Vector3.zero, touchJump == true
			end
			local clicking, wasd = click.mode(player)
			local dir, jump = Vector3.zero, false
			if controller and humanoid then
				-- The developer's click-to-move leaves the keyboard only its jump.
				if not clicking or wasd then
					dir = controller:GetMoveVector()
				end
				jump = controller:GetIsJumping() or touchJump == true
				if choose() == "keyboard" then
					jump = jump or input:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, K.ButtonA)
				end
			end
			click.keyboard = dir.Magnitude
			-- Jump follows the control: letting go of it in the air asks for no other jump.
			-- They set it every frame, over a script's own write since the last.
			local leapt = c.leapt
			c.leapt = nil
			if humanoid and controller and (jump or jumped or leapt) then
				humanoid.Jump = jump == true
				c.leapt = nil
				local target = not jump and host.drives(humanoid)
				if target then
					target.Jump = false
				end
			end
			jumped = jump
			if wheel.enabled and controller then
				dir += Vector3.new(wheel.steer, 0, wheel.throttle)
			end
			drive(humanoid, if controller then dir else nil)
			-- A click-to-move path walks the character in world space while no key does.
			if click.step(player, humanoid, controller ~= nil and (clicking or click.pather ~= nil), dt) and dir.Magnitude == 0 then
				moving = true
				return
			end
			if not (controller and humanoid) then
				moving = false
				return
			end
			local still = dir.Magnitude == 0
			if not still and controller:IsMoveVectorCameraRelative() then
				dir = controls:calculateRawMoveVector(humanoid, dir)
			end
			controls.inputMoveVector = dir
			if not still or controls.moveFunction ~= usual then
				moving = true
				controls.moveFunction(player, dir, false)
			elseif moving then
				moving = false
				usual(player, Vector3.zero, false)
			else
				-- With no key held they stop what a script's Move started, not a MoveTo.
				host.halt(humanoid)
			end
		end
		getmetatable(controls).OnRenderStepped = function(_, dt)
			update(dt)
		end
		c.game:GetService("RunService"):BindToRenderStep("ControlScriptRenderstep", Enum.RenderPriority.Input.Value, update)
	end
	-- Roblox's ClickToMoveController, while the movement mode is ClickToMove: the
	-- DevComputerMovementMode, or the user's ComputerMovementMode under UserChoice,
	-- on a keyboard, mouse or gamepad, and the DevTouchMovementMode or the user's
	-- TouchMovementMode on touch. A right-click shorter than 0.25 seconds that moves
	-- under 5 pixels, or an unprocessed touch tap, casts a ray through the camera
	-- from that point, up to 1000 studs past the local character, then down from
	-- 1.5 studs off the surface it hit to the ground below. PathfindingService plans
	-- a path there for an agent the size of the character's collidable parts, which
	-- can jump while JumpPower is above 0 and climb, and the character walks it a
	-- waypoint at a time, jumping at Jump waypoints. A waypoint counts as reached
	-- within 1 stud of the plane through it facing the previous one (more at speed);
	-- in the air, the next one waits for a FreeFalling change and 0.1 seconds when it
	-- is a jump or turns more than 5 degrees. A waypoint not reached in 8 seconds, a
	-- blocked path that cannot be planned again, death, sitting or a move of more
	-- than WalkSpeed studs at once ends the walk. With the user's own ClickToMove,
	-- the keyboard still walks the character and a movement key cancels the path;
	-- the developer's leaves it only Space to jump. Two fingers tapped at once
	-- activate the equipped tool, as does reaching a character that was tapped.
	-- Roblox's path display and failure animation are not drawn.
	function host.clickToMove(c)
		local world, input = c.game, c.game:GetService("UserInputService")
		local workspace = world:GetService("Workspace")
		local settings = c.globals.UserSettings():GetService("UserGameSettings")
		local params = shared.RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		local self = { down = -math.huge, at = Vector2.zero, pather = nil, cleanup = false, jumped = false }
		-- What scripts set through the controller's methods. The path's look is kept, though
		-- it is not drawn.
		local set = {
			ShowPath = true,
			WaypointTexture = "rbxasset://textures/ui/traildot.png",
			WaypointRadius = 1.5,
			EndWaypointTexture = "rbxasset://textures/ui/waypoint.png",
			WaypointsAlwaysOnTop = false,
			FailureAnimationEnabled = true,
			UseDirectPath = false,
			AgentSizeIncreaseFactor = 1,
			UnreachableWaypointTimeout = 8,
		}
		self.set = set
		-- What its rays look past: the character, and what carries IgnoredPartsTag.
		local function ignored(character)
			local list = if set.IgnoredPartsTag
				then world:GetService("CollectionService"):GetTagged(set.IgnoredPartsTag)
				else {}
			table.insert(list, character)
			return list
		end
		local function player()
			return c.forward[c.player]
		end
		function self.mode(p)
			if not p then
				return false, false
			end
			local preferred = input.PreferredInput
			if preferred == Enum.PreferredInput.Touch then
				local dev = p.DevTouchMovementMode
				return dev == Enum.DevTouchMovementMode.ClickToMove
					or (
						dev == Enum.DevTouchMovementMode.UserChoice
						and settings.TouchMovementMode == Enum.TouchMovementMode.ClickToMove
					),
					false
			elseif preferred == Enum.PreferredInput.KeyboardAndMouse or preferred == Enum.PreferredInput.Gamepad then
				local dev = p.DevComputerMovementMode
				local user = dev == Enum.DevComputerMovementMode.UserChoice
					and settings.ComputerMovementMode == Enum.ComputerMovementMode.ClickToMove
				return dev == Enum.DevComputerMovementMode.ClickToMove or user, user
			end
			return false, false
		end
		local function humanoidOf(p)
			local character = p and p.Character
			return character and character:FindFirstChildOfClass("Humanoid"), character
		end
		local function equipped(character)
			return character and character:FindFirstChildOfClass("Tool")
		end
		local function cleanupPath()
			local pather = self.pather
			if pather then
				pather.cancelled = true
				pather.cleanup()
				self.pather = nil
			end
			self.cleanup = true
		end
		self.cancel = cleanupPath
		local function newPather(target, normal, humanoid, character, direct)
			local this = {
				target = target,
				point = 0,
				offset = Vector3.zero,
				normal = Vector3.zero,
				distance = 0,
				waypoint = nil,
				jump = false,
				direction = Vector3.zero,
				nextJump = false,
				timeout = 0,
				connections = {},
				started = false,
				cancelled = false,
			}
			local root = humanoid.RootPart
			if not root then
				return nil
			end
			this.origin = root.CFrame.Position
			-- The agent is the size of the character's collidable parts, in its
			-- PrimaryPart's space.
			local extents
			local primary = character.PrimaryPart
			if primary then
				local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge
				for _, part in character:GetDescendants() do
					if part:IsA("BasePart") and part.CanCollide then
						local frame, half = primary.CFrame:Inverse() * part.CFrame, part.Size / 2
						for _, corner in
							{ Vector3.new(1, 1, 1), Vector3.new(1, 1, -1), Vector3.new(1, -1, 1), Vector3.new(1, -1, -1),
							Vector3.new(-1, 1, 1), Vector3.new(-1, 1, -1), Vector3.new(-1, -1, 1), Vector3.new(-1, -1, -1) }
						do
							local v = frame * (half * corner)
							lo, hi = lo:Min(v), hi:Max(v)
						end
					end
				end
				local r = hi - lo
				extents = if r.X >= 0 and r.Y >= 0 and r.Z >= 0 then r else nil
			end
			extents = extents or character:GetExtentsSize()
			this.rise = humanoid.Sit
			this.path = world:GetService("PathfindingService"):CreatePath({
				AgentRadius = 0.5 * math.sqrt(extents.X * extents.X + extents.Z * extents.Z) * set.AgentSizeIncreaseFactor,
				AgentHeight = extents.Y * set.AgentSizeIncreaseFactor,
				AgentCanJump = humanoid.JumpPower > 0,
				AgentCanClimb = true,
			})
			-- The ground below the point, in case it is on a wall.
			params.FilterDescendantsInstances = ignored(character)
			local ground = workspace:Raycast(target + normal * 1.5, -Vector3.yAxis * 50, params)
			if ground then
				this.target = ground.Position
			end
			function this.cleanup()
				for _, connection in this.connections do
					connection:Disconnect()
				end
				table.clear(this.connections)
				this.started = false
			end
			local function finish(ok)
				if self.pather == this then
					cleanupPath()
				end
				if ok and this.hit then
					local tool = equipped(character)
					if tool then
						tool:Activate()
					end
				end
			end
			local function moveTo(current, nextPoint, index)
				local normal = current.Position - nextPoint.Position
				if nextPoint.Label ~= "Climb" then
					normal = Vector3.new(normal.X, 0, normal.Z)
				end
				if normal.Magnitude > 1e-6 then
					this.normal = normal.Unit
					this.distance = this.normal:Dot(nextPoint.Position)
				else
					this.normal, this.distance = Vector3.zero, 0
				end
				this.jump = nextPoint.Action == Enum.PathWaypointAction.Jump
				this.waypoint, this.point, this.timeout = nextPoint.Position, index, 0
			end
			local reachedPoint
			function reachedPoint(reached)
				if not reached or this.cancelled then
					finish(false)
					this.cleanup()
					return
				end
				local index = this.point + 1
				if index > #this.points then
					finish(true)
					this.cleanup()
					return
				end
				local current, nextPoint = this.points[this.point], this.points[index]
				local state = humanoid:GetState()
				local S = Enum.HumanoidStateType
				if state == S.FallingDown or state == S.Freefall or state == S.Jumping then
					local hold = nextPoint.Action == Enum.PathWaypointAction.Jump
					if not hold and this.point > 1 then
						local before = current.Position - this.points[this.point - 1].Position
						local after = nextPoint.Position - current.Position
						hold = Vector2.new(before.X, before.Z).Unit:Dot(Vector2.new(after.X, after.Z).Unit) < 0.996
					end
					if hold then
						this.waiting = true
						local connection
						connection = humanoid.FreeFalling:Connect(function()
							connection:Disconnect()
							task.delay(0.1, function()
								this.waiting = false
								if this.started and not this.cancelled then
									moveTo(current, nextPoint, index)
								end
							end)
						end)
						table.insert(this.connections, connection)
						return
					end
				end
				moveTo(current, nextPoint, index)
			end
			local function interrupted()
				this.cancelled = true
				reachedPoint(false)
			end
			function this.start()
				this.started = true
				if #this.points == 0 then
					finish(false)
					return
				end
				this.offset = Vector3.new(0, this.points[1].Position.Y - this.origin.Y, 0)
				table.insert(this.connections, humanoid.Seated:Connect(interrupted))
				table.insert(this.connections, humanoid.Died:Connect(interrupted))
				local last = root.CFrame.Position
				table.insert(
					this.connections,
					root:GetPropertyChangedSignal("CFrame"):Connect(function()
						local now = root.CFrame.Position
						local jump = (now - last).Magnitude
						last = now
						if jump > humanoid.WalkSpeed then
							interrupted()
						end
					end)
				)
				this.point = 1
				reachedPoint(true)
			end
			local function reached(at, velocity)
				local hit = true
				if this.normal ~= Vector3.zero then
					local dist = this.normal:Dot(at) - this.distance
					hit = dist < math.max(1, 0.0625 * -this.normal:Dot(velocity))
				end
				if hit then
					this.waypoint, this.normal, this.distance = nil, Vector3.zero, 0
				end
				return hit
			end
			function this.step(dt)
				if not this.started or this.cancelled then
					return
				end
				this.timeout += dt
				if this.timeout > set.UnreachableWaypointTimeout then
					reachedPoint(false)
					return
				elseif this.waiting then
					return
				end
				local at = root.Position + this.offset
				local velocity = root.AssemblyLinearVelocity
				while this.started and not this.waiting and reached(at, velocity) do
					reachedPoint(true)
				end
				if this.started and not this.waiting and this.waypoint then
					local toward = this.waypoint - at
					this.direction = if toward.Magnitude > 1e-6 then toward.Unit else Vector3.zero
					this.nextJump, this.jump = this.jump, false
				end
			end
			if direct or direct == nil and set.UseDirectPath then
				this.points = { shared.PathWaypoint.new(this.origin), shared.PathWaypoint.new(this.target) }
				this.valid = true
				return this
			end
			this.path:ComputeAsync(this.origin, this.target)
			this.points = this.path:GetWaypoints()
			this.valid = this.path.Status == Enum.PathStatus.Success
			-- A blocked waypoint ahead plans the path again from where the character is.
			table.insert(
				this.connections,
				this.path.Blocked:Connect(function(index)
					if index < this.point or this.recomputing then
						return
					end
					this.recomputing = true
					this.origin = root.CFrame.Position
					this.path:ComputeAsync(this.origin, this.target)
					this.points = this.path:GetWaypoints()
					if #this.points > 0 then
						this.offset = this.points[1].Position - this.origin
					end
					if this.path.Status == Enum.PathStatus.Success then
						this.point = 1
						reachedPoint(true)
					else
						finish(false)
						this.cleanup()
					end
					this.recomputing = false
				end)
			)
			return this
		end
		-- Walks to the point under a tap or click, or with two fingers activates the tool.
		local function tap(positions)
			local p = player()
			local humanoid, character = humanoidOf(p)
			if not humanoid or humanoid.Health <= 0 then
				return
			end
			if #positions >= 2 then
				local tool = equipped(character)
				if tool then
					tool:Activate()
				end
				return
			end
			local cam = workspace.CurrentCamera
			if not cam or not character then
				return
			end
			local ray = cam:ScreenPointToRay(positions[1].X, positions[1].Y)
			params.FilterDescendantsInstances = ignored(character)
			local result = workspace:Raycast(ray.Origin, ray.Direction * 1000, params)
			if not result then
				return
			end
			-- A part that cannot collide in another character's model marks that
			-- character as the target.
			local hit
			if not result.Instance.CanCollide then
				local at = result.Instance
				while at and not at:FindFirstChildOfClass("Humanoid") do
					at = at.Parent
				end
				hit = at
			end
			cleanupPath()
			local pather = newPather(result.Position, result.Normal, humanoid, character)
			if pather and pather.valid then
				self.cleanup = false
				self.pather = pather
				pather.hit = hit
				pather.start()
			elseif pather then
				pather.cleanup()
			end
		end
		function self.moveTo(position, _, direct)
			local p = player()
			local humanoid, character = humanoidOf(p)
			if not humanoid or not character then
				return false
			end
			cleanupPath()
			local pather = newPather(position, Vector3.yAxis, humanoid, character, direct)
			if pather and pather.valid then
				self.cleanup, self.pather = false, pather
				pather.start()
				return true
			end
			return false
		end
		local K = Enum.KeyCode
		local MOVEMENT = { [K.W] = true, [K.A] = true, [K.S] = true, [K.D] = true, [K.Up] = true, [K.Down] = true }
		input.InputBegan:Connect(function(io, processed)
			local clicking, wasd = self.mode(player())
			if not clicking then
				return
			end
			if io.UserInputType == Enum.UserInputType.MouseButton2 then
				self.down, self.at = host.clock(), Vector2.new(io.Position.X, io.Position.Y)
			elseif wasd and not processed and io.UserInputType == Enum.UserInputType.Keyboard and MOVEMENT[io.KeyCode] then
				cleanupPath()
			end
		end)
		input.InputEnded:Connect(function(io)
			local clicking = self.mode(player())
			if not clicking or io.UserInputType ~= Enum.UserInputType.MouseButton2 then
				return
			end
			local at = Vector2.new(io.Position.X, io.Position.Y)
			local still = self.pather ~= nil or self.keyboard == 0
			if host.clock() - self.down < 0.25 and (at - self.at).Magnitude < 5 and still then
				task.spawn(tap, { at })
			end
		end)
		input.TouchTap:Connect(function(positions, processed)
			if not processed and self.mode(player()) then
				task.spawn(tap, positions)
			end
		end)
		world:GetService("GuiService").MenuOpened:Connect(cleanupPath)
		-- Each frame: walks the path and reports whether it moved the character.
		local was = false
		function self.step(p, humanoid, on, dt)
			if on ~= was then
				was = on
				if not on then
					cleanupPath()
				end
			end
			local pather = self.pather
			local moved = false
			if on and pather and humanoid then
				pather.step(dt)
				if self.pather == pather then
					local dir = pather.direction * Vector3.new(1, 0, 1)
					p:Move(if dir.Magnitude > 1e-6 then dir.Unit else Vector3.zero, false)
					moved = true
					if pather.nextJump then
						humanoid.Jump = true
						self.jumped = true
					else
						self.jumped = false
					end
				end
			end
			if self.cleanup then
				self.cleanup, self.jumped = false, false
				if humanoid then
					p:Move(Vector3.zero, false)
				end
			end
			return moved
		end
		return self
	end
	-- Roblox's touch controls, while PreferredInput is Touch. With a character and
	-- GuiService.TouchControlsEnabled, the ControlModule shows a TouchGui ScreenGui
	-- in PlayerGui holding a full-screen TouchControlFrame. The touch module follows
	-- DevTouchMovementMode, or the user's TouchMovementMode under UserChoice:
	-- Default, DynamicThumbstick, DPad and Thumbpad pick the dynamic thumbstick,
	-- ClickToMove the click-to-move controller and Thumbstick Roblox's classic
	-- thumbstick, which is not simulated. The dynamic thumbstick's
	-- DynamicThumbstickFrame covers the lower left of the screen, 40% across and two
	-- thirds down in landscape or the bottom 40% in portrait, reaching 100 pixels
	-- past the left and bottom edges. A finger that starts there, off other GUI,
	-- walks the character, relative to the camera, toward where it has been dragged
	-- from its start, at a speed that grows to WalkSpeed 40 pixels out (20 when the
	-- control frame's shorter side is 500 pixels or less) past a dead zone of 4 (2).
	-- The classic thumbstick's ThumbstickFrame, an Active frame 120 pixels square
	-- (70 on small screens) at the lower left, centers itself on a finger that
	-- starts on it, which then walks the character toward where it is dragged,
	-- reaching WalkSpeed half the frame's width out, past a dead zone of 5% of that;
	-- the frame returns when the finger lifts. With the dynamic thumbstick, the
	-- classic one or click-to-move, a JumpButton ImageButton at the lower right,
	-- 120 pixels square (70 on small screens), shows while the Humanoid can jump, and
	-- holding a finger on it jumps, until it leaves the button.
	-- The images' places, sizes and fades are Studio's on an iPhone 13 and a tenth
	-- generation iPad on 2026-12-25, where everything is twice as large. The dynamic
	-- thumbstick starts as a ring at home over a frame that darkens and clears; the
	-- first touch closes the ring. From then on it shows only while a finger drags: a
	-- knob under the finger and up to seven dots back to where it came down.
	local TOUCH_SHEET = "rbxasset://textures/ui/Input/TouchControlsSheetV2.png"
	local CLASSIC_SHEET = "rbxasset://textures/ui/TouchControlsSheet.png"
	local DOTS = { 0.11, 0.3, 0.4, 0.5, 0.6, 0.7, 0.75 }
	local KNOB = 0.2
	local touchGuis = setmetatable({}, { __mode = "k" })
	local function within(obj, at)
		local lo = obj.AbsolutePosition
		local hi = lo + obj.AbsoluteSize
		return at.X >= lo.X and at.Y >= lo.Y and at.X <= hi.X and at.Y <= hi.Y
	end
	function host.inThumbstick(c, at)
		local t = touchGuis[c]
		return t ~= nil and t.dynamic and t.gui.Enabled and within(t.thumbstick, at)
	end
	function host.touchControls(c)
		local world = c.game
		local input = world:GetService("UserInputService")
		local guiService = world:GetService("GuiService")
		local settings = c.globals.UserSettings():GetService("UserGameSettings")
		local self = { stick = Vector3.zero, jumping = false, dynamic = false, jump = false, deadZone = 4, maxSpeed = 40 }
		local function module(p)
			local dev = p.DevTouchMovementMode
			local name = if dev == Enum.DevTouchMovementMode.UserChoice then settings.TouchMovementMode.Name else dev.Name
			if name == "Scriptable" then
				return nil
			elseif name == "ClickToMove" then
				return "click"
			elseif name == "Thumbstick" then
				return "classic"
			end
			return "dynamic"
		end
		self.module = module
		local function layout()
			local cam = world:GetService("Workspace").CurrentCamera
			local portrait = cam ~= nil and cam.ViewportSize.X < cam.ViewportSize.Y
			if portrait ~= self.portrait then
				self.portrait = portrait
				local frame = self.thumbstick
				if portrait then
					frame.Size, frame.Position = UDim2.new(1, 100, 0.4, 100), UDim2.new(0, -100, 0.6, 0)
				else
					frame.Size, frame.Position = UDim2.new(0.4, 100, 2 / 3, 100), UDim2.new(0, -100, 1 / 3, 0)
				end
			end
			local size = self.frame.AbsoluteSize
			if size ~= self.size then
				self.size = size
				local small = math.min(size.X, size.Y) <= 500
				self.deadZone, self.maxSpeed = if small then 2 else 4, if small then 20 else 40
				local edge = if small then 70 else 120
				self.stickSize = edge
				self.home = if small
					then UDim2.new(0, edge / 2 - 10, 1, -edge - 20)
					else UDim2.new(0, edge / 2, 1, -edge * 1.75)
				self.scale = if small then 1 else 2
				self.half = edge / 2
				if self.classicFrame then
					self.classicSize()
				end
				if not self.touched then
					self.rest()
				end
				self.button.Size = UDim2.fromOffset(edge, edge)
				self.button.Position = if small
					then UDim2.new(1, -(edge * 1.5 - 10), 1, -edge - 20)
					else UDim2.new(1, -(edge * 1.5 - 10), 1, -edge * 1.75)
			end
		end
		local tweens = world:GetService("TweenService")
		local function tween(o, time, style, direction, goal, back)
			tweens:Create(o, shared.TweenInfo.new(time, style, direction, 0, back == true), goal):Play()
		end
		local function create(p)
			local playerGui = p:FindFirstChildOfClass("PlayerGui")
			if not playerGui then
				return
			end
			local gui = Instance.new("ScreenGui")
			gui.Name, gui.ResetOnSpawn = "TouchGui", false
			gui.ZIndexBehavior, gui.ClipToDeviceSafeArea = Enum.ZIndexBehavior.Sibling, false
			local frame = Instance.new("Frame")
			frame.Name, frame.Size, frame.BackgroundTransparency = "TouchControlFrame", UDim2.fromScale(1, 1), 1
			frame.Parent = gui
			local thumbstick = Instance.new("Frame")
			thumbstick.Name, thumbstick.BorderSizePixel, thumbstick.Visible = "DynamicThumbstickFrame", 0, false
			thumbstick.BackgroundTransparency, thumbstick.BackgroundColor3 = 1, Color3.fromRGB(0, 0, 0)
			thumbstick.Active = false
			local button = Instance.new("ImageButton")
			button.Name, button.Visible, button.BackgroundTransparency = "JumpButton", false, 1
			button.Image, button.ImageRectOffset, button.ImageRectSize = TOUCH_SHEET, Vector2.new(1, 146), Vector2.new(144, 144)
			button.Parent = frame
			local function image(name, z, tint, clear)
				local o = Instance.new("ImageLabel")
				o.Name, o.ZIndex, o.AnchorPoint, o.BackgroundTransparency = name, z, Vector2.new(0.5, 0.5), 1
				o.Image, o.ImageRectOffset, o.ImageRectSize = TOUCH_SHEET, Vector2.one, Vector2.new(144, 144)
				o.ImageColor3, o.ImageTransparency, o.Parent = tint, clear, thumbstick
				return o
			end
			self.ring = image("ThumbstickStart", 10, Color3.new(), 0)
			self.knob = image("ThumbstickEnd", 10, Color3.new(1, 1, 1), 0)
			self.dots = {}
			for i, clear in DOTS do
				self.dots[i] = image("ThumbstickMiddle", 9, Color3.new(1, 1, 1), clear)
				self.dots[i].Visible = false
			end
			thumbstick.Parent = frame
			gui.Parent = playerGui
			self.gui, self.frame, self.thumbstick, self.button = gui, frame, thumbstick, button
			touchGuis[c] = self
			tween(thumbstick, 0.25, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, { BackgroundTransparency = 0.65 })
			task.delay(0.25, function()
				if not self.touched then
					tween(thumbstick, 4.75, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, { BackgroundTransparency = 1 })
				end
			end)
		end
		-- The ring and the knob at home, as large as they start.
		function self.rest()
			local s = self.scale
			local home = UDim2.new(0, 100 + 66 * s, 1, -100 - 56 * s)
			self.ring.Position, self.ring.Size = home, UDim2.fromOffset(74 * s, 74 * s)
			self.knob.Position, self.knob.Size = home, UDim2.fromOffset(36 * s, 36 * s)
		end
		local function fade(shown)
			local function to(o, clear)
				tween(o, 0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut, { ImageTransparency = if shown then clear else 1 })
			end
			for i, dot in self.dots do
				to(dot, DOTS[i])
			end
			to(self.knob, KNOB)
			to(self.ring, 0)
		end
		local function touch()
			if self.touched then
				return
			end
			self.touched = true
			local s, Quad, Out = self.scale, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
			self.thumbstick.BackgroundTransparency = 1
			tween(self.thumbstick, 0.3, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, { BackgroundTransparency = 0.65 }, true)
			tween(self.knob, 0.5, Quad, Out, { Size = UDim2.fromOffset(45 * s, 45 * s), ImageColor3 = Color3.new() })
			tween(self.ring, 0.5, Quad, Out, { Size = UDim2.new() })
		end
		-- The knob under the finger, and the dots between it and where it came down:
		-- 14 units apart, or more when seven would not reach.
		local function follow(at)
			local s = self.scale
			local corner = self.thumbstick.AbsolutePosition
			local from, to = self.start - corner, at - corner
			if not self.dragged then
				self.dragged = true
				self.ring.Position = UDim2.fromOffset(to.X, to.Y)
				fade(true)
			end
			self.knob.Position = UDim2.fromOffset(to.X, to.Y)
			local length = (to - from).Magnitude
			local apart = math.max(14 * s, (length - 20 * s) / #DOTS)
			for i, dot in self.dots do
				local far = 32.5 * s + (i - 1) * apart
				local part = (length - far + apart - 20 * s) / apart
				dot.Visible = part > 0
				if part > 0 then
					local at = to:Lerp(from, far / length)
					local size = math.floor(10 * s * math.min(part, 1))
					dot.Position, dot.Size = UDim2.fromOffset(at.X // 1, at.Y // 1), UDim2.fromOffset(size, size)
				end
			end
		end
		function self.classicSize()
			local edge = self.stickSize
			local frame = self.classicFrame
			frame.Size = UDim2.fromOffset(edge, edge)
			frame.OuterImage.Size = frame.Size
			frame.StickImage.Size = UDim2.fromOffset(edge / 2, edge / 2)
			if not (self.classic and self.moveFinger) then
				frame.Position = self.home
				frame.StickImage.Position = UDim2.fromOffset(edge // 4, edge // 4)
			end
		end
		local function createClassic()
			local classic = Instance.new("Frame")
			classic.Name, classic.Active, classic.Visible = "ThumbstickFrame", true, false
			classic.BackgroundTransparency = 1
			local function image(name, z, offset, size)
				local o = Instance.new("ImageLabel")
				o.Name, o.ZIndex, o.BackgroundTransparency, o.Image = name, z, 1, CLASSIC_SHEET
				o.ImageRectOffset, o.ImageRectSize, o.Parent = offset, size, classic
			end
			image("OuterImage", 1, Vector2.zero, Vector2.new(220, 220))
			image("StickImage", 2, Vector2.new(220, 0), Vector2.new(111, 111))
			classic.Parent = self.frame
			self.classicFrame = classic
			if self.home then
				self.classicSize()
			end
		end
		local function release()
			if self.dynamic and self.moveFinger and self.dragged then
				fade(false)
			end
			self.moveFinger, self.stick, self.dragged = nil, Vector3.zero, false
			if self.classicFrame and self.home then
				self.classicSize()
			end
		end
		local function unpress()
			self.jumpFinger, self.jumping = nil, false
			if self.button then
				self.button.ImageRectOffset = Vector2.new(1, 146)
			end
		end
		input.InputBegan:Connect(function(io, sunk)
			if io.UserInputType ~= Enum.UserInputType.Touch or not self.gui or not self.gui.Enabled then
				return
			end
			local at = Vector2.new(io.Position.X, io.Position.Y)
			if self.jump and not self.jumpFinger and within(self.button, at) then
				self.jumpFinger, self.jumping = io, true
				self.button.ImageRectOffset = Vector2.new(146, 146)
			elseif self.dynamic and not self.moveFinger and not sunk and within(self.thumbstick, at) then
				self.moveFinger, self.start = io, at
				touch()
			elseif self.classic and not self.moveFinger and within(self.classicFrame, at) then
				-- The classic frame centers on the finger.
				local half = self.stickSize / 2
				local origin = self.frame.AbsolutePosition
				self.classicFrame.Position = UDim2.fromOffset(at.X - origin.X - half, at.Y - origin.Y - half)
				self.moveFinger, self.start = io, at
			end
		end)
		input.InputChanged:Connect(function(io)
			if io == self.jumpFinger and not within(self.button, Vector2.new(io.Position.X, io.Position.Y)) then
				unpress()
			end
			if io ~= self.moveFinger or not (self.dynamic or self.classic) then
				return
			end
			local direction = Vector2.new(io.Position.X, io.Position.Y) - self.start
			if self.classic then
				local v = direction / (self.stickSize / 2)
				local m = v.Magnitude
				local quarter = Vector2.one * self.stickSize / 4 + direction / math.max(1, m)
				self.classicFrame.StickImage.Position = UDim2.fromOffset(quarter.X // 1, quarter.Y // 1)
				v = if m < 0.05 then Vector2.zero else v.Unit * math.min(1, (m - 0.05) / 0.95)
				self.stick = Vector3.new(v.X, 0, v.Y)
			elseif direction.Magnitude > 0 then
				follow(Vector2.new(io.Position.X, io.Position.Y))
				if direction.Magnitude < self.deadZone then
					self.stick = Vector3.zero
				else
					local v = direction.Unit * (1 - math.max(0, (self.maxSpeed - direction.Magnitude) / self.maxSpeed))
					self.stick = Vector3.new(v.X, 0, v.Y)
				end
			end
		end)
		input.InputEnded:Connect(function(io)
			if io == self.moveFinger then
				release()
			elseif io == self.jumpFinger then
				unpress()
			end
		end)
		guiService.MenuOpened:Connect(release)
		-- Each frame: the thumbstick's move vector while it is in use, or nil, and
		-- whether the jump button is held.
		function self.step(p, humanoid, enabled)
			if not p then
				return nil, false
			end
			local touchInput = input.PreferredInput == Enum.PreferredInput.Touch
			local show = humanoid ~= nil and guiService.TouchControlsEnabled and touchInput
			if show and not self.gui then
				create(p)
			end
			if not self.gui then
				return nil, false
			end
			if self.gui.Enabled ~= show then
				self.gui.Enabled = show
			end
			-- A new character's comes back home, faded as it was.
			if humanoid and self.humanoid ~= humanoid then
				if self.humanoid and self.scale then
					self.rest()
				end
				self.humanoid = humanoid
			end
			local kind = touchInput and enabled and module(p)
			local on = guiService.TouchControlsEnabled
			local dynamic, classic = on and kind == "dynamic", on and kind == "classic"
			if dynamic ~= self.dynamic or classic ~= self.classic then
				self.dynamic, self.thumbstick.Visible = dynamic, dynamic
				self.classic = classic
				if classic and not self.classicFrame then
					createClassic()
				end
				if self.classicFrame then
					self.classicFrame.Visible = classic
				end
				release()
			end
			layout()
			local jump = on
				and humanoid ~= nil
				-- Scriptable leaves the button as it was, but it does nothing.
				and (kind == "dynamic" or kind == "classic" or kind == "click" or (kind == nil and self.jump))
				and (if humanoid.UseJumpPower then humanoid.JumpPower > 0 else humanoid.JumpHeight > 0)
				and humanoid:GetStateEnabled(Enum.HumanoidStateType.Jumping)
			if jump ~= self.jump then
				self.jump, self.button.Visible = jump, jump
				unpress()
			end
			return if (dynamic or classic) and self.moveFinger then self.stick else nil, jump and kind ~= nil and self.jumping
		end
		return self
	end
	-- Roblox's default backpack, a CoreScript on each Play client. Tools take hotbar
	-- slots in the order they reach the local player's Backpack or character, and a
	-- tool that leaves both gives up its slot, the later ones moving down, as the
	-- CoreScript does. While the Backpack CoreGui is enabled, the number keys 1 to 9
	-- and 0 equip the tool in slots 1 to 10, or unequip it when it is equipped.
	-- Backspace drops an equipped tool whose CanBeDropped is true, as Roblox
	-- documents. Keys a TextBox or an action took, and a dead character, do nothing.
	function host.defaultBackpack(c)
		local world = c.game
		local input = world:GetService("UserInputService")
		local slots, watching = {}, {}
		c.hotbar = slots
		local function me()
			return c.forward[c.player]
		end
		local function owns(p, parent)
			return parent ~= nil and (parent == p.Character or (parent:IsA("Backpack") and parent.Parent == p))
		end
		local function arrive(tool)
			if (tool:IsA("Tool") or tool.ClassName == "HopperBin") and not table.find(slots, tool) then
				table.insert(slots, tool)
			end
		end
		local function watch(container)
			if container and not watching[container] then
				watching[container] = true
				container.ChildAdded:Connect(arrive)
			end
		end
		-- Slots drop tools that left; any that arrived unseen join at the end.
		local function sync()
			local p = me()
			if not p then
				table.clear(slots)
				return nil
			end
			host.bins.forget(c, function(parent)
				return owns(p, parent)
			end)
			for i = #slots, 1, -1 do
				if not owns(p, slots[i].Parent) then
					table.remove(slots, i)
				end
			end
			for _, container in { p:FindFirstChildOfClass("Backpack"), p.Character } do
				watch(container)
				for _, tool in container:GetChildren() do
					arrive(tool)
				end
			end
			return p
		end
		c.syncHotbar = sync
		local p = me()
		if p then
			p.ChildAdded:Connect(function(child)
				if child:IsA("Backpack") then
					watch(child)
				end
			end)
			p:GetPropertyChangedSignal("Character"):Connect(function()
				watch(p.Character)
			end)
			sync()
		end
		local K = Enum.KeyCode
		local HOTKEYS = { K.One, K.Two, K.Three, K.Four, K.Five, K.Six, K.Seven, K.Eight, K.Nine, K.Zero }
		input.InputBegan:Connect(function(io, processed)
			if processed or io.UserInputType ~= Enum.UserInputType.Keyboard then
				return
			end
			host.coreKey(c.player, io.KeyCode)
			local index = table.find(HOTKEYS, io.KeyCode)
			if not index and io.KeyCode ~= K.Backspace then
				return
			end
			local player = sync()
			local character = player and player.Character
			local h = character and character:FindFirstChildOfClass("Humanoid")
			if not h or h.Health <= 0 then
				return
			end
			if not index then
				host.bins.off(c)
				local tool = character:FindFirstChildOfClass("Tool")
				if tool and tool.CanBeDropped then
					tool.Parent = world:GetService("Workspace")
				end
				return
			end
			local tool = slots[index]
			if not tool or not world:GetService("StarterGui"):GetCoreGuiEnabled(Enum.CoreGuiType.Backpack) then
				return
			end
			if tool.ClassName == "HopperBin" then
				if c.bin and c.bin.bin == tool then
					host.bins.off(c)
				else
					h:UnequipTools()
					host.bins.on(c, tool)
				end
				return
			end
			host.bins.off(c)
			if tool.Parent == character then
				h:UnequipTools()
			else
				h:EquipTool(tool)
			end
		end)
	end
	-- The tools of a client's player in the order of their slots.
	function host.hotbar(me)
		local c = clients[host.original(me)]
		if not c or not c.hotbar then
			return {}
		end
		c.syncHotbar()
		return c.hotbar
	end
	-- The HopperBin that a client's backpack has on.
	function host.binOn(me)
		local c = clients[host.original(me)]
		return c and c.bin and c.bin.bin
	end
	function host.clientRuns(player)
		local c = clients[player]
		return c ~= nil and c.started ~= nil and not c.gone
	end
	-- What Roblox's own interface binds, which scripts see among the bound actions. The
	-- keys go on to them.
	local CORE_ACTIONS = {
		{ "EnableKeyboardUINavigation", Enum.KeyCode.BackSlash },
		{ "ScrollSelectedElement", Enum.KeyCode.PageUp, Enum.KeyCode.PageDown, Enum.KeyCode.Home, Enum.KeyCode.End },
		{ "RBXHotbarEquip", Enum.KeyCode.ButtonL1, Enum.KeyCode.ButtonR1 },
	}
	local function coreActions(c, list)
		c.coreActions = c.coreActions or {}
		local actions = c.game:GetService("ContextActionService")
		for _, bind in list do
			if not c.coreActions[bind[1]] then
				c.coreActions[bind[1]] = true
				actions:BindActionAtPriority(bind[1], function()
					return Enum.ContextActionResult.Pass
				end, false, Enum.ContextActionPriority.Medium.Value, table.unpack(bind, 2))
			end
		end
	end
	function host.lastCoreActions(c)
		coreActions(c, { { "EmotesMenuToggleAction", Enum.KeyCode.Period } })
	end
	function host.launchClient(player)
		host.defaultPlayerScripts()
		local fresh = clients[player] == nil
		local c = ensureClient(player)
		if fresh then
			c.loaded = false
		end
		c.started = {}
		local p = c.forward[player]
		local scripts = Instance.new("PlayerScripts")
		scripts.Parent = p
		host.copyPlayerScripts(c.game:GetService("StarterPlayer"):FindFirstChild("StarterPlayerScripts"), scripts)
		-- The default controls and camera, only when the game supplies no PlayerModule
		-- (or, for the camera, CameraScript) of its own.
		local module = scripts:FindFirstChild("PlayerModule")
		if host.defaultScript(module) then
			if not c.controlling then
				c.controlling = true
				host.defaultControls(c)
			end
			c.controls = module.ControlModule
			coreActions(c, CORE_ACTIONS)
			if not c.followsCamera and not scripts:FindFirstChild("CameraScript") then
				c.followsCamera = true
				host.followCamera(c)
			end
		else
			coreActions(c, CORE_ACTIONS)
		end
		if not c.followsCamera then
			host.lastCoreActions(c)
		end
		if not c.hotbar then
			c.hotbar = true
			host.defaultBackpack(c)
		end
		local world = c.game:GetService("Workspace")
		local camera = world:FindFirstChildOfClass("Camera") or Instance.new("Camera")
		camera.Parent = world
		world.CurrentCamera = camera
		startCopies(c)
		-- PersistentLoaded follows loading, on the server and on the player's client, and
		-- with StreamingEnabled the persistent models, which come after the rest.
		if regions.active() then
			c.announce = true
			host.phases.mail = true
			return
		end
		task.defer(function()
			if player.Parent == players and clients[player] == c then
				host.event(game:GetService("Workspace"), "PersistentLoaded"):fire(player)
				local copy = c.forward[player]
				if copy then
					host.event(c.game:GetService("Workspace"), "PersistentLoaded"):fire(copy)
				end
			end
		end)
	end
	-- Keep property writes incremental. A respawn needs the full character
	-- remapping pass. Ordinary world edits only touch their changed subtrees.
	local function forget(c, copy)
		local function clear(item)
			local original = c.reverse[item]
			if original then
				c.reverse[item], c.forward[original] = nil, nil
				host.copies[item] = nil
				c.attributes[original], c.values[original], c.under[original] = nil, nil, nil
			end
		end
		for _, child in copy:GetDescendants() do
			clear(child)
		end
		clear(copy)
		host.replicating = true
		copy.Parent = nil
		host.replicating = nil
	end
	local function move(c, obj)
		local dest = c.forward[obj.Parent]
		local copy = c.forward[obj]
		if not dest or hidden(c, obj) then
			if copy then
				forget(c, copy)
			end
			return false
		end
		if copy then
			c.under[obj] = obj.Parent
			if not host.isDestroyed(copy) then
				copy.Parent = dest
			end
			return false
		end
		copy = host.cloneWhole(obj)
		host.sendFrames(copy)
		mirror(c, obj, copy)
		copy.Parent = dest
		syncNode(c, obj, copy, {})
		return obj:IsA("BaseScript") or obj:FindFirstChildWhichIsA("BaseScript", true) ~= nil
	end
	-- The main focus of a client's streaming, and the others.
	local function foci(c)
		local p, extras = c.player, {}
		local focus = p.ReplicationFocus
		local character = p.Character
		local primary = character and (character.PrimaryPart or character:FindFirstChild("HumanoidRootPart"))
		for _, part in (headless.replicationFoci or {})[p] or {} do
			if part.Parent then
				table.insert(extras, part.Position)
			end
		end
		if focus and focus:IsA("BasePart") then
			return focus.Position, extras
		elseif primary and primary:IsDescendantOf(serverWorkspace) then
			return primary.Position, extras
		end
		return nil, extras
	end
	-- The distance from a point to the nearest point of a part's box.
	local function gap(part, at)
		local half = part.Size / 2
		local p = part.CFrame:PointToObjectSpace(at)
		return (p - p:Max(-half):Min(half)).Magnitude
	end
	local function nearest(parts, at)
		local best = math.huge
		for _, part in parts do
			best = math.min(best, gap(part, at))
		end
		return best
	end
	-- headless.streamingRate: the parts a second each client streams in, or nil to
	-- stream at once. Roblox does not document how fast content streams.
	local function rate()
		local r = tonumber(headless.streamingRate)
		return if r and r > 0 then r else nil
	end
	-- Streaming integrity. MinimumRadiusPause pauses while a unit within
	-- StreamingMinRadius of the player's focus has not streamed in, and
	-- PauseOutsideLoadedArea while one with a part touching the focus's bounding box,
	-- such as the floor under a character, has not. Default is "subject to change" in Roblox's docs and acts as Disabled. A
	-- pause sets Player.GameplayPaused, on the server and the player's client, and
	-- holds the player's character still: in either mode when the character is the
	-- focus, and always for MinimumRadiusPause, which pauses all of the client's
	-- simulation.
	host.gameplayPaused = {}
	local function boxOf(c)
		local p = c.player
		local focus = p.ReplicationFocus
		if focus and focus:IsA("BasePart") then
			return focus.CFrame, focus.Size, false
		end
		local character = p.Character
		local primary = character and (character.PrimaryPart or character:FindFirstChild("HumanoidRootPart"))
		if primary and character:IsDescendantOf(serverWorkspace) then
			local cf, size = character:GetBoundingBox()
			return cf, size, true
		end
		return nil
	end
	-- Whether two boxes overlap or touch, by their world-aligned bounds.
	local function bounds(cf, size)
		local r, u, l = cf.RightVector * size.X / 2, cf.UpVector * size.Y / 2, cf.LookVector * size.Z / 2
		local extent = Vector3.new(
			math.abs(r.X) + math.abs(u.X) + math.abs(l.X),
			math.abs(r.Y) + math.abs(u.Y) + math.abs(l.Y),
			math.abs(r.Z) + math.abs(u.Z) + math.abs(l.Z)
		)
		return cf.Position - extent, cf.Position + extent
	end
	-- Within 0.05 studs, as a standing character's feet are just above the floor.
	local function touching(part, lo, hi)
		local a, b = bounds(part.CFrame, part.Size)
		local eps = 0.05
		return a.X <= hi.X + eps
			and b.X >= lo.X - eps
			and a.Y <= hi.Y + eps
			and b.Y >= lo.Y - eps
			and a.Z <= hi.Z + eps
			and b.Z >= lo.Z - eps
	end
	local function setPaused(c, paused, hold)
		local p = c.player
		local was = host.gameplayPaused[p]
		host.gameplayPaused[p] = if paused then { hold = hold } else nil
		if (was ~= nil) == paused then
			return
		end
		for _, obj in { p, c.forward[p] } do
			if obj then
				host.event(obj, "GameplayPaused"):fire()
				host.event(obj, "Changed"):fire("GameplayPaused")
			end
		end
	end
	local function integrity(c)
		local mode = serverWorkspace.StreamingIntegrityMode
		local cf, size, isCharacter = boxOf(c)
		local paused = false
		if cf and next(c.pending) then
			if mode == Enum.StreamingIntegrityMode.MinimumRadiusPause then
				local radius, at = serverWorkspace.StreamingMinRadius, cf.Position
				for _, parts in c.pending do
					if nearest(parts, at) <= radius then
						paused = true
						break
					end
				end
			elseif mode == Enum.StreamingIntegrityMode.PauseOutsideLoadedArea then
				local lo, hi = bounds(cf, size)
				for _, parts in c.pending do
					for _, part in parts do
						if touching(part, lo, hi) then
							paused = true
							break
						end
					end
					if paused then
						break
					end
				end
			end
		end
		setPaused(c, paused, paused and (isCharacter or mode == Enum.StreamingIntegrityMode.MinimumRadiusPause))
	end
	-- A character held still by a pause.
	function host.heldByPause(character)
		if not next(host.gameplayPaused) then
			return false
		end
		local p = players:GetPlayerFromCharacter(character)
		local state = p and host.gameplayPaused[p]
		return state ~= nil and state.hold
	end
	-- Marks a player's client low on memory, or not, and streams it at once.
	function headless.setMemoryLow(player, low)
		assert(typeof(player) == "Instance" and player:IsA("Player"), "Expected a Player")
		headless.lowMemoryClients = headless.lowMemoryClients or {}
		headless.lowMemoryClients[player.UserId] = if low then true else nil
		local c = clients[player]
		if c then
			host.streamClient(c)
		end
	end
	function host.streamAround(player, at)
		local c = clients[player]
		if c and regions.active() then
			regions.request(c, at)
		end
	end
	-- What the server changes and says goes to the clients as one stream, in the order
	-- each thing was first done, as Studio sends it: a property's value is the one it has
	-- when the frame's stream leaves, an instance arrives without its children, which
	-- follow, and a remote's message arrives between the changes made before and after
	-- it. Both sides receive once a frame, after PreRender. Messages of an
	-- UnreliableRemoteEvent come after the rest.
	local journal, unreliables, serial = {}, {}, 0
	local changed, listed, outside, away = {}, {}, {}, false
	-- Streams on their way, each with the time it left.
	local transit = {}
	function host.journaled()
		return serial
	end
	local function note(entry)
		serial += 1
		entry.n = serial
		table.insert(journal, entry)
		host.phases.mail = true
	end
	-- To run on a client's side, or on the server's for a client.
	local function tell(c, fn, loose)
		if loose then
			table.insert(unreliables, { c = c, run = fn })
			host.phases.mail = true
		else
			note({ c = c, run = fn })
		end
	end
	host.tell = tell
	-- Does to every client's copy of one of the server's instances what was done to it, in
	-- turn with what else the server sends.
	function host.echo(obj, fn)
		if clientOf(obj) then
			return
		end
		for _, c in clients do
			tell(c, function()
				local copy = c.forward[obj]
				if copy then
					host.onCopy(copy, function()
						fn(copy)
					end)
				end
			end)
		end
	end
	local function report(c, fn, loose)
		table.insert(if loose then c.outLoose else c.out, fn)
		host.phases.mail = true
	end
	-- Does to the server's instance what a client did to its copy, and to those of the
	-- other clients.
	function host.relay(copy, fn)
		local c = clientOf(copy)
		local obj = c and c.reverse[copy]
		if not obj then
			return
		end
		report(c, function()
			if host.isDestroyed(obj) then
				return
			end
			fn(obj)
			for _, other in clients do
				if other ~= c then
					tell(other, function()
						local theirs = other.forward[obj]
						if theirs then
							host.onCopy(theirs, function()
								fn(theirs)
							end)
						end
					end)
				end
			end
		end)
	end
	-- Runs fn and keeps what it does off the stream, until the function returned.
	function host.aside(fn)
		local before = journal
		journal = {}
		fn()
		local held = journal
		journal = before
		return function()
			table.move(held, 1, #held, #journal + 1, journal)
		end
	end
	-- Whether a client has it, or is about to.
	local function public(obj)
		if listed[obj] then
			return true
		end
		for _, c in clients do
			if c.forward[obj] or c.far[obj] then
				return true
			end
		end
		return false
	end
	-- What only moves still sends what changes on it.
	local function place(obj, parent, new)
		listed[obj] = if new or listed[obj] == "whole" then "whole" else "moved"
		local by = host.movedBy
		note({ obj = obj, parent = parent, place = true, by = if by and by.tool == obj then by.player else nil })
	end
	local function streams(obj)
		return obj:IsA("BasePart") or obj:FindFirstChildWhichIsA("BasePart", true) ~= nil
	end
	local function parented(obj)
		local parent = obj.Parent
		if parent and public(parent) then
			local new = outside[obj] or not public(obj)
			outside[obj] = nil
			place(obj, parent, new)
			if new then
				for _, item in obj:GetDescendants() do
					outside[item] = nil
					place(item, item.Parent, true)
				end
			end
		elseif parent and regions.active() and streams(obj) and obj:IsDescendantOf(serverWorkspace) then
			-- What it went into streams in with it.
			return
		elseif public(obj) then
			outside[obj], away = true, true
			listed[obj] = nil
			note({ obj = obj, place = true })
		end
	end
	-- Client copies of what is new, made whole so that they keep what the simulator
	-- knows of them, and then taken apart.
	local function copyNew(c, entry, made)
		local obj = entry.obj
		if made[obj] or c.forward[obj] or c.past[obj] or not entry.parent or hidden(c, obj) then
			return
		end
		local ok, clone = pcall(host.cloneWhole, obj)
		if not ok or not clone then
			return
		end
		host.sendFrames(clone)
		local function apart(original, copy)
			made[original] = copy
			local children, copies = original:GetChildren(), copy:GetChildren()
			for i, child in children do
				local other = copies[i]
				if other then
					apart(child, other)
					host.rawSet(other, "Parent", nil)
				end
			end
		end
		apart(obj, clone)
	end
	-- A copy that comes back gets the server's state again. What the client put in it stays.
	local function refresh(c, obj, copy)
		host.replicating = true
		if copy.Name ~= obj.Name then
			copy.Name = obj.Name
		end
		-- A part's Velocity is its AssemblyLinearVelocity.
		local same = if obj:IsA("BasePart") then "Velocity" else nil
		for _, key in host.writableProperties(obj.ClassName) do
			if key ~= "Parent" and key ~= same and not OWN[key] then
				pcall(function()
					local v = obj[key]
					if typeof(v) == "Instance" then
						pointAt(c, copy, key, v)
					else
						v = if typeof(v) == "CFrame" then host.sentFrame(v) else v
						if copy[key] ~= v then
							copy[key] = v
						end
					end
				end)
			end
		end
		if obj.ClassName == "ViewportFrame" then
			host.sameView(obj, copy)
		end
		local attributes = obj:GetAttributes()
		for key in copy:GetAttributes() do
			if attributes[key] == nil then
				copy:SetAttribute(key, nil)
			end
		end
		for key, v in attributes do
			pcall(copy.SetAttribute, copy, key, host.clientHandle(v, c.copyOf))
		end
		for _, tag in copy:GetTags() do
			if not obj:HasTag(tag) then
				copy:RemoveTag(tag)
			end
		end
		for _, tag in obj:GetTags() do
			copy:AddTag(tag)
		end
		for _, child in copy:GetChildren() do
			local original = c.was[child] or c.reverse[child]
			if original and original.Parent ~= obj then
				host.rawSet(child, "Parent", nil)
			end
		end
		host.replicating = nil
	end
	-- It leaves the client's tree, its descendants with it.
	local function leave(c, obj, copy, gone)
		local list = copy:GetDescendants()
		table.insert(list, copy)
		for _, item in list do
			local original = c.reverse[item]
			if original then
				c.reverse[item], c.forward[original] = nil, nil
				host.copies[item] = nil
				c.attributes[original], c.values[original], c.under[original] = nil, nil, nil
				c.streamed[original], c.carried[original] = nil, nil
				host.keep(c.past, original, item)
				c.was[item] = original
			end
		end
		host.replicating = true
		if gone and not host.isDestroyed(copy) then
			-- What the client's scripts put in it is not destroyed with it.
			host.told = c.was
			pcall(copy.Destroy, copy)
			host.told = nil
		elseif not gone then
			copy.Parent = nil
		end
		host.replicating = nil
	end
	-- Returns whether a script may have come.
	local function arrive(c, entry)
		local obj, parent = entry.obj, entry.parent
		local copy, dest = c.forward[obj], parent and c.forward[parent]
		if not dest or (hidden(c, obj) and obj.Parent) then
			if copy and not (parent and c.streamed[obj] and obj:IsDescendantOf(serverWorkspace)) then
				leave(c, obj, copy, entry.gone)
			elseif copy then
				-- What it went into streams in with it.
				return false
			elseif entry.gone and c.far[obj] then
				-- It streamed out before the server destroyed it.
				c.far[obj] = nil
				host.told = c.was
				pcall(c.past[obj].Destroy, c.past[obj])
				host.told = nil
			end
			return false
		end
		if copy then
			c.under[obj] = parent
			-- The client that moved its own tool has it there, or further on, already.
			if not host.isDestroyed(copy) and copy.Parent ~= dest and entry.by ~= c.player then
				host.placed = copy
				copy.Parent = dest
				host.placed = nil
			end
			return false
		end
		local old = c.past[obj]
		copy = old or (entry.made and entry.made[c])
		if not copy then
			return false
		end
		c.forward[obj], c.reverse[copy], c.under[obj] = copy, obj, parent
		host.copies[copy], host.holders[copy] = obj, c
		c.far[obj] = nil
		if old then
			host.keep(c.past, obj, nil)
			c.was[copy] = nil
		end
		refsOut(c, obj, copy)
		c.attributes[obj] = obj:GetAttributes()
		if obj:IsA("ValueBase") and obj.ClassName ~= "ObjectValue" then
			c.values[obj] = obj.Value
		end
		if old then
			refresh(c, obj, copy)
		else
			for key, value in c.attributes[obj] do
				local own = host.clientHandle(value, c.copyOf)
				if own ~= value then
					host.holdHandle(copy, key, own)
				end
			end
		end
		if not host.isDestroyed(copy) and not entry.apart then
			host.arriving = true
			copy.Parent = dest
			host.arriving = nil
		end
		refsIn(c, obj, copy)
		return obj:IsA("BaseScript")
	end
	-- What streams in. A part comes alone and what is in it follows, but an Atomic model,
	-- and with the Improved ModelStreamingBehavior anything, comes whole. Returns whether
	-- a script may have come.
	local function bring(c, obj, made, whole, inside)
		if hidden(c, obj) then
			return false
		end
		local parent, copy = obj.Parent, c.forward[obj]
		local dest = c.forward[parent]
		if not dest then
			return false
		elseif copy then
			if inside then
				-- It moves over once what it is in has arrived.
				table.insert(inside, { copy = copy, dest = dest })
			elseif copy.Parent ~= dest and copy:IsDescendantOf(c.game) then
				host.placed = copy
				copy.Parent = dest
				host.placed = nil
			end
			return false
		end
		whole = whole or regions.isAtomic(obj)
		local entry = { obj = obj, parent = parent, made = made, apart = whole and not inside }
		local movers = if whole then inside or {} else nil
		copyNew(c, entry, made[c])
		entry.made = { [c] = made[c][obj] }
		local old = c.past[obj]
		if old and not whole then
			for _, child in old:GetChildren() do
				if c.was[child] then
					host.rawSet(child, "Parent", nil)
				end
			end
		end
		local scripts = arrive(c, entry)
		-- A model it is the PrimaryPart of has it back.
		if old and obj:IsA("BasePart") then
			local model = parent
			while model ~= serverWorkspace do
				if model:IsA("Model") and model.PrimaryPart == obj and c.forward[model] then
					pointAt(c, c.forward[model], "PrimaryPart", obj)
				end
				model = model.Parent
			end
		end
		for _, child in obj:GetChildren() do
			scripts = bring(c, child, made, whole, movers) or scripts
		end
		copy = c.forward[obj]
		if entry.apart and copy and not host.isDestroyed(copy) then
			copy.Parent = dest
			for _, m in movers do
				if m.copy.Parent ~= m.dest and m.copy:IsDescendantOf(c.game) then
					host.placed = m.copy
					m.copy.Parent = m.dest
					host.placed = nil
				end
			end
		end
		return scripts
	end
	local function streamIn(c, list)
		local whole = improved()
		local here = {}
		for _, obj in list do
			if obj:IsDescendantOf(serverWorkspace) then
				table.insert(here, obj)
				c.streamed[obj] = true
				c.carried[obj] = nil
				local above = obj.Parent
				while above ~= serverWorkspace do
					if above:IsA("BasePart") then
						if not regions.wanted(c, above) then
							c.carried[above] = true
						end
						c.streamed[above] = true
					elseif above:IsA("Model") then
						c.streamed[above] = true
					end
					above = above.Parent
				end
			end
		end
		local made, scripts = { [c] = {} }, false
		for _, obj in here do
			local top, above = obj, obj.Parent
			while above ~= serverWorkspace do
				if not c.forward[above] then
					top = above
				end
				above = above.Parent
			end
			local carries = top:IsA("BasePart") and not regions.wanted(c, top)
			scripts = bring(c, top, made, whole and not carries) or scripts
		end
		return scripts
	end
	-- What streams out, unless a script of the client's took it from the world. A model
	-- goes after its parts.
	local function holdsPart(c, obj)
		for _, d in obj:GetDescendants() do
			if c.streamed[d] and c.forward[d] and (d:IsA("BasePart") or (regions.owned(d) and regions.wanted(c, d))) then
				return true
			end
		end
		return false
	end
	-- What only held a part that went elsewhere stays until regions next change.
	local function streamOut(c, list, turned)
		local theirWorld = c.game:GetService("Workspace")
		local function away(obj, copy)
			local all = copy:GetDescendants()
			table.insert(all, copy)
			for _, item in all do
				if c.reverse[item] then
					c.far[c.reverse[item]] = true
				end
			end
			leave(c, obj, copy)
		end
		for _, obj in list do
			local copy = c.forward[obj]
			local above = obj.Parent
			if not copy then
				c.streamed[obj] = nil
			elseif obj:IsA("BasePart") and holdsPart(c, obj) then
				c.carried[obj] = true
				continue
			elseif copy:IsDescendantOf(theirWorld) then
				away(obj, copy)
			end
			while above and above ~= serverWorkspace do
				local over = above.Parent
				copy = c.forward[above]
				local goes = if above:IsA("BasePart")
					then c.carried[above] and (turned or not obj:IsDescendantOf(above))
					else above:IsA("Model") and c.streamed[above] and improved() and not regions.outermost(above)
				if goes and copy and not holdsPart(c, above) then
					away(above, copy)
				end
				above = over
			end
		end
	end
	-- A client's share of the frame: what to do on its side, or nil. With
	-- headless.streamingRate, what comes nearest comes first, that many parts a second.
	local function flow(c)
		if not regions.active() then
			if c.flowed then
				c.flowed = nil
				regions.forget(c)
				table.clear(c.waiting)
				table.clear(c.pending)
				table.clear(c.streamed)
				table.clear(c.carried)
				setPaused(c, false)
				return function()
					return streamIn(c, serverWorkspace:GetDescendants())
				end
			end
			return nil
		end
		local first = not c.flowed
		if first then
			c.flowed = true
			for obj in c.forward do
				if
					(obj:IsA("BasePart") or obj:IsA("Model"))
					and obj.ClassName ~= "Terrain"
					and obj ~= serverWorkspace
					and obj:IsDescendantOf(serverWorkspace)
				then
					c.streamed[obj] = true
				end
			end
		end
		local main, extras = foci(c)
		local low = (headless.lowMemoryClients or {})[c.player.UserId] == true
		local ins, outs, shifted, turned = regions.plan(c, main, extras, low, function(o)
			local above = o.Parent
			while above and above ~= serverWorkspace do
				if not c.forward[above] then
					return true
				end
				above = above.Parent
			end
			return false
		end)
		if shifted then
			-- What a part it held has moved out of.
			for obj in c.carried do
				if not regions.wanted(c, obj) and not holdsPart(c, obj) then
					c.carried[obj] = nil
					if c.forward[obj] then
						table.insert(outs, obj)
					end
				end
			end
		end
		if first then
			-- What it already had and is not to have.
			local held = {}
			for obj in c.streamed do
				if obj:IsA("BasePart") and not regions.wanted(c, obj) and not ofCharacter(obj) then
					table.insert(held, obj)
				end
			end
			if serverWorkspace.StreamOutBehavior == Enum.StreamOutBehavior.Opportunistic then
				table.move(held, 1, #held, #outs + 1, outs)
			end
		end
		local r = rate()
		if r or #c.waiting > 0 then
			for _, obj in ins do
				table.insert(c.waiting, obj)
			end
			ins = {}
			local now, due = host.clock(), {}
			c.budget = if r then math.min((c.budget or 0) + (now - (c.budgetAt or now)) * r, r) else math.huge
			c.budgetAt = now
			local units = {}
			for i, obj in c.waiting do
				if regions.wanted(c, obj) and obj:IsDescendantOf(serverWorkspace) then
					local unit = regions.outermost(obj) or obj
					local d = units[unit]
					if not d then
						d = { i = i, objs = {}, parts = {}, gap = math.huge }
						units[unit] = d
						table.insert(due, d)
					end
					table.insert(d.objs, obj)
					if obj:IsA("BasePart") then
						table.insert(d.parts, obj)
						d.gap = math.min(d.gap, if main then gap(obj, main) else 0)
					end
				end
			end
			table.sort(due, function(a, b)
				return if a.gap == b.gap then a.i < b.i else a.gap < b.gap
			end)
			table.clear(c.waiting)
			table.clear(c.pending)
			local blocked = false
			for _, d in due do
				-- One larger than a second's budget streams once the budget is full.
				local cost = math.max(1, #d.parts)
				if blocked or c.budget < math.min(cost, r or cost) then
					blocked = true
					table.move(d.objs, 1, #d.objs, #c.waiting + 1, c.waiting)
					c.pending[d.objs[1]] = d.parts
				else
					c.budget -= cost
					table.move(d.objs, 1, #d.objs, #ins + 1, ins)
				end
			end
		end
		integrity(c)
		local announce = c.announce
		if announce then
			c.announce = nil
			host.event(serverWorkspace, "PersistentLoaded"):fire(c.player)
		end
		if #ins == 0 and #outs == 0 and not announce then
			return nil
		end
		return function()
			streamOut(c, outs, turned)
			local scripts = streamIn(c, ins)
			if announce and c.forward[c.player] then
				host.event(c.game:GetService("Workspace"), "PersistentLoaded"):fire(c.forward[c.player])
			end
			return scripts
		end
	end
	-- What a client's terrain takes from the server's now, or nil: the regions that
	-- stream in and out, and what edits changed in those it has.
	local function terrain(c, changes)
		local ins, outs, held
		if regions.active() then
			c.ground.streams = true
			ins, outs, held = regions.ground(c, host.terrainKeys(c))
		elseif c.ground.streams then
			c.ground.streams = nil
			ins = host.terrainKeys(c)[1]
		end
		if not (changes or ins or outs) then
			return nil
		end
		local cut = ins and host.cutTerrain(ins)
		return function()
			host.layTerrain(c, changes, held, cut, outs)
		end
	end
	-- Streams a client at once, for a test's own helpers.
	function host.streamClient(c)
		local run = flow(c)
		if run and run() and c.started then
			startCopies(c)
		end
		local lay = terrain(c, nil)
		if lay then
			lay()
			host.settleTerrain()
		end
	end
	local function assign(c, obj, k, v)
		local copy = c.forward[obj]
		if not copy then
			return
		end
		if k:sub(1, 1) == "#" then
			local tag = k:sub(2)
			if v then
				copy:AddTag(tag)
			else
				copy:RemoveTag(tag)
			end
		elseif k:sub(1, 1) == "@" then
			local attr = k:sub(2)
			copy:SetAttribute(attr, host.clientHandle(v, c.copyOf))
			if c.attributes[obj] then
				c.attributes[obj][attr] = v
			end
		elseif k == "Character" and obj.ClassName == "Player" then
			assume(c, obj, v)
		elseif typeof(v) == "Instance" then
			pointAt(c, copy, k, v)
		elseif copy[k] ~= v then
			if host.leads(copy, k) then
				-- The client placed it since, and moves it.
				return
			end
			host.replicating = true
			copy[k] = v
			host.replicating = nil
		elseif host.copies[copy] then
			host.replicating = true
			host.overridden(copy, k)
			host.replicating = nil
		end
	end
	-- Whether a client simulates a part itself and has put it elsewhere: how it moves on
	-- the server then tells the client nothing.
	local function holds(c, obj)
		local copy = c.forward[obj]
		return copy ~= nil and host.keeps(copy, "CFrame") and host.owned(copy) ~= nil
	end
	-- A client simulates what is its player's, so it sees that move with the step and
	-- not when the server's word of it comes.
	function host.movedOwn(parts, root)
		root = root or host.assembly(parts[1])
		local player = host.ownerOf(root, root)
		local c = player and clients[player]
		if not c or c.gone then
			return
		end
		c.led = c.led or host.byObject()
		local top = c.forward[root]
		if top and host.keeps(top, "CFrame") then
			return
		end
		local from, own = top and top.CFrame, nil
		host.replicating = true
		for _, p in parts do
			local copy = c.forward[p]
			if copy and not host.keeps(copy, "CFrame") then
				copy.CFrame = host.sentFrame(p.CFrame)
				c.led[p] = serial
			elseif copy and from then
				own = own or {}
				table.insert(own, { p, copy, from:ToObjectSpace(copy.CFrame) })
			end
		end
		-- What the client's scripts placed with the root goes along with it, in the pose
		-- they gave it: that of the server when they moved the whole.
		for _, it in own or {} do
			local p, copy, pose = it[1], it[2], it[3]
			local theirs = root.CFrame:ToObjectSpace(p.CFrame)
			if (theirs.Position - pose.Position).Magnitude < 0.01 and theirs.LookVector:Dot(pose.LookVector) > 0.9999 and theirs.UpVector:Dot(pose.UpVector) > 0.9999 then
				copy.CFrame = host.sentFrame(p.CFrame)
				host.overridden(copy, "CFrame")
				c.led[p] = serial
			else
				host.replicating = nil
				host.place(copy, top.CFrame * pose, true)
				host.replicating = true
			end
		end
		host.replicating = nil
	end
	-- A humanoid's copy on the client that simulates it, or nil when the server does.
	function host.driverCopy(h, root)
		if next(clients) == nil then
			return nil
		end
		root = host.assembly(root)
		local player = not host.isGrounded(root) and host.ownerOf(root, root)
		local c = player and clients[player]
		return if c and not c.gone then c.forward[h] else nil
	end
	-- The frame's stream leaves, with the values things have now.
	local function depart()
		local flows = {}
		for _, c in clients do
			local run = flow(c)
			if run then
				table.insert(flows, { c = c, run = run, flow = true, n = serial + 1 })
			end
		end
		local changes, grounds = host.terrainChanges(), {}
		for _, c in clients do
			local lay = terrain(c, changes)
			if lay then
				table.insert(grounds, { c = c, run = lay })
			end
		end
		if #journal == 0 and #unreliables == 0 and #flows == 0 and #grounds == 0 then
			return
		end
		local batch, loose, left = journal, unreliables, away
		journal, unreliables = {}, {}
		changed, listed, outside, away = {}, {}, {}, false
		local still = {}
		local function within(obj)
			if still[obj] == nil then
				still[obj] = obj:IsDescendantOf(game)
			end
			return still[obj]
		end
		local made, bytes = {}, {}
		for _, c in clients do
			made[c] = {}
		end
		for _, entry in batch do
			local obj, k = entry.obj, entry.key
			if entry.place then
				entry.gone = not entry.parent and host.isDestroyed(obj)
				entry.made = {}
				for _, c in clients do
					copyNew(c, entry, made[c])
					entry.made[c] = made[c][obj]
				end
			elseif k and (not left or within(obj)) then
				local ok, v = pcall(function()
					if k:sub(1, 1) == "#" then
						return obj:HasTag(k:sub(2))
					elseif k:sub(1, 1) == "@" then
						return obj:GetAttribute(k:sub(2))
					end
					return obj[k]
				end)
				if ok and typeof(v) == "CFrame" and k:sub(1, 1) ~= "@" then
					v = host.sentFrame(v)
				end
				entry.sent, entry.value = true, if ok then v else nil
				bytes[obj] = bytes[obj] or {}
				bytes[obj][k] = entry.value
			end
		end
		if host.meterValues then
			for _, c in clients do
				host.meterValues(c, bytes)
			end
		end
		-- What streams in and out does after the rest.
		table.move(flows, 1, #flows, #batch + 1, batch)
		table.move(grounds, 1, #grounds, #batch + 1, batch)
		table.insert(transit, { sent = host.clock(), batch = batch, loose = loose })
	end
	local function land(load)
		local rescan = {}
		for _, entry in load.batch do
			if entry.run then
				if not entry.c.gone then
					local scripts = entry.run()
					if entry.flow and scripts then
						rescan[entry.c] = true
					end
				end
				continue
			end
			for _, c in clients do
				if entry.n <= c.from then
					continue
				elseif entry.place then
					rescan[c] = arrive(c, entry) or rescan[c]
				elseif entry.sent and not (entry.stepped and holds(c, entry.obj)) and not (entry.key == "CFrame" and c.led and entry.n <= (c.led[entry.obj] or 0)) and not (entry.key == "Jump" and entry.value == false and c.forward[entry.obj] and host.drives(c.forward[entry.obj])) then
					assign(c, entry.obj, entry.key, entry.value)
					rescan[c] = rescan[c] or entry.key == "Disabled"
				end
			end
		end
		for _, item in load.loose do
			if not item.c.gone then
				item.run()
			end
		end
		for _, c in clients do
			watch(c)
			if rescan[c] and c.started then
				startCopies(c)
			end
		end
	end
	-- Whether a message waits to leave.
	function host.messages()
		if #unreliables > 0 then
			return true
		end
		for _, entry in journal do
			if entry.run then
				return true
			end
		end
		for _, c in clients do
			if #c.out > 0 or #c.outLoose > 0 then
				return true
			end
		end
		return false
	end
	-- Both sides take what has come. Runs once a frame.
	local receiving = false
	function host.receive()
		if receiving then
			return
		end
		receiving = true
		depart()
		for _, c in clients do
			if #c.out > 0 or #c.outLoose > 0 then
				table.insert(transit, { sent = host.clock(), c = c, list = c.out, loose = c.outLoose })
				c.out, c.outLoose = {}, {}
			end
		end
		while transit[1] and transit[1].sent + latency() <= host.clock() + 1e-6 do
			local load = table.remove(transit, 1)
			if load.batch then
				land(load)
			elseif not load.c.gone then
				for _, list in { load.list, load.loose } do
					for _, fn in list do
						fn()
					end
				end
			end
		end
		receiving = false
		local more = host.terrainNews == true or #journal > 0 or #unreliables > 0 or #transit > 0
		more = more or (next(clients) ~= nil and regions.active())
		for _, c in clients do
			more = more or #c.out > 0 or #c.outLoose > 0
		end
		host.phases.mail = more
	end
	host.phases.receive = function()
		task.spawn(host.receive)
	end
	function host.autoSync(heartbeat)
		if host.replicate then
			return
		end
		-- `stepped` tells a move the simulation made from one a script made.
		-- Whether anyone would hear of a change to an object that stays where it is.
		function host.sentOn(obj, k)
			return regions.on and regions.minds(k) or next(clients) ~= nil and public(obj)
		end
		host.replicate = function(obj, k, stepped)
			if regions.on and not host.holders[obj] and regions.active() then
				regions.wake(obj, k)
				host.phases.mail = true
			end
			if OWN[k] or k == "TimePosition" and obj.ClassName == "Sound" or not next(clients) then
				return
			elseif k == "Parent" then
				parented(obj)
				return
			end
			local keys = changed[obj]
			if keys and keys[k] then
				keys[k].stepped = keys[k].stepped and stepped
				return
			elseif listed[obj] == "whole" then
				return
			end
			-- A callback stays where it was set.
			if not public(obj) or host.isCallback[k] then
				return
			end
			if not keys then
				keys = {}
				changed[obj] = keys
			end
			keys[k] = { obj = obj, key = k, stepped = stepped }
			note(keys[k])
		end
	end
	-- The other side's instances for what a message carries, those that left its tree too.
	local function theirs(c)
		c.toClient = c.toClient or setmetatable({}, { __index = function(_, o)
			return c.forward[o] or c.past[o]
		end })
		c.toServer = c.toServer or setmetatable({}, { __index = function(_, o)
			return c.reverse[o] or c.was[o]
		end })
		return c.toClient, c.toServer
	end

	-- A server can send a newly parented instance in the same turn. Map the
	-- nearest new public subtree before translating the payload. Never copy
	-- a private service or another player's GUI.
	function clientArgs(c, ...)
		local function prepare(value)
			if typeof(value) == "Instance" then
				if c.forward[value] then
					return
				end
				local root = value
				while root.Parent and not c.forward[root.Parent] do
					if root == game or hidden(c, root) then
						return
					end
					root = root.Parent
				end
				if root.Parent and not hidden(c, root) then
					move(c, root)
				end
			end
		end
		local seen = {}
		local function visit(v)
			if host.typeName(v) == "table" then
				if seen[v] then
					error("tables cannot be cyclic", 0)
				end
				seen[v] = true
				for _, item in next, v do
					visit(item)
				end
				seen[v] = nil
			elseif typeof(v) == "Instance" then
				prepare(v)
			end
		end
		for i = 1, select("#", ...) do
			visit(select(i, ...))
		end
		return remoteArgs(c.forward, ...)
	end
	-- Each side can only listen on its own end. A remote outside the game has no side yet.
	local function onlyOn(side, verb)
		return function(remote, name)
			local dm = remote:FindFirstAncestorOfClass("DataModel")
			if dm and (dm == game) ~= (side == "server") then
				error(`{name} can only be {verb} on the {side}`, 0)
			end
		end
	end
	eventProperty("RemoteEvent", "OnServerEvent", queueLimit, host.copyArgs, onlyOn("server", "used"))
	eventProperty("RemoteEvent", "OnClientEvent", queueLimit, host.copyArgs, onlyOn("client", "used"))
	callbackProperty("RemoteFunction", "OnServerInvoke", onlyOn("server", "implemented"))
	callbackProperty("RemoteFunction", "OnClientInvoke", onlyOn("client", "implemented"))

	-- An UnreliableRemoteEvent has the same API, but Roblox drops a message whose
	-- payload is over 1000 bytes, one lost in transit (headless.unreliableLoss,
	-- from 0 to 1, on a seeded stream), one past the client's rate limit, and
	-- one that finds nothing connected, which it never queues. Each drop is
	-- appended to headless.droppedMessages as {remote, player, reason}.
	eventProperty("UnreliableRemoteEvent", "OnServerEvent", 0, host.copyArgs, onlyOn("server", "used"))
	eventProperty("UnreliableRemoteEvent", "OnClientEvent", 0, host.copyArgs, onlyOn("client", "used"))
	headless.droppedMessages = {}
	local LIMIT = 1000
	-- An estimate of Roblox's encoding: a type byte per value, 8 bytes a number,
	-- a string's bytes and length, a buffer's bytes, the components of a datatype
	-- and every key of a table. Roblox does not document its encoding.
	local SIZES = {
		boolean = 1,
		number = 8,
		Instance = 4,
		EnumItem = 4,
		Vector2 = 8,
		Vector3 = 12,
		Vector2int16 = 4,
		Vector3int16 = 6,
		Color3 = 12,
		UDim = 8,
		UDim2 = 16,
		CFrame = 48,
		BrickColor = 4,
		NumberRange = 8,
		Rect = 16,
		Ray = 24,
		DateTime = 8,
	}
	local function size(value)
		local kind = host.typeName(value)
		if kind == "nil" then
			return 1
		elseif kind == "string" then
			return 1 + #value + (if #value < 128 then 1 else 2)
		elseif kind == "buffer" then
			return 3 + buffer.len(value)
		elseif kind == "table" then
			local total = 2
			for k, v in next, value do
				total += size(k) + size(v)
			end
			return total
		end
		return 1 + (SIZES[kind] or 16)
	end
	local function payload(...)
		local total = 0
		for i = 1, select("#", ...) do
			total += size((select(i, ...)))
		end
		return total
	end
	-- Traffic for Stats: the bytes each DataModel sent and received over the last
	-- second of virtual time, by the payload estimate above, for remote messages,
	-- invocations and their results, and replicated property values.
	local traffic = {}
	local function meter(from, to, bytes)
		local now = host.clock()
		for _, side in { { from, "sent" }, { to, "received" } } do
			local t = traffic[side[1]] or { sent = {}, received = {} }
			traffic[side[1]] = t
			local list = t[side[2]]
			while list[1] and list[1][1] <= now - 1 do
				table.remove(list, 1)
			end
			table.insert(list, { now, bytes })
		end
	end
	function host.meterValues(c, values)
		local bytes = 0
		for obj, keys in values do
			if c.forward[obj] then
				for _, v in keys do
					bytes += 4 + size(v)
				end
			end
		end
		if bytes > 0 then
			meter(game, c.game, bytes)
		end
	end
	-- Kilobytes a second the DataModel sent or received ("sent" or "received").
	function host.trafficKbps(dm, kind)
		local list = traffic[dm] and traffic[dm][kind]
		local total, now = 0, host.clock()
		for _, entry in list or {} do
			if entry[1] > now - 1 then
				total += entry[2]
			end
		end
		return total / 1000
	end
	local loss = shared.Random.new(host.seed + 7919)
	local function drop(remote, player, reason)
		table.insert(headless.droppedMessages, { remote = remote, player = player, reason = reason })
	end
	-- Each client may send about 500 messages a second per remote type. A reliable
	-- message past the limit waits, in order, for the next free slot.
	local RATE = 500
	local budgets = {}
	local function budget(player, kind)
		budgets[player] = budgets[player] or {}
		local b = budgets[player][kind]
		if not b then
			b = { tokens = RATE, at = host.clock(), waiting = {} }
			budgets[player][kind] = b
		end
		local now = host.clock()
		b.tokens = math.min(RATE, b.tokens + (now - b.at) * RATE)
		b.at = now
		return b
	end
	local function unreliable(remote)
		return remote.ClassName == "UnreliableRemoteEvent"
	end
	local function receive(remote, name, player, ...)
		if unreliable(remote) then
			local event = remote[name]
			if event:active() then
				event:fire(...)
			else
				drop(remote, player, "NoListener")
			end
		else
			deliver(remote, name, ...)
		end
	end
	local function lost(remote, player, ...)
		if not unreliable(remote) then
			return false
		end
		local bytes = payload(...)
		if bytes > LIMIT then
			shared.warn(`UnreliableRemoteEvent {remote.Name} dropped a payload {bytes - LIMIT} bytes over the limit`)
			drop(remote, player, "Size")
			return true
		end
		local rate = tonumber(headless.unreliableLoss) or 0
		if rate > 0 and loss:NextNumber() < rate then
			drop(remote, player, "Lost")
			return true
		end
		return false
	end
	function headless.send(player, remote, ...)
		assert(player.Parent == players and not clientOf(remote), "Invalid sender or remote")
		if not lost(remote, player, ...) then
			later(receive, remote, "OnServerEvent", player, player, remoteArgs(nil, ...))
		end
	end
	local function remoteMethod(name, fn)
		host.method("RemoteEvent", name, fn)
		host.method("UnreliableRemoteEvent", name, fn)
	end
	-- The client a remote's method is called on, and whether the remote is in the game.
	local function sender(remote, name, side)
		local dm = remote:FindFirstAncestorOfClass("DataModel")
		if dm and (dm == game) ~= (side == "server") then
			error(`{name} can only be called from the {side}`, 0)
		end
		return byGame[dm], dm ~= nil
	end
	local fireClient
	remoteMethod("FireServer", function(self, ...)
		local c, there = sender(self, "FireServer", "client")
		-- One the server does not have, such as the client's own, reaches nobody.
		local remote = there and c.reverse[self]
		local back
		if c then
			back = select(2, theirs(c))
		end
		local args = table.pack(remoteArgs(back, ...))
		if not remote then
			return
		end
		if lost(remote, c.player, ...) then
			return
		end
		meter(c.game, game, payload(...))
		local b = budget(c.player, self.ClassName)
		args = table.pack(c.player, table.unpack(args, 1, args.n))
		if b.tokens >= 1 and #b.waiting == 0 then
			b.tokens -= 1
			report(c, function()
				receive(remote, "OnServerEvent", c.player, table.unpack(args, 1, args.n))
			end, unreliable(remote))
		elseif unreliable(remote) then
			drop(remote, c.player, "Throttled")
		else
			table.insert(b.waiting, { remote, args })
			if #b.waiting == 1 then
				task.spawn(function()
					while #b.waiting > 0 do
						task.wait(1 / RATE)
						b = budget(c.player, "RemoteEvent")
						while b.tokens >= 1 and #b.waiting > 0 do
							b.tokens -= 1
							local item = table.remove(b.waiting, 1)
							report(c, function()
								deliver(item[1], "OnServerEvent", table.unpack(item[2], 1, item[2].n))
							end)
						end
					end
				end)
			end
		end
	end)
	remoteMethod("FireClient", function(self, ...)
		if select("#", ...) == 0 then
			error("Argument 1 missing or nil", 0)
		end
		local _, there = sender(self, "FireClient", "server")
		fireClient(self, there, ...)
	end)
	function fireClient(self, there, player, ...)
		local real = typeof(player) == "Instance" and player:IsA("Player")
		if there and not real then
			error("FireClient: player argument must be a Player object", 0)
		end
		local args = table.pack(remoteArgs(nil, ...))
		if not real or player.Parent ~= players then
			return
		end
		table.insert(headless.messages, { remote = self, player = player, args = args })
		if not there then
			return
		end
		if lost(self, player, ...) then
			return
		end
		local c = clients[player]
		if c then
			meter(game, c.game, payload(...))
			tell(c, function()
				local copy = c.forward[self]
				if copy then
					receive(copy, "OnClientEvent", player, remoteArgs(theirs(c), table.unpack(args, 1, args.n)))
				elseif unreliable(self) then
					drop(self, player, "NoListener")
				end
			end, unreliable(self))
		elseif unreliable(self) then
			drop(self, player, "NoListener")
		elseif not c and not host.noClients then
			hold(player, self, args)
		end
	end
	remoteMethod("FireAllClients", function(self, ...)
		remoteArgs(nil, ...)
		local _, there = sender(self, "FireAllClients", "server")
		for _, player in players:GetPlayers() do
			fireClient(self, there, player, ...)
		end
	end)
	-- Roblox queues an invocation until a callback is assigned, with the same
	-- kind of limit as the RemoteEvent queue. Past it an invocation is dropped and never returns.
	local waiting, exhausted = {}, {}
	local function callback(remote, name)
		local fn = host.callbackOf(remote, name)
		if fn then
			return fn
		end
		waiting[remote] = waiting[remote] or {}
		local count = waiting[remote][name] or 0
		if count >= queueLimit then
			exhausted[remote] = exhausted[remote] or {}
			if not exhausted[remote][name] then
				exhausted[remote][name] = true
				shared.warn(
					"Remote function invocation queue exhausted for "
						.. remote:GetFullName()
						.. "; did you forget to implement "
						.. name
						.. "?"
				)
			end
			coroutine.yield()
		end
		waiting[remote][name] = count + 1
		local assigned = host.callbackAssigned(remote, name)
		repeat
			assigned:Wait()
			fn = host.callbackOf(remote, name)
		until fn
		waiting[remote][name] -= 1
		return fn
	end
	-- Sends a question and waits for its answer: what the callback gave, or its error.
	local function ask(send)
		local co, waiting, result = coroutine.running(), false, nil
		send(function(got)
			result = got
			if waiting then
				task.spawn(co)
			end
		end)
		if not result then
			waiting = true
			coroutine.yield()
		end
		if not result[1] then
			error(if result[2] == nil or type(result[2]) == "table" then "" else result[2], 0)
		end
		return result
	end
	host.method("RemoteFunction", "InvokeServer", function(self, ...)
		local c, there = sender(self, "InvokeServer", "client")
		local remote = there and c.reverse[self]
		remoteArgs(nil, ...)
		-- As in Roblox, nothing answers for a remote the server does not have.
		if not remote then
			coroutine.yield()
		end
		meter(c.game, game, payload(...))
		local toClient, toServer = theirs(c)
		local args = table.pack(remoteArgs(toServer, ...))
		local result = ask(function(answer)
			report(c, function()
				task.spawn(function()
					local fn = callback(remote, "OnServerInvoke")
					local got = table.pack(pcall(call, nil, fn, c.player, table.unpack(args, 1, args.n)))
					meter(game, c.game, if got[1] then payload(table.unpack(got, 2, got.n)) else 0)
					tell(c, function()
						answer(got)
					end)
				end)
			end)
		end)
		return remoteArgs(toClient, table.unpack(result, 2, result.n))
	end)
	host.method("RemoteFunction", "InvokeClient", function(self, player, ...)
		if player == nil then
			error("Argument 1 missing or nil", 0)
		end
		sender(self, "InvokeClient", "server")
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			error("Argument 1 is invalid: expected 'Player' instance type", 0)
		elseif player.Parent ~= players then
			error(`InvokeClient: player {player.Name} must be a child of game.Players`, 0)
		end
		local c = ensureClient(player)
		meter(game, c.game, payload(...))
		local toClient, toServer = theirs(c)
		local args = table.pack(remoteArgs(nil, ...))
		local result = ask(function(answer)
			tell(c, function()
				local remote = c.forward[self]
				if not remote then
					return
				end
				local given = table.pack(remoteArgs(toClient, table.unpack(args, 1, args.n)))
				task.spawn(function()
					local fn = callback(remote, "OnClientInvoke")
					local got = table.pack(pcall(call, c, fn, table.unpack(given, 1, given.n)))
					meter(c.game, game, if got[1] then payload(table.unpack(got, 2, got.n)) else 0)
					report(c, function()
						answer(got)
					end)
				end)
			end)
		end)
		return remoteArgs(toServer, table.unpack(result, 2, result.n))
	end)
end
