-- How a humanoid moves, fitted to Studio playtests on 2026-12-22, which step it
-- 240 times a second. It closes 150/240 of the gap to its target velocity each
-- step. On the ground no step gains more than 196.2 times its mass times the
-- friction of floor and root, weighted, over 240, whatever the gravity; in the air
-- the most is 143 studs a second squared. It turns at 8.4 times the angle left,
-- reached with a little lag, and in the air by at most 8 radians a second.
return function(host, parts, terrainParts)
	local V, zero, up, flat = Vector3.new, Vector3.zero, Vector3.yAxis, Vector3.new(1, 0, 1)
	local WALK = { pieces = 4, gain = 150, air = 143, turn = 8.4, lag = 0.7, spin = 8, throw = 0.71, over = 0.365, hold = 0.64, pull = 5.65, tug = 24, slack = 0.095, stiffness = 7750, damping = 240, slip = 60, start = 8, headway = 1.7, leverage = 5.4, resist = 3.1, yield = 2.2 }
	-- The mean and the last velocity of a frame that goes from one velocity to another.
	function WALK.toward(from, to, most, dt)
		local piece = dt / WALK.pieces
		local share, cap = math.min(1, WALK.gain * piece), most * piece
		local v, sum = from, zero
		for _ = 1, WALK.pieces do
			local change = (to - v) * share
			v += if change.Magnitude > cap then change.Unit * cap else change
			sum += v
		end
		return sum / WALK.pieces, v
	end
	function WALK.grip(r)
		local part = r.floorPart
		if not (part and part.Parent) then
			return WALK.air
		end
		return 196.2 * WALK.friction(r, part) * host.keptMass(r.root)
	end
	function WALK.friction(r, part)
		local own = r.root.CurrentPhysicalProperties
		local floor = if part.ClassName == "Terrain" then PhysicalProperties.new(r.floor) else part.CurrentPhysicalProperties
		local weight = floor.FrictionWeight + own.FrictionWeight
		return if weight > 0
			then (floor.Friction * floor.FrictionWeight + own.Friction * own.FrictionWeight) / weight
			else 0
	end
	-- A humanoid does not leave the ground when something solid is just above its head,
	-- though it still goes through Jumping, as Studio showed on 2026-12-22.
	function WALK.headroom(h, r, parts)
		local head = r.head
		if not (head and head.Parent) then
			return true
		end
		local hits = host.cast(head.Position, up * WALK.headway, 0)
		for i = 1, #hits, 3 do
			local part = parts[hits[i]]
			if part and part.CanCollide and not part:IsDescendantOf(h.Parent) then
				return false
			end
		end
		return true
	end
	-- A wall that a humanoid walks into turns it until its nearest side lies flat, faster
	-- the further its corner is from its middle along the wall. AutoRotate holds it back.
	-- Returns its new rotation, or nil when AutoRotate wins.
	function WALK.press(auto, root, right, torso, normal, target, dt)
		local into = -target:Dot(normal * flat)
		if into <= 0.1 then
			return nil
		end
		-- How far the body's front is turned from the wall, to the nearest side.
		local back = right:Cross(up)
		local across, ahead = right:Dot(normal), back:Dot(normal)
		local s, c = math.abs(across), math.abs(ahead)
		local arm = torso.X * c - torso.Z * s
		local force = into * math.abs(arm)
		if auto and force < WALK.yield then
			return nil
		elseif auto and force < WALK.resist then
			return root.CFrame.Rotation
		end
		-- The turn that lays the front or back flat, or a side when the arm is negative.
		local flatten = if arm >= 0 then math.asin(math.clamp(s, 0, 1)) else math.asin(math.clamp(c, 0, 1))
		local sign = if across * ahead > 0 then 1 else -1
		if arm < 0 then
			sign = -sign
		end
		local rate = WALK.leverage * math.abs(arm)
		if auto then
			-- AutoRotate helps when it turns the same way.
			local look = root.CFrame.LookVector
			local left = math.atan2(-auto.X, -auto.Z) - math.atan2(-look.X, -look.Z)
			left = (left + math.pi) % (2 * math.pi) - math.pi
			rate += WALK.turn * math.max(0, left * sign)
		end
		return CFrame.Angles(0, sign * math.min(flatten, rate * dt), 0) * root.CFrame.Rotation
	end
	function WALK.bounce(r, part)
		local own = r.root.CurrentPhysicalProperties
		local floor = if part.ClassName == "Terrain" then PhysicalProperties.new(r.floor) else part.CurrentPhysicalProperties
		local weight = floor.ElasticityWeight + own.ElasticityWeight
		return if weight > 0
			then (floor.Elasticity * floor.ElasticityWeight + own.Elasticity * own.ElasticityWeight) / weight
			else 0
	end
	-- What of a character collides, as in Studio: its torso and its head. Returns the
	-- direction to its right, half the torso's size, and the head's place and half size.
	function WALK.body(h, r)
		local root = r.root
		local right = root.CFrame.RightVector * flat
		right = if right.Magnitude > 1e-3 then right.Unit else Vector3.xAxis
		local head = r.head
		if not head or head.Parent ~= h.Parent then
			head = h.Parent and h.Parent:FindFirstChild("Head")
			head = if head and head:IsA("BasePart") then head else nil
			r.head = head
		end
		local at = head and head.CanCollide and root.CFrame:PointToObjectSpace(head.Position)
		if not at or at.Magnitude > 2 * root.Size.Y then
			return right, root.Size / 2, nil, nil
		end
		-- An R15 head is rounded, and touches a wall a little further in.
		local round = if h.RigType == Enum.HumanoidRigType.R15 then V(0.92, 1, 0.92) else Vector3.one
		return right, root.Size / 2, at, head.Size / 2 * round
	end
	-- A frame of the legs' spring, which holds the root at `goal`: it pushes and brakes
	-- while the root is below that. Above it the root falls freely, or with `most` is first
	-- pulled down to a few studs a second, by at most that each piece. The goal moves with
	-- the slope under a walk. Returns the mean and the last vertical velocity.
	function WALK.hover(from, speed, goal, slope, pace, gravity, dt, free, most)
		local piece, y = dt / WALK.pieces, from
		local climb = if goal then -(slope.X * pace.X + slope.Z * pace.Z) / slope.Y else 0
		for i = 1, WALK.pieces do
			local at = goal and goal + climb * (i - 1) * piece
			local gap = if at then at - y else -1
			local falling = if i <= free then speed else speed - gravity * piece
			if math.abs(gap) <= 2e-3 and math.abs(speed) <= 1 then
				speed, y = 0, at
				continue
			elseif gap > 2e-3 then
				speed = (speed + WALK.stiffness * piece * gap) / (1 + WALK.damping * piece + WALK.stiffness * piece * piece)
			elseif at and most and gap < -WALK.slack then
				speed = falling - math.clamp(speed + math.min(WALK.pull, WALK.tug * (-gap - WALK.slack)), 0, most)
			else
				speed = falling
			end
			y += speed * piece
		end
		return (y - from) / dt, speed
	end
	-- The horizontal velocity of a floor at a point, its turn about the vertical, and
	-- its upward velocity.
	function WALK.drift(part, at)
		local v, spin = host.surfaceOf(part)
		if spin ~= zero then
			v += spin:Cross(at - part.AssemblyCenterOfMass)
		end
		return v * flat, spin.Y, v.Y
	end
	-- The ground at most `reach` below the feet.
	function WALK.below(h, p, stand, reach)
		local list, own = host.cast(p, V(0, -stand - reach, 0), 0), host.mover(h).Parent
		for i = 1, #list, 3 do
			local part = parts[list[i]]
			if part and (part.CanCollide or terrainParts[list[i]]) and not part:IsDescendantOf(h.Parent) and not (own and part:IsDescendantOf(own)) then
				return part, terrainParts[list[i]] or part.Material
			end
		end
		return nil
	end
	-- One held by an anchored part still tells the floor from the air.
	function WALK.held(h, r, p, stand, dt)
		local S = Enum.HumanoidStateType
		local ground, material = WALK.below(h, p, stand, WALK.over * stand)
		r.floor = if ground then material else Enum.Material.Air
		r.lost = if ground then 0 else (r.lost or 0) + dt
		if r.state == S.Jumping then
			-- One held by another part jumps in place.
			r.hop = true
			return if r.age > 12 then S.Freefall else nil
		elseif r.hop and ground and r.state == S.Freefall then
			return S.Landed
		elseif r.state == S.Landed then
			r.hop = nil
			return S.Running
		end
		if ground then
			return if r.state == S.Freefall then S.Running else nil
		end
		return if r.lost > 0.1 + 1e-6 and (r.state == S.Running or r.state == S.RunningNoPhysics) then S.Freefall else nil
	end
	-- A frame's turn toward a heading, as the new rotation about the vertical axis.
	function WALK.face(r, root, dir, dt, airborne)
		local look = root.CFrame.LookVector
		if (look * flat).Magnitude < 1e-3 then
			return CFrame.lookAt(zero, dir * flat).Rotation
		end
		local left = math.atan2(-dir.X, -dir.Z) - math.atan2(-look.X, -look.Z)
		left = (left + math.pi) % (2 * math.pi) - math.pi
		local piece, speed, turned = dt / WALK.pieces, r.turning or 0, 0
		for _ = 1, WALK.pieces do
			speed += (WALK.turn * (left - turned) - speed) * WALK.lag
			if airborne then
				speed = math.clamp(speed, -WALK.spin, WALK.spin)
			end
			turned += speed * piece
		end
		r.turning = speed
		return CFrame.Angles(0, math.atan2(-look.X, -look.Z) + turned, 0)
	end
	host.walk = WALK
end
