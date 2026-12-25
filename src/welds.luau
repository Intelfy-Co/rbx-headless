-- What moves with a part that a script places, as measured in Studio on 2026-12-22.
-- Setting a part's CFrame moves its whole assembly, anchored parts included, and only
-- the assembly's root reports the change. Setting Position, Orientation or Rotation
-- moves that part alone: the joints on it take the new offset, a JointInstance in the
-- C0 or C1 of that part's side. A joint that starts to hold, or whose C0 or C1 is
-- written, places its parts at once: the side without the assembly's root moves. A
-- WeldConstraint keeps the offset its parts had when it first held them, through its
-- own and their absence from the world, until a part of it is set or it is enabled.
return function(host, env)
	local set = host.rawSet
	-- The joints on each part, the parts of each joint, and WeldConstraints' offsets.
	local on, endsOf, offsets, scanned = {}, {}, {}, {}
	-- The world each joint was last found to hold its parts in.
	local holding = {}
	-- Parts looked at since their world's joints were found: with none on one, it has none.
	local free = setmetatable({}, { __mode = "k" })
	-- When each joint last came to join its parts, since the newest of a pair holds.
	local since, count = {}, 0
	-- A client's joints that the server does not have, or whose parts it does not, and
	-- how many there are in each client.
	local own, owns = {}, {}
	local function isJoint(o)
		return o:IsA("JointInstance")
			or o.ClassName == "WeldConstraint"
			or o.ClassName == "RigidConstraint"
			or o.ClassName == "AnimationConstraint"
	end
	local function byAttachments(j)
		return j:IsA("Constraint")
	end
	local function partsOf(j)
		local a, b
		if byAttachments(j) then
			a, b = host.attachmentPart(j.Attachment0), host.attachmentPart(j.Attachment1)
		else
			a, b = j.Part0, j.Part1
		end
		return a, b
	end
	local function unindex(j)
		for _, p in endsOf[j] or {} do
			if on[p] then
				on[p][j] = nil
				if not next(on[p]) then
					on[p] = nil
				end
			end
		end
		endsOf[j], holding[j] = nil, nil
		local c = own[j]
		if c then
			own[j] = nil
			owns[c] -= 1
		end
	end
	local function index(j)
		local a, b = partsOf(j)
		local was = endsOf[j]
		if was and was[1] == a and was[2] == b then
			return
		end
		unindex(j)
		if a and b and a ~= b then
			endsOf[j] = { a, b }
			count += 1
			since[j] = count
			for _, p in endsOf[j] do
				on[p] = on[p] or {}
				on[p][j] = true
			end
			local c = host.contextOf and host.contextOf(j)
			if c and not (host.original(j) and host.original(a) and host.original(b)) then
				own[j], owns[c] = c, (owns[c] or 0) + 1
			end
		end
	end
	local function worldOf(o)
		return host.worldRootOf(o)
	end
	-- Joints that loaded with the place are found when one of its parts first moves.
	local function scan(root)
		if root and not scanned[root] then
			scanned[root] = true
			for _, o in root:GetDescendants() do
				if isJoint(o) then
					index(o)
				end
			end
		end
	end
	-- Part1's place in Part0's frame.
	local function link(j)
		if j.ClassName == "WeldConstraint" then
			return offsets[j]
		elseif byAttachments(j) then
			local a, b = j.Attachment0, j.Attachment1
			local t = if j.ClassName == "AnimationConstraint" then j.Transform else CFrame.identity
			return host.attachmentFrame(a) * t * host.attachmentFrame(b):Inverse()
		end
		return j.C0 * host.jointTurn(j) * j.C1:Inverse()
	end
	-- How a motor's animation and angle turn its Part1.
	-- The offset a WeldConstraint recorded, seen from either end.
	function host.weldOffset(w, from)
		local offset = offsets[w]
		return offset and if w.Part0 == from then offset else offset:Inverse()
	end
	function host.jointTurn(j)
		local t = if j.ClassName == "Motor6D" then j.Transform else CFrame.identity
		local turn = if j:IsA("Motor") and host.motorAngle then host.motorAngle(j) else 0
		return if turn ~= 0 then CFrame.Angles(0, 0, turn) * t else t
	end
	-- Whether a joint could hold two parts of this world, leaving anchors aside.
	-- `known` keeps the answers for parents, which one search asks over and over.
	local function within(o, root, known)
		local parent = o.Parent
		if not parent then
			return false
		end
		local yes = known[parent]
		if yes == nil then
			yes = worldOf(o) == root
			known[parent] = yes
		end
		return yes
	end
	-- The answer is kept until the joint, its ends or a tree above them change.
	local function holds(j, root, known)
		local where = holding[j]
		if where == nil then
			local e = endsOf[j]
			known = known or {}
			local yes = e ~= nil and host.rigidJoint(j) and within(j, root, known) and within(e[1], root, known) and within(e[2], root, known)
			if not yes then
				return false
			end
			where = root
			holding[j] = root
		end
		return where == root
	end
	-- The parts joined to a part, itself first, without crossing joints between
	-- `apart`'s two parts, nor a client's own when `sent`, and how many of them are anchored.
	local function reach(part, root, apart, sent)
		local list, seen, anchors, known = { part }, { [part] = true }, 0, {}
		local i = 1
		while list[i] do
			local p = list[i]
			i += 1
			if p.Anchored then
				anchors += 1
			end
			for j in on[p] or {} do
				local e = endsOf[j]
				local other = if e[1] == p then e[2] else e[1]
				local cut = apart and ((e[1] == apart[1] and e[2] == apart[2]) or (e[1] == apart[2] and e[2] == apart[1]))
				if not seen[other] and not cut and not (sent and own[j]) and holds(j, root, known) then
					seen[other] = true
					table.insert(list, other)
				end
			end
		end
		return list, seen, anchors
	end
	-- A part's assembly and its root, kept until something that decides them changes.
	-- Two anchored parts never share one.
	local kept = {}
	-- The side of a joint that moves when it turns, kept as long: { near } or { far } by
	-- parts, or false when neither may.
	local sides = {}
	local DECIDES = {
		Parent = true,
		Part0 = true,
		Part1 = true,
		Attachment0 = true,
		Attachment1 = true,
		Enabled = true,
		IsKinematic = true,
		Health = true,
		Anchored = true,
		Massless = true,
		RootPriority = true,
		Name = true,
		Size = true,
	}
	local PART_ONLY = { Anchored = true, Massless = true, RootPriority = true, Name = true, Size = true }
	local function assembly(part)
		local last = kept[part]
		if last then
			return last.list, last.root
		end
		local root = worldOf(part)
		if not root then
			return { part }, part
		end
		scan(root)
		if not on[part] then
			return { part }, part
		end
		-- What is found holds for every part of it: a map may be one assembly.
		local reached, _, anchors = reach(part, root)
		for _, p in if anchors > 1 then reached else { part } do
			if not kept[p] then
				local list = if anchors > 1 then host.assemblyParts(p) else reached
				local found = { list = list, root = if list[2] then host.assemblyRoot(list) else p, grounded = anchors > 0 }
				for _, each in list do
					kept[each] = found
				end
				kept[p] = found
			end
		end
		return kept[part].list, kept[part].root
	end
	-- What a client's own joints hold to the parts that the server's hold to this one, and
	-- which of those takes it along. Every one of them is sent, so one is enough.
	local function trailing(part, root)
		local list = assembly(part)
		local found = kept[part]
		if not found or not list[2] then
			return part, {}
		end
		found.trails = found.trails or {}
		local trail = found.trails[part]
		if not trail then
			local mates, seen = reach(part, root, nil, true)
			local lead, loose = host.assemblyRoot(mates), {}
			for _, p in list do
				if not seen[p] then
					table.insert(loose, p)
				end
			end
			trail = { lead = if seen[lead] then lead else part, loose = loose }
			for _, p in mates do
				found.trails[p] = trail
			end
		end
		return trail.lead, trail.loose
	end
	-- Whether a change can join, part or reroot parts. Most of what comes and goes, such as
	-- effects and interfaces, has no joint on it.
	function host.regroups(o, key)
		if not DECIDES[key] then
			return false
		elseif key == "Health" or on[o] then
			return true
		elseif PART_ONLY[key] then
			return false
		elseif isJoint(o) then
			return true
		elseif key ~= "Parent" then
			return false
		elseif o:IsA("Attachment") or o:IsA("Humanoid") then
			return true
		elseif o:FindFirstChildWhichIsA("Instance") then
			for _, d in o:GetDescendants() do
				if on[d] or isJoint(d) or d:IsA("Humanoid") then
					return true
				end
			end
		end
		return false
	end
	-- The root of a part's assembly, found along the joints that lead from it.
	function host.rootAlong(part)
		local _, top = assembly(part)
		return top
	end
	-- Whether no joint is on a part.
	function host.unjoined(part, root)
		scan(root)
		return on[part] == nil
	end
	-- Whether rigid joints lead from a part to an anchored one, itself included.
	function host.grounded(part)
		if part.Anchored then
			return true
		end
		assembly(part)
		return kept[part] ~= nil and kept[part].grounded
	end
	-- A joint is active while it holds: both its distinct parts are in its world, they
	-- are not both kept by anchors, and no newer joint holds the same two. One that
	-- lets its parts turn is active while they are apart from each other otherwise.
	function host.jointActive(j)
		if j:IsA("Rotate") or j:IsA("DynamicRotate") then
			local a, b, root = j.Part0, j.Part1, worldOf(j)
			return j.Enabled
				and root ~= nil
				and a ~= nil
				and b ~= nil
				and worldOf(a) == root
				and worldOf(b) == root
				and host.assembly(a) ~= host.assembly(b)
				and not (host.isGrounded(a) and host.isGrounded(b))
		end
		index(j)
		local e, root = endsOf[j], worldOf(j)
		scan(root)
		if not (e and root and holds(j, root)) then
			return false
		end
		for other in on[e[1]] do
			local f = endsOf[other]
			if other ~= j and (f[1] == e[2] or f[2] == e[2]) and since[other] > since[j] and holds(other, root) then
				return false
			end
		end
		local _, seen, held = reach(e[1], root, e)
		if held == 0 or seen[e[2]] then
			return true
		end
		local _, _, pinned = reach(e[2], root, e)
		return pinned == 0
	end
	local function shift(list, root, move)
		for _, p in list do
			host.place(p, move * p.CFrame, p ~= root)
		end
	end
	-- Puts the parts of a joint that holds where it holds them.
	local resting = false
	local function settle(j)
		if resting then
			return
		end
		local e = endsOf[j]
		local root = e and worldOf(j)
		if not (root and holds(j, root)) then
			return
		end
		local a, b = e[1], e[2]
		if a.Anchored and b.Anchored and j.ClassName ~= "WeldConstraint" then
			return
		elseif j.ClassName == "WeldConstraint" and not offsets[j] then
			offsets[j] = a.CFrame:ToObjectSpace(b.CFrame)
			return
		end
		local want = a.CFrame * link(j)
		-- From there, since FuzzyEq allows for more the further out things are.
		if want:ToObjectSpace(b.CFrame):FuzzyEq(CFrame.identity, 1e-4) then
			return
		end
		scan(root)
		-- Which side moves holds until something joins or parts, though a pose may turn
		-- every joint of a body each frame.
		local side = sides[j]
		if side == nil then
			local near, seen, held = reach(a, root, e)
			local far, _, pinned = reach(b, root, e)
			side = false
			if not seen[b] and (held == 0 or pinned == 0) then
				local _, top = assembly(a)
				side = if seen[top] then { far = far } else { near = near }
			end
			sides[j] = side
		end
		if not side then
			return
		end
		local near, far = side.near, side.far
		-- Their body takes them where they now are: it need not be made anew. What a joint
		-- that came from the server moves on a client is not the client's own doing.
		local sent = host.replicating
		host.posing, host.replicating = true, sent or host.arriving
		if far then
			local move = want * b.CFrame:Inverse()
			for _, p in far do
				host.place(p, if p == b then want else move * p.CFrame, true)
			end
		else
			shift(near, nil, (b.CFrame * link(j):Inverse()) * a.CFrame:Inverse())
		end
		host.posing, host.replicating = nil, sent
		host.dyn.posed(far or near)
	end
	-- Turns the parts of a model's motors where their Transforms put them, for models
	-- that no humanoid or anchored root holds up.
	function host.settleMotors(model)
		for _, j in model:GetDescendants() do
			if j.ClassName == "Motor6D" or j.ClassName == "AnimationConstraint" then
				index(j)
				settle(j)
			end
		end
	end
	-- Runs a change to a model that places its parts itself. Its WeldConstraints take
	-- the offsets it leaves.
	function host.whileWeldsRest(model, fn)
		resting = true
		local ok, err = pcall(fn)
		resting = false
		for _, w in model:GetDescendants() do
			if w.ClassName == "WeldConstraint" then
				offsets[w] = nil
				index(w)
				settle(w)
			end
		end
		if not ok then
			error(err, 0)
		end
	end
	-- A clone's WeldConstraints keep the offsets of those it was made from.
	function host.cloneWelds(o, copy)
		if not next(offsets) or not copy:FindFirstChildWhichIsA("WeldConstraint", true) then
			return
		end
		local function welds(from)
			local list = {}
			for _, d in from:GetDescendants() do
				if d.ClassName == "WeldConstraint" then
					table.insert(list, d)
				end
			end
			return list
		end
		local old, new = welds(o), welds(copy)
		for i, w in if #old == #new then old else {} do
			offsets[new[i]] = offsets[w]
		end
	end
	-- A script placed a part, by its CFrame or, alone, by its Position or turn.
	-- Returns whether the write is done.
	function host.weldWrite(part, cf, alone)
		if free[part] and not on[part] then
			return false
		end
		local root = worldOf(part)
		if not root then
			return false
		end
		scan(root)
		if not on[part] then
			free[part] = true
			return false
		end
		-- The server sends where each part of an assembly went, so what it sends only
		-- takes along what the client itself joined to it.
		if host.replicating and not alone then
			local c = host.contextOf(part)
			if c then
				if (owns[c] or 0) > 0 then
					local lead, loose = trailing(part, root)
					if lead == part and loose[1] then
						local top = host.rootAlong(part)
						local move = cf * part.CFrame:Inverse()
						for _, p in loose do
							host.place(p, move * p.CFrame, p ~= top)
						end
					end
				end
				return false
			end
		end
		-- Attachments fix the offset of the joints between them, so the root of an
		-- assembly takes it along, and another part stays.
		local fixed = false
		for j in if alone then on[part] else {} do
			local e = endsOf[j]
			if holds(j, root) and not (e[1].Anchored and e[2].Anchored) and byAttachments(j) then
				fixed = true
			end
		end
		if not alone or fixed then
			local list, top = assembly(part)
			if fixed and part ~= top then
				return true
			end
			if not list[2] then
				return false
			end
			local move = cf * part.CFrame:Inverse()
			for _, p in list do
				host.place(p, if p == part then cf else move * p.CFrame, p ~= top)
			end
			return true
		end
		local joints = {}
		for j in on[part] do
			local e = endsOf[j]
			if holds(j, root) and not (e[1].Anchored and e[2].Anchored) then
				table.insert(joints, j)
			end
		end
		for _, j in joints do
			local e = endsOf[j]
			local a = if e[1] == part then cf else e[1].CFrame
			local b = if e[2] == part then cf else e[2].CFrame
			if j.ClassName == "WeldConstraint" then
				offsets[j] = a:ToObjectSpace(b)
				continue
			end
			local key = if e[1] == part then "C0" else "C1"
			set(
				j,
				key,
				if key == "C0"
					then a:ToObjectSpace(b) * j.C1 * host.jointTurn(j):Inverse()
					else b:ToObjectSpace(a) * j.C0 * host.jointTurn(j)
			)
			if host.replicate then
				host.replicate(j, key)
			end
		end
		return false
	end
	-- Moves whole assemblies, each once, by the root among these parts: BulkMoveTo,
	-- TranslateBy and SetPrimaryPartCFrame leave a part that is not a root in place.
	function host.moveRoots(parts, frame)
		for i, part in parts do
			local list, root = assembly(part)
			if root == part then
				shift(list, root, frame(part, i) * part.CFrame:Inverse())
			end
		end
	end
	-- Moves every assembly that has one of these parts, each once.
	function host.moveAssemblies(parts, move)
		local done = {}
		for _, part in parts do
			if not done[part] then
				local list, root = assembly(part)
				for _, p in list do
					done[p] = true
				end
				shift(list, root, move)
			end
		end
	end
	local PLACED = { C0 = true, C1 = true, IsKinematic = true }
	local ENDS = { Part0 = true, Part1 = true, Attachment0 = true, Attachment1 = true }
	local HEARD = { Anchored = true }
	for _, keys in { DECIDES, ENDS, PLACED } do
		for key in keys :: any do
			HEARD[key] = true
		end
	end
	host.watchChanges(function(o, key)
		if DECIDES[key] and (next(kept) or next(sides) or next(holding)) and host.regroups(o, key) then
			kept, sides = {}, {}
			if key ~= "Parent" or isJoint(o) then
				holding[o] = nil
			elseif o:FindFirstChildWhichIsA("Instance") then
				holding = {}
			else
				for j in on[o] or {} do
					holding[j] = nil
				end
			end
		end
		if key == "Parent" then
			if isJoint(o) then
				if host.isDestroyed(o) then
					unindex(o)
					offsets[o], since[o] = nil, nil
				else
					index(o)
					settle(o)
				end
				return
			end
			-- Joints among what came, and those that waited for its parts.
			local list, seen = {}, {}
			local function note(j)
				if not seen[j] then
					seen[j] = true
					table.insert(list, j)
				end
			end
			local function visit(p)
				for j in on[p] or {} do
					note(j)
				end
			end
			if o:IsA("BasePart") then
				free[o] = nil
				visit(o)
			elseif o:IsA("Attachment") then
				return
			end
			if host.isDestroyed(o) or not o:FindFirstChildWhichIsA("Instance") then
				if not list[1] then
					return
				end
			else
				for _, d in o:GetDescendants() do
					if isJoint(d) then
						index(d)
						note(d)
					elseif d:IsA("BasePart") then
						visit(d)
					end
				end
			end
			for _, j in list do
				settle(j)
			end
		elseif ENDS[key] and isJoint(o) then
			offsets[o] = nil
			index(o)
			settle(o)
		elseif key == "Enabled" and isJoint(o) then
			if o.ClassName == "WeldConstraint" and o.Enabled then
				offsets[o] = nil
			end
			settle(o)
		elseif PLACED[key] and isJoint(o) then
			settle(o)
		elseif key == "Anchored" and not o.Anchored and on[o] then
			for j in table.clone(on[o]) do
				settle(j)
			end
		end
	end, HEARD, function(class, key)
		return key ~= "Parent" or host.partial(class) or "inside"
	end)
end
