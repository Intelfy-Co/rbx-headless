-- The legacy hinges: Rotate, RotateV and RotateP between an anchored block and a wheel,
-- and what MakeJoints puts on each kind of surface.
workspace.Gravity = 0
local RunService = game:GetService("RunService")
local X = Vector3.xAxis
local jobs = {}
local function rig(o)
	local m = Instance.new("Model")
	local at = CFrame.new(40 * (#jobs % 14), 60, 40 * (#jobs // 14))
	local function block(name, size, cf, anchored)
		local p = Instance.new("Part")
		p.Name, p.Size, p.CFrame, p.Anchored, p.Parent = name, size, cf, anchored, m
		p.CustomPhysicalProperties = PhysicalProperties.new(1, 0.5, 0, 1, 1)
		return p
	end
	local base = block("Base", V(4, 4, 4), at, true) :: any
	local d, gap = o.d or 2, o.gap or if o.surface then 0 else 0.1
	local wheel = block("Wheel", V(1, d, d), at * CFrame.new(2.5 + gap, 0, 0), false)
	local j
	for k, v in o.set or {} do base[k] = v end
	if o.surface then
		base.RightSurface = o.surface
		m.Parent = workspace
		base:MakeJoints()
		j = base:GetJoints()[1] or wheel:GetJoints()[1]
	else
		local axis = CFrame.fromMatrix(Vector3.zero, -Vector3.zAxis, Vector3.yAxis, X)
		j = Instance.new(o.joint) :: any
		j.Part0, j.Part1, j.C0, j.C1, j.Parent = base, wheel, CFrame.new(2 + gap, 0, 0) * axis, CFrame.new(-0.5, 0, 0) * axis, base
		for k, v in o.values or {} do j[k] = v end
		m.Parent = workspace
	end
	return base, wheel, j, m
end
-- Where the wheel stands once it holds still, how fast it turned at most and how fast in
-- the middle of a second.
local function turn(name, o)
	local base, wheel, j, m = rig(o)
	table.insert(jobs, { name, function()
		task.wait(0.1)
		if o.spin then wheel.AssemblyAngularVelocity = X * o.spin end
		if o.after then task.wait(o.late or 0.1) o.after(base, wheel, j) end
		RunService.Heartbeat:Wait()
		local most, speeds, steps, was = 0, {}, {}, nil
		for i = 1, 90 do
			RunService.Heartbeat:Wait()
			local speed = wheel.AssemblyAngularVelocity.X
			local angle = base.CFrame:ToObjectSpace(wheel.CFrame):ToEulerAnglesXYZ()
			most = math.max(most, math.abs(speed))
			speeds[i] = speed
			steps[i] = if was then math.abs((angle - was + math.pi) % (2 * math.pi) - math.pi) else 0
			was = angle
		end
		table.sort(speeds)
		table.sort(steps)
		local r = base.CFrame:ToObjectSpace(wheel.CFrame)
		local held = steps[#steps // 2] < 1e-3
		local kind = `{j.ClassName} {if j.Active then "active" else "idle"} {j.Part0.Name}`
		m:Destroy()
		if o.sine then return string.format("%s, at most %.2f, out %.2f", kind, most, r.X) end
		return string.format("%s, at most %.2f, mostly %.2f, %s, out %.2f", kind, most, speeds[#speeds // 2], if held then string.format("held at %.2f", (r:ToEulerAnglesXYZ())) else string.format("%.3f a frame", steps[#steps // 2]), r.X)
	end })
end
local Input = Enum.InputType
local function motor(input, a, b) return { RightSurfaceInput = input, RightParamA = a, RightParamB = b } end
for _, k in { "Rotate", "RotateP", "RotateV" } do
	turn(k .. " still", { joint = k })
	turn(k .. " set spinning", { joint = k, spin = 10 })
	turn(k .. " with a gap", { joint = k, gap = 1 })
	turn(k .. " inside the block", { joint = k, gap = -0.6 })
	turn(k .. " constant", { joint = k, set = motor(Input.Constant, 2, 3) })
	turn(k .. " switched off", { joint = k, set = motor(Input.Constant, 2, 3), late = 0, after = function(_, _, j) j.Enabled = false end })
	if k ~= "Rotate" then
		turn(k .. " from an angle", { joint = k, values = { BaseAngle = 1 } })
		turn(k .. " given an angle later", { joint = k, after = function(_, _, j) j.BaseAngle = 1 end })
		turn(k .. " given an angle asleep", { joint = k, late = 2, after = function(_, _, j) j.BaseAngle = 1 end })
		turn(k .. " constant from an angle", { joint = k, values = { BaseAngle = 1 }, set = motor(Input.Constant, 2, 0.5) })
	end
end
for _, s in { "Hinge", "Motor", "SteppingMotor" } do
	local surface = (Enum.SurfaceType :: any)[s]
	turn(s .. " surface", { surface = surface })
	turn(s .. " surface set spinning", { surface = surface, spin = 10 })
	for _, ab in { { 0, 0.5 }, { 5, 0 }, { 2, 3 }, { -2, -1.3 }, { 0.1, 0.1 }, { 0, 4 }, { 1, 20 } } do
		turn(`{s} surface constant {ab[1]} {ab[2]}`, { surface = surface, set = motor(Input.Constant, ab[1], ab[2]) })
	end
	turn(s .. " surface no input", { surface = surface, set = motor(Input.NoInput, 2, 3) })
	turn(s .. " surface sine", { surface = surface, sine = true, set = motor(Input.Sin, 0.6, 9) })
	turn(s .. " surface large wheel", { surface = surface, d = 12, set = motor(Input.Constant, 0, 2) })
	turn(s .. " surface set later", { surface = surface, after = function(b) b.RightSurfaceInput = Input.Constant b.RightParamB = 1.2 end })
end
local left = #jobs
for _, j in jobs do task.spawn(function() T(j[1], j[2]) left -= 1 end) end
while left > 0 do task.wait() end
table.sort(out)
