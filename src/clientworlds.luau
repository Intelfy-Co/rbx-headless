-- What each client has of its own in the world. A client sees the server's parts by
-- its copies of them. Parts its scripts made, and copies whose place, shape or
-- collision they changed, are its own: they have entries of their own in the spatial
-- index, which only that client's view shows, and the server's part under a changed
-- copy is hidden from it. A client's view is what its queries, its touches, its loose
-- parts and its own character meet.
return function(host, world, ids, parts, isPart, newId, stats, mark)
	local own = { ids = {}, parts = {}, views = {} }
	-- Looked up like the server's, but not listed with them.
	setmetatable(ids, { __index = own.ids })
	setmetatable(parts, { __index = own.parts })
	host.own = own
	local get = host.rawGet
	-- [copy] = the server's instance, for every client.
	local copies = {}
	host.copies = copies
	-- [copy] = {[key] = true} for what a client's script changed, until the server's
	-- next change to it, and [original] = the copies changed so.
	local overrides, changedCopies = {}, {}
	local KEYS = { CFrame = true, Size = true, Shape = true, CanCollide = true, CanQuery = true, CollisionFidelity = true, Anchored = true }
	-- The server's id each changed copy hides.
	local hiding = {}
	-- Copies a client's script took out of its Workspace, and the client of each copy.
	local absent = {}
	-- [original] = {[copy] = true} for those the index had no entry for yet.
	local unlisted = {}
	host.holders = setmetatable({}, { __mode = "k" })
	-- [instance] = the client whose script made it, while it is in that Workspace.
	local home = {}
	own.home = home

	function host.viewOf(ws)
		local c = ws ~= world and host.contextOf and host.contextOf(ws)
		return if c then c.view else 0
	end
	-- Runs an index query as the holder of a Workspace sees the world.
	function host.viewed(ws, fn, ...)
		if not host.anyClient then
			return fn(...)
		end
		local was = host.look(host.viewOf(ws))
		local found = table.pack(pcall(fn, ...))
		host.look(was)
		if not found[1] then
			error(found[2], 0)
		end
		return table.unpack(found, 2, found.n)
	end
	-- The client in whose Workspace, and no WorldModel in it, an instance is.
	local function clientAround(o)
		local ws = o.Parent and host.worldRootOf(o)
		if not ws or ws == world or ws.ClassName ~= "Workspace" or not host.contextOf then
			return nil
		end
		return host.contextOf(ws)
	end

	function host.overridden(p, key)
		local original = copies[p]
		if not original or not KEYS[key] or not isPart(p) then
			return
		end
		local keys = overrides[p]
		if not host.replicating and get(p, key) ~= get(original, key) then
			if not keys then
				keys = {}
				overrides[p] = keys
				changedCopies[original] = changedCopies[original] or {}
				table.insert(changedCopies[original], p)
			end
			keys[key] = true
		elseif keys and keys[key] then
			keys[key] = nil
			if not next(keys) then
				overrides[p] = nil
				local list = changedCopies[original]
				table.remove(list, table.find(list, p))
				if #list == 0 then
					changedCopies[original] = nil
				end
			end
		else
			return
		end
		mark(p)
	end
	-- A body falls apart on the client that simulates it, while the server keeps it
	-- whole. The client's copies of its parts are then loose parts of the client's own,
	-- until the server has them back.
	local strays = setmetatable({}, { __mode = "k" })
	function host.astray(p)
		return strays[p] ~= nil
	end
	function host.stray(c, model)
		local copy = c.forward[model]
		if not copy then
			return
		end
		for _, p in copy:GetDescendants() do
			local original = isPart(p) and copies[p]
			if original and not get(original, "Anchored") then
				host.replicating = true
				host.place(p, original.CFrame)
				host.replicating = nil
				if overrides[p] then
					overrides[p] = nil
					local list = changedCopies[original]
					table.remove(list, table.find(list, p))
				end
				strays[p], copies[p] = original, nil
				local id = rawget(ids, original)
				if id and not hiding[p] then
					host.hide(c.view, id, true)
					hiding[p] = { c.view, id }
				end
				home[p] = c
				c.held = (c.held or 0) + 1
				c.holds = c.holds or {}
				c.holds[p] = c.held
				host.simulationOf(c).regroup()
				mark(p)
			end
		end
	end
	function host.unstray(c, model)
		local copy = c.forward[model]
		for _, p in if copy then copy:GetDescendants() else {} do
			local original = strays[p]
			if original then
				strays[p], copies[p] = nil, original
				own.leave(p)
				own.forget(p)
				host.replicating = true
				host.place(p, original.CFrame)
				host.replicating = nil
				mark(p)
			end
		end
	end
	function host.keeps(p, key)
		if strays[p] then
			return true
		end
		local keys = overrides[p]
		return keys ~= nil and keys[key] == true
	end
	-- A client simulates what it owns: its character, and the loose parts that are its
	-- player's. Where its scripts put those, and how fast, holds on the server too,
	-- unless on the client they are held still, by an anchored part it joined them to or
	-- by Anchored itself. Then they stay where they are on the server until let go.
	-- Returns the server's part for a copy so moved.
	function host.carries(p)
		if not isPart(p) then
			return nil
		end
		local original = host.owned(p)
		if original == nil or original == p or not copies[p] or get(original, "Anchored") or host.grounded(p) then
			return nil
		end
		return original
	end
	-- Whether the client's own placing of a part stands against the server's older one.
	function host.leads(p, key)
		if strays[p] then
			return key == "CFrame" or key == "AssemblyLinearVelocity" or key == "AssemblyAngularVelocity"
		end
		return key == "CFrame" and host.keeps(p, key) and host.carries(p) ~= nil
	end
	-- [root] = true for the server's assemblies held so.
	local withheld = {}
	function host.withheld(part)
		return next(withheld) ~= nil and withheld[host.assembly(part)] == true
	end
	-- Hands over what was let go since, and notes what is held. Runs before each step.
	function host.settleOwned()
		if not next(overrides) and not next(withheld) and not next(absent) then
			return
		end
		local now, moved = {}, {}
		-- One given to a player whose client destroyed it moves for nobody.
		for p in absent do
			local original = copies[p]
			if not original or host.isDestroyed(original) then
				absent[p] = nil
			elseif host.away(original) then
				now[host.assembly(original)] = true
			end
		end
		for p, keys in overrides do
			-- Whose a part is takes longer to tell than whether the server's is anchored.
			local source = copies[p]
			if
				not source
				or not (keys.CFrame or keys.Anchored)
				or host.isDestroyed(p)
				or get(source, "Anchored")
				or not p.Parent
			then
				continue
			end
			local original = host.owned(p)
			if original and original ~= p and not get(original, "Anchored") then
				if host.grounded(p) then
					now[host.assembly(original)] = true
				elseif keys.CFrame then
					table.insert(moved, { p, original })
				end
			end
		end
		-- Of an assembly only its root is sent, and the server's joints place the rest: where
		-- a client's own turn of a joint puts a part stays the client's. Parts that the
		-- server does not hold to the root go by themselves.
		local led = {}
		for _, m in moved do
			local top = host.rootAlong(m[1])
			m.root = copies[top]
			if top == m[1] and host.assemblyParts(m[2])[2] then
				local move = get(top, "CFrame") * get(m[2], "CFrame"):Inverse()
				if get(top, "CFrame") ~= get(m[2], "CFrame") then
					for _, q in host.assemblyParts(m[2]) do
						if q ~= m[2] then
							host.place(q, move * get(q, "CFrame"), true)
						end
					end
				end
			end
			led[m] = top ~= m[1] and m.root ~= nil and host.assembly(m[2]) == host.assembly(m.root)
		end
		for _, m in moved do
			if led[m] then
				continue
			end
			host.place(m[2], get(m[1], "CFrame"), true)
			host.replicating = true
			host.overridden(m[1], "CFrame")
			host.replicating = nil
		end
		local differ = false
		for root in now do
			differ = differ or not withheld[root]
		end
		for root in withheld do
			differ = differ or not now[root]
		end
		if differ then
			withheld = now
			host.loosen()
		end
	end

	local function unhide(p)
		local hidden = hiding[p]
		if hidden then
			host.hide(hidden[1], hidden[2], false)
			hiding[p] = nil
		end
	end
	local function forget(p)
		local id = own.ids[p]
		if id then
			host.remove(id)
			own.ids[p], own.parts[id], own.views[id] = nil, nil, nil
			stats.parts -= 1
		end
	end
	own.forget = forget
	function host.disown(p)
		forget(p)
		if not absent[p] then
			unhide(p)
		end
	end
	-- Brings a client's own part, or its changed copy, up to date in the index, and
	-- returns whether the part is one.
	local function update(p)
		local original = copies[p]
		local keys = overrides[p]
		if original and not keys then
			if not absent[p] then
				unhide(p)
			end
			return false
		end
		local c = clientAround(p)
		if not c then
			return false
		end
		if original then
			local id = rawget(ids, original)
			local hidden = hiding[p]
			if hidden and hidden[2] ~= id then
				unhide(p)
			end
			if id and not hiding[p] then
				host.hide(c.view, id, true)
				hiding[p] = { c.view, id }
			end
		end
		if not (host.brute or p.CanQuery or p.CanCollide) then
			forget(p)
			return true
		end
		local id = own.ids[p]
		if not id then
			id = newId()
			own.ids[p], own.parts[id], own.views[id] = id, p, c.view
			stats.parts += 1
		end
		-- What the client left alone is where the server has it.
		local cf = if original and not keys.CFrame then original.CFrame else p.CFrame
		local size = if original and not keys.Size then original.Size else p.Size
		local body = p.CanCollide and host.embodied(original or p)
		host.upsert(id, cf, size, host.shapeKind(p), p.CanCollide and not body, c.view, body)
		host.paintPart(id, p)
		return true
	end
	host.updateOwn = update
	-- One of the server's parts got its entry: clients that took it out do not meet it.
	function host.listed(original, id)
		local list = unlisted[original]
		unlisted[original] = nil
		for copy, view in list or {} do
			if absent[copy] and not hiding[copy] then
				host.hide(view, id, true)
				hiding[copy] = { view, id }
			end
		end
	end
	-- A part the server moved takes the copies that clients changed with it.
	function host.updateCopies(original)
		for _, copy in changedCopies[original] or {} do
			update(copy)
		end
	end
	function host.markOwn()
		for _, list in changedCopies do
			for _, p in list do
				mark(p)
			end
		end
		for o in home do
			if isPart(o) then
				mark(o)
			end
		end
	end

	-- The instances a client made that its physics needs, in the order they came.
	local function interesting(o)
		return isPart(o)
			or o:IsA("JointInstance")
			or o:IsA("Constraint")
			or o:IsA("BodyMover")
			or o.ClassName == "WeldConstraint"
			or o.ClassName == "NoCollisionConstraint"
			or o.ClassName == "Attachment"
			or o.ClassName == "Humanoid"
	end
	local function leave(o)
		local c = home[o]
		home[o] = nil
		c.holds[o] = nil
		host.simulationOf(c).regroup(o)
	end
	function own.leave(o)
		if home[o] then
			leave(o)
		end
	end
	function host.adopt(o, before)
		if not host.anyClient then
			return
		end
		local parent = o.Parent
		local ws = parent and (if parent.ClassName == "Workspace" then parent else parent:FindFirstAncestorOfClass("Workspace"))
		local c = ws and ws ~= world and host.contextOf(ws)
		if not c and not (before and host.contextOf(before)) and not home[o] then
			return
		end
		local function each(d)
			if copies[d] then
				local holder = isPart(d) and host.holders[d]
				if holder and not host.replicating then
					local id = rawget(ids, copies[d])
					absent[d] = if c == holder then nil else true
					if absent[d] and not hiding[d] then
						if id then
							host.hide(holder.view, id, true)
							hiding[d] = { holder.view, id }
						else
							unlisted[copies[d]] = unlisted[copies[d]] or {}
							unlisted[copies[d]][d] = holder.view
						end
					elseif not absent[d] and not overrides[d] then
						unhide(d)
					end
				end
				return
			end
			if home[d] and home[d] ~= c then
				leave(d)
			end
			if c and not home[d] and interesting(d) then
				home[d] = c
				c.held = (c.held or 0) + 1
				c.holds = c.holds or {}
				c.holds[d] = c.held
				host.simulationOf(c).regroup(d)
				if d.ClassName == "Humanoid" or d.Name == "HumanoidRootPart" then
					host.arrive(d)
				end
			end
		end
		each(o)
		for _, d in o:GetDescendants() do
			each(d)
		end
	end
	-- A client's own instances, oldest first.
	function host.held(c)
		local list = {}
		for o in c.holds or {} do
			table.insert(list, o)
		end
		table.sort(list, function(a, b)
			return c.holds[a] < c.holds[b]
		end)
		return list
	end
	-- Each client's rigid bodies, from its first instance of its own.
	function host.simulationOf(c)
		if not c.simulation then
			c.simulation = host.simulate(c.game:GetService("Workspace"), host.newDynamics(), c)
		end
		return c.simulation
	end
	-- The index ids of a client's own parts within its copy of a character, which the
	-- character passes through as it does its other parts.
	function host.ownWithin(c, model, given)
		local out = given
		local copy = c.forward[model]
		for _, p in if copy then host.partsIn(copy) else {} do
			local id = own.ids[p]
			if id and own.views[id] == c.view and p.CanCollide then
				out = if out == given then table.clone(given or {}) else out
				table.insert(out, id)
			end
		end
		return out
	end
end
