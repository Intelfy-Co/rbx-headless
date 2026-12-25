-- Which parts of the Workspace each client holds while StreamingEnabled is on, as
-- measured in Studio on 2026-12-23. The world is cut into regions, cubes of 64 studs.
-- A client loads the regions within StreamingTargetRadius of a focus, counted in whole
-- regions along each axis, and holds a part while it touches a loaded region. With the
-- Opportunistic StreamOutBehavior a region unloads once it is farther from the main
-- focus than half as far again, and than one region more; otherwise regions stay. When
-- the main focus jumps out of what it loaded, the regions next to where it was stay
-- another 5 seconds, and so do those that RequestStreamAroundAsync asks for. Without a
-- focus nothing changes.
--
-- An anchored part touches the regions of its world-aligned box, a loose one those of
-- the cube around its bounding sphere. Loose parts joined by joints and constraints come
-- together, and bring the anchored parts they are joined to, but an anchored part brings
-- nothing. The parts of an Atomic model count as one, and a Persistent model is always
-- held. A joint inside a part comes and goes with the loose parts it joins, wherever
-- that part is.
return function(host, game, headless, persistsFor, ofCharacter)
	local world = game:GetService("Workspace")
	local SIZE, EDGE, HOLD, MOST = 64, 0.005, 5, 10000
	local ATOMIC = { Atomic = true, PersistentPerPlayer = true, Persistent = true }
	-- The constraints that join what they connect into one mechanism.
	local JOINS = {
		BallSocketConstraint = true,
		HingeConstraint = true,
		PrismaticConstraint = true,
		CylindricalConstraint = true,
		RodConstraint = true,
		RopeConstraint = true,
		SpringConstraint = true,
		TorsionSpringConstraint = true,
		UniversalConstraint = true,
		PlaneConstraint = true,
		AnimationConstraint = true,
	}
	-- These belong to the one loose part they pull, but join nothing.
	local PULLS = { AlignPosition = true, AlignOrientation = true }
	local PLACES = { CFrame = true, Position = true, Orientation = true, Rotation = true, Size = true }
	local LINKS = {
		Anchored = true,
		Part0 = true,
		Part1 = true,
		Attachment0 = true,
		Attachment1 = true,
		Enabled = true,
		ModelStreamingMode = true,
	}
	local regions = {}

	-- An array that knows where each member is.
	local function bag()
		return { at = {} }
	end
	local function put(list, item)
		if not list.at[item] then
			table.insert(list, item)
			list.at[item] = #list
		end
	end
	local function drop(list, item)
		local i = list.at[item]
		if i then
			local last = list[#list]
			list[i], list.at[last] = last, i
			list[#list], list.at[item] = nil, nil
		end
	end

	-- The parts in the Workspace, the regions each touches, and the parts of each region.
	local parts, spans, cells, used = bag(), {}, {}, bag()
	local dirty, forced, left = bag(), {}, {}
	local states = {}
	local function isPart(o)
		return o:IsA("BasePart") and o.ClassName ~= "Terrain"
	end
	local function isAtomic(o)
		return o:IsA("Model") and ATOMIC[o.ModelStreamingMode.Name] == true
	end
	local function isLink(o)
		return JOINS[o.ClassName]
			or PULLS[o.ClassName]
			or o:IsA("JointInstance")
			or o.ClassName == "WeldConstraint"
			or o.ClassName == "RigidConstraint"
	end
	local function region(v)
		return math.floor(v.X / SIZE), math.floor(v.Y / SIZE), math.floor(v.Z / SIZE)
	end
	local function key(x, y, z)
		return ((x + 65536) * 131072 + y + 65536) * 131072 + z + 65536
	end
	local function around(at, reach)
		local lo, hi = at - reach, at + reach
		if not (lo:Min(-hi):Abs().Magnitude < 4e6) then
			return nil
		end
		local x0, y0, z0 = region(lo)
		return { x0, y0, z0, region(hi) }
	end
	-- The regions a part's world-aligned box touches.
	local function boxed(p)
		local cf, half = p.CFrame, p.Size / 2
		local r, u, l = cf.RightVector * half.X, cf.UpVector * half.Y, cf.LookVector * half.Z
		return around(cf.Position, r:Abs() + u:Abs() + l:Abs() + Vector3.one * EDGE)
	end
	-- The regions a sphere's cube touches, unless they are too many.
	local function rounded(at, radius)
		local span = around(at, Vector3.one * (radius + EDGE))
		if span and (span[4] - span[1] + 1) * (span[5] - span[2] + 1) * (span[6] - span[3] + 1) > MOST then
			return nil
		end
		return span
	end
	-- A loose part on its own keeps the size it had when it was last freed or put in.
	local sizes = {}
	local function lone(p)
		sizes[p] = sizes[p] or p.Size
		return rounded(p.Position, sizes[p].Magnitude / 2) or boxed(p)
	end
	local function spanOf(p)
		if p.Anchored then
			sizes[p] = nil
			return boxed(p)
		end
		return lone(p)
	end
	-- Each region a span touches, in order, until fn returns true.
	local function each(span, fn)
		for x = span[1], span[4] do
			for y = span[2], span[5] do
				for z = span[3], span[6] do
					if fn(key(x, y, z), x, y, z) then
						return true
					end
				end
			end
		end
		return false
	end

	-- Whether a region is loaded: near enough to a focus, or loaded before and not yet
	-- too far. `snaps` are the places the foci had, in order.
	local function near(focus, x, y, z, r)
		return math.abs(x - focus.x) <= r and math.abs(y - focus.y) <= r and math.abs(z - focus.z) <= r
	end
	local function loaded(s, x, y, z)
		for i = #s.snaps, 1, -1 do
			local kept = s.grows
			for _, focus in ipairs(s.snaps[i]) do
				if near(focus, x, y, z, focus.load) then
					return true
				elseif not kept then
					kept = near(focus, x, y, z, focus.keep)
				end
			end
			if not kept then
				return false
			end
		end
		return false
	end

	-- Whether any region a group's box touches is loaded, given whether one was before.
	local function touches(s, box, was)
		local function overlap(focus, r)
			return box[1] <= focus.x + r
				and box[4] >= focus.x - r
				and box[2] <= focus.y + r
				and box[5] >= focus.y - r
				and box[3] <= focus.z + r
				and box[6] >= focus.z - r
		end
		local latest = s.snaps[#s.snaps] or {}
		for _, focus in ipairs(latest) do
			if overlap(focus, focus.load) then
				return true
			end
		end
		if was == false then
			return false
		elseif s.grows then
			for i = #s.snaps - 1, 1, -1 do
				for _, focus in ipairs(s.snaps[i]) do
					if overlap(focus, focus.load) then
						return true
					end
				end
			end
			return was == true
		end
		for _, focus in ipairs(latest) do
			local r = focus.keep
			if overlap(focus, r) then
				for x = math.max(box[1], focus.x - r), math.min(box[4], focus.x + r) do
					for y = math.max(box[2], focus.y - r), math.min(box[5], focus.y + r) do
						for z = math.max(box[3], focus.z - r), math.min(box[6], focus.z + r) do
							if loaded(s, x, y, z) then
								return true
							end
						end
					end
				end
			end
		end
		return false
	end
	local function reaches(s, boxes, was)
		for _, box in boxes or {} do
			if touches(s, box, was) then
				return true
			end
		end
		return false
	end

	local function check(s, p)
		put(s.check, p)
	end
	local function place(p, span)
		local was = spans[p]
		if was then
			each(was, function(k)
				local cell = cells[k]
				drop(cell, p)
				if #cell == 0 then
					cells[k] = nil
					drop(used, k)
					for _, s in states do
						s.loaded[k] = nil
					end
				end
			end)
		end
		spans[p] = span
		if span then
			put(parts, p)
			each(span, function(k, x, y, z)
				local cell = cells[k]
				if not cell then
					cell = bag()
					cell.x, cell.y, cell.z = x, y, z
					cells[k] = cell
					put(used, k)
					for _, s in states do
						s.loaded[k] = loaded(s, x, y, z)
					end
				end
				put(cell, p)
			end)
		end
	end

	-- Groups of parts that come together. `into` lists the anchored parts a group
	-- brings, `from` the groups that bring a part, and `owner` the group of a joint.
	-- A group is held while the box around its bodies touches a loaded region. A body is
	-- the loose parts of one assembly: the cube of the sphere around them all, or each
	-- part's own box if an anchored part holds them or that cube is too large.
	local links, atoms, owner, groups = bag(), bag(), {}, {}
	local function bodiesOf(g)
		local bodies, of = {}, {}
		for _, p in g.parts do
			if p:IsDescendantOf(world) and not ofCharacter(p) then
				local root = if p.Anchored then p else host.assembly(p)
				local body = of[root]
				if not body then
					body = { root = root, parts = {}, held = root.Anchored }
					of[root] = body
					table.insert(bodies, body)
				end
				table.insert(body.parts, p)
			end
		end
		for _, body in bodies do
			if #body.parts > 1 and not body.held then
				local frame, lo, hi = body.root.CFrame, nil, nil
				for _, p in body.parts do
					local cf, half = frame:ToObjectSpace(p.CFrame), p.Size / 2
					local r, u, l = cf.RightVector * half.X, cf.UpVector * half.Y, cf.LookVector * half.Z
					local reach = r:Abs() + u:Abs() + l:Abs()
					lo = if lo then lo:Min(cf.Position - reach) else cf.Position - reach
					hi = if hi then hi:Max(cf.Position + reach) else cf.Position + reach
					sizes[p] = nil
				end
				body.middle, body.radius = (lo + hi) / 2, (hi - lo).Magnitude / 2
			end
		end
		return bodies
	end
	local function boxesOf(g)
		g.bodies = g.bodies or bodiesOf(g)
		local boxes = {}
		for _, body in g.bodies do
			local whole = nil
			if body.radius then
				whole = rounded(body.root.CFrame * body.middle, body.radius)
			elseif not body.held then
				whole = lone(body.root)
			end
			if whole then
				table.insert(boxes, whole)
			else
				for _, p in body.parts do
					table.insert(boxes, boxed(p))
				end
			end
		end
		if #g.bodies > 1 and #boxes > 1 then
			local box = boxes[1]
			for n = 2, #boxes do
				for i = 1, 3 do
					box[i], box[i + 3] = math.min(box[i], boxes[n][i]), math.max(box[i + 3], boxes[n][i + 3])
				end
			end
			return { box }
		end
		return boxes
	end
	local function alike(a, b)
		if not a or not b or #a ~= #b then
			return false
		end
		for n, box in a do
			for i = 1, 6 do
				if box[i] ~= b[n][i] then
					return false
				end
			end
		end
		return true
	end
	local groupOf, from, empty, grouped, stale = {}, {}, {}, {}, false
	local function outermost(o)
		local top = nil
		while o and o ~= world do
			if isAtomic(o) then
				top = o
			end
			o = o.Parent
		end
		return top
	end
	local function regroup()
		stale = false
		for _, p in grouped do
			put(dirty, p)
			forced[p] = forced[p] or "group"
		end
		local parent, order = {}, {}
		local function find(p)
			if not parent[p] then
				parent[p] = p
				table.insert(order, p)
			end
			while parent[p] ~= p do
				p = parent[p]
			end
			return p
		end
		local units, edges, owned = {}, {}, {}
		groupOf, from, empty, grouped = {}, {}, {}, {}
		for i = #atoms, 1, -1 do
			if not isAtomic(atoms[i]) or not atoms[i]:IsDescendantOf(world) then
				drop(atoms, atoms[i])
			end
		end
		for _, model in ipairs(atoms) do
			if outermost(model.Parent) then
				continue
			end
			local first
			for _, p in model:GetDescendants() do
				if isPart(p) then
					local root = find(p)
					first = first or root
					parent[root] = find(first)
				end
			end
			if first then
				table.insert(units, { model, first })
			else
				table.insert(empty, model)
			end
		end
		for i = #links, 1, -1 do
			if not links[i]:IsDescendantOf(world) then
				drop(links, links[i])
			end
		end
		for _, link in ipairs(links) do
			local pull = PULLS[link.ClassName]
			local joint = not pull and not JOINS[link.ClassName]
			local a, b
			if link:IsA("Constraint") then
				a, b = host.attachmentPart(link.Attachment0), host.attachmentPart(link.Attachment1)
			else
				a, b = link.Part0, link.Part1
			end
			if
				not (a and b and a ~= b and a:IsDescendantOf(world) and b:IsDescendantOf(world))
				or (joint and not host.jointActive(link))
				or (not joint and not link.Enabled)
			then
				continue
			end
			if pull then
				if a.Anchored ~= b.Anchored then
					find(if a.Anchored then b else a)
					table.insert(owned, { link, if a.Anchored then b else a })
				end
			elseif not a.Anchored and not b.Anchored then
				parent[find(a)] = find(b)
				table.insert(owned, { link, a })
			elseif a.Anchored ~= b.Anchored then
				local loose, held = if a.Anchored then b else a, if a.Anchored then a else b
				-- A loose part between two anchored ones belongs to one of them.
				if not joint or host.assembly(loose) == held then
					find(loose)
					table.insert(edges, { loose, held })
					table.insert(owned, { link, loose })
				end
			end
		end
		local made = {}
		groups = {}
		for _, s in states do
			s.near = {}
		end
		for _, p in ipairs(order) do
			local root = find(p)
			local g = made[root]
			if not g then
				g = { parts = {}, units = {}, into = {}, links = {} }
				made[root] = g
				table.insert(groups, g)
			end
			table.insert(g.parts, p)
			table.insert(grouped, p)
			groupOf[p] = g
			put(dirty, p)
			forced[p] = forced[p] or "group"
		end
		for _, unit in units do
			table.insert(groupOf[unit[2]].units, unit[1])
		end
		local was = owner
		owner = {}
		for _, o in owned do
			if o[1]:FindFirstAncestorWhichIsA("BasePart") then
				owner[o[1]] = groupOf[o[2]]
				table.insert(groupOf[o[2]].links, o[1])
			end
		end
		for _, link in ipairs(links) do
			if was[link] and not owner[link] then
				for _, s in states do
					table.insert(s.freed, link)
				end
			end
		end
		for _, edge in edges do
			local g = groupOf[edge[1]]
			if groupOf[edge[2]] ~= g then
				table.insert(g.into, edge[2])
				from[edge[2]] = from[edge[2]] or {}
				table.insert(from[edge[2]], g)
			end
		end
	end

	-- What changed on the server since the last look.
	local function look(o)
		if isPart(o) then
			put(dirty, o)
			forced[o] = "parent"
			if groupOf[o] then
				stale = true
			end
		elseif isLink(o) then
			put(links, o)
			stale = true
		elseif o.ClassName == "Attachment" then
			stale = true
		elseif isAtomic(o) then
			put(atoms, o)
			stale = true
		end
	end
	-- Whether a change of this property, other than Parent, can matter here.
	function regions.minds(k)
		return PLACES[k] or LINKS[k] or k == "Character"
	end
	function regions.wake(o, k)
		-- A part outside the Workspace is looked at when it comes in.
		if k ~= "Parent" and o:IsA("BasePart") and not o:IsDescendantOf(world) then
			return
		elseif PLACES[k] then
			if o:IsA("BasePart") then
				put(dirty, o)
				local g = k == "Size" and groupOf[o]
				if g then
					g.bodies = nil
				end
			end
		elseif k == "Parent" then
			local gone = not o:IsDescendantOf(world)
			look(o)
			if gone then
				left[o] = true
			elseif not stale and outermost(o.Parent) then
				stale = true
			end
			for _, d in o:GetDescendants() do
				look(d)
				if gone then
					left[d] = true
				end
			end
		elseif LINKS[k] then
			stale = true
			if k == "Anchored" then
				sizes[o] = nil
				put(dirty, o)
			elseif isAtomic(o) then
				put(atoms, o)
			end
		elseif k == "Character" and o.Character then
			for _, d in o.Character:GetDescendants() do
				look(d)
			end
		end
	end
	local function index()
		if stale then
			regroup()
		end
		for _, s in states do
			for o in left do
				s.want[o] = nil
			end
		end
		table.clear(left)
		if #dirty == 0 then
			return
		end
		local list, why = dirty, forced
		dirty, forced = bag(), {}
		local moved = bag()
		for _, p in ipairs(list) do
			local span = nil
			local was = spans[p]
			local g = groupOf[p]
			if p:IsDescendantOf(world) and not ofCharacter(p) then
				put(parts, p)
				if g then
					put(moved, g)
				else
					span = spanOf(p)
				end
			else
				drop(parts, p)
				sizes[p] = nil
			end
			local same = was and span and true or was == span
			if was and span then
				for i = 1, 6 do
					same = same and was[i] == span[i]
				end
			end
			if not same then
				place(p, span)
			end
			if not same or why[p] then
				for _, s in states do
					check(s, p)
					s.why[p] = why[p]
				end
			end
		end
		for _, g in ipairs(moved) do
			local boxes = boxesOf(g)
			if not alike(boxes, g.boxes) then
				g.boxes = boxes
				for _, s in states do
					s.near[g] = nil
					for _, p in g.parts do
						if parts.at[p] then
							check(s, p)
							break
						end
					end
				end
			end
		end
	end

	local on = false
	-- Whether the place streams at all, kept so that each change need not ask.
	regions.on = world.StreamingEnabled == true
	host.watchChanges(function(o, key)
		if key == "StreamingEnabled" and o == world then
			regions.on = world.StreamingEnabled == true
			regions.active()
		end
	end, { StreamingEnabled = true })
	function regions.active()
		local now = world.StreamingEnabled == true
		if now ~= on then
			on = now
			if on then
				for _, o in world:GetDescendants() do
					look(o)
				end
			else
				parts, spans, cells, used = bag(), {}, {}, bag()
				table.clear(sizes)
				dirty, forced, left = bag(), {}, {}
				links, atoms, stale = bag(), bag(), false
				groupOf, from, empty, grouped, groups = {}, {}, {}, {}, {}
				table.clear(states)
			end
		end
		return on
	end
	function regions.outermost(o)
		return outermost(o)
	end
	-- Whether a joint inside a part belongs to loose parts.
	function regions.owned(o)
		return owner[o] ~= nil
	end
	function regions.isAtomic(o)
		return isAtomic(o)
	end
	function regions.forget(c)
		states[c] = nil
	end
	function regions.request(c, at)
		local s = states[c]
		if s then
			local x, y, z = region(at)
			table.insert(s.holds, { x = x, y = y, z = z, till = host.clock() + HOLD, asked = true })
		end
	end
	local function spread(radius)
		return math.max(0, math.floor(radius / SIZE))
	end
	-- How terrain loads and unloads around a focus: by the same regions as parts from a
	-- radius of 256 studs on, and else as with one of 192 studs, with the cube of eight
	-- regions a side about the nearest corner of blocks of two besides.
	local function grounds(f, load, keep)
		if load > 3 then
			return { load = load, keep = keep }
		end
		local function low(v)
			return (v + 1) // 2 * 2 - 4
		end
		return { load = 3, keep = 4, x = low(f.x), y = low(f.y), z = low(f.z) }
	end
	-- Notes where the foci are now. Returns whether anything may load or unload.
	local function watch(s, main, extras, low)
		local target, least = spread(world.StreamingTargetRadius), spread(world.StreamingMinRadius)
		local now = host.clock()
		if main then
			local x, y, z = region(main)
			local was = s.main
			if was and not near(was, x, y, z, target) then
				table.insert(s.holds, { x = s.stood.x, y = s.stood.y, z = s.stood.z, till = now + HOLD })
			end
			if not was or was.x ~= x or was.y ~= y or was.z ~= z then
				s.moves = (s.moves or 0) + 1
			end
			s.main = { x = x, y = y, z = z }
			-- Where it was, for a jump to come, stays through a step into the region next
			-- to it.
			local at = s.stood
			if not at or (x - at.x) ^ 2 + (y - at.y) ^ 2 + (z - at.z) ^ 2 > 1 then
				s.stood = s.main
			end
		end
		for i = #s.holds, 1, -1 do
			if now >= s.holds[i].till - 1e-6 then
				table.remove(s.holds, i)
			end
		end
		local snap, sign = {}, { tostring(low), tostring(world.StreamOutBehavior) }
		local function add(f, load, keep, ground)
			ground = ground or { load = load, keep = keep }
			table.insert(snap, { x = f.x, y = f.y, z = f.z, load = load, keep = keep, ground = ground })
			table.insert(sign, `{f.x},{f.y},{f.z},{load},{keep}`)
		end
		local wide, kept = if low then least else target, if low then least else math.max(target + 1, target * 3 // 2)
		if s.main then
			add(s.main, wide, kept, not low and grounds(s.main, wide, kept) or nil)
		end
		for _, at in extras do
			local x, y, z = region(at)
			local f = { x = x, y = y, z = z }
			add(f, wide, if low then least else target + 1, not low and grounds(f, wide, target + 1) or nil)
		end
		if not low then
			for _, h in s.holds do
				-- What a script asked for comes with the minimum radius; where the player
				-- was before a jump, the regions right around it.
				local r = if h.asked then least else math.min(least, 1)
				add(h, r, r)
			end
		end
		local mark = table.concat(sign, ";")
		if mark == s.mark then
			return false
		end
		s.mark = mark
		s.grows = not low and world.StreamOutBehavior ~= Enum.StreamOutBehavior.Opportunistic
		if low or s.low then
			table.clear(s.snaps)
		end
		s.low = low
		s.turns += 1
		snap.turn, snap.grows, snap.moves = s.turns, s.grows, s.moves or 0
		table.insert(s.snaps, snap)
		if #s.snaps > (if s.grows then 1024 else 64) then
			table.remove(s.snaps, 1)
		end
		return true
	end

	-- Which chunks of terrain, a region each, a client gains and loses, and all it holds,
	-- as lists of three numbers a chunk. `keys` are those with anything in them and `sign`
	-- changes with them.
	function regions.ground(c, keys, sign)
		local s = states[c]
		if not s then
			return nil
		end
		local g = s.ground
		if not g then
			g = { at = {}, turn = 0, list = {} }
			s.ground = g
		elseif g.turn == s.turns and g.sign == sign then
			return nil, nil, g.list
		end
		local first = g.sign == nil
		local ins, outs = {}, {}
		local function visit(x, y, z)
			local k = key(x, y, z)
			local at = g.at[k]
			local known = at ~= nil
			if not at then
				at = { x = x, y = y, z = z, turn = 0, held = first and c.ground.whole }
				g.at[k] = at
			elseif at.turn == s.turns then
				return
			end
			-- `came`: whether it loads just now.
			local was, came = at.held, false
			for _, snap in s.snaps do
				if snap.turn <= at.turn then
					continue
				end
				local load, own, keep, far = false, false, snap.grows, snap.grows
				for _, f in ipairs(snap) do
					local by = f.ground
					if near(f, x, y, z, by.load) then
						load, own = true, true
					elseif by.x and x >= by.x and x < by.x + 8 and y >= by.y and y < by.y + 8 and z >= by.z and z < by.z + 8 then
						load = true
					end
					keep = keep or near(f, x, y, z, by.keep)
					-- What came only with the cube outlasts the next move by a region.
					far = far or (at.came == snap.moves - 1 and near(f, x, y, z, by.keep + 1))
				end
				if load then
					came = came or (not at.held and snap.turn > g.turn)
					at.came = if at.held then at.came else snap.moves
					at.held, at.own = true, own or (at.held and at.own)
				elseif at.held and not (keep or (far and not at.own)) then
					at.held, at.own = false, nil
				end
			end
			at.turn = s.turns
			-- What an edit put into a region that was there already comes with the edit.
			if at.held and not was and (known or first or came) then
				table.move({ x, y, z }, 1, 3, #ins + 1, ins)
			elseif was and not at.held then
				table.move({ x, y, z }, 1, 3, #outs + 1, outs)
			end
		end
		for _, list in keys do
			for i = 1, #list, 3 do
				visit(list[i], list[i + 1], list[i + 2])
			end
		end
		for _, at in g.at do
			visit(at.x, at.y, at.z)
		end
		g.turn, g.sign = s.turns, sign
		if #ins == 0 and #outs == 0 and not first then
			-- New regions may be held all the same.
			ins, outs = nil, nil
		end
		g.list = {}
		for _, at in g.at do
			if at.held then
				table.move({ at.x, at.y, at.z }, 1, 3, #g.list + 1, g.list)
			end
		end
		return ins, outs, g.list
	end

	-- What a client should be sent and what it should let go, as lists of parts and
	-- atomic models. `foci` gives the main focus, or nil, and the others.
	function regions.plan(c, main, extras, low, missing)
		local s = states[c]
		if not s then
			s = {
				snaps = {},
				holds = {},
				loaded = {},
				hits = {},
				near = {},
				want = {},
				check = bag(),
				why = {},
				freed = {},
				grows = true,
				turns = 0,
			}
			states[c] = s
			for _, p in ipairs(parts) do
				check(s, p)
			end
		end
		index()
		local turned = watch(s, main, extras, low)
		if turned then
			for _, k in ipairs(used) do
				local cell = cells[k]
				local is = loaded(s, cell.x, cell.y, cell.z) or (s.grows and s.loaded[k] == true)
				if is ~= (s.loaded[k] == true) then
					for _, p in ipairs(cell) do
						check(s, p)
					end
				end
				s.loaded[k] = is
			end
		end
		local ins, outs = {}, {}
		local function want(o, is, parent)
			if is and (not s.want[o] or (parent and missing(o))) then
				s.want[o] = true
				table.insert(ins, o)
			elseif not is and s.want[o] and (low or not s.grows) then
				s.want[o] = nil
				table.insert(outs, o)
			end
		end
		local touched, singles = bag(), bag()
		local function close(g)
			local is = s.near[g]
			if is == nil then
				is = reaches(s, g.boxes)
				s.near[g] = is
			end
			return is
		end
		if turned then
			for _, g in groups do
				local was = s.near[g]
				if was ~= nil then
					s.near[g] = reaches(s, g.boxes, was)
					if s.near[g] ~= was then
						put(touched, g)
					end
				end
			end
		end
		if #s.check > 0 then
			local list = s.check
			s.check = bag()
			for _, p in ipairs(list) do
				local span = spans[p]
				s.hits[p] = span and each(span, function(k)
					return s.loaded[k]
				end) or nil
				if parts.at[p] then
					put(if groupOf[p] then touched else singles, groupOf[p] or p)
				else
					s.want[p], s.hits[p] = nil, nil
				end
			end
		end
		for i = 1, #touched do
			for _, p in touched[i].into do
				put(if groupOf[p] then touched else singles, groupOf[p] or p)
			end
		end
		local function hit(g)
			if close(g) then
				return true
			end
			for _, unit in g.units do
				if persistsFor(c, unit) then
					return true
				end
				for _, d in unit:GetDescendants() do
					if d:IsA("Model") and persistsFor(c, d) then
						return true
					end
				end
			end
			return false
		end
		local function brought(p)
			for _, g in from[p] or {} do
				if hit(g) then
					return true
				end
			end
			return false
		end
		-- Players are added to and taken from PersistentPerPlayer models at any time.
		for _, model in ipairs(atoms) do
			if model.ModelStreamingMode == Enum.ModelStreamingMode.PersistentPerPlayer then
				local p = model:FindFirstChildWhichIsA("BasePart", true)
				local g = p and groupOf[p]
				if g and persistsFor(c, model) ~= (s.persists and s.persists[model] or false) then
					s.persists = s.persists or {}
					s.persists[model] = persistsFor(c, model)
					put(touched, g)
				end
			end
		end
		for _, g in ipairs(touched) do
			local is = hit(g)
			if not is then
				for _, p in g.parts do
					if brought(p) then
						is = true
						break
					end
				end
			end
			for _, p in g.parts do
				want(p, is, s.why[p] == "parent")
			end
			for _, unit in g.units do
				want(unit, is, false)
			end
			for _, link in g.links do
				want(link, is, false)
			end
		end
		table.move(s.freed, 1, #s.freed, #ins + 1, ins)
		table.clear(s.freed)
		for _, p in ipairs(singles) do
			want(p, s.hits[p] == true or brought(p), s.why[p] == "parent")
		end
		for _, model in empty do
			want(model, true, false)
		end
		local shifted = (turned or next(s.why) ~= nil) and not s.grows
		table.clear(s.why)
		return ins, outs, shifted, turned
	end
	-- Whether a client is to hold a part.
	function regions.wanted(c, p)
		local s = states[c]
		return s ~= nil and s.want[p] == true
	end
	return regions
end
