-- Collision groups by ID, as older games use them. A part's CollisionGroupId overrides the
-- name in its CollisionGroup, which it leaves alone, until it is 0 again or the
-- name is written. Read back, it is the ID of the part's group, or -1.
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
	function host.groupOf(p)
		local id = written(p)
		return if id == 0 then p.CollisionGroup else named(id) or ""
	end
	derive("BasePart", {
		CollisionGroupId = {
			function(p)
				local id = written(p)
				return if id == 0 then groups[p.CollisionGroup] or -1 else id
			end,
			function(p, id)
				if type(id) ~= "number" then
					error(`Unable to assign property CollisionGroupId. int expected, got {typeof(id)}`, 0)
				elseif id ~= math.clamp(id // 1, -1, 31) then
					p.CollisionGroupId = math.clamp(id // 1, -1, 31)
					return true
				end
				return nil
			end,
		},
	})
	local after = host.afterWrite.CollisionGroup
	host.afterWrite.CollisionGroup = function(p, ...)
		if after then
			after(p, ...)
		end
		if written(p) ~= 0 then
			p.CollisionGroupId = 0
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
