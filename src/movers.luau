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
		if host.isDestroyed(o) then
			return
		end
		local class = raw(o, "ClassName")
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
	end)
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
		for _, o in live() do
			local part = BODY[o.ClassName] and o.Parent
			if not (part and part:IsA("BasePart")) then
				continue
			end
			local mass, v, w = dyn.body(part)
			if not mass then
				continue
			end
			local root = dyn.key(part)
			local s = plan[root]
			if not s then
				s = { part = part, mass = mass, fall = -up * part:FindFirstAncestorOfClass("Workspace").Gravity * dt, v = v, w = w, w0 = w }
				s.v += s.fall
				plan[root] = s
				table.insert(order, s)
			end
			local class = o.ClassName
			local function push(dv, at)
				s.v += dv
				dyn.push(part, dv * (mass / dt), at)
			end
			if class == "BodyVelocity" then
				push(limit(o.Velocity - s.v, positive(o.MaxForce) * (dt / mass)))
			elseif class == "BodyPosition" then
				local e = o.Position - part.Position
				reach(o, o.Position, e.Magnitude < 0.1)
				local goal = chase(e, s.v - s.fall, o.P, o.D, dt)
				push(limit(goal - s.v, positive(o.MaxForce) * (dt / mass)))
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
				dyn.drive(s.part, v, s.w)
			end
		end
	end)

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
