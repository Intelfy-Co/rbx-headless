return function(host, env, world, heartbeat, signal)
	-- Index wrappers only forward, so the thread and simulation checks look past
	-- them for the code that made the access.
	host.forwarders = { [pcall] = true }
	do
		local wrap = host.wrapIndex
		host.wrapIndex = function(sample, make, field)
			return wrap(sample, function(old)
				local new = make(old)
				host.forwarders[new] = true
				return new
			end, field)
		end
	end
	-- An enum's items by name, for the simulator's own use: reading them off the enum goes
	-- through the checks that scripts get.
	function host.enumItems(enum)
		local items = {}
		for _, item in enum:GetEnumItems() do
			items[item.Name] = item
		end
		return items
	end
	local mt = host.instanceMeta
	local native, set = host.reads(host, mt.__index), mt.__newindex
	-- A place and the instances outside it are separate trees to the instance library,
	-- which reads a reference from one to the other as nil.
	local farRef, noteTrees = host.farRef, host.noteTrees
	-- One made outside goes on holding what it was given when it enters the place.
	noteTrees(game, Instance.new("Folder"))
	-- Nor does it know which object a stored Content holds. These are the properties
	-- that have been given one.
	local contents = {}
	local function get(o, k)
		local v = native(o, k)
		if v == nil and k ~= "Parent" then
			return farRef(o, k)
		elseif contents[k] and typeof(v) == "Content" and v.SourceType == Enum.ContentSourceType.Object then
			local object = farRef(o, k)
			return if object then Content.fromObject(object) else v
		end
		return v
	end
	host.nativeGet = native
	-- The library's own axis and angle. Scripts get Roblox's, which loses small turns.
	host.axisAngle = CFrame.identity.ToAxisAngle
	do
		local store, exact, leavePlace = set, host.exactProperty, host.leavePlace
		set = function(o, k, v)
			if k == "Parent" then
				leavePlace(o)
			end
			store(o, k, v)
			local kind = typeof(v)
			if kind == "CFrame" or kind == "Vector3" then
				exact(o, k, v)
			elseif kind == "Instance" then
				noteTrees(o, v)
			elseif kind == "Content" and v.Object then
				contents[k] = true
				noteTrees(o, v.Object)
			end
		end
	end
	-- Raw access skips the hooks below. after[key](obj, value, oldParent) runs once a write lands.
	local after = {}
	host.rawGet, host.rawSet, host.afterWrite = get, set, after
	-- Keys whose writes layouts look at: see layout.luau.
	host.placing = {}
	-- Hooks of these keys are also told whether the property had that value already.
	-- Writing what a part already has starts no touch over.
	host.compared = { CanCollide = true, CanTouch = true, CollisionGroup = true, Shape = true, Anchored = true }
	-- A derived property's reader returns this for a nil value, which would otherwise
	-- fall through to the instance model.
	host.derivedNil = table.freeze({})
	local function params()
		return {
			FilterDescendantsInstances = {},
			FilterType = Enum.RaycastFilterType.Exclude,
			IgnoreWater = false,
			RespectCanCollide = false,
			BruteForceAllSlow = false,
			CollisionGroup = "Default",
			Margin = 0,
			SizeGradient = 0,
			MaxParts = 0,
			Tolerance = 0,
		}
	end
	-- RaycastParams and OverlapParams are mutable values of their own types. Filter
	-- arrays are copied on the way in and out, as in Roblox, so a script extends one
	-- with AddToFilter. Any value but nil and false turns a switch on.
	local function instances(key, list, optional)
		if list == nil and optional then
			return nil
		elseif type(list) ~= "table" then
			error("Invalid value type; expected a table", 0)
		end
		local out = {}
		local function add(items)
			-- Only an array's values count, without its gaps.
			for i = 1, #items do
				local item = items[i]
				if typeof(item) == "Instance" then
					table.insert(out, item)
				elseif type(item) == "table" then
					add(item)
				elseif item ~= nil then
					error("Invalid value type; table must only contain Instances and other tables", 0)
				end
			end
		end
		add(list)
		return out
	end
	local function switch(_, value)
		return value ~= nil and value ~= false
	end
	-- Called from a setter that __newindex calls, so level 4 is the script.
	local function real(value)
		local n = if type(value) == "boolean" then nil else tonumber(value)
		if not n then
			error(`invalid argument #3 (number expected, got {host.typeName(value)})`, 4)
		end
		return Vector3.new(n, 0, 0).X, n
	end
	local function finite(key, n, least)
		if n ~= n or n == math.huge or n < least then
			error(`{key} must be finite and greater than or equal to {least}, got {string.format("%.6f", n)}`, 0)
		end
	end
	local SETTERS = {
		FilterDescendantsInstances = instances,
		ExcludeInstances = function(key, list)
			return instances(key, list, true)
		end,
		IncludeInstances = function(key, list)
			return instances(key, list, true)
		end,
		FilterType = function(_, value)
			return host.itemOf(Enum.RaycastFilterType, value)
		end,
		IgnoreWater = switch,
		RespectCanCollide = switch,
		BruteForceAllSlow = switch,
		CollisionGroup = function(_, value)
			if type(value) ~= "string" and type(value) ~= "number" then
				error(`invalid argument #3 (string expected, got {host.typeName(value)})`, 3)
			end
			return tostring(value)
		end,
		Margin = function(key, value)
			local n = real(value)
			finite(key, n, 0)
			return n
		end,
		SizeGradient = function(key, value)
			local n = real(value)
			finite(key, n, -1)
			return n
		end,
		-- Below 1 there is no limit.
		MaxParts = function(_, value)
			local n = if type(value) == "boolean" then 0 else tonumber(value) or 0
			return if n ~= n then 0 else math.clamp(math.modf(n), -2147483648, 2147483647)
		end,
		Tolerance = function(_, value)
			local n, given = real(value)
			if not (given >= 0 and given <= 0.05) then
				error(`Tolerance outside bounds: Expected 0 - 0.050000, got {string.format("%.6f", n)}`, 0)
			end
			return n
		end,
	}
	local MEMBERS = {
		RaycastParams = {
			"FilterDescendantsInstances",
			"FilterType",
			"IgnoreWater",
			"CollisionGroup",
			"RespectCanCollide",
			"BruteForceAllSlow",
			"Margin",
			"SizeGradient",
			"ExcludeInstances",
			"IncludeInstances",
		},
		OverlapParams = {
			"FilterDescendantsInstances",
			"FilterType",
			"MaxParts",
			"CollisionGroup",
			"Tolerance",
			"RespectCanCollide",
			"BruteForceAllSlow",
			"ExcludeInstances",
			"IncludeInstances",
		},
	}
	local paramState = {}
	for name, list in MEMBERS do
		local members = {}
		for _, key in list do
			members[key] = true
		end
		-- The fields Studio prints, in its order.
		local SHOWN = {
			RaycastParams = { "IgnoreWater", "Margin", "SizeGradient", "BruteForceAllSlow", "RespectCanCollide", "CollisionGroup", "FilterDescendantsInstances" },
			OverlapParams = { "MaxParts", "Tolerance", "BruteForceAllSlow", "RespectCanCollide", "CollisionGroup", "FilterDescendantsInstances" },
		}
		local make, get = host.datatype(name, {
			index = function() end,
			eq = rawequal,
			tostring = function(p)
				local out = {}
				for _, key in SHOWN[name] do
					local v = p[key]
					if type(v) == "table" then
						local names = {}
						for i, item in v do
							names[i] = item.Name
						end
						v = `\{{table.concat(names, ", ")}}`
					end
					table.insert(out, `{key}={tostring(v)}`)
				end
				return `{name}\{{table.concat(out, ", ")}}`
			end,
		})
		local function addToFilter(...)
			local value, items = ...
			local state = get(value)
			if not state then
				error(
					if select("#", ...) == 0
						then `missing argument #1 to 'AddToFilter' ({name} expected)`
						else `invalid argument #1 to 'AddToFilter' ({name} expected, got {host.typeName(value)})`,
					2
				)
			end
			if typeof(items) == "Instance" then
				items = { items }
			elseif type(items) ~= "table" or host.typeName(items) ~= "table" then
				error("Expected a table or Instance", 0)
			end
			for _, item in instances("FilterDescendantsInstances", items) do
				table.insert(state.FilterDescendantsInstances, item)
			end
		end
		local sample = make(params())
		host.wrapIndex(sample, function()
			return function(value, key)
				if key == "AddToFilter" then
					return addToFilter
				elseif type(key) ~= "string" then
					error(`invalid argument #2 (string expected, got {host.typeName(key)})`, 2)
				elseif not members[key] then
					error(`{key} is not a valid member of {name}`, 0)
				end
				local v = get(value)[key]
				return if type(v) == "table" then table.clone(v) else v
			end
		end)
		host.wrapIndex(sample, function()
			return function(value, key, v)
				if type(key) ~= "string" and type(key) ~= "number" then
					error(`invalid argument #2 (string expected, got {host.typeName(key)})`, 2)
				elseif not members[key] then
					error(`{key} is not a valid member of {name}`, 0)
				end
				get(value)[key] = SETTERS[key](key, v)
			end
		end, "__newindex")
		-- The settings of a value of this kind, or nil for nil. Anything else raises.
		paramState[name] = function(value, n, fname)
			if value == nil then
				return nil
			end
			return get(value)
				or error(`invalid argument #{n} to '{fname}' ({name} expected, got {typeof(value)})`, 3)
		end
		env[name] = table.freeze({
			new = function()
				return make(params())
			end,
		})
	end
	local rayParams, overlapParams = paramState.RaycastParams, paramState.OverlapParams
	-- Lune keeps one userdata per instance only while Lua references it, so a
	-- weak key here could drop a live instance's listeners after a collection.
	-- One without a parent is gone once Lua drops it, so its listeners go with it: a
	-- script may make them by the thousand and never destroy one. As in Roblox, one
	-- whose listeners refer to it stays. `host.pinned` holds paths that are listened to.
	local signals = host.signals
	host.pinned = {}
	host.changes(host, env)
	-- Set once collections.luau loads; told of every change a query can see.
	local onQuery
	local function changed(obj, key)
		if onQuery then
			onQuery(obj, key)
		end
		local s = signals[obj]
		if s and s[key] then
			s[key]:fire()
		end
	end
	local function event(obj, key)
		local s = signals[obj]
		if not s then
			s = {}
			host.keep(signals, obj, s)
		end
		if not s[key] then
			s[key] = signal()
			s[key].name = string.gsub(string.gsub(string.gsub(key, "^@(.*)$", "%1AttributeChanged"), "^%+(.*)$", "%1InstanceAdded"), "^%-(.*)$", "%1InstanceRemoved")
			s[key].class = if key == "Changed" then "Object" else obj.ClassName
			host.heard(key)
			if host.heardLive then
				host.heardLive(obj, key)
			end
		end
		return s[key]
	end
	host.event = event
	local function send(obj, key, ...)
		local s = signals[obj]
		if s and s[key] then
			s[key]:fire(...)
		end
	end
	-- Fires a property's change signals, for one that mirrors another property.
	function host.propertyChanged(obj, key)
		if onQuery then
			onQuery(obj, key)
		end
		if signals[obj] then
			if signals[obj].Changed and not obj:IsA("ValueBase") then
				send(obj, "Changed", key)
			end
			send(obj, key)
		end
	end
	-- A Humanoid's state and movement events fire on the server's Humanoid and, in
	-- each client's context, on that client's copy, as Roblox replicates humanoid
	-- state to every client. The owning client simulates its character in Roblox;
	-- here the server does, and its client hears the events in the same frame.
	function host.humanoidEvent(h, key, ...)
		send(h, key, ...)
		if host.replicas and host.onCopy then
			local args = table.pack(...)
			for _, copy in host.replicas(h) do
				host.onCopy(copy, function()
					send(copy, key, table.unpack(args, 1, args.n))
				end)
			end
		end
	end
	-- An instance's class never changes, so it is asked for once.
	local classes = setmetatable({}, { __mode = "k" })
	host.classes = classes
	function host.classOf(obj)
		local class = classes[obj]
		if not class then
			class = get(obj, "ClassName")
			classes[obj] = class
		end
		return class
	end
	local isPart
	do
		local isA, partly = get(game, "IsA"), {}
		function isPart(obj)
			local class = host.classOf(obj)
			local yes = partly[class]
			if yes == nil then
				yes = isA(obj, "BasePart")
				partly[class] = yes
			end
			return yes
		end
	end
	local method = host.method
	method("Instance", "GetPropertyChangedSignal", function(o, key)
		if host.checkProperty then
			host.checkProperty(o, key)
		end
		return event(o, tostring(key))
	end)
	method("Instance", "GetAttributeChangedSignal", function(o, k)
		return event(o, "@" .. k)
	end)
	-- The sun turns 15 degrees an hour from the east horizon at 6:00 and is tilted
	-- toward +Z by GeographicLatitude less the earth's 23.5 degree tilt, so it is
	-- overhead at noon at latitude 23.5. The moon is opposite in hour and keeps the
	-- same tilt. This matches Roblox Studio; the moon's phase is always 0.75.
	local function sky(o, hours)
		local a = math.rad(15 * (o.ClockTime - 6 + hours))
		local t = math.rad(o.GeographicLatitude - 23.5)
		return Vector3.new(math.cos(a) * math.cos(t), math.sin(a) * math.cos(t), math.sin(t))
	end
	method("Lighting", "GetSunDirection", function(o)
		return sky(o, 0)
	end)
	method("Lighting", "GetMoonDirection", function(o)
		return sky(o, 12)
	end)
	method("Lighting", "GetMoonPhase", function()
		return 0.75
	end)
	-- Minutes after midnight, kept exactly; ClockTime and TimeOfDay are views of it.
	local minutesOf = {}
	local function clockMinutes(o)
		local exact = minutesOf[o]
		if exact then
			return exact
		end
		local h, m, sec = string.match(o.TimeOfDay, "^(%d+):(%d+):(%d+)$")
		return if h then tonumber(h) * 60 + tonumber(m) + tonumber(sec) / 60 else o.ClockTime * 60
	end
	method("Lighting", "GetMinutesAfterMidnight", clockMinutes)
	method("Lighting", "SetMinutesAfterMidnight", function(o, minutes)
		local n = tonumber(minutes)
		if n == nil then
			error(`Unable to cast {if minutes == nil then "nil" else typeof(minutes)} to double`, 2)
		end
		o.ClockTime = n / 60 % 24
	end)
	method("HttpService", "GenerateGUID", function(_, ...)
		-- Braces wrap the ID unless the argument is false.
		local braces = select("#", ...) == 0 or (...) ~= false
		local id = string.gsub("xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx", "[xy]", function(c)
			return string.format("%x", if c == "x" then math.random(0, 15) else math.random(8, 11))
		end)
		return if braces then "{" .. id .. "}" else id
	end)
	local function tag(_, obj, t)
		obj:AddTag(t)
	end
	local function untag(_, obj, t)
		obj:RemoveTag(t)
	end
	local function has(_, obj, t)
		return obj:HasTag(t)
	end
	local watching = false
	local function tagEvent(cs, name, prefix)
		watching = true
		return event(cs, prefix .. name)
	end
	method("CollectionService", "GetInstanceAddedSignal", function(cs, name)
		if name == "" then
			error("Empty tag string provided to GetInstanceAddedSignal", 0)
		end
		return tagEvent(cs, name, "+")
	end)
	method("CollectionService", "GetInstanceRemovedSignal", function(cs, name)
		return tagEvent(cs, name, "-")
	end)
	-- Build one tag index per DataModel on first use. Games query it on every
	-- render step, so keep it current at ancestry and tag changes. A tag is in use
	-- while the index lists an instance for it.
	local indexes = {}
	-- The same lists as sets.
	host.tagged = {}
	-- Returns true when the tag comes into use or goes out of use.
	local function indexTag(cs, name, obj, adding)
		local index = indexes[cs]
		if not index then
			return false
		end
		local list, has = index[name], host.tagged[cs][name]
		if adding then
			if not list then
				list, has = {}, {}
				index[name], host.tagged[cs][name] = list, has
			end
			if not has[obj] then
				has[obj] = true
				table.insert(list, obj)
				return #list == 1
			end
		elseif list then
			if has[obj] then
				has[obj] = nil
				table.remove(list, table.find(list, obj))
				if #list == 0 then
					index[name] = nil
					return true
				end
			end
		end
		return false
	end
	-- TagAdded and TagRemoved fire at the next resumption point, as in Roblox.
	local function notifyTag(cs, obj, name, adding)
		local changed = indexTag(cs, name, obj, adding)
		send(cs, (if adding then "+" else "-") .. name, obj)
		if changed then
			env.task.defer(send, cs, if adding then "TagAdded" else "TagRemoved", name)
		end
	end
	local function tagIndex(cs)
		if not indexes[cs] then
			watching = true
			indexes[cs], host.tagged[cs] = {}, {}
			for _, obj in cs.Parent:GetDescendants() do
				for _, t in get(obj, "GetTags")(obj) do
					indexTag(cs, t, obj, true)
				end
			end
		end
		return indexes[cs]
	end
	method("CollectionService", "GetTagged", function(cs, name)
		return table.clone(tagIndex(cs)[name] or {})
	end)
	method("CollectionService", "GetAllTags", function(cs)
		local names = {}
		for name in tagIndex(cs) do
			table.insert(names, name)
		end
		table.sort(names)
		return names
	end)
	for _, key in { "TagAdded", "TagRemoved" } do
		host.property("CollectionService", key, function(cs)
			tagIndex(cs)
			return event(cs, key)
		end)
	end
	method("CollectionService", "GetTags", function(_, obj)
		return obj:GetTags()
	end)
	-- In the order of their bytes, whatever order they came in.
	host.instead = host.instead or {}
	function host.instead.GetTags(o, ...)
		-- CollectionService's method of the name takes the instance.
		local of = ...
		if of ~= nil and o.ClassName == "CollectionService" then
			o = of
		elseif of == nil and select("#", ...) > 0 and o.ClassName == "CollectionService" then
			return {}
		end
		local list = get(o, "GetTags")(o)
		table.sort(list)
		return list
	end
	local function editTag(obj, name, add)
		if name == "" then
			return
		end
		if obj:HasTag(name) == add then
			return
		end
		get(obj, if add then "AddTag" else "RemoveTag")(obj, name)
		if onQuery then
			onQuery(obj, "#" .. name)
		end
		local root = obj:FindFirstAncestorOfClass("DataModel")
		if root then
			notifyTag(root:GetService("CollectionService"), obj, name, add)
		end
		if host.replicate then
			host.replicate(obj, "#" .. name)
		end
	end
	local function addTag(obj, name)
		editTag(obj, name, true)
	end
	local function removeTag(obj, name)
		editTag(obj, name, false)
	end
	-- Tells the tag signals of each instance that enters or leaves a DataModel.
	local function tagger(root, adding)
		local cs = root:GetService("CollectionService")
		return function(o)
			for _, name in get(o, "GetTags")(o) do
				notifyTag(cs, o, name, adding)
			end
		end
	end
	local stats = { rays = 0, spheres = 0, hits = 0, paths = 0, routes = 0, steps = 0, parts = 0 }
	env.headless.physics = stats
	local active = false
	local nextId = 0
	local ids, parts, dirty = {}, {}, {}
	-- Instance hashes can differ across VMs. Process edits in arrival order
	-- so coincident hits have stable IDs independent of hash table layout.
	local pending = {}
	-- The Region3 queries see only the parts that a step or another query has brought into
	-- the world: those with an ID up to `id`, unless put in or let go in the present frame.
	-- `fence` counts the pending ones from before the frame `at`.
	host.sight = { at = -1, fence = 0, id = 0, time = -1, again = {} }
	local function mark(p)
		if not dirty[p] then
			local sight = host.sight
			if host.clock and sight.at ~= host.clock() then
				sight.at, sight.fence = host.clock(), #pending
			end
			table.insert(pending, p)
			dirty[p] = #pending
		end
	end
	-- Parts that left while changes were pending: how many were, and the part's ID.
	local left = {}
	local function drop(p)
		local id = ids[p]
		if id then
			host.remove(id)
			if #pending > 0 then
				table.insert(left, { #pending, id })
			else
				host.unlist(id)
			end
			if rawget(parts, id) then
				ids[p], parts[id] = nil, nil
				stats.parts -= 1
			end
		end
		host.disown(p)
		dirty[p] = nil
	end
	host.clientWorlds(host, world, ids, parts, isPart, function()
		nextId += 1
		return nextId
	end, stats, function(p)
		if active then
			mark(p)
		end
	end)
	local shape
	do
		-- The solid an operation left in a union, by its number in src/solid.rs.
		local OPERATIONS = { UnionOperation = true, IntersectOperation = true, NegateOperation = true, PartOperation = true, MeshPart = true }
		-- Whether a union or MeshPart came with geometry, from the place file. A new one
		-- has the physics data of a box, as one saved with Box fidelity does.
		function host.savedSolid(p)
			for _, key in { "AssetId", "MeshData", "MeshData2", "ChildData", "ChildData2", "PhysicsData" } do
				local ok, data = pcall(get, p, key)
				if ok and type(data) == "string" and data ~= "" then
					return true
				end
			end
			local ok, volume = pcall(get, p, "UnscaledVolume")
			return p.ClassName == "MeshPart" and ok and volume > 1e-12
		end
		-- The solid of a part's saved physics data, read once for each part that has it.
		-- Parts that share the data and size share the solid.
		local read, solids = {}, {}
		local function saved(p)
			local id = read[p]
			if id == nil then
				id = false
				local ok, data = pcall(get, p, "PhysicalConfigData")
				if ok and type(data) == "string" and data ~= "" and host.savedSolid(p) then
					local size = get(p, "InitialSize")
					local key = `{size}:{data}`
					if solids[key] == nil then
						local had, volume = pcall(get, p, "UnscaledVolume")
						solids[key] = host.solidSaved(data, size, if had then volume else 0, if had then get(p, "UnscaledCofm") else Vector3.zero)
							or false
					end
					id = solids[key]
				end
				-- Physics data of another version leaves the operations saved with it.
				if not id then
					id = host.savedOperations(p) or false
				end
				read[p] = id
			end
			return id or nil
		end
		local function madeOf(p)
			local ok, data = pcall(get, p, "PhysicsData")
			local id = ok and type(data) == "string" and string.match(data, "^solid:(%d+)$")
			return if id then tonumber(id) else nil
		end
		local function solidOf(p)
			if not OPERATIONS[p.ClassName] then
				return nil
			end
			return madeOf(p) or saved(p)
		end
		host.solidOf = solidOf
		-- A part's box, which a union or a fragment can hold off its CFrame. That of a mesh
		-- from a file spans its collision hulls, which are nowhere thinner than 0.05 studs.
		function host.boxOf(p)
			local id = solidOf(p)
			if not id then
				local size, kind = p.Size, if p.ClassName == "Part" then p.Shape.Name else nil
				if kind == "Ball" then
					size = Vector3.one * math.min(size.X, size.Y, size.Z)
				elseif kind == "Cylinder" then
					local wide = math.min(size.Y, size.Z)
					size = Vector3.new(size.X, wide, wide)
				end
				return p.CFrame, size
			end
			local own, _, center, _, lo, hi = host.solidInfo(id)
			local scale = p.Size / own
			if p.ClassName == "MeshPart" and not madeOf(p) then
				if not lo then
					return p.CFrame, p.Size:Max(Vector3.one * 0.05)
				end
				-- A flat one stays flat, though its hulls are not.
				local solid = Vector3.new(if own.X < 1e-3 then 0 else 1, if own.Y < 1e-3 then 0 else 1, if own.Z < 1e-3 then 0 else 1)
				return p.CFrame * CFrame.new((lo + hi) / 2 * scale), ((hi - lo) * scale):Max(Vector3.one * 0.05) * solid
			end
			return p.CFrame * CFrame.new(center * scale), p.Size
		end
		-- Default fidelity uses the exact pieces too; Roblox's is a rougher decomposition.
		local FIDELITY = { Box = "B", Hull = "H" }
		shape = function(p)
			if p.ClassName == "Part" then
				return p.Shape.Name
			end
			local id = solidOf(p)
			if id then
				local ok, fidelity = pcall(get, p, "CollisionFidelity")
				return `solid:{id}:{ok and fidelity and FIDELITY[fidelity.Name] or "P"}`
			end
			return p.ClassName
		end
	end
	host.shapeKind = shape
	-- A WorldModel is a world of its own: parts in one, in the Workspace too, are not in
	-- the Workspace's.
	function host.inWorld(p)
		return p.Parent ~= nil and host.worldRootOf(p) == world
	end
	function host.paintPart() end
	local function update(p)
		local solid, cf, size = host.solidPart(p, world, host.brute == true)
		if solid ~= nil then
			local id = ids[p]
			if not id then
				nextId += 1
				id = nextId
				ids[p], parts[id] = id, p
				stats.parts += 1
				host.listed(p, id)
			end
			-- Living characters meet through host.crowd, not by their parts.
			local body = host.embodied and solid and host.embodied(p)
			local fixed = p.Anchored
			if not fixed and host.assemblyOf then
				fixed = host.assemblyOf(p).Anchored
			end
			host.upsert(id, cf, size, shape(p), solid and not body, nil, body, fixed)
			host.paintPart(id, p)
			host.updateCopies(p)
		elseif not host.updateOwn(p) then
			drop(p)
		end
	end
	-- Terrain's surfaces: Water for those of water and true for others, and their shapes.
	local terrainParts, terrainShapes = {}, {}
	-- Half the height of the world-aligned box around a box with this CFrame and size.
	local function halfHeight(cf, size)
		return (math.abs(cf.RightVector.Y) * size.X + math.abs(cf.UpVector.Y) * size.Y + math.abs(cf.LookVector.Y) * size.Z)
			/ 2
	end
	local function top(cf, size)
		return cf.Y + halfHeight(cf, size)
	end
	local ensureGrid = host.voxels(host, world, {
		nextId = function()
			nextId += 1
			return nextId
		end,
		isGround = function(id)
			return terrainParts[id] ~= nil
		end,
		solid = function(id, wet, store)
			local shape = { cf = CFrame.identity, size = Vector3.one, kind = `terrain:{id}` }
			terrainParts[id], terrainShapes[id] = if wet then Enum.Material.Water else true, shape
			if store.view == 0 then
				parts[id] = world:FindFirstChildOfClass("Terrain")
				stats.parts += 1
			else
				host.own.parts[id], host.own.views[id] = store.terrain, store.view
			end
			host.upsert(id, shape.cf, shape.size, shape.kind, not wet, if store.view == 0 then nil else store.view)
		end,
		gone = function(id)
			host.remove(id)
			terrainParts[id], terrainShapes[id] = nil, nil
			if rawget(parts, id) then
				parts[id] = nil
				stats.parts -= 1
			else
				host.own.parts[id], host.own.views[id] = nil, nil
			end
		end,
	})
	-- The parts that came into a tree, in order. One that comes with parts under it enters
	-- the world after them; `holders` has such parts.
	local came, holders = {}, {}
	do
		local seen = {}
		function host.under(p, top)
			table.insert(came, p)
			local at = p
			while at ~= top do
				at = at.Parent
				if not at or seen[at] then
					return
				end
				seen[at] = true
				if isPart(at) then
					holders[at] = true
				end
			end
		end
		function host.childrenFirst()
			local out, open = {}, {}
			for _, p in came do
				if not ids[p] then
					continue
				end
				while #open > 0 and not p:IsDescendantOf(open[#open]) do
					table.insert(out, ids[table.remove(open)])
				end
				if holders[p] then
					table.insert(open, p)
				else
					table.insert(out, ids[p])
				end
			end
			while #open > 0 do
				table.insert(out, ids[table.remove(open)])
			end
			table.clear(came)
			table.clear(holders)
			table.clear(seen)
			return out
		end
	end
	local function flush(params)
		-- Parts that neither collide nor allow queries are left out until a query asks
		-- for them by brute force.
		if params and params.BruteForceAllSlow and not host.brute then
			host.brute, active = true, false
		end
		if not active then
			active = true
			for _, p in world:GetDescendants() do
				if isPart(p) and p.ClassName ~= "Terrain" and (host.brute or p.CanQuery or p.CanCollide) then
					update(p)
					host.under(p, world)
					host.tidied()
				end
			end
			host.entered(host.childrenFirst())
			host.markOwn()
		end
		local sight, now = host.sight, host.clock()
		if sight.time ~= now then
			sight.time, sight.id = now, nextId
			table.clear(sight.again)
		end
		local old = if sight.at == now then sight.fence else #pending
		local gone = 1
		for i, p in pending do
			if i == old + 1 and old > 0 then
				sight.id = nextId
			end
			if dirty[p] == i then
				update(p)
			end
			while left[gone] and left[gone][1] <= i do
				host.unlist(left[gone][2])
				gone += 1
			end
		end
		if old > 0 and old == #pending then
			sight.id = nextId
		end
		sight.fence = 0
		if #pending > 0 then
			host.entered(if #came > 0 then host.childrenFirst() else nil)
			table.clear(left)
		end
		table.clear(pending)
		table.clear(dirty)
	end
	-- What casts, overlaps and the like do: every part is in the world from then on.
	function host.sightAll()
		host.sight.id = nextId
		table.clear(host.sight.again)
	end
	-- Only pay for contact tracking when a game subscribes. Contacts are
	-- sampled each frame, so a fast object may cross a thin trigger in one tick.
	-- The part an ID stands for on the server or a client.
	local seenPart
	do
	-- Parts whose touches are listened to. Sampling goes on while one is in a tree.
	local sampled
	local contacts = host.byObject(function()
		sampled()
	end)
	-- The humanoids whose Touched is listened to: each BasePart child of its parent
	-- counts.
	local bodyContacts = {}
	local connection
	-- On a client, touches are between what it sees, and heard by its scripts.
	local function hear(obj, key, ...)
		if world ~= obj and host.anyClient and host.contextOf(obj) then
			local args = table.pack(...)
			host.onCopy(obj, function()
				send(obj, key, table.unpack(args, 1, args.n))
			end)
		else
			send(obj, key, ...)
		end
	end
	-- What a part touches and its simulator ID: parts, Terrain, and between a standing
	-- humanoid's HumanoidRootPart and the floor. Parts of two anchored assemblies do not
	-- touch, nor do parts of one assembly. Parts whose collision groups keep apart do.
	local floors, stood = {}, {}
	local function touching(obj)
		local current, stoodOn = {}, {}
		local ws = obj.Parent and host.worldRootOf(obj)
		if ws and (ws == world or (ws.ClassName == "Workspace" and host.contextOf and host.contextOf(ws))) then
			local original = ws ~= world and host.original(obj)
			local at = if original and not host.own.ids[obj] then original.CFrame else obj.CFrame
			local keys = host.viewed(ws, host.overlap, at, obj.Size + Vector3.one * 0.01, shape(obj))
			local still, solid = host.isGrounded(obj), obj.CanCollide
			local tight
			for _, id in keys do
				local other = seenPart(ws, id)
				if
					other
					and other ~= obj
					and not (still and (terrainParts[id] or host.isGrounded(other)))
					and (terrainParts[id] or (host.assembly(obj) ~= host.assembly(other) and not host.keptApart(obj, other)))
				then
					-- What does not collide touches only where it overlaps.
					if not terrainParts[id] and not (solid and other.CanCollide) then
						if not tight then
							tight = {}
							for _, k in host.viewed(ws, host.overlap, at, (obj.Size - Vector3.one * 0.001):Max(Vector3.zero), shape(obj)) do
								tight[k] = true
							end
						end
						if not tight[id] then
							continue
						end
					end
					current[other] = id
				end
			end
			local me = original or obj
			for _, item in { floors[me] or false, table.unpack(stood[me] or {}) } do
				local other = item and if ws == world then item else host.replica(ws, item)
				if other and not current[other] then
					current[other] = ids[item] or 0
					stoodOn[other] = true
				end
			end
		end
		return current, stoodOn
	end
	-- Parts that touch meet once: the one that entered the Workspace first hears of the
	-- other, then the other of it. What ends in a frame is heard before what begins. A
	-- meeting goes on in silence while either part's CanTouch is off, and starts over
	-- when a part's CanCollide, CanQuery or assembly changes, or, between parts that
	-- collide, when CanTouch comes back on, as Studio playtests showed on 2026-12-22.
	-- So does a part that had no listener before, one that leaves the Workspace and comes
	-- back at once, and one that goes so far and back at once that the two shared no cell
	-- of the grid between, as a playtest showed on 2026-12-25.
	local meetings, met, round = {}, {}, 0
	-- What a part that collides was touching already when it was first listened to.
	local before = setmetatable({}, { __mode = "k" })
	-- When each part first touched or was listened to, by its ID then, which it keeps
	-- when it leaves the Workspace and comes back.
	local ranks = setmetatable({}, { __mode = "k" })
	-- What a meeting starts over with when it changes.
	local function standing(a, b)
		return {
			host.listened(a),
			host.listened(b),
			a.CanCollide,
			a.CanQuery,
			b.CanCollide,
			b.CanQuery,
			a:IsA("Terrain") or host.assembly(a),
			b:IsA("Terrain") or host.assembly(b),
			a:IsA("Terrain") or host.assemblyCount(a),
			b:IsA("Terrain") or host.assemblyCount(b),
		}
	end
	local function sampleContacts()
		flush()
		round += 1
		floors, stood = host.floors()
		local limbs = {}
		for h in bodyContacts do
			local events = signals[h]
			if not (events and events.Touched and events.Touched:active()) then
				bodyContacts[h] = nil
			elseif h.Parent and h:FindFirstAncestorOfClass("Workspace") then
				for _, limb in h.Parent:GetChildren() do
					if isPart(limb) then
						limbs[limb] = h
					end
				end
			end
		end
		for obj in contacts do
			local events = signals[obj]
			if
				not events
				or not (
					(events.Touched and events.Touched:active()) or (events.TouchEnded and events.TouchEnded:active())
				)
			then
				host.keep(contacts, obj, nil)
			end
		end
		local heard = table.clone(contacts)
		for limb in limbs do
			heard[limb] = true
		end
		for obj in heard do
			local current, stoodOn = touching(obj)
			for other, otherId in current do
				local m = met[obj] and met[obj][other]
				if not m then
					if not ranks[obj] then
						ranks[obj] = ids[obj] or host.own.ids[obj] or ids[host.original(obj)] or 0
					end
					ranks[other] = ranks[other] or otherId
					local x, y = ranks[obj], ranks[other]
					local first = x < y
					m = {
						if first then obj else other,
						if first then other else obj,
						told = {},
						order = { math.min(x, y), math.max(x, y) },
					}
					m.old = (before[obj] and before[obj][other]) or (before[other] and before[other][obj])
					table.insert(meetings, m)
					met[obj] = met[obj] or {}
					met[other] = met[other] or {}
					met[obj][other], met[other][obj] = m, m
				end
				m.round, m.stood = round, stoodOn[other]
			end
		end
		table.clear(before)
		local ended, begun = {}, {}
		for i = #meetings, 1, -1 do
			local m = meetings[i]
			local a, b = m[1], m[2]
			local over = m.round ~= round
			local quiet = not (a.CanTouch and b.CanTouch)
			local broken = m.broken
			m.broken = nil
			if over then
				table.remove(meetings, i)
				met[a][b], met[b][a] = nil, nil
				if next(met[a]) == nil then
					met[a] = nil
				end
				if next(met[b]) == nil then
					met[b] = nil
				end
			elseif not quiet then
				local now = standing(a, b)
				over = broken
				-- One that can touch again hears of what it is in anew.
				for i in if m.quiet then { 1, 2 } else {} do
					if m.off[i] then
						m.told[i * 2 - 1], m.told[i * 2] = nil, nil
					end
				end
				if m.quiet and not m.stood and a.CanCollide and b.CanCollide then
					over = true
				end
				for k, v in m.standing or {} do
					if now[k] ~= v then
						over = true
					end
				end
				m.standing = now
			end
			m.quiet = quiet
			if quiet then
				m.off = { not a.CanTouch, not b.CanTouch }
				continue
			end
			if (over and next(m.told)) or m.old then
				table.insert(ended, 1, m)
				m.told, m.old = {}, nil
			end
			if m.round == round then
				for i, one in { a, b } do
					if (limbs[one] and not m.told[i * 2 - 1]) or (contacts[one] and not m.told[i * 2]) then
						table.insert(begun, m)
						break
					end
				end
			end
		end
		for _, m in ended do
			for i = 1, 2 do
				if contacts[m[i]] and not host.deaf(m[i]) then
					hear(m[i], "TouchEnded", m[3 - i])
				end
			end
		end
		table.sort(begun, function(x, y)
			if x.order[1] ~= y.order[1] then
				return x.order[1] < y.order[1]
			end
			return x.order[2] < y.order[2]
		end)
		-- Of each part, its humanoid hears first. `told` holds who heard: the humanoid
		-- and the part of the first, then those of the second.
		for _, m in begun do
			for i = 1, 2 do
				local one, other = m[i], m[3 - i]
				if host.deaf(one) then
					continue
				end
				local h, at = limbs[one], i * 2 - 1
				if h and not m.told[at] then
					m.told[at] = true
					hear(h, "Touched", other, one)
				end
				if contacts[one] and not m.told[at + 1] then
					m.told[at + 1] = true
					hear(one, "Touched", other)
					if host.simulatedTouch and host.simulatedTouch[one] then
						hear(one, "LocalSimulationTouched", other)
					end
				end
			end
		end
		if not next(contacts) and not next(bodyContacts) then
			table.clear(meetings)
			table.clear(met)
			connection:Disconnect()
			connection = nil
		end
	end
	-- What a part that collides touches as its first listener comes, if both were there
	-- for the last step, had met: it hears that end, and then begin.
	function host.heardFirst(part)
		local last, id = host.stepped or 0, ids[part]
		if not id or id > last or not part.CanCollide or not part.CanTouch then
			return
		end
		local list
		for other, otherId in touching(part) do
			if otherId <= last and (terrainParts[otherId] or other.CanCollide) then
				list = list or {}
				list[other] = true
			end
		end
		before[part] = list
	end
	do
		-- The grid's cells are 8 studs wide, or twice as wide until they are at least half
		-- as wide as the larger part.
		local function parted(a, b)
			local function half(p)
				local cf, size = p.CFrame, p.Size
				return ((cf.XVector * size.X):Abs() + (cf.YVector * size.Y):Abs() + (cf.ZVector * size.Z):Abs()) / 2 + Vector3.one * 0.01
			end
			local ha, hb = half(a), half(b)
			local widest, cell = math.max(ha.X, ha.Y, ha.Z, hb.X, hb.Y, hb.Z), 8
			while cell < widest do
				cell *= 2
			end
			local pa, pb = a.Position, b.Position
			local low, high = ((pa - ha) / cell):Floor(), ((pa + ha) / cell):Floor()
			local low2, high2 = ((pb - hb) / cell):Floor(), ((pb + hb) / cell):Floor()
			return low.X > high2.X
				or low2.X > high.X
				or low.Y > high2.Y
				or low2.Y > high.Y
				or low.Z > high2.Z
				or low2.Z > high.Z
		end
		local function broken(p, moved)
			for other, m in met[p] or {} do
				if not m.quiet and (not moved or (not other:IsA("Terrain") and parted(p, other))) then
					m.broken = true
				end
			end
		end
		function host.unmeets(o, key, same)
			if key == "Anchored" and not same then
				host.sight.again[o] = true
			end
			if same or not next(met) then
				return
			elseif key == "Parent" then
				if met[o] and not o.Parent then
					broken(o)
				elseif not o.Parent and not host.isDestroyed(o) and not isPart(o) then
					for _, d in o:GetDescendants() do
						if met[d] then
							broken(d)
						end
					end
				end
			elseif key ~= "CFrame" then
				if met[o] then
					broken(o)
				end
			elseif isPart(o) then
				for _, p in host.assemblyParts(o) do
					if met[p] then
						broken(p, true)
					end
				end
			end
		end
	end
	function sampled()
		if not connection then
			connection = heartbeat:Connect(sampleContacts)
		end
	end
	for _, key in { "Touched", "TouchEnded" } do
		host.property("BasePart", key, function(obj)
			local e = event(obj, key)
			host.countListeners(obj, e)
			if not contacts[obj] then
				host.keep(contacts, obj, true)
			end
			-- Parts that neither collide nor allow queries touch too.
			if not host.brute then
				host.brute, active = true, false
			end
			sampled()
			return e
		end)
	end
	-- Comes with Touched, which the game that simulates a part tells of.
	host.property("BasePart", "LocalSimulationTouched", function(obj)
		host.simulatedTouch = host.simulatedTouch or host.byObject()
		host.keep(host.simulatedTouch, obj, true)
		local _ = obj.Touched
		return event(obj, "LocalSimulationTouched")
	end)
	host.property("Humanoid", "Touched", function(h)
		local e = event(h, "Touched")
		-- Its limbs hold a TouchInterest each from the first connection on.
		if not rawget(e, "counted") then
			local listened = false
			e.counted = function()
				if not listened and h.Parent then
					listened = true
					for _, limb in h.Parent:GetChildren() do
						if isPart(limb) then
							host.listen(limb, 1)
						end
					end
				end
			end
		end
		bodyContacts[h] = true
		if not connection then
			connection = heartbeat:Connect(sampleContacts)
		end
		return e
	end)
	end
	local function within(p, list)
		for _, filter in list do
			if p == filter or p:IsDescendantOf(filter) then
				return true
			end
		end
		return false
	end
	-- BruteForceAllSlow ignores collision groups, CanCollide and CanQuery. The
	-- ExcludeInstances and IncludeInstances filters apply with the older filter,
	-- and exclusion wins.
	local function match(p, params)
		if not p or not p.Parent then
			return false
		end
		local brute = params and params.BruteForceAllSlow
		if not brute and not (params and params.Region) and not host.collidable(params and params.CollisionGroup or "Default", host.groupOf(p)) then
			return false
		elseif not brute and params and params.RespectCanCollide then
			if not p.CanCollide then
				return false
			end
		elseif not brute and not p.CanQuery and not p.CanCollide then
			return false
		end
		if not params then
			return true
		end
		if params.ExcludeInstances and within(p, params.ExcludeInstances) then
			return false
		end
		if params.IncludeInstances and not within(p, params.IncludeInstances) then
			return false
		end
		local include = params.FilterType == Enum.RaycastFilterType.Include
		return within(p, params.FilterDescendantsInstances or {}) == include
	end
	local visible
	do
		-- The parts of the WorldModel being queried, by the IDs they have meanwhile.
		local modelled = {}
		local MODEL_IDS = 3000000000
		visible = function(ws, id)
			if ws == world then
				return parts[id]
			elseif ws.ClassName == "WorldModel" then
				return modelled[id]
			elseif host.own.parts[id] then
				return parts[id]
			end
			return host.replica(ws, parts[id])
		end
		seenPart = visible
		-- Queries work on any WorldRoot. A WorldModel in the DataModel has its own parts
		-- indexed for the length of the query; elsewhere it finds nothing, as in Studio.
		function host.query(name, fn)
			method("WorldRoot", name, function(ws, ...)
				if ws.ClassName ~= "WorldModel" then
					return fn(ws, ...)
				end
				if ws:FindFirstAncestorOfClass("DataModel") then
					local id = MODEL_IDS
					for _, p in ws:GetDescendants() do
						if isPart(p) and (p.CanQuery or p.CanCollide) and host.worldRootOf(p) == ws then
							id += 1
							modelled[id] = p
							host.upsert(id, p.CFrame, p.Size, shape(p), false, nil, nil, p.Anchored)
						end
					end
				end
				local found = table.pack(pcall(fn, ws, ...))
				for id in modelled do
					host.remove(id)
					host.unlist(id)
				end
				table.clear(modelled)
				if not found[1] then
					error(found[2], 0)
				end
				return table.unpack(found, 2, found.n)
			end)
		end
	end
	local cast, overlap
	do
		-- Distances are 32-bit numbers there.
		local function single(v)
			return Vector3.new(v, 0, 0).X
		end
		function cast(ws, p, r, d, params)
			flush(params)
			host.sightAll()
			ensureGrid(p, p + d, r + 0.01, ws, true)
			local hits = host.viewed(ws, host.cast, p, d, r)
			for i = 1, #hits, 4 do
				local part = visible(ws, hits[i])
				if
					match(part, params)
					and not (params and params.IgnoreWater and terrainParts[hits[i]] == Enum.Material.Water)
				then
					stats.hits += 1
					local t, n, at = hits[i + 1], hits[i + 2], hits[i + 3]
					return host.raycastResult({
						Instance = part,
						Normal = n,
						-- A ray's is measured from the place it found.
						Distance = if r == 0 then (at - p).Magnitude else single(d.Magnitude * t),
						Position = at,
						Material = host.terrainMaterial(hits[i], at) or part.Material,
					})
				end
			end
			return nil
		end
		-- A Margin turns a ray into a sphere cast of that radius. SizeGradient scales a
		-- sphere's radius and margin together, and has nothing to scale on a ray.
		local sweep
		-- What Studio checks before it casts a shape. False for a cast that goes nowhere.
		local function finite(...)
			for i = 1, select("#", ...) do
				local v = select(i, ...)
				if v ~= v or math.abs(v) == math.huge then
					return false
				end
			end
			return true
		end
		local function goes(d)
			return d.Magnitude > 0
		end
		local function reaches(d)
			if not finite(d.X, d.Y, d.Z) then
				error("Invalid direction. Must contain finite values.", 0)
			elseif d.Magnitude > 1024 then
				error(
					`Attempt to shapecast with distance {string.format("%.6f", d.Magnitude)}. The maximum distance is 1024.`,
					0
				)
			end
		end
		-- The limit applies to a ball grown by its margin, and to a ray that has one.
		local function ball(p, r)
			if not finite(p.X, p.Y, p.Z) then
				error("Invalid position. Must contain finite values.", 0)
			elseif not finite(r) then
				error("Invalid Radius. Must contain finite values.", 0)
			elseif r < 0 then
				error(`Invalid Radius. Must be greater than or equal to 0, got {string.format("%.6f", r)}.`, 0)
			elseif r > 256 then
				error(
					`Attempt to spherecast with radius {string.format("%.6f", r)}. The maximum radius is 256.000000.`,
					0
				)
			end
		end
		host.query("Raycast", function(ws, p, d, params)
			params = rayParams(params, 3, "Raycast")
			stats.rays += 1
			if params and params.Margin > 0 then
				ball(p, params.Margin)
			end
			return cast(ws, p, if params then params.Margin else 0, d, params)
		end)
		host.query("Spherecast", function(ws, p, r, d, params)
			params = rayParams(params, 4, "Spherecast")
			if not goes(d) then
				return nil
			end
			ball(p, r + (if params then params.Margin else 0))
			reaches(d)
			stats.spheres += 1
			if params and params.SizeGradient ~= 0 then
				local size = Vector3.one * (2 * (r + params.Margin))
				return sweep(ws, CFrame.new(p), size, "Ball", d, params, 0)
			end
			return cast(ws, p, r + (if params then params.Margin else 0), d, params)
		end)
		-- Block and part-shaped casts skip parts the shape starts inside, as in Roblox.
		-- The size limit applies to the shape grown by the margin.
		function sweep(ws, cf, size, kind, d, params, margin)
			margin = margin or (if params then params.Margin else 0)
			local gradient = if params then params.SizeGradient else 0
			if not goes(d) then
				return nil
			elseif not finite(cf:GetComponents()) then
				error("Invalid CFrame. Must contain finite values.", 0)
			elseif not finite(size.X, size.Y, size.Z) then
				error("Invalid size. Must contain finite values.", 0)
			end
			for _, v in { size.X, size.Y, size.Z } do
				if v + 2 * margin > 512 then
					error(
						`Attempt to shapecast with side length {string.format("%.6f", v + 2 * margin)}. The maximum side length is 512.000000.`,
						0
					)
				end
			end
			reaches(d)
			size = size:Abs()
			flush(params)
			host.sightAll()
			local reach = size.Magnitude / 2 * math.max(1, 1 + gradient) + margin
			ensureGrid(cf.Position, cf.Position + d, reach + 0.01, ws, true)
			local hits = host.viewed(ws, host.shapecast, cf, size, kind, d, margin, gradient)
			for i = 1, #hits, 4 do
				local part = visible(ws, hits[i])
				if
					match(part, params)
					and not (params and params.IgnoreWater and terrainParts[hits[i]] == Enum.Material.Water)
				then
					stats.hits += 1
					return host.raycastResult({
						Instance = part,
						Normal = hits[i + 2],
						Distance = single(d.Magnitude * hits[i + 1]),
						Position = hits[i + 3],
						Material = host.terrainMaterial(hits[i], hits[i + 3]) or part.Material,
					})
				end
			end
			return nil
		end
		host.query("Blockcast", function(ws, cf, size, d, params)
			return sweep(ws, cf, size, "Block", d, rayParams(params, 4, "Blockcast"))
		end)
		host.query("Shapecast", function(ws, part, d, params, cf, size)
			if typeof(part) ~= "Instance" or not part:IsA("BasePart") then
				error("Shapecast argument #1 expects a BasePart", 0)
			end
			if part.ClassName == "Terrain" then
				error("Shapecasted part cannot be Terrain.", 0)
			end
			params = rayParams(params, 3, "Shapecast")
			return sweep(ws, cf or part.CFrame, size or part.Size, shape(part), d, params)
		end)
		-- Tolerance grows the queried shape by up to 0.05 studs.
		function overlap(ws, cf, size, kind, params, ignore)
			flush(params)
			local region = params and params.Region
			if not region then
				host.sightAll()
			end
			local tolerance = if params then params.Tolerance or 0 else 0
			-- A place that is no number overlaps nothing, and such a size counts as none.
			if not finite(cf:GetComponents()) then
				return {}
			end
			local function side(v)
				return if v ~= v then 0 else math.min(math.abs(v), 1e6)
			end
			size = Vector3.new(side(size.X), side(size.Y), side(size.Z))
			local out = {}
			for _, i in host.viewed(ws, host.overlap, cf, size, kind, tolerance) do
				local p = visible(ws, i)
				if
					p ~= ignore
					and not terrainParts[i]
					and match(p, params)
					and not (region and (i > host.sight.id or host.sight.again[p]) and i < 1e9)
				then
					table.insert(out, p)
					if params and #out == params.MaxParts then
						break
					end
				end
			end
			return out
		end
	end
	host.query("GetPartBoundsInBox", function(ws, cf, size, params)
		return overlap(ws, cf, size, "Block", overlapParams(params, 3, "GetPartBoundsInBox"))
	end)
	host.query("GetPartBoundsInRadius", function(ws, pos, r, params)
		params = overlapParams(params, 3, "GetPartBoundsInRadius")
		return overlap(ws, CFrame.new(pos), Vector3.one * (2 * r), "Ball", params)
	end)
	host.query("GetPartsInPart", function(ws, p, params)
		if typeof(p) ~= "Instance" or not p:IsA("BasePart") then
			error("Part parameter must be BasePart", 0)
		end
		return overlap(ws, p.CFrame, p.Size, shape(p), overlapParams(params, 2, "GetPartsInPart"), p)
	end)
	-- Parts overlap when they penetrate by more than overlapIgnored studs.
	host.query("ArePartsTouchingOthers", function(ws, list, ignored)
		ignored = ignored or 0.0002
		local own = {}
		for _, p in list do
			own[p] = true
		end
		for _, p in list do
			local size = (p.Size - Vector3.one * (2 * ignored)):Max(Vector3.zero)
			for _, other in overlap(ws, p.CFrame, size, shape(p), nil, p) do
				if not own[other] then
					return true
				end
			end
		end
		return false
	end)
	-- The queries that Raycast and GetPartBoundsInBox replaced. A ray gives its hit, or
	-- nil, the end of the ray, a zero normal and Air. A region finds up to maxParts
	-- parts, 20 by default.
	do
		local function filtered(list, include, ignoreWater)
			local params = env.RaycastParams.new()
			params.FilterDescendantsInstances = list
			params.FilterType = if include then Enum.RaycastFilterType.Include else Enum.RaycastFilterType.Exclude
			params.IgnoreWater = ignoreWater == true
			return rayParams(params)
		end
		local function onRay(ws, ray, params)
			stats.rays += 1
			local hit = cast(ws, ray.Origin, 0, ray.Direction, params)
			if hit then
				return hit.Instance, hit.Position, hit.Normal, hit.Material
			end
			return nil, ray.Origin + ray.Direction, Vector3.zero, Enum.Material.Air
		end
		host.query("FindPartOnRay", function(ws, ray, ignore, _, ignoreWater)
			return onRay(ws, ray, filtered({ ignore }, false, ignoreWater))
		end)
		host.query("FindPartOnRayWithIgnoreList", function(ws, ray, list, _, ignoreWater)
			return onRay(ws, ray, filtered(list, false, ignoreWater))
		end)
		host.query("FindPartOnRayWithWhitelist", function(ws, ray, list, ignoreWater)
			return onRay(ws, ray, filtered(list, true, ignoreWater))
		end)
		local function inRegion(ws, region, list, include, max)
			local params = env.OverlapParams.new()
			params.FilterDescendantsInstances = list
			params.FilterType = if include then Enum.RaycastFilterType.Include else Enum.RaycastFilterType.Exclude
			params.MaxParts = math.max(0, max or 20)
			params = overlapParams(params)
			params.Region = true
			return overlap(ws, region.CFrame, region.Size, "Block", params)
		end
		host.query("FindPartsInRegion3", function(ws, region, ignore, max)
			return inRegion(ws, region, { ignore }, false, max)
		end)
		host.query("FindPartsInRegion3WithIgnoreList", function(ws, region, list, max)
			return inRegion(ws, region, list, false, max)
		end)
		host.query("FindPartsInRegion3WithWhiteList", function(ws, region, list, max)
			return inRegion(ws, region, list, true, max)
		end)
		host.query("IsRegion3Empty", function(ws, region, ignore)
			return #inRegion(ws, region, { ignore }, false, 1) == 0
		end)
		host.query("IsRegion3EmptyWithIgnoreList", function(ws, region, list)
			return #inRegion(ws, region, list, false, 1) == 0
		end)
	end
	-- A destroyed instance keeps its properties, attributes and tags, and can be read,
	-- written and cloned; only its Parent is locked at nil. Everything under it is
	-- taken apart and destroyed too. A model keeps the pivot its parts gave it.
	local removed = setmetatable({}, { __mode = "k" })
	-- Each instance fires Destroying, leaves its parent, and then destroys its children
	-- in turn, still connected; its own connections end last.
	local dying = {}
	host.dying = dying
	-- While an instance's parent changes, nothing else can change it again: Roblox logs a
	-- warning and leaves the instance where it is.
	host.moving = {}
	function host.interrupts(o, to)
		if not host.moving[o] then
			return false
		end
		local at = get(o, "Parent")
		host.warn(
			`Something unexpectedly tried to set the parent of {o.Name} to {if to then to.Name else "NULL"} while trying to set the parent of {o.Name}. Current parent is {if at then at.Name else "NULL"}.`
		)
		return true
	end
	-- A service stays where it is for good.
	function host.locked(o)
		if host.unguise(o) then
			return true
		end
		local parent = get(o, "Parent")
		if parent and get(parent, "ClassName") == "DataModel" then
			local _, service = host.classInfo(get(o, "ClassName"))
			return service
		end
		return false
	end
	local function destroy(o, inside)
		if removed[o] or dying[o] then
			return
		elseif host.locked(o) and not host.unguise(o) then
			error(`The Parent property of {o.Name} is locked`, 0)
		elseif host.interrupts(o, nil) then
			-- It stays where it is, emptied and with nobody listening.
			dying[o] = true
			send(o, "Destroying")
			for _, child in get(o, "GetChildren")(o) do
				destroy(child, true)
			end
			dying[o] = nil
			for _, list in { signals[o] or {}, host.ownSignals[o] or {} } do
				for _, s in list do
					s:close()
				end
			end
			return
		end
		if not inside and o.ClassName == "Terrain" and get(o, "Parent") then
			error("Cannot Destroy() Terrain", 0)
		end
		local pivot = if o:IsA("Model") then o:GetPivot() else nil
		dying[o] = true
		send(o, "Destroying")
		local parent = get(o, "Parent")
		if parent and not inside then
			o.Parent = nil
		elseif parent then
			host.moving[o] = true
			host.leaving(o, parent)
			set(o, "Parent", nil)
			host.rehome(o, nil)
			host.moved(o, parent, nil)
			host.announce(o, "Parent", nil)
			host.moving[o] = nil
		end
		-- A client hears of each instance the server destroyed by itself, in turn.
		local told = host.told
		local function close()
			for _, list in { signals[o] or {}, host.ownSignals[o] or {} } do
				for _, s in list do
					s:close()
				end
			end
		end
		if told then
			close()
		end
		for _, child in get(o, "GetChildren")(o) do
			if not told or told[child] then
				destroy(child, true)
			end
		end
		dying[o] = nil
		removed[o] = { WorldPivot = pivot }
		close()
		local state = host.unguise(o)
		if type(state) == "table" and rawget(state, "_shut") then
			state._shut()
		end
		host.keep(signals, o, nil)
		host.keep(host.ownSignals, o, nil)
		host.pinned[o] = nil
		drop(o)
		host.tidied()
	end
	-- Change listeners: collections here, styles once services have loaded.
	do
		local listeners = {}
		function host.isDying(o)
			return dying[o] ~= nil
		end
		function host.isDestroyed(o)
			return removed[o] ~= nil
		end
		-- One that names the keys it wants hears of no others. Each key's list is in the
		-- order they came, whether they named it or not.
		local heard = {}
		-- `wants` says whether it can ever care for a key of a class, or "inside" when it
		-- cares only for what such an instance holds.
		function host.watchChanges(fn, keys, wants)
			table.insert(listeners, { fn = fn, keys = keys, wants = wants })
			heard = {}
		end
		function host.noteChange(o, key)
			onQuery(o, key)
		end
		-- `same` says that a write left what was there, for the keys of host.compared.
		onQuery = function(o, key, same)
			host.tidied()
			local class = host.classOf(o)
			local lists = heard[key]
			if not lists then
				lists = {}
				heard[key] = lists
			end
			local list = lists[class]
			if not list then
				list = {}
				for _, each in listeners do
					local cares = (not each.keys or each.keys[key]) and (not each.wants or each.wants(class, key))
					if cares then
						table.insert(list, each.fn)
						if cares == "inside" then
							list.inside = list.inside or {}
							list.inside[#list] = true
						end
					end
				end
				lists[class] = list
			end
			local inside = list.inside
			if inside and host.holdsAny(o) then
				inside = nil
			end
			for i = 1, #list do
				if not (inside and inside[i]) then
					list[i](o, key, same)
				end
			end
		end
		host.watchChanges(host.collections(host, env, heartbeat, host.isDestroyed))
		host.watchChanges(
			host.unmeets,
			{ Parent = true, CFrame = true, CanTouch = true, CanCollide = true, CollisionGroup = true, Shape = true, Anchored = true }
		)
	end
	local function clear(o)
		local children = o:GetChildren()
		for i = #children, 1, -1 do
			destroy(children[i])
		end
	end
	local SORTS = { ["function"] = "Function", RBXScriptSignal = "EventInstance", RBXScriptConnection = "Connection" }
	local function attr(o, k, v)
		if k == nil then
			error("Argument 1 missing or nil", 0)
		end
		k = tostring(k)
		local kind = host.typeName(v)
		if host.dropped[kind] then
			v = nil
		end
		local odd = string.match(k, "[^%w_%-%./]")
		if v == nil and (odd or #k > 100) then
			-- Nothing to clear under a name no attribute can have.
			return
		end
		if k == "" then
			error('Attribute name cannot be empty ("")', 0)
		elseif #k > 100 then
			error(`Attribute name exceeds 100 character limit ("{k}")`, 0)
		elseif odd then
			error(`Attribute name contains illegal character '{odd}' ("{k}")`, 0)
		elseif string.sub(k, 1, 3) == "RBX" then
			error(`Attempt to assign attribute {k}. CoreScript permission required`, 0)
		end
		local old = o:GetAttribute(k)
		-- The instance model has no attributes of these types, so they are kept apart.
		local handle = v ~= nil and (host.handleOf(v) or kind == "TweenInfo" and v)
		host.holdHandle(o, k, handle or nil)
		if handle then
			v = handle
			get(o, "SetAttribute")(o, k, nil)
		elseif not host.exactAttribute(o, k, v) and not (kind ~= "table" and pcall(get(o, "SetAttribute"), o, k, v)) then
			if kind == "table" then
				host.copyArgs(v)
				kind = if next(v) == nil or rawlen(v) > 0 then "Array" else "Dictionary"
			end
			error(`{SORTS[kind] or kind} is not a supported attribute type`, 0)
		end
		if old ~= v then
			send(o, "AttributeChanged", k)
			changed(o, "@" .. k)
			if host.replicate then
				host.replicate(o, "@" .. k)
			end
		end
	end
	host.property("Instance", "ChildAdded", function(o)
		return event(o, "ChildAdded")
	end)
	host.property("Instance", "DescendantAdded", function(o)
		return event(o, "DescendantAdded")
	end)
	local function reparent(o)
		if host.setOff and get(o, "ClassName") == "Explosion" then
			host.setOff(o)
		end
		if active then
			if isPart(o) then
				mark(o)
				host.under(o, o)
			end
			if not host.holdsAny(o) then
				return
			end
			for _, p in o:GetDescendants() do
				if isPart(p) then
					mark(p)
					host.under(p, o)
				end
			end
		end
	end
	-- Writing ClockTime or TimeOfDay sets both.
	local function setClock(obj, k, v)
		local whole = host.dayTime(k, v)
		minutesOf[obj] = whole / 60
		set(obj, "ClockTime", whole / 3600)
		set(obj, "TimeOfDay", string.format("%02d:%02d:%02d", whole // 3600, whole // 60 % 60, whole % 60))
		for _, key in { "TimeOfDay", "ClockTime" } do
			if host.replicate then
				host.replicate(obj, key)
			end
			host.propertyChanged(obj, key)
		end
		if host.sunMoved then
			host.sunMoved()
		end
	end
	-- LightingChanged(false) follows changes to Lighting and Atmosphere properties,
	-- except GlobalShadows and fog, and to a Sky's SkyboxOrientation;
	-- LightingChanged(true) follows a Sky being added or removed and changes to its
	-- other properties. Only a value
	-- that actually changes counts, and a time change fires once, through ClockTime.
	-- Listeners start with the first LightingChanged access.
	local watched = {}
	local skyProps = {
		Lighting = {
			"Ambient",
			"Brightness",
			"ClockTime",
			"ColorShift_Bottom",
			"ColorShift_Top",
			"EnvironmentDiffuseScale",
			"EnvironmentSpecularScale",
			"ExposureCompensation",
			"ExtendLightRangeTo120",
			"GeographicLatitude",
			"LightingStyle",
			"OutdoorAmbient",
			"PrioritizeLightingQuality",
			"ShadowSoftness",
			"Outlines",
			"ShadowColor",
			"Technology",
		},
		Atmosphere = { "Color", "Decay", "Density", "Glare", "Haze", "Offset", "StartDistance" },
		Sky = {
			"CelestialBodiesShown",
			"MoonAngularSize",
			"MoonTextureContent",
			"MoonTextureId",
			"SkyboxBackContent",
			"SkyboxBk",
			"SkyboxDn",
			"SkyboxDownContent",
			"SkyboxFrontContent",
			"SkyboxFt",
			"SkyboxLeftContent",
			"SkyboxLf",
			"SkyboxRightContent",
			"SkyboxRt",
			"SkyboxUp",
			"SkyboxUpContent",
			"StarCount",
			"SunAngularSize",
			"SunTextureContent",
			"SunTextureId",
			"SkyboxOrientation",
		},
	}
	-- A Sky's SkyboxOrientation counts as a lighting change, not a sky change.
	local lightingOnly = { SkyboxOrientation = true }
	local function watchLighting(lighting)
		local function fire(sky)
			send(lighting, "LightingChanged", sky)
		end
		local links = {}
		local function follow(obj, sky)
			local last, counted = {}, {}
			for _, key in skyProps[obj.ClassName] do
				counted[key] = true
				local ok, value = pcall(function()
					return obj[key]
				end)
				if ok then
					last[key] = value
				end
			end
			links[obj] = obj.Changed:Connect(function(key)
				if not counted[key] then
					return
				end
				local value = obj[key]
				if last[key] ~= value then
					last[key] = value
					-- These signal once everything they changed has.
					if host.sunKeys[key] then
						return
					end
					fire(if lightingOnly[key] then false else sky)
				end
			end)
		end
		local function attach(child)
			if child:IsA("Sky") then
				follow(child, true)
				return true
			elseif child:IsA("Atmosphere") then
				follow(child, false)
			end
			return false
		end
		function host.sunMoved()
			fire(false)
		end
		follow(lighting, false)
		for _, child in lighting:GetChildren() do
			attach(child)
		end
		lighting.ChildAdded:Connect(function(child)
			if attach(child) then
				fire(true)
			end
		end)
		lighting.ChildRemoved:Connect(function(child)
			if links[child] then
				links[child]:Disconnect()
				links[child] = nil
			end
			if child:IsA("Sky") then
				fire(true)
			end
		end)
	end
	host.property("Lighting", "LightingChanged", function(o)
		if not watched[o] then
			watched[o] = true
			watchLighting(o)
		end
		return event(o, "LightingChanged")
	end)
	local function readExtra(obj, k) end
	local function writeExtra(obj, k, v) end
	-- The keys that writeExtra and host.deviceWrite do something for: a write of any other
	-- skips them. Whoever adds to either names its keys here.
	local extraKeys = { AssemblyLinearVelocity = true, Health = true }
	host.deviceKeys = {}
	local tracked = { CFrame = true, Size = true, Anchored = true, Shape = true, CanCollide = true, CanQuery = true, CollisionFidelity = true, PhysicsData = true }
	-- Instance methods that change the tree cannot run in a parallel phase.
	local unsafeInParallel = { Destroy = true, ClearAllChildren = true, SetAttribute = true, AddTag = true, RemoveTag = true, Clone = true }
	local function inParallel()
		return host.inParallel ~= nil and host.inParallel()
	end
	-- Thread safety and simulation access, from the API reference by way of
	-- src/members.json, for the members the tracked classes define. In a parallel
	-- phase, game code cannot call an Unsafe method, read an Unsafe property or write
	-- a property that is not Safe. In a function bound with BindToSimulation, it can
	-- use only members with simulation access, though it can parent an instance that
	-- is not yet in a DataModel, as Roblox documents. The simulator's own code is not
	-- checked, and neither are members of untracked classes or events. Roblox does not
	-- document the simulation access error; this one names the member.
	do
		local RULES = {}
		for class, list in host.decode(host.memberRules) do
			for name, code in list do
				local kind = string.sub(code, 1, 1)
				if kind == "m" or kind == "p" then
					RULES[name] = RULES[name] or {}
					table.insert(RULES[name], {
						class = class,
						method = kind == "m",
						thread = string.sub(code, 2, 2),
						sim = string.sub(code, 3, 3) == "+",
					})
				end
			end
		end
		local INTERNAL = {}
		for _, name in
			{
				"agent",
				"clientworlds",
				"pointer",
				"sides",
				"coresettings",
				"chatwindow",
				"coregui",
				"assets",
				"composition",
				"libraries",
				"links",
				"quits",
				"poses",
				"materials",
				"changes",
				"tools",
				"prompts",
				"bodies",
				"touches",
				"reads",
				"status",
				"descriptions",
				"archivable",
				"accessories",
				"dressing",
				"bodyrig",
				"testing",
				"unreleased",
				"audio",
				"hearing",
				"sounds",
				"calls",
				"capture",
				"clients",
				"collections",
				"configs",
				"constrained",
				"content",
				"csg",
				"curves",
				"datastore",
				"drawings",
				"faults",
				"values",
				"arguments",
				"fluids",
				"water",
				"swimming",
				"gamepadcursor",
				"globals",
				"handles",
				"hinges",
				"haptics",
				"images",
				"inputactions",
				"joints",
				"legacy",
				"logs",
				"matchmaking",
				"meshes",
				"modelscale",
				"movers",
				"physics",
				"platform",
				"procedural",
				"recommendations",
				"reflection",
				"retired",
				"rigs",
				"scheduler",
				"skateboards",
				"bins",
				"serialization",
				"server",
				"services",
				"stats",
				"styles",
				"videos",
				"tweens",
				"tracks",
				"welds",
				"virtualinput",
				"touchscroll",
				"voxels",
				"webstreams",
				"wraps",
				"layout",
				"texts",
				"words",
				"carets",
				"pictures",
				"views",
				"looks",
				"boards",
				"viewports",
				"embers",
				"plumes",
				"rigging",
				"clothes",
				"sparks",
				"playerscripts",
				"oldchat",
			}
		do
			INTERNAL[name] = true
		end
		local simulating = {}
		host.simulating = simulating
		local isA = get(game, "IsA")
		-- A refusal message for game code using member k of obj, or nil, and whether
		-- the rules decided: the simulator's own code always may.
		function host.guardCheck(obj, k, writing)
			local phases = host.phases
			if not phases.guarded then
				return nil, false
			end
			local co = coroutine.running()
			local parallel = phases ~= nil and phases.desynced ~= nil and phases.desynced[co] == true
			local simulation = simulating[co] == true
			if not (parallel or simulation) then
				return nil, false
			end
			local level = 3
			while host.forwarders[debug.info(level, "f")] do
				level += 1
			end
			if INTERNAL[debug.info(level, "s")] then
				return nil, true
			end
			local list = RULES[k]
			if not list then
				return nil, false
			end
			local found, unsafe, safe, sim, method = nil, false, false, false, false
			for _, rule in list do
				if isA(obj, rule.class) then
					found = found or rule.class
					unsafe = unsafe or rule.thread == "U"
					safe = safe or rule.thread == "S"
					sim = sim or rule.sim
					method = method or rule.method
				end
			end
			if not found then
				return nil, false
			elseif parallel and method and unsafe and not writing then
				return `Function {found}.{k} is not safe to call in parallel`, true, true
			elseif parallel and not method and writing and not safe then
				return `Property {found}.{k} is not safe to write in parallel`
			elseif parallel and not method and unsafe then
				return `Property {found}.{k} is not safe to read in parallel`
			elseif simulation and not sim then
				if k == "Parent" and writing and not get(obj, "FindFirstAncestorWhichIsA")(obj, "DataModel") then
					return nil, true
				end
				return `{found}.{k} has no simulation access, so a function bound with BindToSimulation cannot use it`,
					true,
					method
			end
			return nil, true
		end
	end
	-- The properties host.default answers for.
	local defaultKeys = { PredictionMode = true }
	host.defaultKeys = defaultKeys
	function host.defaultsFor(keys)
		for _, k in keys do
			defaultKeys[k] = true
		end
		table.clear(host.routes)
	end
	mt.__index = function(obj, k)
		if unsafeInParallel[k] and inParallel() then
			return function()
				error(`Function Instance.{k} is not safe to call in parallel`, 2)
			end
		end
		local refusal, _, method = host.guardCheck(obj, k, false)
		if refusal and method then
			return function()
				error(refusal, 2)
			end
		elseif refusal then
			error(refusal, 2)
		end
		if k == "ClockTime" and obj.ClassName == "Lighting" then
			local ok, value = pcall(get, obj, k)
			if ok then
				return value
			end
			local h, m, s = string.match(obj.TimeOfDay, "(%d+):(%d+):(%d+)")
			return if h then tonumber(h) + tonumber(m) / 60 + tonumber(s) / 3600 else 14
		end
		if k == "Terrain" and obj.ClassName ~= "Workspace" then
			local child = obj:FindFirstChild(k)
			if child then
				return child
			end
		end
		if k == "Enabled" and obj:IsA("BaseScript") then
			return not obj.Disabled
		end
		local old = removed[obj]
		if old then
			if k == "Parent" then
				return nil
			end
			if old.WorldPivot and k == "GetPivot" then
				return function()
					return old.WorldPivot
				end
			end
			if old.WorldPivot and k == "PivotTo" then
				return function(_, cf)
					old.WorldPivot = cf
				end
			end
			if k == "Destroy" then
				return destroy
			end
		end
		if (k == "AddTag" or k == "RemoveTag" or k == "HasTag") and obj.ClassName == "CollectionService" then
			return if k == "AddTag" then tag elseif k == "HasTag" then has else untag
		end
		if k == "AddTag" then
			return addTag
		end
		if k == "RemoveTag" then
			return removeTag
		end
		if k == "Position" and isPart(obj) then
			return get(obj, "CFrame").Position
		end
		if k == "Destroy" then
			return destroy
		end
		if k == "ClearAllChildren" then
			return clear
		end
		if k == "SetAttribute" then
			return attr
		elseif k == "GetAttribute" then
			return host.getAttribute
		elseif k == "GetAttributes" then
			return host.getAttributes
		elseif k == "Clone" then
			return host.clone
		end
		local extra = readExtra(obj, k)
		if extra ~= nil then
			if extra == host.derivedNil then
				return nil
			end
			return extra
		end
		if defaultKeys[k] then
			local default = host.default(obj, k)
			if default ~= nil then
				return default
			end
		end
		return get(obj, k)
	end
	mt.__newindex = function(obj, k, v)
		local phases = host.phases
		if phases and phases.guarded then
			local refusal, decided = host.guardCheck(obj, k, true)
			if refusal then
				error(refusal, 2)
			elseif not decided and inParallel() then
				error(`Property {obj.ClassName}.{k} is not safe to write in parallel`, 2)
			end
		end
		local old = removed[obj]
		if k == "Parent" and v and not old and host.hasLeft and host.hasLeft(obj) and get(obj, k) == nil then
			error(`The Parent property of {obj.Name} is locked, current parent: NULL, new parent {v.Name}`, 0)
		end
		if k == "Team" and v and host.hasLeft(obj) and get(obj, "Parent") == nil then
			error(`Failed to set {obj.Name}'s team because the player left the game`, 0)
		end
		if k == "Team" and typeof(v) == "Instance" and v:IsA("Team") and not v:FindFirstAncestorOfClass("Teams") and obj:IsA("Player") then
			error("Setting Player.Team failed because team must be a child of the Teams service", 0)
		end
		if old then
			if k == "Parent" then
				if v == nil then
					return
				end
				error(
					`The Parent property of {obj.Name} is locked, current parent: NULL, new parent {if typeof(v) == "Instance" then v.Name else tostring(v)}`,
					0
				)
			end
		end
		if k == "Enabled" and obj:IsA("BaseScript") then
			obj.Disabled = not v
			return
		end
		if (k == "ClockTime" or k == "TimeOfDay") and obj.ClassName == "Lighting" then
			setClock(obj, k, v)
			return
		end
		local spun = k == "AssemblyAngularVelocity" and signals[obj] and obj[k]
		if
			host.deviceKeys[k]
			and host.deviceWrite
			and (k ~= "Parent" or host.classOf(obj) == "AdPortal")
			and host.deviceWrite(obj, k, v)
		then
			if spun then
				onQuery(obj, k)
				if spun ~= v then
					host.announce(obj, k, v, spun)
				end
			else
				changed(obj, k)
			end
			return
		end
		local kept, was = signals[obj] and host.keptKeys[k], nil
		if kept then
			kept = obj:IsA(kept)
			was = if kept then obj[k] else nil
		end
		if extraKeys[k] and writeExtra(obj, k, v) then
			if kept and obj[k] ~= was then
				host.announce(obj, k, v, was)
			end
			return
		end
		if (k == "Position" or k == "CFrame") and isPart(obj) then
			local alone = k == "Position"
			if alone then
				k = "CFrame"
				v = CFrame.new(v) * get(obj, "CFrame").Rotation
			end
			if typeof(v) == "CFrame" and host.weldWrite(obj, v, alone) then
				return
			end
		end
		local oldParent, tagged
		if k == "Parent" then
			oldParent = obj.Parent
			if oldParent == v or host.interrupts(obj, v) then
				return
			end
			host.moving[obj] = true
			local untagged
			if watching then
				local before = obj:FindFirstAncestorOfClass("DataModel")
				local after = v and (if v.ClassName == "DataModel" then v else v:FindFirstAncestorOfClass("DataModel"))
				if before ~= after then
					untagged = before and tagger(before, false)
					tagged = after and tagger(after, true)
				end
			end
			if oldParent then
				host.leaving(obj, oldParent, v, untagged)
			end
		end
		if k == "Character" and host.assignCharacter and host.assignCharacter(obj, v) then
			return
		end
		-- A write of the value a property already has tells nobody.
		local known, prior = false, nil
		if (signals[obj] or host.compared[k]) and k ~= "Parent" then
			known, prior = pcall(get, obj, k)
		end
		-- Nor does it replicate, so a client keeps what it changed.
		local same = false
		local sent = host.replicate and (k == "Parent" or host.sentOn(obj, k))
		if not known and k ~= "Parent" and (sent or host.placing[k] and host.laidOut(obj)) then
			same, prior = pcall(get, obj, k)
		elseif known then
			same = true
		end
		set(obj, k, v)
		-- A number or the like that was there already is there still.
		same = same and (type(v) ~= "userdata" and prior == v or prior == get(obj, k))
		if sent and not same then
			host.replicate(obj, k)
		end
		if k == "Parent" then
			reparent(obj)
			host.rehome(obj, v)
			host.moved(obj, oldParent, v, tagged)
			host.moving[obj] = nil
			host.adopt(obj, oldParent)
		elseif active and tracked[k] and not old and isPart(obj) then
			mark(obj)
		end
		if host.copies[obj] then
			host.overridden(obj, k)
		end
		if k == "CFrame" then
			onQuery(obj, "Position")
		end
		onQuery(obj, k, same)
		if signals[obj] and not (known and (same or prior == get(obj, k))) then
			host.announce(obj, k, v, prior)
		end
		local hook = after[k]
		if hook then
			hook(obj, v, oldParent, known and prior == get(obj, k))
		end
	end
	-- Places one part and nothing joined to it. Quietly, its signals stay silent.
	function host.place(p, cf, quiet)
		local prior = get(p, "CFrame")
		cf = host.math.stored("part", cf)
		if prior == cf then
			return
		end
		set(p, "CFrame", cf)
		if host.replicate then
			host.replicate(p, "CFrame")
		end
		if active then
			mark(p)
		end
		if host.copies[p] then
			host.overridden(p, "CFrame")
		end
		onQuery(p, "Position")
		onQuery(p, "CFrame")
		if signals[p] and not quiet then
			host.announce(p, "CFrame", cf, prior)
		end
		if after.CFrame then
			after.CFrame(p, cf)
		end
	end
	-- Computed paths with Blocked or Unblocked listeners are checked again four
	-- times a second of virtual time while the listeners stay connected.
	local watched, watcher, since = setmetatable({}, { __mode = "k" }), nil, 0
	local function watch()
		if watcher then
			return
		end
		watcher = heartbeat:Connect(function(dt)
			since += dt
			if since < 0.25 - 1e-6 then
				return
			end
			since = 0
			local any = false
			for path, st in watched do
				if host.isDestroyed(path) then
					watched[path], host.pinned[path] = nil, nil
				elseif st.Blocked:active() or st.Unblocked:active() then
					any = true
					st.check()
				end
			end
			if not any then
				watcher:Disconnect()
				watcher = nil
			end
		end)
	end
	do
		-- A search weighs ground by what it is made of, or by the label of the
		-- PathfindingModifier on a part that lies there. A PassThrough modifier opens
		-- what is solid inside its part. PathfindingLinks join their attachments, both
		-- ways when IsBidirectional, at the cost of their Label (1 by default).
		local function costOf(costs, key)
			local c = costs and costs[key]
			-- One below zero, or no number, does not count.
			return if type(c) == "number" and c >= 0 then c else nil
		end
		-- Ground is told apart by its material and by the labels of modifiers, which share
		-- their names. Materials are told to the search from the first path on.
		-- Of materials that end at the same height the later one here is the ground, in a
		-- ring that starts anew after Ice, as measured in Studio.
		local areas, areaNames, painted = {}, {}, false
		for name in
			string.gmatch(
				[[
				Plastic Glacier Mud Grass Slate WoodPlanks Foil Granite Sandstone Water Rubber
				Cobblestone Brick Sand Ground Snow ClayRoofTiles ForceField Metal Leather Fabric
				Rock CrackedLava Wood Ice Limestone CorrodedMetal LeafyGrass CeramicTiles
				Cardboard RoofShingles Concrete Plaster SmoothPlastic Carpet DiamondPlate Salt
				Air Neon Marble Asphalt Glass Basalt Pebble Pavement]],
				"%a+"
			)
		do
			areas[name] = if areaNames[0] then #areaNames + 1 else 0
			areaNames[areas[name]] = name
		end
		local function areaOf(name)
			local area = areas[name]
			if not area then
				area = #areaNames + 1
				areas[name], areaNames[area] = area, name
			end
			return area
		end
		function host.paintPart(id, p)
			if painted and not terrainParts[id] then
				host.paint(id, areaOf(p.Material.Name))
			end
		end
		host.watchChanges(function(o, key)
			if key == "Material" and painted and o:IsA("BasePart") then
				local id = ids[o] or host.own.ids[o]
				if id then
					host.paintPart(id, o)
				end
			end
		end, { Material = true })
		-- Every path keeps the zones it was made with, so those that find the same ones
		-- share a list of them.
		local zones = {}
		local function sameZones(now)
			if #now ~= #zones then
				return false
			end
			for i, zone in now do
				local was = zones[i]
				for key, value in zone do
					if was[key] ~= value then
						return false
					end
				end
			end
			return true
		end
		local function pathOptions(costs, climb)
			if not painted then
				painted = true
				-- Terrain has the number of its material, from 2^31.
				for i, name in host.terrain.materials do
					host.paint(2147483647 + i, areaOf(name))
				end
				for _, all in { parts, host.own.parts } do
					for id, p in all do
						host.paintPart(id, p)
					end
				end
			end
			local opts = { areas = {}, regions = {}, links = {}, water = {} }
			for id, mat in terrainParts do
				if mat == Enum.Material.Water then
					table.insert(opts.water, id)
				end
			end
			if climb then
				opts.trusses, opts.climb = {}, costOf(costs, "Climb") or 1
				for _, p in parts do
					if p.ClassName == "TrussPart" and p.CanCollide then
						table.insert(opts.trusses, ids[p])
					end
				end
			end
			opts.jump = costOf(costs, "Jump")
			for key in costs or {} do
				if type(key) == "string" then
					opts.areas[areaOf(key)] = costOf(costs, key)
				end
			end
			for _, d in world:GetDescendants() do
				if d.ClassName == "PathfindingModifier" then
					-- As in Studio, one on a model or a folder does nothing.
					local p = d.Parent
					if p and p:IsA("BasePart") then
						table.insert(
							opts.regions,
							{ cf = p.CFrame, size = p.Size, kind = shape(p), area = areaOf(d.Label), pass = d.PassThrough }
						)
					end
				elseif d.ClassName == "PathfindingLink" and d.Attachment0 and d.Attachment1 then
					local c = costOf(costs, d.Label) or 1
					if c < math.huge then
						local a, b = d.Attachment0.WorldPosition, d.Attachment1.WorldPosition
						table.insert(
							opts.links,
							{ a = a, b = b, cost = c, label = d.Label, both = d.IsBidirectional }
						)
					end
				end
			end
			if sameZones(opts.regions) then
				opts.regions = zones
			else
				zones = opts.regions
			end
			return opts
		end
		-- CreatePath returns a Path instance; its state lives in host.paths.
		host.paths = setmetatable({}, { __mode = "k" })
		method("PathfindingService", "CreatePath", function(_, o)
			o = o or {}
			-- Connecting a listener starts the checks, from what is blocked by then.
			-- What the path's state holds must not hold the path, or it would stay for good.
			local st
			local mine = setmetatable({}, { __mode = "v" })
			local function event()
				local s = signal()
				local connect = s.Connect
				function s:Connect(fn)
					if not (st.Blocked:active() or st.Unblocked:active()) then
						st.check(true)
					end
					local c = connect(self, fn)
					if mine[1] then
						host.pinned[mine[1]] = true
					end
					local cut = c.Disconnect
					function c:Disconnect()
						cut(self)
						local path = mine[1]
						if path and not (st.Blocked:active() or st.Unblocked:active() or path.Parent) then
							host.pinned[path] = nil
						end
					end
					watch()
					return c
				end
				return s
			end
			local costs = o.Costs
			if costs ~= nil and type(costs) ~= "table" then
				error(`Costs must be a table, got {typeof(costs)}`, 2)
			end
			local path = Instance.new("Path")
			mine[1] = path
			-- Like some other objects an engine method makes, it has no name of its own.
			path.Name = "Instance"
			-- The docs give AgentRadius as 2 by default, but Studio's paths are those of 1.
			local radius, height = o.AgentRadius or 1, o.AgentHeight or 5
			st = {
				o = o,
				costs = costs,
				status = Enum.PathStatus.NoPath,
				Blocked = event(),
				Unblocked = event(),
				waypoints = {},
				blocked = {},
				opts = {},
				radius = radius,
				height = height,
				jump = o.AgentCanJump ~= false,
				climb = o.AgentCanClimb == true,
			}
			-- As in Studio, a waypoint is blocked when the ground there is gone or
			-- covered: what stands between two waypoints does not count, and neither
			-- does what the agent could step on.
			function st.isBlocked(j)
				local at = st.waypoints[j].Position
				ensureGrid(at, at, 8)
				return not host.pathStands(at, st.radius, st.height, st.opts)
			end
			-- Blocked and Unblocked count waypoints from 0 but name the one after, so a
			-- blocked waypoint 6 fires 7 and the last one never fires.
			function st.check(quiet)
				flush()
				local blocked = st.blocked
				for j = 2, #st.waypoints - 1 do
					local now = st.isBlocked(j)
					if now ~= (blocked[j] == true) then
						blocked[j] = now or nil
						if quiet then
							continue
						elseif now then
							st.Blocked:fire(j + 1)
						else
							st.Unblocked:fire(j + 1)
						end
					end
				end
			end
			host.paths[path] = st
			return path
		end)
		local function stateOf(path)
			return host.paths[path] or error("This Path was not made by PathfindingService:CreatePath", 3)
		end
		for _, name in { "Blocked", "Unblocked" } do
			host.property("Path", name, function(path)
				local st = host.paths[path]
				return st and st[name]
			end)
		end
		method("Path", "ComputeAsync", function(path, a, b)
			local st = stateOf(path)
			local o = st.o
			flush()
			-- It takes a while in Studio, so it finds what was filled just before.
			host.settleTerrain()
			ensureGrid(a, b, 64)
			stats.paths += 1
			local opts = pathOptions(st.costs, st.climb)
			st.opts = opts
			local spacing = o.WaypointSpacing or 4
			local waypoints = host.path(a, b, st.radius, st.height, st.jump, spacing, opts)
			st.waypoints = waypoints
			st.status = if #waypoints > 0 then Enum.PathStatus.Success else Enum.PathStatus.NoPath
			st.blocked = {}
			if #waypoints > 0 then
				stats.routes += 1
				watched[path] = st
				if st.Blocked:active() or st.Unblocked:active() then
					watch()
				end
			else
				watched[path] = nil
			end
			for _, pt in waypoints do
				if pt.link then
					local l = opts.links[pt.link]
					pt.Action, pt.Label = Enum.PathWaypointAction.Custom, if l then l.label else "Climb"
				elseif pt.jump then
					pt.Action, pt.Label = Enum.PathWaypointAction.Jump, "Jump"
				else
					pt.Action, pt.Label = Enum.PathWaypointAction.Walk, areaNames[pt.area]
				end
			end
		end)
		method("Path", "CheckOcclusionAsync", function(path, start)
			local st = stateOf(path)
			if type(start) ~= "number" then
				error(`Unable to cast {typeof(start)} to int`, 2)
			end
			start = math.floor(start)
			if start < 0 or start > #st.waypoints then
				error("Start point value is invalid", 2)
			end
			env.task.wait()
			flush()
			-- The start counts from 0 and the result from 1.
			for j = start + 1, #st.waypoints do
				if st.isBlocked(j) then
					return j
				end
			end
			return -1
		end)
		method("Path", "GetWaypoints", function(path)
			local list = {}
			for i, pt in stateOf(path).waypoints do
				list[i] = env.PathWaypoint.new(pt.Position, pt.Action, pt.Label)
			end
			return list
		end)
		-- FindPathAsync computes a path for a regular-sized character: CreatePath's defaults.
		method("PathfindingService", "FindPathAsync", function(service, start, finish)
			for _, v in { start, finish } do
				if typeof(v) ~= "Vector3" then
					error(`Unable to cast {typeof(v)} to Vector3`, 2)
				end
			end
			local path = service:CreatePath()
			path:ComputeAsync(start, finish)
			return path
		end)
	end
	local headless = env.headless
	-- Local test transport only. A missing fixture must never contact the network.
	-- headless.http(method, url, body, headers) returns a body string for a 200 OK, or a
	-- response table {StatusCode, StatusMessage, Headers, Body}; raising fails the request.
	-- Requests are appended to headless.httpRequests. Each call yields one frame.
	headless.httpRequests = {}
	local sent = { external = {}, cloud = {} }
	-- Standard reason phrases for a fixture reply without a StatusMessage.
	local REASONS = {
		[200] = "OK",
		[201] = "Created",
		[202] = "Accepted",
		[204] = "No Content",
		[301] = "Moved Permanently",
		[302] = "Found",
		[304] = "Not Modified",
		[400] = "Bad Request",
		[401] = "Unauthorized",
		[403] = "Forbidden",
		[404] = "Not Found",
		[405] = "Method Not Allowed",
		[409] = "Conflict",
		[429] = "Too Many Requests",
		[500] = "Internal Server Error",
		[502] = "Bad Gateway",
		[503] = "Service Unavailable",
		[504] = "Gateway Timeout",
	}
	-- A Secret hides its value from scripts. HTTP methods take one as the URL or
	-- a header value and give the fixture the value itself.
	local secretMethods = {}
	local makeSecret, secretOf = host.datatype("Secret", {
		index = function(_, key)
			return secretMethods[key] or error(`{tostring(key)} is not a valid member of Secret`, 0)
		end,
		eq = function(a, b)
			return rawequal(a, b)
		end,
		tostring = function()
			return "Secret"
		end,
	})
	local function join(name, before)
		return function(secret, text)
			local state = secretOf(secret)
			if not state then
				error(`Expected ':' not '.' calling member function {name}`, 2)
			elseif type(text) ~= "string" and type(text) ~= "number" then
				error(`Unable to cast {typeof(text)} to string`, 2)
			end
			text = tostring(text)
			return makeSecret({ value = if before then text .. state.value else state.value .. text })
		end
	end
	secretMethods.AddPrefix, secretMethods.addPrefix = join("AddPrefix", true), join("addPrefix", true)
	secretMethods.AddSuffix, secretMethods.addSuffix = join("AddSuffix", false), join("addSuffix", false)
	local function reveal(v)
		local state = secretOf(v)
		return if state then state.value else v
	end
	-- Secrets come from headless.secrets, keyed by name, on the server only.
	method("HttpService", "GetSecret", function(service, key)
		if type(key) ~= "string" then
			error(`Unable to cast {typeof(key)} to string`, 2)
		end
		-- A client finds none.
		local value = if service.Parent == game then (headless.secrets or {})[key] else nil
		if type(value) ~= "string" then
			error("Can't find secret with given key", 2)
		end
		return makeSecret({ value = value })
	end)
	local function request(service, verb, url, body, headers)
		if service.Parent ~= game then
			error("Http requests can only be executed by game server", 3)
		end
		url = reveal(url)
		if headers then
			local plain = {}
			for k, v in headers do
				plain[k] = reveal(v)
			end
			headers = plain
		end
		if url == nil then
			error("Argument 1 missing or nil", 0)
		elseif url == "" then
			error("Empty URL", 0)
		elseif not headless.http and type(url) == "string" and not string.match(string.lower(url), "^https?://") then
			error("URL must be http", 0)
		end
		if not headless.http then
			host.limit("missingHttpFixture")
		end
		assert(headless.http, "No headless.http fixture for " .. verb)
		-- 500 external and 2500 Open Cloud requests per rolling minute. Open Cloud
		-- takes HTTPS only, no ".." in the path, and only the x-api-key and
		-- content-type headers.
		local lower = if type(url) == "string" then url:lower() else ""
		local cloud = lower:match("^https?://apis%.roblox%.com$") ~= nil
			or lower:match("^https?://apis%.roblox%.com[/:?]") ~= nil
		if cloud then
			if not lower:match("^https://") then
				error("Open Cloud requests must use HTTPS", 3)
			elseif (lower:match("^https://[^/]*(/[^?#]*)") or ""):find("..", 1, true) then
				error("Open Cloud URLs cannot contain '..'", 3)
			end
			for key in headers or {} do
				local name = tostring(key):lower()
				if name ~= "x-api-key" and name ~= "content-type" then
					error(`Header "{key}" is not allowed for Open Cloud requests`, 3)
				end
			end
		end
		local window, now = if cloud then sent.cloud else sent.external, env.time()
		while window[1] and window[1] <= now - 60 do
			table.remove(window, 1)
		end
		if #window >= (if cloud then 2500 else 500) then
			error(if cloud then "Number of Open Cloud requests exceeded limit" else "Number of requests exceeded limit", 3)
		end
		table.insert(window, now)
		local copy = table.clone(headers or {})
		table.insert(headless.httpRequests, { method = verb, url = url, body = body, headers = copy })
		env.task.wait()
		local reply = headless.http(verb, url, body, table.clone(copy))
		if type(reply) ~= "table" then
			local text = if reply == nil then "" else tostring(reply)
			return { Success = true, StatusCode = 200, StatusMessage = "OK", Headers = {}, Body = text }
		end
		local code = reply.StatusCode or 200
		return {
			Success = code >= 200 and code <= 299,
			StatusCode = code,
			StatusMessage = reply.StatusMessage or REASONS[code] or "",
			Headers = table.clone(reply.Headers or {}),
			Body = reply.Body or "",
		}
	end
	-- GetAsync and PostAsync return the body and raise on a status outside 200-299.
	local function body(response)
		if not response.Success then
			error(`HTTP {response.StatusCode} ({response.StatusMessage})`, 3)
		end
		return response.Body
	end
	local contentTypes = {
		ApplicationJson = "application/json",
		ApplicationXml = "application/xml",
		ApplicationUrlEncoded = "application/x-www-form-urlencoded",
		TextPlain = "text/plain",
		TextXml = "text/xml",
	}
	method("HttpService", "GetAsync", function(service, url, _, headers)
		return body(request(service, "GET", url, nil, headers))
	end)
	method("HttpService", "PostAsync", function(service, url, data, contentType, _, headers)
		local all = table.clone(headers or {})
		local kind = contentType or Enum.HttpContentType.ApplicationJson
		all["Content-Type"] = all["Content-Type"] or contentTypes[kind.Name]
		return body(request(service, "POST", url, data, all))
	end)
	-- Checks RequestAsync options, as CreateWebStreamClient does too, and returns the method.
	do
		local options = { Url = true, Method = true, Headers = true, Body = true, Compress = true, Timeout = true }
		local locked = { ["user-agent"] = true, ["roblox-id"] = true, ["content-length"] = true }
		function host.checkRequest(o)
			if type(o) ~= "table" then
				error(`Unable to cast {typeof(o)} to Dictionary`, 3)
			end
			for key in o do
				if not options[key] then
					error(`Unrecognized request option {key}`, 3)
				end
			end
			if o.Url == nil then
				error("Invalid request options", 3)
			elseif type(reveal(o.Url)) ~= "string" then
				error("Invalid URL type, URL should be a string or secret.", 3)
			elseif not reveal(o.Url):lower():match("^https?://") then
				error("URL must be http", 3)
			end
			local verb = o.Method or "GET"
			if type(verb) ~= "string" then
				error("Invalid request options, Method should be a string", 3)
			end
			if o.Body ~= nil and (verb:upper() == "GET" or verb:upper() == "HEAD") then
				error(`Invalid request options, Body should be empty for 'GET' or 'HEAD' method`, 3)
			end
			if o.Body ~= nil and type(o.Body) ~= "string" then
				error("Invalid request options, Body should be a string", 3)
			end
			if o.Headers ~= nil and type(o.Headers) ~= "table" then
				error("Invalid request options, Headers should be a table", 3)
			end
			for key in o.Headers or {} do
				if locked[tostring(key):lower()] then
					error(`Header "{key}" is not allowed!`, 3)
				end
			end
			if o.Timeout ~= nil and (type(o.Timeout) ~= "number" or o.Timeout <= 0 or o.Timeout > 120) then
				error("Timeout value must be greater than 0 and no greater than 120 seconds.", 3)
			end
			if
				o.Compress ~= nil
				and (typeof(o.Compress) ~= "EnumItem" or o.Compress.EnumType ~= Enum.HttpCompression)
			then
				error("Invalid request options, Compress should be an HttpCompression", 3)
			end
			return verb
		end
	end
	host.reveal, host.httpReasons = reveal, REASONS
	method("HttpService", "RequestAsync", function(service, o)
		local verb = host.checkRequest(o)
		return request(service, verb, o.Url, o.Body, o.Headers)
	end)
	-- Every byte that is not an ASCII letter or digit becomes %XX, as Roblox encodes.
	method("HttpService", "UrlEncode", function(_, input)
		if input == nil then
			error("Argument 1 missing or nil", 2)
		elseif type(input) ~= "string" and type(input) ~= "number" then
			error(`Unable to cast {typeof(input)} to string`, 2)
		end
		return (tostring(input):gsub("[^%w]", function(c)
			return string.format("%%%02X", string.byte(c))
		end))
	end)
	-- Debris removes what is due once the frame's threads have resumed, before Heartbeat.
	do
		local waiting = {}
		local function sweep()
			local now, due = host.clock() + 1e-7, {}
			for i = #waiting, 1, -1 do
				if waiting[i].at <= now then
					table.insert(due, 1, table.remove(waiting, i))
				end
			end
			if #waiting == 0 then
				host.phases.sweep = nil
			end
			table.sort(due, function(a, b)
				return if a.at ~= b.at then a.at < b.at else a.turn < b.turn
			end)
			for _, item in due do
				if item.o.ClassName ~= "Terrain" then
					item.o:Destroy()
				end
			end
		end
		local turn = 0
		method("Debris", "AddItem", function(_, o, delay)
			if not o then
				return
			end
			turn += 1
			table.insert(waiting, { o = o, at = host.clock() + (tonumber(delay) or 10), turn = turn })
			host.phases.sweep = sweep
		end)
	end
	-- State for live instances. Keys stay strong: an instance can be reached
	-- again through the tree after Lua drops every reference to its userdata.
	local function perInstance()
		return {}
	end
	local vel, rigs, owners = perInstance(), {}, perInstance()
	local V = Vector3.new
	local zero = Vector3.zero
	local up = Vector3.yAxis
	local flat = V(1, 0, 1)
	-- A model pivots on its primary part's pivot, else on WorldPivot. A new model has
	-- none and pivots on the center of its parts' world-aligned bounds until the pivot
	-- is first set, by a script, PivotTo or MoveTo. WorldPivot is kept as the model's
	-- own property, so clones keep it.
	local function worldPivot(model)
		local ok, cf = pcall(get, model, "WorldPivot")
		return if ok then cf else nil
	end
	local function pivot(model, ignorePrimary, fresh)
		local primary = not ignorePrimary and model.PrimaryPart
		if primary then
			return primary.CFrame * primary.PivotOffset
		end
		local fixed = not fresh and worldPivot(model)
		if fixed then
			return fixed
		end
		local turn = host.modelTurn(model, true, fresh)
		local lo, hi = host.spreadBelow(model, host.boxOf, turn)
		return if lo then turn * CFrame.new((lo + hi) / 2) else CFrame.identity
	end
	-- The way a model's box is turned: with its PrimaryPart, else with the pivot a script
	-- set, else with the part whose world-aligned box covers the most ground, the first of
	-- equal ones.
	function host.modelTurn(model, asPivot, fresh)
		local primary = model.PrimaryPart
		local fixed = not primary and not fresh and worldPivot(model)
		if fixed then
			return fixed.Rotation
		end
		if primary then
			-- A box turns with the primary part's pivot, and WorldPivot with the part.
			return (if asPivot then primary.CFrame else primary.CFrame * primary.PivotOffset).Rotation
		end
		local widest = host.widestBelow(model, host.boxOf)
		return if widest then widest.Rotation else CFrame.identity
	end
	function host.modelParts(model)
		local list = {}
		for _, p in model:GetDescendants() do
			if isPart(p) then
				table.insert(list, p)
			end
		end
		return list
	end
	-- Models from files older than pivots get the one they would have now, for good.
	function host.fixPivots(models)
		local now = {}
		for i, m in models do
			now[i] = pivot(m, true, true)
		end
		for i, m in models do
			host.rawSet(m, "WorldPivot", now[i])
		end
	end
	method("Model", "GetPivot", function(model)
		return pivot(model)
	end)
	method("Model", "PivotTo", function(model, cf)
		host.moveAssemblies(host.modelParts(model), cf * pivot(model):Inverse())
		model.WorldPivot = cf
	end)
	local function vector(v)
		if v == nil then
			error("Argument 1 missing or nil", 3)
		elseif typeof(v) ~= "Vector3" then
			error(`Unable to cast {if type(v) == "number" then "double" else typeof(v)} to Vector3`, 3)
		end
		return v
	end
	-- It moves the parts and leaves a set WorldPivot where it is.
	method("Model", "TranslateBy", function(model, delta)
		vector(delta)
		host.moveRoots(host.modelParts(model), function(p)
			return p.CFrame + delta
		end)
	end)
	-- The highest top among other parts and terrain that the model's parts
	-- would overlap after moving by offset, or nil when nothing is in the way. `solid`
	-- leaves out parts that do not collide, and "both" those that the part would not
	-- collide with.
	local function obstruction(list, own, offset, solid)
		local highest
		for _, p in list do
			local cf, size = p.CFrame + offset, (p.Size - Vector3.one * 0.02):Max(Vector3.zero)
			ensureGrid(cf.Position, cf.Position, size.Magnitude / 2)
			for _, id in host.overlap(cf, size, shape(p)) do
				local other, mat = parts[id], terrainParts[id]
				local y
				local free = solid and other and not (mat or other.CanCollide)
				if solid == "both" and other then
					free = free or not p.CanCollide or not host.collidable(host.groupOf(p), if mat then "Default" else host.groupOf(other))
				end
				if mat then
					y = if free or mat == Enum.Material.Water then nil else host.terrainTop(id, cf, size)
				elseif other and not own[other] and other.Parent and not free then
					y = top(other.CFrame, other.Size)
				end
				if y and (not highest or y > highest) then
					highest = y
				end
			end
		end
		return highest
	end
	-- How high a part has to go to stand on what it is in, if it is in anything but its model.
	function host.clearTop(model, part)
		local own = {}
		for _, p in host.modelParts(model) do
			own[p] = true
		end
		flush()
		local rise, highest = 0, nil
		for _ = 1, 100 do
			local now = obstruction({ part }, own, Vector3.yAxis * rise, true)
			if not now then
				break
			end
			highest = if highest then math.max(now, highest + 0.01) else now
			rise = highest + part.Size.Y / 2 - part.Position.Y
		end
		return highest
	end
	-- The primary part, or the root part, moves to the position. While anything is in
	-- the way the model rises onto the highest obstruction. Only models in a Workspace
	-- move, as in Roblox; orientation is kept.
	method("Model", "MoveTo", function(model, position)
		vector(position)
		local ws = model:FindFirstAncestorOfClass("Workspace")
		local list = host.modelParts(model)
		if not ws or #list == 0 then
			return
		end
		local own = {}
		for _, p in list do
			own[host.original and host.original(p) or p] = true
		end
		flush()
		local offset = position - pivot(model).Position
		for _ = 1, 100 do
			local highest = obstruction(list, own, offset, "both")
			if not highest then
				break
			end
			local bottom = math.huge
			for _, p in list do
				bottom = math.min(bottom, p.CFrame.Y + offset.Y - halfHeight(p.CFrame, p.Size))
			end
			offset += Vector3.new(0, math.max(highest - bottom, 0.01), 0)
		end
		for _, p in list do
			host.place(p, p.CFrame + offset)
		end
		if not model.PrimaryPart then
			-- A pivot that follows the parts has moved with them already, and Studio
			-- moves it once more.
			model.WorldPivot = pivot(model) + offset
		end
	end)
	-- Destroys every joint and WeldConstraint attached to the model's parts, wherever it
	-- is kept. A Humanoid in the model that requires its neck dies at the next step. Only models in a
	-- Workspace have active joints, so elsewhere nothing changes, as in Roblox.
	-- With rig, the character's own AnimationConstraints and BallSocketConstraints
	-- between its parts break too.
	function host.breakJoints(model, rig)
		local ws = model:FindFirstAncestorOfClass("Workspace")
		if not ws then
			return
		end
		local own = {}
		for _, p in host.modelParts(model) do
			own[p] = true
		end
		local joints = {}
		local function scan(root)
			for _, o in root:GetDescendants() do
				-- Joints that hold nothing, disabled or without one of their parts, stay.
				if (o:IsA("JointInstance") or o:IsA("WeldConstraint")) and o.Enabled then
					local a, b = o.Part0, o.Part1
					if a and b and (own[a] or own[b]) and a:IsDescendantOf(ws) and b:IsDescendantOf(ws) then
						joints[o] = true
					end
				end
			end
		end
		if rig then
			for _, o in model:GetDescendants() do
				local class = o.ClassName
				if class == "AnimationConstraint" then
					local a, b = o.Attachment0, o.Attachment1
					a, b = a and a:FindFirstAncestorWhichIsA("BasePart"), b and b:FindFirstAncestorWhichIsA("BasePart")
					if own[a] and own[b] then
						joints[o] = true
					end
				end
			end
		end
		scan(ws)
		local data = ws.Parent
		local service = data and data:FindService("JointsService")
		if service then
			scan(service)
		end
		for joint in joints do
			joint:Destroy()
		end
	end
	-- With BreakJointsOnDeath, every joint on a dead character's parts breaks, and they
	-- fall apart, all colliding. The ball sockets of its body stay, disabled. Without it,
	-- the AnimationConstraints are disabled instead and the ball sockets hold the body.
	-- Joints break where the body is simulated. One that is anchored stays whole until it
	-- is let go, and one a client simulates falls apart there alone, until the server
	-- has it back.
	host.whole, host.broken = {}, {}
	local function keptWhole(h, root)
		local r = rigs[h]
		if not (h.BreakJointsOnDeath and root and isPart(root)) or not r or r.by == "player" then
			return nil
		elseif r.by == "server" and not host.whole[h] then
			return nil
		end
		if host.isGrounded(root) then
			-- What is let go again is the server's at first.
			host.forgetOwner(host.assembly(root))
			return "held"
		end
		return host.simulator and host.simulator(root)
	end
	local function fall(h, by)
		if type(by) ~= "table" then
			return
		end
		-- It hears of the death, and of what else that changed, with the next frame.
		local model = h.Parent
		host.tell(by, function()
			local copy = by.forward[model]
			if copy then
				host.stray(by, model)
				host.onCopy(copy, function()
					host.breakJoints(copy, true)
				end)
			end
		end)
	end
	local fallen, again = setmetatable({}, { __mode = "k" }), {}
	host.again = again
	function host.settleDead()
		for h in again do
			again[h] = nil
			if h.Parent and h.BreakJointsOnDeath and rigs[h] and rigs[h].state == Enum.HumanoidStateType.Dead then
				host.die(h)
			end
		end
		for h, by in host.whole do
			local model = h.Parent
			if not model or h.Health > 0 then
				host.whole[h] = nil
				continue
			end
			local now = keptWhole(h, model:FindFirstChild("HumanoidRootPart"))
			if now == by then
				continue
			end
			if type(by) == "table" then
				host.unstray(by, model)
			end
			host.whole[h] = now or nil
			if now then
				fall(h, now)
			else
				host.die(h)
			end
		end
	end
	-- Only a body that has, or once had, a head and a torso falls apart.
	local bodied = setmetatable({}, { __mode = "k" })
	function host.bodied(h)
		local model = h.Parent
		if model and not bodied[h] then
			bodied[h] = model:FindFirstChild("Head") ~= nil
				and (model:FindFirstChild("Torso") or model:FindFirstChild("UpperTorso")) ~= nil
		end
		return bodied[h]
	end
	function host.die(h)
		local model = h.Parent
		local held = model:FindFirstChild("HumanoidRootPart")
		if h.BreakJointsOnDeath and held and isPart(held) then
			held.CanCollide = true
			host.weigh(held, 10)
		end
		local by = keptWhole(h, held)
		if by then
			host.whole[h] = by
			fall(h, by)
			return
		end
		local class = if h.BreakJointsOnDeath then "BallSocketConstraint" else "AnimationConstraint"
		for _, part in model:GetChildren() do
			if host.BODY[part.Name] and isPart(part) then
				for _, o in part:GetChildren() do
					if o.ClassName == class and o.Enabled then
						o.Enabled = false
					end
				end
			end
		end
		if h.BreakJointsOnDeath then
			fallen[h] = true
			if host.bodied(h) then
				host.breakJoints(model, true)
			end
		end
	end
	-- What joins a dead character's parts later breaks at the next step.
	host.watchChanges(function(o, key)
		if key == "BreakJointsOnDeath" then
			if o.BreakJointsOnDeath and rigs[o] and rigs[o].state == Enum.HumanoidStateType.Dead then
				again[o] = true
			end
		elseif
			next(fallen)
			and (key == "Part0" or key == "Part1" or key == "Enabled" or key == "Parent")
			and (o:IsA("JointInstance") or o.ClassName == "WeldConstraint")
		then
			for _, p in { o.Part0 or false, o.Part1 or false } do
				local model = p and p:FindFirstAncestorOfClass("Model")
				local h = model and model:FindFirstChildOfClass("Humanoid")
				if h and fallen[h] then
					again[h] = true
				end
			end
		end
	end, { BreakJointsOnDeath = true, Part0 = true, Part1 = true, Enabled = true, Parent = true }, function(class, key)
		return key == "BreakJointsOnDeath" or class == "WeldConstraint" or host.classIs(class, "JointInstance")
	end)
	method("Model", "BreakJoints", function(model)
		if not model:FindFirstAncestorOfClass("Workspace") then
			return
		end
		for _, h in model:GetChildren() do
			if h:IsA("Humanoid") and host.neck(h) then
				host.broken[h] = true
			end
		end
		host.breakJoints(model)
	end)
	-- Surface joints. A face of one of the given parts that lies flat on a face of a part
	-- outside them, in the same WorldRoot and with an overlapping area, joins the two:
	-- a Weld whatever their surfaces, as Studio showed on 2026-12-23, where MakeJoints goes
	-- by them. Balls never weld, cylinders weld by their ends, and wedges by their bottom
	-- and back. The joint goes in the given part, its C0 and
	-- C1 at the face's center with Z along the face's normal.
	do
		local FACES = {
			{ Vector3.yAxis, "TopSurface" },
			{ -Vector3.yAxis, "BottomSurface" },
			{ -Vector3.zAxis, "FrontSurface" },
			{ Vector3.zAxis, "BackSurface" },
			{ Vector3.xAxis, "RightSurface" },
			{ -Vector3.xAxis, "LeftSurface" },
		}
		local function along(axis, half)
			return math.abs(axis.X) * half.X + math.abs(axis.Y) * half.Y + math.abs(axis.Z) * half.Z
		end
		local function faces(p)
			local list, cf, half = {}, p.CFrame, p.Size / 2
			local shape = if p:IsA("Part") then p.Shape else nil
			for _, f in FACES do
				local n = f[1]
				local weldable = not (
					shape == Enum.PartType.Ball
					or (shape == Enum.PartType.Cylinder and n.X == 0)
					or (p:IsA("WedgePart") and n ~= -Vector3.yAxis and n ~= Vector3.zAxis)
					or (p:IsA("CornerWedgePart") and n ~= -Vector3.yAxis)
				)
				local u = if n.X ~= 0 then Vector3.yAxis else Vector3.xAxis
				local v = n:Cross(u)
				table.insert(list, {
					part = p,
					surface = p[f[2]],
					weldable = weldable,
					normal = cf:VectorToWorldSpace(n),
					center = cf:PointToWorldSpace(n * half),
					u = cf:VectorToWorldSpace(u),
					v = cf:VectorToWorldSpace(v),
					hu = along(u, half),
					hv = along(v, half),
				})
			end
			return list
		end
		local function touching(a, b)
			if a.normal:Dot(b.normal) > -0.999 or math.abs((b.center - a.center):Dot(a.normal)) > 0.01 then
				return false
			end
			local offset = b.center - a.center
			for _, axis in { a.u, a.v, b.u, b.v } do
				local reach = math.abs(a.u:Dot(axis)) * a.hu
					+ math.abs(a.v:Dot(axis)) * a.hv
					+ math.abs(b.u:Dot(axis)) * b.hu
					+ math.abs(b.v:Dot(axis)) * b.hv
				if math.abs(offset:Dot(axis)) >= reach - 1e-3 then
					return false
				end
			end
			return true
		end
		local function jointClass(a, b)
			return if a.weldable and b.weldable then "Weld" else nil
		end
		local function partSet(objects, name)
			if type(objects) ~= "table" then
				error(`Unable to cast {typeof(objects)} to Objects`, 3)
			end
			local set = {}
			for _, o in objects do
				if typeof(o) ~= "Instance" then
					error(`{name} expects an array of Instances`, 3)
				elseif o:IsA("BasePart") and not o:IsA("Terrain") then
					set[o] = true
				end
			end
			return set
		end
		local function isJoint(o)
			return o:IsA("JointInstance") or o:IsA("WeldConstraint")
		end
		-- MakeJoints joins the faces of a part, or of a model's parts, that lie flat on
		-- another part's in the same WorldRoot, unless the two already are: by the part's
		-- own Hinge or Motor face, then the other's, then by a Weld or Glue face on
		-- either side, and studs snap to inlets. Smooth faces do not join.
		local SNAPS = { Studs = { Inlet = true, Universal = true }, Inlet = { Studs = true, Universal = true } }
		SNAPS.Universal = { Studs = true, Inlet = true, Universal = true }
		local MOVING = { Hinge = "Rotate", Motor = "RotateV", SteppingMotor = "RotateP" }
		local function madeJoint(a, b)
			local x, y = a.surface.Name, b.surface.Name
			if MOVING[x] then
				return MOVING[x], a, b
			elseif MOVING[y] then
				return MOVING[y], b, a
			elseif not (a.weldable and b.weldable) then
				return nil
			elseif x == "Weld" or y == "Weld" then
				return "Weld", a, b
			elseif x == "Glue" or y == "Glue" then
				return "Glue", a, b
			end
			return if SNAPS[x] and SNAPS[x][y] then "Snap" else nil, a, b
		end
		local function join(part)
			local root = host.worldRootOf(part)
			if not root then
				return
			end
			local mine, joined = faces(part), {}
			for _, joint in host.jointsOn(root, part) do
				joined[if joint.Part0 == part then joint.Part1 else joint.Part0] = true
			end
			local params = env.OverlapParams.new()
			params.BruteForceAllSlow = true
			for _, other in root:GetPartBoundsInBox(part.CFrame, part.Size + Vector3.one * 0.1, params) do
				if other == part or joined[other] then
					continue
				end
				for _, theirs in faces(other) do
					for _, own in mine do
						local class, a, b = nil, nil, nil
						if touching(own, theirs) then
							class, a, b = madeJoint(own, theirs)
						end
						if class and not joined[other] then
							joined[other] = true
							local v = if math.abs(a.normal:Dot(a.part.CFrame.UpVector)) > 0.9
								then a.part.CFrame.ZVector
								else a.part.CFrame.UpVector
							local at = CFrame.fromMatrix(a.center, v:Cross(a.normal), v, a.normal)
							local joint = Instance.new(class)
							joint.Part0, joint.Part1 = a.part, b.part
							joint.C0, joint.C1 = a.part.CFrame:ToObjectSpace(at), b.part.CFrame:ToObjectSpace(at)
							joint.Parent = a.part
						end
					end
				end
			end
		end
		method("BasePart", "MakeJoints", function(part)
			if part.ClassName ~= "Terrain" then
				host.sightAll()
				join(part)
			end
		end)
		method("Model", "MakeJoints", function(model)
			for _, part in model:GetDescendants() do
				if isPart(part) and part.ClassName ~= "Terrain" then
					join(part)
				end
			end
		end)
		function host.jointsOn(root, part)
			local list = {}
			for _, o in root:GetDescendants() do
				if isJoint(o) and (o.Part0 == part or o.Part1 == part) then
					table.insert(list, o)
				end
			end
			return list
		end
		method("BasePart", "BreakJoints", function(part)
			local root = host.worldRootOf(part)
			for _, joint in if root then host.jointsOn(root, part) else {} do
				joint:Destroy()
			end
		end)
		method("Workspace", "JoinToOutsiders", function(_, objects, mode)
			local set = partSet(objects, "JoinToOutsiders")
			if typeof(mode) ~= "EnumItem" or mode.EnumType ~= Enum.JointCreationMode then
				local ok, item = pcall(function()
					return Enum.JointCreationMode[mode]
				end)
				if not (type(mode) == "string" and ok and item) then
					error(`Unable to cast {typeof(mode)} to JointCreationMode`, 2)
				end
				mode = item
			end
			if mode == Enum.JointCreationMode.None then
				return
			end
			for part in set do
				local root = host.worldRootOf(part)
				if not root then
					continue
				end
				local joined = {}
				for _, o in root:GetDescendants() do
					if isJoint(o) and (o.Part0 == part or o.Part1 == part) then
						joined[if o.Part0 == part then o.Part1 else o.Part0] = true
					end
				end
				local mine = faces(part)
				for _, other in root:GetDescendants() do
					if not other:IsA("BasePart") or other:IsA("Terrain") or set[other] or joined[other] then
						continue
					end
					local reach = (part.Size.Magnitude + other.Size.Magnitude) / 2 + 0.1
					if (other.Position - part.Position).Magnitude > reach then
						continue
					end
					local theirs = faces(other)
					for _, a in mine do
						for _, b in theirs do
							local class = touching(a, b) and jointClass(a, b)
							if class then
								local at = CFrame.fromMatrix(a.center, a.u, a.v, a.normal)
								local j = Instance.new(class)
								j.Part0, j.Part1 = part, other
								j.C0, j.C1 = part.CFrame:ToObjectSpace(at), other.CFrame:ToObjectSpace(at)
								j.Parent = part
								joined[other] = true
								break
							end
						end
						if joined[other] then
							break
						end
					end
				end
			end
		end)
		method("Workspace", "UnjoinFromOutsiders", function(_, objects)
			local set = partSet(objects, "UnjoinFromOutsiders")
			local roots = {}
			for part in set do
				local root = host.worldRootOf(part)
				if root then
					roots[root] = true
				end
			end
			for root in roots do
				for _, o in root:GetDescendants() do
					if isJoint(o) and o.Part0 and o.Part1 and (set[o.Part0] == true) ~= (set[o.Part1] == true) then
						o:Destroy()
					end
				end
			end
		end)
	end
	-- A property's default is its value on a fresh instance of the same class, never
	-- parented: the code-instantiated default Roblox compares against. A property is
	-- modified while its value differs from that default. The instance model keeps
	-- vectors to about 1e-5, so numbers, vectors and CFrames compare within 1e-4.
	do
		local templates = {}
		local function same(a, b)
			if a == b then
				return true
			end
			local kind = typeof(a)
			if kind ~= typeof(b) then
				return false
			elseif kind == "number" then
				return math.abs(a - b) <= 1e-4
			elseif kind == "Vector3" or kind == "Vector2" then
				return (a - b).Magnitude <= 1e-4
			elseif kind == "CFrame" then
				local x, y = { a:GetComponents() }, { b:GetComponents() }
				for i, v in x do
					if math.abs(v - y[i]) > 1e-4 then
						return false
					end
				end
				return true
			end
			return false
		end
		local function default(o, name, method)
			if type(name) ~= "string" then
				error(`Unable to cast {typeof(name)} to string`, 3)
			elseif not host.isProperty(o.ClassName, name) then
				error(`Invalid argument to {method}(): Class {o.ClassName} has no property named \`{name}\``, 0)
			end
			if not templates[o.ClassName] then
				local made = Instance.new(o.ClassName)
				if o.ClassName == "Lighting" then
					set(made, "Brightness", 1)
				end
				templates[o.ClassName] = made
			end
			return templates[o.ClassName][name]
		end
		method("Instance", "IsPropertyModified", function(o, name)
			local value = default(o, name, "IsPropertyModified")
			return not same(o[name], value)
		end)
		method("Instance", "ResetPropertyToDefault", function(o, name)
			local value = default(o, name, "ResetPropertyToDefault")
			if not same(o[name], value) then
				o[name] = value
			end
		end)
	end
	method("Instance", "FindFirstDescendant", function()
		error("FindFirstDescendant is not enabled", 2)
	end)
	-- An Explosion goes off at the next resumption point after it enters a DataModel,
	-- and leaves the tree 2 seconds later without being destroyed. In a Workspace it
	-- fires Hit for every part its BlastRadius reaches, even partly, nearest first,
	-- with the distance to the part's center, skipping parts with CanCollide and
	-- CanQuery both off. A server explosion with BlastPressure above 0 breaks the
	-- joints, AnimationConstraints and WeldConstraints of parts within its
	-- DestroyJointRadiusPercent of the radius, but not other constraints. That breaks the neck, so a Humanoid that requires
	-- it dies when its Head or torso is in range. A ForceField in an ancestor model
	-- protects its parts. Then every part it hit is pushed away from the blast, or up
	-- from a part centered on it, at any distance, as measured in Studio: an impulse of
	-- BlastPressure * r^2 / 4560 at the part's position, with r the radius of the
	-- part's bounding sphere, and an angular impulse of half that times r about the
	-- same direction. Anchored assemblies stay.
	local armed = {}
	host.property("Explosion", "Hit", function(o)
		return event(o, "Hit")
	end)
	local function reach(p, at)
		local cf, half = p.CFrame, p.Size / 2
		local l = cf:PointToObjectSpace(at)
		local nearest = Vector3.new(math.clamp(l.X, -half.X, half.X), math.clamp(l.Y, -half.Y, half.Y), math.clamp(l.Z, -half.Z, half.Z))
		return (l - nearest).Magnitude
	end
	local function shielded(p)
		local node = p.Parent
		while node do
			if node:IsA("Model") and node:FindFirstChildOfClass("ForceField") then
				return true
			end
			node = node.Parent
		end
		return false
	end
	local function explode(e, ws, server)
		local at = e.Position
		local radius = math.clamp(e.BlastRadius, 0, 100)
		local breaking = radius * math.clamp(e.DestroyJointRadiusPercent, 0, 1)
		local hits, broken = {}, {}
		for _, p in ws:GetDescendants() do
			if isPart(p) and not p:IsA("Terrain") and (p.CanCollide or p.CanQuery) then
				local gap = reach(p, at)
				if gap <= radius then
					table.insert(hits, { part = p, distance = (p.Position - at).Magnitude })
					if server and e.BlastPressure > 0 and breaking > 0 and gap <= breaking and not shielded(p) then
						broken[p] = true
					end
				end
			end
		end
		table.sort(hits, function(a, b)
			return a.distance < b.distance
		end)
		local hit = event(e, "Hit")
		for _, h in hits do
			hit:fire(h.part, h.distance)
		end
		if e.BlastPressure > 0 and e.ExplosionType ~= Enum.ExplosionType.NoCraters then
			host.crater(ws, at, radius)
		end
		if not server or e.BlastPressure <= 0 then
			return
		end
		if next(broken) then
			for _, o in ws:GetDescendants() do
				-- A joint leaves the tree, though not destroyed, and a WeldConstraint is
				-- disabled where it is.
				if o:IsA("WeldConstraint") then
					if broken[o.Part0] or broken[o.Part1] then
						o.Enabled = false
					end
				elseif o:IsA("JointInstance") then
					if o.ClassName ~= "Rotate" and (broken[o.Part0] or broken[o.Part1]) then
						o.Parent = nil
					end
				elseif o:IsA("AnimationConstraint") then
					local a, b = o.Attachment0, o.Attachment1
					if a and broken[host.attachmentPart(a)] or b and broken[host.attachmentPart(b)] then
						o.Parent = nil
					end
				end
			end
			for p in broken do
				local model = p.Parent
				local h = model and model:FindFirstChildOfClass("Humanoid")
				local neck = p.Name == "Head" or p.Name == "UpperTorso" or p.Name == "Torso"
				if neck and h and h.RequiresNeck and h.Health > 0 then
					h.Health = 0
				end
			end
		end
		-- The pieces the joints left fly apart as their own bodies.
		if host.dyn.settle then
			host.dyn.settle()
		end
		local pressure = e.BlastPressure
		for _, h in hits do
			local p = h.part
			if p.Parent and not p.Anchored then
				local s, shape = p.Size, p:IsA("Part") and p.Shape
				local r2 = if shape == Enum.PartType.Ball
					then (math.min(s.X, s.Y, s.Z) / 2) ^ 2
					elseif shape == Enum.PartType.Cylinder then (s.X / 2) ^ 2 + (math.min(s.Y, s.Z) / 2) ^ 2
					else (s / 2):Dot(s / 2)
				local away = p.Position - at
				local dir = if away.Magnitude > 1e-6 then away.Unit else Vector3.yAxis
				local j = dir * (pressure * r2 / 4560)
				p:ApplyImpulseAtPosition(j, p.Position)
				p:ApplyAngularImpulse(j * (math.sqrt(r2) / 2))
			end
		end
	end
	function host.setOff(e)
		local root = e:FindFirstAncestorOfClass("DataModel")
		local current = armed[e]
		if not root or (current and current.root == root) then
			armed[e] = if root then current else nil
			return
		end
		local token = { root = root }
		armed[e] = token
		env.task.defer(function()
			if armed[e] ~= token then
				return
			end
			local ws = e:FindFirstAncestorOfClass("Workspace")
			if ws then
				explode(e, ws, root == game)
			end
			env.task.delay(2, function()
				if armed[e] == token then
					armed[e] = nil
					e.Parent = nil
				end
			end)
		end)
	end
	-- The engine picks a part's owner until SetNetworkOwner picks one, and again after
	-- SetNetworkOwnershipAuto. The server stands for the engine's choice.
	local manual = {}
	function host.ownable(o)
		if host.contextOf and host.contextOf(o) then
			error("Network Ownership API can only be called from the Server.", 0)
		end
		local can, why = o:CanSetNetworkOwnership()
		if not can then
			error(why, 0)
		end
	end
	method("BasePart", "SetNetworkOwner", function(o, owner)
		host.ownable(o)
		o = host.assembly(o)
		owners[o], manual[o] = owner, true
		host.forgetOwner(o)
		host.dyn.ownerChanged()
	end)
	method("BasePart", "GetNetworkOwner", function(o)
		host.ownable(o)
		return host.ownerOf(host.assembly(o), o)
	end)
	method("BasePart", "SetNetworkOwnershipAuto", function(o)
		host.ownable(o)
		o = host.assembly(o)
		owners[o], manual[o] = nil, nil
		host.forgetOwner(o)
		host.dyn.ownerChanged()
	end)
	method("BasePart", "GetNetworkOwnershipAuto", function(o)
		host.ownable(o)
		return not manual[host.assembly(o)]
	end)
	-- Until SetNetworkOwner decides, a character is its player's, and any other loose
	-- assembly or NPC the nearest character's player's, as looked at four times a second.
	local autos = setmetatable({}, { __mode = "k" })
	-- When each player joined.
	local since = setmetatable({}, { __mode = "k" })
	-- The player whose character a model is. The characters are looked up once a frame,
	-- and again when one changes.
	do
		local characters, at = {}, nil
		function host.playerOf(model)
			local now = host.clock()
			if at ~= now then
				at = now
				table.clear(characters)
				for _, player in game:GetService("Players"):GetPlayers() do
					local character = player.Character
					if character then
						characters[character] = player
					end
				end
			end
			return characters[model]
		end
		for _, key in { "Character", "Parent" } do
			local previous = after[key]
			after[key] = function(o, ...)
				if previous then
					previous(o, ...)
				end
				if o.ClassName == "Player" then
					at = nil
					since[o] = since[o] or host.clock()
				end
			end
		end
	end
	function host.ownerOf(root, part)
		if manual[root] then
			local owner = owners[root]
			return if owner and host.hasLeft(owner) then nil else owner
		end
		-- One in a seat is still its player's, whatever the seat is joined to.
		local model = (part or root):FindFirstAncestorOfClass("Model")
		while model do
			local player = host.playerOf(model)
			if player then
				return player
			end
			model = model:FindFirstAncestorOfClass("Model")
		end
		local player = autos[root]
		return if player and player.Parent then player else nil
	end
	function host.forgetOwner(root)
		autos[root] = nil
	end
	-- How far a player takes on loose parts, as a Studio playtest showed on 2026-12-23: a
	-- few studs from two seconds after joining, and a twentieth more each second from the
	-- fifth on, up to 1,000 studs after some 75 seconds.
	local FARTHEST = 1000
	local STEPS = { 0, 0, 13.5, 22, 26 }
	local function range(player)
		since[player] = since[player] or host.clock()
		local t = host.clock() - since[player]
		return STEPS[math.floor(t) + 1] or math.min(31 * 1.05 ^ (t - 5), FARTHEST)
	end
	function host.assignOwners(bodies)
		local near = {}
		for _, player in game:GetService("Players"):GetPlayers() do
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			if root and isPart(root) then
				table.insert(near, { player = player, at = root.Position, range = range(player) })
			end
		end
		for _, body in bodies do
			local part = body.parts[1]
			local best, distance
			for _, n in near do
				local d = (n.at - part.Position).Magnitude
				if d <= n.range and (not best or d < distance) then
					best, distance = n.player, d
				end
			end
			autos[host.assembly(part)] = best
		end
	end
	-- The dynamics world, filled in once characters are defined.
	host.dyn = { ownerChanged = function() end, stir = function() end, posed = function() end }
	local function grounded(list)
		for _, part in list do
			if part.Anchored then
				return true
			end
		end
		return false
	end
	-- Joints and constraints are active when they and both parts they connect are in
	-- the same WorldRoot, and they are enabled. Rigid joints connect parts into
	-- GetConnectedParts' assemblies.
	local RIGID = { Weld = true, Snap = true, Glue = true, ManualWeld = true, ManualGlue = true, Motor = true, Motor6D = true, WeldConstraint = true, RigidConstraint = true }
	-- Enabled kinematic AnimationConstraints join parts as Motor6Ds do.
	-- Non-kinematic ones drive bodies with forces instead (see the dynamics below).
	function host.rigidJoint(o)
		-- Read past the hooks: groups ask it of every joint.
		local class = native(o, "ClassName")
		if class == "AnimationConstraint" then
			return o.Enabled and o.IsKinematic
		elseif class == "WeldConstraint" then
			-- The library knows of none until it is written.
			local ok, on = pcall(native, o, "Enabled")
			if not ok then
				set(o, "Enabled", true)
			end
			return not ok or on
		end
		return RIGID[class] == true and native(o, "Enabled")
	end
	local function rootOf(o)
		return host.worldRootOf(o)
	end
	local function ends(j)
		if j:IsA("Constraint") then
			local a, b = j.Attachment0, j.Attachment1
			return a and a.Parent, b and b.Parent
		end
		return j.Part0, j.Part1
	end
	-- Assemblies: parts joined by enabled rigid joints in the same WorldRoot, and a
	-- character's direct parts joined to its HumanoidRootPart, since the character
	-- moves them together, unless it is dead or in the Physics state. Joints join in
	-- tree order, and one that would put two anchored parts in one assembly stays
	-- inactive. The root is the anchored part, then a part with Massless false, the
	-- higher RootPriority, a Seat or VehicleSeat, a HumanoidRootPart, a Torso, the
	-- largest face, and the last in tree order, as in Studio.
	-- Roblox weighs those part kinds against size by multipliers it does not
	-- document; here a kind always outranks a larger part. A part outside a WorldRoot
	-- is an assembly of its own.
	local assembly = (function()
		-- Cached per WorldRoot. A change bumps the stamp of the WorldRoot it is in, so
		-- clients' copies do not invalidate the server's, and a move of parts or joints
		-- bumps every one.
		local stamp, stamps, cache = 0, {}, {}
		local KEYS = {
			Parent = true,
			Anchored = true,
			Massless = true,
			RootPriority = true,
			Name = true,
			Size = true,
			Enabled = true,
			Part0 = true,
			Part1 = true,
			IsKinematic = true,
			Attachment0 = true,
			Attachment1 = true,
			Health = true,
		}
		host.watchChanges(function(o, key)
			if not KEYS[key] or (host.regroups and not host.regroups(o, key)) then
				return
			elseif key == "Parent" then
				if
					isPart(o)
					or o:IsA("JointInstance")
					or o:IsA("Constraint")
					or o.ClassName == "WeldConstraint"
					or o.ClassName == "Humanoid"
					or o:IsA("Attachment")
					or o:FindFirstChildWhichIsA("BasePart", true)
				then
					stamp += 1
				end
				return
			end
			local r = host.worldRootOf(o)
			if r then
				stamps[r] = (stamps[r] or 0) + 1
			end
		end, KEYS, function(class, key)
			return key ~= "Parent" or host.partial(class) or "inside"
		end)
		local function kind(p)
			local class = host.classOf(p)
			if class == "Seat" or class == "VehicleSeat" then
				return 3
			end
			local name = native(p, "Name")
			return if name == "HumanoidRootPart" then 2 elseif name == "Torso" then 1 else 0
		end
		local function face(p)
			local s = native(p, "Size")
			return math.max(s.X * s.Y, s.Y * s.Z, s.X * s.Z)
		end
		local function beats(a, b)
			-- Read past the hooks, as it compares every part of the world.
			local held, light, rank = native(a, "Anchored"), native(a, "Massless"), native(a, "RootPriority")
			if held ~= native(b, "Anchored") then
				return held
			elseif light ~= native(b, "Massless") then
				return not light
			elseif rank ~= native(b, "RootPriority") then
				return rank > native(b, "RootPriority")
			end
			local ka, kb = kind(a), kind(b)
			if ka ~= kb then
				return ka > kb
			end
			return face(a) > face(b)
		end
		-- The root among an assembly's parts. Equal ones go by their order in the tree.
		function host.assemblyRoot(list)
			local best, equals = list[1], nil
			-- As beats() tells it, with each part looked at once.
			local held, light, rank, sort, wide
			for i = 2, #list do
				local p = list[i]
				if i == 2 then
					held, light, rank = native(best, "Anchored"), native(best, "Massless"), native(best, "RootPriority")
				end
				local h, l, r = native(p, "Anchored"), native(p, "Massless"), native(p, "RootPriority")
				local s, w
				local wins, loses = false, false
				if h ~= held then
					wins, loses = h, held
				elseif l ~= light then
					wins, loses = light, l
				elseif r ~= rank then
					wins, loses = r > rank, r < rank
				else
					sort, wide, s, w = sort or kind(best), wide or face(best), kind(p), face(p)
					if s ~= sort then
						wins, loses = s > sort, s < sort
					else
						wins, loses = w > wide, wide > w
					end
				end
				if wins then
					best, equals, held, light, rank, sort, wide = p, nil, h, l, r, s, w
				elseif not loses then
					equals = equals or { best }
					table.insert(equals, p)
				end
			end
			if not equals then
				return best
			end
			-- The last of them in the tree: down from the top, always by the last child
			-- that is or holds one.
			local leads, top = {}, nil
			for i, p in equals do
				local o = p
				while o and not leads[o] do
					leads[o] = true
					top = if i == 1 then o else top
					o = native(o, "Parent")
				end
			end
			local o = top
			while true do
				local children, down = get(o, "GetChildren")(o), nil
				for i = #children, 1, -1 do
					if leads[children[i]] then
						down = children[i]
						break
					end
				end
				if not down then
					return o
				end
				o = down
			end
		end
		local function group(root)
			-- One that nothing joins has false for its assembly until it is asked for.
			local list, _, anchored, joined = host.survey(root, false)
			local index, up, of = {}, {}, {}
			for i, p in list do
				index[p], of[p] = i, false
			end
			local function find(i)
				up[i] = up[i] or i
				while up[i] ~= i do
					up[i] = up[up[i]]
					i = up[i]
				end
				return i
			end
			local function join(a, b)
				local x, y = a and index[a], b and index[b]
				if not (x and y) then
					return
				end
				x, y = find(x), find(y)
				if x ~= y and not (anchored[x] and anchored[y]) then
					local lo, hi = math.min(x, y), math.max(x, y)
					up[hi] = lo
					anchored[lo] = anchored[lo] or anchored[hi]
				end
			end
			for _, j in joined do
				if host.rigidJoint(j) then
					join(ends(j))
				end
			end
			local groups = {}
			for i, p in list do
				if not up[i] then
					continue
				end
				local r = find(i)
				local g = groups[r] or { parts = {} }
				groups[r] = g
				table.insert(g.parts, p)
				if not g.root or not beats(g.root, p) then
					g.root = p
				end
				of[p] = g
			end
			return of
		end
		-- Whether joints or the tree changed since the world's parts were grouped.
		function host.ungrouped()
			local entry = cache[world]
			return not entry or entry.stamp ~= stamp or entry.own ~= (stamps[world] or 0)
		end
		return function(p)
			local root = rootOf(p)
			local entry = root and cache[root]
			local mine = root and stamps[root] or 0
			if root and not (entry and entry.stamp == stamp and entry.own == mine) then
				-- Most parts are alone, which grouping the whole world is not needed to tell.
				if host.unjoined and host.unjoined(p, root) then
					return p, { p }
				end
				local was = entry and entry.of
				entry = { stamp = stamp, own = mine, of = group(root) }
				cache[root] = entry
				if root == world and host.parted then
					host.parted(was, entry.of)
				end
			end
			local g = entry and entry.of[p]
			if g == false then
				g = { root = p, parts = { p } }
				entry.of[p] = g
			end
			if g then
				return g.root, g.parts
			end
			return p, { p }
		end
	end)()
	host.assemblyOf = assembly
	-- Whether an instance of a class can by itself change which parts are one.
	function host.partial(class)
		for _, kind in { "BasePart", "JointInstance", "Constraint", "WeldConstraint", "Attachment", "Humanoid" } do
			if host.classIs(class, kind) then
				return true
			end
		end
		return false
	end
	-- The parts of a part's assembly, regrouped only when joints or the tree change.
	function host.assemblyParts(p)
		local _, list = assembly(p)
		return list
	end
	-- An assembly's mass, infinite with an anchored part, and its center, that part's
	-- own. Massless parts count only as the root. Outside a world a part is alone.
	function host.assemblyMass(p)
		local alone = not host.worldRootOf(p)
		local root, list = assembly(p)
		if alone then
			root, list = p, { p }
		end
		local total, sum = 0, Vector3.zero
		for _, part in list do
			if part.Anchored and not alone then
				return math.huge, part.CFrame * host.centerOfMass(part)
			elseif part == root or not part.Massless then
				total += part.Mass
				sum += (part.CFrame * host.centerOfMass(part)) * part.Mass
			end
		end
		return total, if total > 0 then sum / total else p.Position
	end
	-- The same mass, kept until the assembly or something a mass depends on changes.
	do
		local MASS = { Size = true, Shape = true, Material = true, CustomPhysicalProperties = true, Massless = true, Anchored = true }
		local kept, changes = setmetatable({}, { __mode = "k" }), 0
		-- A humanoid's death makes its root weigh 10, whatever it weighed, until its own
		-- mass changes or it leaves the Workspace.
		local set, own = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
		function host.weigh(p, mass)
			set[p], own[p] = mass, host.ownMass(p)
			changes += 1
		end
		function host.setMass(p)
			return set[p]
		end
		host.watchChanges(function(o, key)
			if MASS[key] then
				changes += 1
				if set[o] and host.ownMass(o) ~= own[o] then
					set[o] = nil
				end
			elseif key == "Parent" then
				for p in set do
					if not p:IsDescendantOf(world) then
						set[p] = nil
					end
				end
			end
		end, {
			Size = true,
			Shape = true,
			Material = true,
			CustomPhysicalProperties = true,
			Massless = true,
			Anchored = true,
			Parent = true,
		})
		function host.keptMass(p)
			local _, list = assembly(p)
			local entry = kept[list]
			if not (entry and entry.changes == changes) then
				entry = { changes = changes, mass = (host.assemblyMass(p)) }
				kept[list] = entry
			end
			return entry.mass
		end
	end
	local function joints(p, accept)
		local root = rootOf(p)
		local list = {}
		if not root then
			return list
		end
		for _, j in root:GetDescendants() do
			if accept(j) and j.Enabled then
				local a, b = ends(j)
				if
					(a == p or b == p)
					and a
					and b
					and isPart(a)
					and isPart(b)
					and rootOf(a) == root
					and rootOf(b) == root
				then
					table.insert(list, j)
				end
			end
		end
		return list
	end
	local function joint(j)
		return j:IsA("JointInstance") or j:IsA("WeldConstraint") or j:IsA("Constraint")
	end
	local function rigid(j)
		return host.rigidJoint(j)
	end
	method("BasePart", "GetJoints", function(p)
		return joints(p, joint)
	end)
	method("BasePart", "GetNoCollisionConstraints", function(p)
		return joints(p, function(j)
			return j.ClassName == "NoCollisionConstraint"
		end)
	end)
	local function linked(p)
		local list = {}
		for _, j in joints(p, rigid) do
			local a, b = ends(j)
			table.insert(list, if a == p then b else a)
		end
		return list
	end
	-- The part itself comes first. Recursively, the parts of a character count as
	-- rigidly joined, as they do in assemblies; outside a WorldRoot there is no
	-- assembly, so the list is empty.
	method("BasePart", "GetConnectedParts", function(p, recursive)
		local list, seen = { p }, { [p] = true }
		local function add(other)
			if not seen[other] then
				seen[other] = true
				table.insert(list, other)
			end
		end
		if not recursive then
			for _, other in linked(p) do
				add(other)
			end
			return list
		elseif not rootOf(p) then
			return {}
		end
		local _, own = assembly(p)
		for _, other in own do
			add(other)
		end
		-- One pass over the WorldRoot's rigid joints, then a walk along them.
		local root = rootOf(p)
		local edges = {}
		for _, j in root:GetDescendants() do
			if RIGID[j.ClassName] or j.ClassName == "AnimationConstraint" then
				local a, b = ends(j)
				if a and b and isPart(a) and isPart(b) and host.rigidJoint(j) and rootOf(a) == root and rootOf(b) == root then
					edges[a] = edges[a] or {}
					table.insert(edges[a], b)
					edges[b] = edges[b] or {}
					table.insert(edges[b], a)
				end
			end
		end
		local i = 1
		while list[i] do
			for _, other in edges[list[i]] or {} do
				add(other)
			end
			i += 1
		end
		return list
	end)
	-- The active joints on a part of one kind, in tree order.
	host.jointsOf = joints
	method("Attachment", "GetConstraints", function(a)
		local root = rootOf(a)
		local list = {}
		for _, c in if root then root:GetDescendants() else {} do
			if c:IsA("Constraint") and (c.Attachment0 == a or c.Attachment1 == a) then
				table.insert(list, c)
			end
		end
		return list
	end)
	method("BasePart", "GetClosestPointOnSurface", function(p, position)
		if typeof(position) ~= "Vector3" then
			error(`Unable to cast {typeof(position)} to Vector3`, 2)
		end
		return host.closestPoint(p.CFrame, p.Size, shape(p), position)
	end)
	local FACES = {
		Right = Vector3.xAxis,
		Left = -Vector3.xAxis,
		Top = Vector3.yAxis,
		Bottom = -Vector3.yAxis,
		Back = Vector3.zAxis,
		Front = -Vector3.zAxis,
	}
	-- Resize moves one face by a whole number of studs, rounded half away from zero,
	-- keeping the opposite face in place; a ball grows on every axis. Sizes stay
	-- between 0.001 and 2048 studs, as in Roblox, while the part still moves by half the
	-- change. A change of 0 does nothing and returns false.
	method("BasePart", "Resize", function(p, normal, delta)
		if typeof(normal) ~= "EnumItem" or normal.EnumType ~= Enum.NormalId then
			normal = Enum.NormalId:FromValue(tonumber(normal) or -1)
				or error(`Unable to cast {typeof(normal)} to NormalId`, 2)
		end
		if type(delta) ~= "number" then
			error(`Unable to cast {typeof(delta)} to int`, 2)
		end
		delta = if delta < 0 then -math.floor(-delta + 0.5) else math.floor(delta + 0.5)
		if delta == 0 then
			return false
		end
		local face = FACES[normal.Name]
		local axis = face:Abs()
		local shift = face * delta / 2
		if p.ClassName == "Part" and p.Shape == Enum.PartType.Ball then
			local sign = face.X + face.Y + face.Z
			axis, shift = Vector3.one, Vector3.one * sign * delta / 2
		end
		local size = p.Size + axis * delta
		p.Size = size:Max(Vector3.one * 0.001):Min(Vector3.one * 2048)
		p.Position = p.CFrame * shift
		return true
	end)
	method("BasePart", "GetMass", function(p)
		return p.Mass
	end)
	method("BasePart", "GetRootPart", function(p)
		-- A part outside a world is in no assembly.
		return if host.worldRootOf(p) then host.assembly(p) else nil
	end)
	-- Grounded means rigidly joined to an anchored part, the part itself included.
	method("BasePart", "IsGrounded", function(p)
		return host.grounded(p)
	end)
	-- Physics steps once per 60 Hz frame of the virtual clock and is never throttled.
	-- Awake parts are the unanchored parts of characters, which their Humanoid keeps
	-- active, and of loose assemblies that are moving; nothing else is under physics.
	-- Real seconds the latest frame spent stepping characters and bodies, for
	-- Stats.PhysicsStepTime.
	do
		local spent = { at = -1, seconds = 0 }
		function host.physicsTime(started)
			local now = host.clock()
			if spent.at ~= now then
				spent.at, spent.seconds = now, 0
			end
			spent.seconds += os.clock() - started
		end
		function host.physicsStepTime()
			return if host.clock() - spent.at <= 1 / 30 then spent.seconds else 0
		end
	end
	method("Workspace", "GetRealPhysicsFPS", function()
		return 60
	end)
	method("Workspace", "GetPhysicsThrottling", function()
		return 100
	end)
	method("Workspace", "PGSIsEnabled", function()
		return true
	end)
	method("Workspace", "GetNumAwakeParts", function(ws)
		local count, awake = 0, {}
		for _, p in ws:GetDescendants() do
			if not isPart(p) or p.Anchored then
				continue
			end
			local root, list = assembly(p)
			if awake[root] == nil then
				local character = false
				for _, part in list do
					character = character or part.Parent:FindFirstChildOfClass("Humanoid") ~= nil
				end
				local moving = root.AssemblyLinearVelocity.Magnitude > 0 or root.AssemblyAngularVelocity.Magnitude > 0
				awake[root] = not grounded(list) and (character or moving)
			end
			if awake[root] then
				count += 1
			end
		end
		return count
	end)
	-- A client moves only assemblies it owns: its character, or parts given to its
	-- player with SetNetworkOwner. Its impulse on any other part does nothing.
	local function simulated(p)
		local original = host.original and host.original(p)
		if not original then
			return p
		end
		local me = host.original(p:FindFirstAncestorOfClass("DataModel"):GetService("Players").LocalPlayer)
		if me and host.ownerOf((assembly(original)), original) == me then
			return original
		end
		return nil
	end
	host.owned = simulated
	function host.assembly(p)
		if host.rootAlong and host.ungrouped() then
			return host.rootAlong(p)
		end
		return (assembly(p))
	end
	function host.assemblyCount(p)
		local _, list = assembly(p)
		return #list
	end
	-- Whether a player's running client simulates one of the server's parts, so that
	-- the server's own impulses, moves and state changes do nothing to it. A player
	-- without one leaves all to the server.
	function host.away(p)
		if not host.clientRuns or host.contextOf(p) then
			return false
		end
		local root = assembly(p)
		local owner = host.ownerOf(root, p)
		return owner ~= nil
			and host.clientRuns(owner)
			and (manual[root] or owner.Character ~= nil and p:IsDescendantOf(owner.Character))
			and game:GetService("Workspace").AuthorityMode ~= Enum.AuthorityMode.Server
	end
	-- A mover on a loose assembly a player owns acts by its copy on that player's
	-- client, which a LocalScript may have changed or destroyed.
	function host.ownerMover(o, part)
		local player = host.clientCopy and part and isPart(part) and host.ownerOf((assembly(part)), part)
		return player and host.clientCopy(player, o) or o
	end
	-- The players other than the server that own a part.
	function host.partOwners()
		local list = {}
		for _, map in { owners, autos } do
			for part, player in map do
				if player.Parent and not host.isDestroyed(part) and not table.find(list, player) then
					table.insert(list, player)
				end
			end
		end
		return list
	end
	-- Clients simulate their own characters: on a client, Move, MoveTo, Jump and
	-- ChangeState move the server's copy of a character the client owns, which the
	-- character controller steps, and do nothing to other characters.
	;(function()
		function host.drives(h)
			local original = host.original and host.original(h)
			if not original then
				return h
			end
			local root = h.Parent and h.Parent:FindFirstChild("HumanoidRootPart")
			return if root and isPart(root) and simulated(root) then original else nil
		end
		local afterJump = after.Jump
		after.Jump = function(h, v, ...)
			if afterJump then
				afterJump(h, v, ...)
			end
			if v == true and h.ClassName == "Humanoid" and host.original and host.original(h) then
				local target = host.drives(h)
				if target and target ~= h then
					target.Jump = true
					host.contextOf(h).leapt = target
				end
			elseif v == false and h.ClassName == "Humanoid" and host.driverCopy and not (host.original and host.original(h)) then
				-- The client that moves it sees the jump it asked for used up at once.
				local root = h.RootPart
				local copy = root and host.driverCopy(h, root)
				if copy and copy.Jump then
					host.replicating = true
					copy.Jump = false
					host.replicating = nil
				end
			end
		end
	end)()
	-- A client simulates the characters it owns, so a LocalScript's writes to its copy
	-- of their Humanoid's WalkSpeed, JumpPower, JumpHeight, UseJumpPower and AutoRotate
	-- move them, while the server's values reach that copy by replication. Under
	-- Server Authority the server's own values move every character.
	function host.mover(h)
		local model = h.Parent
		if not host.clientCopy or not model or game:GetService("Workspace").AuthorityMode == Enum.AuthorityMode.Server then
			return h
		end
		local player = host.playerOf(model)
		local root = model:FindFirstChild("HumanoidRootPart")
		if not player and root and isPart(root) then
			local owner = host.ownerOf((assembly(root)), root)
			player = if typeof(owner) == "Instance" and owner:IsA("Player") then owner else nil
		end
		return player and host.clientCopy(player, h) or h
	end
	-- Velocity changes by impulse over the estimated assembly mass. Angular impulses use the
	-- root part's box inertia. Characters move with the change; loose parts only keep it.
	-- An impulse shows once physics steps, so impulses wait here until then.
	local impulses = {}
	function host.settleImpulses()
		if impulses[1] then
			local list = impulses
			impulses = {}
			for _, item in list do
				if item[1]:FindFirstAncestorOfClass("Workspace") then
					host.push(table.unpack(item, 1, 4))
				end
			end
		end
	end
	local function impulse(p, linear, angular, at)
		local from = p
		p = simulated(p)
		if p and not (p == from and host.away(p)) then
			if not impulses[1] then
				heartbeat:Once(host.settleImpulses)
				host.dyn.stir()
			end
			table.insert(impulses, { p, linear or false, angular or false, at or false })
		end
	end
	function host.push(p, linear, angular, at)
		linear, angular, at = linear or nil, angular or nil, at or nil
		if host.dyn.impulse and host.dyn.impulse(p, linear, angular, at) then
			return
		end
		local root, list = assembly(p)
		if grounded(list) then
			return
		end
		local m = 0
		for _, part in list do
			m += part.Mass
		end
		if m <= 0 then
			return
		end
		if linear then
			root.AssemblyLinearVelocity += linear / m
			-- The walk and gravity act on a humanoid from the middle of that frame on.
			local h = root.Parent and root.Parent:FindFirstChildOfClass("Humanoid")
			if h and rigs[h] then
				rigs[h].knocked = 2
			end
		end
		if angular then
			local cf, size = root.CFrame, root.Size
			local l = cf:VectorToObjectSpace(angular)
			local x2, y2, z2 = size.X ^ 2, size.Y ^ 2, size.Z ^ 2
			local w = V(l.X / math.max(y2 + z2, 1e-6), l.Y / math.max(x2 + z2, 1e-6), l.Z / math.max(x2 + y2, 1e-6))
			root.AssemblyAngularVelocity += cf:VectorToWorldSpace(w * (12 / m))
		end
	end
	-- An assembly's root is its anchored part, if it has one.
	function host.isGrounded(p)
		return p.Anchored or assembly(p).Anchored
	end
	-- Euler's rotation equation on the assembly's inertia, which, as for impulses, is
	-- the root part's box carrying the assembly's whole mass.
	local function inertia(p, inverse)
		local root, list = assembly(p)
		local m = 0
		for _, part in list do
			m += part.Mass
		end
		local x2, y2, z2 = root.Size.X ^ 2, root.Size.Y ^ 2, root.Size.Z ^ 2
		local d = V(y2 + z2, x2 + z2, x2 + y2) * (m / 12)
		local cf = root.CFrame
		return function(v)
			local l = cf:VectorToObjectSpace(v)
			l = if inverse then V(l.X / math.max(d.X, 1e-9), l.Y / math.max(d.Y, 1e-9), l.Z / math.max(d.Z, 1e-9)) else l * d
			return cf:VectorToWorldSpace(l)
		end
	end
	host.inertiaOf = inertia
	local function spinArgs(p, v, w)
		if typeof(v) ~= "Vector3" then
			error(`Unable to cast {typeof(v)} to Vector3`, 3)
		elseif w ~= nil and typeof(w) ~= "Vector3" then
			error(`Unable to cast {typeof(w)} to Vector3`, 3)
		end
		local _, list = assembly(p)
		return p:FindFirstAncestorOfClass("Workspace") ~= nil and not grounded(list)
	end
	method("BasePart", "AngularAccelerationToTorque", function(p, alpha, w)
		if not spinArgs(p, alpha, w) then
			return Vector3.one * math.huge
		end
		w = w or Vector3.zero
		local I = inertia(p, false)
		return I(alpha) + w:Cross(I(w))
	end)
	method("BasePart", "TorqueToAngularAcceleration", function(p, torque, w)
		if not spinArgs(p, torque, w) then
			return Vector3.zero
		end
		w = w or Vector3.zero
		return inertia(p, true)(torque - w:Cross(inertia(p, false)(w)))
	end)
	method("BasePart", "ApplyImpulse", function(p, j)
		impulse(p, j, nil)
	end)
	method("BasePart", "ApplyAngularImpulse", function(p, j)
		impulse(p, nil, j)
	end)
	method("BasePart", "ApplyImpulseAtPosition", function(p, j, position)
		local root = assembly(p)
		impulse(p, j, (position - root.Position):Cross(j), position)
	end)
	-- Parts that overlap this one, of its own assembly too, while the two collide or one
	-- of them holds a TouchInterest and both can touch. Parts that only share a face are
	-- not touching.
	method("BasePart", "GetTouchingParts", function(p)
		local ws = p:FindFirstAncestorOfClass("Workspace")
		local solid, listened, touchable = p.CanCollide, host.listened(p), p.CanTouch
		if not ws or not (solid or touchable) then
			return {}
		end
		local params = params()
		params.BruteForceAllSlow = host.brute == true
		params.CollisionGroup = host.groupOf(p)
		local size = (p.Size - Vector3.one * 0.001):Max(Vector3.zero)
		local found = {}
		for _, other in overlap(ws, p.CFrame, size, shape(p), params, p) do
			if
				other ~= p
				and other.ClassName ~= "Terrain"
				and (
					(touchable and (listened or host.listened(other)) and other.CanTouch)
					or (
						solid
						and other.CanCollide
						and host.collidable(host.groupOf(p), host.groupOf(other))
						and not host.keptApart(p, other, true)
					)
				)
			then
				table.insert(found, other)
			end
		end
		-- It touches Terrain where it crosses the surface.
		if solid or listened then
			for _, id in host.viewed(ws, host.overlap, p.CFrame, size, shape(p)) do
				if terrainParts[id] == true then
					table.insert(found, visible(ws, id))
					break
				end
			end
		end
		return found
	end)
	-- Collision summaries: once a frame, after the step, each subscribed part gets
	-- one summary per colliding part in the server's Workspace. There are no
	-- substeps or contact patches: Point is between the closest points of the
	-- pair, Normal leaves the subscribed part's surface there, and Area is the
	-- face of the pair's bounding box overlap across Normal.
	do
		local subscribed, stepping = {}, nil
		local function outward(p, point)
			local q = p.CFrame:PointToObjectSpace(point)
			if shape(p) == "Ball" then
				return if q.Magnitude > 1e-6 then p.CFrame:VectorToWorldSpace(q.Unit) else p.CFrame.UpVector
			end
			local half, best, axis = p.Size / 2, -math.huge, Vector3.xAxis
			for _, a in { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis } do
				local extent = a:Dot(half)
				local ratio = if extent > 0 then math.abs(a:Dot(q)) / extent else 0
				if ratio > best then
					best, axis = ratio, a * (if a:Dot(q) < 0 then -1 else 1)
				end
			end
			return p.CFrame:VectorToWorldSpace(axis)
		end
		local function box(cf, size)
			local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge
			for _, x in { -1, 1 } do
				for _, y in { -1, 1 } do
					for _, z in { -1, 1 } do
						local c = cf * (size / 2 * Vector3.new(x, y, z))
						lo, hi = lo:Min(c), hi:Max(c)
					end
				end
			end
			return lo, hi
		end
		local function summaries(p)
			local out = {}
			if not (p.Parent and p:IsDescendantOf(world) and p.CanCollide) then
				return out
			end
			local _, own = assembly(p)
			local mine = {}
			for _, o in own do
				mine[o] = true
			end
			-- Parts joined by a NoCollisionConstraint never collide.
			for _, c in p:GetNoCollisionConstraints() do
				mine[if c.Part0 == p then c.Part1 else c.Part0] = true
			end
			for _, id in host.overlap(p.CFrame, p.Size + Vector3.one * 0.01, shape(p)) do
				local terrain = terrainParts[id] ~= nil
				local other = if terrain then world:FindFirstChildOfClass("Terrain") else parts[id]
				if
					other
					and other ~= p
					and not mine[other]
					and (terrain or other.CanCollide)
					and not (p.Anchored and (terrain or other.Anchored))
					and host.collidable(host.groupOf(p), if terrain then "Default" else host.groupOf(other))
				then
					local cf, size, kind = other.CFrame, other.Size, shape(other)
					if terrain then
						local t = terrainShapes[id]
						cf, size, kind = t.cf, t.size, t.kind
					end
					local a = host.closestPoint(cf, size, kind, p.Position)
					local b = host.closestPoint(p.CFrame, p.Size, shape(p), a)
					local point = (a + b) / 2
					local normal = outward(p, point)
					local lo0, hi0 = box(p.CFrame, p.Size)
					local lo1, hi1 = lo0, hi0
					if not terrain then
						lo1, hi1 = box(cf, size)
					end
					local extent = (hi0:Min(hi1) - lo0:Max(lo1)):Max(Vector3.zero)
					local n = Vector3.new(math.abs(normal.X), math.abs(normal.Y), math.abs(normal.Z))
					local area = if n.X >= n.Y and n.X >= n.Z
						then extent.Y * extent.Z
						elseif n.Y >= n.Z then extent.X * extent.Z
						else extent.X * extent.Y
					local velocity = if terrain then Vector3.zero else other.AssemblyLinearVelocity
					table.insert(out, {
						Time = env.time(),
						Part0 = p,
						Part1 = other,
						Point = point,
						Normal = normal,
						RelativeVelocity = velocity - p.AssemblyLinearVelocity,
						Area = if area < 1e-6 then 0 else area,
					})
				end
			end
			return out
		end
		local function step()
			flush()
			for p, list in subscribed do
				if removed[p] then
					for _, c in list do
						c.Connected = false
					end
					subscribed[p] = nil
					continue
				end
				local found
				for _, c in table.clone(list) do
					if c.Connected then
						found = found or summaries(p)
						if #found > 0 then
							env.task.spawn(c.callback, found)
						end
					end
				end
			end
			if not next(subscribed) then
				stepping:Disconnect()
				stepping = nil
			end
		end
		method("BasePart", "BindToCollisionSummaries", function(p, callback)
			if type(callback) ~= "function" then
				error("BindToCollisionSummaries expects a callback", 2)
			elseif not p:FindFirstAncestorOfClass("Workspace") then
				error("BindToCollisionSummaries requires a part in the Workspace", 2)
			end
			local list = subscribed[p] or {}
			subscribed[p] = list
			local c = { Connected = true, callback = callback }
			function c:Disconnect()
				self.Connected = false
				local at = table.find(list, self)
				if at then
					table.remove(list, at)
				end
				if #list == 0 and subscribed[p] == list then
					subscribed[p] = nil
				end
			end
			table.insert(list, c)
			if not stepping then
				stepping = heartbeat:Connect(step)
			end
			return c
		end)
	end
	for _, name in
		{ "Died", "Running", "FreeFalling", "Jumping", "MoveToFinished", "StateChanged", "StateEnabledChanged", "Strafing" }
	do
		host.property("Humanoid", name, function(o)
			return event(o, name)
		end)
	end
	host.tracks(host, env, headless, signal)
	host.welds(host, env)
	host.legacyHinges(host)
	host.poses(host)
	-- Poses. A fixture keyframe's poses map part names to the Transform of the joint
	-- whose Part1 has that name, a CFrame or { CFrame =, EasingStyle =,
	-- EasingDirection = } with Enum.PoseEasingStyle and Enum.PoseEasingDirection
	-- items. Each frame an animator sets each joint in its model to what its playing
	-- tracks make of it (src/poses.luau), and back to identity once none poses it. A
	-- client's tracks on its own character pose the server's copy, as Roblox replicates
	-- them. Set up through a host field, so that the compiler keeps its locals out of
	-- this function's.
	function host.setupPoses()
		local function partOf(a)
			return host.attachmentPart(a)
		end
		-- The posed joints of a model: Motor6Ds and AnimationConstraints by Part1 name,
		-- then Bones by their own name.
		local function jointsOf(model)
			local out, bones = {}, {}
			for _, j in model:GetDescendants() do
				local class = j.ClassName
				local p1 = if class == "Motor6D" then j.Part1 elseif class == "AnimationConstraint" then partOf(j.Attachment1) else nil
				if p1 then
					out[p1.Name] = out[p1.Name] or {}
					table.insert(out[p1.Name], j)
				elseif class == "Bone" then
					table.insert(bones, j)
				end
			end
			for _, b in bones do
				out[b.Name] = out[b.Name] or {}
				table.insert(out[b.Name], b)
			end
			return out
		end
		local function modelOf(animator)
			local owner = animator.Parent
			local model = owner and owner.Parent
			if not (model and model:IsA("Model")) then
				return nil
			end
			-- A client's own character is posed on the server's copy.
			local original = host.original and host.original(model)
			if original then
				local data = animator:FindFirstAncestorOfClass("DataModel")
				local me = data and host.original(data:GetService("Players").LocalPlayer)
				if me and me.Character == original then
					return original
				end
			end
			return model
		end
		local evaluate, placing, pending = {}, nil, {}
		local function flushPoses()
			placing = nil
			local list, models = evaluate, pending
			evaluate, pending = {}, {}
			for animator in list do
				local model = modelOf(animator)
				if not model then
					continue
				end
				local joints = jointsOf(model)
				local best = host.mixPoses(host.playingTracks[animator] or {}, joints)
				-- A scaled model scales the joint offsets of its animations.
				local scale = host.scaleOf(model)
				for joint, cf in best do
					set(joint, "Transform", if scale == 1 then cf else cf.Rotation + cf.Position * scale)
				end
				models[model] = true
			end
			for model in models do
				if not host.isDestroyed(model) then
					host.placeJoints(model)
				end
			end
			-- IK controls pose on top of the tracks.
			if host.solveIK then
				for animator in list do
					host.solveIK(animator)
				end
			end
		end
		local function soon()
			if not placing then
				placing = true
				env.task.defer(flushPoses)
			end
		end
		-- Pose these animators' joints now.
		function host.pose(animators)
			for animator in animators do
				evaluate[animator] = true
			end
			flushPoses()
		end
		function host.repose(animator)
			evaluate[animator] = true
			soon()
		end
		-- A script that writes a joint's Transform moves its Part1 too, and so does
		-- one that enables a joint, which puts a loose limb back in place.
		local REPOSE = { Transform = true, Enabled = true, IsKinematic = true }
		host.watchChanges(function(o, key)
			if REPOSE[key] and (o.ClassName == "Motor6D" or o.ClassName == "AnimationConstraint") then
				local model = o:FindFirstAncestorWhichIsA("Model")
				if model then
					pending[model] = true
					soon()
				end
			end
		end, REPOSE)
	end
	host.setupPoses()
	-- Joints place a living character's parts, or a rig's whose root is anchored,
	-- outward from the root along rigid joints: Part1 sits at Part0 * C0 * Transform *
	-- C1:Inverse(), an AnimationConstraint's at its attachments' frames with its
	-- Transform between them, and a WeldConstraint keeps its offset. Parts move
	-- without change signals, as in Roblox. A rig that rigid-body dynamics moves keeps
	-- the pose its body was built with.
	;(function()
		local function partOf(a)
			return host.attachmentPart(a)
		end
		-- With force, a model outside the world is placed too, as a new rig is.
		function host.placeJoints(model, force)
			if not force and not model:IsDescendantOf(world) and not host.worldRootOf(model) then
				return
			end
			local h = model:FindFirstChildOfClass("Humanoid")
			local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
			if not (root and isPart(root)) or (not h and not root.Anchored and not force) then
				if not force then
					host.settleMotors(model)
				end
				return
			end
			local edges = {}
			local function edge(a, b, j)
				if a and b then
					edges[a] = edges[a] or {}
					table.insert(edges[a], { j, b })
					edges[b] = edges[b] or {}
					table.insert(edges[b], { j, a })
				end
			end
			local frames = {}
			for _, j in model:GetDescendants() do
				if j:IsA("JointInstance") and j.Enabled then
					edge(j.Part0, j.Part1, j)
				elseif j.ClassName == "WeldConstraint" and j.Enabled then
					edge(j.Part0, j.Part1, j)
				elseif (j.ClassName == "AnimationConstraint" or j.ClassName == "RigidConstraint") and host.rigidJoint(j) then
					local p0, p1 = partOf(j.Attachment0), partOf(j.Attachment1)
					if p0 and p1 then
						frames[j] = { host.attachmentFrame(j.Attachment0), host.attachmentFrame(j.Attachment1) }
						edge(p0, p1, j)
					end
				end
			end
			local old, done, queue = {}, { [root] = true }, { root }
			local i, posed = 1, {}
			while queue[i] do
				local a = queue[i]
				i += 1
				for _, e in edges[a] or {} do
					local j, b = e[1], e[2]
					if done[b] or not isPart(b) or not b:IsDescendantOf(model) then
						continue
					end
					done[b] = true
					table.insert(queue, b)
					local cf
					local acf = a.CFrame
					if j.ClassName == "WeldConstraint" then
						cf = acf * (host.weldOffset(j, a) or (old[a] or acf):ToObjectSpace(b.CFrame))
					elseif frames[j] then
						local f = frames[j]
						local forward = j.Attachment1 and partOf(j.Attachment1) == b
						local pose = if j.ClassName == "RigidConstraint" then CFrame.identity else j.Transform
						local link = f[1] * pose * f[2]:Inverse()
						cf = if forward then acf * link else acf * link:Inverse()
					else
						local t = if j.ClassName == "Motor6D" then j.Transform else CFrame.identity
						-- A Motor's angle turns Part1 about C0's Z axis, before the Transform.
						local turn = if j:IsA("Motor") and host.motorAngle then host.motorAngle(j) else 0
						if turn ~= 0 then
							t = CFrame.Angles(0, 0, turn) * t
						end
						local link = j.C0 * t * j.C1:Inverse()
						cf = if j.Part0 == a then acf * link else acf * link:Inverse()
					end
					old[b] = b.CFrame
					if old[b] ~= cf then
						set(b, "CFrame", cf)
						mark(b)
						table.insert(posed, b)
						if host.replicate then
							host.replicate(b, "CFrame")
						end
					end
				end
			end
			if posed[1] then
				host.dyn.posed(posed)
			end
		end
	end)()
	-- Poses add no relative velocity: each motor's Part1,
	-- in the order given, takes Part0's velocity unless rigid joints still hold the two
	-- in one assembly. Angular velocity is not simulated.
	method("Animator", "ApplyJointVelocities", function(_, motors)
		if type(motors) ~= "table" then
			error("motors must be an array.", 0)
		end
		for _, motor in motors do
			if typeof(motor) ~= "Instance" or not motor:IsA("Motor6D") then
				error("ApplyJointVelocities expects an array of Motor6D", 2)
			end
			local p0, p1 = motor.Part0, motor.Part1
			if p0 and p1 and not table.find(p0:GetConnectedParts(true), p1) then
				p1.AssemblyLinearVelocity = p0.AssemblyLinearVelocity
			end
		end
	end)
	for _, class in { "Animator", "Humanoid", "AnimationController" } do
		host.property(class, "AnimationPlayed", function(o)
			return event(o, "AnimationPlayed")
		end)
	end
	-- Disabled states per humanoid. Server and client copies keep their own, as in Roblox.
	local disabled = perInstance()
	function host.keepsState(h, s)
		return not (disabled[h] and disabled[h][s])
	end
	-- Whether a humanoid may take a state: what its simulator set counts, which is its
	-- player's client or the server, and for sitting always the server.
	local function enabled(h, s)
		if not host.anyDisabled then
			return true
		end
		local r = s ~= Enum.HumanoidStateType.Seated and host.driverCopy and rigs[h]
		return host.keepsState(r and host.driverCopy(h, r.root) or h, s)
	end
	-- A humanoid takes at most one state a frame, before the physics, in
	-- host.phases.humanoids, as measured in Studio. FallingDown, GettingUp,
	-- PlatformStanding, Ragdoll and Seated neither walk, jump nor turn. In Physics it
	-- applies no force at all, and its parts move as loose assemblies, as a dead
	-- humanoid's do.
	local S = host.enumItems(Enum.HumanoidStateType)
	local ACTIVE = {
		[S.Jumping] = "Jumping",
		[S.Freefall] = "FreeFalling",
		[S.FallingDown] = "FallingDown",
		[S.GettingUp] = "GettingUp",
		[S.PlatformStanding] = "PlatformStanding",
		[S.Ragdoll] = "Ragdoll",
		[S.Physics] = "Ragdoll",
		[S.Landed] = "FreeFalling",
		[S.Flying] = "FreeFalling",
	}
	local HELD = {
		[S.PlatformStanding] = true,
		[S.FallingDown] = true,
		[S.GettingUp] = true,
		[S.Ragdoll] = true,
		[S.Physics] = true,
		[S.Seated] = true,
	}
	-- A humanoid in one of the states above, or a dead one, leaves its parts to
	-- rigid-body dynamics, unless it is seated in a seat. One that does not evaluate its
	-- state machine does too, as a ControllerManager character's does.
	function host.loose(h)
		local r = rigs[h]
		if r then
			return r.state == S.Dead
				or (HELD[r.state] == true and not (r.state == S.Seated and h.SeatPart))
				or not h.EvaluateStateMachine
		end
		return h.Health <= 0 or not h.EvaluateStateMachine
	end
	-- Entering a state sets the collisions of the torso and limbs, as Studio's does. The
	-- head and the HumanoidRootPart keep what a script gave them, until a death that
	-- breaks the joints: the root collides then, and the head too unless it is held.
	do
		local TORSO, LIMBS = { Torso = true, UpperTorso = true, LowerTorso = true }, {}
		for _, side in { "Left", "Right" } do
			LIMBS[side .. " Arm"], LIMBS[side .. " Leg"] = true, true
			for _, limb in { "UpperArm", "LowerArm", "Hand", "UpperLeg", "LowerLeg", "Foot" } do
				LIMBS[side .. limb] = true
			end
		end
		local ALL = {}
		for _, s in { "FallingDown", "Ragdoll", "Swimming", "Flying", "Dead", "Physics" } do
			ALL[S[s]] = true
		end
		function host.stateCollisions(h, s)
			local limbs, torso = ALL[s] == true, s ~= S.Jumping
			local broken = s == S.Dead and h.BreakJointsOnDeath
			local root = broken and h.Parent:FindFirstChild("HumanoidRootPart")
			local held = root and isPart(root) and root.Anchored
			for _, part in h.Parent:GetChildren() do
				local name = part.Name
				local freed = broken and (part == root or name == "Head" and not held)
				if (TORSO[name] or LIMBS[name] or freed) and isPart(part) then
					local want = if TORSO[name] then torso else limbs or freed
					if s == S.Dead then
						want = h:GetCanCollideOnDeath(part, want)
					end
					if part.CanCollide ~= want then
						part.CanCollide = want
					end
				end
			end
		end
	end
	-- How fast a humanoid goes over its floor, or up what it climbs, for its events: as
	-- Studio showed on 2026-12-23, less than half a stud a second counts as none.
	function host.paceOf(r, climbs)
		local v = r.root.AssemblyLinearVelocity
		local pace = if climbs then v.Y else ((v - (r.carry or Vector3.zero)) * Vector3.new(1, 0, 1)).Magnitude
		return if math.abs(pace) < 0.5 then 0 else pace
	end
	-- Running and Climbing fire at the start of a frame when the speed that the last one
	-- ended with is over a twentieth off the one they told last.
	function host.tellPace(h, r)
		local climbs = r.state == S.Climbing
		if climbs or r.state == S.Running then
			local pace = host.paceOf(r, climbs)
			if pace ~= r.speed and (pace == 0 or math.abs(pace - r.speed) > 0.05 * math.abs(r.speed)) then
				r.speed = pace
				host.humanoidEvent(h, if climbs then "Climbing" else "Running", pace)
			end
		end
	end
	local function state(h, s)
		local r = rigs[h]
		if r and r.state ~= s then
			local prev, loose = r.state, host.loose(h)
			local pace, climb = host.paceOf(r), host.paceOf(r, true)
			if pace ~= 0 and not r.gone and (s == S.Running or s == S.Climbing or s == S.Landed) then
				host.humanoidEvent(h, "Running", pace)
			end
			-- What a state stood for ends with it.
			if prev == S.PlatformStanding and host.mover(h).PlatformStand then
				host.mover(h).PlatformStand = false
				h.PlatformStand = false
			elseif prev == S.Seated and (h.Sit or h.SeatPart) then
				host.seats.unseat(h, r)
			end
			r.state, r.age = s, 0
			if s == S.Dead then
				host.lived[h] = true
			end
			if h.Parent then
				host.stateCollisions(h, s)
			end
			if s == S.Dead then
				if h.Health ~= 0 then
					h.Health = 0
				end
			end
			if r.gone then
				-- It left the Workspace in the state it had, which ended there.
				r.gone = nil
			elseif prev == S.Running then
				host.humanoidEvent(h, "Running", pace)
			elseif prev == S.Climbing then
				if climb ~= 0 or pace ~= 0 then
					host.humanoidEvent(h, "Climbing", climb)
				end
			elseif ACTIVE[prev] then
				host.humanoidEvent(h, ACTIVE[prev], false)
			elseif prev == S.Seated then
				h.Seated:fire(false, nil)
				host.seatedOut(h, false)
			end
			-- Died fires on leaving Dead too, which only ChangeState does.
			if s == S.Dead or prev == S.Dead then
				host.humanoidEvent(h, "Died")
			end
			if ACTIVE[s] then
				host.humanoidEvent(h, ACTIVE[s], true)
			end
			if s == S.Seated then
				h.Seated:fire(true, h.SeatPart)
				host.seatedOut(h, true)
			elseif s == S.Running then
				r.speed = pace
				host.humanoidEvent(h, "Running", pace)
			elseif s == S.Climbing then
				r.speed = climb
				if climb ~= 0 or pace ~= 0 then
					host.humanoidEvent(h, "Climbing", climb)
				end
			end
			host.humanoidEvent(h, "StateChanged", prev, s)
			if s == S.Dead and h.Parent then
				if not loose then
					host.carryOn(h)
				end
				host.die(h)
			end
			if (loose or host.loose(h)) and host.loosen then
				host.loosen(h, s)
				-- Loose parts block walkers, while a living character's do not.
				for _, part in if h.Parent then host.partsIn(h.Parent) else {} do
					mark(part)
				end
			end
		end
	end
	-- A standing humanoid holds its RootPart this far above the floor, as Roblox
	-- documents: half the RootPart's height plus HipHeight, and on an R6 rig the
	-- Left Leg's height as well.
	function host.standOf(h, root)
		local stand = root.Size.Y / 2 + host.mover(h).HipHeight
		if h.RigType == Enum.HumanoidRigType.R6 then
			local leg = h.Parent and h.Parent:FindFirstChild("Left Leg")
			if leg and isPart(leg) then
				stand += leg.Size.Y
			end
		end
		return stand
	end
	-- A humanoid holds a climbable surface that it faces: a TrussPart, or a rung. A fan of
	-- level rays from its root's middle looks for one, a 21st of its standing height
	-- apart, from 0.3 studs over the first step above its feet up to 10/7 of its height.
	-- They reach 1.2 studs on an R15 rig and 0.7 on an R6, and half as far again for a
	-- truss, and only find parts that reach into the space around them, up to one stud
	-- over the root's middle at any scale. A rung starts at the 4th to the 17th ray, with
	-- nothing below, and ends at most 17 rays higher; over a low wall any gap and then
	-- something else will do. All this is as Studio showed on 2026-12-22. Returns whether
	-- there is one.
	local function ladder(h, p, toward, scale, stand, own)
		local reach = (if h.RigType == Enum.HumanoidRigType.R15 then 1.2 else 0.7) * scale
		local step = stand / 21
		local count = math.floor(30 - 6.3 / stand)
		if count < 2 then
			return false
		end
		local rays = host.rungs(V(p.X, p.Y - stand + 0.3 + step, p.Z), step, count, toward * (reach * 1.5), p.Y + 1.02, own)
		if not rays then
			return false
		end
		local hits = table.create(count)
		for i = 1, count do
			local id = rays[3 * i - 2]
			local part = id ~= 0 and parts[id]
			local near = false
			local far = rays[3 * i - 1]
			if id ~= 0 and far == 0 then
				-- One that starts inside something, as a slope or a floor over its feet,
				-- finds what the one below it did.
				near = i == 1 or hits[i - 1]
			elseif part and not terrainParts[id] then
				if part.ClassName == "TrussPart" then
					return true
				end
				near = far <= reach
			end
			hits[i] = near
		end
		local first, last
		local foot = if hits[1] then 1 elseif hits[2] then 2 elseif hits[3] then 3 else nil
		if foot then
			for i = foot + 1, math.min(18, count) do
				if not hits[i] then
					first = i
					break
				end
			end
			last = first and first + (0.857 * stand + 0.47) // step
		else
			for i = 4, math.min(17, count) do
				if hits[i] then
					first = i
					break
				end
			end
			last = first and first + 17
		end
		if first then
			for i = first + 1, math.min(last, count) do
				if hits[i] == (foot ~= nil) then
					return true
				end
			end
		end
		return false
	end
	-- Seats, as Roblox documents them: a character that touches an enabled Seat or
	-- VehicleSeat, or that Seat:Sit seats, is welded to it by a SeatWeld, from the top
	-- of the seat to the underside of the character's thighs. Occupant, SeatPart and Sit
	-- are set, and on the humanoid's next step it enters Seated and Seated fires. While
	-- seated the character rides the seat and does not walk. A jump, another state or
	-- the seat's Disabled gets it up, and touching that seat does not sit it again for 3
	-- seconds. Once the SeatWeld goes, as when the seat is destroyed, the seat is free: a
	-- player's character then gets up, but any other humanoid stays Seated with its
	-- SeatPart until something gets it up. All this was measured in Studio. The rider does
	-- not add its mass to a vehicle.
	host.seats = (function()
		local seated = host.seated or {}
		host.seated = seated
		local seatWelds = setmetatable({}, { __mode = "k" })
		function host.seatWeld(j)
			return seatWelds[j] == true
		end
		local function ride(h, r)
			local root, weld = r.root, r.seatWeld
			local cf = r.seat.CFrame * weld.C0 * weld.C1:Inverse()
			local move = cf * root.CFrame:Inverse()
			local simulated = host.dyn.simulated
			for _, part in h.Parent:GetDescendants() do
				if part ~= root and isPart(part) and not (simulated and simulated(part)) then
					host.place(part, move * part.CFrame, true)
				end
			end
			host.place(root, cf, true)
			vel[root] = r.seat.AssemblyLinearVelocity
		end
		-- Host writes replicate only when announced.
		local function announce(obj, key)
			if host.replicate then
				host.replicate(obj, key)
			end
		end
		-- When each humanoid left each seat.
		local cooled = host.byObject()
		-- Frees the seat and forgets its weld.
		local function vacate(h, r)
			local seat, weld = r.seat, r.seatWeld
			if not seat then
				return
			end
			r.seat, r.seatWeld = nil, nil
			local left = cooled[h]
			if not left then
				left = setmetatable({}, { __mode = "k" })
				host.keep(cooled, h, left)
			end
			left[seat] = env.time()
			r.floor = seat.Material
			if weld and weld.Parent then
				weld:Destroy()
			end
			if seated[seat] == h then
				seated[seat] = nil
				seat.Occupant = nil
				announce(seat, "Occupant")
			end
		end
		local leaving = {}
		host.rises = setmetatable({}, { __mode = "k" })
		-- The order that Studio's properties change in. A humanoid that gets up by itself,
		-- dies or leaves the Workspace clears SeatPart, then Sit, then the seat; one whose
		-- Sit a script clears starts with that; and one that the seat lets go of, like a
		-- player's character, which its client gets up, clears SeatPart last.
		local function unseat(h, r, by)
			if leaving[h] then
				return
			end
			leaving[h] = true
			local gone = host.isDestroyed(h)
			local dies = not gone and (h.Health <= 0 or not h:IsDescendantOf(world))
			local player = not gone and not dies and host.playerOf(h.Parent)
			-- The player's own client sees SeatPart go first.
			host.rises[h] = by == nil and not dies or nil
			local function clear()
				if not gone and h.SeatPart then
					h.SeatPart = nil
					announce(h, "SeatPart")
				end
			end
			if dies or not by and not player then
				clear()
			end
			-- A character destroyed while seated, as by a respawn, only leaves the seat.
			if not gone and h.Sit then
				h.Sit = false
			end
			if by == "lost" or by == "sit" and not player then
				clear()
			end
			vacate(h, r)
			clear()
			leaving[h] = nil
		end
		local function lose(h, r)
			vacate(h, r)
			if h.Parent and host.playerOf(h.Parent) then
				unseat(h, r, "seat")
			end
		end
		-- When the weld leaves its seat, with the seat's other children if that is destroyed.
		local function loosed(seat, weld)
			local h = seated[seat]
			local r = h and rigs[h]
			if r and r.seatWeld == weld then
				lose(h, r)
			end
		end
		-- Whether the weld still joins the character to its seat. The seat is free once
		-- the weld has left it, and a player's character stands up, which its client
		-- simulates. It does so when the seat leaves the Workspace too.
		local function held(h, r)
			local seat, weld = r.seat, r.seatWeld
			if not seat then
				return false
			elseif weld.Parent ~= seat then
				lose(h, r)
				return false
			elseif not seat:IsDescendantOf(world) and host.playerOf(h.Parent) then
				unseat(h, r, "lost")
				return false
			end
			return weld.Part0 == seat and weld.Part1 == r.root and weld.Enabled and seat:IsDescendantOf(world)
		end
		-- From the root down to the underside of the thighs.
		local function sitting(model, root)
			local thigh = model:FindFirstChild("LeftUpperLeg")
			local hip = root:FindFirstChild("RootRigAttachment")
			if thigh and hip and isPart(thigh) and hip:IsA("Attachment") then
				return hip.Position.Y - thigh.Size.Z / 2
			end
			return -root.Size.Y / 2 - 0.5
		end
		local function facing(y)
			return CFrame.new(0, y, 0, 1, 0, -0, 0, 0, 1, 0, -1, -0)
		end
		function host.sit(seat, h)
			local model = h.Parent
			local root = model and model:FindFirstChild("HumanoidRootPart")
			if not (root and isPart(root)) or h.Health <= 0 or seat:IsDescendantOf(model) or not seat:IsDescendantOf(world) then
				return
			end
			local r = rigs[h] or host.rigOf(h)
			if h.SeatPart then
				-- Seated already: asked for another seat, it only loses the one it has.
				if h.SeatPart ~= seat then
					lose(h, r)
				end
				return
			end
			local other = seated[seat]
			if other and rigs[other] then
				if other:IsDescendantOf(world) then
					host.seats.held(other, rigs[other])
				else
					unseat(other, rigs[other])
				end
				if seated[seat] then
					return
				end
			end
			r.seat = seat
			seated[seat] = h
			seat.Occupant = h
			announce(seat, "Occupant")
			h.SeatPart = seat
			announce(h, "SeatPart")
			if not h.Sit then
				h.Sit = true
			end
			local weld = Instance.new("Weld")
			weld.Name = "SeatWeld"
			weld.C0 = facing(seat.Size.Y / 2)
			weld.C1 = facing(sitting(model, root))
			seatWelds[weld] = true
			weld.Part0, weld.Part1 = seat, root
			r.seatWeld = weld
			weld.Parent = seat
			if held(h, r) then
				ride(h, r)
			end
		end
		after.Sit = function(h, on)
			-- What a client's script sets on its own character shows on the server.
			local driven = host.copies[h] and not host.replicating and host.drives(h)
			if driven and driven ~= h and driven.Sit ~= on then
				driven.Sit = on
			end
			local r = rigs[h]
			if not on and r and h.SeatPart then
				unseat(h, r, "sit")
			end
		end
		after.Disabled = function(seat, off)
			local h = off and seated[seat]
			if h and rigs[h] then
				unseat(h, rigs[h], "seat")
			end
		end
		-- Seats in the Workspace, so a frame without any skips the touch test.
		local seats = {}
		local function trackSeat(o)
			if o:IsA("Seat") or o:IsA("VehicleSeat") then
				seats[o] = true
			end
		end
		for _, o in world:GetDescendants() do
			trackSeat(o)
		end
		world.DescendantAdded:Connect(trackSeat)
		local function anySeat()
			for seat in seats do
				if seat:IsDescendantOf(world) then
					return true
				end
				seats[seat] = nil
			end
			return false
		end
		-- A living character's body, from its feet to the top of its head, touching an
		-- enabled, empty seat that it has not left in the last 3 seconds sits on it.
		local function touchSeats(h, r, scale)
			if r.seat or HELD[r.state] or not anySeat() then
				return
			end
			local root = r.root
			local box = Vector3.new(2.2, 5.2, 1.2) * scale
			-- One that jumps up from a seat sits on it first.
			local risen = if r.state == S.Jumping then math.max((vel[root] or zero).Y, 0) / 60 else 0
			for _, id in host.overlap(root.CFrame * CFrame.new(0, -0.45 * scale - risen, 0), box, "Block") do
				local seat = parts[id]
				if seat and seats[seat] and not seat.Disabled and not seated[seat] and not seat:IsDescendantOf(h.Parent) then
					local own = cooled[host.copies[h] and host.original(h) or h]
					local left = own and own[host.copies[seat] and host.original(seat) or seat]
					-- One that stands still on a seat it left sits again once it moves.
					if not left or env.time() - left >= 3 and (vel[root] or zero).Magnitude > 0.1 then
						host.sit(seat, h)
						return
					end
				end
			end
		end
		return { ride = ride, unseat = unseat, held = held, touch = touchSeats, loosed = loosed }
	end)()
	-- The ids of the collidable parts in a character's own model that its body passes
	-- through, such as a held tool's: those joined to it and its own
	-- limbs, or for what it climbs `all`.
	-- Others in its model block it like any part, as Studio showed on 2026-12-23. The
	-- model's parts are listed again when its descendants change; nil when none collides.
	function host.ownSolids(h, r, all)
		local model = h.Parent
		if not model then
			return nil
		end
		if r.ownModel ~= model then
			if r.ownWatch then
				for _, connection in r.ownWatch do
					connection:Disconnect()
				end
			end
			r.ownModel, r.ownParts = model, nil
			local function changed()
				r.ownParts = nil
			end
			r.ownWatch = { model.DescendantAdded:Connect(changed), model.DescendantRemoving:Connect(changed) }
		end
		if not r.ownParts then
			local list = {}
			for _, d in model:GetDescendants() do
				if isPart(d) then
					table.insert(list, d)
				end
			end
			r.ownParts = list
		end
		local out, worn
		local body = not all and host.assembly(r.root)
		for _, part in r.ownParts do
			local id = ids[part]
			if id and part.CanCollide and (all or host.BODY[part.Name] or host.assembly(part) == body) then
				out = out or {}
				table.insert(out, id)
				if not all and not host.BODY[part.Name] then
					worn = worn or {}
					table.insert(worn, part)
				end
			end
		end
		if not all then
			r.worn = worn
		end
		if r.client and next(host.own.parts) then
			out = host.ownWithin(r.client, model, out)
		end
		return out
	end
	-- What a script welded to a character collides with the world at its own shape, as
	-- Studio showed on 2026-12-23. The character that moves next wears it.
	function host.bearing(r)
		if host.bears then
			host.burden()
		end
		host.bears = r ~= nil and r.worn ~= nil
		if host.bears then
			for _, part in r.worn do
				host.burden(part.CFrame - r.root.Position, part.Size - Vector3.one * 0.01, shape(part))
			end
		end
	end
	host.walking(host, parts, terrainParts)
	host.swimming(host)
	local function step(h, r, dt)
		local WALK = host.walk
		r.began = nil
		-- Movement properties come from the owning client's copy of the Humanoid.
		local m = host.mover(h)
		local root = r.root
		-- The Workspace it is in: the server's, or its client's for one a client made.
		local here = root:FindFirstAncestorOfClass("Workspace") or world
		if r.goal and h.Parent and root.Parent then
			WALK.toGoal(h, r, here, env.time())
		end
		if h.SeatPart and not (h.Parent and h:IsDescendantOf(here)) then
			host.seats.unseat(h, r)
		elseif r.seat and host.seats.held(h, r) then
			host.seats.ride(h, r)
			return
		end
		if r.board then
			host.boards.ride(h, r)
		end
		if not h.Parent or not root.Parent then
			rigs[h] = nil
			return
		end
		if host.isGrounded(root) or host.withheld(root) then
			if not host.deceased(h) and h.EvaluateStateMachine and root:IsDescendantOf(here) then
				local own = m ~= h and m.Parent and m.Parent:FindFirstChild("HumanoidRootPart")
				local now = WALK.held(h, r, (own or root).Position, host.standOf(h, root), dt)
				if now and enabled(h, now) and not host.frozen(r) then
					state(h, now)
				end
			end
			return
		end
		if host.deceased(h) or host.loose(h) or not root:IsDescendantOf(here) then
			return
		end
		-- A streaming pause holds the character still.
		if host.heldByPause and host.heldByPause(h.Parent) then
			vel[root] = zero
			return
		end
		-- It falls by the Gravity its owner's client has.
		local gravity = (m:FindFirstAncestorOfClass("Workspace") or here).Gravity
		local p = root.Position
		local v = vel[root] or zero
		local began = v
		-- One in a seat that holds it neither walks, jumps nor turns. Other states that
		-- leave a humanoid limp leave its parts to rigid-body dynamics.
		local seated = r.state == S.Seated
		local scale = host.scaleOf(h.Parent) * host.heightOf(h.Parent)
		local stand = host.standOf(h, root)
		if seated then
			-- Nothing holds it up: it lies on the bottom of the torso.
			stand = root.Size.Y / 2
		end
		r.stand = stand
		host.tellPace(h, r)
		-- Surfaces up to MaxSlopeAngle (0 to 89 degrees) are ground the humanoid walks
		-- up and stands on; steeper ones slide it down, as Roblox documents.
		local walkable = math.cos(math.rad(math.clamp(m.MaxSlopeAngle, 0, 89))) - 1e-4
		-- A humanoid that faces a climbable surface catches it, moving or not, from the
		-- ground or the air. While climbing it neither turns nor moves sideways: any input
		-- that does not point away from the surface climbs up, at 70% of WalkSpeed, and one
		-- that does climbs down, until near the ground, where it walks off instead. With no
		-- input it hangs still, and a jump throws it back at 45 degrees.
		local climbing = r.state == S.Climbing
		-- It swims from the end of the frame where its torso reached terrain water.
		ensureGrid(p, p, 4 * scale)
		local soaked = r.soaked and not seated and enabled(h, S.Swimming)
		r.soaked = nil
		if soaked then
			host.swim.enter(h, r, v, state)
			r.lost = 1
		end
		local swim = r.state == S.Swimming
			and not (h.Jump and not soaked and enabled(h, S.Jumping) and host.swim.surfaced(p))
		if r.state == S.Swimming and not swim then
			h.Jump, r.leap = false, true
			host.swim.tell(h, r, v)
		elseif host.hasWater and not swim and (r.state == S.Freefall or r.state == S.Jumping) then
			v += host.swim.drag(r, v, gravity, dt)
		end
		local own = host.ownSolids(h, r)
		local hold, look = false, root.CFrame.LookVector * flat
		if not swim and not seated and look.Magnitude > 0.01 and enabled(h, S.Climbing) then
			look = look.Unit
			-- It looks every frame while climbing, and every third one otherwise.
			r.looked = if climbing then 0 else (r.looked or 0) + 1
			if r.looked % 3 == 0 then
				-- The body of one that walked into something leans back, which lifts the
				-- rays by a tenth of a stud, as measured in Studio.
				local lean = if r.leans and not climbing then up * 0.11 else zero
				hold = ladder(h, p + lean, look, scale, stand, host.ownSolids(h, r, true))
			end
		end
		local leapt = climbing and (h.Jump or r.leap) and enabled(h, S.Jumping)
		if leapt then
			hold = false
		end
		local right, torso, headAt, head = WALK.body(h, r)
		host.bearing(r)
		local function glide(u, solid)
			return host.glide(p, u, dt, right, torso, headAt, head, walkable, solid or own)
		end
		local q, speed, floor, spin, swam
		local off = false
		local carried, turn, press = zero, 0, nil
		-- A jump leaves the ground 6% faster than JumpPower, or at the speed that reaches
		-- JumpHeight.
		local function takeoff()
			return if m.UseJumpPower
				then 1.06 * m.JumpPower
				else math.sqrt(2 * gravity * math.max(m.JumpHeight, 0))
		end
		if swim then
			host.swim.tell(h, r, v)
			local dir = if r.goal then r.dir else r.asked or r.dir
			local mean, last, turned, twist = host.swim.stroke(
				r, v, dir, m.WalkSpeed, h.Jump and not soaked and enabled(h, S.Jumping), gravity, dt, m.AutoRotate
			)
			h.Jump = false
			ensureGrid(p, p + mean * dt, 4 * scale)
			local u
			u, r.shove, spin = host.moveCharacter(m.Parent, root, last, dt, false)
			local wall, _, into
			q, speed, floor, wall, _, into = host.glide(p, mean + u - last, dt, right, torso, headAt, head, walkable, own,
				root.CFrame.Rotation, host.swim.shape(r, torso, headAt, head))
			-- What was not deflected goes on at the frame's last velocity.
			local off = speed - (mean + u - last)
			if wall then
				-- It rubs along a wall that it swims into.
				local lost = math.min(into * WALK.friction(r, parts[wall]), speed.Magnitude)
				if lost > 1e-3 then
					q -= speed.Unit * (lost * dt)
					u -= speed.Unit * lost
				end
			end
			speed = V(
				if math.abs(off.X) < 1e-3 then u.X else speed.X,
				if math.abs(off.Y) < 1e-3 then u.Y else speed.Y,
				if math.abs(off.Z) < 1e-3 then u.Z else speed.Z
			)
			swam = if spin then CFrame.Angles(0, spin * dt, 0) * turned else turned
			host.setSpin(root, twist)
			r.push, r.floorPart, r.turning, r.sway = u * flat, nil, nil, nil
			stats.steps += 1
			vel[root] = speed
			r.floor = if parts[floor] then parts[floor].Material else Enum.Material.Air
		elseif hold then
			if not climbing then
				state(h, S.Climbing)
			end
			local pace = 0.7 * m.WalkSpeed * r.dir.Magnitude
			local climb = if r.dir:Dot(look) >= -1e-3 then pace else -pace
			h.Jump = false
			ensureGrid(p, p + (r.dir * m.WalkSpeed + up * climb) * dt, 4 * scale)
			local ground, _, below = host.footing(p, right, torso, stand, own)
			local side, move = zero, nil
			if climb < 0 and ground and p.Y - ground <= 1.37 * stand then
				climb, off = 0, true
				r.floor = if parts[below] then parts[below].Material else r.floor
				move, side = WALK.toward(v * flat, r.dir * m.WalkSpeed, WALK.grip(r), dt)
			else
				-- It stops within the frame, and starts and stops climbing over a seventh of one.
				local slide = v * flat
				move = slide * math.min(1, 0.1 + 0.022 * slide.Magnitude) * (if climbing then 0 else 1)
					+ up * (climb + (v.Y - climb) * 0.143)
			end
			q, speed, floor = glide(move)
			if floor == 0 then
				floor = if ground and q.Y <= ground + stand then below else 0
			end
			speed = side + up * climb
			r.push, r.floorPart = side, nil
			stats.steps += 1
			vel[root] = speed
			r.floor = if parts[floor] then parts[floor].Material else Enum.Material.Air
		else
			-- Its legs hold it over the ground they find, like a spring.
			local ground, slope, below
			if not seated then
				ground, slope, below = host.footing(p, right, torso, stand, own)
			end
			local goal = ground and ground + stand
			-- Its legs catch the ground from a third of its height above where they rest,
			-- and then hold it to two thirds, unless what they stood on is gone. They pull
			-- the body down again.
			local grasp = (if r.floorPart and r.floorPart.Parent then WALK.hold else WALK.over) * stand
			-- One that never rose out of their reach lands as soon as it sinks.
			local lands = r.rising and v.Y <= 0 and goal ~= nil and p.Y - goal <= WALK.hold * stand
			-- A fast one lands before its legs reach the ground, by how far it falls in a
			-- little over a frame.
			if r.state == S.Freefall and not lands and not seated and v.Y * -WALK.ahead > stand * 2 / 3 then
				lands = WALK.below(h, p, stand, WALK.over * stand - v.Y * WALK.ahead) ~= nil
			end
			local on = goal
				and p.Y - goal <= grasp
				and not (v.Y > 0 and (r.leaping or p.Y > goal - 0.1) and (r.state == S.Freefall or r.state == S.Jumping))
			-- Its legs then catch it on the way. They miss one that falls past them within
			-- a frame it did not land on.
			local caught = goal
			if r.state == S.Freefall and not (on or lands) then
				caught = nil
			elseif not goal and v.Y < 0 and (lands or r.state == S.Landed) then
				local part, _, height = WALK.below(h, p, stand, -v.Y * WALK.ahead)
				caught = part and height + stand
			end
			local tug = on
				and v.Y <= 9.3
				and (r.state == S.Running or r.state == S.RunningNoPhysics or r.state == S.Climbing)
				and (if h.RigType == Enum.HumanoidRigType.R6 then 2.13 else 2.7)
			r.floorPart = if on then parts[below] else nil
			-- The floor's own velocity where it stands carries it.
			local rise = 0
			local under = r.floorPart
			-- One light enough to be shoved along carries nobody.
			local loose = under and host.dyn.key(under)
			if loose and loose.mass < host.keptMass(root) then
				under = nil
			end
			if under and under.Parent then
				carried, turn, rise = WALK.drift(under, p - up * stand)
			end
			-- What movers only offset the walk by is not part of it. WalkSpeed is the speed
			-- along a slope.
			local before, target = (v - (r.shove or zero)) * flat - carried, if seated then zero else r.dir * m.WalkSpeed
			-- What `host.crowd` starts from, when it touches another character.
			r.began, r.paced, r.aim, r.wheeled, r.sided = p, before + carried, target + carried, r.turning or 0, right
			-- Nothing limits its walk in the frame it stops climbing, which it has half of: it
			-- reaches 13.9 of 16.
			r.climbed = climbing
			local steep = on and slope.Y < walkable
			if ground and slope.Y < 1 and not steep then
				target /= math.max(1, (r.dir - up * (r.dir:Dot(slope) / slope.Y)).Magnitude)
			end
			-- ChangeState(Jumping) jumps even in the air, as Roblox's double jump
			-- example relies on.
			local jumped = not seated
				and enabled(h, S.Jumping)
				and (r.leap or leapt)
			local pace, lateral = target, target
			if jumped then
				-- It keeps its pace on the frame it jumps.
				pace, lateral = before, before
			elseif steep then
				pace, lateral = WALK.slide(before, target, WALK.grip(r), dt, slope, gravity)
			elseif (before - target).Magnitude > 1e-3 then
				local most = if climbing then 1e6 elseif r.floorPart then WALK.grip(r) else WALK.air
				pace, lateral = WALK.toward(before, target, most, dt, if climbing then 2 else r.knocked)
			end
			-- A push walked off below a hundredth of a stud a second is gone.
			if lateral.Magnitude < 0.01 and (seated or r.dir == zero) then
				lateral = zero
			end
			pace += carried
			lateral += carried
			local y = v.Y
			local cramped = jumped and not WALK.headroom(h, r, parts)
			if jumped and not cramped then
				y = takeoff()
				if r.state == S.Swimming then
					-- The water holds it back for a piece of the frame.
					y += host.swim.drag(r, up * y, gravity, dt / 4).Y
				end
				if leapt then
					y *= math.sqrt(0.5)
					pace = -look * y
					lateral = pace
				end
			end
			r.leaping = jumped or (r.leaping and v.Y > 0)
			local seat = r.leap == "seat"
			if seat then
				r.floor = Enum.Material.Air
			end
			r.leap = nil
			if jumped and h.Jump then
				h.Jump = false
			end
			-- A fixed floor whose velocity points up throws it.
			local thrown = not jumped and on and p.Y <= goal + 0.02 and not loose and rise > carried.Magnitude
			if thrown then
				y = math.max(y, WALK.throw * rise)
			end
			-- Gravity acts in pieces, and a jump's own have none of it: two for an R6 rig,
			-- and none off a seat. The legs do not hold back a jump on its way up.
			local lift
			local free = if r.knocked then r.knocked elseif not jumped or cramped or seat or leapt then 0 elseif h.RigType == Enum.HumanoidRigType.R6 then 2 else 1
			local flying = jumped
				or (r.state == S.Jumping and r.cramped)
				or ((r.state == S.Freefall or r.state == S.Jumping) and v.Y > 0 and not on)
			r.cramped = cramped
			local start = y
			local drops = (r.state == S.Freefall or r.state == S.Landed) and v.Y < -4
			lift, y = WALK.hover(p.Y, start, if flying then nil else caught, slope or up, pace, gravity, dt, free, tug, drops)
			if thrown then
				-- The legs may push it off faster, but do not hold it back.
				local thrust, off = WALK.hover(p.Y, start, nil, nil, pace, gravity, dt, free)
				if off > y then
					lift, y = thrust, off
				end
			end
			local solid = own
			if (flying or not on) and not seated and (lift > 0 or r.inside) then
				local room, over = host.above(p, math.max(lift, 0) * dt, right, torso, headAt, head, own)
				r.inside = nil
				if room then
					local bounce = WALK.bounce(r, parts[over], headAt and r.head)
					lift, y, r.inside = WALK.knock(p.Y, start, p.Y + room, bounce, gravity, dt, free)
					solid = if own then table.clone(own) else {}
					table.insert(solid, over)
				end
			end
			local last = lateral + up * y
			local mean = pace + up * lift
			local u
			u, r.shove, spin = host.moveCharacter(m.Parent, root, last, dt, on and not jumped)
			if u == last then
				u = mean
			else
				last, mean = u, u
			end
			ensureGrid(p, p + u * flat * dt, 4 * scale)
			local wall, normal, into, face
			q, speed, floor, wall, normal, into, face = glide(u, solid)
			local rubs = floor ~= 0 and on and not steep and not jumped and face.Y < 0.97 and carried == zero
			if rubs then
				q, last, floor = WALK.scrape(r, parts[floor], slope, p, v, target, goal, gravity, dt, function(at, w, time)
					-- It sinks in a little under the push.
					return host.glide(at, w, time, right, torso - WALK.sink, headAt, head, walkable, own)
				end)
				speed, mean = last, last
			end
			-- What was not deflected goes on at the frame's last velocity.
			local slowed = (speed - mean) * flat
			speed = V(
				if slowed.Magnitude < 1e-3 then last.X else speed.X,
				if math.abs(speed.Y - mean.Y) < 1e-3 then last.Y else speed.Y,
				if slowed.Magnitude < 1e-3 then last.Z else speed.Z
			)
			r.leans = wall and target ~= zero
			-- It rubs along a wall that it walks into.
			if wall and not seated then
				local along = (speed - carried) * flat
				local lost = math.min(into * WALK.friction(r, parts[wall]), along.Magnitude)
				if lost > 1e-3 then
					speed -= along.Unit * lost
					q -= along.Unit * (lost * dt)
				end
			end
			if lying and floor ~= 0 and last.Y < -4 then
				-- A lying body bounces.
				speed = V(speed.X, -last.Y * WALK.bounce(r, parts[floor]), speed.Z)
			end
			if wall and not seated and target ~= zero then
				local contacts = host.brace(q, right, torso, headAt, head, own)
				local shift, last, turned, turning =
					WALK.press(r, m.AutoRotate and r.dir, contacts, p, q, before, target, torso, dt)
				if shift then
					press = root.CFrame.Rotation
					if math.abs(turned) > 1e-4 then
						-- It turns on what it touches, and moves with that.
						press = CFrame.Angles(0, turned, 0) * press
						q = glide(shift / dt + carried + up * mean.Y)
						speed = V(last.X, 0, last.Z) + carried + up * speed.Y
						r.wheel = turning
					else
						r.wheel = 0
					end
				end
			end
			if floor == 0 and on and not flying then
				floor = below
			end
			-- A torso that catches on an edge its legs do not reach slips off it.
			local rest = not seated and floor ~= 0 and not ground and parts[floor]
			if rest then
				local at, half = rest.CFrame:PointToObjectSpace(q), rest.Size / 2
				local away = (q - rest.CFrame * at:Min(half):Max(-half)) * flat
				if away.Magnitude > 0.01 then
					r.slip = (r.slip or WALK.start) + WALK.slip * dt
					speed = V(speed.X, last.Y, speed.Z)
					q += away.Unit * (r.slip * dt)
				end
			else
				r.slip = nil
			end
			r.push = u * flat
			stats.steps += 1
			vel[root] = speed
			-- A humanoid that rises off its floor senses it for as long as its legs would
			-- have held on to it.
			local under = parts[floor] and parts[floor].Material
			if not under and r.floor ~= Enum.Material.Air and not seated and (y > 0 or v.Y > 0 or r.rising) then
				local _, material = WALK.below(h, p, stand, WALK.hold * stand)
				under = material
			end
			r.rising = floor == 0 and under ~= nil
			r.floor = under or Enum.Material.Air
			if floor ~= 0 and parts[floor] then
				r.floorVelocity = parts[floor].AssemblyLinearVelocity
			end
			-- A jump enters Jumping for a frame and then Freefall. A humanoid whose legs
			-- find no ground for over a tenth of a second enters Freefall too. It enters
			-- Landed once they do, and Running two frames later.
			if not seated then
				local now
				if jumped then
					-- Jumping lasts for a frame.
					now, r.lost = S.Jumping, 0
				elseif r.state == S.Jumping and enabled(h, S.Freefall) then
					now = S.Freefall
				elseif r.state == S.Freefall or r.state == S.Jumping then
					now = if floor == 0 and not lands
						then S.Freefall
						elseif enabled(h, S.Landed) then S.Landed
						else S.Running
					r.landing = 0
					if now == S.Landed then
						r.lost = 0
					end
				elseif floor ~= 0 or lands then
					r.lost, r.landing = 0, (r.landing or 1) + 1
					now = if r.state == S.Landed and r.landing < 2 then S.Landed else S.Running
				else
					-- One that lets go of what it climbs too high up to stand falls at once.
					r.lost = if r.dropped then 1 else (r.lost or -dt) + dt
					r.landing = (r.landing or 1) + 1
					now = if r.lost > 0.1 + 1e-6 then S.Freefall else r.state
					if now == S.Landed and r.landing > 1 then
						now = S.Running
					elseif now ~= S.Freefall and now ~= S.Landed and now ~= S.Flying and now ~= S.Swimming then
						now = S.Running
					end
				end
				r.dropped = climbing and not goal
				if r.state == S.Swimming and now == S.Running and enabled(h, S.GettingUp) then
					-- Out of the water it gets up first, on the next frame.
					now = r.state
				elseif now == S.Freefall and not enabled(h, now) then
					now = r.state
				elseif now == S.Landed and h.Jump then
					h.Jump = false
				end
				-- A humanoid takes one state a frame.
				if r.changed then
					r.landing = 0
				elseif now ~= r.state then
					-- Its listeners find it as it was before the frame, a landing one still
					-- falling. What they make its velocity stays.
					vel[root] = began
					state(h, now)
					if vel[root] == began then
						vel[root] = speed
					end
				end
			end
		end
		r.carry = carried
		-- A player whose client turns the character with the camera (RotationType
		-- CameraRelative) faces the camera's heading.
		local still = hold and not off
		local owner = not hold
			and not seated
			and m.AutoRotate
			and host.cameraFacing
			and host.playerOf(h.Parent)
		local facing = owner and host.cameraFacing(owner)
		local heading
		if swam then
			heading = nil
		elseif not still and not spin and not facing and r.dir.Magnitude > 0.01 and m.AutoRotate and not seated then
			heading = WALK.face(r, root, r.dir, dt, not r.floorPart and not swim and not off)
		else
			r.turning = nil
		end
		if press and not (hold or spin or facing) then
			heading, r.turning = press, r.wheel
		end
		if not (hold or spin or facing or heading) and turn ~= 0 then
			spin = turn
		end
		if not swam and (spin or r.turning or r.spun) then
			host.setSpin(root, up * (spin or r.turning or 0))
			r.spun = spin ~= nil or r.turning ~= nil
		end
		local cf = if swam
			then CFrame.new(q) * swam
			elseif still then CFrame.new(q) * root.CFrame.Rotation
			elseif spin then CFrame.new(q) * CFrame.Angles(0, spin * dt, 0) * root.CFrame.Rotation
			elseif facing then CFrame.lookAt(q, q + facing)
			elseif heading then CFrame.new(q) * heading
			else CFrame.new(q) * root.CFrame.Rotation
		if not swam and (cf.UpVector.Y < 1 - 1e-7 or r.sway) then
			cf = WALK.straighten(cf, r, dt)
		end
		-- Every part in the character, its accessories and tools included, moves with
		-- the root, except anchored ones, and loose ones, which rigid-body dynamics moves.
		local move = cf * root.CFrame:Inverse()
		local simulated = host.dyn.simulated
		-- A handler that ran during this step may have removed the character.
		if not h.Parent then
			return
		end
		if cf ~= root.CFrame then
			for _, part in host.partsIn(h.Parent) do
				-- A body that was loose until this frame still counts as such.
				if
					part ~= root
					and not part.Anchored
					and not (simulated and simulated(part) and host.assembly(part) ~= host.assembly(root))
				then
					host.place(part, move * part.CFrame, true)
				end
			end
			host.place(root, cf, true)
			if host.anyClient then
				host.movedOwn(host.partsIn(h.Parent), root)
			end
		end
		-- Three quarters through each frame it finds whether it is in the water.
		if host.hasWater and not seated and not r.forced and r.state ~= S.Jumping and enabled(h, S.Swimming) then
			local wet = host.swim.reaches(r, speed * (-dt / 4))
			if wet ~= (r.state == S.Swimming) then
				-- It begins to swim with the next frame.
				if wet then
					r.soaked = true
				elseif enabled(h, S.GettingUp) then
					state(h, S.GettingUp)
				end
				r.lost = 1
			end
		end
		if q.Y < here.FallenPartsDestroyHeight then
			host.fallOut(host.assemblyParts(root))
			return
		end
		host.seats.touch(h, r, scale)
		if r.floorPart or r.lastFloor then
			host.boards.touch(h, r)
		end
		if host.touchTools then
			host.touchTools(h, root, scale)
		end
	end
	-- Parts that fall too far leave the Workspace, with the models and accessories they
	-- empty. A model with a Humanoid stays.
	function host.fallOut(list)
		for _, p in list do
			local model = p.Parent
			p.Parent = nil
			while
				model
				and model ~= world
				and (model:IsA("Model") or model:IsA("Accoutrement"))
				and not model:FindFirstChildOfClass("Humanoid")
				and not model:FindFirstChildWhichIsA("BasePart", true)
			do
				local above = model.Parent
				model.Parent = nil
				model = above
			end
		end
	end
	-- A character moves in the world its owner's client sees, and one that a client
	-- made is stepped as that client's own.
	function host.stepRig(h, r, dt, step)
		if not host.anyClient then
			return step(h, r, dt)
		end
		local mover = host.mover(h)
		local c = host.contextOf(mover)
		r.client = c
		local was = host.look(if c then c.view else 0)
		if c and mover == h then
			host.onCopy(h, function()
				step(h, r, dt)
			end)
		else
			step(h, r, dt)
		end
		host.look(was)
	end
	-- The humanoids that have run with some health. Only those die without it.
	host.lived = setmetatable({}, { __mode = "k" })
	function host.deceased(h)
		return h.Health <= 0 and host.lived[h] == true
	end
	-- What is under one that has not run yet is found when it is asked for.
	function host.floorOf(h, r)
		if r.fresh then
			r.fresh = nil
			if r.root and r.root.Parent and h:IsDescendantOf(world) then
				flush()
				local p, stand = r.root.Position, host.standOf(h, r.root)
				local reach = host.walk.hold * stand
				ensureGrid(p, p - up * (stand + reach), 4)
				local ground, material = host.walk.below(h, p, stand, reach)
				r.floor = if ground then material else Enum.Material.Air
			end
		end
		return r.floor
	end
	local driver
	local humans = {}
	local function register(h, root, body)
		local r = {
			root = root,
			body = body,
			dir = zero,
			floor = Enum.Material.Air,
			state = Enum.HumanoidStateType.RunningNoPhysics,
			fresh = true,
			speed = 0,
		}
		if not rigs[h] then
			table.insert(humans, h)
		end
		rigs[h] = r
		host.bodied(h)
		if not driver then
			driver = heartbeat:Connect(function(dt)
				flush()
				host.settleBodies()
				host.settleImpulses()
				local started = os.clock()
				-- Step each active rig in registration order. Defer newly
				-- registered characters to the next frame.
				for i = 1, #humans do
					local human = humans[i]
					local rig = rigs[human]
					if rig then
						host.stepRig(human, rig, dt, step)
						rig.fresh, rig.changed, rig.knocked = nil, nil, nil
					end
				end
				host.crowd(humans, dt)
				host.physicsTime(started)
				for i = #humans, 1, -1 do
					if not rigs[humans[i]] then
						table.remove(humans, i)
					end
				end
				if not next(rigs) then
					driver:Disconnect()
					driver = nil
				end
			end)
		end
		return r
	end
	local function rig(h)
		if rigs[h] then
			return rigs[h]
		end
		local root = assert(h.Parent:FindFirstChild("HumanoidRootPart"), "Missing HumanoidRootPart")
		return register(h, root, { root })
	end
	host.rigOf = rig
	-- Every humanoid in the Workspace with a HumanoidRootPart stands, falls and jumps
	-- from the moment it is there, whether or not a script has moved it.
	;(function()
		local function arrive(o)
			local model = o.Parent
			local h = if o.ClassName == "Humanoid"
				then o
				elseif o.Name == "HumanoidRootPart" and model then model:FindFirstChildOfClass("Humanoid")
				else nil
			local root = h and model and model:FindFirstChild("HumanoidRootPart")
			local from = host.cameFrom
			if h == o and not (from and (from == world or from:IsDescendantOf(world))) then
				-- One that enters the Workspace starts anew, with no jump asked for.
				if h.Jump then
					h.Jump = false
				end
				local r = rigs[h]
				if r then
					r.state, r.fresh, r.want, r.gone, r.lost = Enum.HumanoidStateType.RunningNoPhysics, true, nil, nil, nil
				end
			end
			if root and isPart(root) and not rigs[h] then
				rig(h)
			end
			if h == o and host.enterBody then
				host.enterBody(h)
			end
			if h == o then
				host.keepStatus(h)
			elseif model and o.ClassName == "NumberValue" and model.ClassName == "Humanoid" then
				host.keepStatus(model)
			end
		end
		host.oncePlaced(function()
			for _, o in world:GetDescendants() do
				arrive(o)
			end
			world.DescendantAdded:Connect(arrive)
		end)
		host.arrive = arrive
	end)()
	-- Living characters collide side by side when their roots' collision groups
	-- collide, by the parts of their bodies that collide: the root, torso and head, and
	-- the limbs in the states that let them. Legs stand on what is below them, so parts
	-- that meet from above do not push. A character that walks into
	-- another stops at it, and the two share their approach by their masses, as a
	-- contact without bounce, which each controller then walks off. The overlap is
	-- split by mass, along the footprints' shallowest axis, without passing through
	-- walls. An anchored character is a wall like any other.
	;(function()
		local WALK = host.walk
		local function moveBy(h, root, delta, turned)
			local move = CFrame.new(delta)
			if turned then
				local at = CFrame.new(root.Position)
				move *= at * CFrame.Angles(0, turned, 0) * at:Inverse()
			end
			local simulated = host.dyn.simulated
			for _, part in host.partsIn(h.Parent) do
				if part ~= root and not part.Anchored and not (simulated and simulated(part)) then
					host.place(part, move * part.CFrame, true)
				end
			end
			host.place(root, move * root.CFrame, true)
		end
		-- A character's inverse mass, by its parts' boxes and densities.
		local function weight(c)
			if c.w == nil then
				local mass = 0
				for _, part in host.partsIn(c.h.Parent) do
					if not part.Massless and not part.Anchored and not host.dyn.simulated(part) then
						local size = part.Size
						mass += size.X * size.Y * size.Z * part.CurrentPhysicalProperties.Density
					end
				end
				c.w = 1 / math.max(mass, 1e-3)
			end
			return c.w
		end
		-- Its colliding parts as upright boxes along the root's heading, from the root's
		-- middle. Parts inside the root's own box add nothing.
		local function boxes(c)
			if c.boxes then
				return c.boxes
			end
			local list, root = {}, c.root
			c.boxes = list
			local solid = root.CanCollide
			if solid then
				table.insert(list, { at = zero, half = c.half })
			end
			for _, part in c.h.Parent:GetChildren() do
				if part ~= root and host.BODY[part.Name] and isPart(part) and part.CanCollide then
					local cf, s = part.CFrame, part.Size / 2
					local x, y, z = cf.RightVector * s.X, cf.UpVector * s.Y, cf.LookVector * s.Z
					local function along(axis)
						return math.abs(x:Dot(axis)) + math.abs(y:Dot(axis)) + math.abs(z:Dot(axis))
					end
					local half = V(along(c.right), along(up), along(c.back))
					local at = cf.Position - root.Position
					local inside = solid
						and math.abs(at:Dot(c.right)) + half.X <= c.half.X + 0.02
						and math.abs(at:Dot(c.back)) + half.Z <= c.half.Z + 0.02
						and math.abs(at.Y) + half.Y <= c.half.Y + 0.15
					if not inside then
						table.insert(list, { at = at, half = half })
					end
				end
			end
			return list
		end
		-- The shallowest overlap of two footprints and its direction from a to b.
		local function overlap(a, b, gap, ha, hb)
			local best, normal = math.huge, nil
			for _, axis in { a.right, a.back, b.right, b.back } do
				local dist = gap:Dot(axis)
				local ra = ha.X * math.abs(a.right:Dot(axis)) + ha.Z * math.abs(a.back:Dot(axis))
				local rb = hb.X * math.abs(b.right:Dot(axis)) + hb.Z * math.abs(b.back:Dot(axis))
				local over = ra + rb - math.abs(dist)
				if over <= 0 then
					return nil
				elseif over < best then
					best, normal = over, if dist < 0 then -axis else axis
				end
			end
			return best, normal
		end
		-- The deepest such overlap of any two of their parts, and those parts.
		local function meet(a, b)
			local gap = (b.at or b.root.Position) - (a.at or a.root.Position)
			local depth, normal, one, other
			for _, p in boxes(a) do
				for _, q in boxes(b) do
					local between = gap + q.at - p.at
					local rise = p.half.Y + q.half.Y - math.abs(between.Y)
					if rise > 0 then
						local over, n = overlap(a, b, between * flat, p.half, q.half)
						if over and over < rise and over > (depth or 0) then
							depth, normal, one, other = over, n, p, q
						end
					end
				end
			end
			return depth, normal, one, other
		end
		-- Moves one by what is left of `shift` after walls, and turns it.
		local function carry(c, shift, turned, dt)
			local p = c.root.Position
			local q = p
			if shift.Magnitude > 1e-4 then
				ensureGrid(p, p + shift, 4 * c.scale)
				local own = rigs[c.h] and host.ownSolids(c.h, rigs[c.h])
				host.bearing(rigs[c.h])
				q = host.glide(p, shift / dt, dt, c.right, c.half, nil, nil, 0.65, own)
			end
			turned = if turned and math.abs(turned) > 1e-5 then turned else nil
			if q ~= p or turned then
				moveBy(c.h, c.root, (q - p) * flat, turned)
			end
		end
		-- One as WALK.meet takes it: as it was when the frame began, before its walk.
		local function mass(c)
			if c.body then
				return c.body
			end
			local r, w = rigs[c.h], weight(c)
			local v = vel[c.root] or zero
			local body = { c = c, x = v.X, z = v.Z, tx = 0, tz = 0, w = w, i = 0, spin = 0, turned = 0, mx = 0, mz = 0 }
			body.from, body.right, body.back = c.root.Position, c.right, c.back
			if r.began then
				local was, aim, side = r.paced, r.aim, r.sided
				body.x, body.z, body.tx, body.tz, body.from = was.X, was.Z, aim.X, aim.Z, r.began
				body.right, body.back = side, up:Cross(side)
				body.free = r.climbed
			end
			local owner = host.cameraFacing and host.playerOf(c.h.Parent)
			-- One on a ladder, in a seat or turned by the camera keeps its heading.
			if (r.began or r.calm) and not c.h.Sit and not (owner and host.cameraFacing(owner)) then
				body.i = w / (WALK.inertia * (c.half.X * c.half.X + c.half.Z * c.half.Z))
				if r.began and c.h.AutoRotate and r.dir.Magnitude > 0.01 then
					body.spin = r.wheeled
					body.left = (math.atan2(-r.dir.X, -r.dir.Z) - math.atan2(-body.right.Z, body.right.X) + math.pi)
							% (2 * math.pi)
						- math.pi
				end
			end
			c.body = body
			return body
		end
		function host.crowd(list, dt)
			if #list < 2 then
				return
			end
			local active, grid, cell = {}, {}, 4
			for _, h in list do
				local r = rigs[h]
				local root = r and r.root
				if
					root
					and h.Parent
					and root.Parent
					and not host.deceased(h)
					and root:IsDescendantOf(world)
					and not host.loose(h)
				then
					local scale = host.scaleOf(h.Parent) * host.heightOf(h.Parent)
					local right = root.CFrame.RightVector * flat
					right = if right.Magnitude > 1e-4 then right.Unit else Vector3.xAxis
					local entry = { h = h, root = root, scale = scale, stand = host.standOf(h, root), half = root.Size / 2 }
					entry.right, entry.back = right, up:Cross(right)
					table.insert(active, entry)
					cell = math.max(cell, 4.5 * scale)
				end
			end
			if #active < 2 then
				return
			end
			for i, a in active do
				local p = a.root.Position
				a.x, a.z = math.floor(p.X / cell), math.floor(p.Z / cell)
				local key = a.x .. ":" .. a.z
				grid[key] = grid[key] or {}
				table.insert(grid[key], i)
			end
			local bodies, contacts, pairs_ = {}, {}, {}
			for i, a in active do
				for dx = -1, 1 do
					for dz = -1, 1 do
						for _, j in grid[(a.x + dx) .. ":" .. (a.z + dz)] or {} do
							local b = active[j]
							if j <= i or not host.collidable(host.groupOf(a.root), host.groupOf(b.root)) then
								continue
							end
							if a.root.Anchored or b.root.Anchored then
								continue
							end
							local rise = a.root.Position.Y - b.root.Position.Y
							if rise >= 6 * b.scale or -rise >= 6 * a.scale then
								continue
							end
							local depth, n, one, other = meet(a, b)
							if not depth then
								continue
							end
							local va, vb = vel[a.root] or zero, vel[b.root] or zero
							-- Within a hundredth of a stud, closing at under a hundredth of a
							-- stud a second, they rest in contact.
							if (va - vb):Dot(n) <= 0.01 and depth <= 0.01 then
								continue
							end
							table.insert(pairs_, { a, b })
							for _, c in { a, b } do
								if not c.body then
									table.insert(bodies, mass(c))
								end
							end
							local p, q = a.body, b.body
							if p.free or q.free then
								p.free, q.free = true, true
							end
							local between = (q.from + other.at - p.from - one.at) * flat
							local _, way, points = WALK.touch(p, q, between, one.half, other.half)
							local rub = WALK.friction(rigs[a.h], b.root)
							for _, t in points do
								local at = t.point + one.at
								local to = at + p.from - q.from
								table.insert(contacts, {
									a = p,
									b = q,
									nx = way.X,
									nz = way.Z,
									ax = at.X,
									az = at.Z,
									bx = to.X,
									bz = to.Z,
									gap = t.gap,
									rub = rub,
								})
							end
						end
					end
				end
			end
			if #pairs_ == 0 then
				return
			end
			WALK.meet(bodies, contacts, dt)
			for _, body in bodies do
				local c = body.c
				local r = rigs[c.h]
				if not (r and c.root.Parent) then
					continue
				end
				vel[c.root] = V(body.x, (vel[c.root] or zero).Y, body.z)
				local now = math.atan2(-c.right.Z, c.right.X)
				local turned = math.atan2(-body.right.Z, body.right.X) + body.turned - now
				turned = if body.i > 0 then (turned + math.pi) % (2 * math.pi) - math.pi else 0
				local p = c.root.Position
				c.at, c.turned = V(body.from.X + body.mx, p.Y, body.from.Z + body.mz), turned
				if body.i > 0 then
					c.right = CFrame.Angles(0, now + turned, 0).RightVector
					c.back = up:Cross(c.right)
					host.setSpin(c.root, up * body.spin)
					r.turning, r.spun = if body.left then body.spin else nil, true
				end
			end
			-- What still overlaps parts by their masses.
			for _, pair in pairs_ do
				local a, b = pair[1], pair[2]
				local depth, n = nil, nil
				if a.at and b.at then
					depth, n = meet(a, b)
				end
				if depth and depth > 0.01 then
					local wa, wb = weight(a), weight(b)
					local push = (depth - 0.01) / (wa + wb)
					a.at -= n * (push * wa)
					b.at += n * (push * wb)
				end
			end
			for _, body in bodies do
				local c = body.c
				if c.at and c.root.Parent then
					carry(c, (c.at - c.root.Position) * flat, c.turned, dt)
				end
			end
		end
	end)()
	-- A CylindricalConstraint is two Rapier joints between the same bodies: one keeps
	-- Attachment1 on Attachment0's X axis, sliding, and one keeps both attachments'
	-- frames, tilted by InclinationAngle about their Z axes, turning only about the
	-- tilted X axis. A UniversalConstraint joins the attachments and stops Attachment1
	-- twisting about Attachment0's X axis by keeping their secondary axes perpendicular
	-- (src/drives.rs), which they turn to be first. For MaxAngle, which bounds each axis
	-- across X, a square cone, Attachment1's frame has a quarter turn about X, so that
	-- the secondary axes line up.
	-- Studio lets a limit give by 0.05 studs, or about 0.87 degrees.
	local GIVE, TILT = 0.05, 0.0152
	function host.cylinderTilt(c)
		return CFrame.Angles(0, 0, math.rad(c.InclinationAngle))
	end
	function host.compoundJoint(c, kind, ka, fa, kb, fb, newKey)
		if not c then
			return kind == "cylindrical" or kind == "universal" or kind == "plane" or kind == "torsion"
		end
		local D = host.dynamics
		local a, b = c.Attachment0.WorldCFrame, c.Attachment1.WorldCFrame
		local la, lb = fa:ToObjectSpace(a), fb:ToObjectSpace(b)
		local key = newKey()
		if kind == "plane" then
			D.joint(key, ka, la, kb, lb, "generic", { locked = 1, snap = true })
			return { key = key, c = c, kind = kind }
		elseif kind == "torsion" then
			-- Springs on the swing of each frame's Y axis, turned onto X, toward
			-- alignment, with Stiffness and Damping as forces and at most MaxTorque.
			local onX = CFrame.Angles(0, 0, math.pi / 2)
			local spring = { axis = 0, stiffness = c.Stiffness, damping = c.Damping, max = math.min(c.MaxTorque, 3e38) }
			local motors = { table.clone(spring), table.clone(spring) }
			motors[1].axis, motors[2].axis = 4, 5
			local bounds = {}
			if c.LimitsEnabled then
				local m = math.rad(c.MaxAngle)
				bounds = { { 4, -m, m }, { 5, -m, m } }
			end
			D.joint(key, ka, la * onX, kb, lb * onX, "generic", { locked = 0, bounds = bounds, motors = motors, forces = true })
			return { key = key, c = c, kind = kind }
		elseif kind == "universal" then
			local quarter = if b.UpVector:Dot(a.LookVector) <= 0 then -math.pi / 2 else math.pi / 2
			local bounds = {}
			if c.LimitsEnabled then
				local m = math.rad(c.MaxAngle) + TILT
				bounds = { { 4, -m, m }, { 5, -m, m } }
			end
			D.joint(key, ka, la, kb, lb * CFrame.Angles(quarter, 0, 0), "generic", {
				locked = 7,
				snap = true,
				bounds = bounds,
				-- Attachment1's own Y axis in the turned frame.
				square = { 0, 0, if quarter > 0 then -1 else 1 },
				restitution = if c.LimitsEnabled then c.Restitution else 0,
			})
			return { key = key, c = c, kind = kind }
		end
		local slide = {}
		if c.LimitsEnabled then
			slide = { { 0, c.LowerLimit - GIVE, c.UpperLimit + GIVE } }
		end
		D.joint(key, ka, la, kb, lb, "generic", {
			locked = 6,
			snap = true,
			bounds = slide,
			restitution = if c.LimitsEnabled then c.Restitution else 0,
		})
		local turn = {}
		if c.AngularLimitsEnabled then
			turn = { { 3, math.rad(c.LowerAngle) - TILT, math.rad(c.UpperAngle) + TILT } }
		end
		local tilt = host.cylinderTilt(c)
		local key2 = newKey()
		D.joint(key2, ka, la * tilt, kb, lb * tilt, "generic", {
			locked = 48,
			snap = true,
			bounds = turn,
			restitution = if c.AngularLimitsEnabled then c.AngularRestitution else 0,
		})
		return { key = key, key2 = key2, c = c, kind = kind }
	end
	-- A LineForce's force on Attachment0's body, toward Attachment1 for a positive
	-- Magnitude, and where it and the reaction apply (nil for the center of mass).
	function host.lineForce(c)
		local a0, a1 = c.Attachment0, c.Attachment1
		local from = if c.ApplyAtCenterOfMass then a0.Parent.AssemblyCenterOfMass else a0.WorldPosition
		local line = a1.WorldPosition - from
		local d = line.Magnitude
		if d < 1e-6 then
			return Vector3.zero, nil, nil
		end
		local m = c.Magnitude
		if c.InverseSquareLaw then
			m = math.clamp(m / (d * d), -c.MaxForce, c.MaxForce)
		end
		local at0 = if c.ApplyAtCenterOfMass then nil else a0.WorldPosition
		local at1 = if c.ApplyAtCenterOfMass then nil else a1.WorldPosition
		return line / d * m, at0, at1
	end
	-- The turn of Attachment1's tilted Y axis from Attachment0's about the rotation axis.
	function host.cylinderAngle(c)
		local a, b = c.Attachment0, c.Attachment1
		if not (a and b and a.Parent and b.Parent) then
			return 0
		end
		local tilt = host.cylinderTilt(c)
		local f0, f1 = a.WorldCFrame * tilt, b.WorldCFrame * tilt
		local y0, y1 = f0.UpVector, f1.UpVector
		return math.atan2(f0.RightVector:Dot(y0:Cross(y1)), y0:Dot(y1))
	end
	-- A servo pulls its axis to the target as a critically damped spring does, at a
	-- rate of half its responsiveness, whatever the mass, at most at its speed and with
	-- at most its force, as measured in Studio.
	function host.servo(key, axis, target, most, speed, responsiveness)
		host.dynamics.drive(
			key,
			axis,
			1,
			"spring",
			Vector3.new(target, 0, 0),
			Vector3.one * math.clamp(most, 0, 3e38),
			nil,
			speed,
			responsiveness / 2
		)
	end
	-- A motor drives its axis to a velocity with at most its force, a turning one
	-- speeding up by at most its acceleration and a sliding one pushing with at most
	-- what gives that acceleration to the bodies' mass.
	function host.engine(key, axis, velocity, most, accel)
		local max = Vector3.one * math.clamp(most, 0, 3e38)
		host.dynamics.drive(key, axis, 1, "velocity", Vector3.new(velocity, 0, 0), max, nil, nil, nil, math.clamp(accel, 0, 3e38))
	end
	-- Each axis runs its actuator as a hinge's or a prismatic's does.
	function host.driveCylinder(j)
		local c = j.c
		local act = c.ActuatorType
		if act == Enum.ActuatorType.Motor then
			host.engine(j.key, 0, c.Velocity, c.MotorMaxForce, c.MotorMaxAcceleration)
		elseif act == Enum.ActuatorType.Servo then
			host.servo(j.key, 0, c.TargetPosition, c.ServoMaxForce, c.Speed, c.LinearResponsiveness)
		end
		act = c.AngularActuatorType
		if act == Enum.ActuatorType.Motor then
			host.engine(j.key2, 3, c.AngularVelocity, c.MotorMaxTorque, c.MotorMaxAngularAcceleration)
		elseif act == Enum.ActuatorType.Servo then
			host.servo(j.key2, 3, math.rad(c.TargetAngle), c.ServoMaxTorque, c.AngularSpeed, c.AngularResponsiveness)
		end
	end
	-- Rigid-body dynamics in the server's Workspace. Enabled rigid joints join parts
	-- into assemblies, and an assembly with an anchored part is grounded. Each loose
	-- assembly is a body with a collider per part, simulated at 240 Hz, four steps a
	-- frame: it falls under Workspace.Gravity, collides with other bodies, grounded
	-- parts, terrain and characters by CanCollide and collision group, and comes to
	-- rest. Mass, friction and elasticity come from CurrentPhysicalProperties, friction
	-- and elasticity averaging over a contact without their weights. Massless parts
	-- add no mass unless every part is massless. Parts inside a model with a Humanoid
	-- move with the character, which is a body of the character's mass. Each
	-- frame the body starts at the character, moving at the velocity the
	-- controller meant it to walk at, and touches only loose bodies: they push each
	-- other by their masses, and the character's velocity becomes that velocity
	-- with the contacts' change, which the controller then walks off. The body
	-- neither falls nor turns and has no friction; a character standing on a body
	-- weighs on it instead, and characters push each other in the character
	-- controller (host.crowd). A dead
	-- humanoid's parts, and those of one in the Physics state, are loose assemblies
	-- instead, by their joints and their own CanCollide. Nothing runs until a loose
	-- assembly appears.
	-- The server's Workspace has one such world, and each client one of its own for the
	-- loose parts its scripts made, which fall on what the client sees: its own parts,
	-- the server's near them, which move as they do on the server, and characters. Its
	-- own character is pushed back; other characters only push.
	local bodyOf, limbs, simulations = {}, {}, {}
	-- Parts anchored while they moved, whose velocity still reads but moves nothing
	-- on them until it is written again.
	local coasting = setmetatable({}, { __mode = "k" })
	function host.surfaceOf(p)
		if coasting[p] and not bodyOf[p] then
			return zero, zero
		end
		return p.AssemblyLinearVelocity, p.AssemblyAngularVelocity
	end
	-- As Studio showed on 2026-12-23, an assembly takes four short steps a frame while it
	-- is a character's, or was, in the first frame of its parts, and for sixteen frames
	-- after a script moved it, set its velocity, or joined, split or reparented it. Any
	-- other takes one long step, which is when it finds what it hits.
	local rigged, stepped = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
	local BRISK = 16
	local function brisk(list)
		local lasts = 1
		for _, p in list do
			local model = p.Parent
			while not rigged[p] and model and model.ClassName ~= "Workspace" do
				if model:FindFirstChildOfClass("Humanoid") and model:FindFirstChild("HumanoidRootPart") then
					rigged[p] = true
				end
				model = model.Parent
			end
			if rigged[p] then
				return math.huge
			elseif stepped[p] then
				lasts = BRISK
			end
		end
		return lasts
	end
	function host.simulate(world, D, client)
		local sim = { D = D, client = client, world = world }
		table.insert(simulations, sim)
		local engaged, topology = false, true
		local bodies, byKey = {}, {}
		-- The body a part is in, if it is in this world.
		local function bodyIn(p)
			local body = bodyOf[p]
			return if body and body.sim == sim then body else nil
		end
		-- What joins, moves or is a part here, in the order of the tree, or on a client
		-- the order it came.
		local function items()
			return if client then host.held(client) else world:GetDescendants()
		end
		local statics, capsules, dirty = {}, {}, {}
		local capsuleOf, sentOf, massOf, wornOf = {}, {}, {}, {}
		local nextKey = 0
		local FRAME = 1 / 60
		-- Stepping runs while there is work: a regroup, an awake body, or bodies with
		-- characters about. Edits wake it, so a test whose bodies sleep can stall.
		local ticking, tick
		local function wake()
			if not ticking then
				ticking = heartbeat:Connect(tick)
			end
		end
		local function newKey()
			nextKey += 1
			return nextKey
		end
		-- The living humanoid whose model, with a HumanoidRootPart, holds a part.
		-- While the assemblies regroup, each parent is asked once for all its parts.
		local ownerIn
		local function livingOwner(p)
			local parent = p.Parent
			local known = ownerIn and parent and ownerIn[parent]
			if known ~= nil then
				return known or nil
			end
			local node, owner = parent, nil
			while node and node.ClassName ~= "Workspace" do
				local h = node:IsA("Model") and node:FindFirstChildOfClass("Humanoid")
				if h then
					local root = node:FindFirstChild("HumanoidRootPart")
					owner = if host.loose(h) or not (root and isPart(root)) then nil else h
					break
				end
				node = node.Parent
			end
			if ownerIn and parent then
				ownerIn[parent] = owner or false
			end
			return owner
		end
		-- Characters, accessories and held tools move with their character, unless
		-- the humanoid is dead or in the Physics state. Parts that no rigid joint holds
		-- to the HumanoidRootPart, such as a limb whose joint a script disabled, are
		-- loose bodies instead, found when the assemblies regroup.
		local function inCharacter(p)
			return not limbs[p] and not host.astray(p) and livingOwner(p) ~= nil
		end
		-- A living character's own body does not block walkers. What else a script put in
		-- its model does.
		if not client then
			local BODY = { Head = true, HumanoidRootPart = true }
			host.BODY = BODY
			for _, name in { "Torso", "UpperTorso", "LowerTorso" } do
				BODY[name] = true
			end
			for _, side in { "Left", "Right" } do
				for _, limb in { " Arm", " Leg", "UpperArm", "LowerArm", "Hand", "UpperLeg", "LowerLeg", "Foot" } do
					BODY[side .. limb] = true
				end
			end
			function host.embodied(p)
				-- An anchored character is as solid as anything else that stays put.
				return BODY[p.Name] == true and inCharacter(p) and not host.isGrounded(p)
			end
			host.watchChanges(function(p, key)
				if key == "Anchored" and BODY[p.Name] and p.Parent then
					for _, part in p.Parent:GetChildren() do
						if part ~= p and BODY[part.Name] and isPart(part) then
							mark(part)
						end
					end
				end
			end, { Anchored = true })
		end
		if not client then
			function host.dyn.simulated(p)
				return bodyOf[p] ~= nil
			end
		end
		local function collider(p, massless)
			local props = p.CurrentPhysicalProperties
			local set = host.setMass(p)
			local bit, mask = host.groupBits(host.groupOf(p))
			return {
				id = ids[p],
				cf = p.CFrame,
				size = p.Size,
				kind = shape(p),
				density = if massless then 0 elseif set then props.Density * set / host.ownMass(p) else props.Density,
				friction = props.Friction,
				elasticity = props.Elasticity,
				frictionWeight = props.FrictionWeight,
				elasticityWeight = props.ElasticityWeight,
				collide = p.CanCollide,
				group = bit,
				mask = mask,
			}
		end
		-- A fixed part with a velocity carries what lies on it.
		local function fixed(p)
			local spec = collider(p, false)
			local v, spin = host.surfaceOf(p)
			if v ~= zero or spin ~= zero then
				spec.velocity, spec.spin, spec.center = v, spin, p.AssemblyCenterOfMass
			end
			return spec
		end
		-- A fixed collider for one of terrain's surfaces, whose materials D knows.
		do
			local list = {}
			for i, name in host.terrain.materials do
				local p = PhysicalProperties.new(Enum.Material[name])
				list[i] = { p.Friction, p.Elasticity, p.FrictionWeight, p.ElasticityWeight }
			end
			D.earth(list)
		end
		local function ground(id)
			local s = terrainShapes[id]
			local bit, mask = host.groupBits("Default")
			return { id = id, cf = s.cf, size = s.size, kind = s.kind, collide = true, group = bit, mask = mask }
		end
		-- A fixed collider for a solid part or terrain surface outside every body.
		local function syncStatic(id, solid)
			local p = parts[id]
			local keep = engaged and solid and p ~= nil
			if keep and not terrainParts[id] then
				keep = not bodyIn(p) and not inCharacter(p)
			end
			local k = statics[id]
			if not keep then
				if k then
					D.static(k)
					statics[id] = nil
					wake()
				end
				return
			end
			k = k or newKey()
			statics[id] = k
			wake()
			if terrainParts[id] then
				D.static(k, ground(id))
			else
				D.static(k, fixed(p))
			end
		end
		-- On a client, the server's parts and terrain near its loose parts: a fixed
		-- collider for a grounded one and a body that follows any other.
		local near = {}
		function sim.placed(id, solid)
			if engaged then
				syncStatic(id, solid)
			end
		end
		function sim.gone(id)
			if statics[id] then
				D.static(statics[id])
				statics[id] = nil
				wake()
			end
		end
		function sim.surfaced(id)
			if statics[id] then
				syncStatic(id, true)
			end
			sim.moved(id)
		end
		function sim.moved(id)
			if near[id] then
				near[id].moved = true
				wake()
			end
		end
		if not client then
			sim.sides = host.sides(host, D, parts, terrainParts, {
				static = syncStatic,
				free = function(p)
					return not bodyIn(p) and not inCharacter(p)
				end,
			})
			local upsert, remove = host.upsert, host.remove
			host.upsert = function(id, cf, size, kind, solid, view, flesh, fixed)
				upsert(id, cf, size, kind, solid, view, flesh, fixed)
				if not view then
					sim.placed(id, solid)
				end
				if view then
					sim.sides.touch(view, id)
				end
				for i = 2, #simulations do
					local other = simulations[i]
					if view == other.client.view then
						other.placed(id, solid)
					elseif not view then
						other.moved(id)
					end
				end
			end
			host.remove = function(id)
				remove(id)
				if host.own.views[id] then
					sim.sides.touch(host.own.views[id], id)
				end
				for _, other in simulations do
					other.gone(id)
					other.moved(id)
				end
			end
		end
		local function surround()
			local want, order = {}, {}
			for _, body in bodies do
				if not body.asleep or not body.near then
					body.near = {}
					for _, p in body.parts do
						local reach = p.Size + Vector3.one * (1 + 4 * FRAME * (vel[p] or zero).Magnitude)
						ensureGrid(p.Position, p.Position, reach.Magnitude / 2, world)
						for _, id in host.viewed(world, host.overlap, p.CFrame, reach, "Block") do
							if not host.own.parts[id] then
								body.near[id] = true
							end
						end
					end
				end
				for id in body.near do
					if not want[id] then
						want[id] = true
						table.insert(order, id)
					end
				end
			end
			table.sort(order)
			local function part(id)
				local s = terrainShapes[id]
				if not s then
					return fixed(parts[id])
				end
				return ground(id)
			end
			local function drop(id)
				local n = near[id]
				if n then
					near[id] = nil
					if n.still then
						D.static(n.key)
					else
						D.remove(n.key)
					end
				end
			end
			for _, id in order do
				local p, terrain = parts[id], terrainParts[id]
				local solid, still = false, true
				if terrain then
					solid = terrain ~= Enum.Material.Water
				elseif p then
					solid = p.CanCollide and not inCharacter(p)
					still = solid and host.isGrounded(p)
				end
				local n = near[id]
				if n and (not solid or n.still ~= still) then
					drop(id)
					n = nil
				end
				if solid and not n then
					n = { key = newKey(), still = still, moved = still }
					near[id] = n
					if not still then
						D.body(n.key, p.CFrame, "kinematic", { part(id) })
					end
				end
				if n and not still then
					D.kinematic(n.key, p.CFrame)
				elseif n and n.moved then
					D.static(n.key, part(id))
				end
				if n then
					n.moved = false
				end
			end
			for id in near do
				if not want[id] then
					drop(id)
				end
			end
		end
		-- (Re)create a body from its parts' current state, keeping its velocity.
		local function build(body)
			local all = true
			for _, p in body.parts do
				all = all and p.Massless
			end
			local list = {}
			flush()
			for _, p in body.parts do
				table.insert(list, collider(p, p.Massless and not all))
			end
			local ref = body.parts[1]
			local cf = ref.CFrame
			body.offsets = {}
			for _, p in body.parts do
				-- Straightened as a part's own frame is: a body built again and again
				-- would add the rounding of each time to the next, and come apart.
				body.offsets[p] = host.math.stored("part", cf:ToObjectSpace(p.CFrame))
			end
			local mass, com = D.body(body.key, cf, "dynamic", list, vel[ref] or zero, ref.AssemblyAngularVelocity)
			body.mass, body.com = mass, cf:PointToObjectSpace(com)
			body.asleep, body.quick, body.view = false, false, if client then client.view else 0
		end
		-- Where a body is: its parts hold their offsets from there.
		local function placeOf(body)
			local ref = body.parts[1]
			return ref.CFrame * body.offsets[ref]:Inverse()
		end
		-- Motors moved these parts of a body, which keeps its place and speed.
		function host.dyn.posed(list)
			local turned = {}
			for _, p in list do
				local body = bodyOf[p]
				if body and body.offsets then
					turned[body] = turned[body] or {}
					turned[body][p] = true
				end
			end
			for body, set in turned do
				local cf
				for _, p in body.parts do
					if not set[p] then
						-- Straightened, or the rounding of each pose grows in the next.
						cf = host.math.stored("part", p.CFrame * body.offsets[p]:Inverse())
						break
					end
				end
				if cf then
					local places = {}
					for i, p in body.parts do
						if set[p] then
							local old = body.offsets[p]
							body.offsets[p] = cf:ToObjectSpace(p.CFrame)
							places[i] = body.offsets[p] * old:Inverse()
						end
					end
					local mass, com = body.sim.D.pose(body.key, places)
					body.mass, body.com = mass, cf:PointToObjectSpace(com)
					body.sim.reposed(set)
				end
			end
		end
		local function release(body)
			D.remove(body.key)
			byKey[body.key] = nil
			for _, p in body.parts do
				if bodyOf[p] == body then
					bodyOf[p] = nil
					coasting[p] = if coasting[p] == false then nil else true
				end
			end
		end
		-- Constraints join two bodies, or a body and the ground: the fixed side of one
		-- whose other part is anchored or grounded. Constraints on characters and between
		-- parts of one body do nothing. Every joint is rebuilt when bodies, constraints
		-- or attachments change.
		local KINDS = {
			HingeConstraint = "hinge",
			PrismaticConstraint = "prismatic",
			BallSocketConstraint = "ball",
			RopeConstraint = "rope",
			RodConstraint = "rod",
			SpringConstraint = "spring",
			CylindricalConstraint = "cylindrical",
			UniversalConstraint = "universal",
			PlaneConstraint = "plane",
			TorsionSpringConstraint = "torsion",
		}
		local joints, rejoining = {}, true
		-- The joints' ends on parts that no body carries, by part, or false for a part
		-- with a joint that must be made anew when it moves.
		local posts = {}
		-- A non-kinematic AnimationConstraint drives Attachment1 toward Attachment0's
		-- frame times Transform with a spring on each axis: Strength is the natural
		-- frequency over 60 Hz and Damping the damping ratio, so each axis accelerates
		-- by w^2 times its error and 2 * Damping * w times its speed, w being 2 pi times
		-- 60 Hz times Strength, on the effective mass of the parts it joins. A Strength
		-- of 0 applies nothing. MaxForce and MaxTorque cap each axis of
		-- Attachment0's frame. In a dead humanoid's model it stops, as kinematic ones do.
		local function animationSpec(c)
			local motors = {}
			for axis = 0, 5 do
				local linear = axis < 3
				local strength = if linear then c.LinearStrength else c.AngularStrength
				if strength > 0 then
					local w = 2 * math.pi * 60 * strength
					local zeta = math.max(if linear then c.LinearDamping else c.AngularDamping, 0)
					table.insert(motors, {
						axis = axis,
						stiffness = w * w,
						damping = 2 * zeta * w,
						max = math.min(math.max(if linear then c.MaxForce else c.MaxTorque, 0), 3e38),
					})
				end
			end
			return { locked = 0, motors = motors }
		end
		local function driving(c)
			if native(c, "ClassName") ~= "AnimationConstraint" or c.IsKinematic or not host.constraintActive(c) then
				return false
			end
			local model = c:FindFirstAncestorWhichIsA("Model")
			local h = model and model:FindFirstChildOfClass("Humanoid")
			return not (h and h.Health <= 0)
		end
		-- A constraint from a body to a part a living character holds joins a
		-- kinematic body that follows the character's HumanoidRootPart.
		local anchors, followed = {}, {}
		local function anchorOf(part)
			local body = bodyIn(part)
			if body then
				return body.key, placeOf(body)
			elseif inCharacter(part) then
				local h = livingOwner(part)
				local root = h.Parent.HumanoidRootPart
				local a = anchors[h]
				if not a or a.root ~= root then
					if a then
						D.remove(a.key)
					end
					a = { key = newKey(), root = root }
					anchors[h] = a
					D.body(a.key, root.CFrame, "kinematic", {})
				end
				return a.key, root.CFrame, root
			elseif client and host.copies[part] and not host.isGrounded(part) then
				-- What the server moves takes a client's joint along.
				if not followed[part] then
					followed[part] = newKey()
					D.body(followed[part], part.CFrame, "kinematic", {})
				end
				return followed[part], part.CFrame
			end
			return 0, CFrame.identity
		end
		local function specOf(c, kind)
			local spec = { axis = if kind == "prismatic" then "linear" else "angular", snap = true }
			if kind == "hinge" and c.LimitsEnabled then
				spec.restitution = c.Restitution
				spec.limits = { math.rad(c.LowerAngle) - TILT, math.rad(c.UpperAngle) + TILT }
			elseif kind == "prismatic" and c.LimitsEnabled then
				spec.limits = { c.LowerLimit - GIVE, c.UpperLimit + GIVE }
				spec.restitution = c.Restitution
			elseif kind == "ball" then
				-- The swing limit bounds each axis across Attachment0's X axis, a square
				-- cone; friction is a motor holding still with at most MaxFrictionTorque.
				spec.bounds = {}
				if c.LimitsEnabled then
					local a = math.rad(c.UpperAngle) + TILT
					spec.restitution = c.Restitution
					table.insert(spec.bounds, { 4, -a, a })
					table.insert(spec.bounds, { 5, -a, a })
				end
				if c.TwistLimitsEnabled then
					local lo, hi = math.rad(c.TwistLowerAngle) - TILT, math.rad(c.TwistUpperAngle) + TILT
					-- One a little outside is not flung in: Studio turns it without speed.
					local turn = c.Attachment0.WorldCFrame:ToObjectSpace(c.Attachment1.WorldCFrame):ToEulerAnglesXYZ()
					if math.abs(turn - math.clamp(turn, lo, hi)) < 0.15 then
						lo, hi = math.min(lo, turn), math.max(hi, turn)
					end
					table.insert(spec.bounds, { 3, lo, hi })
				end
				if c.MaxFrictionTorque > 0 then
					spec.motors = {}
					for axis = 3, 5 do
						table.insert(spec.motors, { axis = axis, damping = 1e6, max = math.min(c.MaxFrictionTorque, 3e38) })
					end
				end
			elseif kind == "rope" then
				-- A winch holds its load by its own force alone.
				spec.length, spec.restitution = if c.WinchEnabled then 1e6 else c.Length + GIVE, c.Restitution
			elseif kind == "rod" then
				spec.length = c.Length
				if c.LimitsEnabled then
					spec.lean = { math.rad(c.LimitAngle0) + TILT, math.rad(c.LimitAngle1) + TILT }
				end
			elseif kind == "spring" then
				spec.length, spec.stiffness, spec.damping = c.FreeLength, c.Stiffness, c.Damping
				spec.maxForce = math.min(c.MaxForce, 3e38)
				spec.axis = "linear"
				if c.LimitsEnabled then
					spec.limits = { 0, c.MaxLength + GIVE }
					spec.least = if c.MinLength > GIVE then c.MinLength - GIVE else nil
				end
			end
			return spec
		end
		-- Movers act on Attachment0's body. VectorForce and Torque push it each frame;
		-- the others are joints to the ground whose target frame follows each frame,
		-- with velocity motors: at the set velocity for LinearVelocity and
		-- AngularVelocity, and toward the target for AlignPosition and AlignOrientation,
		-- which lock their axes instead with RigidityEnabled. Force limits apply on each
		-- axis of the mover's frame. With its reaction enabled, a mover between two
		-- attachments pushes Attachment1's body back; LinearVelocity and AngularVelocity
		-- do so only relative to Attachment1.
		local MOVERS = {
			VectorForce = "force",
			Torque = "force",
			LinearVelocity = "mover",
			AngularVelocity = "mover",
			AlignPosition = "mover",
			AlignOrientation = "mover",
		}
		local HUGE = 3e38
		-- A client's mover reads the server's parts, which its copies trail by a frame.
		local function heldBy(a)
			local p = host.attachmentPart(a)
			return p and (host.original and host.original(p) or p)
		end
		local function frameOf(a)
			local p = a.Parent
			local original = isPart(p) and host.original and host.original(p)
			return if original then original.CFrame * a.CFrame else a.WorldCFrame
		end
		local function relative(c)
			local to = c.RelativeTo
			if to == Enum.ActuatorRelativeTo.Attachment0 then
				return frameOf(c.Attachment0).Rotation
			elseif to == Enum.ActuatorRelativeTo.Attachment1 then
				return frameOf(c.Attachment1).Rotation
			end
			return CFrame.identity
		end
		local function basis(x, y)
			x = x.Unit
			y = (y - x * y:Dot(x))
			y = if y.Magnitude > 1e-6 then y.Unit else (if math.abs(x.Y) < 0.9 then up else Vector3.xAxis):Cross(x).Unit
			return CFrame.fromMatrix(zero, x, y)
		end
		-- Which ways an AlignOrientation turns its attachment: wholly, or only its X axis,
		-- to be along the target's, across it, or toward a point.
		local AIM = Enum.AlignType
		local function aimed(c)
			local kind = c.AlignType
			return kind ~= AIM.AllAxes and (c.PrimaryAxisOnly or kind ~= AIM.Parallel and kind ~= AIM.Perpendicular)
		end
		local function heading(c)
			local one, kind = c.Mode == Enum.OrientationAlignmentMode.OneAttachment, c.AlignType
			local from = frameOf(c.Attachment0)
			if kind == AIM.PrimaryAxisLookAt then
				return (if one then c.LookAtPosition else frameOf(c.Attachment1).Position) - from.Position
			end
			local axis = if one then c.PrimaryAxis else frameOf(c.Attachment1).RightVector
			if kind == AIM.PrimaryAxisPerpendicular then
				return from.RightVector - axis.Unit * from.RightVector:Dot(axis.Unit)
			end
			return axis
		end
		-- The body a mover pushes back or moves along with, and how fast that goes.
		local function other(c)
			local to = c.Attachment1
			local react = false
			if c.ClassName == "AlignPosition" then
				react = c.ReactionForceEnabled and c.Mode == Enum.PositionAlignmentMode.TwoAttachment
			elseif c.ClassName == "AlignOrientation" then
				react = c.ReactionTorqueEnabled and c.Mode == Enum.OrientationAlignmentMode.TwoAttachment
			elseif c.RelativeTo == Enum.ActuatorRelativeTo.Attachment1 then
				react = if c.ClassName == "LinearVelocity" then c.ReactionForceEnabled else c.ReactionTorqueEnabled
			end
			return if react and to then bodyIn(heldBy(to)) else nil
		end
		-- The mover's target frame in the world.
		local function target(c)
			local a0 = c.Attachment0
			local class = c.ClassName
			if class == "AlignPosition" then
				local at = if c.Mode == Enum.PositionAlignmentMode.OneAttachment then c.Position else frameOf(c.Attachment1).Position
				-- Force limits of their own go along the axes of what they are relative to.
				local to = if c.ForceLimitMode == Enum.ForceLimitMode.PerAxis then c.ForceRelativeTo.Name else nil
				local along = if to == "Attachment0" then a0 elseif to == "Attachment1" then c.Attachment1 else nil
				return CFrame.new(at) * (if along then frameOf(along).Rotation else CFrame.identity)
			elseif class == "AlignOrientation" and aimed(c) then
				local way = heading(c)
				return CFrame.new(frameOf(a0).Position)
					* basis(if way.Magnitude > 1e-6 then way else frameOf(a0).RightVector, frameOf(a0).UpVector).Rotation
			elseif class == "AlignOrientation" then
				local goal = if c.Mode == Enum.OrientationAlignmentMode.OneAttachment
					then host.math.stored("axes", c.CFrame)
					else frameOf(c.Attachment1)
				return CFrame.new(frameOf(a0).Position) * goal.Rotation
			end
			local frame = relative(c)
			if class == "LinearVelocity" then
				local mode = c.VelocityConstraintMode
				if mode == Enum.VelocityConstraintMode.Line then
					frame *= basis(c.LineDirection, up)
				elseif mode == Enum.VelocityConstraintMode.Plane then
					frame *= basis(c.PrimaryTangentAxis, c.SecondaryTangentAxis)
				end
			end
			return CFrame.new(frameOf(a0).Position) * frame
		end
		local function moverSpec(c)
			local class = c.ClassName
			local motors = {}
			local function motor(axis, t)
				t.axis = axis
				table.insert(motors, t)
			end
			if class == "LinearVelocity" then
				local mode, limit = c.VelocityConstraintMode, c.ForceLimitsEnabled
				local perAxis = limit and c.ForceLimitMode == Enum.ForceLimitMode.PerAxis
				local function max(i)
					if not limit then
						return HUGE
					elseif perAxis and mode == Enum.VelocityConstraintMode.Vector then
						return ({ c.MaxAxesForce.X, c.MaxAxesForce.Y, c.MaxAxesForce.Z })[i + 1]
					elseif perAxis and mode == Enum.VelocityConstraintMode.Plane then
						return ({ c.MaxPlanarAxesForce.X, c.MaxPlanarAxesForce.Y })[i + 1]
					end
					return c.MaxForce
				end
				local v = if mode == Enum.VelocityConstraintMode.Vector
					then { c.VectorVelocity.X, c.VectorVelocity.Y, c.VectorVelocity.Z }
					elseif mode == Enum.VelocityConstraintMode.Line then { c.LineVelocity }
					else { c.PlaneVelocity.X, c.PlaneVelocity.Y }
				local most = {}
				for i, speed in v do
					most[i] = math.min(max(i - 1), HUGE)
					motor(i - 1, { vel = speed, damping = 1e6, max = most[i] })
				end
				-- One MaxForce is shared among the axes it drives.
				local drive = {
					count = #v,
					target = Vector3.new(v[1], v[2] or 0, v[3] or 0),
					max = Vector3.new(most[1], most[2] or 0, most[3] or 0),
					total = if limit and not perAxis then c.MaxForce else nil,
				}
				return { motors = motors, drive = drive }
			elseif class == "AngularVelocity" then
				local w = c.AngularVelocity
				for i, speed in { w.X, w.Y, w.Z } do
					motor(i + 2, { vel = speed, damping = 1e6, max = math.min(c.MaxTorque, HUGE) })
				end
				local max = math.min(c.MaxTorque, HUGE)
				return { motors = motors, drive = { first = 3, count = 3, target = w, max = Vector3.one * max } }
			end
			local linear = class == "AlignPosition"
			local first = if linear then 0 elseif aimed(c) then 4 else 3
			if c.RigidityEnabled then
				local locked = 0
				for axis = first, if linear then 2 else 5 do
					locked += 2 ^ axis
				end
				return { locked = locked, snap = not linear or c.ReactionForceEnabled }
			end
			-- Motors, driven toward the target each frame.
			for axis = first, if linear then 2 else 5 do
				motor(axis, { damping = 1e6, max = 0 })
			end
			return { motors = motors }
		end
		-- An align mover pulls as a critically damped spring at half its Responsiveness, at
		-- most at MaxVelocity or MaxAngularVelocity, and a rigid AlignPosition carries its
		-- body to the target at 72 studs a second.
		local function steer(j, goal)
			local c = j.c
			if c.ClassName == "AlignPosition" then
				if c.RigidityEnabled and j.on then
					-- It holds the two as a ball socket would.
					return
				elseif c.RigidityEnabled then
					local at = if j.on then placeOf(j.on):PointToObjectSpace(goal.Position) else goal.Position
					D.drive(j.key, 0, 3, "creep", at, zero, nil, 72, nil, nil, j.on ~= nil)
					return
				end
				local each = c.ForceLimitMode == Enum.ForceLimitMode.PerAxis
				local max = if each then c.MaxAxesForce else Vector3.one * HUGE
				max = max:Min(Vector3.one * HUGE)
				D.drive(j.key, 0, 3, "spring", zero, max, if each then nil else c.MaxForce, c.MaxVelocity, c.Responsiveness / 2, nil, j.on ~= nil)
			elseif not c.RigidityEnabled then
				local first = if aimed(c) then 4 else 3
				local max = Vector3.one * math.min(c.MaxTorque, HUGE)
				D.drive(j.key, first, 6 - first, "spring", zero, max, c.MaxTorque, c.MaxAngularVelocity, c.Responsiveness / 2, nil, j.on ~= nil)
			end
		end
		local PINNED = { BallSocketConstraint = true, HingeConstraint = true, UniversalConstraint = true }
		-- What a joint reads as it is made, by class, and where the attachments are that
		-- one was made from. The rest is read each frame, so writing it, as a vehicle's
		-- script does every frame, leaves the joints as they are.
		local LOOKS = { Name = true, Visible = true, Color = true, Thickness = true, Radius = true }
		local PLACES = { CFrame = true, Position = true, Orientation = true, Rotation = true, Axis = true, SecondaryAxis = true }
		local framed, stale = {}, {}
		local LIVE = {
			HingeConstraint = "AngularVelocity MotorMaxTorque MotorMaxAcceleration TargetAngle ServoMaxTorque AngularSpeed AngularResponsiveness",
			PrismaticConstraint = "Velocity MotorMaxForce MotorMaxAcceleration TargetPosition ServoMaxForce Speed LinearResponsiveness",
			CylindricalConstraint = "Velocity MotorMaxForce MotorMaxAcceleration TargetPosition ServoMaxForce Speed LinearResponsiveness AngularVelocity MotorMaxTorque MotorMaxAngularAcceleration TargetAngle ServoMaxTorque AngularSpeed AngularResponsiveness",
			VectorForce = "Force",
			Torque = "Torque",
			LinearVelocity = "VectorVelocity LineVelocity PlaneVelocity MaxForce",
			AngularVelocity = "AngularVelocity MaxTorque",
			AlignPosition = "Position MaxForce MaxVelocity Responsiveness",
			AlignOrientation = "CFrame MaxTorque MaxAngularVelocity Responsiveness",
		}
		for class, keys in LIVE :: any do
			LIVE[class] = {}
			for _, key in string.split(keys, " ") do
				LIVE[class][key] = true
			end
		end
		-- Whether a change to a constraint or attachment asks for its joints anew.
		local function remakes(o, key)
			local class = native(o, "ClassName")
			if LOOKS[key] then
				return false
			elseif class == "Attachment" then
				return not PLACES[key] or framed[o] == true
			elseif LIVE[class] and LIVE[class][key] then
				stale[o] = true
				return false
			end
			return true
		end
		-- The world's instances that joints are made of, listed again when one comes or goes.
		local JOINED = { NoCollisionConstraint = true, VehicleSeat = true, LineForce = true, AnimationConstraint = true }
		for _, kinds in { KINDS, MOVERS, host.hinges.kinds } do
			for class in kinds do
				JOINED[class] = true
			end
		end
		local listed
		local function relist(o)
			if not listed then
				return
			elseif JOINED[native(o, "ClassName")] then
				listed = nil
			elseif o:FindFirstChildWhichIsA("Instance") then
				for _, d in o:GetDescendants() do
					if JOINED[native(d, "ClassName")] then
						listed = nil
						return
					end
				end
			end
		end
		local function joined()
			if not listed then
				listed = {}
				for _, o in items() do
					if JOINED[native(o, "ClassName")] then
						table.insert(listed, o)
					end
				end
			end
			return listed
		end
		if not client then
			host.joinList = joined
		end
		local function rejoin()
			rejoining = false
			table.clear(stale)
			table.clear(framed)
			for _, j in joints do
				if j.key then
					D.joint(j.key)
				end
				if j.key2 then
					D.joint(j.key2)
				end
			end
			joints = {}
			table.clear(posts)
			local function post(part, key, j, second)
				if key == 0 then
					local list = posts[part]
					if not j or list == false then
						posts[part] = false
					else
						posts[part] = list or {}
						table.insert(posts[part], { j = j, second = second })
					end
				end
			end
			-- Two parts that a ball socket, hinge or universal joint holds together do not
			-- collide with each other. Other constraints leave them solid.
			-- Enabled NoCollisionConstraints in the Workspace keep their two parts in it
			-- from colliding; a character's body stands for its HumanoidRootPart.
			local apart = {}
			local all = joined()
			-- The attachments and parts that a joint takes its frames from.
			local function frames(c)
				framed.center = framed.center or (c.ClassName == "AlignPosition" and c.ApplyAtCenterOfMass)
				for _, a in { c.Attachment0 or false, c.Attachment1 or false } do
					while a do
						framed[a] = true
						a = a:IsA("Attachment") and a.Parent
					end
				end
			end
			for _, c in all do
				local class = native(c, "ClassName")
				local jointed = PINNED[class] and host.constraintActive(c)
				if jointed or (class == "NoCollisionConstraint" and c.Enabled) then
					local a = if jointed then host.attachmentPart(c.Attachment0) else c.Part0
					local b = if jointed then host.attachmentPart(c.Attachment1) else c.Part1
					if a and b and a ~= b and ids[a] and ids[b] and a:IsDescendantOf(world) and b:IsDescendantOf(world) then
						table.insert(apart, { ids[a], ids[b] })
					end
				end
			end
			-- Nor do the two parts of a legacy hinge.
			sim.turning, sim.seats = {}, {}
			for _, c in all do
				if host.hinges.kinds[native(c, "ClassName")] and host.jointActive(c) and ids[c.Part0] and ids[c.Part1] then
					table.insert(sim.turning, c)
					framed[c.Part0], framed[c.Part1] = true, true
					table.insert(apart, { ids[c.Part0], ids[c.Part1] })
				end
			end
			for _, c in if sim.turning[1] then all else {} do
				if c.ClassName == "VehicleSeat" and bodyIn(c) then
					sim.seats[c] = host.hinges.of(c)
				end
			end
			-- A character's body never touches its own loose limbs.
			for p, h in limbs do
				local root = h.Parent and h.Parent:FindFirstChild("HumanoidRootPart")
				if root and ids[root] and ids[p] and host.BODY[p.Name] then
					table.insert(apart, { ids[root], ids[p] })
				end
			end
			D.apart(apart)
			for _, c in sim.turning do
				local ka, fa, ra = anchorOf(c.Part0)
				local kb, fb, rb = anchorOf(c.Part1)
				if ka and kb and ka ~= kb then
					local own = host.hinges.join(D, newKey(), c, ka, fa, kb, fb)
					own.rootA, own.rootB = ra, rb
					table.insert(joints, own)
					post(c.Part0, ka)
					post(c.Part1, kb)
				end
			end
			local function actuator(c)
				if host.isDestroyed(c) then
					return
				end
				local role = MOVERS[c.ClassName]
				local body = role and host.constraintActive(c) and bodyIn(heldBy(c.Attachment0))
				if body and role == "force" then
					table.insert(joints, { c = c, body = body, kind = "force" })
				elseif body then
					frames(c)
					local key = newKey()
					local goal = target(c)
					local at = frameOf(c.Attachment0)
					if c.ClassName == "AlignPosition" and c.ApplyAtCenterOfMass then
						at = CFrame.new(placeOf(body) * body.com)
					end
					local own = placeOf(body):ToObjectSpace(at)
					if c.ClassName ~= "AlignOrientation" then
						own = CFrame.new(own.Position) * placeOf(body).Rotation:ToObjectSpace(goal.Rotation)
					end
					local spec = moverSpec(c)
					local on = other(c)
					if on == body then
						return
					elseif on then
						-- Both bodies are pushed, so no motor pulls on the ground.
						spec.motors = nil
						if spec.drive then
							goal = CFrame.new(frameOf(c.Attachment1).Position) * goal.Rotation
						end
						goal = placeOf(on):ToObjectSpace(goal)
					end
					D.joint(key, if on then on.key else 0, goal, body.key, own, "generic", spec)
					table.insert(joints, { c = c, body = body, on = on, kind = "mover", key = key, drive = spec.drive })
				end
			end
			for _, c in all do
				if MOVERS[native(c, "ClassName")] then
					actuator(host.ownerMover(c, host.attachmentPart(c.Attachment0)))
				end
			end
			-- Movers a LocalScript made, on loose parts its player owns.
			for _, player in if client or not host.anyClient then {} else host.partOwners() do
				local copy = host.clientCopy(player, world)
				local maker = copy and host.contextOf(copy)
				for _, c in if maker then host.held(maker) else {} do
					if MOVERS[c.ClassName] and c.Attachment0 then
						local part = host.attachmentPart(c.Attachment0)
						if part and host.owned(part) then
							actuator(c)
						end
					end
				end
			end
			for _, c in all do
				local kind = KINDS[native(c, "ClassName")]
				if driving(c) then
					frames(c)
					local a, b = c.Attachment0, c.Attachment1
					local ka, fa, ra = anchorOf(host.attachmentPart(a))
					local kb, fb, rb = anchorOf(host.attachmentPart(b))
					if ka and kb and ka ~= kb then
						local key, frame = newKey(), fa:ToObjectSpace(a.WorldCFrame)
						D.joint(key, ka, frame * c.Transform, kb, fb:ToObjectSpace(b.WorldCFrame), "generic", animationSpec(c))
						table.insert(joints, { key = key, c = c, kind = "animation", frame = frame, heldA = ra, heldB = rb })
						post(host.attachmentPart(a), ka)
						post(host.attachmentPart(b), kb)
					end
				end
				if kind and host.constraintActive(c) then
					frames(c)
					local a, b = c.Attachment0, c.Attachment1
					local ka, fa, ra = anchorOf(host.attachmentPart(a))
					local kb, fb, rb = anchorOf(host.attachmentPart(b))
					if ka and kb and ka ~= kb and host.compoundJoint(nil, kind) then
						table.insert(joints, host.compoundJoint(c, kind, ka, fa, kb, fb, newKey))
						post(host.attachmentPart(a), ka)
						post(host.attachmentPart(b), kb)
					elseif ka and kb and ka ~= kb then
						local key = newKey()
						D.joint(key, ka, fa:ToObjectSpace(a.WorldCFrame), kb, fb:ToObjectSpace(b.WorldCFrame), kind, specOf(c, kind))
						-- A winch starts at the rope's length, which it then sets.
						local reel = if kind == "rope" and c.WinchEnabled then c.Length else nil
						local j = { key = key, c = c, kind = kind, reel = reel, heldA = ra, heldB = rb }
						table.insert(joints, j)
						post(host.attachmentPart(a), ka, j, false)
						post(host.attachmentPart(b), kb, j, true)
					end
				end
				-- A LineForce pushes Attachment0's body, and with ReactionForceEnabled
				-- Attachment1's, each frame.
				if native(c, "ClassName") == "LineForce" and host.constraintActive(c) then
					local b0, b1 = bodyIn(c.Attachment0.Parent), bodyIn(c.Attachment1.Parent)
					if b0 or (b1 and c.ReactionForceEnabled) then
						table.insert(joints, { c = c, kind = "line", b0 = b0, b1 = b1 })
					end
				end
			end
		end
		-- Motors drive toward their velocity with at most their torque or force. A servo
		-- pulls toward its target as a critically damped spring, at most at its speed, with
		-- at most its servo torque or force (src/drives.rs).
		function sim.list()
			return bodies
		end
		sim.wake = wake
		function sim.rejoin()
			rejoining = true
			if engaged then
				wake()
			end
		end
		-- Parts moved within their body. Only the joints on them have new frames.
		function sim.reposed(set)
			if framed.center then
				return sim.rejoin()
			end
			for p in set do
				if framed[p] then
					return sim.rejoin()
				end
			end
			if engaged then
				wake()
			end
		end
		local function actuate()
			host.dyn.current = sim
			for _, fn in host.dyn.actuators do
				fn(FRAME)
			end
			host.dyn.current = nil
			for seat, list in sim.seats or {} do
				host.hinges.steer(D, seat, list, bodyIn)
			end
			for _, j in joints do
				local c = j.c
				if j.kind == "legacy" then
					host.hinges.drive(D, j)
					continue
				end
				-- An end on a living character keeps its attachment's place on the
				-- character as it animates.
				if j.heldA and j.kind ~= "animation" then
					D.frame(j.key, j.heldA.CFrame:ToObjectSpace(c.Attachment0.WorldCFrame))
				elseif j.heldA then
					j.frame = j.heldA.CFrame:ToObjectSpace(c.Attachment0.WorldCFrame)
				end
				if j.heldB then
					D.frame(j.key, j.heldB.CFrame:ToObjectSpace(c.Attachment1.WorldCFrame), true)
				end
				if j.kind == "force" then
					local frame = relative(c)
					if c.ClassName == "VectorForce" then
						local at = if c.ApplyAtCenterOfMass then nil else frameOf(c.Attachment0).Position
						D.force(j.body.key, frame:VectorToWorldSpace(c.Force), zero, at)
					else
						D.force(j.body.key, zero, frame:VectorToWorldSpace(c.Torque))
					end
					continue
				elseif j.kind == "mover" then
					if stale[c] and j.drive then
						j.drive = moverSpec(c).drive
					end
					local goal = target(c)
					if not j.on then
						D.frame(j.key, goal)
					elseif c.ClassName == "AlignOrientation" and aimed(c) or c.ClassName == "AlignPosition" and c.ForceRelativeTo.Name ~= "Attachment1" then
						D.frame(j.key, placeOf(j.on):ToObjectSpace(goal))
					end
					local drive = j.drive
					if drive then
						-- A velocity relative to Attachment1 adds to that of its part.
						local v, carrier = drive.target, nil
						if not j.on and c.RelativeTo == Enum.ActuatorRelativeTo.Attachment1 then
							carrier = bodyIn(heldBy(c.Attachment1))
						end
						if carrier then
							local part = heldBy(c.Attachment1)
							v += goal:VectorToObjectSpace(
								if drive.first then part.AssemblyAngularVelocity
									else part:GetVelocityAtPosition(frameOf(c.Attachment1).Position)
							)
						end
						D.drive(j.key, drive.first or 0, drive.count, "velocity", v, drive.max, drive.total, nil, nil, nil, j.on ~= nil)
					else
						steer(j, goal)
					end
					continue
				elseif j.reel then
					-- The reel winds by itself, at half the responsiveness (src/drives.rs).
					D.winch(j.key, j.reel, c.WinchTarget, c.WinchSpeed, c.WinchResponsiveness / 2, math.min(c.WinchForce, 3e38))
					continue
				elseif j.kind == "cylindrical" then
					host.driveCylinder(j)
					continue
				elseif j.kind == "animation" then
					-- The target follows Transform, which animators write each frame.
					D.frame(j.key, j.frame * c.Transform)
					continue
				elseif j.kind == "line" then
					local f, at0, at1 = host.lineForce(c)
					if j.b0 then
						D.force(j.b0.key, f, zero, at0)
					end
					if j.b1 and c.ReactionForceEnabled then
						D.force(j.b1.key, -f, zero, at1)
					end
					continue
				elseif j.kind ~= "hinge" and j.kind ~= "prismatic" then
					continue
				end
				local hinge = j.kind == "hinge"
				local axis = if hinge then 3 else 0
				local act = c.ActuatorType
				if act == Enum.ActuatorType.Motor then
					if hinge then
						host.engine(j.key, axis, c.AngularVelocity, c.MotorMaxTorque, c.MotorMaxAcceleration)
					else
						host.engine(j.key, axis, c.Velocity, c.MotorMaxForce, c.MotorMaxAcceleration)
					end
				elseif act == Enum.ActuatorType.Servo then
					if hinge then
						host.servo(j.key, 3, math.rad(c.TargetAngle), c.ServoMaxTorque, c.AngularSpeed, c.AngularResponsiveness)
					else
						host.servo(j.key, 0, c.TargetPosition, c.ServoMaxForce, c.Speed, c.LinearResponsiveness)
					end
				end
			end
			table.clear(stale)
		end
		-- Group the Workspace's parts by enabled rigid joints, in tree order.
		local ownLimbs = {}
		local function regrouped()
			topology = false
			local list, index, joined, held = {}, {}, {}, {}
			local above, fixed, rigid = {}, {}, nil
			if client then
				for _, o in items() do
					if isPart(o) and native(o, "ClassName") ~= "Terrain" then
						if host.worldRootOf(o) == world then
							table.insert(list, o)
						end
					elseif host.rigidJoint(o) and not host.seatWeld(o) then
						table.insert(joined, o)
					end
				end
			else
				list, above, fixed, rigid = host.survey(world, true)
				for _, j in rigid do
					if host.rigidJoint(j) and not host.seatWeld(j) then
						table.insert(joined, j)
					end
				end
			end
			for i, p in list do
				index[p] = i
			end
			local up, tied = {}, {}
			local function find(i)
				while up[i] and up[i] ~= i do
					i = up[i]
				end
				return i
			end
			for _, j in joined do
				local a, b = ends(j)
				local x, y = a and index[a], b and index[b]
				if x and y then
					tied[x], tied[y] = true, true
					x, y = find(x), find(y)
					if x ~= y then
						up[math.max(x, y)] = math.min(x, y)
					end
				elseif client and (x or y) and a and b and (host.copies[a] or host.copies[b]) then
					-- Joined to one of the server's parts, it goes where that goes.
					table.insert(held, x or y)
				end
			end
			local kept = {}
			for _, x in held do
				kept[find(x)] = true
			end
			held = kept
			local groups, order = {}, {}
			for i, p in list do
				-- An anchored part alone, outside characters, takes no part in this.
				if fixed[i] and not tied[i] then
					local owner = ownerIn[above[i]]
					if owner == nil then
						owner = livingOwner(p) or false
					end
					if not owner then
						continue
					end
				end
				local r = find(i)
				if not groups[r] then
					groups[r] = {}
					table.insert(order, r)
				end
				table.insert(groups[r], p)
			end
			for p in ownLimbs do
				limbs[p] = nil
			end
			table.clear(ownLimbs)
			for _, r in order do
				local members, holds = groups[r], false
				for _, p in members do
					local h = p.Name == "HumanoidRootPart" and livingOwner(p)
					if h and h.Parent:FindFirstChild("HumanoidRootPart") == p then
						holds = true
						break
					end
				end
				if not holds then
					for _, p in members do
						limbs[p] = livingOwner(p)
						ownLimbs[p] = true
					end
				end
			end
			local loose = {}
			for _, r in order do
				local members, ok = groups[r], not held[r] and not (not client and host.withheld(groups[r][1]))
				for _, p in members do
					local held = inCharacter(p)
					rigged[p] = rigged[p] or held or nil
					if p.Anchored or held then
						ok = false
						break
					end
				end
				if ok then
					table.insert(loose, members)
				end
			end
			if not engaged and #loose == 0 then
				return
			end
			if not engaged then
				engaged = true
				flush()
			end
			-- Keep a body whose parts are unchanged; rebuild the rest.
			local moved
			kept, moved = {}, {}
			for _, members in loose do
				local old = bodyIn(members[1])
				local same = old and #old.parts == #members
				for i, p in members do
					same = same and old.parts[i] == p
				end
				if same and not dirty[old] then
					kept[old] = true
				else
					local body = { key = newKey(), parts = members, sim = sim }
					if same then
						body.lasts, body.til = old.lasts, old.til
					else
						body.lasts = brisk(members)
					end
					kept[body] = true
					table.insert(moved, body)
				end
			end
			for _, body in bodies do
				if not kept[body] then
					release(body)
				end
			end
			local now = {}
			for _, body in bodies do
				if kept[body] then
					table.insert(now, body)
				end
			end
			for _, body in moved do
				for _, p in body.parts do
					-- A character that goes limp keeps the speed it walked or fell at.
					if p.Name == "HumanoidRootPart" and not bodyOf[p] and vel[p] and vel[p] ~= zero then
						local spin = p.AssemblyAngularVelocity
						for _, q in body.parts do
							vel[q] = vel[p]
							host.setSpin(q, spin)
						end
					end
				end
				for _, p in body.parts do
					bodyOf[p] = body
				end
				byKey[body.key] = body
				build(body)
				table.insert(now, body)
			end
			bodies = now
			table.clear(dirty)
			rejoining = true
			-- Parts that joined or left a body change their fixed colliders.
			for id, p in if client then host.own.parts else parts do
				local want
				if client and host.own.views[id] ~= client.view then
					continue
				elseif terrainParts[id] then
					want = terrainParts[id] ~= Enum.Material.Water
				else
					want = p.CanCollide and not bodyIn(p) and not inCharacter(p)
				end
				if want ~= (statics[id] ~= nil) then
					syncStatic(id, want)
				end
			end
		end
		local function rebuild()
			ownerIn = {}
			regrouped()
			ownerIn = nil
		end
		-- Script edits: a moved or reshaped part rebuilds its body from where its parts
		-- are now, and joints, anchoring and the tree regroup the assemblies.
		local REGROUP = {
			Parent = true,
			Anchored = true,
			Part0 = true,
			Part1 = true,
			Enabled = true,
			IsKinematic = true,
			Attachment0 = true,
			Attachment1 = true,
		}
		-- An anchored part with no joint on it, outside characters, is in no assembly but
		-- its own, so that most effects come and go without regrouping the world.
		local function still(p)
			return native(p, "Anchored") and not bodyOf[p] and not limbs[p] and livingOwner(p) == nil
		end
		local function lone(o)
			if not host.regroups or host.regroups(o, "Parent") then
				return false
			elseif not o:FindFirstChildWhichIsA("Instance") then
				return isPart(o) and still(o)
			end
			for _, d in o:GetDescendants() do
				if d:IsA("Attachment") or (isPart(d) and not still(d)) then
					return false
				end
			end
			return not isPart(o) or still(o)
		end
		local function regroups(o, key)
			if bodyIn(o) or RIGID[o.ClassName] or o.ClassName == "AnimationConstraint" then
				return true
			elseif key == "Parent" then
				return (isPart(o) or o:FindFirstChildWhichIsA("BasePart", true) ~= nil) and not lone(o)
			end
			return key == "Anchored" and isPart(o)
		end
		local RESHAPE = {
			CFrame = true,
			Size = true,
			Shape = true,
			CollisionFidelity = true,
			PhysicsData = true,
			CanCollide = true,
			CollisionGroup = true,
			CollisionGroupId = true,
			Material = true,
			CustomPhysicalProperties = true,
			Massless = true,
		}
		-- Until a loose assembly appears, regrouping waits for the end of the current
		-- moment instead of a frame, so a world without one never holds the clock.
		local checking = false
		local function regroup()
			topology = true
			if engaged then
				wake()
			elseif not checking then
				checking = true
				env.task.defer(function()
					checking = false
					if topology and not engaged then
						rebuild()
					end
					if engaged then
						wake()
					end
				end)
			end
		end
		function sim.regroup(o)
			if not (o and isPart(o) and lone(o)) then
				listed = nil
				regroup()
			end
		end
		host.watchChanges(function(o, key, same)
			-- A winch's own changes to its rope leave the joint as it is.
			if host.winding == o then
				return
			end
			local class = host.classOf(o)
			-- Each world follows its own instances. What joins or leaves a client's comes
			-- by host.adopt.
			if client then
				if host.own.home[o] ~= client and not bodyIn(o) then
					return
				end
			elseif host.anyClient and not MOVERS[class] and (host.copies[o] or host.own.home[o]) then
				-- But a client's movers act on the loose parts its player owns.
				return
			end
			if key == "Parent" then
				relist(o)
			end
			if key == "EvaluateStateMachine" and o:IsA("Humanoid") then
				regroup()
			end
			if
				KINDS[class]
				or MOVERS[class]
				or class == "Attachment"
				or class == "NoCollisionConstraint"
				or class == "LineForce"
				or (class == "AnimationConstraint" and key ~= "Transform")
			then
				rejoining = rejoining or remakes(o, key)
				if engaged then
					wake()
				end
			end
			if host.hinges.kinds[class] and key ~= "BaseAngle" then
				rejoining = true
				if engaged then
					wake()
				end
			elseif host.hinges.reads[key] and engaged then
				wake()
			end
			if REGROUP[key] then
				if stepped[o] and not same and (key == "Anchored" or key == "Parent") and bodyIn(o) then
					bodyIn(o).lasts = BRISK
				end
				if regroups(o, key) then
					regroup()
				end
			elseif key == "CFrame" and host.posing and bodyIn(o) then
				wake()
			elseif RESHAPE[key] and bodyIn(o) then
				dirty[bodyIn(o)] = true
				if key == "CFrame" and stepped[o] and not same then
					bodyIn(o).lasts = math.max(bodyIn(o).lasts or 0, BRISK)
				end
				wake()
			elseif key == "CFrame" and engaged and ids[o] then
				-- What hangs from the part goes with it.
				local list = posts[o]
				if list == false then
					rejoining = true
				elseif list and not rejoining then
					for _, e in list do
						D.frame(e.j.key, (if e.second then e.j.c.Attachment1 else e.j.c.Attachment0).WorldCFrame, e.second)
					end
				end
				wake()
			elseif key == "AssemblyAngularVelocity" and bodyIn(o) then
				wake()
				local body = bodyIn(o)
				for _, p in body.parts do
					host.setSpin(p, o.AssemblyAngularVelocity)
				end
				if stepped[o] then
					body.lasts = math.max(body.lasts or 0, BRISK)
				end
				D.velocity(body.key, vel[o] or zero, o.AssemblyAngularVelocity)
			elseif engaged and (key == "CollisionGroup" or key == "CollisionGroupId" or key == "Material" or key == "CustomPhysicalProperties") then
				if ids[o] then
					mark(o)
				end
			end
		end, nil, function(class, key)
			if JOINED[class] or RIGID[class] or class == "Attachment" or host.hinges.reads[key] then
				return true
			elseif key == "Parent" then
				return host.partial(class) or "inside"
			end
			return REGROUP[key] or RESHAPE[key] or key == "AssemblyAngularVelocity" or key == "EvaluateStateMachine"
		end)
		function sim.settle()
			if topology then
				rebuild()
			end
		end
		function sim.stir()
			if engaged then
				wake()
			end
		end
		local function idle()
			ticking:Disconnect()
			ticking = nil
		end
		local frames = 0
		tick = function()
			host.dynamics = D
			frames += 1
			if not client and frames % 15 == 1 and #game:GetService("Players"):GetPlayers() > 0 then
				host.assignOwners(bodies)
			end
			if client and client.gone then
				return idle()
			end
			if topology then
				rebuild()
			end
			if not engaged then
				return idle()
			end
			flush()
			if next(dirty) then
				for _, body in bodies do
					if dirty[body] then
						build(body)
					end
				end
				table.clear(dirty)
				rejoining = true
				flush()
			end
			if not client and (rejoining or sim.sides.fresh or frames % 15 == 1) then
				sim.sides.share(bodies)
			end
			if rejoining then
				rejoin()
			end
			host.stepped = nextId
			if not client then
				sim.sides.settle()
			end
			-- Each character's body follows its root, and goes with it.
			local seen = {}
			for _, h in humans do
				local r = rigs[h]
				local root = r and r.root
				if root and root.Parent and (root:IsDescendantOf(world) or (client and client.forward[root])) and not host.loose(h) then
					local scale = host.scaleOf(h.Parent) * host.heightOf(h.Parent)
					local right, torso, headAt, head = host.walk.body(h, r)
					local cf = CFrame.fromMatrix(root.Position, right, up)
					local sent = (r.push or vel[root] or zero) * flat
					local k = capsules[h]
					-- What it wears is part of its body, which is made anew when that changes.
					local worn = ""
					for _, part in r.worn or {} do
						worn ..= " " .. ids[part]
					end
					if k and wornOf[h] ~= worn then
						D.remove(k)
						capsuleOf[k], capsules[h], k = nil, nil, nil
						table.remove(capsules, table.find(capsules, h))
					end
					if not k then
						wornOf[h] = worn
						k = newKey()
						capsules[h] = k
						capsuleOf[k] = h
						table.insert(capsules, h)
						local bit, mask = host.groupBits(host.groupOf(root))
						local mass = 0
						for _, part in h.Parent:GetDescendants() do
							if isPart(part) and not part.Massless and not bodyOf[part] then
								mass += part.Mass
							end
						end
						local function box(at, half)
							return {
								id = ids[root],
								cf = at,
								size = half * 2,
								kind = "Block",
								friction = 0,
								elasticity = root.CurrentPhysicalProperties.Elasticity,
								collide = true,
								group = bit,
								mask = mask,
							}
						end
						local list = { box(cf, torso) }
						if head then
							table.insert(list, box(cf * CFrame.new(headAt), head))
						end
						for _, part in r.worn or {} do
							local spec = box(part.CFrame, part.Size / 2)
							spec.kind = shape(part)
							table.insert(list, spec)
						end
						D.body(k, cf, "character", list, sent, nil, math.max(mass, root.Mass))
						massOf[h] = math.max(mass, root.Mass)
					else
						D.place(k, cf, sent)
					end
					sentOf[h] = sent
					-- A character standing on a loose body weighs on it.
					local under = r.floorPart and bodyIn(r.floorPart)
					if under then
						D.force(under.key, up * (-massOf[h] * world.Gravity), zero, root.Position)
					end
					seen[h] = true
				end
			end
			-- Anchors follow their characters' roots, and go with them.
			for h, a in anchors do
				if seen[h] and a.root.Parent then
					D.kinematic(a.key, a.root.CFrame)
				else
					D.remove(a.key)
					anchors[h] = nil
					rejoining = true
				end
			end
			for part, key in followed do
				if part.Parent then
					D.kinematic(key, part.CFrame)
				else
					D.remove(key)
					followed[part] = nil
					rejoining = true
				end
			end
			for i = #capsules, 1, -1 do
				local h = capsules[i]
				if not seen[h] then
					D.remove(capsules[h])
					capsuleOf[capsules[h]] = nil
					capsules[h], sentOf[h], massOf[h], wornOf[h] = nil, nil, nil, nil
					table.remove(capsules, i)
				end
			end
			if #bodies == 0 then
				return idle()
			end
			if client then
				surround()
			elseif host.terrainWaits() then
				-- The ground that loose bodies come near is made before they do.
				for _, body in bodies do
					if body.asleep then
						continue
					end
					local root = body.parts[1]
					local at = root.Position
					host.look(body.view or 0)
					if not body.reach then
						body.reach = 0
						for _, p in body.parts do
							body.reach = math.max(body.reach, (p.Position - at).Magnitude + p.Size.Magnitude / 2)
						end
					end
					ensureGrid(at, at + (vel[root] or zero) * FRAME, body.reach + 4)
				end
				host.look(0)
			end
			actuate()
			host.settleImpulses()
			for _, body in bodies do
				if body.lasts then
					body.til, body.lasts = math.max(body.til or 0, frames + body.lasts - 1), nil
				end
				local quick = (body.til or 0) >= frames
				if quick ~= (body.quick or false) then
					body.quick = quick
					D.brisk(body.key, quick)
				end
				if not body.stepped then
					body.stepped = true
					for _, p in body.parts do
						stepped[p] = true
					end
				end
			end
			local started = os.clock()
			local out = D.step(FRAME, world.Gravity, 4, world.PhysicsSteppingMethod ~= Enum.PhysicsSteppingMethod.Fixed)
			host.physicsTime(started)
			for _, j in joints do
				local long = j.reel and D.reel(j.key)
				if long and long ~= j.reel then
					j.reel = long
					host.rawSet(j.c, "Length", long)
					host.winding = j.c
					host.propertyChanged(j.c, "Length")
					host.winding = nil
				end
			end
			local fallen, awake, bottom = {}, #capsules > 0, world.FallenPartsDestroyHeight
			for i = 1, #out, 5 do
				-- A character's body that touched another hands on its velocity change.
				local h = capsuleOf[out[i]]
				local r = h and rigs[h]
				if r and sentOf[h] and (not client or r.root:IsDescendantOf(world) or host.mover(h) == client.forward[h]) then
					local change = out[i + 2] - sentOf[h]
					if change.Magnitude > 1e-3 then
						local v = vel[r.root] or zero
						-- One that walks into a body stops there and does not spring back.
						local sent = sentOf[h]
						local pace = sent.Magnitude
						local along = if pace > 1e-3 then change:Dot(sent) / pace else 0
						if along < -pace and along >= -2 * pace then
							change -= sent * ((along + pace) / pace)
						end
						vel[r.root] = sent + change + up * v.Y
					end
				end
				local body = byKey[out[i]]
				local asleep = out[i + 4]
				awake = awake or not asleep
				if body and not (asleep and body.asleep) then
					body.asleep = asleep
					local cf = out[i + 1]
					local lin, ang = if asleep then zero else out[i + 2], if asleep then zero else out[i + 3]
					for _, p in body.parts do
						set(p, "CFrame", cf * body.offsets[p])
						vel[p] = lin
						host.setSpin(p, ang)
						mark(p)
						if host.replicate then
							host.replicate(p, "CFrame", true)
						end
					end
					if host.anyClient and not client and body.parts[1] then
						host.movedOwn(body.parts)
					end
					if cf.Y < bottom then
						table.insert(fallen, body)
					end
				end
			end
			-- Who sits in a seat that moved is where it is now, not a frame behind.
			for seat, h in if client then {} else host.seated do
				local body, r = bodyOf[seat], rigs[h]
				if body and body.sim == sim and not body.asleep and r and r.seat == seat and r.seatWeld and h.Parent then
					host.seats.ride(h, r)
					if host.anyClient then
						host.movedOwn(host.partsIn(h.Parent), r.root)
					end
				end
			end
			for _, body in fallen do
				host.fallOut(body.parts)
			end
			if not awake and not topology and not rejoining and not next(dirty) then
				idle()
			end
		end
		-- A place that starts with a loose part steps from the first frame.
		for _, p in if client then {} else world:GetDescendants() do
			if isPart(p) and p.ClassName ~= "Terrain" and not p.Anchored then
				wake()
				break
			end
		end
		return sim
	end
	(function()
		local server = host.simulate(world, host.dynamics)
		function host.loosen()
			for _, sim in simulations do
				sim.regroup()
			end
		end
		-- Others drive bodies before each step, such as ControllerManagers.
		host.dyn.actuators = host.dyn.actuators or {}
		function host.dyn.body(p)
			local body = bodyOf[p]
			-- While a world's actuators run, only its bodies count.
			if not body or (host.dyn.current and body.sim ~= host.dyn.current) then
				return nil
			end
			return body.mass, vel[p] or zero, p.AssemblyAngularVelocity
		end
		function host.dyn.drive(p, linear, angular)
			local body = bodyOf[p]
			if not body then
				return
			end
			for _, q in body.parts do
				vel[q] = linear
				host.setSpin(q, angular)
			end
			body.sim.D.velocity(body.key, linear, angular)
		end
		-- A humanoid that gets up turns its body upright, at a pull and a damping fitted to
		-- what Studio showed on 2026-12-23.
		table.insert(host.dyn.actuators, function()
			for h, r in rigs do
				local body = r.state == S.GettingUp and r.root and bodyOf[r.root]
				if body and body.sim == host.dyn.current and h.EvaluateStateMachine then
					body.sim.D.upright(body.key, body.offsets[r.root].UpVector, 2836, 63)
				end
			end
		end)
		-- What comes off a character goes on at the velocity it moved at, and what joins
		-- an assembly takes on that of its root at once, as in Studio.
		function host.parted(was, now)
			for p, g in now do
				local v = g and p ~= g.root and (vel[g.root] or zero)
				if v and (vel[p] or zero) ~= v then
					vel[p] = v
					host.setSpin(p, g.root.AssemblyAngularVelocity)
				end
			end
			if not was then
				return
			end
			for _, r in rigs do
				local g = was[r.root]
				local v = g and vel[r.root]
				if v and #g.parts > 1 then
					for _, p in g.parts do
						local other = p ~= r.root and (now[p] == false or now[p] and now[p] ~= now[r.root])
						if other and not bodyOf[p] and not p.Anchored then
							vel[p] = v
						end
					end
				end
			end
		end
		-- The parts of a character take on the velocity it moves at.
		function host.carryOn(h)
			local root = rigs[h] and rigs[h].root
			local v = root and vel[root]
			if v and not host.isGrounded(root) then
				for _, p in host.assemblyParts(root) do
					vel[p] = v
				end
			end
		end
		-- A force on a body for the coming step, at its center of mass or a world point.
		function host.dyn.push(p, force, at)
			local body = bodyOf[p]
			if body then
				body.sim.D.force(body.key, force, zero, at)
			end
		end
		function host.dyn.turn(p, torque)
			local body = bodyOf[p]
			if body then
				body.sim.D.force(body.key, zero, torque)
			end
		end
		-- Brings the body to a speed with at most this force on each axis.
		function host.dyn.reach(p, speed, force)
			local body = bodyOf[p]
			if body then
				body.sim.D.reach(body.key, speed, force)
			end
		end
		-- A force and torque about the center of mass that leave a sleeping body asleep.
		function host.dyn.blow(body, force, torque, quiet)
			body.sim.D.force(body.key, force, torque, nil, quiet)
		end
		function host.dyn.list()
			return (host.dyn.current or server).list()
		end
		function host.dyn.key(p)
			return bodyOf[p]
		end
		function host.dyn.wake()
			for _, sim in simulations do
				sim.wake()
			end
		end
		host.dyn.ownerChanged = server.rejoin
		-- Chained onto readExtra and writeExtra at the end of this file: a body reports
		-- its own mass and center, and a velocity written to a part moves its body.
		function host.dyn.chain(baseRead, baseWrite)
			-- A fixed part's velocity moves its surface.
			function host.surfaced(p)
				if not host.isGrounded(p) then
					return
				end
				for _, q in host.assemblyParts(p) do
					coasting[q] = if bodyOf[q] then false else nil
					for _, sim in simulations do
						sim.surfaced(ids[q])
					end
				end
			end
			return function(o, k)
				local body = bodyOf[o]
				if body and k == "AssemblyMass" then
					return host.keptMass(o)
				elseif body and k == "AssemblyCenterOfMass" then
					return body.parts[1].CFrame * body.offsets[body.parts[1]]:Inverse() * body.com
				end
				return baseRead(o, k)
			end, function(o, k, v)
				local was = vel[o]
				local done = baseWrite(o, k, v)
				local body = done and k == "AssemblyLinearVelocity" and bodyOf[o]
				if body then
					if stepped[o] and v ~= was then
						body.lasts = math.max(body.lasts or 0, BRISK)
					end
					for _, p in body.parts do
						vel[p] = v
					end
					body.sim.D.velocity(body.key, v, o.AssemblyAngularVelocity)
					body.sim.wake()
				end
				if done and k == "AssemblyLinearVelocity" then
					host.surfaced(o)
				end
				return done
			end
		end
		-- Regroups the bodies now, after joints changed, rather than at the next step.
		function host.dyn.settle()
			for _, sim in simulations do
				sim.settle()
			end
		end
		-- Runs the next step even if every body rests.
		function host.dyn.stir()
			for _, sim in simulations do
				sim.stir()
			end
		end
		-- Impulses act on a body's true mass and inertia; `at` is a world position.
		function host.dyn.impulse(p, linear, angular, at)
			local body = bodyOf[p]
			if not body then
				return false
			end
			local lin, ang = body.sim.D.impulse(body.key, linear or zero, if at then zero else angular or zero, at)
			for _, q in body.parts do
				vel[q] = lin
				host.setSpin(q, ang)
			end
			body.asleep = false
			body.sim.wake()
			return true
		end
	end)()
	-- MoveTo sets WalkToPoint and WalkToPart; with a part, WalkToPoint is in the
	-- part's space and the goal moves with the part. In Studio a script's write to
	-- WalkToPoint starts a walk too, even one that changes nothing, and one to
	-- WalkToPart turns a walk under way. Each gives it eight more seconds.
	method("Humanoid", "MoveTo", function(h, target, part)
		if typeof(target) ~= "Vector3" then
			error(`Unable to cast {typeof(target)} to Vector3`, 2)
		end
		if part ~= nil and not (typeof(part) == "Instance" and part:IsA("BasePart")) then
			part = nil
		end
		local driven = host.drives(h)
		if driven ~= h then
			if driven then
				driven:MoveTo(target, part and host.original(part))
			end
			return
		end
		if not (h.Parent and h.Parent:FindFirstChild("HumanoidRootPart")) then
			-- It remembers where to go but has nothing to walk with.
			h.WalkToPart = part
			h.WalkToPoint = if part then part.CFrame:PointToObjectSpace(target) else target
			return
		end
		h.WalkToPart = part
		local point = if part then part.CFrame:PointToObjectSpace(target) else target
		local same = not part and h.WalkToPoint == point
		h.WalkToPoint = point
		if same then
			host.propertyChanged(h, "WalkToPoint")
		end
	end)
	for _, key in { "WalkToPoint", "WalkToPart" } do
		local before = after[key]
		after[key] = function(h, ...)
			if before then
				before(h, ...)
			end
			if h.ClassName ~= "Humanoid" or host.replicating then
				return
			end
			local driven = host.drives(h)
			if driven ~= h then
				if driven then
					local value = h[key]
					driven[key] = if key == "WalkToPart" then value and host.original(value) else value
				end
				return
			end
			local root = h.Parent and h.Parent:FindFirstChild("HumanoidRootPart")
			local r = if root and isPart(root) then rig(h) else nil
			if r and (r.goal or key == "WalkToPoint") then
				r.goal, r.part, r.sent = h.WalkToPoint, h.WalkToPart, env.time()
				host.steer(h, r, zero)
			end
		end
	end
	-- MoveDirection is the direction Move was given, a stud long, and GetMoveVelocity
	-- follows its length up to that. Both keep its vertical part, which moves nothing.
	function host.steer(h, r, dir)
		local length = dir.Magnitude
		-- Studio took a hundred-thousandth of a square stud and less for none.
		local unit = if length * length > 1e-5 then dir.Unit else zero
		r.asked = if length > 1 then unit else dir
		if unit ~= (r.move or zero) then
			r.move = unit
			host.propertyChanged(h, "MoveDirection")
			for _, copy in if host.replicas and host.anyClient then host.replicas(h) else {} do
				host.propertyChanged(copy, "MoveDirection")
			end
		end
	end
	-- Relative to the camera, a direction turns with the camera's heading only.
	local function move(h, dir, relativeToCamera)
		if typeof(dir) ~= "Vector3" then
			error(`Unable to cast {typeof(dir)} to Vector3`, 3)
		end
		local ws = h:FindFirstAncestorOfClass("Workspace")
		local camera = ws and ws.CurrentCamera
		if relativeToCamera == true and camera then
			local _, yaw = camera.CFrame:ToEulerAnglesYXZ()
			dir = CFrame.Angles(0, yaw, 0):VectorToWorldSpace(dir)
		end
		local driven = host.drives(h)
		local root = driven and driven.Parent and driven.Parent:FindFirstChild("HumanoidRootPart")
		-- The server's Move does not reach a character that its player's client moves.
		if not root or (driven == h and isPart(root) and host.away(root)) then
			return
		end
		h = driven
		local r = rig(h)
		if dir ~= zero then
			r.goal = nil
		elseif r.goal then
			-- Standing still does not end a walk to a point.
			return
		end
		local along = dir * flat
		r.dir = if along.Magnitude ^ 2 > 1e-5 then along.Unit * math.min(1, dir.Magnitude) else zero
		host.steer(h, r, dir)
	end
	function host.halt(h)
		local r = rigs[host.drives(h)]
		if r and not r.goal then
			r.dir = zero
			host.steer(host.drives(h), r, zero)
		end
	end
	method("Humanoid", "Move", function(h, dir, relativeToCamera)
		move(h, dir, relativeToCamera)
	end)
	method("Humanoid", "GetMoveVelocity", function(h)
		local r = rigs[h]
		return if r then (r.asked or zero) * h.WalkSpeed else zero
	end)
	-- The floor's velocity is the last one seen while grounded.
	method("Humanoid", "GetRelativeVelocityAtFloor", function(h)
		local root = h.Parent and h.Parent:FindFirstChild("HumanoidRootPart")
		if not root or not root:IsA("BasePart") then
			return zero
		end
		local r = rigs[h]
		return root.AssemblyLinearVelocity - (r and r.floorVelocity or zero)
	end)
	method("Player", "Move", function(player, dir, relativeToCamera)
		local character = player.Character
		local h = character and character:FindFirstChildOfClass("Humanoid")
		if not h then
			host.warn("Player:Move called, but player currently has no humanoid.")
			return
		end
		move(h, dir, relativeToCamera)
	end)
	-- `first` takes the old part away before the new one comes.
	function host.swapPart(h, old, part, first)
		local character = h.Parent
		part.Name = old.Name
		part.CFrame = old.CFrame
		for _, joint in character:GetDescendants() do
			if joint:IsA("JointInstance") or joint:IsA("NoCollisionConstraint") then
				if joint.Part0 == old then
					joint.Part0 = part
				end
				if joint.Part1 == old then
					joint.Part1 = part
				end
			end
		end
		-- Attachments the new part lacks move over, so the rig's constraints still
		-- hold it; Roblox does not document this.
		for _, child in old:GetChildren() do
			if child:IsA("JointInstance") or child:IsA("Constraint") or child:IsA("NoCollisionConstraint") then
				for _, own in part:GetChildren() do
					if own.Name == child.Name and own.ClassName == child.ClassName then
						own:Destroy()
					end
				end
				child.Parent = part
			elseif child:IsA("Attachment") and not part:FindFirstChild(child.Name) then
				child.Parent = part
			end
		end
		if first then
			old.Parent = nil
		end
		part.Parent = character
		host.bodyPartSwapped(h, old, part)
		old:Destroy()
	end
	function host.bodyPartSwapped(h, old, part)
		local r = rigs[h]
		if r then
			local i = table.find(r.body, old)
			if i then
				r.body[i] = part
			end
			if r.root == old then
				r.root = part
			end
		end
	end
	-- No avatar collider or Avatar Settings collision rules are simulated, so the
	-- normal Dead state decides every part, which is the fallback.
	method("Humanoid", "GetCanCollideOnDeath", function(_, part, fallback)
		if typeof(part) ~= "Instance" or not part:IsA("BasePart") then
			error("GetCanCollideOnDeath must be passed a non-nil part.", 0)
		end
		return fallback == true
	end)
	-- An emote plays on the player's own client, through the character's Animate
	-- script, which Roblox calls through its PlayEmote BindableFunction with an
	-- Animation. An Animation in headless.assets stands for the emote asset's.
	method("Humanoid", "PlayEmoteAsync", function(h, name)
		if type(name) ~= "string" then
			error(`Unable to cast {typeof(name)} to string`, 2)
		end
		local desc = h:FindFirstChildOfClass("HumanoidDescription")
		local ids = desc and desc:GetEmotes()[name]
		if not ids or not ids[1] then
			error(`No emote exists with name {name}`, 0)
		end
		local data = h:FindFirstAncestorOfClass("DataModel")
		if not data then
			error("Humanoid must be in the DataModel to play Emotes", 0)
		end
		local player = data:GetService("Players").LocalPlayer
		if not player then
			error("You can only play emotes on the client", 0)
		elseif player.Character ~= h.Parent then
			error("You can only play emotes for the LocalPlayer", 0)
		end
		env.task.wait()
		local animate = h.Parent and h.Parent:FindFirstChild("Animate")
		if not animate then
			error("Character has no Animate script", 0)
		end
		local known = env.headless.assets and env.headless.assets[tonumber(ids[1])]
		local animation = if known and known:IsA("Animation") then known:Clone() else Instance.new("Animation")
		if not (known and known:IsA("Animation")) then
			animation.Name = name
			animation.AnimationId = "rbxassetid://" .. tostring(ids[1])
		end
		local hook = animate:FindFirstChild("PlayEmote")
		if not hook or not hook:IsA("BindableFunction") then
			return false
		end
		return hook:Invoke(animation) == true
	end)
	-- A client's copy of a humanoid is in the state of the server's.
	method("Humanoid", "GetState", function(h)
		local original = not rigs[h] and host.original and host.original(h)
		if original and not removed[original] then
			return original:GetState()
		end
		-- Outside the Workspace there is no state. One that does not evaluate its states
		-- shows the last that a script gave it.
		if not h:FindFirstAncestorWhichIsA("Workspace") then
			return Enum.HumanoidStateType.None
		elseif not h.EvaluateStateMachine then
			return (host.given[h] or { S.FallingDown })[1]
		end
		-- A model without a root part leaves it Running.
		if not rigs[h] and not (h.Parent and h.Parent:FindFirstChild("HumanoidRootPart")) then
			if h.Parent and h.Health <= 0 then
				return Enum.HumanoidStateType.Dead
			end
			return Enum.HumanoidStateType.Running
		end
		local now = rig(h).state
		return if now == S.RunningNoPhysics then S.Running else now
	end)
	-- The states scripts gave the humanoids that do not evaluate theirs.
	host.given = setmetatable({}, { __mode = "k" })
	do
		local before = after.EvaluateStateMachine
		after.EvaluateStateMachine = function(h, on)
			if on then
				host.given[h] = nil
			end
			if before then
				before(h, on)
			end
		end
	end
	-- ChangeState takes a disabled state too. The two without physics are Running, so
	-- Humanoid.Strafing never fires.
	method("Humanoid", "ChangeState", function(h, s)
		if not h.EvaluateStateMachine and h:IsDescendantOf(world) then
			-- It takes any state at once.
			local given = host.given[h]
			if s ~= (given and given[1] or S.FallingDown) then
				host.given[h] = { s }
				if s == S.Dead then
					h.Died:fire()
				end
				host.humanoidEvent(h, "StateChanged", given and given[1] or S.Running, s)
			end
			return
		end
		local target = host.drives(h)
		if s == S.RunningNoPhysics or s == S.StrafingNoPhysics then
			s = S.Running
		end
		if target and rigs[target] and s ~= S.None and not (target == h and host.away(rigs[h].root)) then
			rigs[target].want = s
		end
	end)
	-- Once a frame, before the physics, each humanoid dies if its health is gone, or
	-- takes the state a script last asked for, or moves on from the one it is in. A
	-- humanoid that a script changed from Dead dies again on the next frame.
	-- An NPC is simulated by the server, or by the client of the player who owns it, and
	-- by the same one once it is anchored or welded to something anchored. One that was
	-- anchored from the start is simulated by nobody, and has fallen down.
	local function assignSimulator(h, r)
		if host.playerOf(h.Parent) then
			r.by = "player"
		elseif not host.isGrounded(r.root) then
			r.by = host.simulator and host.simulator(r.root) or "server"
		elseif r.by == "player" or type(r.by) == "table" and r.by.gone then
			r.by = "server"
		end
	end
	-- Whether the server sees an anchored NPC keep its state but for sitting, platform
	-- standing and dying, as another simulates it.
	function host.frozen(r)
		return r.by ~= "player" and r.by ~= "server" and host.isGrounded(r.root)
	end
	-- One that leans more than 45 degrees falls over from these, though not from Freefall.
	local TIPS = {}
	for _, s in { "Running", "RunningNoPhysics" } do
		TIPS[Enum.HumanoidStateType[s]] = true
	end
	local function transition(h, r)
		local S = host.enumItems(Enum.HumanoidStateType)
		local now, want = r.state, r.want
		local still = now ~= S.Dead and host.isGrounded(r.root)
		-- The server cannot change the state of one that a client simulates.
		if type(r.by) == "table" and want ~= S.Dead then
			want = nil
		end
		if h.Health > 0 then
			host.lived[h] = true
		end
		-- An anchored one falls down as it comes.
		if still and now == S.RunningNoPhysics and r.by == "player" and enabled(h, S.FallingDown) then
			return S.FallingDown
		end
		if still and not host.deceased(h) and host.frozen(r) then
			r.want = nil
			if h.PlatformStand and now ~= S.PlatformStanding and enabled(h, S.PlatformStanding) then
				return S.PlatformStanding
			elseif h.Sit and now ~= S.Seated and not h.PlatformStand and enabled(h, S.Seated) then
				return S.Seated
			elseif now == S.RunningNoPhysics or now == S.Running then
				return if enabled(h, S.FallingDown) then S.FallingDown else S.Running
			end
			return nil
		end
		local m = host.mover(h)
		r.want = nil
		r.age = (r.age or 0) + 1
		-- A ragdoll lies still once it moves and turns at less than one a second, which it
		-- notices a frame late.
		local calm = r.calm
		r.calm = r.root.AssemblyLinearVelocity.Magnitude < 1 and r.root.AssemblyAngularVelocity.Magnitude < 1
		local tilt = r.root.CFrame.UpVector.Y
		if want == S.Dead or (now ~= S.Dead and host.deceased(h) and enabled(h, S.Dead)) then
			if h.Jump and now ~= S.Dead then
				h.Jump = false
			end
			return S.Dead
		elseif now == S.Dead and h.Health ~= 0 then
			h.Health = 0
		end
		if want then
			r.leap = want == S.Jumping or nil
			r.forced = want == S.Swimming or nil
			if r.forced and now ~= want then
				host.humanoidEvent(h, "Swimming", 0)
			end
			return want
		elseif now == S.Dead or now == S.Physics then
			return nil
		elseif now == S.Seated then
			if m.PlatformStand and enabled(h, S.PlatformStanding) then
				return S.PlatformStanding
			elseif h.Jump and enabled(h, S.Jumping) then
				-- A jump leaves a seat, while a humanoid that only sits stands up.
				local seat = h.SeatPart
				host.seats.unseat(h, r)
				h.Jump = false
				r.leap = if seat ~= nil then "seat" else nil
				return if seat then S.Jumping else S.Running
			end
			return if h.Sit then nil else S.Running
		elseif
			h.Jump
			and (now == S.Running or now == S.RunningNoPhysics)
			and not (still and (r.by == "player" or r.root.Anchored))
			and enabled(h, S.Jumping)
			and host.floorOf(h, r) ~= Enum.Material.Air
		then
			h.Jump = false
			r.leap = true
			return S.Jumping
		elseif h.Sit and enabled(h, S.Seated) then
			return S.Seated
		elseif now == S.PlatformStanding then
			return if m.PlatformStand then nil else S.Running
		elseif m.PlatformStand and enabled(h, S.PlatformStanding) then
			return S.PlatformStanding
		elseif
			(now == S.FallingDown or now == S.GettingUp)
			and enabled(h, S.Swimming)
			and host.swim.reaches(r, (vel[r.root] or zero) / 80)
		then
			-- One that lies in water swims.
			host.swim.enter(h, r, vel[r.root] or zero, state)
			return nil
		elseif now == S.Swimming and r.forced then
			-- A script made it swim, which it gives up out of the water.
			r.forced = nil
			return if host.swim.reaches(r) then nil else S.GettingUp
		elseif now == S.GettingUp then
			return if tilt > 0.9 or still then S.Running else nil
		elseif tilt < 0.7 and not still and TIPS[now] and enabled(h, S.FallingDown) then
			return S.FallingDown
		elseif still and h.Jump and now ~= S.Seated and (r.by == "player" or r.root.Anchored) then
			-- A held root does not jump.
			if r.by == "player" then
				h.Jump = false
			end
		elseif not enabled(h, S.GettingUp) then
			return nil
		elseif now == S.FallingDown then
			return if r.age >= 180 then S.GettingUp else nil
		elseif now == S.Ragdoll then
			return if calm then S.GettingUp else nil
		end
		return nil
	end
	-- A humanoid that RequiresNeck dies once its head comes off its torso: the head or
	-- torso leaves the model or is renamed, or what joined them goes. An R15 rig's
	-- AnimationConstraint counts while it is there, disabled or not.
	local function neck(h, r)
		local model = h.Parent
		local head = model:FindFirstChild("Head")
		local torso = head and model:FindFirstChild(if h.RigType == Enum.HumanoidRigType.R15 then "UpperTorso" else "Torso")
		if not (torso and isPart(head) and isPart(torso)) then
			return false
		end
		local j = r.neckJoint
		if not (j and j.Parent and j:IsDescendantOf(model)) then
			j = nil
			for _, c in head:GetChildren() do
				if c.ClassName == "AnimationConstraint" then
					j = c
				end
			end
			r.neckJoint = j
		end
		if j then
			local a, b = j.Attachment0, j.Attachment1
			a, b = a and host.attachmentPart(a), b and host.attachmentPart(b)
			return (a == head and b == torso) or (a == torso and b == head)
		end
		-- One that lost its constraint is not held by a weld instead.
		return r.neck ~= "constraint" and assembly(head) == assembly(torso)
	end
	function host.neck(h)
		return neck(h, rigs[h] or {})
	end
	local function beheaded(h, r)
		local held = neck(h, r)
		local lost = r.neck and not held
		r.neck = if not held then nil elseif r.neckJoint then "constraint" else "joint"
		local broken = host.broken[h]
		host.broken[h] = nil
		return (lost or broken) and h.RequiresNeck
	end
	-- The floor each standing humanoid's HumanoidRootPart is on, and the roots that
	-- stand on each part.
	function host.floors()
		local floors, stood = {}, {}
		for h, r in rigs do
			-- One that jumps, falls or bounces still touches what it left while that is
			-- within 2.5 studs below its feet.
			local floor
			local up = r.state == S.Running or r.state == S.RunningNoPhysics or r.state == S.Landed or r.state == S.GettingUp
			if up and r.floorPart then
				floor = r.floorPart
			elseif (up or r.state == S.Freefall) and r.left and r.root and host.walk.below(h, r.root.Position, r.stand or 3, 2.5) == r.left then
				floor = r.left
			end
			r.left = floor
			if floor and floor.Parent and r.root and r.root:IsDescendantOf(world) then
				floors[r.root] = floor
				stood[floor] = stood[floor] or {}
				table.insert(stood[floor], r.root)
			end
		end
		return floors, stood
	end
	-- A humanoid that leaves the Workspace leaves its seat or stops standing on a
	-- platform at once, and takes its next state when it is back.
	function host.departing(o, from, to)
		if host.seatWeld(o) then
			host.seats.loosed(from, o)
		end
		if from ~= world and not from:IsDescendantOf(world) then
			return
		end
		for h, r in rigs do
			local held = (r.state == S.Seated and (h.Sit or h.SeatPart)) or (r.state == S.PlatformStanding and h.PlatformStand)
			if held and (h == o or h:IsDescendantOf(o)) and not (to and (to == world or to:IsDescendantOf(world))) then
				if r.state == S.Seated then
					host.seats.unseat(h, r)
				else
					h.PlatformStand = false
				end
				if r.board then
					host.boards.leave(h, r)
				end
				r.gone = true
			end
		end
	end
	local frame = 0
	function host.phases.humanoids()
		local moved = false
		if host.anyClient then
			host.settleOwned()
		end
		frame = frame + 1
		if frame % 15 == 8 and next(rigs) and #game:GetService("Players"):GetPlayers() > 0 then
			local npcs = {}
			for h, r in rigs do
				if h.Parent and r.root.Parent and h:IsDescendantOf(world) and not host.playerOf(h.Parent) then
					table.insert(npcs, { parts = { r.root } })
				end
			end
			host.assignOwners(npcs)
		end
		if next(host.whole) or next(host.again) then
			host.settleDead()
		end
		for h in host.broken do
			if not rigs[h] then
				host.broken[h] = nil
				if h.RequiresNeck and h.Parent then
					h.Health = 0
				end
			end
		end
		for h, r in rigs do
			if h.EvaluateStateMachine and h.Parent and h:IsDescendantOf(world) and r.root.Parent then
				if r.state ~= S.Dead and beheaded(h, r) then
					h.Health = 0
					host.lived[h] = true
				end
				assignSimulator(h, r)
				local s = transition(h, r)
				if s and s ~= r.state then
					-- One that has just come was Running to its scripts.
					if r.state == S.RunningNoPhysics and s ~= S.Running then
						r.state = S.Running
					end
					state(h, s)
					r.changed = true
					moved = true
				end
			elseif r.state ~= S.Dead and not r.root.Parent and h.Parent and h:IsDescendantOf(world) and beheaded(h, r) then
				-- All of it is gone, such as out of the world.
				h.Health = 0
				host.lived[h] = true
				state(h, S.Dead)
			end
		end
		return moved
	end
	method("Humanoid", "SetStateEnabled", function(h, s, on)
		assert(typeof(s) == "EnumItem" and s.EnumType == Enum.HumanoidStateType, "Expected a HumanoidStateType")
		on = on == true
		if host.keepsState(h, s) ~= on then
			host.anyDisabled = true
			disabled[h] = disabled[h] or {}
			disabled[h][s] = not on or nil
			h.StateEnabledChanged:fire(s, on)
		end
	end)
	method("Humanoid", "GetStateEnabled", function(h, s)
		return host.keepsState(h, s)
	end)
	-- A ForceField protects a Humanoid from TakeDamage when it shares the Humanoid's
	-- parent, is in its RootPart, or is in an ancestor other than the Workspace.
	method("Humanoid", "TakeDamage", function(h, n)
		local root = h.RootPart
		if root and root:FindFirstChildOfClass("ForceField") then
			return
		end
		local node = h.Parent
		while node and node ~= world and node ~= game do
			if node:FindFirstChildOfClass("ForceField") then
				return
			end
			node = node.Parent
		end
		if n ~= 0 then
			host.unclamped = true
			h.Health -= n
			host.unclamped = nil
		end
	end)
	-- Applying a description loads its assets from headless.assets, keyed by asset ID:
	-- the instance itself or a model holding one. Accessories, listed in the rigid
	-- accessory properties and the layered list, are added with AddAccessory, a Shirt,
	-- Pants and ShirtGraphic replace the character's own, and the face asset's Decal
	-- gives the Head's face its Texture (see dressing.luau). A missing asset is
	-- recorded in headless.missingAssets and under missingAsset, and skipped. On an R15
	-- rig, WidthScale, HeightScale and DepthScale scale the body parts, HeadScale the
	-- head, and BodyTypeScale and ProportionScale reshape them, keeping the feet on the
	-- ground, and every scale is kept in the Humanoid's NumberValues.
	do
		-- A fitted rig's stand height, half its RootPart's height plus the HipHeight
		-- preset for its body, before any ScaleTo, in thirds of the 3 studs a body
		-- of Studio's default size stands.
		local stands = perInstance()
		function host.heightOf(model)
			return (stands[model] or 3) / 3
		end
		-- The height of the floor under a fitted rig's feet.
		function host.groundOf(model)
			local root = model:FindFirstChild("HumanoidRootPart")
			return root and root.Position.Y - (stands[model] or 3) * host.scaleOf(model)
		end
		-- Roblox presets an R15 rig's HipHeight from its body: the distance from the
		-- RootPart down the rig attachments to the bottom of the lower foot, less half
		-- the RootPart's height, as Studio's CreateHumanoidModelFromDescription gives.
		function host.presetHip(model)
			local LEG = { { "HumanoidRootPart", "LowerTorso", "Root" }, { "LowerTorso", "UpperLeg", "Hip" }, { "UpperLeg", "LowerLeg", "Knee" }, { "LowerLeg", "Foot", "Ankle" } }
			local root = model:FindFirstChild("HumanoidRootPart")
			if not (root and isPart(root)) then
				return nil
			end
			local low = math.huge
			for _, side in { "Left", "Right" } do
				-- A leg that is not whole ends at its lowest joint or part's middle.
				local at, cf = math.huge, CFrame.identity
				for i, link in LEG do
					local p0 = model:FindFirstChild(if i <= 2 then link[1] else side .. link[1])
					local p1 = model:FindFirstChild(if i == 1 then link[2] else side .. link[2])
					local name = (if i == 1 then "" else side) .. link[3] .. "RigAttachment"
					local a0, a1 = p0 and p0:FindFirstChild(name), p1 and p1:FindFirstChild(name)
					if not (a0 and a0:IsA("Attachment")) then
						break
					end
					cf *= a0.CFrame
					at = math.min(at, cf.Position.Y)
					if not (a1 and a1:IsA("Attachment")) then
						break
					end
					cf *= a1.CFrame:Inverse()
					if isPart(p1) then
						at = math.min(at, if i == #LEG then (cf * V(0, -p1.Size.Y / 2, 0)).Y else cf.Position.Y)
					end
				end
				low = math.min(low, at)
			end
			-- A body without rig attachments has no legs.
			return -(if low == math.huge then 0 else low) - root.Size.Y / 2
		end
		-- A rig whose body changed takes the HipHeight preset for it and, given the
		-- floor it stood on, stands there again.
		function host.refit(h, ground)
			local model = h.Parent
			local root = model and model:FindFirstChild("HumanoidRootPart")
			local hip = root and host.presetHip(model)
			if not hip then
				return
			end
			if math.abs(h.HipHeight - hip) > 1e-5 then
				h.HipHeight = hip
			end
			local stand = root.Size.Y / 2 + hip
			stands[model] = stand / host.scaleOf(model)
			if ground then
				model:PivotTo(model:GetPivot() + up * (ground + stand - root.Position.Y))
			end
		end
		-- A body part's scale for a set of scales, as Roblox's Rthro scaling
		-- specification gives it: WidthScale, HeightScale and DepthScale for body
		-- parts and HeadScale for the head, times the body type's reshaping, and 1 for
		-- parts that are not body parts. BodyTypeScale blends a part from the classic
		-- body toward Rthro's, normal or slender by ProportionScale. A part's
		-- AvatarPartScaleType, ProportionsNormal or ProportionsSlender, says which body
		-- it was made for; any other part is classic. The classic part factors are
		-- Studio's for its default body, and the Rthro parts' come from the
		-- specification.
		host.partScale = (function()
		local SHAPES = {
			-- Classic to Rthro normal, Rthro slender to normal, and Rthro normal to classic.
			Head = { V(0.942, 0.942, 0.942), V(1.051, 1, 1.051), V(1.6, 1.6, 1.6) },
			UpperTorso = { V(1.033, 1.309, 1.14), V(1.141, 1.087, 1.125), V(1.014, 0.814, 0.924) },
			LowerTorso = { V(1.033, 1.309, 1.14), V(1.048, 1.303, 1.125), V(1.014, 0.814, 0.924) },
			UpperArm = { V(1.129, 1.342, 1.132), V(1.125, 1.111, 1.125), V(1.121, 0.681, 0.968) },
			LowerArm = { V(1.129, 1.342, 1.132), V(1.125, 1.111, 1.125), V(1.121, 0.681, 0.968) },
			Hand = { V(1.066, 1.174, 1.231), V(1.125, 1, 1.125), V(1.39, 0.967, 1.201) },
			UpperLeg = { V(1.023, 1.506, 1.023), V(1.048, 1.075, 1.125), V(0.978, 0.814, 1.056) },
			LowerLeg = { V(1.023, 1.506, 1.023), V(1.048, 1.158, 1.125), V(0.978, 0.814, 1.056) },
			Foot = { V(1.079, 1.267, 1.129), V(1.048, 1.118, 1.125), V(1.404, 0.953, 0.931) },
			HumanoidRootPart = { Vector3.one, Vector3.one, Vector3.one },
		}
		for _, limb in { "UpperArm", "LowerArm", "Hand", "UpperLeg", "LowerLeg", "Foot" } do
			SHAPES["Left" .. limb], SHAPES["Right" .. limb], SHAPES[limb] = SHAPES[limb], SHAPES[limb], nil
		end
		local function kindOf(part)
			local tag = part:FindFirstChild("AvatarPartScaleType")
			local kind = tag and tag:IsA("StringValue") and tag.Value
			return if kind == "ProportionsNormal" or kind == "ProportionsSlender" then kind else "Classic"
		end
		-- From a kind's size to the classic one.
		local function classicOf(kind, shape)
			return if kind == "Classic" then Vector3.one elseif kind == "ProportionsNormal" then shape[3] else shape[3] * shape[2]
		end
		-- With the body part it is on, an accessory's Handle scales as that part does,
		-- between the two kinds they were made for.
		return function(part, s, on)
			local name = (on or part).Name
			local shape = SHAPES[name]
			local size = if name == "Head" then Vector3.one * s.HeadScale else V(s.WidthScale, s.HeightScale, s.DepthScale)
			if not shape then
				return size
			end
			local kind = kindOf(on or part)
			local classic, normal, slender = classicOf(kind, shape), shape[1], shape[1] / shape[2]
			if kind == "ProportionsNormal" then
				normal, slender = Vector3.one, Vector3.one / shape[2]
			elseif kind == "ProportionsSlender" then
				normal, slender = shape[2], Vector3.one
			end
			local first = if on then classicOf(kindOf(part), shape) / classic else Vector3.one
			local bt, pr = math.clamp(s.BodyTypeScale, 0, 1), math.clamp(s.ProportionScale, 0, 1)
			return first * classic:Lerp(normal:Lerp(slender, pr), bt) * size
		end
		end)()
		-- A Humanoid's scales, from its NumberValues.
		function host.scalesOf(h)
			local out = {}
			for key, name in host.SCALES do
				local v = h:FindFirstChild(name)
				out[key] = if v and v:IsA("NumberValue") then v.Value elseif key == "BodyTypeScale" or key == "ProportionScale" then 0 else 1
			end
			return out
		end
		-- An asset of another kind logs what it should have been, twice.
		function host.wrongAsset(id, text)
			for _ = 1, 2 do
				host.logError(world.Parent, `Asset id {id} should {text}`)
			end
		end
		local WANTED = { Accessory = "Accoutrement", Decal = "Decal" }
		local function assetOf(id, class)
			local fixture = host.modelOf(id)
			local found = typeof(fixture) == "Instance"
				and (if fixture:IsA(class) then fixture else fixture:FindFirstChildWhichIsA(class, true))
			if not found and typeof(fixture) == "Instance" then
				host.wrongAsset(id, `reference a {WANTED[class] or "CharacterAppearance"} Instance`)
				return nil, true
			elseif not found then
				headless.missingAssets[tostring(id)] = true
				host.limit("missingAsset")
				return nil
			end
			return found:Clone()
		end
		host.avatarAsset = assetOf
		host.SCALES = {
			WidthScale = "BodyWidthScale",
			HeightScale = "BodyHeightScale",
			DepthScale = "BodyDepthScale",
			HeadScale = "HeadScale",
			BodyTypeScale = "BodyTypeScale",
			ProportionScale = "BodyProportionScale",
		}
		-- A rig built from Studio's default body starts at BodyTypeScale 0 and every
		-- other scale 1, and the joints place its resized parts from the root.
		-- In the order Studio adds their values to the Humanoid.
		local SCALE_ORDER = {
			{ "BodyTypeScale", "BodyTypeScale" },
			{ "ProportionScale", "BodyProportionScale" },
			{ "WidthScale", "BodyWidthScale" },
			{ "HeightScale", "BodyHeightScale" },
			{ "DepthScale", "BodyDepthScale" },
			{ "HeadScale", "HeadScale" },
		}
		local function scaleBody(h, desc)
			local model = h.Parent
			local root = model:FindFirstChild("HumanoidRootPart")
			local values, new, odd = {}, {}, false
			for _, item in SCALE_ORDER do
				local key, name = item[1], item[2]
				local v = h:FindFirstChild(name)
				if not (v and v:IsA("NumberValue")) then
					v = Instance.new("NumberValue")
					v.Name, v.Value, v.Parent = name, if key == "BodyTypeScale" then 0 else 1, h
				end
				-- The body's reshaping is kept as given, and the rest is a hundredth
				-- or more.
				local n = desc[key]
				if key ~= "BodyTypeScale" and key ~= "ProportionScale" then
					n = if n < 0.01 then 0.01 else n
				end
				values[key], new[key] = v, n
				odd = odd or n ~= n
			end
			host.holdScales(function()
				for _, item in SCALE_ORDER do
					values[item[1]].Value = new[item[1]]
				end
			end)
			-- With a scale that is not a number, the body stays as it is.
			if root and not odd and h.AutomaticScalingEnabled then
				local ground = host.groundOf(model)
				host.holdScales(host.sizeBody, h)
				host.refit(h, ground)
			end
		end
		host.scaleBody = scaleBody
	end
	-- With StarterPlayer.AvatarJointUpgrade enabled, which its Default now means, an R15
	-- body's joints are kinematic AnimationConstraints with BallSocketConstraints and
	-- NoCollisionConstraints; with it disabled, Motor6Ds between the rig attachments.
	function host.avatarJointUpgrade()
		local data = world.Parent
		local sp = data and data:FindService("StarterPlayer")
		local ok, v = pcall(get, sp, "AvatarJointUpgrade")
		return not (ok and v == Enum.RolloutState.Disabled)
	end
	-- Scaling a body moves its rig attachments, and Motor6Ds follow them.
	function host.syncRigJoints(m)
		for _, part in m:GetChildren() do
			for _, motor in part:GetChildren() do
				if motor:IsA("Motor6D") and motor.Part0 and motor.Part1 then
					local name = motor.Name .. "RigAttachment"
					local a0, a1 = motor.Part0:FindFirstChild(name), motor.Part1:FindFirstChild(name)
					if a0 and a1 then
						motor.C0, motor.C1 = a0.CFrame, a1.CFrame
					end
				end
			end
		end
	end
	-- Body part and animation assets, from headless.assets by ID. A body part asset
	-- holds its R15 parts, directly or in an R15ArtistIntent or else R15Fixed folder,
	-- and for R6 a CharacterMesh, as Roblox's packages do. Each part replaces the
	-- rig's as ReplaceBodyPartR15 does, scaled by the body's current scales; the rig's
	-- joints move to its rig attachments and the body is placed again from its root,
	-- and the character stands on its lowest foot. An animation asset holds the Animate
	-- script's StringValue for its kind (idle, walk, run, jump, fall, climb, swim or
	-- mood) with its Animations, which replace that value's children in the
	-- character's Animate script. A body part ID of 0 puts back the standard part,
	-- and an animation ID of 0, or an ID already loaded, changes nothing.
	function host.setupBody()
		local SLOTS = {
			Head = { "Head" },
			Torso = { "LowerTorso", "UpperTorso" },
			LeftArm = { "LeftUpperArm", "LeftLowerArm", "LeftHand" },
			RightArm = { "RightUpperArm", "RightLowerArm", "RightHand" },
			LeftLeg = { "LeftUpperLeg", "LeftLowerLeg", "LeftFoot" },
			RightLeg = { "RightUpperLeg", "RightLowerLeg", "RightFoot" },
		}
		local ANIMATIONS = {
			IdleAnimation = "idle",
			WalkAnimation = "walk",
			RunAnimation = "run",
			JumpAnimation = "jump",
			FallAnimation = "fall",
			ClimbAnimation = "climb",
			SwimAnimation = "swim",
			MoodAnimation = "mood",
		}
		local loaded = {}
		local function fixture(id)
			local found = host.modelOf(id)
			if typeof(found) ~= "Instance" then
				headless.missingAssets[tostring(id)] = true
				host.limit("missingAsset")
				return nil
			end
			return found
		end
		-- Constraints on the old part's attachments move to the new part's namesakes.
		-- Accessories stay on the parts' predecessors, as in Studio.
		local function relink(model, old, new)
			for _, c in model:GetDescendants() do
				if c:IsA("Constraint") and c.Name ~= "AccessoryRigidConstraint" then
					for _, key in { "Attachment0", "Attachment1" } do
						local a = c[key]
						if a and a.Parent == old then
							local twin = new:FindFirstChild(a.Name)
							if twin and twin:IsA("Attachment") and twin ~= a then
								for _, inner in a:GetChildren() do
									if inner:IsA("Attachment") and not twin:FindFirstChild(inner.Name) then
										inner.Parent = twin
									end
								end
								c[key] = twin
							end
						elseif a and a.Parent and a.Parent.Parent == old and a.Parent:IsA("Attachment") then
							local twin = new:FindFirstChild(a.Parent.Name)
							if twin and twin ~= a.Parent then
								a.Parent = twin
							end
						end
					end
				end
			end
		end
		-- The standard parts for a slot come from a new rig of Studio's default body.
		local function standard(kind)
			local players = world.Parent:GetService("Players")
			local desc = Instance.new("HumanoidDescription")
			desc.BodyTypeScale = 0
			return players:CreateHumanoidModelFromDescription(desc, kind)
		end
		local function loadParts(h, slot, id, body)
			local model = h.Parent
			local r6 = h.RigType == Enum.HumanoidRigType.R6
			if id == 0 and r6 then
				for _, old in model:GetChildren() do
					if old:IsA("CharacterMesh") and old.BodyPart == Enum.BodyPart[slot] then
						old:Destroy()
					end
				end
				return true
			end
			local asset = body or if typeof(id) == "Instance" then id else fixture(id)
			if not asset then
				return false
			end
			if r6 then
				local mesh = asset:IsA("CharacterMesh") and asset or asset:FindFirstChildWhichIsA("CharacterMesh", true)
				if not mesh then
					return false
				end
				for _, old in model:GetChildren() do
					if old:IsA("CharacterMesh") and old.BodyPart == mesh.BodyPart then
						old:Destroy()
					end
				end
				mesh:Clone().Parent = model
				return true
			end
			local folder = asset:FindFirstChild("R15ArtistIntent") or asset:FindFirstChild("R15Fixed") or asset
			local any = false
			if id ~= 0 then
				local fits = false
				for _, name in SLOTS[slot] do
					fits = fits or folder.Name == name or folder:FindFirstChild(name) ~= nil
				end
				if not fits then
					host.wrongAsset(
						id,
						if slot == "Head"
							then "reference a single MeshPart or DataModelMesh, or have folders for R6 and R15ArtistIntent"
							else "have folders for R6 and R15ArtistIntent"
					)
					return false
				end
			end
			for _, name in SLOTS[slot] do
				local source = if folder.Name == name and folder:IsA("BasePart") then folder else folder:FindFirstChild(name)
				local old = model:FindFirstChild(name)
				if not (source and source:IsA("BasePart") and old and old:IsA("BasePart")) then
					continue
				end
				-- The rig's joints hold the part, not ones that came with it.
				local new = source:Clone()
				for _, child in new:GetChildren() do
					if child:IsA("JointInstance") or child:IsA("Constraint") or child:IsA("NoCollisionConstraint") or child:IsA("WeldConstraint") then
						child:Destroy()
					end
				end
				host.keepOriginals(new)
				local scale = host.partScale(new, host.scalesOf(h))
				new.Size *= scale
				for _, a in new:GetChildren() do
					if a:IsA("Attachment") then
						a.Position *= scale
					end
				end
				-- A head that takes another's place does not collide.
				new.Anchored, new.CanCollide, new.Color = false, name ~= "Head" and old.CanCollide, old.Color
				relink(model, old, new)
				host.swapPart(h, old, new, true)
				any = true
			end
			return any
		end
		local function loadAnimation(model, kind, id)
			local animate = model:FindFirstChild("Animate")
			local asset = fixture(id)
			if not asset then
				return
			end
			local value = if asset:IsA("StringValue") and asset.Name == kind then asset else asset:FindFirstChild(kind, true)
			if not value then
				host.wrongAsset(id, "reference a Folder Instance named R15Anim")
			end
			if not (animate and value and value:IsA("StringValue")) then
				return
			end
			local target = animate:FindFirstChild(kind)
			if not target then
				value:Clone().Parent = animate
				return
			end
			target:ClearAllChildren()
			for _, child in value:GetChildren() do
				child:Clone().Parent = target
			end
		end
		-- The rig's joints move to the new parts, the body is placed again on them,
		-- and the character takes the HipHeight preset for its new legs, standing on
		-- the floor it stood on.
		local function settle(h, ground)
			local model = h.Parent
			host.syncRigJoints(model)
			host.placeJoints(model, true)
			host.refit(h, ground)
		end
		-- Puts an asset's parts, or with 0 the standard ones, in a slot, and returns
		-- whether the body changed.
		function host.loadBodySlot(h, slot, id)
			local model = h.Parent
			local mine = loaded[model] or {}
			loaded[model] = mine
			if (mine[slot] or 0) == id then
				return false
			elseif id == 0 then
				host.restoreBody(h, { slot })
				return true
			end
			local ground = host.groundOf(model)
			if not loadParts(h, slot, id) then
				return false
			end
			mine[slot] = id
			if h.RigType == Enum.HumanoidRigType.R15 then
				settle(h, ground)
			end
			return true
		end
		-- Puts new standard parts in these slots, whatever is in them. An R6 head stays,
		-- and `anew` gives it a new mesh and face.
		function host.restoreBody(h, slots, anew)
			local model = h.Parent
			local r15 = h.RigType == Enum.HumanoidRigType.R15
			local ground, body = host.groundOf(model), if r15 then standard(h.RigType) else nil
			for _, slot in slots do
				loadParts(h, slot, 0, body)
				if loaded[model] then
					loaded[model][slot] = nil
				end
			end
			if body then
				body:Destroy()
				settle(h, ground)
				return
			end
			local head = anew and table.find(slots, "Head") and model:FindFirstChild("Head")
			if head then
				local new = standard(h.RigType)
				for _, name in { "Mesh", "face" } do
					local old, look = head:FindFirstChild(name), new.Head:FindFirstChild(name)
					if old and look and old.ClassName == look.ClassName then
						old:Destroy()
						look.Parent = head
					end
				end
				new:Destroy()
			end
		end
		function host.loadBodyAnimation(model, key, id)
			loadAnimation(model, ANIMATIONS[key], id)
		end
	end
	host.setupBody()
	-- A description's colors go into the body's Body Colors, which colors the limbs.
	function host.colorBody(model, desc)
		local colors = model:FindFirstChildOfClass("BodyColors")
		if not colors then
			colors = Instance.new("BodyColors")
			colors.Name = "Body Colors"
		end
		for _, part in { "Head", "LeftArm", "RightArm", "LeftLeg", "RightLeg", "Torso" } do
			colors[part .. "Color3"] = desc[part .. "Color"]
		end
		if colors.Parent ~= model then
			colors.Parent = model
		end
	end
	-- Both rigs are Studio's default bodies, which the humanoid carries. An R6 rig has
	-- a HipHeight of 0, its legs giving its height.
	-- `later` collects what puts its accessories on.
	local function makeAvatar(players, desc, kind, later)
		if typeof(kind) ~= "EnumItem" or kind.EnumType ~= Enum.HumanoidRigType then
			error(`Unable to cast {typeof(kind)} to HumanoidRigType`, 2)
		end
		local m, h, parts = host.newBody(kind, host.avatarJointUpgrade())
		local body = {}
		for _, part in parts do
			table.insert(body, part)
		end
		-- Its Body Colors come after what it wears.
		local colors = m:FindFirstChildOfClass("BodyColors")
		if colors then
			colors:Destroy()
		end
		if kind == Enum.HumanoidRigType.R6 then
			host.placeJoints(m, true)
		else
			-- The description's scales resize Studio's default body, which stands for
			-- BodyTypeScale 0.
			host.placeJoints(m, true)
			host.refit(h)
		end
		register(h, parts.HumanoidRootPart, body)
		host.lived[h] = players or nil
		host.dress(h, desc, nil, nil, later)
		if players then
			host.restBody(kind, parts)
		end
		return m
	end
	-- The model's Humanoid caches the description, as in Studio.
	for _, name in { "CreateHumanoidModelFromDescription", "CreateHumanoidModelFromDescriptionAsync" } do
		method("Players", name, function(players, desc, kind)
			return makeAvatar(players, desc, kind)
		end)
	end

	-- A HumanoidDescription keeps its emotes in EmotesDataInternal and
	-- EquippedEmotesDataInternal as JSON, so Clone copies them.
	local function json(desc, key, default)
		local ok, text = pcall(get, desc, key)
		if not ok or text == "" then
			return default
		end
		local decoded = host.decode(text)
		return if type(decoded) == "table" then decoded else default
	end
	local function list(items)
		local out = {}
		for i, item in items do
			out[i] = item
		end
		return out
	end
	local function emotesOf(desc)
		local out = {}
		for name, ids in json(desc, "EmotesDataInternal", {}) do
			out[name] = list(ids)
		end
		return out
	end
	local function setEmotes(desc, emotes)
		set(desc, "EmotesDataInternal", if next(emotes) then host.encode(emotes) else "")
		send(desc, "EmotesChanged", emotesOf(desc))
	end
	method("HumanoidDescription", "GetEmotes", emotesOf)
	method("HumanoidDescription", "SetEmotes", function(desc, emotes)
		if type(emotes) ~= "table" then
			error("Argument 1 missing or nil", 2)
		end
		local out = {}
		for name, ids in emotes do
			if type(name) ~= "string" or type(ids) ~= "table" then
				error("Emotes must map names to arrays of asset IDs", 2)
			end
			out[name] = list(ids)
		end
		setEmotes(desc, out)
	end)
	method("HumanoidDescription", "AddEmote", function(desc, name, id)
		if type(name) ~= "string" or type(id) ~= "number" then
			error("AddEmote expects a name and an asset ID", 2)
		end
		local emotes = emotesOf(desc)
		emotes[name] = emotes[name] or {}
		if not table.find(emotes[name], id) then
			table.insert(emotes[name], id)
		end
		setEmotes(desc, emotes)
	end)
	method("HumanoidDescription", "RemoveEmote", function(desc, name)
		local emotes = emotesOf(desc)
		if emotes[name] then
			emotes[name] = nil
			setEmotes(desc, emotes)
		end
	end)
	method("HumanoidDescription", "GetEquippedEmotes", function(desc)
		local out = {}
		for _, item in json(desc, "EquippedEmotesDataInternal", {}) do
			table.insert(out, { Slot = item.Slot, Name = item.Name })
		end
		return out
	end)
	-- Names alone take slots 1, 2, 3 and on in order.
	method("HumanoidDescription", "SetEquippedEmotes", function(desc, list)
		if type(list) ~= "table" then
			error("Argument 1 missing or nil", 2)
		end
		local out = {}
		for i, item in ipairs(list) do
			if type(item) == "string" then
				table.insert(out, { Slot = i, Name = item })
			elseif type(item) == "table" and type(item.Name) == "string" and type(item.Slot) == "number" then
				table.insert(out, { Slot = item.Slot, Name = item.Name })
			else
				error("Equipped emotes must be names or {Slot, Name} tables", 2)
			end
		end
		set(desc, "EquippedEmotesDataInternal", if #out > 0 then host.encode(out) else "")
		send(desc, "EquippedEmotesChanged", desc:GetEquippedEmotes())
	end)
	for _, key in { "EmotesChanged", "EquippedEmotesChanged" } do
		host.property("HumanoidDescription", key, function(o)
			return event(o, key)
		end)
	end
	-- MakeupDescription children give the Head one Decal named MakeupDecal, as in
	-- Studio: a clone of their Instance, or else their AssetId. Several are composed
	-- into one, lowest Order first and then by AssetId; no texture is drawn, so its
	-- maps are cleared and headless.composedDecals holds the layers, as
	-- ComposeDecalAsync leaves them.
	function host.applyMakeup(model, desc)
		local head = model:FindFirstChild("Head")
		if not head then
			return
		end
		local old = head:FindFirstChild("MakeupDecal")
		if old then
			old:Destroy()
		end
		local looks = {}
		for i, item in desc:GetChildren() do
			if not item:IsA("MakeupDescription") then
				continue
			end
			local source, decal = item.Instance, nil
			if source then
				local found = if source:IsA("Decal") then source else source:FindFirstChildWhichIsA("Decal", true)
				decal = found and found:Clone()
			elseif item.AssetId ~= 0 then
				decal = host.avatarAsset(item.AssetId, "Decal")
			end
			if decal then
				table.insert(looks, { decal = decal, order = item.Order, id = item.AssetId, i = i })
			end
		end
		if #looks == 0 then
			return
		end
		table.sort(looks, function(a, b)
			if a.order ~= b.order then
				return a.order < b.order
			elseif a.id ~= b.id then
				return a.id < b.id
			end
			return a.i < b.i
		end)
		local made = looks[1].decal
		if #looks > 1 then
			local MAPS, layers = { "ColorMap", "RoughnessMap", "MetalnessMap", "NormalMap" }, {}
			for _, look in looks do
				local layer = {}
				for _, key in MAPS do
					local map = look.decal[key .. "Content"]
					if map.SourceType ~= Enum.ContentSourceType.None then
						layer[key] = map
					end
				end
				table.insert(layers, layer)
			end
			for _, key in MAPS do
				made[key .. "Content"] = Content.none
			end
			env.headless.composedDecals[made] = layers
		end
		made.Name = "MakeupDecal"
		made.Parent = head
	end
	-- Every MakeupDescription of the applied description returns the one Decal, with
	-- Studio's errors otherwise.
	method("MakeupDescription", "GetAppliedInstance", function(item)
		local desc = item.Parent
		if not (desc and desc:IsA("HumanoidDescription")) then
			error("MakeupDescription is not parented to a HumanoidDescription. Did you call ApplyDescription()?", 2)
		elseif not (desc.Parent and desc.Parent:IsA("Humanoid")) then
			error("MakeupDescription is not parented to a Humanoid. Did you call ApplyDescription()?", 2)
		end
		local model = desc.Parent.Parent
		local head = model and model:FindFirstChild("Head")
		local decal = head and head:FindFirstChild("MakeupDecal")
		if not decal then
			error("MakeupDescription's does not contain a MakeupDecal. Is this Makeup Descriptor parented correctly or did you ApplyDescription()?", 2)
		end
		return decal
	end)
	function host.descriptionApplied(h, desc)
		send(h, "ApplyDescriptionFinished", desc)
	end
	host.property("Humanoid", "ApplyDescriptionFinished", function(o)
		return event(o, "ApplyDescriptionFinished")
	end)
	local BODY_COLORS = { "HeadColor", "TorsoColor", "LeftArmColor", "RightArmColor", "LeftLegColor", "RightLegColor" }
	-- Avatars come from headless.avatars[userId]: a HumanoidDescription, or a table of
	-- its properties with optional Accessories, Emotes and EquippedEmotes lists.
	-- Users without one get a blank description. A table's Description, if given, is
	-- the HumanoidDescription its properties apply to. Outfit fixtures' Owner,
	-- IsEditable, OutfitType, Source and PlayerAvatarType describe the outfit, not the
	-- avatar.
	headless.avatarLookups = {}
	local describe
	do
		local NOT_PROPERTIES = {
			RigType = true,
			Description = true,
			Owner = true,
			IsEditable = true,
			OutfitType = true,
			Source = true,
			PlayerAvatarType = true,
		}
		function describe(fixture)
			if typeof(fixture) == "Instance" and fixture:IsA("HumanoidDescription") then
				return fixture:Clone()
			end
			local base = type(fixture) == "table" and fixture.Description
			local desc
			if typeof(base) == "Instance" and base:IsA("HumanoidDescription") then
				desc = base:Clone()
			else
				desc = Instance.new("HumanoidDescription")
				-- Every Roblox avatar has body colors; a fixture without them gets medium stone grey.
				for _, key in BODY_COLORS do
					desc[key] = Color3.fromRGB(163, 162, 165)
				end
			end
			for key, value in fixture or {} do
				if key == "Accessories" then
					desc:SetAccessories(value, true)
				elseif key == "Emotes" then
					desc:SetEmotes(value)
				elseif key == "EquippedEmotes" then
					desc:SetEquippedEmotes(value)
				elseif not NOT_PROPERTIES[key] then
					desc[key] = value
				end
			end
			return desc
		end
	end
	host.describeAvatar = describe
	local function lookupAvatar(userId, name)
		userId = host.userIdOf(userId)
		if type(userId) ~= "number" or userId % 1 ~= 0 then
			error(`invalid argument #1 to '{name}' (number expected, got {typeof(userId)})`, 3)
		end
		table.insert(headless.avatarLookups, userId)
		env.task.wait()
		local fixture = (headless.avatars or {})[userId]
		if fixture == nil then
			host.limit("missingAvatar")
		end
		return describe(fixture), userId
	end
	method("Players", "GetHumanoidDescriptionFromUserIdAsync", function(_, userId)
		return (lookupAvatar(userId, "GetHumanoidDescriptionFromUserIdAsync"))
	end)
	-- Outfits come from headless.outfits[outfitId], in the same form as avatars.
	method("Players", "GetHumanoidDescriptionFromOutfitIdAsync", function(_, outfitId)
		if type(outfitId) ~= "number" or outfitId % 1 ~= 0 then
			error(`invalid argument #1 to 'GetHumanoidDescriptionFromOutfitIdAsync' (number expected, got {typeof(outfitId)})`, 2)
		end
		env.task.wait()
		local fixture = (headless.outfits or {})[outfitId]
		if fixture == nil then
			host.limit("missingOutfit")
			error(`GetHumanoidDescriptionFromOutfitIdAsync failed: no outfit {outfitId} in headless.outfits`, 2)
		end
		return describe(fixture)
	end)
	-- A user's avatar is R15 unless its fixture's RigType is R6.
	local function avatarRig(fixture)
		local kind = type(fixture) == "table" and fixture.RigType
		if kind == Enum.HumanoidRigType.R6 or kind == "R6" then
			return Enum.HumanoidRigType.R6
		end
		return Enum.HumanoidRigType.R15
	end
	host.avatarRig = avatarRig
	method("Players", "CreateHumanoidModelFromUserIdAsync", function(players, userId)
		local desc, id = lookupAvatar(userId, "CreateHumanoidModelFromUserIdAsync")
		return makeAvatar(players, desc, avatarRig((headless.avatars or {})[id]))
	end)
	-- Appearance info is a copy of headless.appearanceInfo[userId], or is built from
	-- the user's avatar: its scales, body colors and the IDs of its rigid
	-- accessories, body parts and clothing, without asset names.
	local ASSET_TYPES = {
		{ "HatAccessory", "Hat", 8 },
		{ "HairAccessory", "Hair Accessory", 41 },
		{ "FaceAccessory", "Face Accessory", 42 },
		{ "NeckAccessory", "Neck Accessory", 43 },
		{ "ShouldersAccessory", "Shoulder Accessory", 44 },
		{ "FrontAccessory", "Front Accessory", 45 },
		{ "BackAccessory", "Back Accessory", 46 },
		{ "WaistAccessory", "Waist Accessory", 47 },
		{ "Face", "Face", 18 },
		{ "Head", "Head", 17 },
		{ "Torso", "Torso", 27 },
		{ "RightArm", "Right Arm", 28 },
		{ "LeftArm", "Left Arm", 29 },
		{ "LeftLeg", "Left Leg", 30 },
		{ "RightLeg", "Right Leg", 31 },
		{ "GraphicTShirt", "T-Shirt", 2 },
		{ "Shirt", "Shirt", 11 },
		{ "Pants", "Pants", 12 },
	}
	local function deepCopy(value)
		if type(value) ~= "table" then
			return value
		end
		local copy = {}
		for k, v in value do
			copy[k] = deepCopy(v)
		end
		return copy
	end
	method("Players", "GetCharacterAppearanceInfoAsync", function(_, userId)
		local id = host.userIdOf(userId)
		local fixture = type(id) == "number" and (headless.appearanceInfo or {})[id]
		if fixture then
			if type(id) ~= "number" or id % 1 ~= 0 then
				error(`invalid argument #1 to 'GetCharacterAppearanceInfoAsync' (number expected, got {typeof(userId)})`, 2)
			end
			env.task.wait()
			return deepCopy(fixture)
		end
		local desc = lookupAvatar(userId, "GetCharacterAppearanceInfoAsync")
		local assets = {}
		for _, entry in ASSET_TYPES do
			local ok, ids = pcall(function()
				return desc[entry[1]]
			end)
			for assetId in tostring(if ok then ids else ""):gmatch("%d+") do
				if tonumber(assetId) ~= 0 then
					table.insert(assets, { id = tonumber(assetId), assetType = { name = entry[2], id = entry[3] } })
				end
			end
		end
		local function colorId(key)
			local ok, color = pcall(function()
				return desc[key]
			end)
			return host.brickColor(if ok then color else Color3.fromRGB(163, 162, 165)).Number
		end
		return {
			playerAvatarType = "R15",
			defaultPantsApplied = false,
			defaultShirtApplied = false,
			scales = {
				bodyType = desc.BodyTypeScale,
				head = desc.HeadScale,
				height = desc.HeightScale,
				proportion = desc.ProportionScale,
				depth = desc.DepthScale,
				width = desc.WidthScale,
			},
			bodyColors = {
				headColorId = colorId("HeadColor"),
				torsoColorId = colorId("TorsoColor"),
				leftArmColorId = colorId("LeftArmColor"),
				rightArmColorId = colorId("RightArmColor"),
				leftLegColorId = colorId("LeftLegColor"),
				rightLegColorId = colorId("RightLegColor"),
			},
			assets = assets,
		}
	end)
	-- Avatar rules are checked as Roblox describes, but what they control (body
	-- scales, animation packs, collision, accessory and clothing limits) is not
	-- simulated, as avatar assets never load.
	local RULE_CATEGORIES = {
		AvatarBodyRules = true,
		AvatarAnimationRules = true,
		AvatarCollisionRules = true,
		AvatarAccessoryRules = true,
		AvatarClothingRules = true,
	}
	local function checkRules(rules, level)
		local problems = {}
		local function problem(text)
			table.insert(problems, text)
		end
		if typeof(rules) == "Instance" and rules:IsA("AvatarRules") then
			local seen = {}
			for _, child in rules:GetChildren() do
				if not RULE_CATEGORIES[child.ClassName] then
					problem(`{child.ClassName} {child.Name} is not an avatar rules category`)
				elseif seen[child.ClassName] then
					problem(`AvatarRules has more than one {child.ClassName}`)
				elseif child:GetChildren()[1] then
					problem(`{child.ClassName} cannot have children`)
				end
				seen[child.ClassName] = true
			end
			if not rules:GetChildren()[1] then
				problem("AvatarRules has no rules category")
			end
		elseif type(rules) == "table" then
			local plain = Instance.new("Folder")
			for key, root in rules do
				if key ~= "AvatarRules" then
					problem(`{tostring(key)} is not AvatarRules`)
				elseif type(root) ~= "table" then
					problem("AvatarRules must be a table")
				else
					if next(root) == nil then
						problem("AvatarRules has no rules category")
					end
					for class, props in root do
						if not RULE_CATEGORIES[class] then
							problem(`{tostring(class)} is not an avatar rules category`)
							continue
						elseif type(props) ~= "table" then
							problem(`{class} must be a table of properties`)
							continue
						end
						local obj = Instance.new(class)
						for key, value in props do
							local ok, current = pcall(function()
								return obj[key]
							end)
							if
								type(key) ~= "string"
								or not ok
								or type(current) == "function"
								or pcall(function()
									return plain[key]
								end)
							then
								problem(`{tostring(key)} is not a property of {class}`)
								continue
							end
							if typeof(current) == "EnumItem" and typeof(value) ~= "EnumItem" then
								local found, item = pcall(function()
									return if type(value) == "number"
										then current.EnumType:FromValue(value)
										else current.EnumType[value]
								end)
								value = if found and item then item else value
							end
							if not pcall(function()
								obj[key] = value
							end) then
								problem(`{tostring(value)} is not a valid {class}.{key}`)
							end
						end
					end
				end
			end
			if next(rules) == nil then
				problem("AvatarRules is missing")
			end
		else
			problem(`expected an AvatarRules instance or table, got {typeof(rules)}`)
		end
		if problems[1] then
			error("Invalid avatar rules: " .. table.concat(problems, "; "), level + 1)
		end
	end
	method("Humanoid", "ApplyAvatarRulesAsync", function(h, rules)
		if rules ~= nil then
			checkRules(rules, 2)
		end
		if host.original(h) then
			error("ApplyAvatarRulesAsync can only be called from a client on a Humanoid that client created", 2)
		end
		local model = h.Parent
		if h.RigType == Enum.HumanoidRigType.R15 and not (model and model:FindFirstChild("HumanoidRootPart")) then
			error("ApplyAvatarRulesAsync requires an R15 character with a HumanoidRootPart", 2)
		end
		env.task.wait()
		host.applyAvatarRules(h, rules)
	end)
	-- Tween state by Tween instance.
	local tweens = setmetatable({}, { __mode = "k" })
	host.tweenStates = tweens
	host.floorless = {
		[Enum.HumanoidStateType.PlatformStanding] = true,
		[Enum.HumanoidStateType.Seated] = true,
		[Enum.HumanoidStateType.Physics] = true,
		[Enum.HumanoidStateType.Ragdoll] = true,
		[Enum.HumanoidStateType.FallingDown] = true,
		[Enum.HumanoidStateType.GettingUp] = true,
		[Enum.HumanoidStateType.Dead] = true,
	}
	-- What an instance has for a property. The library raises for one it has nothing for,
	-- which takes long.
	function host.storedValue(o, k)
		local v = host.quick(o, k)
		if v ~= host.slowRead then
			return true, v
		elseif host.isStored(o, k) and not host.isDestroyed(o) then
			return false
		end
		return pcall(get, o, k)
	end
	readExtra = function(o, k)
		if k == "MaxExtents" and o.ClassName == "Terrain" then
			return Region3int16.new(Vector3int16.new(-32000, -32000, -32000), Vector3int16.new(32000, 32000, 32000))
		end
		if k == "SizeInCells" and o.ClassName == "TerrainRegion" then
			local copied = host.terrainRegions[o]
			return if copied then copied.size else Vector3.one
		end
		local tween = tweens[o]
		if tween and (k == "PlaybackState" or k == "Instance" or k == "TweenInfo") then
			return if k == "PlaybackState" then tween.state elseif k == "Instance" then tween.obj else tween.info
		elseif not tween and (k == "PlaybackState" or k == "TweenInfo") and o.ClassName == "Tween" then
			return if k == "PlaybackState" then Enum.PlaybackState.Begin else env.TweenInfo.new()
		end
		-- A client's copy of a part reads the server's velocity, unless the client set
		-- its own, as a client that simulates an assembly does.
		if k == "AssemblyLinearVelocity" and isPart(o) then
			-- An anchored part is the root of its assembly, whatever joins it.
			if not o.Anchored and host.ungrouped() then
				assembly(o)
			end
			local v = vel[o]
			if v then
				return v
			end
			local original = host.original and host.original(o)
			if original then
				return vel[original] or get(original, "Velocity")
			end
			return get(o, "Velocity")
		end
		if (k == "Health" or k == "Jump" or k == "WalkSpeed" or k == "JumpPower") and o.ClassName == "Humanoid" then
			local ok, v = host.storedValue(o, k)
			if ok then
				return v
			end
			return if k == "Health" then 100 elseif k == "Jump" then false elseif k == "WalkSpeed" then 16 else 50
		end
		if k == "Sit" and o.ClassName == "Humanoid" then
			local ok, v = host.storedValue(o, k)
			return ok and v or false
		end
		if
			(k == "MoveDirection" or k == "FloorMaterial")
			and o.ClassName == "Humanoid"
			and not rigs[o]
			and host.original
		then
			local original = host.original(o)
			if original then
				return original[k]
			end
		end
		if k == "MoveDirection" and rigs[o] then
			-- What Move was given. MoveTo leaves it at zero.
			return rigs[o].move or zero
		end
		if k == "FloorMaterial" and rigs[o] then
			-- One that does not hold itself up senses no floor.
			return if host.floorless[rigs[o].state] then Enum.Material.Air else host.floorOf(o, rigs[o])
		end
		-- RootPart is the character's HumanoidRootPart, on every copy of it, or the torso
		-- when there is none.
		if k == "RootPart" and o.ClassName == "Humanoid" then
			local model = o.Parent
			for _, name in { "HumanoidRootPart", if o.RigType == Enum.HumanoidRigType.R15 then "UpperTorso" else "Torso" } do
				local root = model and model:FindFirstChild(name)
				if root and root:IsA("BasePart") then
					return root
				end
			end
			return host.derivedNil
		end
	end
	writeExtra = function(o, k, v)
		if k == "AssemblyLinearVelocity" and isPart(o) then
			local original = host.copies[o] and not host.replicating and host.carries(o)
			if original then
				vel[o] = nil
				original.AssemblyLinearVelocity = v
			else
				for _, q in host.assemblyParts(o) do
					vel[q] = v
				end
				vel[o] = v
			end
			return true
		end
		if k == "Health" and o.ClassName == "Humanoid" then
			local ok, old = pcall(get, o, k)
			if not ok then
				old = 100
			end
			-- TakeDamage can take it past either end; a dead humanoid's returns to 0.
			if not host.unclamped then
				v = math.clamp(v, 0, o.MaxHealth)
			end
			set(o, k, v)
			if host.replicate then
				host.replicate(o, k)
			end
			-- A client can kill its own character, but not otherwise change its health.
			if v == 0 and old ~= 0 and host.copies[o] and not host.replicating then
				local driven = host.drives(o)
				if driven and driven ~= o then
					driven.Health = 0
				end
			end
			if old ~= o.Health then
				host.announce(o, k, o.Health, old)
				send(o, "HealthChanged", o.Health)
			end
			if old > 0 and v <= 0 and not rigs[host.copies[o] and host.original(o) or o] then
				o.Died:fire()
			end
			return true
		end
	end
	-- Helpers for derived properties, shared by the property items below.
	local derivedProps = {}
	do
		-- Properties the instance model lists without a value: derived[key] is a list of
		-- {class, read, write}. read(o) returns the value. write(o, v) checks a write and
		-- returns true once it has applied it; otherwise the value is stored as usual.
		-- A key with no write for the class is read-only.
		local derived = {}
		local function derive(class, keys)
			for key, entry in keys do
				derived[key] = derived[key] or { list = {}, of = {} }
				table.insert(derived[key].list, { class = class, read = entry[1], write = entry[2] })
				derived[key].of, extraKeys[key] = {}, true
				table.clear(host.routes)
			end
		end
		local function entryFor(o, k)
			local all = derived[k]
			if not all then
				return nil
			end
			-- What each class has under the key, once asked for.
			local class = host.classOf(o)
			local found = all.of[class]
			if found == nil then
				found = false
				for _, entry in all.list do
					if o:IsA(entry.class) then
						found = entry
						break
					end
				end
				all.of[class] = found
			end
			return found or nil
		end
		host.entryFor = entryFor
		local function expect(k, kind, v)
			if typeof(v) ~= kind then
				local shown = if kind == "boolean" then "bool" else kind
				error(`Unable to assign property {k}. {shown} expected, got {typeof(v)}`, 0)
			end
			return v
		end
		local baseRead, baseWrite = readExtra, writeExtra
		readExtra = function(o, k)
			local entry = entryFor(o, k)
			if entry then
				return entry.read(o)
			end
			return baseRead(o, k)
		end
		writeExtra = function(o, k, v)
			local entry = entryFor(o, k)
			if not entry then
				return baseWrite(o, k, v)
			end
			if not entry.write then
				error(`Unable to assign property {k}. Property is read only`, 3)
			end
			local ok, result = pcall(entry.write, o, v)
			if not ok then
				error(result, 3)
			end
			return result == true
		end
		-- Orientation and Rotation are the CFrame's angles in degrees, rounded to a
		-- thousandth as Roblox rounds them, in Y, X, Z order for Orientation and X, Y, Z
		-- for Rotation.
		local function degrees(cf, order)
			local function round(d)
				d = math.round(d * 1000) / 1000
				-- No negative zero, and a half turn is positive.
				return if d == -180 then 180 else d + 0
			end
			local v = host.math.degrees(cf, order)
			return Vector3.new(round(v.X), round(v.Y), round(v.Z))
		end
		local function stored(key, default)
			return function(o)
				local ok, v = pcall(get, o, key)
				return if ok then v else default
			end
		end
		local function rotated(key, order)
			return function(p, v)
				v = expect(key, "Vector3", v)
				local cf = host.math.stored("part", host.math.oriented(p.CFrame.Position, v, order))
				if not host.weldWrite(p, cf, true) then
					host.place(p, cf)
				end
				return true
			end
		end
		local function shapeOf(p)
			if p.ClassName == "WedgePart" then
				return Enum.PartType.Wedge
			elseif p.ClassName == "CornerWedgePart" then
				return Enum.PartType.CornerWedge
			elseif p:IsA("Part") then
				return p.Shape
			end
			return nil
		end
		-- A wedge is a triangular prism and a corner wedge a pyramid with its apex at the
		-- top right back corner. Solids know their own center, and other shapes balance
		-- at theirs.
		local function centerOfMass(p)
			local s, shapeType = p.Size, shapeOf(p)
			local id = host.solidOf(p)
			if id then
				local own, _, _, center = host.solidInfo(id)
				return center * s / own
			end
			if shapeType == Enum.PartType.Wedge then
				local sixth = Vector3.one * (1 / 6)
				return Vector3.new(0, -s.Y, s.Z) * sixth
			elseif shapeType == Enum.PartType.CornerWedge then
				return Vector3.new(s.X / 8, -s.Y / 4, -s.Z / 8)
			elseif
				shapeType == nil
				and p.ClassName ~= "TrussPart"
				and not p:IsA("FormFactorPart")
				and not (p.ClassName == "MeshPart" and host.isDefaultHead(p))
			then
				host.limit("estimatedMass")
			end
			return zero
		end
		host.centerOfMass = centerOfMass
		-- A part's density times its volume: exact for unions, whose balls and
		-- cylinders are faceted, as in Studio.
		-- `quiet` reports no estimate.
		local PLAIN = { Part = true, WedgePart = true, CornerWedgePart = true, TrussPart = true }
		local weighed = host.byObject()
		host.watchChanges(function(o)
			if weighed[o] then
				host.keep(weighed, o, nil)
			end
		end, { Shape = true, Material = true, CustomPhysicalProperties = true })
		local massOf
		function host.ownMass(p, quiet)
			if not PLAIN[host.classOf(p)] then
				return massOf(p, quiet)
			end
			local size, last = get(p, "Size"), weighed[p]
			if not last or last.size ~= size then
				last = { size = size, mass = massOf(p, quiet) }
				host.keep(weighed, p, last)
			end
			return last.mass
		end
		function massOf(p, quiet)
			-- No side counts as thinner than 0.05 studs.
			local s, shapeType = p.Size:Max(Vector3.one * 0.05), shapeOf(p)
			local volume = s.X * s.Y * s.Z
			local id = host.solidOf(p)
			if id then
				local own, made = host.solidInfo(id)
				volume *= made / (own.X * own.Y * own.Z)
			elseif shapeType == Enum.PartType.Ball then
				volume = math.pi / 6 * math.min(s.X, s.Y, s.Z) ^ 3
			elseif shapeType == Enum.PartType.Cylinder then
				volume = math.pi / 4 * math.min(s.Y, s.Z) ^ 2 * s.X
			elseif shapeType == Enum.PartType.Wedge then
				volume /= 2
			elseif p.ClassName == "MeshPart" and host.isDefaultHead(p) then
				-- The default head is round.
				volume *= 0.694426
			elseif shapeType == Enum.PartType.CornerWedge then
				volume /= 3
			elseif shapeType == nil and not quiet and p.ClassName ~= "TrussPart" and not p:IsA("FormFactorPart") then
				host.limit("estimatedMass")
			end
			-- A 32-bit number, as every number of a part is.
			return Vector3.new(volume * p.CurrentPhysicalProperties.Density).X
		end
		local FACES = {
			{ "X", Enum.NormalId.Right, Enum.NormalId.Left },
			{ "Y", Enum.NormalId.Top, Enum.NormalId.Bottom },
			{ "Z", Enum.NormalId.Back, Enum.NormalId.Front },
		}
		-- What each material has.
		local usual = {}
		derive("BasePart", {
			-- The root of the part's assembly, or nil outside the Workspace.
			AssemblyRootPart = {
				function(p)
					return if p:FindFirstAncestorOfClass("Workspace") then host.assembly(p) else nil
				end,
			},
			Orientation = {
				function(p)
					return degrees(p.CFrame, "YXZ")
				end,
				rotated("Orientation", "YXZ"),
			},
			Rotation = {
				function(p)
					return degrees(p.CFrame, "XYZ")
				end,
				rotated("Rotation", "XYZ"),
			},
			ExtentsCFrame = {
				function(p)
					return (host.boxOf(p))
				end,
			},
			-- A cylinder's round faces span its smaller cross dimension and a ball its
			-- smallest dimension.
			ExtentsSize = {
				function(p)
					local s, shapeType = p.Size, shapeOf(p)
					if shapeType == Enum.PartType.Cylinder then
						local r = math.min(s.Y, s.Z)
						return Vector3.new(s.X, r, r)
					elseif shapeType == Enum.PartType.Ball then
						return Vector3.one * math.min(s.X, s.Y, s.Z)
					elseif p.ClassName == "MeshPart" then
						return (select(2, host.boxOf(p)))
					end
					return s
				end,
			},
			CenterOfMass = { centerOfMass },
			Mass = {
				function(p)
					-- A massless part weighs something only where it is the root.
					if p.Massless and not p.Anchored and p:FindFirstAncestorOfClass("DataModel") and assembly(p) ~= p then
						return 0
					end
					return host.setMass(p) or host.ownMass(p)
				end,
			},
			CurrentPhysicalProperties = {
				function(p)
					local own = p.CustomPhysicalProperties
					if own then
						return own
					end
					local material = p.Material
					local v = usual[material]
					if not v then
						v = PhysicalProperties.new(material)
						usual[material] = v
					end
					return v
				end,
			},
			LocalTransparencyModifier = {
				stored("LocalTransparencyModifier", 0),
				function(_, v)
					expect("LocalTransparencyModifier", "number", v)
				end,
			},
			-- Physics runs every frame and nothing arrives late, so no part waits on an update.
			ReceiveAge = {
				function()
					return 0
				end,
			},
			ResizeIncrement = {
				function(p)
					return if p.ClassName == "TrussPart" then 2 else 1
				end,
			},
			-- A truss resizes only along its axes that are not 2 studs long.
			ResizeableFaces = {
				function(p)
					local list = {}
					for _, axis in FACES do
						if p.ClassName ~= "TrussPart" or p.Size[axis[1]] ~= 2 then
							table.insert(list, axis[2])
							table.insert(list, axis[3])
						end
					end
					if #list == 0 then
						return Faces.new(Enum.NormalId.Right, Enum.NormalId.Top, Enum.NormalId.Back, Enum.NormalId.Left, Enum.NormalId.Bottom, Enum.NormalId.Front)
					end
					return Faces.new(table.unpack(list))
				end,
			},
		})
		for _, class in { "Explosion", "Decal" } do
			derive(class, {
				LocalTransparencyModifier = {
					stored("LocalTransparencyModifier", 0),
					function(_, v)
						expect("LocalTransparencyModifier", "number", v)
					end,
				},
			})
		end
		-- A Motor6D's Transform starts as the identity, as in Roblox.
		derive("Motor6D", {
			Transform = {
				stored("Transform", CFrame.identity),
				function(_, v)
					expect("Transform", "CFrame", v)
				end,
			},
		})
		derive("Model", {
			WorldPivot = {
				function(m)
					return pivot(m, true)
				end,
				function(_, v)
					expect("WorldPivot", "CFrame", v)
				end,
			},
		})
		-- DistributedGameTime counts, on the virtual clock, the server's time since it
		-- started and a client's since it connected. A script that writes it counts on
		-- from the value written, which Roblox does not document.
		host.connectedAt = {}
		local gameTimes = {}
		local function gameTime(ws)
			local start = host.connectedAt[ws.Parent] or 0
			return host.clock() - start
		end
		derive("Workspace", {
			DistributedGameTime = {
				function(ws)
					return gameTime(ws) + (gameTimes[ws] or 0)
				end,
				function(ws, v)
					expect("DistributedGameTime", "number", v)
					gameTimes[ws] = v - gameTime(ws)
					return true
				end,
			},
		})
		-- A Path's Status, read-only, from its state.
		derive("Path", {
			Status = {
				function(path)
					local st = host.paths[path]
					return if st then st.status else Enum.PathStatus.NoPath
				end,
			},
		})
		derivedProps.derive, derivedProps.expect, derivedProps.stored = derive, expect, stored
		host.derive = derive
		derivedProps.degrees = degrees
		host.derivedProps = derivedProps
	end
	do
		local derive, expect, stored = derivedProps.derive, derivedProps.expect, derivedProps.stored
		derive("WeldConstraint", { Active = { host.jointActive } })
		-- A constraint is active while it is enabled and it and both its attachments'
		-- parts are in the same WorldRoot. The current readings measure the attachments'
		-- world frames: a hinge's angle turns Attachment1's Y axis from Attachment0's about
		-- Attachment0's X axis, in degrees, and a slider's position runs along that X axis.
		-- Movers that act on one part need Attachment1 only to express their values in it,
		-- or to follow it in a TwoAttachment mode.
		local SINGLE = { VectorForce = true, Torque = true, LinearVelocity = true, AngularVelocity = true }
		local function needsSecond(c)
			if SINGLE[c.ClassName] then
				return c.RelativeTo == Enum.ActuatorRelativeTo.Attachment1
			elseif c.ClassName == "AlignPosition" then
				return c.Mode == Enum.PositionAlignmentMode.TwoAttachment
			elseif c.ClassName == "AlignOrientation" then
				return c.Mode == Enum.OrientationAlignmentMode.TwoAttachment
			end
			return true
		end
		-- An attachment inside attachments or bones belongs to the part holding them.
		function host.attachmentPart(a)
			local p = a and a.Parent
			while p and p:IsA("Attachment") do
				p = p.Parent
			end
			return if p and isPart(p) then p else nil
		end
		-- An attachment's frame on its part, from the offsets themselves: dividing the
		-- part's frame back out of the world one would add its rounding every frame.
		function host.attachmentFrame(a)
			local cf, p = a.CFrame, a.Parent
			while p and p:IsA("Attachment") do
				cf, p = p.CFrame * cf, p.Parent
			end
			return cf
		end
		local function attached(c)
			local root = rootOf(c)
			if not (c.Enabled and root) then
				return false
			end
			local function on(a)
				local p = host.attachmentPart(a)
				return p ~= nil and rootOf(p) == root
			end
			return on(c.Attachment0) and (not needsSecond(c) or on(c.Attachment1))
		end
		host.constraintActive = attached
		-- One that ties an assembly to itself has nothing to do, except to animate it.
		local function active(c)
			if not attached(c) then
				return false
			end
			local a, b = host.attachmentPart(c.Attachment0), host.attachmentPart(c.Attachment1)
			return not (a and b) or c.ClassName == "AnimationConstraint" or c.ClassName == "RigidConstraint" or (assembly(a)) ~= (assembly(b))
		end
		local function frames(c)
			local a, b = c.Attachment0, c.Attachment1
			if not (a and b and a.Parent and b.Parent) then
				return nil
			end
			return a.WorldCFrame, b.WorldCFrame
		end
		local function apart(c)
			local f0, f1 = frames(c)
			return if f0 then (f1.Position - f0.Position).Magnitude else 0
		end
		function host.hingeAngle(c)
			local f0, f1 = frames(c)
			if not f0 then
				return 0
			end
			local y0, y1 = f0.UpVector, f1.UpVector
			return math.atan2(f0.RightVector:Dot(y0:Cross(y1)), y0:Dot(y1))
		end
		function host.sliderPosition(c)
			local f0, f1 = frames(c)
			return if f0 then f0.RightVector:Dot(f1.Position - f0.Position) else 0
		end
		derive("Constraint", { Active = { active } })
		-- The instance model lists MaxFrictionTorque without Roblox's default of 0.
		derive("BallSocketConstraint", {
			MaxFrictionTorque = {
				stored("MaxFrictionTorque", 0),
				function(_, v)
					expect("MaxFrictionTorque", "number", v)
				end,
			},
		})
		derive("HingeConstraint", {
			CurrentAngle = {
				function(c)
					return math.deg(host.hingeAngle(c))
				end,
			},
		})
		derive("SlidingBallConstraint", { CurrentPosition = { host.sliderPosition } })
		-- The angle between the two attachments' secondary axes.
		derive("TorsionSpringConstraint", {
			CurrentAngle = {
				function(c)
					local f0, f1 = frames(c)
					if not f0 then
						return 0
					end
					return math.deg(math.acos(math.clamp(f0.UpVector:Dot(f1.UpVector), -1, 1)))
				end,
			},
		})
		derive("CylindricalConstraint", {
			CurrentAngle = {
				function(c)
					return math.deg(host.cylinderAngle(c))
				end,
			},
			WorldRotationAxis = {
				function(c)
					local a = c.Attachment0
					local axis = host.cylinderTilt(c).RightVector
					return if a and a.Parent then a.WorldCFrame:VectorToWorldSpace(axis) else axis
				end,
			},
		})
		derive("RopeConstraint", { CurrentDistance = { apart } })
		derive("RodConstraint", { CurrentDistance = { apart } })
		derive("SpringConstraint", { CurrentLength = { apart } })
		-- Every animator counts as evaluated each frame, so none is throttled.
		derive("Animator", {
			EvaluationThrottled = {
				function()
					return false
				end,
			},
		})
	end
	-- An attachment's world frame is its CFrame in the frame of its parent part, or of
	-- a parent attachment or bone, and is the CFrame itself with no such parent.
	-- Orientations are in degrees, unrounded. Axis is the X axis and SecondaryAxis the
	-- Y axis; setting one keeps the other perpendicular, and a zero axis is ignored.
	do
		local derive, expect, degrees = derivedProps.derive, derivedProps.expect, derivedProps.degrees
		local function parentFrame(a)
			local parent = a.Parent
			if parent and parent:IsA("Bone") then
				return parent.TransformedWorldCFrame
			elseif parent and parent:IsA("Attachment") then
				return parent.WorldCFrame
			elseif parent and parent:IsA("BasePart") then
				return parent.CFrame
			end
			return CFrame.identity
		end
		local function angles(cf)
			return host.math.degrees(cf, "YXZ")
		end
		local function place(a, cf, names)
			if names then
				host.assign(a, "CFrame", cf, names)
			else
				a.CFrame = cf
			end
			return true
		end
		-- An axis reports all it could move, and a world orientation sets both axes.
		local SECOND = { "SecondaryAxis", "WorldSecondaryAxis", "Orientation", "WorldOrientation", "CFrame", "WorldCFrame" }
		local FIRST = { "Axis", "WorldAxis", table.unpack(SECOND) }
		local BOTH = table.move(SECOND, 1, #SECOND, #FIRST + 1, table.clone(FIRST))
		-- The other axis, projected off the new one; when they are parallel, the spare
		-- axis stands in.
		local function frame(position, axis, other, spare)
			if axis:Cross(other).Magnitude < 1e-6 then
				other = spare
			end
			return host.math.square(axis, other)
		end
		local function setAxis(a, v)
			if v.Magnitude == 0 then
				return true
			end
			local cf, x = a.CFrame, v.Unit
			local y = frame(cf.Position, x, cf.UpVector, -cf.RightVector)
			return place(a, CFrame.fromMatrix(cf.Position, x, y), FIRST)
		end
		local function setSecondary(a, v)
			if v.Magnitude == 0 then
				return true
			end
			local cf = a.CFrame
			local x = cf.RightVector
			local y = frame(cf.Position, x, v, cf.UpVector)
			return place(a, CFrame.fromMatrix(cf.Position, x, y), SECOND)
		end
		local function world(a)
			return parentFrame(a) * a.CFrame
		end
		derive("Attachment", {
			Position = {
				function(a)
					return a.CFrame.Position
				end,
				function(a, v)
					return place(a, CFrame.new(expect("Position", "Vector3", v)) * a.CFrame.Rotation)
				end,
			},
			Orientation = {
				function(a)
					return angles(a.CFrame)
				end,
				function(a, v)
					v = expect("Orientation", "Vector3", v)
					return place(a, host.math.oriented(a.CFrame.Position, v, "YXZ"))
				end,
			},
			Axis = {
				function(a)
					return a.CFrame.RightVector
				end,
				function(a, v)
					return setAxis(a, expect("Axis", "Vector3", v))
				end,
			},
			SecondaryAxis = {
				function(a)
					return a.CFrame.UpVector
				end,
				function(a, v)
					return setSecondary(a, expect("SecondaryAxis", "Vector3", v))
				end,
			},
			WorldCFrame = {
				world,
				function(a, v)
					return place(a, parentFrame(a):ToObjectSpace(expect("WorldCFrame", "CFrame", v)))
				end,
			},
			WorldPosition = {
				function(a)
					return world(a).Position
				end,
				function(a, v)
					v = parentFrame(a):PointToObjectSpace(expect("WorldPosition", "Vector3", v))
					return place(a, CFrame.new(v) * a.CFrame.Rotation)
				end,
			},
			WorldOrientation = {
				function(a)
					return angles(world(a))
				end,
				function(a, v)
					v = expect("WorldOrientation", "Vector3", v)
					local r = host.math.oriented(Vector3.zero, v, "YXZ")
					return place(a, CFrame.new(a.CFrame.Position) * parentFrame(a).Rotation:ToObjectSpace(r), BOTH)
				end,
			},
			WorldAxis = {
				function(a)
					return world(a).RightVector
				end,
				function(a, v)
					return setAxis(a, parentFrame(a):VectorToObjectSpace(expect("WorldAxis", "Vector3", v)))
				end,
			},
			WorldSecondaryAxis = {
				function(a)
					return world(a).UpVector
				end,
				function(a, v)
					return setSecondary(a, parentFrame(a):VectorToObjectSpace(expect("WorldSecondaryAxis", "Vector3", v)))
				end,
			},
		})
		-- A Bone's Transform is its animated offset from its CFrame. It starts as the
		-- identity, and writes fire no change signals and do not replicate, as in Studio.
		-- Children of a bone, and its TransformedWorldCFrame, follow the transformed
		-- frame; its own world properties do not.
		local stored = derivedProps.stored
		derive("Bone", {
			Transform = {
				stored("Transform", CFrame.identity),
				function(b, v)
					if typeof(v) ~= "CFrame" then
						error(`Unable to assign property Transform. CoordinateFrame expected, got {typeof(v)}`, 0)
					end
					set(b, "Transform", v)
					return true
				end,
			},
			TransformedCFrame = {
				function(b)
					return b.CFrame * b.Transform
				end,
			},
			TransformedWorldCFrame = {
				function(b)
					return world(b) * b.Transform
				end,
			},
		})
	end
	-- Humanoid properties stored as written. UsesAvatarCollider stays false: no avatar
	-- collider is ever created.
	do
		local derive, expect, stored = derivedProps.derive, derivedProps.expect, derivedProps.stored
		local function kind(key, typeName, default)
			return {
				stored(key, default),
				function(_, v)
					expect(key, typeName, v)
				end,
			}
		end
		derive("Humanoid", {
			PlatformStand = kind("PlatformStand", "boolean", false),
			WalkToPoint = kind("WalkToPoint", "Vector3", zero),
			TargetPoint = kind("TargetPoint", "Vector3", zero),
			CameraOffset = kind("CameraOffset", "Vector3", zero),
			UsesAvatarCollider = {
				function()
					return false
				end,
			},
		})
	end
	-- Tool grip vectors are Grip's position and axes: GripRight its X axis, GripUp its
	-- Y axis and GripForward its look vector. Setting an axis normalizes it and turns
	-- the grip about it, keeping the old up axis (the old right axis for GripUp)
	-- perpendicular, as Roblox does. A zero vector counts as the X axis.
	do
		local derive, expect = derivedProps.derive, derivedProps.expect
		-- The frame with one axis along v, or along X when v has no length.
		function host.turnAxis(grip, key, v)
			v = if v.Magnitude > 0 then v.Unit else Vector3.xAxis
			local at = grip.Position
			local function off(other, spare)
				local projected = other - other:Dot(v) * v
				if projected.Magnitude < 1e-6 then
					projected = spare - spare:Dot(v) * v
				end
				return projected.Unit
			end
			if key == "Right" then
				local up = off(grip.UpVector, grip.LookVector)
				return CFrame.fromMatrix(at, v, up, v:Cross(up))
			elseif key == "Up" then
				local right = off(grip.RightVector, grip.LookVector)
				return CFrame.fromMatrix(at, right, v, right:Cross(v))
			end
			local up = off(grip.UpVector, grip.RightVector)
			return CFrame.fromMatrix(at, up:Cross(-v), up, -v)
		end
		local function axis(name, read)
			local key = "Grip" .. name
			return {
				function(tool)
					return read(tool.Grip)
				end,
				function(tool, v)
					tool.Grip = host.turnAxis(tool.Grip, name, expect(key, "Vector3", v))
					return true
				end,
			}
		end
		derive("Tool", {
			GripPos = {
				function(tool)
					return tool.Grip.Position
				end,
				function(tool, v)
					tool.Grip = CFrame.new(expect("GripPos", "Vector3", v)) * tool.Grip.Rotation
					return true
				end,
			},
			GripRight = axis("Right", function(grip)
				return grip.RightVector
			end),
			GripUp = axis("Up", function(grip)
				return grip.UpVector
			end),
			GripForward = axis("Forward", function(grip)
				return grip.LookVector
			end),
		})
	end
	-- TweenInfo is a read-only value compared by its fields. Its easing arguments take
	-- enum items or their numbers, and only an argument left out has a default.
	local INFO = { "Time", "EasingStyle", "EasingDirection", "RepeatCount", "Reverses", "DelayTime" }
	local isInfo = {}
	for _, key in INFO do
		isInfo[key] = true
	end
	local makeInfo, getInfo = host.datatype("TweenInfo", {
		index = function() end,
		eq = function(a, b)
			for _, key in INFO do
				if a[key] ~= b[key] then
					return false
				end
			end
			return true
		end,
		tostring = function(i)
			return `Time:{string.format("%g", i.Time)} DelayTime:{string.format("%g", i.DelayTime)} RepeatCount:{i.RepeatCount} Reverses:{if i.Reverses then "True" else "False"} EasingDirection:{i.EasingDirection.Name} EasingStyle:{i.EasingStyle.Name}`
		end,
	})
	local function infoArg(value, n, kind, default, given)
		if type(value) == "number" and typeof(kind) == "Enum" then
			value = kind:FromValue(value)
		end
		if n > given then
			return default
		elseif kind == "number" or kind == "boolean" then
			if type(value) == kind then
				return value
			elseif n == 1 then
				error("TweenInfo.new first argument expects a number for time.", 0)
			end
			error(`invalid argument #{n} to 'new' ({kind} expected, got {typeof(value)})`, 3)
		elseif typeof(value) == "EnumItem" and value.EnumType == kind then
			return value
		end
		local name = string.gsub(tostring(kind), "^Enum%.", "")
		error(`TweenInfo.new {if n == 2 then "second" else "third"} argument expects Enum.{name} input`, 0)
	end
	local sampleInfo = makeInfo({})
	host.wrapIndex(sampleInfo, function()
		return function(value, key)
			if type(key) ~= "string" and type(key) ~= "number" then
				error(`invalid argument #2 (string expected, got {host.typeName(key)})`, 2)
			elseif not isInfo[key] then
				error(`'{key}' is not a valid member of TweenInfo`, 0)
			end
			return getInfo(value)[key]
		end
	end)
	host.wrapIndex(sampleInfo, function()
		return function(_, key)
			if type(key) ~= "string" and type(key) ~= "number" then
				error(`invalid argument #2 (string expected, got {host.typeName(key)})`, 2)
			end
			error(
				if isInfo[key]
					then `{key} member of TweenInfo is read-only and cannot be assigned to`
					else `{tostring(key)} is not a valid member of TweenInfo`,
				0
			)
		end
	end, "__newindex")
	env.TweenInfo = table.freeze({
		new = function(...)
			local n = select("#", ...)
			local t, style, direction, repeatCount, reverses, delay = ...
			local length = infoArg(t, 1, "number", 1, n)
			local kind = infoArg(style, 2, Enum.EasingStyle, Enum.EasingStyle.Quad, n)
			if kind.Name == "Spring" or kind.Name == "Bezier" then
				error("TweenInfo.new does not support Enum.EasingStyle.Spring or Enum.EasingStyle.Bezier", 0)
			end
			return makeInfo({
				Time = length,
				EasingStyle = kind,
				EasingDirection = infoArg(direction, 3, Enum.EasingDirection, Enum.EasingDirection.Out, n),
				RepeatCount = infoArg(repeatCount, 4, "number", 0, n) // 1,
				Reverses = infoArg(reverses, 5, "boolean", false, n),
				DelayTime = infoArg(delay, 6, "number", 0, n),
			})
		end,
	})
	-- Bounce and Elastic are defined by their Out forms, which match Roblox's
	-- TweenService:GetValue: Penner's bounce, and a spring that decays by 2^(-10t)
	-- over three and a quarter swings.
	local function bounceOut(t)
		if t < 1 / 2.75 then
			return 7.5625 * t * t
		elseif t < 2 / 2.75 then
			t -= 1.5 / 2.75
			return 7.5625 * t * t + 0.75
		elseif t < 2.5 / 2.75 then
			t -= 2.25 / 2.75
			return 7.5625 * t * t + 0.9375
		end
		t -= 2.625 / 2.75
		return 7.5625 * t * t + 0.984375
	end
	local function elasticOut(t)
		if t == 0 or t == 1 then
			return t
		end
		return 1 + 2 ^ (-10 * t) * math.sin((6.5 * t - 0.5) * math.pi)
	end
	local function ease(t, style)
		if style == Enum.EasingStyle.Sine then
			return 1 - math.cos(t * math.pi / 2)
		end
		if style == Enum.EasingStyle.Cubic then
			return t ^ 3
		end
		if style == Enum.EasingStyle.Quart then
			return t ^ 4
		end
		if style == Enum.EasingStyle.Quint then
			return t ^ 5
		end
		if style == Enum.EasingStyle.Circular then
			return 1 - math.sqrt(1 - t * t)
		end
		if style == Enum.EasingStyle.Exponential then
			return if t == 0 then 0 else 2 ^ (10 * t - 10)
		end
		if style == Enum.EasingStyle.Back then
			return t * t * (2.70158 * t - 1.70158)
		end
		if style == Enum.EasingStyle.Quad then
			return t * t
		end
		if style == Enum.EasingStyle.Linear then
			return t
		end
		if style == Enum.EasingStyle.Bounce then
			return 1 - bounceOut(1 - t)
		end
		if style == Enum.EasingStyle.Elastic then
			return 1 - elasticOut(1 - t)
		end
		error("Unsupported easing style " .. tostring(style))
	end
	local function eased(t, style, direction)
		if direction == Enum.EasingDirection.In then
			return ease(t, style)
		elseif direction == Enum.EasingDirection.Out then
			return 1 - ease(1 - t, style)
		end
		return if t < 0.5 then 0.5 * ease(t * 2, style) else 1 - 0.5 * ease(2 - 2 * t, style)
	end
	host.eased = eased
	method("TweenService", "GetValue", function(_, alpha, style, direction)
		if typeof(style) == "EnumItem" and (style.Name == "Bezier" or style.Name == "Spring") then
			error("TweenService:GetValue does not support Enum.EasingStyle.Spring or Enum.EasingStyle.Bezier", 0)
		end
		if type(alpha) ~= "number" then
			error(`invalid argument #1 to 'GetValue' (number expected, got {typeof(alpha)})`, 2)
		end
		return eased(math.clamp(alpha, 0, 1), style, direction)
	end)
	-- SmoothDamp is Unity's critically damped spring approximation, which Roblox uses.
	-- A CFrame damps its position, and its rotation as the world-space rotation vector
	-- from current to target; the velocity CFrame holds the linear velocity in its
	-- position and the angular velocity in its first matrix row, keeping the rest.
	local SMOOTHED = { number = "float", Vector2 = "Vector2", Vector3 = "Vector3", CFrame = "CFrame" }
	local function spring(current, target, velocity, smoothTime, maxSpeed, dt)
		local scalar = type(current) == "number"
		local function size(v)
			return if scalar then math.abs(v) else v.Magnitude
		end
		local omega = 2 / smoothTime
		local x = omega * dt
		local exp = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
		local original = target
		local change = current - target
		local maxChange = math.abs(maxSpeed * smoothTime)
		local length = size(change)
		if length > maxChange then
			change = change / length * maxChange
		end
		target = current - change
		local temp = (velocity + change * omega) * dt
		velocity = (velocity - temp * omega) * exp
		local out = target + (change + temp) * exp
		local a, b = original - current, out - original
		if (if scalar then a * b else a:Dot(b)) > 0 then
			return original, original - original
		end
		return out, velocity
	end
	method("TweenService", "SmoothDamp", function(_, current, target, velocity, smoothTime, maxSpeed, dt)
		local kind = typeof(current)
		if not SMOOTHED[kind] then
			error(
				`Unsupported type ({kind}) for argument #1 in TweenService.SmoothDamp. SmoothDamp supports number, Vector2, Vector3, and CFrame.`,
				2
			)
		elseif typeof(target) ~= kind then
			error(`Unable to cast {typeof(target)} to {SMOOTHED[kind]}`, 2)
		elseif type(smoothTime) ~= "number" then
			error(`Unable to cast {typeof(smoothTime)} to float`, 2)
		end
		local cframe = kind == "CFrame"
		local none = if kind == "number"
			then 0
			elseif kind == "Vector2" then Vector2.zero
			elseif kind == "Vector3" then Vector3.zero
			else CFrame.new(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
		if typeof(velocity) ~= kind then
			velocity = if cframe then CFrame.identity else none
		end
		if smoothTime <= 0 then
			return target, none
		end
		maxSpeed = if type(maxSpeed) == "number" then maxSpeed else math.huge
		dt = if type(dt) == "number" then dt else 1 / 60
		if not cframe then
			return spring(current, target, velocity, smoothTime, maxSpeed, dt)
		end
		local position, linear = spring(current.Position, target.Position, velocity.Position, smoothTime, maxSpeed, dt)
		local axis, angle = host.axisAngle(target.Rotation * current.Rotation:Inverse())
		angle %= 2 * math.pi
		if angle > math.pi then
			axis, angle = -axis, 2 * math.pi - angle
		end
		local turn = if angle > 1e-7 then axis * angle else Vector3.zero
		local _, _, _, w1, w2, w3, r10, r11, r12, r20, r21, r22 = velocity:GetComponents()
		local reached, angular = spring(Vector3.zero, turn, Vector3.new(w1, w2, w3), smoothTime, maxSpeed, dt)
		local rest = reached - turn
		local rotation = if rest.Magnitude > 0
			then CFrame.fromAxisAngle(rest.Unit, rest.Magnitude) * target.Rotation
			else target.Rotation
		local l, w = linear, angular
		return CFrame.new(position) * rotation, CFrame.new(l.X, l.Y, l.Z, w.X, w.Y, w.Z, r10, r11, r12, r20, r21, r22)
	end)
	host.property("TweenBase", "Completed", function(o)
		return event(o, "Completed")
	end)
	host.tweens(host, eased)
	headless.analytics = {}
	-- Studio's output gets a line for every event.
	function host.analyticsFired(name)
		local c = host.running()
		host.logEntry(
			if c and c.game then c.game else world.Parent,
			Enum.MessageType.MessageInfo,
			`AnalyticsService: {name} event fired.`
		)
	end
	for _, name in { "LogCustomEvent", "LogFunnelStepEvent", "LogEconomyEvent", "LogOnboardingFunnelStepEvent" } do
		method("AnalyticsService", name, function(_, player, ...)
			table.insert(headless.analytics, { method = name, userId = player.UserId, args = table.pack(...) })
			host.analyticsFired(name)
		end)
	end
	-- Progression and journey names follow Roblox's documented rules: not empty,
	-- and no comma, quote or newline. The error text is the simulator's own.
	local function analyticsName(value, what, optional)
		if optional and (value == nil or value == "") then
			return
		elseif type(value) ~= "string" or value == "" or value:find("[,\"'\n]") then
			error(`{what} cannot be empty or contain a comma, quote or newline`, 3)
		end
	end
	local function analyticsPlayer(player)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			error(`invalid argument #1 (Player expected, got {typeof(player)})`, 3)
		end
	end
	local function progression(name, player, path, status, level, levelName, fields)
		analyticsPlayer(player)
		analyticsName(path, "progressionPathName")
		if typeof(status) ~= "EnumItem" or status.EnumType ~= Enum.AnalyticsProgressionType then
			error("status must be an AnalyticsProgressionType", 3)
		elseif type(level) ~= "number" or level % 1 ~= 0 then
			error("level must be an integer", 3)
		end
		table.insert(headless.analytics, {
			method = name,
			userId = player.UserId,
			args = table.pack(path, status, level, levelName, fields),
		})
		host.analyticsFired(name)
	end
	method("AnalyticsService", "LogProgressionEvent", function(_, player, path, status, level, levelName, fields)
		progression("LogProgressionEvent", player, path, status, level, levelName, fields)
	end)
	for kind, name in {
		Start = "LogProgressionStartEvent",
		Complete = "LogProgressionCompleteEvent",
		Fail = "LogProgressionFailEvent",
	} do
		method("AnalyticsService", name, function(_, player, path, level, levelName, fields)
			progression(name, player, path, Enum.AnalyticsProgressionType[kind], level, levelName, fields)
		end)
	end
	method("AnalyticsService", "LogJourneyEvent", function(_, player, journey, node, session, fields)
		analyticsPlayer(player)
		analyticsName(journey, "journeyName")
		analyticsName(node, "nodeName")
		if node:sub(1, 2) == "__" then
			error("nodeName cannot start with __", 2)
		end
		analyticsName(session, "journeySessionId", true)
		table.insert(headless.analytics, {
			method = "LogJourneyEvent",
			userId = player.UserId,
			args = table.pack(journey, node, session, fields),
		})
		host.analyticsFired("LogJourneyEvent")
	end)
	for _, key in { "CharacterAdded", "CharacterRemoving", "CharacterAppearanceLoaded" } do
		host.property("Player", key, function(o)
			return event(o, key)
		end)
	end
	-- Whether the last character loaded has its appearance, whatever Character is now.
	local appeared, avatars = {}, {}
	method("Player", "HasAppearanceLoaded", function(player)
		player = host.original(player) or player
		return appeared[player] == true
	end)
	-- A character spawns on the player's RespawnLocation, or else on a random enabled
	-- SpawnLocation in the Workspace that is Neutral or has the player's TeamColor,
	-- as Roblox documents.
	function host.pickSpawn(player)
		local function open(spawn)
			return spawn:IsA("SpawnLocation")
				and spawn.Enabled
				and spawn:IsDescendantOf(world)
				and (spawn.Neutral or (not player.Neutral and spawn.TeamColor == player.TeamColor))
		end
		local chosen = player.RespawnLocation
		if chosen and open(chosen) then
			return chosen
		end
		local list = {}
		for _, d in world:GetDescendants() do
			if d:IsA("SpawnLocation") and open(d) then
				table.insert(list, d)
			end
		end
		if #list < 2 then
			return list[1]
		end
		host.spawnRandom = host.spawnRandom or env.Random.new(host.seed + 4099)
		return list[host.spawnRandom:NextInteger(1, #list)]
	end
	-- A living character touching an enabled spawn with AllowTeamChangeOnTouch moves
	-- its player to the spawn's team. Only such spawns track touches.
	;(function()
		local watched = {}
		local function team(spawn, part)
			local model = part.Parent
			local h = model and model:FindFirstChildOfClass("Humanoid")
			local player = h and game:GetService("Players"):GetPlayerFromCharacter(model)
			if player and spawn.Enabled and spawn.AllowTeamChangeOnTouch and h.Health > 0 then
				if player.Neutral ~= spawn.Neutral then
					player.Neutral = spawn.Neutral
				end
				if not spawn.Neutral and player.TeamColor ~= spawn.TeamColor then
					player.TeamColor = spawn.TeamColor
				end
			end
		end
		local function check(spawn)
			if spawn.AllowTeamChangeOnTouch and not watched[spawn] then
				watched[spawn] = spawn.Touched:Connect(function(part)
					team(spawn, part)
				end)
				host.listen(spawn, 1)
			elseif not spawn.AllowTeamChangeOnTouch and watched[spawn] then
				watched[spawn]:Disconnect()
				watched[spawn] = nil
				host.listen(spawn, -1)
			end
		end
		local function added(d)
			if d:IsA("SpawnLocation") then
				d:GetPropertyChangedSignal("AllowTeamChangeOnTouch"):Connect(function()
					check(d)
				end)
				check(d)
			end
		end
		for _, d in world:GetDescendants() do
			added(d)
		end
		world.DescendantAdded:Connect(added)
	end)()
	-- A Tool lying in the Workspace is picked up when a living player character
	-- touches its Handle, as Roblox's tools guide documents: the character equips
	-- it and puts the tool it held in its Backpack. A limb's touch counts, and so does the
	-- capsule the character collides by, which pushes loose handles away before a
	-- limb reaches them. A character that held a tool, such as one that dropped it,
	-- picks it up again only after the two have stopped touching. Only loose tools
	-- track touches. Accessories are picked up the same way, and track them in the
	-- storages too.
	;(function()
		local seen, watched, handles, holders, parting = {}, {}, {}, {}, {}
		local function wearable(o)
			return o:IsA("Accoutrement")
		end
		local function loose(tool)
			local parent = tool.Parent
			return tool:IsDescendantOf(if wearable(tool) then game else world)
				and not (parent:IsA("Model") and parent:FindFirstChildOfClass("Humanoid"))
		end
		local function pickUp(tool, part)
			local model = part.Parent
			local h = model and model:FindFirstChildOfClass("Humanoid")
			-- Whatever has a Humanoid wears a hat it touches, unless it wears one already.
			if wearable(tool) then
				if h and h.Health > 0 and tool:IsDescendantOf(world) and loose(tool) and not model:FindFirstChildWhichIsA("Accoutrement") then
					tool.Parent = model
				end
				return
			end
			local player = h and game:GetService("Players"):GetPlayerFromCharacter(model)
			if not player or h.Health <= 0 or not loose(tool) or parting[tool] == model then
				return
			end
			h:EquipTool(tool)
		end
		local function check(tool)
			local parent = tool.Parent
			if parent and parent:IsA("Model") and parent:FindFirstChildOfClass("Humanoid") then
				holders[tool] = parent
			end
			local handle = tool:FindFirstChild("Handle")
			local want = handle and handle:IsA("BasePart") and loose(tool) and handle or nil
			local current = watched[tool]
			if current and current.handle ~= want then
				current.connection:Disconnect()
				host.listen(current.handle, -1)
				handles[current.handle] = nil
				watched[tool], current, parting[tool] = nil, nil, nil
			end
			if want and not current then
				handles[want] = tool
				parting[tool], holders[tool] = holders[tool], nil
				watched[tool] = {
					handle = want,
					connection = want.Touched:Connect(function(part)
						pickUp(tool, part)
					end),
				}
				host.listen(want, 1)
			end
		end
		-- A capsule around the whole character, a hundredth of a stud wider.
		function host.touchTools(h, root, scale)
			if not next(handles) then
				return
			end
			local at = CFrame.new(root.Position - Vector3.yAxis * 0.35 * scale)
			local touched = {}
			for _, id in host.overlap(at, Vector3.new(2.1, 5.3, 2.1) * scale + Vector3.one * 0.02, "Capsule") do
				local tool = handles[parts[id]]
				if tool and tool.Parent and parts[id].CanTouch then
					touched[tool] = true
					pickUp(tool, root)
				end
			end
			for tool, model in parting do
				if model == h.Parent and not touched[tool] then
					parting[tool] = nil
				end
			end
		end
		local function added(d)
			local tool = d
			if d.Name == "Handle" and d.Parent and not wearable(d) then
				tool = d.Parent
			end
			tool = if tool:IsA("Tool") or wearable(tool) then tool else nil
			if not tool then
				return
			end
			if not seen[tool] then
				seen[tool] = true
				tool.AncestryChanged:Connect(function()
					check(tool)
				end)
				tool.ChildAdded:Connect(function()
					check(tool)
				end)
				tool.ChildRemoved:Connect(function()
					check(tool)
				end)
			end
			check(tool)
		end
		host.oncePlaced(function()
			for _, d in world:GetDescendants() do
				added(d)
			end
			world.DescendantAdded:Connect(added)
			local function stored(d)
				if wearable(d) or d.Name == "Handle" and wearable(d.Parent) then
					added(d)
				end
			end
			for _, name in { "ServerStorage", "ReplicatedStorage", "Lighting", "StarterPack", "ReplicatedFirst" } do
				local storage = game:GetService(name)
				for _, d in storage:GetDescendants() do
					stored(d)
				end
				storage.DescendantAdded:Connect(stored)
			end
		end)
	end)()
	;(function()
		-- Where a character starts: its pivot over the middle of a spawn, or anywhere on one
		-- with room for it, a stud from the edges, and its lowest point just above. One with a
		-- PrimaryPart also faces the spawn's way. Then its root part rises onto what it is in.
		-- Without a spawn it starts 100 studs up.
		local function place(model, spawn)
			local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
			if not (root and isPart(root)) then
				return
			end
			local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
			for _, p in host.modelParts(model) do
				local at = p.CFrame.Position
				local x, y, z = p.CFrame.XVector * p.Size.X / 2, p.CFrame.YVector * p.Size.Y / 2, p.CFrame.ZVector * p.Size.Z / 2
				local half = x:Abs() + y:Abs() + z:Abs()
				low, high = low:Min(at - half), high:Max(at + half)
			end
			local room = high - low
			local primary = model.PrimaryPart
			local from = if primary then model:GetPivot().Position else (low + high) / 2
			local up = Vector3.yAxis * (from.Y - low.Y + 0.01)
			local spot, turn = Vector3.yAxis * 100 + up, CFrame.identity
			if spawn then
				local at, size = spawn.CFrame, spawn.Size
				spot = at.Position + up
				if math.min(size.X, size.Z) > 2 and (size.X - 2) * (size.Z - 2) >= 2 * room.X * room.Y then
					host.spawnRandom = host.spawnRandom or env.Random.new(host.seed + 4099)
					local r = host.spawnRandom
					local aside = at.Rotation * Vector3.new(r:NextNumber(-1, 1) * (size.X / 2 - 1), 0, r:NextNumber(-1, 1) * (size.Z / 2 - 1))
					spot += Vector3.new(aside.X, size.Y / 2, aside.Z)
				end
				local look = at.LookVector * Vector3.new(1, 0, 1)
				turn = if look ~= Vector3.zero then CFrame.lookAlong(Vector3.zero, look) else turn
			end
			model:PivotTo(if primary then turn + spot else model:GetPivot() + (spot - from))
			local top = spawn and host.clearTop(model, root)
			if top then
				model:PivotTo(model:GetPivot() + Vector3.yAxis * (top + root.Size.Y / 2 - root.Position.Y))
			end
		end
		-- StarterPlayer's StarterCharacter stands in for a player's avatar.
		local function starter(player)
			local from = game:GetService("StarterPlayer"):FindFirstChild("StarterCharacter")
			local model = if from and from:IsA("Model") and from.Archivable and from:FindFirstChildWhichIsA("BasePart", true) then from:Clone() else nil
			if model then
				local h = model:FindFirstChildOfClass("Humanoid")
				if h and h.DisplayName == "" then
					h.DisplayName = player.DisplayName
				end
			end
			return model
		end
		-- And a Humanoid in StarterPlayer gives characters its properties and children. The
		-- avatar's own body still decides its rig and hips.
		local function liken(model, own)
			local from = game:GetService("StarterPlayer"):FindFirstChildOfClass("Humanoid")
			if not from then
				return
			end
			local h = model:FindFirstChildOfClass("Humanoid")
			if not h then
				h = from:Clone()
				h.Name = "Humanoid"
				h.Parent = model
				return
			end
			for _, key in host.writableProperties("Humanoid") do
				if key ~= "Name" and key ~= "Parent" and key ~= "Health" and not (own and (key == "RigType" or key == "HipHeight")) then
					pcall(function()
						if h[key] ~= from[key] and not (key == "DisplayName" and from[key] == "") then
							h[key] = from[key]
						end
					end)
				end
			end
			h.Health = from.Health
			for key, value in from:GetAttributes() do
				h:SetAttribute(key, value)
			end
			for _, tag in from:GetTags() do
				h:AddTag(tag)
			end
			for _, o in from:GetChildren() do
				local copy = o:Clone()
				if copy then
					copy.Parent = h
				end
			end
		end
		local function isServer(player)
			return player.ClassName == "Player" and player:IsDescendantOf(game)
		end
		-- Who has a new character hears of it before Character says it changed, though it reads
		-- as the new one already. The one before leaves the tree first, and is destroyed a
		-- second later.
		local function take(player, old)
			player.CharacterRemoving:fire(old)
			old.Parent = nil
			env.task.delay(1.01, function()
				old:Destroy()
			end)
		end
		local function give(player, model)
			set(player, "Character", model)
			if host.replicate then
				host.replicate(player, "Character")
			end
			after.Character(player, model)
			if model then
				player.CharacterAdded:fire(model)
			end
			host.propertyChanged(player, "Character")
		end
		function host.assignCharacter(player, model)
			if host.hasLeft(player) and model then
				return true
			end
			if not isServer(player) or model ~= nil and typeof(model) ~= "Instance" then
				return false
			end
			local old = get(player, "Character")
			if old ~= model then
				if old then
					take(player, old)
				end
				if model and player:FindFirstChildOfClass("Backpack") then
					host.refillBackpack(player)
				end
				give(player, model)
			end
			return true
		end
		-- Who dies comes back after RespawnTime as it was at the death, whatever became of the
		-- body, which Studio takes about 0.2 seconds longer over.
		function host.respawn(player, model)
			local ps = game:GetService("Players")
			if not ps.CharacterAutoLoads then
				return
			end
			env.task.delay(ps.RespawnTime + 0.2, function()
				local now = player.Character
				if player.Parent == ps and (now == model or now == nil) and ps.CharacterAutoLoads then
					host.loadCharacter(player)
				end
			end)
		end
		local function load(player, description, rig)
			if description and not game:GetService("StarterPlayer"):FindFirstChild("StarterCharacter") then
				host.checkDescription(description)
			end
			local later = {}
			appeared[player] = nil
			local old = player.Character
			if old then
				take(player, old)
			end
			host.refillBackpack(player)
			local model = starter(player)
			local own, given = model == nil, description
			if own then
				-- The appearance is CharacterAppearanceId's avatar, unless the player may
				-- not load one.
				if description == nil then
					local id = player.CharacterAppearanceId
					if player.CanLoadCharacterAppearance then
						local cached = avatars[player]
						if not cached or cached.id ~= id then
							cached = { id = id, description = describe((headless.avatars or {})[id]) }
							avatars[player] = cached
						end
						description = cached.description
					else
						description = Instance.new("HumanoidDescription")
					end
				end
				-- The game's avatar type picks the rig: headless.avatarType, or else
				-- StarterPlayer's GameSettingsAvatar, with PlayerChoice taking the
				-- appearance's avatar.
				local choice = rig or headless.avatarType
				if typeof(choice) ~= "EnumItem" or choice.EnumType ~= Enum.GameAvatarType then
					local ok, setting = pcall(function()
						return game:GetService("StarterPlayer").GameSettingsAvatar
					end)
					choice = if ok then setting else Enum.GameAvatarType.R15
				end
				local kind = if choice == Enum.GameAvatarType.R6
					then Enum.HumanoidRigType.R6
					elseif choice == Enum.GameAvatarType.PlayerChoice then host.avatarRig((headless.avatars or {})[player.CharacterAppearanceId])
					else Enum.HumanoidRigType.R15
				model = makeAvatar(nil, description, kind, later)
				-- StarterPlayer's character settings and the player's AutoJumpEnabled start
				-- the Humanoid, as Roblox documents.
				do
					local starter, h = game:GetService("StarterPlayer"), model.Humanoid
					h.WalkSpeed, h.JumpPower = starter.CharacterWalkSpeed, starter.CharacterJumpPower
					h.JumpHeight, h.UseJumpPower = starter.CharacterJumpHeight, starter.CharacterUseJumpPower
					h.MaxSlopeAngle, h.AutoJumpEnabled = starter.CharacterMaxSlopeAngle, player.AutoJumpEnabled
				end
				-- StarterPlayer gives a character's BreakJointsOnDeath under the joint upgrade.
				if host.avatarJointUpgrade() then
					model.Humanoid.BreakJointsOnDeath = game:GetService("StarterPlayer").CharacterBreakJointsOnDeath
				end
				local h = model.Humanoid
				h.DisplayName = player.DisplayName
				-- Nearly every avatar has a head of its own, and those do not collide.
				if
					kind == Enum.HumanoidRigType.R15
					and given == nil
					and player.CanLoadCharacterAppearance
					and game:GetService("StarterPlayer").LoadCharacterAppearance
					and not (headless.avatars or {})[player.CharacterAppearanceId]
				then
					model.Head.CanCollide = false
				end
			end
			liken(model, own)
			local h = model:FindFirstChildOfClass("Humanoid")
			if h and not h:FindFirstChildOfClass("Animator") then
				Instance.new("Animator").Parent = h
			end
			local shown = own and game:GetService("StarterPlayer").LoadCharacterAppearance
			if own and not shown then
				local colors = model:FindFirstChildOfClass("BodyColors")
				if colors then
					colors:Destroy()
				end
			end
			model.Name = player.Name
			model.Archivable = false
			local scripts = game:GetService("StarterPlayer"):FindFirstChild("StarterCharacterScripts")
			local animate = own and model:FindFirstChild("Animate")
			if animate and (not host.playing or scripts and scripts:FindFirstChild("Animate")) then
				animate:Destroy()
			end
			if host.playing then
				if scripts then
					for _, obj in scripts:GetChildren() do
						-- These are copied even when they are not archivable.
						host.cloneAnyway(obj).Parent = model
					end
				end
				host.defaultCharacterScripts(model, scripts)
				local h = model:FindFirstChildOfClass("Humanoid")
				if h then
					h.Died:Once(function()
						host.respawn(player, model)
					end)
				end
			end
			if not shown then
				appeared[player] = true
			end
			-- It is made with its root at the origin.
			local root = own and model:FindFirstChild("HumanoidRootPart")
			if root then
				model:PivotTo(model:GetPivot() - root.Position)
			end
			give(player, model)
			-- Its accessories come on once CharacterAdded has fired.
			for _, wear in later do
				wear()
			end
			if shown then
				appeared[player] = true
				player.CharacterAppearanceLoaded:fire(model)
				if not model:FindFirstChild("HumanoidRootPart") then
					error("Humanoid::ApplyDescription() Humanoid has no HumanoidRootPart", 0)
				end
			end
			-- Clients hear of the new interfaces after the character.
			local told = if host.aside then host.aside(function()
				host.resetGui(player)
			end) else host.resetGui(player)
			model.Parent = world
			if told then
				told()
			end
			local spawn = host.pickSpawn(player)
			place(model, spawn)
			-- A spawn gives the character a ForceField for its Duration.
			if spawn and spawn.Duration > 0 then
				local field = Instance.new("ForceField")
				field.Parent = model
				env.task.delay(spawn.Duration, function()
					if field.Parent == model then
						field:Destroy()
					end
				end)
			end
		end
		host.loadCharacter = load
		-- A script's calls wait for the next frame's waiting threads, all of that frame's
		-- characters load, and then the calls return, the last one first.
		local queue = {}
		local function run()
			local jobs = queue
			queue = {}
			for _, job in jobs do
				if job.player.Parent then
					job.ok, job.err = pcall(load, job.player, table.unpack(job, 1, job.n))
				else
					job.ok = true
				end
			end
			for i = #jobs, 1, -1 do
				env.task.spawn(jobs[i].thread, jobs[i].ok, jobs[i].err)
			end
		end
		local function queued(player, ...)
			if host.hasLeft(player) then
				error("LoadCharacter can only be called when Player is in the world", 0)
			end
			if not coroutine.isyieldable() then
				load(player, ...)
				return
			end
			local job = table.pack(...) :: any
			job.player, job.thread = player, coroutine.running()
			table.insert(queue, job)
			if #queue == 1 then
				env.task.delay(0, run)
			end
			local ok, err = coroutine.yield()
			if not ok then
				error(err, 0)
			end
		end
		local function spawned(player, ...)
			if host.original(player) then
				error("LoadCharacter can only be called by the backend server", 0)
			end
			queued(player, ...)
		end
		method("Player", "LoadCharacter", function(player)
			spawned(player)
		end)
		method("Player", "LoadCharacterAsync", function(player)
			spawned(player)
		end)
		method("Player", "LoadCharacterWithHumanoidDescription", function(player, description, ...)
			if description == nil then
				error("Argument 1 missing or nil", 0)
			elseif typeof(description) ~= "Instance" or not description:IsA("HumanoidDescription") then
				error("Argument 1 is invalid: expected 'HumanoidDescription' instance type", 0)
			end
			spawned(player, description, ...)
		end)
	end)()
	local function serverOnly(player, name)
		if host.original(player) then
			error("LoadCharacter can only be called by the backend server", 0)
		end
	end
	method("Player", "LoadCharacterWithHumanoidDescriptionAsync", function(player, description)
		serverOnly(player, "LoadCharacterWithHumanoidDescriptionAsync")
		if description == nil then
			error("Argument 1 missing or nil", 0)
		elseif typeof(description) ~= "Instance" or not description:IsA("HumanoidDescription") then
			error("Argument 1 is invalid: expected 'HumanoidDescription' instance type", 0)
		end
		local rules = description:FindFirstChildOfClass("AvatarRules")
		if description.UseAvatarSettings and rules then
			checkRules(rules, 2)
		end
		env.task.wait()
		host.loadCharacter(player, description)
		host.loadedWithRules(player, if description.UseAvatarSettings then rules else nil)
	end)
	method("Player", "LoadCharacterWithAvatarRulesAsync", function(player, rules)
		serverOnly(player, "LoadCharacterWithAvatarRulesAsync")
		if rules == nil then
			error("LoadCharacterWithAvatarRulesAsync requires avatarRules", 2)
		end
		checkRules(rules, 2)
		env.task.wait()
		host.loadCharacter(player, nil, host.avatarRulesRig(rules))
		host.loadedWithRules(player, rules)
	end)
	-- Rules reach a spawned character unless it loads no appearance or the game has
	-- a StarterCharacter.
	function host.loadedWithRules(player, rules)
		local character = player.Character
		local h = character and character:FindFirstChildOfClass("Humanoid")
		local sp = game:GetService("StarterPlayer")
		if
			h
			and sp.LoadCharacterAppearance
			and player.CanLoadCharacterAppearance
			and not sp:FindFirstChild("StarterCharacter")
		then
			host.applyAvatarRules(h, rules)
		end
	end
	-- The avatar a player last loaded with, reused until cleared.
	method("Player", "ClearCachedAvatarAppearance", function(player)
		avatars[host.original(player) or player] = nil
	end)
	method("Player", "ClearCharacterAppearance", function(player)
		local character = player.Character
		if not character then
			return
		end
		for _, child in character:GetChildren() do
			if
				child:IsA("Accoutrement")
				or child:IsA("Clothing")
				or child:IsA("ShirtGraphic")
				or child:IsA("CharacterMesh")
				or child:IsA("BodyColors")
			then
				child:Destroy()
			end
		end
	end)
	-- The round trip of the simulated latency, or headless.ping's value for the user.
	-- A client may ask only about its own player.
	method("Player", "GetNetworkPing", function(player)
		if host.original and host.original(player) and player.Parent and player.Parent.LocalPlayer ~= player then
			error("GetNetworkPing can only be called on the LocalPlayer", 2)
		end
		local fixed = (headless.ping or {})[player.UserId]
		if fixed then
			return fixed
		end
		return 2 * math.max(0, tonumber(headless.latency) or host.networkLatency or 0)
	end)
	method("Player", "GetJoinData", function(player)
		return table.clone((headless.joinData or {})[player.UserId] or {})
	end)
	method("Players", "GetPlayerFromCharacter", function(players, m)
		if m == nil then
			return nil
		end
		for _, player in players:GetPlayers() do
			if player.Character == m then
				return player
			end
		end
		return nil
	end)
	readExtra, writeExtra = host.dyn.chain(readExtra, writeExtra)
end
