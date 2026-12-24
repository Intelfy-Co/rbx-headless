-- Whose world a loose part meets. In Studio the player that owns a part simulates it, so
-- it lies on what that player's client has there: the ground and the parts that the
-- client's scripts made or changed, and not what they took away. Here the server moves
-- every loose part, so its world also holds what is a client's own, for the parts that
-- the client owns alone, and lets those through what the client does not have.
--
-- `sim` gives the server's world: `static(id, solid)` adds or takes away a fixed
-- collider, `free(p)` tells whether a part is in no body and no character.
return function(host, D, parts, terrainParts, sim)
	local own = host.own
	-- [view] = {[id] = true}: the server's things that the view does not show, what
	-- changed for it since the last step, and its own things that are in the world.
	local hidden, touched, placed, let = {}, {}, {}, {}
	-- [view] = true for those that own a loose part and have a world of their own.
	local used = {}
	local function mark(view, id)
		local list = touched[view]
		if not list then
			list = {}
			touched[view] = list
		end
		list[id] = true
	end
	-- `fresh` says that a client's world came to differ.
	local sides, seen = { fresh = false }, {}
	function sides.touch(view, id)
		if used[view] then
			mark(view, id)
		elseif not seen[view] then
			seen[view], sides.fresh = true, true
		end
	end
	local hide = host.hide
	function host.hide(view, id, gone)
		hide(view, id, gone)
		hidden[view] = hidden[view] or {}
		hidden[view][id] = gone or nil
		if used[view] or not terrainParts[id] then
			sides.touch(view, id)
		end
	end
	-- Whether a client's world is not the server's: its scripts wrote terrain, or made,
	-- moved or took away parts.
	local function differs(view)
		if host.ownTerrain(view) then
			return true
		end
		for id in hidden[view] or {} do
			if not terrainParts[id] then
				return true
			end
		end
		for id, v in own.views do
			if v == view and not terrainParts[id] then
				return true
			end
		end
		return false
	end
	local function use(view)
		used[view] = true
		for id in hidden[view] or {} do
			mark(view, id)
		end
		for id, v in own.views do
			if v == view then
				mark(view, id)
			end
		end
	end
	-- Brings the world up to date with what changed for the clients.
	function sides.settle()
		if not next(touched) then
			return
		end
		local only, without = {}, {}
		for view, list in touched do
			local ground, player = host.ownTerrain(view)
			local mine, through = placed[view] or {}, let[view] or {}
			placed[view], let[view] = mine, through
			for id in list do
				local terrain, p = terrainParts[id], parts[id]
				-- One of its own.
				local solid = false
				if used[view] and own.views[id] == view then
					if terrain then
						solid = ground and terrain ~= Enum.Material.Water
					else
						local original = host.copies[p]
						solid = p.CanCollide and sim.free(p) and not (original and not sim.free(original))
					end
				end
				if solid then
					only[id], mine[id] = view, true
					sim.static(id, true)
				elseif mine[id] then
					only[id], mine[id] = 0, nil
					sim.static(id, false)
				end
				-- One of the server's.
				local gone = used[view] and hidden[view] ~= nil and hidden[view][id] == true
				if gone and terrain then
					gone = ground
				elseif gone and p and not sim.free(p) then
					-- A loose part is where it is for both, unless the client's is not solid.
					local copy = player and host.clientCopy(player, p)
					gone = not (copy and copy:IsDescendantOf(host.contextOf(copy).game) and copy.CanCollide)
				end
				if gone ~= (through[id] == true) then
					through[id] = gone or nil
					table.insert(without, { id, view, if gone then 1 else 0 })
				end
			end
		end
		table.clear(touched)
		if next(only) or next(without) then
			D.sides(only, without)
		end
	end
	-- Notes whose each loose body is.
	function sides.share(bodies)
		sides.fresh = false
		if not host.anyClient then
			return
		end
		local now, known = {}, {}
		for _, body in bodies do
			local root = body.parts[1]
			local player = host.ownerOf(host.assembly(root), root)
			local view = player and host.clientView(player) or 0
			if view ~= 0 then
				if known[view] == nil then
					known[view] = differs(view)
				end
				if known[view] then
					now[view] = true
				else
					view = 0
				end
			end
			if view ~= (body.view or 0) then
				body.view = view
				D.owner(body.key, view)
			end
		end
		for view in now do
			if not used[view] then
				use(view)
			end
		end
		for view in used do
			if not now[view] then
				used[view] = nil
				for _, list in { placed[view] or {}, let[view] or {} } do
					for id in list do
						mark(view, id)
					end
				end
			end
		end
	end
	return sides
end
