-- Attributes that hold an instance. SetAttribute takes one and GetAttribute gives
-- back an InstanceHandle, whose Get returns it. Roblox does not document them; this
-- follows Studio's answers on 2026-12-22. The instance model has no such attribute,
-- so handles are kept here, by instance and name.
return function(host, env)
	local raw = host.rawGet
	local getAttribute, getAttributes, copyTree = raw(game, "GetAttribute"), raw(game, "GetAttributes"), raw(game, "Clone")
	local function clone(o)
		local copy = copyTree(o)
		if copy then
			host.noteTrees(o, copy)
			host.mendRefs(o, copy)
		end
		return copy
	end
	local held = {}
	local make, state
	-- A client's handle finds its own copy of the server's instance when asked.
	local function target(s)
		if s.find then
			return s.find(s.instance)
		end
		return s.instance
	end
	local function read(...)
		local handle = ...
		local s = state(handle)
		if not s then
			error(
				if handle == nil
					then "missing argument #1 to 'Get' (InstanceHandle expected)"
					else `invalid argument #1 to 'Get' (InstanceHandle expected, got {env.typeof(handle)})`,
				2
			)
		end
		return target(s)
	end
	-- Waits for the instance to reach this client, up to a time if given. A handle of
	-- nothing answers at once.
	local function wait(...)
		local handle, timeout = ...
		local s = state(handle)
		if not s then
			error(
				if handle == nil
					then "missing argument #1 to 'Wait' (InstanceHandle expected)"
					else `invalid argument #1 to 'Wait' (InstanceHandle expected, got {env.typeof(handle)})`,
				2
			)
		elseif timeout ~= nil and type(timeout) ~= "number" then
			error(`invalid argument #2 (number expected, got {env.typeof(timeout)})`, 2)
		elseif timeout and not (timeout > 0) then
			error("illegal argument #2 (timeOut must be greater than 0)", 0)
		end
		local waited = 0
		while s.instance and not target(s) and waited < (timeout or math.huge) do
			waited += env.task.wait()
		end
		return target(s)
	end
	make, state = host.datatype("InstanceHandle", {
		index = function() end,
		eq = function(a, b)
			return target(a) == target(b)
		end,
		tostring = function(s)
			local o = target(s)
			return if o then o.Name else "nil"
		end,
	})
	local function unknown(_, k)
		error(`{tostring(k)} is not a valid member of InstanceHandle`, 0)
	end
	local sample = make({})
	host.wrapIndex(sample, function()
		return function(handle, k)
			return if k == "Get" then read elseif k == "Wait" then wait else unknown(handle, k)
		end
	end)
	host.wrapIndex(sample, function()
		return unknown
	end, "__newindex")
	env.InstanceHandle = table.freeze({
		new = function(o)
			if o ~= nil and typeof(o) ~= "Instance" then
				error("InstanceHandle.new expects an Instance argument", 0)
			end
			return make({ instance = o })
		end,
	})

	-- The handle SetAttribute stores for a value, or nil when it is another type.
	function host.handleOf(v)
		if typeof(v) == "Instance" then
			return make({ instance = v })
		end
		return if state(v) then v else nil
	end
	function host.holdHandle(o, name, handle)
		local own = held[o]
		if handle then
			if not own then
				own = {}
				held[o] = own
			end
			own[name] = handle
		elseif own then
			own[name] = nil
			if not next(own) then
				held[o] = nil
			end
		end
	end
	-- A server value as a client's attribute: find maps the server's instance to its copy.
	function host.clientHandle(v, find)
		local s = state(v)
		return if s then make({ instance = s.instance, find = find }) else v
	end
	function host.getAttribute(...)
		local o, name = ...
		local own = o ~= nil and held[o]
		return own and own[name] or getAttribute(...)
	end
	function host.getAttributes(...)
		local o, all = (...), getAttributes(...)
		for name, handle in held[o] or {} do
			all[name] = handle
		end
		return all
	end

	-- A clone's handles lead to the clone's own copies of what was cloned with it.
	local function pairUp(o, copy, map)
		map[o] = copy
		local copies, at = copy:GetChildren(), 1
		for _, child in o:GetChildren() do
			local twin = copies[at]
			if twin and twin.Name == child.Name and twin.ClassName == child.ClassName then
				pairUp(child, twin, map)
				at += 1
			end
		end
	end
	local function carry(map)
		for o, copy in map do
			for name, handle in held[o] or {} do
				local s = state(handle)
				local to = s and s.instance and map[s.instance]
				host.holdHandle(copy, name, if to then make({ instance = to }) else handle)
			end
		end
	end
	function host.clone(...)
		local o, copy = (...), clone(...)
		if copy then
			host.carryFits(o, copy)
		end
		if copy and next(held) then
			local map = {}
			pairUp(o, copy, map)
			carry(map)
		end
		if copy and (o:IsA("StyleBase") or o:IsA("StyleQuery") or o:FindFirstChildWhichIsA("StyleBase", true) or o:FindFirstChildWhichIsA("StyleQuery", true)) then
			local map = {}
			pairUp(o, copy, map)
			for from, to in map do
				if from:IsA("StyleBase") or from:IsA("StyleQuery") then
					host.carryStyles(from, to)
				end
			end
		end
		if copy and host.regrouped then
			local map = {}
			pairUp(o, copy, map)
			for from, to in map do
				if from:IsA("BasePart") then
					host.copyGroup(from, to)
				end
			end
		end
		if copy then
			host.cloneWelds(o, copy)
		end
		return copy
	end
	local copyInstance = host.copyInstance
	function host.copyInstance(o)
		local copy = copyInstance(o)
		for name, handle in held[o] or {} do
			host.holdHandle(copy, name, handle)
		end
		return copy
	end
end
