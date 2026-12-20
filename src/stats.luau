-- Stats, from the simulation. Counts come from the DataModel the service belongs
-- to: InstanceCount its instances, PrimitivesCount the parts in its Workspace,
-- MovingPrimitivesCount the awake ones, as GetNumAwakeParts counts them, and
-- ContactsCount the touching pairs with an unanchored part, as GetTouchingParts
-- finds them. HeartbeatTime and PhysicsStepTime are the real seconds the latest
-- frame took, and FrameTime, on clients only, the 1/60 s frame. Data rates are the
-- kilobytes a second of remote traffic and replicated values, by the payload
-- estimate in clients.luau; physics data is not sized, and nothing is drawn, so the
-- physics rates and render statistics are 0. Memory is the Luau heap, shared by
-- the server and clients, unless headless.memory gives megabytes by name: Total
-- for GetTotalMemoryUsageMb and DeveloperMemoryTag names for GetMemoryUsageMbForTag.
-- headless.memoryTracking = false turns MemoryTrackingEnabled off.
return function(host, env)
	local method, derive, headless = host.method, host.derive, env.headless
	local function modelOf(stats)
		return stats:FindFirstAncestorOfClass("DataModel") or game
	end
	local function heap()
		return gcinfo() / 1024
	end
	local function counted(read)
		return { function(stats)
			return read(modelOf(stats))
		end }
	end
	local function zero()
		return { function()
			return 0
		end }
	end
	local function parts(dm)
		local list = {}
		for _, d in dm:GetService("Workspace"):GetDescendants() do
			if d:IsA("BasePart") and d.ClassName ~= "Terrain" then
				table.insert(list, d)
			end
		end
		return list
	end
	local function contacts(dm)
		local seen, n = {}, 0
		for _, p in parts(dm) do
			if p.Anchored then
				continue
			end
			seen[p] = true
			for _, q in p:GetTouchingParts() do
				if not (seen[q] and not q.Anchored) then
					n += 1
				end
			end
		end
		return n
	end
	local entries = {
		InstanceCount = counted(function(dm)
			return #dm:GetDescendants() + 1
		end),
		PrimitivesCount = counted(function(dm)
			return #parts(dm)
		end),
		MovingPrimitivesCount = counted(function(dm)
			return dm:GetService("Workspace"):GetNumAwakeParts()
		end),
		ContactsCount = counted(contacts),
		HeartbeatTime = { function()
			return host.heartbeatTime()
		end },
		HeartbeatTimeMs = { function()
			return host.heartbeatTime() * 1000
		end },
		PhysicsStepTime = { function()
			return host.physicsStepTime()
		end },
		PhysicsStepTimeMs = { function()
			return host.physicsStepTime() * 1000
		end },
		FrameTime = counted(function(dm)
			return if dm == game then 0 else 1 / 60
		end),
		DataSendKbps = counted(function(dm)
			return if host.trafficKbps then host.trafficKbps(dm, "sent") else 0
		end),
		DataReceiveKbps = counted(function(dm)
			return if host.trafficKbps then host.trafficKbps(dm, "received") else 0
		end),
		MemoryTrackingEnabled = { function()
			return headless.memoryTracking ~= false
		end },
	}
	for _, key in
		{
			"PhysicsSendKbps",
			"PhysicsReceiveKbps",
			"RenderCPUFrameTime",
			"RenderGPUFrameTime",
			"SceneDrawcallCount",
			"SceneTriangleCount",
			"ShadowsDrawcallCount",
			"ShadowsTriangleCount",
			"UI2DDrawcallCount",
			"UI2DTriangleCount",
			"UI3DDrawcallCount",
			"UI3DTriangleCount",
		}
	do
		entries[key] = zero()
	end
	derive("Stats", entries)
	local function fixture(name)
		local v = type(headless.memory) == "table" and headless.memory[name]
		return if type(v) == "number" then v else nil
	end
	method("Stats", "GetTotalMemoryUsageMb", function()
		return fixture("Total") or heap()
	end)
	method("Stats", "GetMemoryUsageMbForTag", function(_, tag)
		if type(tag) == "string" or type(tag) == "number" then
			for _, item in Enum.DeveloperMemoryTag:GetEnumItems() do
				if item.Name == tag or item.Value == tag then
					tag = item
				end
			end
		end
		if typeof(tag) ~= "EnumItem" or tag.EnumType ~= Enum.DeveloperMemoryTag then
			error(`Unable to cast {typeof(tag)} to DeveloperMemoryTag`, 2)
		end
		if headless.memoryTracking == false then
			env.warn("Memory tracking is disabled; GetMemoryUsageMbForTag returns 0")
			return 0
		end
		return fixture(tag.Name) or (if tag == Enum.DeveloperMemoryTag.LuaHeap then heap() else 0)
	end)
end
