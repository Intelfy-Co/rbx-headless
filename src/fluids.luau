-- AtmosphereSensor and FluidForceSensor, fitted to a Studio playtest on 2026-12-22,
-- since Roblox documents what they measure but not how.
-- * Air thins with height: Workspace.AirDensity times 0.05 for every 100,000 studs.
-- * The wind a sensor feels is three times GlobalWind, less its part's velocity.
-- * Each triangle of a part's surface pushes back along its normal with half the
--   density times its area, its speed through the air and its speed along the normal,
--   both at its center. Blocks and wedges match Studio's readings to its precision,
--   and balls and cylinders within 2%. Other parts are measured as their box.
-- * The center of pressure is the force crossed with the torque over the squared
--   force, from the position evaluated.
-- With Workspace.FluidForces Experimental the same forces push loose bodies and
-- living characters before each step.
return function(host, env, holder)
	local V = Vector3.new
	local raw = host.rawGet
	local function worldOf(part)
		return part:FindFirstAncestorOfClass("Workspace")
	end
	-- Roblox documents that air stays as dense below a height of 0 as at it.
	local function density(world, y)
		return world.AirDensity * 0.05 ^ (math.max(y, 0) / 100000)
	end
	local WIND = 3

	-- Unit shapes as lists of triangles, scaled to a part's Size.
	local function box()
		local list = {}
		for _, axis in { { V(1, 0, 0), V(0, 1, 0), V(0, 0, 1) }, { V(0, 1, 0), V(0, 0, 1), V(1, 0, 0) }, { V(0, 0, 1), V(1, 0, 0), V(0, 1, 0) } } do
			for _, sign in { 0.5, -0.5 } do
				-- Opposite faces are cut along opposite diagonals, so a turning block feels
				-- no torque across its axis, as in Studio.
				local c, a, b = axis[1] * sign, axis[2] * sign, axis[3] / 2
				table.insert(list, { c - a - b, c + a - b, c + a + b })
				table.insert(list, { c - a - b, c + a + b, c - a + b })
			end
		end
		return list
	end
	-- A prism falling from the top back edge to the bottom front one.
	local function wedge()
		local lf, rf = V(-0.5, -0.5, -0.5), V(0.5, -0.5, -0.5)
		local lb, rb = V(-0.5, -0.5, 0.5), V(0.5, -0.5, 0.5)
		local lt, rt = V(-0.5, 0.5, 0.5), V(0.5, 0.5, 0.5)
		return { { lf, rf, rb }, { lf, rb, lb }, { lb, rb, rt }, { lb, rt, lt }, { lf, rf, rt }, { lf, rt, lt }, { lf, lb, lt }, { rf, rb, rt } }
	end
	-- A pyramid with its apex at the top right front corner.
	local function corner()
		local lf, rf = V(-0.5, -0.5, -0.5), V(0.5, -0.5, -0.5)
		local lb, rb = V(-0.5, -0.5, 0.5), V(0.5, -0.5, 0.5)
		local top = V(0.5, 0.5, -0.5)
		return { { lf, rf, rb }, { lf, rb, lb }, { lf, rf, top }, { rf, rb, top }, { rb, lb, top }, { lb, lf, top } }
	end
	-- A round shape about the X axis, from (x, radius) rings.
	local function lathe(rings, sides)
		local list = {}
		for i = 2, #rings do
			local a, b = rings[i - 1], rings[i]
			for k = 0, sides - 1 do
				local t0, t1 = 2 * math.pi * k / sides, 2 * math.pi * (k + 1) / sides
				local function at(ring, t)
					return V(ring[1], math.cos(t) * ring[2], math.sin(t) * ring[2])
				end
				local p, q, r, s = at(a, t0), at(a, t1), at(b, t0), at(b, t1)
				table.insert(list, { p, q, s })
				table.insert(list, { p, s, r })
			end
		end
		return list
	end
	local SHAPES = { Block = box(), Wedge = wedge(), CornerWedge = corner() }
	SHAPES.Cylinder = lathe({ { -0.5, 0 }, { -0.5, 0.5 }, { 0.5, 0.5 }, { 0.5, 0 } }, 24)
	do
		local rings = {}
		for i = 0, 16 do
			local t = math.pi * i / 16
			table.insert(rings, { -math.cos(t) / 2, math.sin(t) / 2 })
		end
		SHAPES.Ball = lathe(rings, 24)
	end
	local function surface(part)
		local size, kind = part.Size, "Block"
		if part.ClassName == "WedgePart" then
			kind = "Wedge"
		elseif part.ClassName == "CornerWedgePart" then
			kind = "CornerWedge"
		elseif part:IsA("Part") then
			kind = part.Shape.Name
		elseif not part:IsA("FormFactorPart") then
			host.limit("estimatedFluidForces")
		end
		if kind == "Ball" then
			size = Vector3.one * math.min(size.X, size.Y, size.Z)
		elseif kind == "Cylinder" then
			local d = math.min(size.Y, size.Z)
			size = V(size.X, d, d)
		end
		return SHAPES[kind], size
	end

	-- The force and torque on a part's assembly, and its center of pressure, with the
	-- part at cf, moving and turning about the assembly's center of mass.
	local function forces(part, linear, angular, cf)
		local world = worldOf(part)
		local _, center = host.assemblyMass(part)
		-- Points are kept relative to cf, so far from the origin they stay exact.
		local turn = cf.Rotation
		center = turn * part.CFrame:PointToObjectSpace(center)
		local rho = density(world, cf.Position.Y) / 2
		local force, torque = Vector3.zero, Vector3.zero
		local list = part:GetConnectedParts(true)
		if not table.find(list, part) then
			table.insert(list, part)
		end
		for _, p in list do
			if not p.EnableFluidForces then
				continue
			end
			local triangles, size = surface(p)
			local frame = turn * part.CFrame:ToObjectSpace(p.CFrame)
			for _, t in triangles do
				local a, b, c = frame * (t[1] * size), frame * (t[2] * size), frame * (t[3] * size)
				local cross = (b - a):Cross(c - a)
				local twice = cross.Magnitude
				if twice > 0 then
					local normal, arm = cross / twice, (a + b + c) / 3 - center
					local flow = linear + angular:Cross(arm)
					local push = normal * (-rho * flow.Magnitude * flow:Dot(normal) * twice / 2)
					force += push
					torque += arm:Cross(push)
				end
			end
		end
		local squared = force:Dot(force)
		-- Below this the force is rounding error, and so is where it acts.
		local pressure = if squared > 1e-18 then cf.Position + force:Cross(torque) / squared else Vector3.zero
		return force, torque, pressure
	end

	local function blowing(world)
		return world.FluidForces == Enum.FluidForces.Experimental
	end
	-- Loose bodies. Each keeps its surface as numbers, in its first part's space about
	-- the center of mass: a triangle's center, its normal and half its area.
	local skins = {}
	local function skin(body)
		local s = skins[body]
		-- A rebuilt body has a new table of offsets.
		if s and s.offsets == body.offsets then
			return s
		end
		s = { offsets = body.offsets, parts = {} }
		for _, p in body.parts do
			local triangles, size = surface(p)
			local frame, list = body.offsets[p], {}
			for _, t in triangles do
				local a, b, c = frame * (t[1] * size), frame * (t[2] * size), frame * (t[3] * size)
				local cross = (b - a):Cross(c - a)
				local twice = cross.Magnitude
				if twice > 0 then
					local n, arm = cross / twice, (a + b + c) / 3 - body.com
					for _, v in { arm.X, arm.Y, arm.Z, n.X, n.Y, n.Z, twice / 2 } do
						table.insert(list, v)
					end
				end
			end
			table.insert(s.parts, { part = p, list = list })
		end
		skins[body] = s
		return s
	end
	-- The force and torque in the body's own space, for its velocities in that space.
	local function drag(body, rho, v, w)
		local fx, fy, fz, tx, ty, tz = 0, 0, 0, 0, 0, 0
		local vx, vy, vz, wx, wy, wz = v.X, v.Y, v.Z, w.X, w.Y, w.Z
		for _, s in skin(body).parts do
			if not s.part.EnableFluidForces then
				continue
			end
			local l = s.list
			for i = 1, #l, 7 do
				local x, y, z, nx, ny, nz = l[i], l[i + 1], l[i + 2], l[i + 3], l[i + 4], l[i + 5]
				local ux, uy, uz = vx + wy * z - wz * y, vy + wz * x - wx * z, vz + wx * y - wy * x
				local push = -rho * math.sqrt(ux * ux + uy * uy + uz * uz) * (ux * nx + uy * ny + uz * nz) * l[i + 6]
				local px, py, pz = nx * push, ny * push, nz * push
				fx, fy, fz = fx + px, fy + py, fz + pz
				tx, ty, tz = tx + y * pz - z * py, ty + z * px - x * pz, tz + x * py - y * px
			end
		end
		return V(fx, fy, fz), V(tx, ty, tz)
	end
	-- Drag grows with the square of the speed, so over a step it leaves 1 / (1 + a) of
	-- the speed, where a is the share the starting force alone would take.
	local function eased(push, speed, momentum, dt)
		local size = momentum:Dot(speed)
		local a = if size > 1e-9 then -push:Dot(speed) * dt / size else 0
		return if a > 0 then push / (1 + a) else push
	end
	-- A change of wind or air wakes the bodies it now pushes; steady wind lets a body
	-- that friction holds sleep.
	local stirred = false
	local STIRS = { GlobalWind = true, AirDensity = true, FluidForces = true, EnableFluidForces = true }
	host.watchChanges(function(_, key)
		if STIRS[key] then
			stirred = true
			if host.dyn.wake then
				host.dyn.wake()
			end
		end
	end)
	table.insert(host.dyn.actuators, function(dt)
		local world = env.workspace
		local quiet = not stirred
		stirred = false
		if not blowing(world) then
			table.clear(skins)
			return
		end
		local wind, live = world.GlobalWind * WIND, {}
		for _, body in host.dyn.list() do
			local root = body.parts[1]
			live[body] = true
			local cf = root.CFrame
			local mass, v, w = host.dyn.body(root)
			-- The speed halfway through the step's fall, so a body settles at the speed
			-- where the air holds its weight.
			v -= wind + Vector3.yAxis * (world.Gravity * dt / 2)
			if v:Dot(v) + w:Dot(w) < 1e-12 then
				continue
			end
			local rho = density(world, cf.Position.Y) / 2
			local f, t = drag(body, rho, cf:VectorToObjectSpace(v), cf:VectorToObjectSpace(w))
			f, t = cf:VectorToWorldSpace(f), cf:VectorToWorldSpace(t)
			f = eased(f, v, v * mass, dt)
			t = eased(t, w, host.inertiaOf(root, false)(w), dt)
			host.dyn.blow(body, f, t, quiet)
		end
		for body in skins do
			if not live[body] then
				skins[body] = nil
			end
		end
	end)
	-- A part's faces in its own space, as numbers: a triangle's normal and half its area.
	local faces = {}
	local function facesOf(part)
		local triangles, size = surface(part)
		local f = faces[part]
		if f and f.triangles == triangles and f.size == size then
			return f.list
		end
		local list = {}
		for _, t in triangles do
			local cross = (t[2] * size - t[1] * size):Cross(t[3] * size - t[1] * size)
			local twice = cross.Magnitude
			if twice > 0 then
				local n = cross / twice
				for _, v in { n.X, n.Y, n.Z, twice / 2 } do
					table.insert(list, v)
				end
			end
		end
		faces[part] = { triangles = triangles, size = size, list = list }
		return list
	end
	-- The acceleration the air gives a living character, whose velocity already holds
	-- the step's fall. Roblox does not document it for humanoids; they stay upright, so
	-- its torque is dropped.
	function host.airOnCharacter(root, velocity, mass, dt)
		local world = env.workspace
		if not blowing(world) then
			if next(faces) then
				table.clear(faces)
			end
			return nil
		end
		local flow = velocity - world.GlobalWind * WIND + Vector3.yAxis * (world.Gravity * dt / 2)
		local speed = flow.Magnitude
		if speed < 1e-6 then
			return nil
		end
		local rho, force = density(world, root.Position.Y) / 2, Vector3.zero
		for _, p in host.assemblyParts(root) do
			if not p.EnableFluidForces then
				continue
			end
			local cf = p.CFrame
			local u = cf:VectorToObjectSpace(flow)
			local ux, uy, uz = u.X, u.Y, u.Z
			local fx, fy, fz = 0, 0, 0
			local l = facesOf(p)
			for i = 1, #l, 4 do
				local x, y, z = l[i], l[i + 1], l[i + 2]
				local push = (ux * x + uy * y + uz * z) * l[i + 3]
				fx, fy, fz = fx + x * push, fy + y * push, fz + z * push
			end
			force += cf:VectorToWorldSpace(V(fx, fy, fz) * (-rho * speed))
		end
		return eased(force, flow, flow * mass, dt) / mass
	end

	-- Readings are taken when an output is read with UpdateType OnRead, and otherwise
	-- stay as they were. OnSensorOutputChanged fires when one changes.
	local held = {}
	local function output(class, key, zero, read)
		host.derive(class, {
			[key] = {
				function(o)
					held[o] = held[o] or {}
					local last = held[o]
					if raw(o, "UpdateType") == Enum.SensorUpdateType.OnRead then
						local part = holder(o)
						local v = if part then read(part) else zero
						if v ~= (if last[key] == nil then zero else last[key]) then
							last[key] = v
							host.propertyChanged(o, key)
							host.event(o, "OnSensorOutputChanged"):fire()
						end
					end
					return if last[key] == nil then zero else last[key]
				end,
			},
		})
	end
	output("AtmosphereSensor", "AirDensity", 0, function(part)
		return density(worldOf(part), part.Position.Y)
	end)
	output("AtmosphereSensor", "RelativeWindVelocity", Vector3.zero, function(part)
		return worldOf(part).GlobalWind * WIND - part.AssemblyLinearVelocity
	end)
	-- Fluid forces act only where Workspace.FluidForces turns them on; a new place
	-- leaves them off and the sensor reads zero. EvaluateAsync answers either way.
	for i, key in { "Force", "Torque", "CenterOfPressure" } do
		output("FluidForceSensor", key, Vector3.zero, function(part)
			local world = worldOf(part)
			if not blowing(world) then
				return Vector3.zero
			end
			-- Water has drag of its own, which the sensor leaves out.
			if host.submerged(part) >= 1 then
				return Vector3.zero
			end
			local through = part.AssemblyLinearVelocity - world.GlobalWind * WIND
			local v = (select(i, forces(part, through, part.AssemblyAngularVelocity, part.CFrame)))
			if key == "CenterOfPressure" and v ~= Vector3.zero then
				return v - part.Position
			end
			return v
		end)
	end
	-- The air holds a part up a little too, by what is not under water.
	output("FluidForceSensor", "BuoyancyForce", Vector3.zero, function(part)
		local world = worldOf(part)
		if not blowing(world) then
			return Vector3.zero
		end
		local volume = host.ownMass(part) / part.CurrentPhysicalProperties.Density
		local dry = 1 - (host.submerged(part))
		return Vector3.yAxis * (dry * volume * density(world, part.Position.Y) * world.Gravity)
	end)
	output("FluidForceSensor", "BuoyancyTorque", Vector3.zero, function()
		return Vector3.zero
	end)
	host.method("FluidForceSensor", "EvaluateAsync", function(o, ...)
		for i, want in { "Vector3", "Vector3", "CFrame" } do
			local v = select(i, ...)
			if v == nil then
				error(`Argument {i} missing or nil`, 2)
			elseif typeof(v) ~= want then
				error(`Unable to cast {if type(v) == "number" then "double" else typeof(v)} to {want}`, 2)
			end
		end
		local linear, angular, cf = ...
		env.task.wait()
		local part = holder(o)
		if not part then
			return Vector3.zero, Vector3.zero, Vector3.zero
		end
		return forces(part, linear, angular, cf)
	end)
	host.water(host, env, surface)
end
