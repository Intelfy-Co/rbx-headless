-- Which changes an object reports, in order, when a script writes each of its properties
-- a new value. The names after a class report only themselves.
local R = game:GetService("ReflectionService")
local out = {}
local OTHER = {
	boolean = { true, false },
	number = { 5, 0.5, 2, -1, 20, 1000 },
	string = { "x", "5", "1,2", "rbxassetid://1", "12:00:00" },
	Vector3 = { Vector3.new(1, 2, 3), Vector3.new(0, 1, 0) },
	Vector2 = { Vector2.new(0.25, 0.5), Vector2.new(3, 4) },
	Color3 = { Color3.fromRGB(10, 20, 30) },
	BrickColor = { BrickColor.new("Bright red"), BrickColor.new("Lime green") },
	UDim = { UDim.new(1, 2) },
	UDim2 = { UDim2.new(1, 2, 3, 4) },
	CFrame = { CFrame.new(1, 2, 3) * CFrame.Angles(0, 1, 0), CFrame.new(1, 2, 3) },
	NumberRange = { NumberRange.new(1, 2), NumberRange.new(0.25) },
	NumberSequence = { NumberSequence.new(0.5) },
	ColorSequence = { ColorSequence.new(Color3.new(1, 0, 0)) },
	Rect = { Rect.new(1, 2, 3, 4) },
	Font = { Font.fromEnum(Enum.Font.Arial) },
	Content = { Content.fromUri("rbxassetid://1") },
	Faces = { Faces.new(Enum.NormalId.Top) },
	Axes = { Axes.new(Enum.Axis.X) },
	PhysicalProperties = { PhysicalProperties.new(2) },
	Ray = { Ray.new(Vector3.one, Vector3.one) },
}
local KINDS = { "Part", "Attachment", "Frame", "Humanoid", "Folder", "Sound", "AudioPlayer", "SoundGroup", "Team", "Motor6D", "Camera", "ModuleScript", "Bone", "Animation", "LocalizationTable", "StringValue", "Decal", "TextLabel", "ScreenGui", "SpawnLocation", "InputBinding", "Model" }
local function candidates(now, name)
	local t = typeof(now)
	if t == "EnumItem" then
		return now.EnumType:GetEnumItems()
	elseif t == "nil" or t == "Instance" then
		local list = { PhysicalProperties.new(2) } :: { any }
		for _, kind in KINDS do table.insert(list, kind) end
		return list
	end
	return OTHER[t] or {}
end
local late = {}
local function try(class, name, value)
	local o = Instance.new(class)
	if type(value) == "string" and typeof((o :: any)[name]) ~= "string" then value = Instance.new(value) end
	local log = {}
	local function say(key) table.insert(log, tostring(key)) end
	if o:IsA("ValueBase") then
		o:GetPropertyChangedSignal("Value"):Connect(function() say("Value") end)
	else
		o.Changed:Connect(say)
	end
	local before = (o :: any)[name]
	if not pcall(function() (o :: any)[name] = value end) then return false end
	local ok, now = pcall(function() return (o :: any)[name] end)
	if not ok or now == before then return false end
	return true, log, o
end
local function show(v)
	if typeof(v) == "Instance" then return v.ClassName end
	return if typeof(v) == "string" or typeof(v) == "number" then tostring(v) else tostring(v):gsub("^Enum%.%w+%.", "")
end
local classes = {} for _, c in R:GetClasses({}) do table.insert(classes, c.Name) end table.sort(classes)
local owners = {}
for i, class in classes do
	if class ~= "RenderingTest" and pcall(Instance.new, class) then
		local ok, all = pcall(function() return R:GetPropertiesOfClass(class) end)
		if ok then
			local names, made = {}, Instance.new(class)
			for _, m in all do
				local at = tostring(m.Owner) .. "." .. m.Name
				if not owners[at] and m.Name ~= "Parent" then owners[at] = true table.insert(names, m.Name) end
			end
			table.sort(names)
			for _, name in names do
				local read, now = pcall(function() return (made :: any)[name] end)
				if read then
					for _, value in candidates(now, name) do
						if value ~= now then
							local did, log, o = try(class, name, value)
							if did then
								table.insert(late, { class .. "." .. name, name, show(value), log, #log, o })
								break
							end
						end
					end
				end
			end
		end
	end
	if i % 5 == 0 then task.wait() end
end
task.wait(1)
local plain, class = {}, ""
local function flush()
	if #plain > 0 then
		table.insert(out, class .. " = " .. table.concat(plain, " "))
	end
	plain = {}
end
for _, l in late do
	local first, second = table.concat(l[4], ",", 1, l[5]), table.concat(l[4], ",", l[5] + 1)
	local owner = string.match(l[1], "^%w+") :: string
	if owner ~= class then
		flush()
		class = owner
	end
	if first == l[2] and second == "" then
		table.insert(plain, l[2])
	else
		table.insert(out, l[1] .. " = " .. l[3] .. ": " .. (if first == "" then "nothing" else first) .. (if second == "" then "" else " | later " .. second))
	end
end
flush()

-- Several writes in a row: after each, what was reported and what the properties read.
local V = Vector3.new
local function run(title: string, class: string, reads: string, writes: { any })
	local o = Instance.new(class) :: any
	local log = {}
	o.Changed:Connect(function(key) table.insert(log, tostring(key)) end)
	for i, w in writes do
		log = {}
		local ok = pcall(function() o[w[1]] = w[2] end)
		task.wait()
		local values = {}
		for name in reads:gmatch("%w+") do table.insert(values, show(o[name])) end
		table.insert(out, `{title} {i} {w[1]} = {show(w[2])}: {if ok then "" else "error "}{table.concat(log, ",")} | {table.concat(values, " | ")}`)
	end
end
local function each(title, class, name, values, reads)
	local writes = {}
	for _, v in values do table.insert(writes, { name, v }) end
	run(title, class, reads or name, writes)
end
local FLIP = { true, false, true }
local AXES = { V(1, 2, 3), V(0, 1, 0), V(0, 0, 1) }
for pair in ([[AlignOrientation.RigidityEnabled AlignPosition.RigidityEnabled AudioEmitter.AcousticSimulationEnabled BallSocketConstraint.LimitsEnabled
	BallSocketConstraint.TwistLimitsEnabled CornerWedgePart.Anchored CornerWedgePart.Massless CylindricalConstraint.AngularLimitsEnabled
	CylindricalConstraint.LimitsEnabled HingeConstraint.LimitsEnabled PrismaticConstraint.LimitsEnabled LinearVelocity.ForceLimitsEnabled RodConstraint.LimitsEnabled
	RopeConstraint.WinchEnabled Sound.PlaybackRegionsEnabled SpringConstraint.LimitsEnabled TorsionSpringConstraint.LimitsEnabled UniversalConstraint.LimitsEnabled]]):gmatch("%S+") do
	local class, name = pair:match("(%w+)%.(%w+)")
	each(pair, class, name, FLIP)
end
for pair in ([[AlignPosition.ForceLimitMode AlignPosition.Mode AngularVelocity.RelativeTo AudioEmitter.SimulationFidelity CornerWedgePart.BackSurface
	CylindricalConstraint.ActuatorType CylindricalConstraint.AngularActuatorType DragDetector.DragStyle DragDetector.ResponseStyle HingeConstraint.ActuatorType
	PrismaticConstraint.ActuatorType LinearVelocity.ForceLimitMode LinearVelocity.RelativeTo LinearVelocity.VelocityConstraintMode Torque.RelativeTo Camera.ProjectionType
	Camera.OrthographicMode FlagStand.FormFactor Part.Shape ]]):gmatch("%S+") do
	local class, name = pair:match("(%w+)%.(%w+)")
	each(pair, class, name, (Instance.new(class) :: any)[name].EnumType:GetEnumItems())
end
run("insets", "ScreenGui", "ScreenInsets IgnoreGuiInset", { { "IgnoreGuiInset", true }, { "ScreenInsets", "None" }, { "IgnoreGuiInset", true }, { "IgnoreGuiInset", false }, { "ScreenInsets", "TopbarSafeInsets" }, { "ScreenInsets", "CoreUISafeInsets" } })
run("scaled", "TextLabel", "TextScaled TextWrapped", { { "TextScaled", true }, { "TextWrapped", false }, { "TextWrapped", true }, { "TextScaled", true }, { "TextScaled", false } })
run("align", "AlignOrientation", "AlignType PrimaryAxisOnly", { { "PrimaryAxisOnly", true }, { "PrimaryAxisOnly", false }, { "AlignType", "AllAxes" }, { "AlignType", "PrimaryAxisLookAt" }, { "PrimaryAxisOnly", true }, { "AlignType", "Perpendicular" }, { "AlignType", "PrimaryAxisParallel" }, { "AlignType", "PrimaryAxisPerpendicular" }, { "AlignType", "Parallel" } })
run("look", "AlignOrientation", "LookAtPosition CFrame", { { "LookAtPosition", V(1, 2, 3) }, { "CFrame", CFrame.new(5, 5, 5) }, { "PrimaryAxis", V(0, 1, 0) }, { "SecondaryAxis", V(0, 0, 1) }, { "LookAtPosition", V(0, 0, 0) } })
run("seat", "VehicleSeat", "SteerFloat Steer ThrottleFloat Throttle", { { "SteerFloat", 0.25 }, { "SteerFloat", 0.5 }, { "SteerFloat", 0.75 }, { "SteerFloat", -0.5 }, { "SteerFloat", -0.25 }, { "SteerFloat", 9 }, { "Steer", -5 }, { "Steer", 0.5 }, { "Throttle", 1 }, { "ThrottleFloat", 0.25 }, { "Throttle", -1.5 } })
run("tangents", "LinearVelocity", "PrimaryTangentAxis SecondaryTangentAxis", { { "PrimaryTangentAxis", V(0, 1, 0) }, { "SecondaryTangentAxis", V(0, 1, 0) }, { "SecondaryTangentAxis", V(0, 0, 1) }, { "PrimaryTangentAxis", V(1, 0, 0) } })
run("drag", "DragDetector", "Axis SecondaryAxis", { { "Axis", V(0, 0, 1) }, { "SecondaryAxis", V(1, 0, 0) }, { "SecondaryAxis", V(1, 1, 0) }, { "SecondaryAxis", V(0, 1, 0) }, { "Axis", V(1, 0, 0) }, { "Axis", V(0, 1, 0) }, { "Axis", V(1, 2, 3) }, { "SecondaryAxis", V(1, 0, 0) } })
run("turn", "DragDetector", "Enabled", { { "Orientation", V(10, 0, 0) }, { "Orientation", V(10, 20, 0) }, { "Orientation", V(0, 20, 0) }, { "Orientation", V(0, 0, 0) }, { "Orientation", V(0, 0, 30) } })
run("attachment", "Attachment", "Visible", { { "Axis", V(0, 0, 1) }, { "SecondaryAxis", V(1, 1, 0) }, { "SecondaryAxis", V(0, 1, 0) }, { "Axis", V(1, 0, 0) }, { "Position", V(1, 0, 0) }, { "CFrame", CFrame.new(1, 0, 0) }, { "CFrame", CFrame.new(1, 2, 0) }, { "CFrame", CFrame.new(1, 2, 0) * CFrame.Angles(1, 0, 0) }, { "CFrame", CFrame.Angles(1, 1, 0) }, { "Orientation", V(10, 0, 0) }, { "WorldOrientation", V(1, 2, 3) }, { "WorldCFrame", CFrame.new(3, 2, 1) }, { "Rotation", V(0, 50, 0) } })
run("text", "TextLabel", "ContentText TextSize FontSize", { { "Text", "<b>x</b>" }, { "RichText", true }, { "TextSize", 15 }, { "TextSize", 15 }, { "FontSize", "Size18" }, { "Font", "Arial" }, { "FontFace", Font.fromEnum(Enum.Font.Arial) }, { "TextWrap", true }, { "Transparency", 0.75 } })
run("part", "Part", "Mass", { { "Velocity", V(1, 1, 1) }, { "RotVelocity", V(1, 1, 1) }, { "AssemblyLinearVelocity", V(2, 1, 1) }, { "PivotOffset", CFrame.new(1, 2, 3) }, { "Orientation", V(0, 10, 0) }, { "Size", V(1, 1, 1) }, { "CustomPhysicalProperties", PhysicalProperties.new(2, 0.5, 0.5) }, { "CustomPhysicalProperties", PhysicalProperties.new(2 :: any) }, { "Material", "Wood" } })
run("health", "Humanoid", "Health MaxHealth", { { "MaxHealth", 50 }, { "MaxHealth", 200 }, { "Health", 5 }, { "Health", 500 }, { "Health", -1 }, { "MaxHealth", 0 } })
run("hopper", "HopperBin", "BinType", { { "BinType", "Grab" }, { "BinType", 5 }, { "BinType", 7 } })
do
	local a, b = Instance.new("AudioPlayer"), Instance.new("AudioDeviceOutput")
	a.Parent, b.Parent = workspace, workspace
	local w = Instance.new("Wire") :: any
	local log = {}
	w.Changed:Connect(function(key) table.insert(log, key) end)
	for i, step in { { "SourceInstance", a }, { "TargetInstance", b }, { "Parent", workspace }, { "TargetName", "Sidechain" }, { "TargetName", "Input" }, { "TargetName", "Input" }, { "SourceInstance", nil }, { "SourceInstance", a }, { "Parent", nil } } do
		log = {}
		w[step[1]] = step[2]
		local now = table.concat(log, ",")
		task.wait(0.1)
		table.insert(out, `wire {i} {step[1]} = {now} | {table.concat(log, ",")} | {w.Connected}`)
	end
end
