-- Collision groups by ID, as older games use them. A part's CollisionGroupId overrides the
-- name in its CollisionGroup, which it leaves alone, until it is 0 again or the
-- name is written. Read back, it is the ID of the part's group, or -1, once the part has
-- been in a world: a part made by a script has 0 until then. A part that leaves the world
-- keeps the ID it has, and one that enters takes its name's unless that is Default.
return function(host)
	local method, get, derive = host.method, host.rawGet, host.derive
	local groups, list = host.collisionGroups.ids, host.collisionGroups.list
	local function written(p)
		local ok, id = pcall(get, p, "CollisionGroupId")
		return if ok and type(id) == "number" then id else 0
	end
	local function named(id)
		for name, index in groups do
			if index == id then
				return name
			end
		end
		return nil
	end
	-- Parts whose ID a script set to 0 over a name.
	local zeroed, some = host.byObject(), false
	local function world(o)
		return o and (if o:IsA("WorldRoot") then o else o:FindFirstAncestorWhichIsA("WorldRoot"))
	end
	-- Runs from the first time that a script asks for an ID or sets one.
	local function regrouped(o, from, to)
		from, to = world(from), world(to)
		if from == to then
			return
		end
		local function each(p)
			local name = if p:IsA("BasePart") then p.CollisionGroup else "Default"
			if name == "Default" or not to and zeroed[p] then
				return
			end
			zeroed[p] = nil
			if to then
				if written(p) ~= 0 then
					host.rawSet(p, "CollisionGroupId", 0)
				end
			elseif written(p) == 0 then
				host.rawSet(p, "CollisionGroupId", groups[name] or -1)
			end
		end
		each(o)
		for _, d in o:GetDescendants() do
			each(d)
		end
	end
	function host.groupOf(p)
		local id = written(p)
		if some and id == 0 and zeroed[p] then
			return "Default"
		end
		return if id == 0 then p.CollisionGroup else named(id) or ""
	end
	-- A clone has the ID that its original shows.
	function host.copyGroup(p, copy)
		if written(p) == 0 and not zeroed[p] and p.CollisionGroup ~= "Default" and world(p) then
			host.rawSet(copy, "CollisionGroupId", groups[p.CollisionGroup] or -1)
		end
	end
	derive("BasePart", {
		CollisionGroupId = {
			function(p)
				host.regrouped = regrouped
				local id = written(p)
				if id ~= 0 or zeroed[p] then
					return id
				end
				return if world(p) or host.isDestroyed(p) then groups[p.CollisionGroup] or -1 else 0
			end,
			function(p, id)
				host.regrouped = regrouped
				if type(id) ~= "number" then
					error(`Unable to assign property CollisionGroupId. int expected, got {typeof(id)}`, 0)
				elseif id ~= math.clamp(id // 1, -1, 31) then
					p.CollisionGroupId = math.clamp(id // 1, -1, 31)
					return true
				end
				zeroed[p] = if id == 0 and p.CollisionGroup ~= "Default" then true else nil
				some = some or zeroed[p] ~= nil
				return nil
			end,
		},
	})
	local after = host.afterWrite.CollisionGroup
	host.afterWrite.CollisionGroup = function(p, value, parent, same)
		if after then
			after(p, value, parent, same)
		end
		if same then
			return
		end
		zeroed[p] = nil
		if written(p) ~= 0 and (world(p) or p.CollisionGroup == "Default") then
			host.rawSet(p, "CollisionGroupId", 0)
			host.propertyChanged(p, "CollisionGroupId")
		end
	end
	local RESERVED, UNNAMED = "Can not use/change the Default collision group.", "Collision group requires a valid name."
	local function changing(service, name)
		if service.Parent ~= game then
			error("This API can only be used on the server!", 0)
		elseif name == "Default" then
			error(RESERVED, 0)
		elseif name == "" then
			error(UNNAMED, 0)
		end
	end
	method("PhysicsService", "CreateCollisionGroup", function(service, name)
		changing(service, name)
		if groups[name] then
			error("Could not register collision group, the name already exists.", 0)
		elseif #list() >= 32 then
			error("Cannot register more than 32 collision groups.", 0)
		end
		host.collisionGroups.register(service, name)
		return groups[name]
	end)
	method("PhysicsService", "RemoveCollisionGroup", function(service, name)
		changing(service, name)
		host.collisionGroups.unregister(service, name)
	end)
	method("PhysicsService", "GetCollisionGroups", function()
		local rows = list()
		for _, row in rows do
			row.id = groups[row.name]
		end
		return rows
	end)
	method("PhysicsService", "GetCollisionGroupId", function(_, name)
		return groups[name] or error("Collision group not found.", 0)
	end)
	method("PhysicsService", "GetCollisionGroupName", function(_, id)
		if id < 0 or id > 31 then
			error("The Collision group Id must be between 0 and 32", 0)
		end
		return named(id) or ""
	end)
	-- An unregistered name is taken as it is, as writing CollisionGroup takes it.
	method("PhysicsService", "SetPartCollisionGroup", function(_, part, name)
		if typeof(part) ~= "Instance" or not part:IsA("BasePart") then
			error("Parameter 1 must be BasePart in SetPartCollisionGroup.", 0)
		end
		part.CollisionGroup = name
	end)
	method("PhysicsService", "CollisionGroupContainsPart", function(_, name, part)
		if typeof(part) ~= "Instance" or not part:IsA("BasePart") then
			error("Parameter 2 must be BasePart in CollisionGroupContainsPart.", 0)
		end
		return host.groupOf(part) == name
	end)
end
