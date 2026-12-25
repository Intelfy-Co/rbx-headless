-- Movers. The older body movers (BodyVelocity, BodyPosition, BodyGyro, BodyForce,
-- BodyThrust, BodyAngularVelocity and RocketPropulsion) act on the assembly of the
-- part holding them, and on living characters so do the constraint movers, such as
-- LinearVelocity and AlignPosition. Roblox documents what each does but not its
-- forces; the gains and limits here were fitted to Studio playtests on 2026-12-22.
return function(host, env)
	local method, event, derive = host.method, host.event, host.derive
	local dyn = host.dyn
	local V, zero, up = Vector3.new, Vector3.zero, Vector3.yAxis
	local BODY = {
		BodyVelocity = true,
		BodyPosition = true,
		BodyGyro = true,
		BodyForce = true,
		BodyThrust = true,
		BodyAngularVelocity = true,
		RocketPropulsion = true,
	}
	local CONSTRAINT = {
		VectorForce = true,
		Torque = true,
		LinearVelocity = true,
		AngularVelocity = true,
		AlignPosition = true,
		AlignOrientation = true,
	}

	-- Every mover seen, in order. A mover that leaves the game goes, and comes back
	-- when it or an ancestor is parented again.
	local movers, known = {}, {}
	local raw = host.rawGet
	local function call(o, name, ...)
		return raw(o, name)(o, ...)
	end
	local function track(o)
		local class = raw(o, "ClassName")
		if (BODY[class] or CONSTRAINT[class]) and not known[o] then
			known[o] = true
			table.insert(movers, o)
		end
	end
	-- Change listeners run inside the code that made the change, so they read raw.
	host.watchChanges(function(o, key)
		local class = host.classOf(o)
		if not (key == "Parent" or BODY[class] or CONSTRAINT[class]) or host.isDestroyed(o) then
			return
		end
		if BODY[class] or CONSTRAINT[class] then
			track(o)
			if dyn.wake then
				dyn.wake()
			end
		elseif key == "Parent" and raw(o, "Parent") ~= nil then
			local found = false
			for _, base in { "BodyMover", "Constraint" } do
				if call(o, "FindFirstChildWhichIsA", base, true) then
					found = true
				end
			end
			if found then
				for _, d in call(o, "GetDescendants") do
					track(d)
				end
				if dyn.wake then
					dyn.wake()
				end
			end
		end
	end, nil, function(class, key)
		return BODY[class] or CONSTRAINT[class] or key == "Parent" and "inside"
	end)
	-- Studio answers every constraint this way.
	for _, name in { "GetDebugAppliedForce", "GetDebugAppliedTorque" } do
		host.method("Constraint", name, function(_, body)
			if body == nil then
				error("Argument 1 missing or nil", 0)
			end
			error("Querying applied forces is not currently supported.", 0)
		end)
	end
	local scanned, swept = false, -1
	local function live()
		if swept == host.clock() then
			return movers
		end
		swept = host.clock()
		if not scanned then
			scanned = true
			for _, d in env.workspace:GetDescendants() do
				track(d)
			end
		end
		for i = #movers, 1, -1 do
			local o = movers[i]
			if host.isDestroyed(o) or not o:FindFirstAncestorOfClass("Workspace") then
				known[o] = nil
				table.remove(movers, i)
			end
		end
		return movers
	end

	-- A spring's speed toward a target: P per stud of error, less D per stud a second,
	-- both per unit of mass. Damping past DAMPING only slows it, as in Studio.
	local DAMPING, SUB = 382, 1 / 240
	local function settling(P, D)
		return P / D * math.min(1, DAMPING / D)
	end
	local function chase(e, v, P, D, dt)
		P = math.clamp(P, 0, 2e5)
		D = math.max(D, 0)
		if D >= 240 then
			local k = settling(P, D)
			return e * (k / (1 + k * dt))
		end
		for _ = 1, math.max(1, math.round(dt / SUB)) do
			v += (e * P - v * D) * SUB
			e -= v * SUB
		end
		return v
	end
	local function limit(d, most)
		return V(
			math.clamp(d.X, -most.X, most.X),
			math.clamp(d.Y, -most.Y, most.Y),
			math.clamp(d.Z, -most.Z, most.Z)
		)
	end
	local function positive(v)
		return V(math.max(v.X, 0), math.max(v.Y, 0), math.max(v.Z, 0))
	end
	-- The change in spin a gyro makes in a step. Studio applies its torque a quarter of
	-- the time, by the sine of the angle left and whatever the inertia, so MaxTorque
	-- limits the angular acceleration.
	local function gyro(turn, w, P, D, most, dt)
		P, D = math.max(P, 0), math.max(D, 0)
		local d
		if D >= 240 then
			local k = settling(P, D)
			d = turn * (k / (1 + k * dt)) - w
		else
			d = (turn * math.min(P, 14400) - w * D) * (dt / 4)
		end
		return limit(d, positive(most) * dt)
	end
	-- A gyro rights the body by its up vector and turns it about that by its look
	-- vector, separately, so one kept off an axis still settles on the others.
	local function lean(from, to)
		local now = from.UpVector
		return now:Cross(to.UpVector) + now * now:Dot(from.LookVector:Cross(to.LookVector))
	end
	-- Its limits are along the part's own axes.
	local function spun(cf, turn, w, P, D, most, dt)
		return cf:VectorToWorldSpace(gyro(cf:VectorToObjectSpace(turn), cf:VectorToObjectSpace(w), P, D, most, dt))
	end

	local reached = {}
	local function reach(o, goal, near)
		local r = reached[o]
		if not r or r.goal ~= goal then
			r = { goal = goal, done = false }
			reached[o] = r
		end
		if near and not r.done then
			r.done = true
			event(o, "ReachedTarget"):fire()
		end
	end

	-- RocketPropulsion flies between Fire and Abort: full thrust toward the target
	-- against a drag that balances it at MaxSpeed, easing only by ThrustP and ThrustD
	-- once a stud or less away.
	local flying = {}
	local function rocketGoal(o)
		local target = o.Target
		return (if target then target.Position else zero) + o.TargetOffset
	end
	local function thrust(o, e, v, mass, dt)
		local a, top = math.max(o.MaxThrust, 0) / mass, math.max(o.MaxSpeed, 1e-3)
		local start = v
		for _ = 1, 4 do
			local h = dt / 4
			local t = e * o.ThrustP - v * o.ThrustD
			if t.Magnitude > 1 then
				t = t.Unit
			end
			v = (v + t * (a * h)) / (1 + a * h * v.Magnitude / (top * top))
			e -= v * h
		end
		return v - start
	end
	local function facing(o, cf, goal)
		local look = goal - cf.Position
		if o.CartoonFactor <= 0 or look.Magnitude < 1e-3 then
			return nil
		end
		local now = cf.LookVector
		local turn = now:Cross(look.Unit)
		if turn.Magnitude < 1e-6 and now:Dot(look) < 0 then
			turn = cf.UpVector * 1e-3
		end
		return turn
	end

	-- Loose bodies: before each step, each mover in turn adds the force that takes the
	-- body to its speed within its limits, knowing what gravity and the movers before
	-- it will do. Turning movers set the spin.
	table.insert(dyn.actuators, function(dt)
		local plan, order = {}, {}
		-- The step slows a spin first, so movers aim past it by as much.
		local drag = 1 + 0.05 * dt
		for _, o in live() do
			-- On a part a player owns, the copy on its client acts, and so do the movers
			-- its LocalScripts made.
			if not BODY[o.ClassName] or (host.original and host.original(o)) then
				continue
			end
			o = host.ownerMover(o, o.Parent)
			local part = not host.isDestroyed(o) and o.Parent
			part = part and part:IsA("BasePart") and host.owned(part)
			if not part then
				continue
			end
			local mass, v, w = dyn.body(part)
			if not mass then
				continue
			end
			local root = dyn.key(part)
			local s = plan[root]
			if not s then
				s = { part = part, mass = mass, fall = -up * part:FindFirstAncestorOfClass("Workspace").Gravity * dt, v = v, w = w / drag, w0 = w / drag }
				s.v += s.fall
				plan[root] = s
				table.insert(order, s)
			end
			local class = o.ClassName
			local function push(dv, at)
				s.v += dv
				dyn.push(part, dv * (mass / dt), at)
			end
			-- Each step brings the body to its speed anew.
			local function pull(goal)
				local most = positive(o.MaxForce)
				s.v += limit(goal - s.v, most * (dt / mass))
				dyn.reach(part, goal, most)
			end
			if class == "BodyVelocity" then
				pull(o.Velocity)
			elseif class == "BodyPosition" then
				local e = o.Position - part.Position
				reach(o, o.Position, e.Magnitude < 0.1)
				pull(chase(e, s.v - s.fall, o.P, o.D, dt))
			elseif class == "BodyForce" then
				push(o.Force * (dt / mass))
			elseif class == "BodyThrust" then
				push(part.CFrame:VectorToWorldSpace(o.Force) * (dt / mass), part.CFrame * o.Location)
			elseif class == "BodyGyro" then
				s.w += spun(part.CFrame, lean(part.CFrame, o.CFrame), s.w, o.P, o.D, o.MaxTorque, dt)
			elseif class == "BodyAngularVelocity" then
				local need = host.inertiaOf(part, false)(o.AngularVelocity - s.w)
				s.w += host.inertiaOf(part, true)(limit(need, positive(o.MaxTorque) * dt))
			elseif flying[o] then
				local goal = rocketGoal(o)
				local e = goal - part.Position
				if e.Magnitude < o.TargetRadius then
					reach(o, flying[o], true)
				end
				push(thrust(o, e, s.v - s.fall, mass, dt))
				local turn = facing(o, part.CFrame, goal)
				if turn then
					s.w += spun(part.CFrame, turn, s.w, o.TurnP, o.TurnD, o.MaxTorque, dt)
				end
			end
		end
		for _, s in order do
			if s.w ~= s.w0 then
				local _, v = dyn.body(s.part)
				dyn.drive(s.part, v, s.w * drag)
			end
		end
	end)

	-- Living characters. Their controller walks them, and movers on their parts change
	-- the velocity it is about to use. On the ground a humanoid resists: a push within
	-- GRIP only offsets its walk, by HOLD of its acceleration, and a stronger one
	-- carries it off with what is left. Humanoids stay upright, so only turns about the
	-- vertical act, at the fraction of their speed that Studio's humanoids leave them.
	local GRIP, HOLD, TURN = 820, 1 / 103, 0.6
	-- The speed a step leaves something that far from its goal, pulled as align
	-- constraints pull parts: a critically damped spring of half their Responsiveness.
	local function sprung(v, gap, responsiveness, dt)
		local rate = responsiveness / 2 * dt
		return (v + gap * (rate * rate / dt)) / (1 + rate) ^ 2
	end
	local function moversOn(model)
		local list, seen = {}, {}
		for _, d in model:GetDescendants() do
			local class = d.ClassName
			if BODY[class] or CONSTRAINT[class] then
				seen[d] = true
				table.insert(list, d)
			end
		end
		for _, o in movers do
			if CONSTRAINT[o.ClassName] and not seen[o] and o.Attachment0 and o.Attachment0:IsDescendantOf(model) then
				table.insert(list, o)
			end
		end
		return list
	end
	local function basis(x, y)
		if x.Magnitude < 1e-6 then
			return CFrame.identity
		end
		x = x.Unit
		y -= x * y:Dot(x)
		y = if y.Magnitude > 1e-6 then y.Unit else (if math.abs(x.Y) < 0.9 then up else Vector3.xAxis):Cross(x).Unit
		return CFrame.fromMatrix(zero, x, y)
	end
	local function relative(c)
		if c.RelativeTo == Enum.ActuatorRelativeTo.World then
			return CFrame.identity
		end
		local a = if c.RelativeTo == Enum.ActuatorRelativeTo.Attachment1 then c.Attachment1 else c.Attachment0
		return a.WorldCFrame.Rotation
	end
	local function heading(look)
		return if math.abs(look.X) + math.abs(look.Z) < 1e-6 then nil else math.atan2(-look.X, -look.Z)
	end
	-- Takes the velocity the controller chose and returns the one the movers leave, how
	-- much of it only offsets the walk, and the spin about the vertical if one turns it.
	function host.moveCharacter(model, root, u, dt, grounded)
		local airy = env.workspace.FluidForces == Enum.FluidForces.Experimental
		if #live() == 0 and not airy then
			return u, zero, nil
		end
		local list = moversOn(model)
		if not list[1] and not airy then
			return u, zero, nil
		end
		local mass = root.AssemblyMass
		if mass <= 0 or mass == math.huge then
			return u, zero, nil
		end
		local fall = -up * env.workspace.Gravity * dt
		local shove, spin, stood = zero, nil, u.Y
		local w = root.AssemblyAngularVelocity.Y
		-- Moves one axis toward a speed with at most an acceleration.
		local function drive(axis, speed, most)
			local want = speed - u:Dot(axis)
			local firm = grounded and math.abs(axis.Y) < 0.5
			if firm and most <= GRIP then
				local d = math.clamp(want, -most * HOLD, most * HOLD)
				u += axis * d
				shove += axis * d
			else
				local rate = (if firm then most - GRIP else most) * dt
				u += axis * math.clamp(want, -rate, rate)
			end
		end
		local function towards(frame, speeds, forces)
			for i, axis in { frame.XVector, frame.YVector, frame.ZVector } do
				if speeds[i] then
					drive(axis, speeds[i], math.max(forces[i], 0) / mass)
				end
			end
		end
		local function push(a)
			local flat = V(a.X, 0, a.Z)
			local size = flat.Magnitude
			if grounded and size > 0 then
				if size <= GRIP then
					u += flat * HOLD
					shove += flat * HOLD
				else
					u += flat * ((1 - GRIP / size) * dt)
				end
			else
				u += flat * dt
			end
			u += up * (a.Y * dt)
		end
		-- Turns the root toward a frame's heading, or about the vertical.
		local function yawTo(cf)
			local goal, now = heading(cf.LookVector), heading(root.CFrame.LookVector)
			if not goal or not now then
				return nil
			end
			return (goal - now + math.pi) % (2 * math.pi) - math.pi
		end
		local function parts(v)
			return { v.X, v.Y, v.Z }
		end
		local inertia = mass * (root.Size.X ^ 2 + root.Size.Z ^ 2 + 16) / 12
		for _, o in list do
			local class = o.ClassName
			if BODY[class] then
				local part = o.Parent
				if not part:IsA("BasePart") then
					continue
				end
				if class == "BodyVelocity" then
					towards(CFrame.identity, parts(o.Velocity), parts(o.MaxForce))
				elseif class == "BodyPosition" then
					local e = o.Position - part.Position
					reach(o, o.Position, e.Magnitude < 0.1)
					towards(CFrame.identity, parts(chase(e, u - fall, o.P, o.D, dt)), parts(o.MaxForce))
				elseif class == "BodyForce" then
					push(o.Force / mass)
				elseif class == "BodyThrust" then
					push(part.CFrame:VectorToWorldSpace(o.Force) / mass)
				elseif class == "BodyGyro" then
					local yaw = o.MaxTorque.Y > 0 and yawTo(o.CFrame)
					if yaw then
						w += gyro(up * math.sin(yaw) * TURN, up * w, o.P, o.D, o.MaxTorque, dt).Y
						spin = w
					end
				elseif class == "BodyAngularVelocity" then
					if o.MaxTorque.Y > 0 then
						local most = o.MaxTorque.Y / inertia * dt
						w += math.clamp(o.AngularVelocity.Y - w, -most, most)
						spin = w
					end
				elseif flying[o] then
					local goal = rocketGoal(o)
					local e = goal - part.Position
					if e.Magnitude < o.TargetRadius then
						reach(o, flying[o], true)
					end
					push(thrust(o, e, u - fall, mass, dt) / dt)
					local yaw = o.CartoonFactor > 0 and yawTo(CFrame.lookAt(part.Position, goal))
					if yaw and o.MaxTorque.Y > 0 then
						w += gyro(up * math.sin(yaw) * TURN, up * w, o.TurnP, o.TurnD, o.MaxTorque, dt).Y
						spin = w
					end
				end
			elseif host.constraintActive(o) and o.Attachment0:IsDescendantOf(model) then
				local a0 = o.Attachment0
				if class == "VectorForce" then
					push(relative(o):VectorToWorldSpace(o.Force) / mass)
				elseif class == "Torque" then
					w += relative(o):VectorToWorldSpace(o.Torque).Y / inertia * dt
					spin = w
				elseif class == "AngularVelocity" then
					local most = o.MaxTorque / inertia * dt
					w += math.clamp(relative(o):VectorToWorldSpace(o.AngularVelocity).Y - w, -most, most)
					spin = w
				elseif class == "LinearVelocity" then
					local mode, frame = o.VelocityConstraintMode, relative(o)
					local each = o.ForceLimitMode == Enum.ForceLimitMode.PerAxis
					local speeds, forces
					if mode == Enum.VelocityConstraintMode.Line then
						frame *= basis(o.LineDirection, up)
						speeds, forces = { o.LineVelocity }, { o.MaxForce }
					elseif mode == Enum.VelocityConstraintMode.Plane then
						frame *= basis(o.PrimaryTangentAxis, o.SecondaryTangentAxis)
						speeds = { o.PlaneVelocity.X, o.PlaneVelocity.Y }
						forces = if each
							then { o.MaxPlanarAxesForce.X, o.MaxPlanarAxesForce.Y }
							else { o.MaxForce, o.MaxForce }
					else
						speeds = parts(o.VectorVelocity)
						forces = if each then parts(o.MaxAxesForce) else { o.MaxForce, o.MaxForce, o.MaxForce }
					end
					if not o.ForceLimitsEnabled then
						forces = { math.huge, math.huge, math.huge }
					end
					towards(frame, speeds, forces)
				elseif class == "AlignPosition" then
					local goal = if o.Mode == Enum.PositionAlignmentMode.OneAttachment
						then o.Position
						else o.Attachment1.WorldPosition
					local e = goal - a0.WorldPosition
					local forces = { o.MaxForce, o.MaxForce, o.MaxForce }
					local speed
					if o.RigidityEnabled then
						speed = e / dt
						forces = { math.huge, math.huge, math.huge }
					else
						speed = sprung(root.AssemblyLinearVelocity, e, o.Responsiveness, dt)
						if speed.Magnitude > o.MaxVelocity then
							speed = speed.Unit * o.MaxVelocity
						end
						if o.ForceLimitMode == Enum.ForceLimitMode.PerAxis then
							forces = parts(o.MaxAxesForce)
						end
					end
					towards(CFrame.identity, parts(speed), forces)
				elseif class == "AlignOrientation" then
					local goal = if o.Mode == Enum.OrientationAlignmentMode.OneAttachment
						then host.math.stored("axes", o.CFrame)
						else o.Attachment1.WorldCFrame
					local yaw = yawTo(goal.Rotation * root.CFrame.Rotation:ToObjectSpace(a0.WorldCFrame.Rotation):Inverse())
					if yaw then
						local speed, most = yaw / dt, math.huge
						if not o.RigidityEnabled then
							speed = sprung(w, yaw, o.Responsiveness, dt)
							speed = math.clamp(speed, -o.MaxAngularVelocity, o.MaxAngularVelocity)
							most = o.MaxTorque / inertia * dt
						end
						w += math.clamp(speed - w, -most, most)
						spin = w
					end
				end
			end
		end
		local air = airy and host.airOnCharacter(root, u, mass, dt)
		if air then
			push(air)
		end
		-- A mover that only cancels gravity leaves the humanoid standing.
		if grounded and u.Y < 0.1 and u.Y > stood then
			u = V(u.X, stood, u.Z)
		end
		return u, shove, spin
	end

	-- Roblox documents GetLastForce as not implemented, always returning zero.
	for _, class in { "BodyVelocity", "BodyPosition" } do
		for _, name in { "GetLastForce", "lastForce" } do
			method(class, name, function()
				return zero
			end)
		end
	end
	for _, class in { "BodyPosition", "RocketPropulsion" } do
		host.property(class, "ReachedTarget", function(o)
			return event(o, "ReachedTarget")
		end)
	end
	for _, name in { "Fire", "fire" } do
		method("RocketPropulsion", name, function(o)
			flying[o] = {}
			if dyn.wake then
				dyn.wake()
			end
		end)
	end
	method("RocketPropulsion", "Abort", function(o)
		flying[o] = nil
	end)
end
