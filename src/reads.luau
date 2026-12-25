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
	-- way there adds to that. By class and name: true for the first kind, the function for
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
		return if entry then entry.read else host.isStored(o, k)
	end
	function host.routeOf(o, class, k)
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
	function native(o, k)
		local method = methods[k]
		if method then
			return method
		end
		local v = quick(o, k)
		if v == slow then
			return library(o, k)
		end
		return v
	end
	return native
end
