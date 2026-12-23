-- Bodies held by constraints and pushed by movers. Each answer is where one corner of
-- each body is, from the middle of its anchor, every 0.15 seconds.
workspace.Gravity = 196.2
local RS = game:GetService("RunService")
local X, Y, Z = Vector3.xAxis, Vector3.yAxis, Vector3.zAxis
local jobs, slot = {}, 0
local function block(at, props)
	local p = Instance.new("Part") p.Size = Vector3.new(2, 2, 2) p.CFrame = if typeof(at) == "CFrame" then at else CFrame.new(at) p.CanCollide = false
	for k, v in props or {} do (p :: any)[k] = v end
	p.Parent = workspace
	if not p.Anchored then p:SetNetworkOwner(nil) end
	return p
end
local function att(p, cf) local a = Instance.new("Attachment") a.CFrame = cf or CFrame.identity a.Parent = p return a end
local function r2(v) return string.format("%.2f", if math.abs(v) < 0.005 then 0 else v) end
local function vec(v) return r2(v.X) .. "," .. r2(v.Y) .. "," .. r2(v.Z) end
local function float(p) local f = Instance.new("VectorForce") f.Force = Vector3.new(0, p.Mass * 196.2, 0) f.RelativeTo = "World" f.ApplyAtCenterOfMass = true f.Attachment0 = att(p) f.Parent = p end
local function set(o, props) for k, v in props do (o :: any)[k] = v end end
-- What `fn` returns is watched from the next step on. The clock is the sum of the steps.
local function J(name, fn) table.insert(jobs, { name, function()
	slot += 1
	local at = Vector3.new((slot % 16) * 60, 400, math.floor(slot / 16) * 60)
	local bodies = fn(at)
	local s, t, n, was = {}, 0, 0, {}
	local function corner(p) return p.CFrame * Vector3.one - at end
	for i, p in bodies do was[i] = corner(p) end
	while n < 10 do
		local dt = RS.PostSimulation:Wait()
		local now = {}
		for i, p in bodies do now[i] = corner(p) end
		while n < 10 and t + dt >= 0.15 * (n + 1) - 1e-4 do
			n += 1
			local line = {}
			for i, v in now do line[i] = vec(was[i]:Lerp(v, math.min((0.15 * n - t) / dt, 1))) end
			table.insert(s, table.concat(line, "|"))
		end
		t += dt
		was = now
	end
	return table.concat(s, " ")
end }) end
local function rig(name, class, props, offset, a0, a1, more)
	J(name, function(at)
		more = more or {}
		local base = block(at, { Anchored = true })
		local p = block(CFrame.new(at) * (if typeof(offset) == "CFrame" then offset else CFrame.new(offset)))
		if more.float then float(p) end
		if more.turn then p:SetAttribute("turn", true) end
		local c = Instance.new(class) c.Attachment0, c.Attachment1 = att(base, a0), att(p, a1) set(c, props)
		if more.v then p.AssemblyLinearVelocity = more.v end
		if more.w then p.AssemblyAngularVelocity = more.w end
		c.Parent = base
		return { p }
	end)
end
do
local down, side = Vector3.new(0, -6, 0), Vector3.new(4, 0, 0)
local arm = CFrame.new(-4, 0, 0)
rig("spring none", "SpringConstraint", { FreeLength = 6, Stiffness = 0, Damping = 0 }, down)
rig("spring damping only", "SpringConstraint", { FreeLength = 6, Stiffness = 0, Damping = 50 }, down)
rig("spring limits", "SpringConstraint", { FreeLength = 6, Stiffness = 0, Damping = 0, LimitsEnabled = true, MinLength = 4, MaxLength = 9 }, down)
rig("spring min", "SpringConstraint", { FreeLength = 6, Stiffness = 0, Damping = 0, LimitsEnabled = true, MinLength = 4, MaxLength = 9 }, down, nil, nil, { float = true, v = Vector3.new(0, 10, 0) })
for _, r in { 0.3, 0.8, 1 } do rig("rope restitution " .. r, "RopeConstraint", { Length = 9, Restitution = r }, down, nil, nil, { time = 2 }) end
local W = { Length = 8, WinchEnabled = true, WinchTarget = 3, WinchSpeed = 5, WinchForce = 5000 }
local function winch(name, over, offset, more) local w = table.clone(W) for k, v in over do w[k] = v end rig("winch " .. name, "RopeConstraint", w, offset or Vector3.new(0, -8, 0), nil, nil, more or { time = 2 }) end
winch("plain", {}) winch("soft", { WinchResponsiveness = 5 }) winch("strong", { WinchForce = 1e6 }) winch("weak", { WinchForce = 1300 }) winch("too weak", { WinchForce = 500 }) winch("out", { WinchTarget = 12 }) winch("fast", { WinchSpeed = 100, WinchForce = 1e6 }) winch("slack", {}, Vector3.new(0, -4, 0), { float = true, time = 2 }) winch("float", { WinchForce = 100 }, nil, { float = true, time = 2 })
rig("rod limit0", "RodConstraint", { Length = 6, LimitsEnabled = true, LimitAngle0 = 40, LimitAngle1 = 180 }, Vector3.new(6, 0, 0), nil, nil, { turn = true })
rig("rod limit1", "RodConstraint", { Length = 6, LimitsEnabled = true, LimitAngle0 = 180, LimitAngle1 = 40 }, Vector3.new(6, 0, 0), nil, nil, { turn = true })
rig("rod limit1 turned", "RodConstraint", { Length = 6, LimitsEnabled = true, LimitAngle0 = 180, LimitAngle1 = 40 }, Vector3.new(6, 0, 0), nil, CFrame.Angles(0, math.pi, 0), { turn = true })
rig("rod limits spin", "RodConstraint", { Length = 6, LimitsEnabled = true, LimitAngle0 = 30, LimitAngle1 = 30 }, Vector3.new(6, 0, 0), nil, nil, { turn = true, float = true, w = Vector3.new(0, 0, 3) })
local zup = CFrame.fromMatrix(Vector3.zero, Z, Y, -X)
local zarm = zup + Vector3.new(-4, 0, 0)
local function hinge(name, props, offset, more) rig("hinge " .. name, "HingeConstraint", props, if offset then Vector3.zero else side, zup, if offset then zup else zarm, more) end
hinge("accel 4", { ActuatorType = "Motor", AngularVelocity = 6, MotorMaxTorque = 1e6, MotorMaxAcceleration = 4 }, true)
hinge("accel 4 arm", { ActuatorType = "Motor", AngularVelocity = 6, MotorMaxTorque = 1e6, MotorMaxAcceleration = 4 })
hinge("accel 20 arm", { ActuatorType = "Motor", AngularVelocity = 6, MotorMaxTorque = 1e6, MotorMaxAcceleration = 20 })
hinge("accel brake", { ActuatorType = "Motor", AngularVelocity = 0, MotorMaxTorque = 1e6, MotorMaxAcceleration = 4 }, true, { w = Vector3.new(0, 0, 5) })
hinge("servo accel", { ActuatorType = "Servo", TargetAngle = 90, AngularSpeed = 6, ServoMaxTorque = 1e6, MotorMaxAcceleration = 4 }, true)
hinge("softlock", { ActuatorType = "Servo", TargetAngle = 45, AngularSpeed = 6, ServoMaxTorque = 1e6, SoftlockServoUponReachingTarget = true })
hinge("servo weak", { ActuatorType = "Servo", TargetAngle = 45, AngularSpeed = 6, ServoMaxTorque = 3000 })
hinge("softlock weak", { ActuatorType = "Servo", TargetAngle = 45, AngularSpeed = 6, ServoMaxTorque = 3000, SoftlockServoUponReachingTarget = true })
for _, r in { 0, 0.5, 1 } do hinge("limits " .. r, { LimitsEnabled = true, LowerAngle = -45, UpperAngle = 45, Restitution = r }) end
rig("ball limits 1", "BallSocketConstraint", { LimitsEnabled = true, UpperAngle = 30, Restitution = 1 }, side, nil, arm)
rig("ball limits 0", "BallSocketConstraint", { LimitsEnabled = true, UpperAngle = 30 }, side, nil, arm)
local U = CFrame.Angles(0, 0, math.pi / 2)
rig("prismatic accel", "PrismaticConstraint", { ActuatorType = "Motor", Velocity = 6, MotorMaxForce = 1e6, MotorMaxAcceleration = 4 }, Vector3.zero)
rig("prismatic accel up", "PrismaticConstraint", { ActuatorType = "Motor", Velocity = 6, MotorMaxForce = 1e6, MotorMaxAcceleration = 4 }, Vector3.zero, U, U)
rig("prismatic limits", "PrismaticConstraint", { LimitsEnabled = true, LowerLimit = -4, UpperLimit = 4, Restitution = 0.8 }, Vector3.zero, U, U)
rig("cylinder accel", "CylindricalConstraint", { ActuatorType = "Motor", Velocity = 6, MotorMaxForce = 1e6, MotorMaxAcceleration = 4, AngularActuatorType = "Motor", AngularVelocity = 6, MotorMaxTorque = 1e6, MotorMaxAngularAcceleration = 3 }, Vector3.zero)
rig("cylinder limits", "CylindricalConstraint", { LimitsEnabled = true, LowerLimit = -4, UpperLimit = 4, Restitution = 0.8, AngularLimitsEnabled = true, LowerAngle = -60, UpperAngle = 60, AngularRestitution = 0.5 }, Vector3.zero, U, U, { w = Vector3.new(0, 5, 0) })
rig("universal arm", "UniversalConstraint", {}, side, nil, arm, { turn = true })
rig("universal quarter", "UniversalConstraint", {}, side, nil, arm * CFrame.Angles(math.pi / 2, 0, 0), { turn = true })
rig("universal quarter back", "UniversalConstraint", {}, side, nil, arm * CFrame.Angles(-math.pi / 2, 0, 0), { turn = true })
rig("universal down", "UniversalConstraint", {}, Vector3.new(0, -4, 0), CFrame.Angles(0, 0, -math.pi / 2), CFrame.new(0, 4, 0) * CFrame.Angles(0, 0, -math.pi / 2) * CFrame.Angles(math.pi / 2, 0, 0), { turn = true, w = Vector3.new(3, 0, 1) })
rig("universal limits", "UniversalConstraint", { LimitsEnabled = true, MaxAngle = 30, Restitution = 0.5 }, side, nil, arm * CFrame.Angles(math.pi / 2, 0, 0), { turn = true })
-- Movers on two loose bodies.
local function pair(name, class, props, more)
	J("pair " .. name, function(at)
		more = more or {}
		local a, b = block(at), block(CFrame.new(at + Vector3.new(8, 0, 0)) * (more.b or CFrame.identity), { Size = Vector3.new(2, 4, 2) })
		float(a) float(b)
		for _, p in { a, b } do if more.turn then p:SetAttribute("turn", true) end end
		local c = Instance.new(class) c.Attachment0, c.Attachment1 = att(a, more.a0), att(b, more.a1) set(c, props) c.Parent = a
		if more.wb then b.AssemblyAngularVelocity = more.wb end
		return { a, b }
	end)
end
pair("alignpos", "AlignPosition", { MaxForce = 200 })
pair("alignpos react", "AlignPosition", { MaxForce = 200, ReactionForceEnabled = true })
pair("alignpos react rigid", "AlignPosition", { RigidityEnabled = true, ReactionForceEnabled = true })
pair("alignpos react soft", "AlignPosition", { MaxForce = 1e6, Responsiveness = 10, ReactionForceEnabled = true })
pair("alignpos react off centre", "AlignPosition", { MaxForce = 200, ReactionForceEnabled = true }, { a0 = CFrame.new(0, 1, 0), a1 = CFrame.new(0, 2, 0) })
pair("alignpos at centre", "AlignPosition", { MaxForce = 200, ReactionForceEnabled = true, ApplyAtCenterOfMass = true }, { a0 = CFrame.new(0, 1, 0), a1 = CFrame.new(0, 2, 0) })
for _, to in { "Attachment0", "Attachment1", "World" } do pair("alignpos relative " .. to, "AlignPosition", { ForceLimitMode = "PerAxis", MaxAxesForce = Vector3.new(200, 0, 0), ForceRelativeTo = to }, { a0 = CFrame.Angles(0, 0.8, 0), a1 = CFrame.Angles(0, -0.5, 0) }) end
pair("alignori react", "AlignOrientation", { MaxTorque = 100, Responsiveness = 10, ReactionTorqueEnabled = true }, { b = CFrame.Angles(0, 1, 0) })
pair("alignori react rigid", "AlignOrientation", { RigidityEnabled = true, ReactionTorqueEnabled = true }, { b = CFrame.Angles(0, 1, 0) })
pair("linvel react", "LinearVelocity", { VectorVelocity = Vector3.new(5, 0, 0), MaxForce = 200, RelativeTo = "World", ReactionForceEnabled = true })
pair("linvel attachment1", "LinearVelocity", { VectorVelocity = Vector3.new(5, 0, 0), MaxForce = 200, RelativeTo = "Attachment1", ReactionForceEnabled = true }, { a1 = CFrame.Angles(0, 1, 0) })
pair("angvel react", "AngularVelocity", { AngularVelocity = Vector3.new(0, 5, 0), MaxTorque = 100, RelativeTo = "World", ReactionTorqueEnabled = true })
pair("angvel attachment1", "AngularVelocity", { AngularVelocity = Vector3.new(0, 5, 0), MaxTorque = 100, RelativeTo = "Attachment1" }, { wb = Vector3.new(0, 2, 0) })
for _, kind in { "AllAxes", "PrimaryAxisParallel", "PrimaryAxisPerpendicular", "PrimaryAxisLookAt" } do
	pair("aligntype " .. kind, "AlignOrientation", { AlignType = kind, MaxTorque = 1e6, Responsiveness = 20 }, { turn = true, b = CFrame.Angles(0.3, 1, 0.5) })
	pair("aligntype primary " .. kind, "AlignOrientation", { AlignType = kind, PrimaryAxisOnly = true, MaxTorque = 1e6, Responsiveness = 20 }, { turn = true, b = CFrame.Angles(0.3, 1, 0.5) })
end
for name, props in { lookat = { Mode = "OneAttachment", AlignType = "PrimaryAxisLookAt", LookAtPosition = Vector3.new(0, 0, 900) }, axis = { Mode = "OneAttachment", AlignType = "PrimaryAxisParallel", PrimaryAxis = Vector3.new(0, 1, 1) }, perp = { Mode = "OneAttachment", AlignType = "PrimaryAxisPerpendicular", PrimaryAxis = Vector3.new(1, 1, 0) } } do
	pair("alignone " .. name, "AlignOrientation", (function() local t = table.clone(props) t.MaxTorque, t.Responsiveness = 1e6, 20 return t end)(), { turn = true })
end
end
do
local zup = CFrame.fromMatrix(Vector3.zero, Z, Y, -X)
local U = CFrame.Angles(0, 0, math.pi / 2)
for _, r in { 0, 0.25, 0.5, 0.75, 1 } do for _, w in { 4, 12 } do
	rig(`spin limits {r} {w}`, "HingeConstraint", { LimitsEnabled = true, LowerAngle = -45, UpperAngle = 45, Restitution = r }, Vector3.zero, zup, zup, { w = Vector3.new(0, 0, w), time = 1 })
	rig(`slide limits {r} {w}`, "PrismaticConstraint", { LimitsEnabled = true, LowerLimit = -2, UpperLimit = 2, Restitution = r }, Vector3.zero, nil, nil, { v = Vector3.new(w, 0, 0), time = 1.2 })
end end
-- Movers between two loose bodies: b moves or spins, and is or is not pushed back.
local function pair(name, class, props, more)
	J("pair " .. name, function(at)
		more = more or {}
		local a, b = block(CFrame.new(at) * (more.a or CFrame.identity)), block(CFrame.new(at + (more.off or Vector3.new(8, 0, 0))) * (more.b or CFrame.identity), { Size = Vector3.new(2, 4, 2) })
		float(a) float(b)
		for _, p in { a, b } do if more.turn then p:SetAttribute("turn", true) end end
		local c = Instance.new(class) c.Attachment0, c.Attachment1 = att(a, more.a0), att(b, more.a1) set(c, props)
		if more.wb then b.AssemblyAngularVelocity = more.wb end
		if more.vb then b.AssemblyLinearVelocity = more.vb end
		c.Parent = a
		return { a, b }
	end)
end
for _, react in { true, false } do
	for _, to in { "Attachment0", "Attachment1", "World" } do
		pair(`linvel {to} {react}`, "LinearVelocity", { VectorVelocity = Vector3.new(5, 0, 0), MaxForce = 400, RelativeTo = to, ReactionForceEnabled = react }, { vb = Vector3.new(0, 0, 4) })
		pair(`angvel {to} {react}`, "AngularVelocity", { AngularVelocity = Vector3.new(0, 5, 0), MaxTorque = 100, RelativeTo = to, ReactionTorqueEnabled = react }, { wb = Vector3.new(0, 2, 0) })
	end
end
pair("linvel spinning", "LinearVelocity", { VectorVelocity = Vector3.new(5, 0, 0), MaxForce = 4000, RelativeTo = "Attachment1" }, { wb = Vector3.new(0, 1, 0) })
pair("linvel spinning off", "LinearVelocity", { VectorVelocity = Vector3.new(5, 0, 0), MaxForce = 4000, RelativeTo = "Attachment1" }, { wb = Vector3.new(0, 1, 0), a1 = CFrame.new(0, 0, 3) })
pair("motor slide", "PrismaticConstraint", { ActuatorType = "Motor", Velocity = 6, MotorMaxForce = 1e6, MotorMaxAcceleration = 10 }, { off = Vector3.zero })
pair("motor slide force", "PrismaticConstraint", { ActuatorType = "Motor", Velocity = 6, MotorMaxForce = 30, MotorMaxAcceleration = 10 }, { off = Vector3.zero })
pair("motor turn", "HingeConstraint", { ActuatorType = "Motor", AngularVelocity = 6, MotorMaxTorque = 1e6, MotorMaxAcceleration = 10 }, { off = Vector3.zero })
pair("motor turn torque", "HingeConstraint", { ActuatorType = "Motor", AngularVelocity = 6, MotorMaxTorque = 20, MotorMaxAcceleration = 10 }, { off = Vector3.zero })
pair("servo turn", "HingeConstraint", { ActuatorType = "Servo", TargetAngle = 60, AngularSpeed = 6, ServoMaxTorque = 1e6 }, { off = Vector3.zero })
pair("spring", "SpringConstraint", { FreeLength = 4, Stiffness = 100, Damping = 5 })
pair("rope", "RopeConstraint", { Length = 6, Restitution = 0.5 }, { vb = Vector3.new(4, 0, 0) })
pair("winch", "RopeConstraint", { Length = 8, WinchEnabled = true, WinchTarget = 3, WinchSpeed = 4, WinchForce = 1000 })
pair("torsion", "TorsionSpringConstraint", { Stiffness = 60, Damping = 2 }, { off = Vector3.zero, b = CFrame.Angles(0, 0, 0.8) })
pair("line", "LineForce", { Magnitude = 200, ReactionForceEnabled = true })
rig("cylinder accel up", "CylindricalConstraint", { ActuatorType = "Motor", Velocity = 6, MotorMaxForce = 1e6, MotorMaxAcceleration = 250, AngularActuatorType = "Motor", AngularVelocity = 6, MotorMaxTorque = 1e6, MotorMaxAngularAcceleration = 3 }, Vector3.zero, U, U)
rig("prismatic accel 250 up", "PrismaticConstraint", { ActuatorType = "Motor", Velocity = 6, MotorMaxForce = 1e6, MotorMaxAcceleration = 250 }, Vector3.zero, U, U)
for name, cf in { flipped = CFrame.Angles(0, 2.8, 0), over = CFrame.Angles(0, 1.8, 0) } do
	pair("parallel " .. name, "AlignOrientation", { AlignType = "PrimaryAxisParallel", MaxTorque = 1e6, Responsiveness = 20 }, { turn = true, b = cf })
	pair("parallel all " .. name, "AlignOrientation", { AlignType = "Parallel", MaxTorque = 1e6, Responsiveness = 20 }, { turn = true, b = cf * CFrame.Angles(0.5, 0, 0) })
	pair("perpendicular all " .. name, "AlignOrientation", { AlignType = "Perpendicular", MaxTorque = 1e6, Responsiveness = 20 }, { turn = true, b = cf * CFrame.Angles(0.5, 0, 0) })
end
rig("rod limits free", "RodConstraint", { Length = 6, LimitsEnabled = true, LimitAngle0 = 60, LimitAngle1 = 60 }, Vector3.new(6, 0, 0), nil, CFrame.Angles(0, math.pi, 0), { turn = true })
rig("rod limit spin 0", "RodConstraint", { Length = 6, LimitsEnabled = true, LimitAngle0 = 180, LimitAngle1 = 40 }, Vector3.new(6, 0, 0), nil, CFrame.Angles(0, math.pi, 0), { turn = true, float = true, w = Vector3.new(0, 0, 4) })
rig("universal limits 0", "UniversalConstraint", { LimitsEnabled = true, MaxAngle = 30, Restitution = 0 }, Vector3.new(4, 0, 0), nil, CFrame.new(-4, 0, 0) * CFrame.Angles(math.pi / 2, 0, 0))
rig("universal limits 1", "UniversalConstraint", { LimitsEnabled = true, MaxAngle = 30, Restitution = 1 }, Vector3.new(4, 0, 0), nil, CFrame.new(-4, 0, 0) * CFrame.Angles(math.pi / 2, 0, 0))
J("winch length", function(at) local base, p = block(at, { Anchored = true }), block(at - Vector3.new(0, 8, 0)) local c = Instance.new("RopeConstraint") c.Attachment0, c.Attachment1 = att(base), att(p) set(c, { Length = 8, WinchEnabled = true, WinchTarget = 3, WinchSpeed = 5, WinchForce = 5000 }) c.Parent = base local q = block(at + Vector3.new(20, 0, 0), { Anchored = true }) task.spawn(function() for _ = 1, 150 do q.Position = at + Vector3.new(c.Length, c.CurrentDistance, 0) task.wait() end end) return { q } end)
end
do
local function rig(name, class, props, loose, spin, a0, a1, wait)
	J("basic " .. name, function(at)
		local base = block(at, { Anchored = true })
		local offset = loose and loose.offset or Vector3.new(0, -6, 0)
		local extra = table.clone(loose or {}) extra.offset, extra.velocity, extra.spin = nil, nil, nil
		local p = block(at + offset, extra)
		local c = Instance.new(class)
		c.Attachment0, c.Attachment1 = att(base, a0), att(p, a1)
		for k, v in props do c[k] = v end
		if loose and loose.velocity then p.AssemblyLinearVelocity = loose.velocity end
		if loose and loose.spin then p.AssemblyAngularVelocity = loose.spin end
		c.Parent = base
		return { p }
	end)
end
local X, Y, Z = Vector3.xAxis, Vector3.yAxis, Vector3.zAxis
rig("spring rest", "SpringConstraint", { FreeLength = 6, Stiffness = 0, Damping = 0 })
rig("spring stiff", "SpringConstraint", { FreeLength = 6, Stiffness = 200, Damping = 0 })
rig("spring damped", "SpringConstraint", { FreeLength = 6, Stiffness = 200, Damping = 20 })
rig("spring strong", "SpringConstraint", { FreeLength = 6, Stiffness = 2000, Damping = 100 })
rig("spring maxforce", "SpringConstraint", { FreeLength = 6, Stiffness = 2000, Damping = 100, MaxForce = 800 })
rig("spring limits", "SpringConstraint", { FreeLength = 6, Stiffness = 100, Damping = 5, LimitsEnabled = true, MinLength = 4, MaxLength = 7 })
rig("spring coils side", "SpringConstraint", { FreeLength = 3, Stiffness = 300, Damping = 10 }, { offset = Vector3.new(5, 0, 0) })
rig("rope", "RopeConstraint", { Length = 8 })
rig("rope taut swing", "RopeConstraint", { Length = 6 }, { offset = Vector3.new(6, 0, 0) })
rig("rope bounce", "RopeConstraint", { Length = 8, Restitution = 0.8 })
rig("rope winch", "RopeConstraint", { Length = 8, WinchEnabled = true, WinchTarget = 3, WinchSpeed = 5, WinchForce = 5000 })
rig("rod swing", "RodConstraint", { Length = 6 }, { offset = Vector3.new(6, 0, 0) })
rig("rod limits", "RodConstraint", { Length = 6, LimitsEnabled = true, LimitAngle0 = 40, LimitAngle1 = 40 }, { offset = Vector3.new(6, 0, 0) })
rig("ball swing", "BallSocketConstraint", {}, { offset = Vector3.new(4, 0, 0) }, true, nil, CFrame.new(-4, 0, 0))
rig("ball limits", "BallSocketConstraint", { LimitsEnabled = true, UpperAngle = 30 }, { offset = Vector3.new(4, 0, 0) }, true, nil, CFrame.new(-4, 0, 0))
rig("ball friction", "BallSocketConstraint", { MaxFrictionTorque = 2000 }, { offset = Vector3.new(4, 0, 0) }, true, nil, CFrame.new(-4, 0, 0))
local zup = CFrame.fromMatrix(Vector3.zero, Z, Y, -X)
rig("hinge swing", "HingeConstraint", {}, { offset = Vector3.new(4, 0, 0) }, true, zup, zup + Vector3.new(-4, 0, 0))
rig("hinge motor", "HingeConstraint", { ActuatorType = "Motor", AngularVelocity = 3, MotorMaxTorque = 1e6, MotorMaxAcceleration = 1e6 }, { offset = Vector3.new(4, 0, 0) }, true, zup, zup + Vector3.new(-4, 0, 0))
rig("hinge motor slow start", "HingeConstraint", { ActuatorType = "Motor", AngularVelocity = 6, MotorMaxTorque = 1e6, MotorMaxAcceleration = 4 }, { offset = Vector3.zero }, true, zup, zup)
rig("hinge motor weak", "HingeConstraint", { ActuatorType = "Motor", AngularVelocity = 6, MotorMaxTorque = 20, MotorMaxAcceleration = 1e6 }, { offset = Vector3.zero }, true, zup, zup)
rig("hinge servo", "HingeConstraint", { ActuatorType = "Servo", TargetAngle = 60, AngularSpeed = 2, ServoMaxTorque = 1e6 }, { offset = Vector3.zero }, true, zup, zup)
rig("hinge servo soft", "HingeConstraint", { ActuatorType = "Servo", TargetAngle = 60, AngularSpeed = 20, ServoMaxTorque = 1e6, AngularResponsiveness = 5 }, { offset = Vector3.zero }, true, zup, zup)
rig("hinge limits", "HingeConstraint", { LimitsEnabled = true, LowerAngle = -45, UpperAngle = 45 }, { offset = Vector3.new(4, 0, 0) }, true, zup, zup + Vector3.new(-4, 0, 0))
rig("hinge limits bounce", "HingeConstraint", { LimitsEnabled = true, LowerAngle = -45, UpperAngle = 45, Restitution = 0.5 }, { offset = Vector3.new(4, 0, 0) }, true, zup, zup + Vector3.new(-4, 0, 0))
rig("prismatic fall", "PrismaticConstraint", { LimitsEnabled = true, LowerLimit = -10, UpperLimit = 10 }, { offset = Vector3.new(0, -1, 0) }, false, CFrame.Angles(0, 0, math.pi / 2), CFrame.Angles(0, 0, math.pi / 2))
rig("prismatic motor", "PrismaticConstraint", { ActuatorType = "Motor", Velocity = 4, MotorMaxForce = 1e6, MotorMaxAcceleration = 1e6 }, { offset = Vector3.zero })
rig("prismatic servo", "PrismaticConstraint", { ActuatorType = "Servo", TargetPosition = 5, Speed = 8, ServoMaxForce = 1e6 }, { offset = Vector3.zero })
rig("prismatic servo soft", "PrismaticConstraint", { ActuatorType = "Servo", TargetPosition = 5, Speed = 100, ServoMaxForce = 1e6, LinearResponsiveness = 5 }, { offset = Vector3.zero })
rig("cylinder motor", "CylindricalConstraint", { ActuatorType = "Motor", Velocity = 3, MotorMaxForce = 1e6, MotorMaxAcceleration = 1e6, AngularActuatorType = "Motor", AngularVelocity = 2, MotorMaxTorque = 1e6, MotorMaxAngularAcceleration = 1e6 }, { offset = Vector3.zero }, true)
rig("torsion", "TorsionSpringConstraint", { Stiffness = 100, Damping = 2 }, { offset = Vector3.zero, spin = Vector3.new(0, 3, 0), Massless = false }, true)
rig("universal", "UniversalConstraint", {}, { offset = Vector3.new(4, 0, 0) }, true, nil, CFrame.new(-4, 0, 0))
rig("plane", "PlaneConstraint", {}, { offset = Vector3.new(0, 0, 0), velocity = Vector3.new(3, 0, 4) }, false)
rig("rigid", "RigidConstraint", {}, { offset = Vector3.new(3, 0, 0) }, false, nil, CFrame.new(-3, 0, 0))
rig("line force", "LineForce", { Magnitude = 3000 }, { offset = Vector3.new(0, -6, 0) })
rig("line force square", "LineForce", { Magnitude = 90000, InverseSquareLaw = true, MaxForce = 5000 }, { offset = Vector3.new(0, -6, 0) })
rig("align rigid", "AlignPosition", { Mode = "TwoAttachment", RigidityEnabled = true }, { offset = Vector3.new(0, -6, 0) })
-- Movers of one attachment.
local function mover(name, class, props, start, spin, gravity)
	J("basic " .. name, function(at)
		local p = block(at, start)
		if not gravity then local f = Instance.new("VectorForce") f.Force = Vector3.new(0, p.Mass * 196.2, 0) f.RelativeTo = "World" f.ApplyAtCenterOfMass = true f.Attachment0 = att(p) f.Parent = p end
		local c = Instance.new(class) c.Attachment0 = att(p) for k, v in props do c[k] = v end c.Parent = p
		return { p }
	end)
end
mover("linvel plain", "LinearVelocity", { VectorVelocity = Vector3.new(10, 0, 0), MaxForce = math.huge }, nil, false, true)
mover("linvel weak", "LinearVelocity", { VectorVelocity = Vector3.new(30, 0, 0), MaxForce = 100 })
mover("linvel line", "LinearVelocity", { VelocityConstraintMode = "Line", LineDirection = X, LineVelocity = 8, MaxForce = 1e6 }, nil, false, true)
mover("linvel plane", "LinearVelocity", { VelocityConstraintMode = "Plane", PlaneVelocity = Vector2.new(5, 3), PrimaryTangentAxis = X, SecondaryTangentAxis = Z, MaxForce = 1e6 }, nil, false, true)
mover("linvel peraxis", "LinearVelocity", { VectorVelocity = Vector3.new(10, 5, 0), ForceLimitMode = "PerAxis", MaxAxesForce = Vector3.new(200, 0, 0) })
mover("angvel", "AngularVelocity", { AngularVelocity = Vector3.new(0, 5, 0), MaxTorque = math.huge }, nil, true)
mover("angvel weak", "AngularVelocity", { AngularVelocity = Vector3.new(0, 20, 0), MaxTorque = 10 }, nil, true)
mover("torque", "Torque", { Torque = Vector3.new(0, 20, 0) }, nil, true)
mover("vectorforce", "VectorForce", { Force = Vector3.new(100, 0, 0) })
mover("alignpos soft", "AlignPosition", { Mode = "OneAttachment", Position = Vector3.new(300, 420, 300), Responsiveness = 10, MaxForce = 1e6, MaxVelocity = 40 })
mover("alignpos stiff", "AlignPosition", { Mode = "OneAttachment", Position = Vector3.new(300, 420, 300), Responsiveness = 200, MaxForce = 1e6, MaxVelocity = 40 })
mover("alignpos weak", "AlignPosition", { Mode = "OneAttachment", Position = Vector3.new(300, 420, 300), Responsiveness = 20, MaxForce = 200 })
mover("alignori soft", "AlignOrientation", { Mode = "OneAttachment", CFrame = CFrame.Angles(0, 2, 0), Responsiveness = 10, MaxTorque = 1e6 }, nil, true)
mover("alignori stiff", "AlignOrientation", { Mode = "OneAttachment", CFrame = CFrame.Angles(0, 2, 0), Responsiveness = 200, MaxTorque = 1e6 }, nil, true)
mover("alignori maxspeed", "AlignOrientation", { Mode = "OneAttachment", CFrame = CFrame.Angles(0, 2, 0), Responsiveness = 50, MaxTorque = 1e6, MaxAngularVelocity = 2 }, nil, true)
mover("alignori rigid", "AlignOrientation", { Mode = "OneAttachment", CFrame = CFrame.Angles(0, 2, 0), RigidityEnabled = true }, nil, true)
local function old(name, class, props, spin, gravity)
	J("basic " .. name, function(at)
		local p = block(at)
		if props.Position == true then props.Position = at + Vector3.new(0, 10, 0) end
		if not gravity then local f = Instance.new("BodyForce") f.Force = Vector3.new(0, p.Mass * 196.2, 0) f.Parent = p end
		local c = Instance.new(class) for k, v in props do c[k] = v end c.Parent = p
		return { p }
	end)
end
old("bodyposition", "BodyPosition", { Position = true }, false, true)
old("bodyposition soft", "BodyPosition", { Position = true, P = 1000, D = 100 }, false, true)
old("bodygyro", "BodyGyro", { CFrame = CFrame.Angles(0, 2, 0) }, true)
old("bodygyro soft", "BodyGyro", { CFrame = CFrame.Angles(0, 2, 0), P = 500, D = 100 }, true)
old("bodyvelocity", "BodyVelocity", { Velocity = Vector3.new(10, 5, 0) }, false, true)
old("bodyvelocity weak", "BodyVelocity", { Velocity = Vector3.new(10, 0, 0), P = 50, MaxForce = Vector3.new(1e5, 1e5, 1e5) })
old("bodyangular", "BodyAngularVelocity", { AngularVelocity = Vector3.new(0, 5, 0) }, true)
old("bodythrust", "BodyThrust", { Force = Vector3.new(100, 0, 0) })
for _, name in { "plain", "velocity", "impulse", "impulse at", "angular impulse" } do
	J("basic free " .. name, function(at)
		local p = block(at)
		if name == "velocity" then p.AssemblyLinearVelocity = Vector3.new(10, 50, 0) end
		if name == "impulse" then p:ApplyImpulse(Vector3.new(100, 200, 0)) end
		if name == "impulse at" then p:ApplyImpulseAtPosition(Vector3.new(0, 200, 0), at + Vector3.new(1, 0, 0)) end
		if name == "angular impulse" then p:ApplyAngularImpulse(Vector3.new(0, 30, 0)) end
		return { p }
	end)
end
end
do
local function apart(name, class, props, off, more)
	J("apart " .. name, function(at)
		more = more or {}
		local a, b = block(at, { Anchored = true }), block(at + off, { CanCollide = false, Anchored = false })
		if more.free then a.Anchored = false a:SetNetworkOwner(nil) for _, p in { a, b } do local v = Instance.new("VectorForce") local x = Instance.new("Attachment") x.Parent = p v.Attachment0 = x v.RelativeTo = Enum.ActuatorRelativeTo.World v.ApplyAtCenterOfMass = true v.Force = Vector3.yAxis * p:GetMass() * workspace.Gravity v.Parent = p end end
		local c: any = Instance.new(class) local x, y = Instance.new("Attachment"), Instance.new("Attachment") x.Parent, y.Parent = a, b c.Attachment0, c.Attachment1 = x, y for k, v in props do c[k] = v end c.Parent = a
		if more.v then b.AssemblyLinearVelocity = more.v end
		return { b }
	end)
end
for _, L in { 6, 7.9, 2 } do for _, r in { 0, 0.5 } do
	apart(`rope {L} {r}`, "RopeConstraint", { Length = L, Restitution = r }, Vector3.new(0, -8, 0))
	apart(`rope side {L} {r}`, "RopeConstraint", { Length = L, Restitution = r }, Vector3.new(8, 0, 0))
end apart(`rope free {L}`, "RopeConstraint", { Length = L }, Vector3.new(8, 0, 0), { free = true })
apart(`rod {L}`, "RodConstraint", { Length = L }, Vector3.new(0, -8, 0)) apart(`rod free {L}`, "RodConstraint", { Length = L }, Vector3.new(8, 0, 0), { free = true })
apart(`rod short {L}`, "RodConstraint", { Length = 8 + L }, Vector3.new(0, -8, 0)) end
apart("rope moving", "RopeConstraint", { Length = 6 }, Vector3.new(8, 0, 0), { free = true, v = Vector3.new(-10, 0, 0) })
for _, class in { "BallSocketConstraint", "HingeConstraint", "PrismaticConstraint", "UniversalConstraint", "RigidConstraint" } do apart(class, class, {}, Vector3.new(0, -5, 0)) apart(class .. " free", class, {}, Vector3.new(0, 5, 0), { free = true }) end
apart("slider", "PrismaticConstraint", { LimitsEnabled = true, LowerLimit = 0, UpperLimit = 3 }, Vector3.new(8, 0, 0)) apart("spring max", "SpringConstraint", { LimitsEnabled = true, MinLength = 1, MaxLength = 5, Stiffness = 0 }, Vector3.new(0, -8, 0)) apart("spring min", "SpringConstraint", { LimitsEnabled = true, MinLength = 10, MaxLength = 15, Stiffness = 0 }, Vector3.new(0, -8, 0))
end
-- Constraints with chosen-at-random settings and attachments.
local random = Random.new(20261224)
local function pick(list) return list[random:NextInteger(1, #list)] end
local function turned() return CFrame.Angles(pick({ 0, 0.4, 1.2, math.pi / 2 }), pick({ 0, 0, 0.7, -1 }), pick({ 0, 0, 0.5, math.pi / 2 })) end
local function n(a, b) return math.round(random:NextNumber(a, b) * 10) / 10 end
local KINDS: { any } = {
	{ "HingeConstraint", function() return pick({ {}, { LimitsEnabled = true, LowerAngle = -n(10, 80), UpperAngle = n(10, 80) }, { ActuatorType = "Motor", AngularVelocity = n(-8, 8), MotorMaxTorque = n(500, 9000), MotorMaxAcceleration = n(5, 300) }, { ActuatorType = "Servo", TargetAngle = n(-120, 120), AngularSpeed = n(1, 10), ServoMaxTorque = 1e6, AngularResponsiveness = n(5, 60) } }) end },
	{ "PrismaticConstraint", function() return pick({ { LimitsEnabled = true, LowerLimit = -n(1, 6), UpperLimit = n(1, 6) }, { ActuatorType = "Motor", Velocity = n(-8, 8), MotorMaxForce = n(2000, 9000), MotorMaxAcceleration = n(5, 300) }, { ActuatorType = "Servo", TargetPosition = n(-6, 6), Speed = n(1, 20), ServoMaxForce = 1e6, LinearResponsiveness = n(5, 60) } }) end },
	{ "BallSocketConstraint", function() return pick({ {}, { LimitsEnabled = true, UpperAngle = n(10, 80) }, { MaxFrictionTorque = n(100, 1500) } }) end },
	{ "RopeConstraint", function() return pick({ { Length = n(4, 9) }, { Length = 9, WinchEnabled = true, WinchTarget = n(2, 12), WinchSpeed = n(1, 9), WinchForce = n(2000, 9000), WinchResponsiveness = n(5, 60) } }) end },
	{ "SpringConstraint", function() return { FreeLength = n(1, 7), Stiffness = n(50, 900), Damping = n(0, 60) } end },
	{ "AlignPosition", function() return { Responsiveness = n(5, 100), MaxForce = n(2000, 20000), MaxVelocity = n(5, 60) } end },
	{ "AlignOrientation", function() return { Responsiveness = n(5, 100), MaxTorque = n(500, 20000), MaxAngularVelocity = n(2, 30) } end },
	{ "UniversalConstraint", function() return {} end },
	{ "CylindricalConstraint", function() return { LimitsEnabled = true, LowerLimit = -n(1, 6), UpperLimit = n(1, 6), AngularActuatorType = "Motor", AngularVelocity = n(-6, 6), MotorMaxTorque = n(100, 5000), MotorMaxAngularAcceleration = n(5, 100) } end },
	{ "TorsionSpringConstraint", function() return { Stiffness = n(20, 400), Damping = n(1, 20) } end },
}
for i = 1, 60 do
	local kind = KINDS[(i - 1) % #KINDS + 1]
	local class, props = kind[1], kind[2]()
	local a0, a1 = turned(), turned() * CFrame.new(n(-3, 3), n(-1, 1), 0)
	local apart = class == "RopeConstraint" or class == "SpringConstraint" or class == "AlignPosition"
	local floats, push, spin = random:NextNumber() < 0.5, Vector3.new(n(-5, 5), 0, n(-5, 5)), Vector3.new(0, n(-2, 2), 0)
	J(`random {i} {class}`, function(at)
		local base = block(at, { Anchored = true })
		-- Joints start closed, ropes and springs drawn out to the side.
		local p = block(CFrame.new(at) * (if apart then CFrame.new(3, -2, 1) else a0 * a1:Inverse()))
		if floats then float(p) end
		local c = Instance.new(class :: any) c.Attachment0, c.Attachment1 = if class == "AlignPosition" or class == "AlignOrientation" then att(p, a1) else att(base, a0), if class == "AlignPosition" or class == "AlignOrientation" then att(base, a0) else att(p, a1)
		set(c, props)
		p.AssemblyLinearVelocity, p.AssemblyAngularVelocity = push, spin
		c.Parent = base
		return { p }
	end)
end
table.sort(jobs, function(a, b) return a[1] < b[1] end)
local left = #jobs
for _, j in jobs do task.spawn(function() T(j[1], j[2]) left -= 1 end) end
while left > 0 do task.wait() end
table.sort(out)
