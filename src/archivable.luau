-- What Archivable = false leaves out of a clone: an instance that is not archivable
-- clones to nil, and one inside what is cloned is missing from the copy, with all it
-- holds. What pointed at it in the original goes on pointing at the original. A
-- player's character is not archivable, on the server or on clients.
return function(host)
	-- The instances that are not archivable, but for a character's Status.
	local off = host.byObject()
	local REFS = {
		{ "Model", "PrimaryPart" },
		{ "ObjectValue", "Value" },
		{ "JointInstance", "Part0", "Part1" },
		{ "WeldConstraint", "Part0", "Part1" },
		{ "NoCollisionConstraint", "Part0", "Part1" },
		{ "Constraint", "Attachment0", "Attachment1" },
		{ "Beam", "Attachment0", "Attachment1" },
		{ "Trail", "Attachment0", "Attachment1" },
		{ "GuiBase3d", "Adornee" },
		{ "BillboardGui", "Adornee" },
		{ "SurfaceGui", "Adornee" },
		{ "Highlight", "Adornee" },
	}
	local before = host.afterWrite.Archivable
	host.afterWrite.Archivable = function(o, value, ...)
		if before then
			before(o, value, ...)
		end
		if o.ClassName ~= "Status" then
			host.keep(off, o, if value == false then true else nil)
		end
	end
	local function holds(o, copy)
		local all, n = host.eachKept(off), 0
		for _ in all do
			n += 1
		end
		if n > 30 then
			-- Looking at what was cloned is the shorter way.
			if not host.rawGet(copy, "Archivable") then
				return true
			end
			for _, d in copy:GetDescendants() do
				if not host.rawGet(d, "Archivable") then
					return true
				end
			end
			return false
		end
		for held in all do
			if held == o or held:IsDescendantOf(o) then
				return true
			end
		end
		return false
	end
	-- A clone made with everything, whose children are still in the original's order.
	local function pair(o, copy, map)
		map[copy] = o
		local twins = copy:GetChildren()
		for i, child in o:GetChildren() do
			if twins[i] then
				pair(child, twins[i], map)
			end
		end
	end
	local clone = host.clone
	function host.cloneWhole(o, ...)
		local copy = clone(o, ...)
		if copy and holds(o, copy) then
			local map = {}
			pair(o, copy, map)
			for twin in map do
				if twin.ClassName ~= "Status" and not twin.Archivable then
					host.keep(off, twin, true)
				end
			end
		end
		return copy
	end
	-- What is copied whatever its Archivable says, which the copies then are.
	function host.cloneAnyway(o)
		local copy = clone(o)
		if copy then
			copy.Archivable = true
			for _, d in copy:GetDescendants() do
				if not d.Archivable then
					d.Archivable = true
				end
			end
		end
		return copy
	end
	local function drop(copy, map)
		local gone = {}
		local function walk(o)
			for _, child in o:GetChildren() do
				if child.Archivable then
					walk(child)
				else
					gone[child] = map[child]
					for _, d in child:GetDescendants() do
						gone[d] = map[d]
					end
				end
			end
		end
		walk(copy)
		for twin in map do
			if gone[twin] then
				continue
			end
			for _, item in REFS do
				if twin:IsA(item[1]) then
					for i = 2, #item do
						local to = twin[item[i]]
						if to and gone[to] then
							twin[item[i]] = gone[to]
						end
					end
				end
			end
		end
		for twin in gone do
			twin:Destroy()
		end
	end
	local function still(h)
		for _, name in { "PlatformStand", "Sit", "Jump" } do
			if h[name] then
				h[name] = false
			end
		end
		for _, name in { "TargetPoint", "WalkToPoint" } do
			if h[name] ~= Vector3.zero then
				h[name] = Vector3.zero
			end
		end
	end
	function host.clone(...)
		local o = ...
		local class = typeof(o) == "Instance" and o.ClassName
		if class == "DataModel" then
			error("Game cannot be cloned", 0)
		elseif class == "Terrain" then
			error("Cannot Clone() Terrain", 0)
		elseif class and select(2, host.classInfo(class)) then
			error(`{class} cannot be cloned`, 0)
		end
		if o ~= nil and typeof(o) == "Instance" and not o.Archivable then
			return nil
		end
		local copy = clone(...)
		if copy and holds(o, copy) then
			local map = {}
			pair(o, copy, map)
			drop(copy, map)
		end
		if copy and host.anyStatus then
			if copy:FindFirstChildWhichIsA("Status", true) then
				for _, d in copy:GetDescendants() do
					if d.ClassName == "Status" then
						d:Destroy()
					end
				end
			end
		end
		-- What a humanoid is doing is not saved, so its copy does nothing.
		if copy then
			if o:IsA("Humanoid") then
				still(copy)
			elseif o:FindFirstChildWhichIsA("Humanoid", true) then
				for _, d in copy:GetDescendants() do
					if d:IsA("Humanoid") then
						still(d)
					end
				end
			end
		end
		return copy
	end
end
