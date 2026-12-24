-- Where a ParticleEmitter's particles start, how they move and what they look like, for
-- src/effects.luau, which keeps them, and src/plumes.luau, which draws them. Measured on
-- pictures Studio took.
return function(host, env)
	local raw = host.rawGet
	local rng = env.Random.new(host.seed + 5852)
	local sparks = {}
	local x, y, z = Vector3.xAxis, Vector3.yAxis, Vector3.zAxis
	-- Each direction with the one a cylinder lies along, which SpreadAngle.X turns around,
	-- and the one SpreadAngle.Y turns around.
	local FRAMES = {
		Top = { y, x, z },
		Bottom = { -y, x, z },
		Right = { x, z, y },
		Left = { -x, -z, y },
		Front = { -z, x, y },
		Back = { z, -x, y },
	}
	local function within(range)
		return range.Min + rng:NextNumber() * (range.Max - range.Min)
	end
	-- Where an emitter is, how big, and how fast it moves.
	function sparks.pose(e)
		local o = raw(e, "Parent")
		local at = CFrame.identity
		local size = Vector3.zero
		if o and raw(o, "ClassName") == "Attachment" then
			while o and raw(o, "ClassName") == "Attachment" do
				at = raw(o, "CFrame") * at
				o = raw(o, "Parent")
			end
		elseif o then
			size = raw(o, "Size")
		end
		if not o or not o:IsA("BasePart") then
			return at, size, Vector3.zero
		end
		return raw(o, "CFrame") * at, size, if raw(e, "VelocityInheritance") ~= 0 then o.AssemblyLinearVelocity else Vector3.zero
	end
	-- A place in the shape, from -1 to 1 along each of its axes, and which way is out of it.
	local function place(e, way, long, side)
		local shape, surface = e.Shape.Name, e.ShapeStyle.Name == "Surface"
		local part = math.clamp(e.ShapePartial, 0, 1)
		local around = rng:NextNumber() * 2 * math.pi
		if shape == "Sphere" then
			-- As much of it as ShapePartial's angle from the top takes in.
			local up = 1 - rng:NextNumber() * (1 - math.cos(math.pi * part))
			local r = math.sqrt(math.max(1 - up * up, 0))
			local far = if surface then 1 else 1 - rng:NextNumber() ^ 3
			return (way * up + long * (r * math.cos(around)) + side * (r * math.sin(around))) * far, true
		elseif shape == "Cylinder" then
			-- Its far end is ShapePartial as wide.
			local along, wide
			for _ = 1, 64 do
				along = rng:NextNumber()
				wide = 1 + (part - 1) * along
				if rng:NextNumber() <= (if surface then wide else wide * wide) then
					break
				end
			end
			local r = wide * if surface then 1 else math.sqrt(rng:NextNumber())
			return long * (along * 2 - 1) + way * (r * math.cos(around)) + side * (r * math.sin(around)), true, long
		elseif shape == "Disc" then
			-- A ring, ShapePartial of the way in from its edge.
			local hole = (1 - part) ^ 2
			local r = math.sqrt(hole + rng:NextNumber() * (1 - hole))
			local up = if surface then 1 else rng:NextNumber() * 2 - 1
			return way * up + long * (r * math.cos(around)) + side * (r * math.sin(around))
		end
		local up = if surface then 1 else rng:NextNumber() * 2 - 1
		return way * up + long * (rng:NextNumber() * 2 - 1) + side * (rng:NextNumber() * 2 - 1)
	end
	-- Fills in a particle that starts now, on the emitter's clock.
	function sparks.start(e, p, clock, at, size, moves)
		local frame = FRAMES[e.EmissionDirection.Name]
		local way, long, side = frame[1], frame[2], frame[3]
		local off = Vector3.zero
		if size ~= Vector3.zero then
			local spot, round, axis = place(e, way, long, side)
			off = spot * size / 2
			if round then
				local out = if axis then off - axis * off:Dot(axis) else off
				if out.Magnitude > 1e-6 then
					way = out.Unit
					long = way:Cross(if math.abs(way.Y) < 0.9 then y else x).Unit
					side = way:Cross(long)
				end
			end
		end
		local spread = e.SpreadAngle
		if spread ~= Vector2.zero then
			local a = math.rad(spread.X) * (rng:NextNumber() * 2 - 1)
			local much = math.sin(math.rad(math.min(math.abs(spread.Y), 90)))
			local s = much * (rng:NextNumber() * 2 - 1)
			way = long * s + (way * math.cos(a) + side * math.sin(a)) * math.sqrt(1 - s * s)
		end
		local mode = e.ShapeInOut.Name
		if mode == "Inward" or mode == "InAndOut" and rng:NextNumber() < 0.5 then
			way = -way
		end
		local go = way * within(e.Speed)
		if e.LockedToPart then
			p.p, p.v, p.locked = off, go, true
		else
			p.p = at * off
			p.v = at:VectorToWorldSpace(go) + moves * e.VelocityInheritance
		end
		p.at, p.born = clock, clock
		p.turn, p.spin = within(e.Rotation), within(e.RotSpeed)
		p.big, p.thin, p.flat = rng:NextNumber() * 2 - 1, rng:NextNumber() * 2 - 1, rng:NextNumber() * 2 - 1
		p.pace, p.first = within(e.FlipbookFramerate), rng:NextNumber()
	end
	-- What pushes an emitter's particles.
	function sparks.forces(e)
		local wind = Vector3.zero
		if e.WindAffectsDrag then
			local world = e:FindFirstAncestorOfClass("Workspace")
			wind = if world then world.GlobalWind else wind
		end
		return { drag = e.Drag, pull = e.Acceleration, wind = wind }
	end
	-- Where a particle is and how fast it goes. Drag halves its speed every 1 / Drag seconds.
	local function reach(p, forces, clock, at)
		local t = clock - p.at
		if t <= 0 then
			return p.p, p.v
		end
		local k = forces.drag * math.log(2)
		if math.abs(k) < 1e-6 then
			return p.p + p.v * t + forces.pull * (t * t / 2), p.v + forces.pull * t
		end
		local wind = forces.wind
		if p.locked and wind ~= Vector3.zero then
			wind = at:VectorToObjectSpace(wind)
		end
		local last = wind + forces.pull / k
		local left = math.exp(-k * t)
		return p.p + last * t + (p.v - last) * ((1 - left) / k), last + (p.v - last) * left
	end
	-- Moves particles to now, before what pushes them changes.
	function sparks.settle(list, forces, clock, at)
		for _, p in list do
			if p.at then
				p.p, p.v = reach(p, forces, clock, at)
				p.at = clock
			end
		end
	end
	-- The value of a sequence at a time from 0 to 1, `part` of its envelope away.
	local function along(keys, t, part)
		local before = keys[1]
		for i = 2, #keys do
			local key = keys[i]
			if t <= key.Time then
				local k = if key.Time > before.Time then (t - before.Time) / (key.Time - before.Time) else 1
				local a, b = before.Value, key.Value
				if type(a) ~= "number" then
					return a:Lerp(b, k)
				end
				return a + (b - a) * k + (before.Envelope + (key.Envelope - before.Envelope) * k) * (part or 0)
			end
			before = key
		end
		return if type(before.Value) == "number" then before.Value + before.Envelope * (part or 0) else before.Value
	end
	sparks.along = along

	local GRIDS = { Grid2x2 = 2, Grid4x4 = 4, Grid8x8 = 8 }
	-- Which picture of a flipbook a particle shows, the next one, and how much of that.
	local function frames(e, p, clock, n, life)
		local mode, t = e.FlipbookMode.Name, clock - p.born
		local first = if e.FlipbookStartRandom then math.floor(p.first * n) else 0
		local at = if mode == "OneShot" then t / life * n else t * p.pace
		local k = math.floor(at)
		local function frame(i)
			if mode == "OneShot" then
				return math.min(i + first, n - 1)
			elseif mode == "PingPong" then
				local lap = math.max(2 * (n - 1), 1)
				i = (i + first) % lap
				return if i < n then i else lap - i
			elseif mode == "Random" then
				local r = math.sin((i + 1) * 12.9898 + p.first * 78.233) * 43758.5453
				return math.floor((r - math.floor(r)) * n)
			end
			return (i + first) % n
		end
		return frame(k), frame(k + 1), if e.FlipbookBlendFrames then at - k else 0
	end
	-- An emitter's particles as src/scene.rs draws them: the corners of each, and what each
	-- has for itself. All of one emitter are drawn before or after all of another, by where
	-- the middle of the box around them is; of its own the nearest is on top, and of those
	-- as near the newest.
	function sparks.quads(e, list, forces, clock, camera)
		local at = sparks.pose(e)
		local eye, right, up, back = camera.Position, camera.XVector, camera.YVector, camera.ZVector
		local facing = e.Orientation.Name
		local sizes, squashes = e.Size.Keypoints, e.Squash.Keypoints
		local clears, colors = e.Transparency.Keypoints, e.Color.Keypoints
		local shows = 1 - math.clamp(e.LocalTransparencyModifier, 0, 1)
		local nearer = e.ZOffset
		local layout = e.FlipbookLayout.Name
		local wide = GRIDS[layout] or 1
		local high = wide
		if layout == "Custom" then
			wide, high = math.max(e.FlipbookSizeX, 1), math.max(e.FlipbookSizeY, 1)
		end
		local all, low, top = {}, Vector3.one * math.huge, Vector3.one * -math.huge
		for i, p in list do
			if not p.at then
				continue
			end
			local spot, v = reach(p, forces, clock, at)
			if p.locked then
				spot, v = at * spot, at:VectorToWorldSpace(v)
			end
			local life = math.max(p.dies - p.born, 1e-6)
			local t = math.clamp((clock - p.born) / life, 0, 1)
			local size = along(sizes, t, p.big)
			local clear = math.clamp(along(clears, t, p.thin), 0, 1)
			local depth = (eye - spot):Dot(back)
			if size <= 0 or clear >= 1 or depth <= 0 then
				continue
			end
			-- Its picture's right and up.
			local r, u = right, up
			if facing == "FacingCameraWorldUp" then
				u = y
			elseif facing ~= "FacingCamera" then
				if v.Magnitude < 1e-9 then
					continue
				end
				v = v.Unit
				if facing == "VelocityParallel" then
					r, u = v, v:Cross(back)
					u = if u.Magnitude > 1e-6 then u.Unit else up
				else
					r = v:Cross(y)
					r = if r.Magnitude > 1e-6 then r.Unit else -x
					u = r:Cross(v)
				end
			end
			local squash = along(squashes, t, p.flat)
			local w, h = size, size
			if squash > 0 then
				w, h = size / (1 + squash), size * (1 + squash)
			elseif squash < 0 then
				w, h = size * (1 - squash), size / (1 - squash)
			end
			-- It turns by what is left of its life.
			local turn = math.rad(p.turn + p.spin * (p.dies - clock))
			local c, s = math.cos(turn), math.sin(turn)
			r, u = r * c + u * s, u * c - r * s
			-- ZOffset puts it nearer without making it look bigger.
			local k = if nearer ~= 0 then math.max((depth - nearer) / depth, 1e-3) else 1
			local middle = eye + (spot - eye) * k
			local across, down = r * (w * k), u * (-h * k)
			local color, part = along(colors, t), (1 - clear) * shows
			local u0, v0, du, dv, mix = 0, 0, 0, 0, 0
			if wide * high > 1 then
				local a, b, m = frames(e, p, clock, wide * high, life)
				u0, v0 = a % wide / wide, a // wide / high
				du, dv, mix = b % wide / wide - u0, b // wide / high - v0, m
			end
			local u1, v1 = u0 + 1 / wide, v0 + 1 / high
			local out = {}
			for _, q in { { -across - down, u0, v0 }, { across - down, u1, v0 }, { across + down, u1, v1 }, { down - across, u0, v1 } } do
				local corner = middle + q[1]
				table.move({ corner.X, corner.Y, corner.Z, color.R, color.G, color.B, part, q[2], q[3] }, 1, 9, #out + 1, out)
			end
			-- What lies across its way does not fade by what is behind it.
			local soft = if facing == "VelocityPerpendicular" then 0 else size
			low, top = low:Min(spot), top:Max(spot)
			table.insert(all, { depth = depth, i = i, corners = out, soft = soft, next = { du, dv, mix } })
		end
		table.sort(all, function(a, b)
			return if a.depth ~= b.depth then a.depth > b.depth else a.i < b.i
		end)
		local out, own = {}, {}
		-- Of a beam and an emitter as far away the emitter is on top.
		local far = (eye - (low + top) / 2).Magnitude - nearer - 1e-3
		for i, q in all do
			table.move(q.corners, 1, 36, i * 36 - 35, out)
			table.move({ far, q.soft, q.next[1], q.next[2], q.next[3] }, 1, 5, i * 5 - 4, own)
		end
		return out, own
	end
	return sparks
end
