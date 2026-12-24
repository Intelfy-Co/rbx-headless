-- What a VehicleSeat does to wheels on legacy hinges: by how much each wheel's turn
-- grows in a frame, from where it was set. The car floats and is held to its speed.
workspace.Gravity = 0
local RunService = game:GetService("RunService")
local X, Y, Z = Vector3.xAxis, Vector3.yAxis, Vector3.zAxis
local jobs = {}
local function block(name, size, at)
	local p = Instance.new("Part")
	p.Name, p.Size, p.CFrame = name, size, at
	p.CustomPhysicalProperties = PhysicalProperties.new(1, 0.5, 0, 1, 1)
	return p
end
local function rig(o)
	local m = Instance.new("Model")
	local at = CFrame.new(60 * (#jobs % 14), 60, 200 * (#jobs // 14)) * (o.turn or CFrame.identity)
	local seat = Instance.new("VehicleSeat")
	seat.CFrame, seat.Size, seat.Parent = at, V(4, 1, 8), m
	seat.CustomPhysicalProperties = PhysicalProperties.new(1, 0.5, 0, 1, 1)
	seat.Torque = 0.3
	for k, v in o.seat or {} do (seat :: any)[k] = v end
	local ballast = block("Ballast", V(20, 20, 20), at * CFrame.new(0, 16, 0))
	ballast.CustomPhysicalProperties = PhysicalProperties.new(100, 0.5, 0, 1, 1)
	local weld = Instance.new("Weld")
	weld.Part0, weld.Part1, weld.C0, weld.Parent = seat, ballast, CFrame.new(0, 16, 0), seat
	ballast.Parent = m
	if o.v or o.w then
		local a, line, turn = Instance.new("Attachment"), Instance.new("LinearVelocity"), Instance.new("AngularVelocity")
		a.Parent = seat
		line.Attachment0, line.RelativeTo, line.MaxForce = a, Enum.ActuatorRelativeTo.World, math.huge
		turn.Attachment0, turn.RelativeTo, turn.MaxTorque = a, Enum.ActuatorRelativeTo.World, math.huge
		line.VectorVelocity, turn.AngularVelocity = o.v or Vector3.zero, o.w or Vector3.zero
		line.Parent, turn.Parent = seat, seat
	end
	local wheels = {}
	for i, w in o.wheels or { { 1, 0 }, { -1, 0 } } do
		local d = o.d or 2
		local offset = CFrame.new(w[1] * 2.6, 0, w[2]) * (o.lean or CFrame.identity)
		local p = block("Wheel" .. i, V(1, d, d), at * offset)
		p.Shape = Enum.PartType.Cylinder
		p.Parent = m
		local j = Instance.new(o.joint or "Rotate") :: any
		-- The hinge turns about Z, which points out of the seat.
		local axis = CFrame.fromMatrix(Vector3.zero, -w[1] * Z, Y, w[1] * X)
		if o.flip then
			j.Part0, j.Part1, j.C0, j.C1 = p, seat, axis, offset * axis
		else
			j.Part0, j.Part1, j.C0, j.C1 = seat, p, offset * axis, axis
		end
		j.Parent = if o.flip then p else seat
		wheels[i] = p
	end
	m.Parent = workspace
	return seat, wheels, m
end
local function middle(list)
	local sorted = table.clone(list)
	table.sort(sorted)
	return sorted[(#sorted + 1) // 2]
end
local function drive(name, o)
	local seat, wheels, m = rig(o)
	table.insert(jobs, { name, function()
		task.wait(0.1)
		local hinges = seat.AreHingesDetected
		seat.ThrottleFloat, seat.SteerFloat = o.t or 0, o.s or 0
		if o.before then o.before(seat, wheels) end
		if o.spin then
			for i, w in wheels do
				w.AssemblyAngularVelocity = seat.AssemblyAngularVelocity + w.CFrame.RightVector * o.spin[(i - 1) % 2 + 1]
			end
		end
		local was, gains, rest = {}, {}, {}
		for i = 1, 8 do
			RunService.Heartbeat:Wait()
			for k, w in wheels do
				local now = (w.AssemblyAngularVelocity - seat.AssemblyAngularVelocity):Dot(w.CFrame.RightVector)
				-- The first frames may still go by what was set before.
				if i > 3 then
					gains[k], rest[k] = gains[k] or {}, rest[k] or {}
					table.insert(gains[k], now - was[k])
					table.insert(rest[k], now / was[k])
				end
				was[k] = now
			end
		end
		local list = {}
		for k, l in gains do
			local sizes, total = {}, 0
			for i, g in l do sizes[i] = math.abs(g) total += g end
			local size = middle(sizes)
			if o.eases then
				list[k] = string.format("x%.3f", middle(rest[k]))
			elseif math.abs(total) < 1.5 * size then
				list[k] = if size < 0.02 then "still" else string.format("to and fro %.2f", size)
			else
				list[k] = string.format("%.2f", middle(l))
			end
		end
		m:Destroy()
		return `{hinges} hinges: {table.concat(list, ", ")}`
	end })
end
drive("still", {})
drive("forward", { t = 1 })
drive("back", { t = -1 })
drive("right", { s = 1 })
drive("left", { s = -1 })
drive("forward right", { t = 1, s = 1, spin = { 60, 60 } })
drive("back left", { t = -1, s = -1, spin = { 60, 60 } })
drive("brakes from rest", { t = 1, s = 1 })
for _, t in { 0.4, 0.6, -0.4, -0.6 } do
	drive(`throttle {t}`, { t = t })
	drive(`steer {t}`, { s = t })
end
for _, v in { 5, 24, 24.8, 26, 60 } do
	drive(`forward at {v}`, { t = 1, v = -Z * v, spin = { 60, 60 } })
	drive(`right at {v}`, { s = 1, v = -Z * v, spin = { 60, 60 } })
end
drive("falling", { t = 1, v = -Y * 40, spin = { 60, 60 } })
for _, w in { 0.05, -0.05, 0.5, 1.5, -1.5, 4 } do
	drive(`forward yaw {w}`, { t = 1, w = Y * w, spin = { 60, 60 } })
	drive(`right yaw {w}`, { s = 1, w = Y * w, spin = { 60, 60 } })
end
for _, d in { 1.5, 3, 5 } do drive(`wheels of {d}`, { t = 1, d = d }) end
for _, T in { 0, 0.05, 1, -0.3 } do drive(`torque {T}`, { t = 1, seat = { Torque = T } }) end
drive("too fast already", { t = 1, spin = { 250, -250 } })
drive("four wheels", { t = 1, wheels = { { 1, 3 }, { -1, 3 }, { 1, -3 }, { -1, -3 } } })
drive("one wheel", { t = 1, wheels = { { 1, 0 } } })
drive("flipped", { t = 1, flip = true })
drive("flipped right", { s = 1, flip = true })
drive("disabled", { t = 1, seat = { Disabled = true } })
drive("anchored", { t = 1, seat = { Anchored = true } })
drive("other way up", { t = 1, turn = CFrame.Angles(math.pi, 0, 0) })
drive("on its side", { t = 1, turn = CFrame.Angles(0, 0, math.pi / 2) })
for _, a in { 30, 36, 38, 60 } do
	drive(`leaning {a}`, { t = 1, lean = CFrame.Angles(0, math.rad(a), 0) })
end
for _, k in { "RotateP", "RotateV", "Weld" } do drive(k, { t = 1, joint = k }) end
drive("hinge switched off", { t = 1, before = function(seat) seat.Rotate.Enabled = false end })
drive("coasting", { spin = { 80, -80 } })
drive("coasting slowly", { spin = { 5, -5 }, eases = true })
drive("coasting slowly torque 0.1", { spin = { 5, -5 }, eases = true, seat = { Torque = 0.1 } })
drive("coasting slowly torque 1", { spin = { 5, -5 }, eases = true, seat = { Torque = 1 } })
drive("coasting torque -0.3", { spin = { 80, -80 }, seat = { Torque = -0.3 } })
-- Settings chosen at random.
local random = Random.new(539)
local function one(list) return list[random:NextInteger(1, #list)] end
for i = 1, 120 do
	local limit, turn = one({ 5, 15, 25, 60 }), one({ 0, 0.5, 1, 3 })
	local speed, yaw = one({ 0, 0, limit * 0.5, limit - 0.7, limit - 1.3, limit + 2, 40 }), one({ 0, 0, 0.08, -0.12, 0.7, -0.8, 1.7, -2.5 })
	local way = one({ X, -X, Z, -Z, Y, Vector3.new(0.6, 0, 0.8) })
	drive(`random {i}`, {
		t = one({ -1, 0, 1 }), s = one({ -1, 0, 1 }), v = way * speed, w = Y * yaw, d = one({ 2, 3 }), flip = random:NextNumber() < 0.3,
		spin = one({ { 90, 90 }, { -90, 90 }, { 90, -90 }, { -90, -90 } }),
		seat = { MaxSpeed = limit, TurnSpeed = turn, Torque = one({ 0.1, 0.2, 0.3, 0.5 }) },
	})
end
local left = #jobs
for _, j in jobs do task.spawn(function() T(j[1], j[2]) left -= 1 end) end
while left > 0 do task.wait() end
table.sort(out)
