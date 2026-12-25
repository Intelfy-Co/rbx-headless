-- How a humanoid moves, fitted to Studio playtests on 2026-12-22, which step it
-- 240 times a second. It closes 150/240 of the gap to its target velocity each
-- step. On the ground no step gains more than 196.2 times its mass times the
-- friction of floor and root, weighted, over 240, whatever the gravity; in the air
-- the most is 143 studs a second squared. It turns at 8.4 times the angle left,
-- reached with a little lag, and in the air by at most 8 radians a second.
return function(host, parts, terrainParts)
	local V, zero, up, flat = Vector3.new, Vector3.zero, Vector3.yAxis, Vector3.new(1, 0, 1)
	local WALK = { pieces = 4, gain = 150, air = 143, turn = 8.4, lag = 0.7, spin = 8, throw = 0.71, over = 0.365, ahead = 0.0201, hold = 0.64, pull = 5.65, tug = 24, slack = 0.095, stiffness = 7750, damping = 240, slip = 60, start = 8, headway = 1.7, drive = 840, inertia = 1.05, upright = 854, steady = 72.6, sink = Vector3.one * 0.03, late = 1.4, out = 0.7, sunk = 0.05, reach = 0.005, falling = { 5600, 180 } }
	-- The mean and the last velocity of a frame that goes from one velocity to another.
	-- What the walk changes in a piece moves it half a piece's worth further. The first `free`
	-- pieces leave the velocity alone.
	function WALK.toward(from, to, most, dt, free)
		local piece = dt / WALK.pieces
		local share, cap = math.min(1, WALK.gain * piece), most * piece
		local v, sum = from, zero
		for i = 1, WALK.pieces do
			local change = if i <= (free or 0) then zero else (to - v) * share
			change = if change.Magnitude > cap then change.Unit * cap else change
			v += change
			sum += v + change / 2
		end
		return sum / WALK.pieces, v
	end
	-- On ground steeper than MaxSlopeAngle it slides down with gravity. Its walk still
	-- brakes a way up, and drives it sideways and down but does not hold it back there.
	function WALK.slide(from, to, most, dt, slope, gravity)
		local piece = dt / WALK.pieces
		local share, cap = math.min(1, WALK.gain * piece), most * piece
		local down = (slope * flat).Unit
		local pull = down * (gravity * piece * slope.Y * (slope * flat).Magnitude)
		local least = math.max(0, to:Dot(down))
		local across = to - down * to:Dot(down)
		local v, sum = from, zero
		for _ = 1, WALK.pieces do
			local change = (across + down * math.max(least, v:Dot(down)) - v) * share
			v += (if change.Magnitude > cap then change.Unit * cap else change) + pull
			sum += v
		end
		return sum / WALK.pieces, v
	end
	-- A torso that rubs on a slope while the legs push: what presses it into the slope
	-- is lost, and as much of its way along it as the friction takes. Moves in pieces
	-- with `glide(at, velocity, time)`.
	function WALK.scrape(r, part, slope, p, from, target, goal, gravity, dt, glide)
		local piece = dt / WALK.pieces
		local share, cap = math.min(1, WALK.gain * piece), WALK.grip(r) * piece
		local rough = WALK.friction(r, part)
		local climb = -(slope.X * target.X + slope.Z * target.Z) * slope.Y
		local at, v, floor = p, from, 0
		for i = 1, WALK.pieces do
			local change = (target - v * flat) * share
			change = if change.Magnitude > cap then change.Unit * cap else change
			local gap = goal + climb * (i - WALK.late) * piece - at.Y
			local y = if gap > 2e-3
				then (v.Y + WALK.stiffness * piece * gap) / (1 + WALK.damping * piece + WALK.stiffness * piece * piece)
				else v.Y - gravity * piece
			v = V(v.X + change.X, y, v.Z + change.Z)
			local next, _, hit, _, _, _, face = glide(at, v, piece)
			at = next
			if hit ~= 0 then
				floor = hit
				local into = -v:Dot(face)
				if into > 0 then
					v += face * into
					local pace = v.Magnitude
					v *= if pace > 1e-6 then math.max(0, 1 - rough * into / pace) else 0
				end
			end
		end
		return at, v, floor
	end
	-- A walk to `r.goal`, in the space of `r.part` if it has one. It ends a stud from
	-- there along the ground, or a sixteenth of a second away at the speed it moves with,
	-- rises and falls counted, as Studio showed on 2026-12-25. It also ends once the part
	-- leaves the world, or after eight seconds, whether the humanoid can walk or not.
	function WALK.toGoal(h, r, world, now)
		local part, goal = r.part, r.goal
		local gone = part and not part:IsDescendantOf(world)
		if part and not gone then
			goal = part.CFrame:PointToWorldSpace(goal)
		end
		local delta = (goal - r.root.Position) * flat
		-- The dead never arrive, and give up when their time is over.
		local arrived = not host.deceased(h) and (gone or delta.Magnitude <= math.max(1, r.root.AssemblyLinearVelocity.Magnitude / 16))
		if arrived or now - r.sent > 8 - 1e-4 then
			r.goal, r.part, r.dir = nil, nil, zero
			h.MoveToFinished:fire(arrived)
		elseif delta == delta then
			r.dir = delta.Unit
		else
			r.dir = r.root.CFrame.LookVector * flat
		end
	end
	-- A humanoid that leans, as after getting up or once a script tilts it, straightens
	-- within a few frames and sways a little past, as Studio showed on 2026-12-23.
	-- `r.sway` is how fast it turns.
	function WALK.straighten(cf, r, dt)
		local pull, damping = 8800, 120
		local axis = cf.UpVector:Cross(up)
		local lean, w = math.atan2(axis.Magnitude, cf.UpVector.Y), r.sway or 0
		axis = if axis.Magnitude > 1e-6 then axis.Unit else cf.RightVector
		if r.about and r.about:Dot(axis) < 0 then
			w = -w
		end
		local piece, turned = dt / 4, 0
		for _ = 1, 4 do
			w = (w + pull * math.sin(lean - turned) * piece) / (1 + damping * piece)
			turned += w * piece
		end
		if math.abs(lean - turned) < 1e-3 and math.abs(w) < 0.02 then
			r.sway, r.about = nil, nil
			return CFrame.new(cf.Position) * CFrame.fromAxisAngle(axis, lean) * cf.Rotation
		end
		r.sway, r.about = w, axis
		return CFrame.new(cf.Position) * CFrame.fromAxisAngle(axis, turned) * cf.Rotation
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
		for i = 1, #hits, 4 do
			local part = parts[hits[i]]
			if part and part.CanCollide and not part:IsDescendantOf(h.Parent) then
				return false
			end
		end
		return true
	end
	-- What a humanoid walks into turns it. It is a rigid body that its walk pushes on at
	-- its middle, which touches the wall somewhere else: at a corner of its own until its
	-- nearest side lies flat, or at the wall's edge, which it turns about until it slips
	-- past. Friction holds it at up to about 17 degrees, and AutoRotate turns it back.
	-- `from` and `to` are its middle before and after the frame, `v` its velocity and
	-- `target` the one it walks at. Returns how far it moves, its velocity, how far it
	-- turns and its speed of turning, or nil when nothing holds it.
	function WALK.press(r, auto, contacts, from, to, v, target, torso, dt)
		local list = {}
		for i = 1, #contacts, 4 do
			local part, n = parts[contacts[i]], (contacts[i + 2] * flat).Unit
			if target:Dot(n) < -0.1 then
				table.insert(list, {
					arm = (contacts[i + 1] - to) * flat,
					n = n,
					t = n:Cross(up),
					gap = math.max(0, contacts[i + 3]) + (from - to):Dot(n),
					rub = if part then WALK.friction(r, part) else 0.3,
					push = 0,
					drag = 0,
				})
			end
		end
		if #list == 0 then
			return nil
		end
		local look = r.root.CFrame.LookVector
		local left = 0
		if auto then
			left = math.atan2(-auto.X, -auto.Z) - math.atan2(-look.X, -look.Z)
			left = (left + math.pi) % (2 * math.pi) - math.pi
		end
		-- Its inertia for turning, by its mass.
		local inertia = WALK.inertia * (torso.X * torso.X + torso.Z * torso.Z)
		local piece = dt / WALK.pieces
		local share, cap = math.min(1, WALK.gain * piece), WALK.drive * piece
		local spin, turned, moved = r.turning or 0, 0, zero
		v *= flat
		for _ = 1, WALK.pieces do
			local change = (target - v) * share
			v += if change.Magnitude > cap then change.Unit * cap else change
			spin += (if auto then WALK.upright * (left - turned) else 0) * piece
			spin /= 1 + WALK.steady * piece
			for _, c in list do
				c.push, c.drag = 0, 0
			end
			for _ = 1, 8 do
				for _, c in list do
					local lever = up:Cross(c.arm)
					local speed = -(v + lever * spin):Dot(c.n) - math.max(0, c.gap) / piece
					local most = lever:Dot(c.n)
					local push = math.max(0, c.push + speed / (1 + most * most / inertia))
					v += c.n * (push - c.push)
					spin += most * (push - c.push) / inertia
					c.push = push
					local hold = lever:Dot(c.t)
					local slide = -(v + lever * spin):Dot(c.t)
					local drag = math.clamp(c.drag + slide / (1 + hold * hold / inertia), -c.rub * push, c.rub * push)
					v += c.t * (drag - c.drag)
					spin += hold * (drag - c.drag) / inertia
					c.drag = drag
				end
			end
			for _, c in list do
				c.gap += (v + up:Cross(c.arm) * spin):Dot(c.n) * piece
			end
			turned += spin * piece
			moved += v * piece
		end
		return moved, v, turned, spin
	end
	function WALK.bounce(r, part, body)
		local own = (body or r.root).CurrentPhysicalProperties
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
	-- the slope under a walk. One that lands gives a little more in its first frame, as
	-- Studio showed on 2026-12-23. Returns the mean and the last vertical velocity.
	function WALK.hover(from, speed, goal, slope, pace, gravity, dt, free, most, lands)
		local stiffness, damping = WALK.stiffness, WALK.damping
		if lands then
			stiffness, damping = WALK.falling[1], WALK.falling[2]
		end
		local piece, y = dt / WALK.pieces, from
		local climb = if goal then -(slope.X * pace.X + slope.Z * pace.Z) * slope.Y else 0
		for i = 1, WALK.pieces do
			local at = goal and goal + climb * (i - WALK.late) * piece
			local gap = if at then at - y else -1
			local falling = if i <= free then speed else speed - gravity * piece
			if math.abs(gap) <= 2e-3 and math.abs(speed) <= 1 then
				speed, y = 0, at
				continue
			elseif gap > (if lands and speed < -40 then -0.004 else 2e-3) then
				speed = (speed + stiffness * piece * gap) / (1 + damping * piece + stiffness * piece * piece)
			elseif at and most and gap < -WALK.slack then
				speed = falling - math.clamp(speed + math.min(WALK.pull, WALK.tug * (-gap - WALK.slack)), 0, most)
			else
				speed = falling
			end
			y += speed * piece
		end
		return (y - from) / dt, speed
	end
	-- A frame under a ceiling that the head reaches at the height `room`. It sinks in for
	-- the rest of a piece, bounces off at the start of the next, and is pushed out by most
	-- of what it is in deeper than a twentieth of a stud, as Studio showed on 2026-12-23.
	-- Returns what `hover` does, and whether it ends inside.
	function WALK.knock(from, speed, room, bounce, gravity, dt, free)
		local piece, y = dt / WALK.pieces, from
		for i = 1, WALK.pieces do
			local over = y - room + WALK.reach
			if over > 0 and speed > 0 then
				speed *= -bounce
			elseif i > free then
				speed -= gravity * piece
			end
			y += speed * piece - WALK.out * math.max(over - WALK.sunk, 0)
		end
		return (y - from) / dt, speed, y > room - WALK.reach or nil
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
		for i = 1, #list, 4 do
			local part = parts[list[i]]
			if part and (part.CanCollide or terrainParts[list[i]]) and not part:IsDescendantOf(h.Parent) and not (own and part:IsDescendantOf(own)) then
				local at = list[i + 3]
				return part, host.terrainMaterial(list[i], at) or part.Material, at.Y
			end
		end
		return nil
	end
	-- One held by an anchored part still tells the floor from the air.
	function WALK.held(h, r, p, stand, dt)
		local S = host.enumItems(Enum.HumanoidStateType)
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
	-- Where the footprints of two characters touch, seen from above: the way from the first
	-- to the second, and up to two points with the gap there. `between` is from the middle
	-- of the first to that of the second, and `ha` and `hb` are half their sizes.
	function WALK.touch(a, b, between, ha, hb)
		local most, n, owner = -math.huge, nil, nil
		for i, axis in { a.right, a.back, b.right, b.back } do
			local dist = between:Dot(axis)
			local ra = ha.X * math.abs(a.right:Dot(axis)) + ha.Z * math.abs(a.back:Dot(axis))
			local rb = hb.X * math.abs(b.right:Dot(axis)) + hb.Z * math.abs(b.back:Dot(axis))
			local apart = math.abs(dist) - ra - rb
			if apart > most + 1e-4 then
				most, n, owner = apart, if dist < 0 then -axis else axis, i
			end
		end
		-- The side of one lies along `t`; the nearest side of the other is cut to its length.
		local first = owner <= 2
		local one, other, h, g = a, b, ha, hb
		local out, middle = n, between
		if not first then
			one, other, h, g, out, middle = b, a, hb, ha, -n, -between
		end
		local wide = owner % 2 == 1
		local t, deep, long = if wide then one.back else one.right, if wide then h.X else h.Z, if wide then h.Z else h.X
		local x, z = other.right:Dot(out), other.back:Dot(out)
		local face, side, away, half
		if math.abs(x) > math.abs(z) then
			face, side, away, half = other.right * -math.sign(x), other.back, g.X, g.Z
		else
			face, side, away, half = other.back * -math.sign(z), other.right, g.Z, g.X
		end
		local at = middle + face * away
		local slope, start = side:Dot(t), at:Dot(t)
		local list = {}
		for _, end_ in { -half, half } do
			local along = start + slope * end_
			local cut = math.clamp(along, -long, long)
			local point = at + side * (if math.abs(slope) > 1e-4 then end_ + (cut - along) / slope else end_)
			table.insert(list, { point = if first then point else point + between, gap = point:Dot(out) - deep })
		end
		return most, n, list
	end
	-- What `press` does, for characters that touch each other: each is pushed on by its
	-- walk, turned by where it is touched and turned back by AutoRotate, as Studio showed
	-- on 2026-12-25. So two that meet off their middles turn until they slip past.
	-- A body has its velocity `x`, `z`, the one it walks at `tx`, `tz`, its `spin`, what is
	-- `left` to turn, whether it has just stopped climbing (`free`), its inverse mass `w` and the inverse of its inertia `i`. A contact
	-- has the bodies `a` and `b`, the way `nx`, `nz` from one to the other, the arms to
	-- the point from both middles, the `gap` and the friction `rub`.
	function WALK.meet(bodies, contacts, dt)
		local piece = dt / WALK.pieces
		-- It pushes with 840 studs a second squared of its own mass, which moves one twice as
		-- heavy at 2.8 to 3.6 studs a second and one ten times as heavy at 0.5.
		local share, cap = math.min(1, WALK.gain * piece), WALK.drive * piece
		local upright, steady = WALK.upright * piece, 1 + WALK.steady * piece
		for _, c in contacts do
			-- How a push along the way, and one across it, turns each: x of `up:Cross(arm)`
			-- is the arm's z, and z of it is minus the arm's x.
			c.na, c.nb = c.az * c.nx - c.ax * c.nz, c.bz * c.nx - c.bx * c.nz
			c.ta, c.tb = -c.az * c.nz - c.ax * c.nx, -c.bz * c.nz - c.bx * c.nx
			local a, b = c.a, c.b
			c.kn = a.w + b.w + c.na * c.na * a.i + c.nb * c.nb * b.i
			c.kt = a.w + b.w + c.ta * c.ta * a.i + c.tb * c.tb * b.i
		end
		for piece_ = 1, WALK.pieces do
			for _, b in bodies do
				local gain = if b.free and piece_ <= 2 then 0 else share
				local x, z = (b.tx - b.x) * gain, (b.tz - b.z) * gain
				local size = math.sqrt(x * x + z * z)
				if size > cap and not b.free then
					x, z = x * cap / size, z * cap / size
				end
				b.x += x
				b.z += z
				b.spin = (b.spin + (if b.left then upright * (b.left - b.turned) else 0)) / steady
			end
			for _, c in contacts do
				c.push, c.drag = 0, 0
			end
			for _ = 1, 4 do
				for _, c in contacts do
					local a, b, nx, nz = c.a, c.b, c.nx, c.nz
					local closing = (a.x - b.x) * nx + (a.z - b.z) * nz + a.spin * c.na - b.spin * c.nb
					local push = math.max(0, c.push + (closing - math.max(0, c.gap) / piece) / c.kn)
					local more = push - c.push
					c.push = push
					a.x -= nx * more * a.w
					a.z -= nz * more * a.w
					a.spin -= c.na * more * a.i
					b.x += nx * more * b.w
					b.z += nz * more * b.w
					b.spin += c.nb * more * b.i
					local tx, tz = -nz, nx
					local slide = (a.x - b.x) * tx + (a.z - b.z) * tz + a.spin * c.ta - b.spin * c.tb
					local drag = math.clamp(c.drag + slide / c.kt, -c.rub * push, c.rub * push)
					more = drag - c.drag
					c.drag = drag
					a.x -= tx * more * a.w
					a.z -= tz * more * a.w
					a.spin -= c.ta * more * a.i
					b.x += tx * more * b.w
					b.z += tz * more * b.w
					b.spin += c.tb * more * b.i
				end
			end
			for _, c in contacts do
				local a, b = c.a, c.b
				c.gap -= ((a.x - b.x) * c.nx + (a.z - b.z) * c.nz + a.spin * c.na - b.spin * c.nb) * piece
			end
			for _, b in bodies do
				b.mx += b.x * piece
				b.mz += b.z * piece
				b.turned += b.spin * piece
			end
		end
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
