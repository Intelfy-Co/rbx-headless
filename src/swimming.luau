-- Humanoids in terrain water, as Studio 0.751 moved R6 and R15 rigs in playtests on
-- 2026-12-23, in pieces of 1/240 of a second.
--
-- A swimmer floats and drags like any other body in water (water.luau), with all of its
-- limbs. While it is asked to move no faster than WalkSpeed it is pulled toward that
-- velocity, up and down too, by 35 a second and with a force of at most 10000, or 1000
-- upward. A jump throws it up by 500 studs/s² for one piece of the frame. Its head turns
-- toward where it goes, and its front down.
return function(host)
	local V = Vector3.new
	local S = host.enumItems(Enum.HumanoidStateType)
	local up, zero, flat = Vector3.yAxis, Vector3.zero, V(1, 0, 1)
	local PIECE = 1 / 240
	local PULL, MOST, LIFT, LEAP = 35, 10000, 1000, 500
	local TURN, FACE, STEADY = 700, 510, 90
	local swim = {}
	host.swim = swim

	-- The parts of a character that water acts on.
	local function hull(r)
		local root = r.root
		local h = { frame = root.CFrame, places = {}, sizes = {}, kinds = {}, volumes = {} }
		h.center = h.frame:PointToObjectSpace(root.AssemblyCenterOfMass)
		if not host.hasWater then
			return h
		end
		for _, p in host.assemblyParts(root) do
			if p.CanCollide then
				table.insert(h.places, p.CFrame)
				table.insert(h.sizes, p.Size)
				table.insert(h.kinds, host.soakShape(p))
				table.insert(h.volumes, host.volumeOf(p))
			end
		end
		return h
	end
	-- What water does to them: what lifts it, and how much each way it drags, as the
	-- columns of a matrix in the root's own frame, and those for its turning, since each
	-- part drags by the speed of its own middle, then whether some of it is dry.
	local function water(h, v, moved)
		return host.ground().float(h.frame, h.center, h.places, h.sizes, h.kinds, h.volumes, moved, v)
	end
	local function torso(r)
		local model = r.root.Parent
		return model and (model:FindFirstChild("UpperTorso") or model:FindFirstChild("Torso")) or r.root
	end
	-- Whether its torso reaches the water, when moved: it swims while it does.
	function swim.reaches(r, moved)
		if not host.hasWater then
			return false
		end
		local t = torso(r)
		if not t:IsA("BasePart") then
			t = r.root
		end
		local cf, size = t.CFrame + (moved or zero), t.Size
		local half = (math.abs(cf.RightVector.Y) * size.X + math.abs(cf.UpVector.Y) * size.Y + math.abs(cf.LookVector.Y) * size.Z) / 2
		local level = host.waterLevel(CFrame.new(cf.Position), Vector3.one * (2 * half))
		return level ~= nil and level > cf.Y - half
	end
	-- Swimming fires when its speed is over a twentieth off the one it last told. Less
	-- than half a stud a second counts as none.
	function swim.tell(h, r, v)
		local pace = v.Magnitude
		pace = if pace < 0.5 then 0 else pace
		local last = r.swam or 0
		if pace ~= last and (pace == 0 or math.abs(pace - last) > 0.05 * last) then
			r.swam = pace
			host.humanoidEvent(h, "Swimming", pace)
		end
	end
	-- It begins to swim.
	function swim.enter(h, r, v, state)
		r.swam = 0
		host.humanoidEvent(h, "Swimming", 0)
		swim.tell(h, r, v)
		state(h, S.Swimming)
	end
	-- Whether a jump leaves the water: the voxel over the root's has none.
	function swim.surfaced(p)
		local over = V(math.floor(p.X / 4) + 0.5, math.floor(p.Y / 4) + 1.5, math.floor(p.Z / 4) + 0.5) * 4
		return host.waterLevel(CFrame.new(over), Vector3.one * 3.9) == nil
	end
	-- What it collides with: its body with the limbs as one box, and its head, both as
	-- their middles from the root's and their half sizes.
	function swim.shape(r, torsoHalf, headAt, head)
		local root, lo, hi = r.root, -torsoHalf, torsoHalf
		for _, p in host.assemblyParts(root) do
			if p.CanCollide and p.Name ~= "Head" and p.Parent == root.Parent then
				local at = root.CFrame:ToObjectSpace(p.CFrame)
				local half = (at.RightVector:Abs() * p.Size.X + at.UpVector:Abs() * p.Size.Y + at.LookVector:Abs() * p.Size.Z) / 2
				lo, hi = lo:Min(at.Position - half), hi:Max(at.Position + half)
			end
		end
		local boxes = { (lo + hi) / 2, (hi - lo) / 2 }
		if headAt then
			table.insert(boxes, headAt)
			table.insert(boxes, head)
		end
		return boxes
	end
	-- What water does in a frame to a character that does not swim, as its change of
	-- velocity.
	function swim.drag(r, v, gravity, dt)
		local h = hull(r)
		local lift, x, y, z, _, _, _, partly = water(h, v, zero)
		if lift == 0 and water(h, v, v * dt) == 0 then
			return zero
		end
		local mass, turn = r.root.AssemblyMass, r.root.CFrame.Rotation
		local start, moved = v, zero
		for i = 1, 4 do
			if partly then
				lift, x, y, z = water(h, v, moved)
			end
			local own = turn:VectorToObjectSpace(v)
			local slow = turn:VectorToWorldSpace(x * own.X + y * own.Y + z * own.Z)
			local push = (up * (lift * gravity) - slow) / mass
			v += push * (dt / 4)
			moved += (v - up * (gravity * dt * i / 4)) * (dt / 4)
		end
		return v - start
	end
	-- A frame of swimming from velocity v toward a direction: the mean and the last
	-- velocity, the new rotation, and how fast it turns.
	function swim.stroke(r, v, dir, pace, jumps, gravity, dt, faces)
		local root = r.root
		local shell = hull(r)
		local center = shell.center
		local lift, x, y, z, tx, ty, tz, partly = water(shell, v, zero)
		local mass = root.AssemblyMass
		local turn, w = root.CFrame.Rotation, root.AssemblyAngularVelocity
		local held = turn * center
		local goes = dir.Magnitude > 0.01
		local n = math.max(1, math.round(dt / PIECE))
		local h, mean = dt / n, zero
		for i = 1, n do
			if partly and i > 1 then
				lift, x, y, z, tx, ty, tz = water(shell, v, mean * dt)
			end
			local fall = up * ((lift / mass - 1) * gravity)
			local own = turn:VectorToObjectSpace(v)
			local spun = turn:VectorToObjectSpace(w)
			local a = fall
				- turn:VectorToWorldSpace(
						x * own.X + y * own.Y + z * own.Z + tx * spun.X + ty * spun.Y + tz * spun.Z
					)
					/ mass
			if goes and v.Magnitude <= pace then
				local force = (dir * pace - v) * (PULL * mass)
				local level = force * flat
				if level.Magnitude > MOST then
					level = level.Unit * MOST
				end
				a += (level + up * math.clamp(force.Y, -MOST, LIFT)) / mass
			end
			if jumps and i == 1 then
				a += up * (LEAP * PIECE / h)
			end
			-- Its head goes ahead, half a part toward where it faces, and its front looks down.
			local lean = zero
			if goes then
				local ahead = dir * flat
				if ahead.Magnitude < 0.01 then
					ahead = turn.LookVector * flat
				end
				ahead = if ahead.Magnitude > 1e-3 then ahead.Unit else zero
				local head = dir + ahead * 0.5
				lean = turn.UpVector:Cross(head) * TURN
				if faces and ahead ~= zero then
					lean += turn.LookVector:Cross(head.Unit:Cross(ahead:Cross(up))) * FACE
				end
			else
				lean = turn.UpVector:Cross(up) * TURN
			end
			w += (lean - w * STEADY) * h
			v += a * h
			mean += v / n
			local spin = w.Magnitude
			if spin > 1e-5 then
				turn = CFrame.fromAxisAngle(w / spin, spin * h) * turn
			end
		end
		if w.Magnitude < 1e-3 and not goes and turn.UpVector.Y > 1 - 1e-7 then
			w = zero
		end
		turn = turn:Orthonormalize()
		-- It turns about its center of mass.
		return mean + (held - turn * center) / dt, v, turn, w
	end
end
