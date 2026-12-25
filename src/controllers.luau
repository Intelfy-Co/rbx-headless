-- ControllerManagers move their RootPart's body with their active controller, before
-- each step of the dynamics world. Roblox documents what each controller does but
-- not its exact forces; here each one sets the body's velocity, within the limits
-- its properties give, which the step then moves and collides.
return function(host, env)
	local dyn = host.dyn
	local V, zero = Vector3.new, Vector3.zero
	local managers = {}
	-- The upward speed each manager last set, to tell its own lift from a push.
	local lifted = {}
	-- Whether each controller drove its manager on the latest step.
	local active = {}
	function host.controllerActive(c)
		return active[c] == true
	end
	local function track(o)
		if o:IsA("ControllerManager") then
			managers[o] = true
			if dyn.wake then
				dyn.wake()
			end
		end
	end
	local INPUTS = {
		RootPart = true,
		ActiveController = true,
		MovingDirection = true,
		FacingDirection = true,
		UpDirection = true,
		BaseMoveSpeed = true,
		Parent = true,
	}
	-- Change listeners run inside the code that made the change, so they read raw.
	local raw = host.rawGet
	local function call(o, name, ...)
		return raw(o, name)(o, ...)
	end
	host.watchChanges(function(o, key)
		if not INPUTS[key] or host.isDestroyed(o) then
			return
		end
		if raw(o, "ClassName") == "ControllerManager" then
			managers[o] = true
			if dyn.wake then
				dyn.wake()
			end
		elseif
			key == "Parent"
			and raw(o, "Parent") ~= nil
			and call(o, "FindFirstChildWhichIsA", "ControllerManager", true)
		then
			for _, d in call(o, "GetDescendants") do
				if raw(d, "ClassName") == "ControllerManager" then
					managers[d] = true
				end
			end
			if dyn.wake then
				dyn.wake()
			end
		end
	end, INPUTS, function(class, key)
		return class == "ControllerManager" or key == "Parent" and "inside"
	end)
	local scanned = false

	local function flat(v, up)
		return v - up * v:Dot(up)
	end
	local function toward(v, target, rate, dt)
		local diff = target - v
		local most = rate * dt
		if diff.Magnitude <= most then
			return target
		end
		return v + diff.Unit * most
	end
	-- Angular velocity that turns the root toward look and up within a step: the
	-- turn about up is limited to turnSpeed and the rest, uprighting, to the
	-- balance speed, which BalanceRigidityEnabled lifts.
	local function steer(root, look, up, turnSpeed, balanceSpeed, rigid, dt)
		local cf = root.CFrame
		if look.Magnitude < 1e-6 then
			look = cf.LookVector
		end
		local side = look:Cross(up)
		if side.Magnitude < 1e-6 then
			return zero
		end
		local goal = CFrame.fromMatrix(zero, side.Unit, up)
		local axis, angle = host.axisAngle(goal * cf.Rotation:Inverse())
		if angle ~= angle or angle < 1e-6 then
			return zero
		end
		local w = axis * (angle / dt)
		local yaw = up * w:Dot(up)
		local tilt = w - yaw
		if yaw.Magnitude > turnSpeed then
			yaw = yaw.Unit * turnSpeed
		end
		if not rigid and tilt.Magnitude > balanceSpeed then
			tilt = tilt.Unit * balanceSpeed
		end
		return yaw + tilt
	end
	local function friction(c, floor)
		local own, weight = c.Friction, math.max(c.FrictionWeight, 0)
		local props = floor and floor:IsA("BasePart") and floor.CurrentPhysicalProperties
		if not props then
			return own
		end
		local total = weight + props.FrictionWeight
		return if total > 0 then (own * weight + props.Friction * props.FrictionWeight) / total else own
	end
	local function step(dt)
		if not scanned then
			scanned = true
			for _, d in env.workspace:GetDescendants() do
				track(d)
			end
		end
		table.clear(active)
		for m in managers do
			if host.isDestroyed(m) then
				managers[m], lifted[m] = nil, nil
				continue
			end
			local root, c = m.RootPart, m.ActiveController
			if not root or not c or c.Parent ~= m then
				continue
			end
			local world = root:FindFirstAncestorOfClass("Workspace")
			if not world then
				continue
			end
			local mass, v = dyn.body(root)
			if not mass then
				continue
			end
			local up, g = m.UpDirection, world.Gravity
			local speed = m.BaseMoveSpeed * c.MoveSpeedFactor
			local move = m.MovingDirection
			if move.Magnitude > 1 then
				move = move.Unit
			end
			local facing = flat(m.FacingDirection, up)
			-- hold: a force cancels gravity on the body this step.
			local linear, angular, hold = nil, nil, false
			if c:IsA("GroundController") then
				-- On the floor the ground sensor senses: hover at GroundOffset above it,
				-- walk toward the target velocity relative to the floor at the rates
				-- AccelerationTime and DecelerationTime give, as far as friction allows.
				local sensor = m.GroundSensor
				local floor = sensor and sensor.SensedPart
				if not floor then
					continue
				end
				local base = if floor:IsA("BasePart") then floor.AssemblyLinearVelocity else zero
				local rel = v - base
				local rise, along = rel:Dot(up), flat(rel, up)
				local target = flat(move, up) * speed
				local time = if target.Magnitude > 1e-6 then c.AccelerationTime else c.DecelerationTime
				local rate = if time > 0 then m.BaseMoveSpeed * c.MoveSpeedFactor / time else math.huge
				rate = math.min(rate, friction(c, floor) * g)
				along = toward(along, target, rate, dt)
				-- Within a twentieth of a stud of GroundOffset, or below it, the body
				-- stands at GroundOffset, unless a push sends it up.
				local height = (root.Position - sensor.HitFrame.Position):Dot(up)
				local own = lifted[m]
				local pushed = rise > 0.5 and (own == nil or rise > own + 0.5)
				if height < c.GroundOffset + 0.05 and not pushed then
					rise = (c.GroundOffset - height) / dt
					lifted[m] = rise
					hold = true
				else
					lifted[m] = nil
				end
				linear = base + along + up * rise
				angular = steer(root, facing, up, m.BaseTurnSpeed * c.TurnSpeedFactor, c.BalanceSpeed, c.BalanceRigidityEnabled, dt)
			elseif c:IsA("AirController") then
				-- In the air: gravity acts, and MoveMaxForce pushes toward the target
				-- velocity across up, or with no input brakes unless MaintainLinearMomentum.
				local rise, along = v:Dot(up), flat(v, up)
				local target = flat(move, up) * speed
				if target.Magnitude > 1e-6 or not c.MaintainLinearMomentum then
					along = toward(along, target, c.MoveMaxForce / mass, dt)
				end
				linear = along + up * rise
				angular = steer(root, facing, up, m.BaseTurnSpeed * c.TurnSpeedFactor, c.BalanceSpeed, c.BalanceRigidityEnabled, dt)
			elseif c:IsA("ClimbController") then
				-- On the surface the climb sensor senses: move along it toward the target
				-- velocity within MoveMaxForce, holding against gravity, facing it.
				local sensor = m.ClimbSensor
				local wall = sensor and sensor.SensedPart
				if not wall then
					continue
				end
				local n = sensor.HitNormal
				local target = (move - n * move:Dot(n)) * speed
				linear = toward(v, target, c.MoveMaxForce / mass, dt)
				hold = true
				angular = steer(root, flat(-n, up), up, math.huge, c.BalanceSpeed, c.BalanceRigidityEnabled, dt)
			elseif c:IsA("SwimController") then
				-- In water the body floats and swims at the target velocity, turning
				-- toward FacingDirection at BaseTurnSpeed times PitchSpeedFactor.
				linear = move * speed
				hold = true
				local look = m.FacingDirection
				angular = steer(root, flat(look, up), up, m.BaseTurnSpeed * c.PitchSpeedFactor, m.BaseTurnSpeed * c.RollSpeedFactor, c.BalanceRigidityEnabled, dt)
			else
				continue
			end
			active[c] = true
			dyn.drive(root, linear, angular)
			if hold then
				dyn.push(root, up * (mass * g))
			end
		end
	end
	table.insert(dyn.actuators, step)
end
