-- Inverse kinematics. An enabled IKControl that is a child of a Humanoid or
-- AnimationController with an Animator, in a model in a world, poses the joints
-- from its ChainRoot to its EndEffector each frame, after the animator's tracks, in
-- Priority order. The chain runs from the EndEffector's part or Bone up through
-- the joints that hold each part to its Part0 (Motor6Ds, kinematic
-- AnimationConstraints and, unmoving, other rigid joints) or each Bone to its parent,
-- until the ChainRoot; an Attachment EndEffector adds itself as the last node. The
-- target is Target's frame times Offset, with EndEffectorOffset taken off, blended
-- from the end effector's animated frame by Weight and eased by a critically damped
-- spring over SmoothTime. Roblox does not document its solver: here two-segment
-- arms and legs bend analytically, toward the Pole or, without one, elbows back and
-- knees forward from the character's root, and other chains turn joint by joint
-- (cyclic coordinate descent). Rotation turns only the last joint, and LookAt spreads
-- the turn evenly over the chain. Writes to Transform keep the animated pose they
-- started from, which comes back when the control stops.
return function(host, env, heartbeat)
	local method, rawGet, rawSet = host.method, host.rawGet, host.rawSet
	local T = Enum.IKControlType
	local EPS = 1e-6

	local function shown(v)
		return if type(v) == "number" then "double" else typeof(v)
	end
	local function isPart(o)
		return typeof(o) == "Instance" and o:IsA("BasePart")
	end
	local function isBone(o)
		return typeof(o) == "Instance" and o:IsA("Bone")
	end
	-- The world frame of anything with a position.
	local function frameOf(o)
		if typeof(o) ~= "Instance" then
			return nil
		elseif o:IsA("Bone") then
			return o.TransformedWorldCFrame
		elseif o:IsA("Attachment") then
			return o.WorldCFrame
		elseif o:IsA("BasePart") or o:IsA("Model") then
			return o:GetPivot()
		elseif o:IsA("Motor6D") then
			local p0 = o.Part0
			return p0 and p0.CFrame * o.C0 * o.Transform
		end
		return nil
	end
	local function nodeFrame(o)
		return if isBone(o) then o.TransformedWorldCFrame elseif isPart(o) then o.CFrame else o.WorldCFrame
	end

	-- The joint that holds each part of a model to its parent part.
	local function holders(model)
		local map = {}
		for _, j in model:GetDescendants() do
			local class = j.ClassName
			if class == "Motor6D" and j.Enabled and j.Part0 and j.Part1 then
				map[j.Part1] = map[j.Part1] or j
			elseif class == "AnimationConstraint" and host.rigidJoint(j) then
				local p0, p1 = host.attachmentPart(j.Attachment0), host.attachmentPart(j.Attachment1)
				if p0 and p1 then
					map[p1] = map[p1] or j
				end
			end
		end
		for _, j in model:GetDescendants() do
			if j:IsA("JointInstance") and j.ClassName ~= "Motor6D" and j.Enabled and j.Part0 and j.Part1 and not map[j.Part1] then
				map[j.Part1] = j
			end
		end
		return map
	end
	local function parentOf(node, map)
		if isBone(node) then
			local p = node.Parent
			return if isBone(p) or isPart(p) then p else nil
		end
		local j = map[node]
		if not j then
			return nil
		end
		return if j.ClassName == "AnimationConstraint" then host.attachmentPart(j.Attachment0) else j.Part0
	end
	-- One link per node: how it hangs from its parent and the Transform that turns it.
	local function linkOf(node, map)
		if isBone(node) then
			return { node = node, joint = node, c0 = node.CFrame, c1 = CFrame.identity }
		end
		local j = map[node]
		if not j then
			return { node = node }
		elseif j.ClassName == "AnimationConstraint" then
			local p0 = host.attachmentPart(j.Attachment0)
			return {
				node = node,
				joint = j,
				c0 = p0.CFrame:ToObjectSpace(j.Attachment0.WorldCFrame),
				c1 = node.CFrame:ToObjectSpace(j.Attachment1.WorldCFrame),
			}
		elseif j.ClassName == "Motor6D" then
			local turn = if host.motorAngle then host.motorAngle(j) else 0
			return { node = node, joint = j, c0 = j.C0 * CFrame.Angles(0, 0, turn), c1 = j.C1 }
		end
		return { node = node, fixed = j.C0 * j.C1:Inverse() }
	end

	local function ownerOf(c)
		local owner = c.Parent
		if not (owner and (owner:IsA("Humanoid") or owner:IsA("AnimationController"))) then
			return nil
		end
		local model = owner.Parent
		if not (owner:FindFirstChildOfClass("Animator") and model and model:IsA("Model")) then
			return nil
		end
		if not model:FindFirstAncestorWhichIsA("WorldRoot") then
			return nil
		end
		return owner, model
	end
	local function nodeOf(o)
		if isPart(o) or isBone(o) then
			return o
		elseif typeof(o) == "Instance" and o:IsA("Motor6D") then
			return o.Part1
		elseif typeof(o) == "Instance" and o:IsA("Attachment") then
			local p = o.Parent
			return if isPart(p) or isBone(p) then p else nil
		end
		return nil
	end
	-- The chain of a control: its links from the ChainRoot, the end effector's offset
	-- from the last node, and whether an Attachment adds a last node. Nil if invalid.
	local function chainOf(c)
		local owner, model = ownerOf(c)
		local effector, root = c.EndEffector, c.ChainRoot
		if not owner or not effector or not root or not c.Target then
			return nil
		end
		local last, first = nodeOf(effector), nodeOf(root)
		if not (last and first and last:IsDescendantOf(model) and first:IsDescendantOf(model)) then
			return nil
		end
		local map = holders(model)
		local nodes, at = { last }, last
		while at ~= first do
			at = parentOf(at, map)
			if not at or #nodes > 64 or not at:IsDescendantOf(model) then
				return nil
			end
			table.insert(nodes, 1, at)
		end
		local links = {}
		for i, node in nodes do
			links[i] = linkOf(node, map)
		end
		local up = parentOf(first, map)
		if not up then
			links[1] = { node = first }
		end
		local offset, extra = CFrame.identity, false
		if effector:IsA("Attachment") and not effector:IsA("Bone") then
			offset, extra = effector.CFrame, true
		elseif effector:IsA("Motor6D") then
			offset = effector.C1
		elseif isPart(effector) then
			offset = effector.PivotOffset
		end
		return { links = links, offset = offset, extra = extra, effector = effector, model = model, up = up }
	end

	-- Forward kinematics: each link's frame from its parent's and its Transform.
	local function forward(chain)
		local links = chain.links
		for i, l in links do
			if l.joint == nil and l.fixed == nil then
				l.world = nodeFrame(l.node)
				l.base = nil
			else
				local parent = if i == 1 then nodeFrame(chain.up) else links[i - 1].world
				if l.fixed then
					l.world = parent * l.fixed
				else
					l.base = parent * l.c0
					l.world = l.base * l.t * l.c1:Inverse()
				end
			end
		end
		return links[#links].world * chain.offset
	end
	local function pivotOf(l)
		return (l.base * l.t).Position
	end
	-- Turns a link by a world rotation about its pivot.
	local function turn(l, q)
		local x = l.base * l.t
		l.t = l.base:Inverse() * (CFrame.new(x.Position) * q * x.Rotation)
	end
	local function between(a, b)
		local ma, mb = a.Magnitude, b.Magnitude
		if ma < EPS or mb < EPS then
			return CFrame.identity
		end
		a, b = a / ma, b / mb
		local axis = a:Cross(b)
		local dot = math.clamp(a:Dot(b), -1, 1)
		if axis.Magnitude < 1e-9 then
			if dot > 0 then
				return CFrame.identity
			end
			local other = if math.abs(a.X) < 0.9 then Vector3.xAxis else Vector3.yAxis
			return CFrame.fromAxisAngle(a:Cross(other).Unit, math.pi)
		end
		return CFrame.fromAxisAngle(axis.Unit, math.atan2(axis.Magnitude, dot))
	end
	local function scaled(q, fraction)
		local axis, angle = host.axisAngle(q)
		if angle < 1e-9 then
			return CFrame.identity
		end
		return CFrame.fromAxisAngle(axis, angle * fraction)
	end
	local function movable(chain)
		local list = {}
		for i, l in chain.links do
			if l.joint then
				table.insert(list, i)
			end
		end
		return list
	end

	local LIMBS = {
		LeftHand = { "LeftUpperArm", "Arm" },
		RightHand = { "RightUpperArm", "Arm" },
		LeftFoot = { "LeftUpperLeg", "Leg" },
		RightFoot = { "RightUpperLeg", "Leg" },
	}
	local function rootFrame(model)
		local r = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
		return if isPart(r) then r.CFrame else model:GetPivot()
	end
	local function perpendicular(v, u)
		local p = v - u * v:Dot(u)
		return if p.Magnitude > 1e-4 then p.Unit else nil
	end
	-- Two segments: the first two links bend in the plane of the target and the bend
	-- direction, then the second reaches the target as far as the chain allows.
	local function twoBone(c, chain, goal)
		local a1, a2 = chain.links[1], chain.links[2]
		local e = forward(chain).Position
		local p1, p2 = pivotOf(a1), pivotOf(a2)
		local a, b = (p2 - p1).Magnitude, (e - p2).Magnitude
		local to = goal - p1
		local d = to.Magnitude
		if a < EPS or b < EPS or d < EPS then
			return false
		end
		local u = to / d
		d = math.clamp(d, math.abs(a - b), a + b)
		local bend
		local pole = frameOf(c.Pole)
		if pole then
			bend = perpendicular(pole.Position - p1, u)
		end
		local limb = LIMBS[chain.links[3].node.Name]
		if not bend and limb and limb[1] == chain.links[1].node.Name then
			local r = rootFrame(chain.model)
			local prefs = if limb[2] == "Leg"
				then { r.LookVector, -r.UpVector, r.RightVector }
				else { -r.LookVector, -r.UpVector, r.RightVector }
			for _, v in prefs do
				bend = bend or perpendicular(v, u)
			end
		end
		bend = bend or perpendicular(p2 - p1, u) or perpendicular(Vector3.yAxis, u) or perpendicular(Vector3.xAxis, u)
		local cosA = math.clamp((a * a + d * d - b * b) / (2 * a * d), -1, 1)
		local elbow = p1 + (u * cosA + bend * math.sqrt(1 - cosA * cosA)) * a
		turn(a1, between(p2 - p1, elbow - p1))
		local reach = p1 + u * d
		e = forward(chain).Position
		local q2 = pivotOf(a2)
		turn(a2, between(e - q2, reach - q2))
		forward(chain)
		return true
	end
	local function descend(chain, goal, list)
		for _ = 1, 24 do
			for i = #list, 1, -1 do
				local l = chain.links[list[i]]
				local e = forward(chain).Position
				local p = pivotOf(l)
				turn(l, between(e - p, goal - p))
			end
			if (forward(chain).Position - goal).Magnitude < 1e-4 then
				break
			end
		end
	end
	local function orient(chain, goal, list)
		local l = chain.links[list[#list]]
		local e = forward(chain)
		turn(l, goal.Rotation * e.Rotation:Inverse())
		forward(chain)
	end
	local function solve(c, chain, goal)
		local list = movable(chain)
		if #list == 0 then
			return
		end
		local kind = c.Type
		local paired = #chain.links == 3 and list[1] == 1 and list[2] == 2
		if kind == T.Position or kind == T.Transform then
			for _ = 1, if kind == T.Transform then 4 else 1 do
				if not (paired and twoBone(c, chain, goal.Position)) then
					descend(chain, goal.Position, if kind == T.Transform and #list > 1 then { table.unpack(list, 1, #list - 1) } else list)
				end
				if kind == T.Transform then
					orient(chain, goal, list)
				end
			end
		elseif kind == T.Rotation then
			orient(chain, goal, list)
		elseif kind == T.LookAt then
			for _ = 1, 3 do
				for n, i in list do
					local h = forward(chain) * c.EndEffectorOffset
					local want = goal.Position - h.Position
					if want.Magnitude > EPS then
						turn(chain.links[i], scaled(between(h.LookVector, want), 1 / (#list - n + 1)))
					end
				end
			end
			forward(chain)
		end
	end

	-- Per control: the targets and nodes of its last solve and its spring.
	local states = {}
	local function stateOf(c)
		local s = states[c]
		if not s then
			s = {}
			states[c] = s
		end
		return s
	end
	-- Per joint: what IK last wrote and the pose it started from.
	local written, bases = {}, {}
	local touched = {}
	local elapsed = 0

	-- The spring steps by the time since its last step, from the end effector's
	-- frame when it started.
	local function damp(c, s, raw)
		local smooth = c.SmoothTime
		if smooth <= 0 then
			s.smoothed, s.velocity, s.at = raw, nil, elapsed
			return raw
		end
		if not (s.smoothed and s.at) then
			s.smoothed, s.at = s.start, elapsed
		end
		local dt = elapsed - s.at
		if dt > 0 then
			s.at = elapsed
			local tween = c:FindFirstAncestorOfClass("DataModel"):GetService("TweenService")
			s.smoothed, s.velocity = tween:SmoothDamp(s.smoothed, raw, s.velocity, smooth, math.huge, dt)
		end
		return s.smoothed
	end
	-- A joint's pose before IK: what IK last wrote stands for the pose it started from.
	local function baseOf(j)
		local now = rawGet(j, "Transform")
		return if written[j] ~= nil and now == written[j] then bases[j] else now
	end
	local function run(c, chain, pass, origin)
		local s = stateOf(c)
		for _, l in chain.links do
			local j = l.joint
			if j then
				if pass[j] == nil then
					origin[j] = baseOf(j)
					pass[j] = origin[j]
				end
				l.t = pass[j]
			end
		end
		local effector = forward(chain)
		local target = frameOf(c.Target)
		if not target then
			return
		end
		target *= c.Offset
		local w = math.clamp(c.Weight, 0, 1)
		local raw
		if c.Type == T.LookAt then
			local h = effector * c.EndEffectorOffset
			local aim = h.Position + h.LookVector * (target.Position - h.Position).Magnitude
			raw = CFrame.new(aim:Lerp(target.Position, w))
			s.start = s.start or CFrame.new(aim)
		else
			raw = effector:Lerp(target * c.EndEffectorOffset:Inverse(), w)
			s.start = s.start or effector
		end
		s.raw = raw
		local goal = damp(c, s, raw)
		solve(c, chain, goal)
		local nodes = {}
		for i, l in chain.links do
			nodes[i] = l.world
			if l.joint then
				pass[l.joint] = l.t
			end
		end
		if chain.extra then
			table.insert(nodes, chain.links[#chain.links].world * chain.offset)
		end
		s.nodes = nodes
	end

	-- Called after an animator's poses: solves its owner's controls and puts back
	-- the poses of joints no control holds any more.
	function host.solveIK(animator)
		local owner = animator.Parent
		local list = {}
		for _, c in if owner then owner:GetChildren() else {} do
			if c.ClassName == "IKControl" then
				if c.Enabled then
					table.insert(list, c)
				else
					states[c] = nil
				end
			end
		end
		if #list == 0 and not touched[animator] then
			return
		end
		table.sort(list, function(a, b)
			return a.Priority < b.Priority
		end)
		local pass, origin, models = {}, {}, {}
		for _, c in list do
			local chain = chainOf(c)
			if chain then
				run(c, chain, pass, origin)
				models[chain.model] = true
			else
				states[c] = nil
			end
		end
		local before = touched[animator] or {}
		local now = {}
		for j, t in pass do
			now[j] = true
			bases[j] = origin[j]
			rawSet(j, "Transform", t)
			-- Stored CFrames come back rounded, so keep what reads back.
			written[j] = rawGet(j, "Transform")
		end
		for j in before do
			if not now[j] then
				if j.Parent and written[j] ~= nil and rawGet(j, "Transform") == written[j] then
					rawSet(j, "Transform", bases[j])
					local model = j:FindFirstAncestorWhichIsA("Model")
					if model then
						models[model] = true
					end
				end
				written[j], bases[j] = nil, nil
			end
		end
		touched[animator] = if next(now) then now else nil
		for model in models do
			if not host.isDestroyed(model) then
				host.placeJoints(model)
			end
		end
	end

	-- Controls are found as scripts make and change them; while any exist, each
	-- frame reposes their animators so the solve follows the tracks.
	local controls, animators, ticking = {}, {}, nil
	local function tick(dt)
		elapsed += dt
		for c in controls do
			if host.isDestroyed(c) or c.Parent == nil then
				controls[c], states[c] = nil, nil
				continue
			end
			local owner = c.Parent
			local animator = owner and owner:FindFirstChildOfClass("Animator")
			if animator then
				animators[animator] = true
			end
		end
		for animator in animators do
			if host.isDestroyed(animator) then
				animators[animator] = nil
				continue
			end
			local owner = animator.Parent
			local has = owner and owner:FindFirstChildOfClass("IKControl") ~= nil
			if not has and not touched[animator] then
				animators[animator] = nil
			else
				host.repose(animator)
			end
		end
		if next(controls) == nil and next(animators) == nil and ticking then
			ticking:Disconnect()
			ticking = nil
		end
	end
	-- A raw read, so writes in simulation-bound code are not charged with it.
	host.watchChanges(function(o, key)
		if rawGet(o, "ClassName") == "IKControl" then
			controls[o] = true
			if key == "Enabled" or key == "Parent" then
				states[o] = nil
			end
			if not ticking then
				ticking = heartbeat:Connect(tick)
			end
		end
	end)

	local function index(i)
		if type(i) ~= "number" then
			error(`Unable to cast {shown(i)} to int`, 3)
		end
		return math.floor(i)
	end
	method("IKControl", "GetChainCount", function(c)
		local chain = chainOf(c)
		return if chain then #chain.links - 1 + (if chain.extra then 1 else 0) else 0
	end)
	method("IKControl", "GetChainLength", function(c)
		local chain = chainOf(c)
		if not chain then
			return 0
		end
		local points = {}
		for i, l in chain.links do
			points[i] = nodeFrame(l.node).Position
		end
		if chain.extra then
			table.insert(points, chain.effector.WorldPosition)
		end
		local length = 0
		for i = 2, #points do
			length += (points[i] - points[i - 1]).Magnitude
		end
		return length
	end)
	method("IKControl", "GetNodeWorldCFrame", function(c, i)
		i = index(i)
		local s = states[c]
		local nodes = s and s.nodes
		return nodes and nodes[i] or CFrame.identity
	end)
	method("IKControl", "GetNodeLocalCFrame", function(c, i)
		i = index(i)
		local s = states[c]
		local nodes = s and s.nodes
		if not (nodes and nodes[i]) then
			return CFrame.identity
		end
		return if i == 1 then nodes[1] else nodes[i - 1]:ToObjectSpace(nodes[i])
	end)
	method("IKControl", "GetRawFinalTarget", function(c)
		local s = states[c]
		return s and s.raw or CFrame.identity
	end)
	method("IKControl", "GetSmoothedFinalTarget", function(c)
		local s = states[c]
		return s and s.smoothed or CFrame.identity
	end)
end
