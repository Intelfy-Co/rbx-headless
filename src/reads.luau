-- How the simulator reads what an instance itself holds. src/reads.rs answers most reads,
-- the instance library the rest.
return function(host, library)
	-- The library's own methods, which it finds before anything else.
	local methods = {}
	for _, name in
		{
			"AddTag",
			"ClearAllChildren",
			"Clone",
			"Destroy",
			"FindFirstAncestor",
			"FindFirstAncestorOfClass",
			"FindFirstAncestorWhichIsA",
			"FindFirstChild",
			"FindFirstChildOfClass",
			"FindFirstChildWhichIsA",
			"FindService",
			"GetAttribute",
			"GetAttributes",
			"GetChildren",
			"GetDebugId",
			"GetDescendants",
			"GetFullName",
			"GetMaterialColor",
			"GetService",
			"GetTags",
			"HasTag",
			"IsA",
			"IsAncestorOf",
			"IsDescendantOf",
			"QueryDescendants",
			"RemoveTag",
			"SetAttribute",
			"SetMaterialColor",
		}
	do
		methods[name] = host.finds[name] or library(game, name)
	end
	local quick, slow = host.quickRead(library), host.slowRead
	local native
	-- Most properties are read as they are stored or by one function, and nothing on the
	-- way there adds to that. By class and name: the slot of the first kind, the function for
	-- the second, false for all others.
	local routes = {}
	host.routes = routes
	-- What the reading functions in physics.luau, links.luau and globals.luau look at
	-- themselves.
	local own = {
		AccessoryBlob = true,
		AssemblyCenterOfMass = true,
		AssemblyLinearVelocity = true,
		AssemblyMass = true,
		ClockTime = true,
		CurrentCamera = true,
		FloorMaterial = true,
		Instance = true,
		MaxExtents = true,
		MoveDirection = true,
		PlaybackState = true,
		Position = true,
		RootPart = true,
		SizeInCells = true,
		Terrain = true,
		TweenInfo = true,
		Workspace = true,
		workspace = true,
	}
	local function decide(o, class, k)
		if own[k] or methods[k] or host.defaultKeys[k] or class == "HumanoidDescription" then
			return false
		elseif k == "Enabled" and native(o, "IsA")(o, "BaseScript") then
			return false
		end
		if not host.openRead(o, k) then
			return false
		end
		local entry = host.entryFor(o, k)
		return if entry then entry.read else host.storedPlace(o, k) or false
	end
	function host.routeOf(o, class, k)
		-- What is no name is for the library to refuse.
		if type(k) ~= "string" then
			return false
		end
		local of = routes[class]
		if not of then
			of = {}
			routes[class] = of
		end
		local route = decide(o, class, k)
		of[k] = route
		return route
	end
	host.quick = quick
	-- The nearest WorldRoot above an instance. One that is gone is for the library.
	local nearest = host.nearestWorld
	function host.worldRootOf(o)
		local found = nearest(o)
		return if found == slow then o:FindFirstAncestorWhichIsA("WorldRoot") else found
	end
	-- The numbers of stored properties, by class and name, and false for other members.
	local placeIn, readSlot, isA = host.storedPlace, host.readSlot, host.finds.IsA
	local slots, classes, kinds = {}, setmetatable({}, { __mode = "k" }), {}
	-- An instance's class never changes, nor what that is.
	function methods.IsA(o, name)
		local is = kinds[classes[o]]
		if is then
			local yes = is[name]
			if yes == nil and type(name) == "string" then
				yes = isA(o, name)
				is[name] = yes
			end
			if yes ~= nil then
				return yes
			end
		end
		return isA(o, name)
	end
	function native(o, k)
		local method = methods[k]
		if method then
			return method
		end
		local of = classes[o]
		if of then
			local slot = of[k]
			if slot then
				local v = readSlot(o, slot)
				if v ~= slow then
					return v
				end
			elseif slot == nil and type(k) == "string" and k ~= "ClassName" then
				of[k] = placeIn(o, k) or false
			end
		elseif typeof(o) == "Instance" then
			local class = quick(o, "ClassName")
			of = slots[class] or {}
			slots[class], classes[o], kinds[of] = of, of, kinds[of] or {}
		end
		local v = quick(o, k)
		if v == slow then
			return library(o, k)
		end
		return v
	end
	return native
end
