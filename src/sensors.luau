-- Character controller sensors. With UpdateType OnRead a sensor senses when its
-- outputs are read, as Roblox documents; with Manual its outputs change only when a
-- script sets them. OnSensorOutputChanged fires when an output changes either way.
return function(host, env)
	local method = host.method
	local derive, raw, rawSet = host.derive, host.rawGet, host.rawSet
	local V = Vector3.new

	local OUTPUTS = {
		ControllerPartSensor = { "SensedPart", "HitFrame", "HitNormal", "SensedMaterial" },
		BuoyancySensor = { "FullySubmerged", "TouchingSurface" },
	}
	host.property("SensorBase", "OnSensorOutputChanged", function(o)
		return host.event(o, "OnSensorOutputChanged")
	end)
	local function changed(o)
		host.event(o, "OnSensorOutputChanged"):fire()
	end
	-- Sets outputs, firing the change signals for each that changed.
	local function publish(o, values)
		local any = false
		for _, key in OUTPUTS[o.ClassName] do
			local old = raw(o, key)
			if old ~= values[key] then
				rawSet(o, key, values[key])
				host.event(o, key):fire()
				host.event(o, "Changed"):fire(key)
				any = true
			end
		end
		if any then
			changed(o)
		end
	end
	-- The part a sensor senses from: its parent BasePart in a Workspace.
	local function holder(o)
		local part = o.Parent
		if part and part:IsA("BasePart") and part:FindFirstAncestorOfClass("Workspace") then
			return part
		end
		return nil
	end
	local function params(part)
		local p = env.RaycastParams.new()
		p.FilterType = Enum.RaycastFilterType.Exclude
		p.FilterDescendantsInstances = { part:FindFirstAncestorWhichIsA("Model") or part }
		p.RespectCanCollide = true
		return p
	end
	local NONE = {
		SensedPart = nil,
		HitFrame = CFrame.identity,
		HitNormal = V(0, 1, 0),
		SensedMaterial = Enum.Material.Air,
	}
	local function hitValues(result)
		return {
			SensedPart = result.Instance,
			HitFrame = CFrame.new(result.Position),
			HitNormal = result.Normal,
			SensedMaterial = result.Material,
		}
	end
	-- Floor mode casts straight down from the part, SearchDistance studs, past the
	-- part's model, as the Humanoid's floor check looks down; Roblox does not
	-- document the Humanoid's floor test, so this is one ray from the part's center.
	local function floor(o, part)
		local world = part:FindFirstAncestorOfClass("Workspace")
		local reach = math.max(o.SearchDistance, 0)
		local result = reach > 0 and world:Raycast(part.Position, V(0, -reach, 0), params(part))
		return if result then hitValues(result) else NONE
	end
	-- Ladder mode looks along the part's LookVector, SearchDistance studs, with probes
	-- half a stud apart from LadderSearchOffset below the part up to
	-- LadderSearchHeight - LadderSearchOffset above it. A TrussPart is climbable at
	-- once; other parts need two rungs with a gap between them, as the simulator's
	-- Humanoid ladder test does.
	local function ladder(o, part)
		local world = part:FindFirstAncestorOfClass("Workspace")
		local reach = math.max(o.SearchDistance, 0)
		local look = part.CFrame.LookVector
		look = V(look.X, 0, look.Z)
		if reach <= 0 or look.Magnitude < 1e-6 then
			return NONE
		end
		look = look.Unit * reach
		local offset = math.max(o.LadderSearchOffset, 0)
		local bottom = part.Position.Y - offset
		local top = part.Position.Y + math.max(o.LadderSearchHeight, 0) - offset
		local p = params(part)
		local first, runs, last = nil, 0, false
		local y = bottom
		while y <= top + 1e-6 do
			local result = world:Raycast(V(part.Position.X, y, part.Position.Z), look, p)
			if result and math.abs(result.Normal.Y) < 0.3 and result.Instance:IsA("BasePart") then
				if result.Instance:IsA("TrussPart") then
					return hitValues(result)
				end
				first = first or result
				if not last then
					runs += 1
				end
				last = true
			else
				last = false
			end
			y += 0.5
		end
		return if first and runs >= 2 then hitValues(first) else NONE
	end
	-- A BuoyancySensor checks its part's box, at its corners, edge and face centers
	-- and center, against terrain water: TouchingSurface when any point is in water,
	-- and FullySubmerged when all are and so is the point a voxel above its top.
	local function buoyancy(part)
		local cf, half = part.CFrame, part.Size / 2
		local inside, total = 0, 0
		for x = -1, 1 do
			for y = -1, 1 do
				for z = -1, 1 do
					total += 1
					if host.inWater(cf * (half * V(x, y, z))) then
						inside += 1
					end
				end
			end
		end
		local top = cf * V(0, half.Y, 0)
		return {
			TouchingSurface = inside > 0,
			FullySubmerged = inside == total and host.inWater(top + V(0, 4, 0)),
		}
	end
	local function sense(o)
		local part = holder(o)
		if o:IsA("BuoyancySensor") then
			if part then
				publish(o, buoyancy(part))
			elseif o.Parent then
				publish(o, { TouchingSurface = false, FullySubmerged = false })
			end
		elseif not part then
			-- One outside any part keeps what a script gave it.
			if o.Parent then
				publish(o, NONE)
			end
		elseif o.SensorMode == Enum.SensorMode.Ladder then
			publish(o, ladder(o, part))
		else
			publish(o, floor(o, part))
		end
	end
	local busy = {}
	-- With OnRead, reading an output senses first.
	local function reader(key, default)
		return function(o)
			if o.UpdateType == Enum.SensorUpdateType.OnRead and not busy[o] then
				busy[o] = true
				local ok, err = pcall(sense, o)
				busy[o] = nil
				if not ok then
					error(err, 0)
				end
			end
			local ok, v = pcall(raw, o, key)
			if ok then
				return v
			end
			return default
		end
	end
	-- A script's write sets the output, and the change signal fires once it lands;
	-- the next OnRead reading senses again.
	local written = {}
	local function writer(key)
		return function(o, v)
			local ok, old = pcall(raw, o, key)
			if not ok or old ~= v then
				written[o] = true
			end
		end
	end
	for class, keys in OUTPUTS do
		local entries = {}
		for _, key in keys do
			entries[key] = { reader(key, NONE[key] or false), writer(key) }
			local prev = host.afterWrite[key]
			host.afterWrite[key] = function(o, ...)
				if prev then
					prev(o, ...)
				end
				if written[o] then
					written[o] = nil
					changed(o)
				end
			end
		end
		derive(class, entries)
	end
	-- Sense is deprecated: it senses at once, whatever UpdateType says.
	method("SensorBase", "Sense", function(o)
		if o:IsA("ControllerPartSensor") or o:IsA("BuoyancySensor") then
			sense(o)
		end
	end)
	host.fluids(host, env, holder)
end
