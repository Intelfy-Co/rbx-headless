-- How CurveAnimations pose joints and mix with other tracks.
local KP = game:GetService("KeyframeSequenceProvider")
local seed = Random.new(7)
local slot, left, jobs = 0, 0, {}
local names = { "A", "B", "C" }
local function rig()
	slot += 1
	local at = CFrame.new(slot % 40 * 30, 800, slot // 40 * 30)
	local m = Instance.new("Model")
	local base = Instance.new("Part") base.Name = "Base" base.Anchored = true base.CFrame = at base.Parent = m m.PrimaryPart = base
	local joints, from = {}, base
	for i, n in names do
		local p = Instance.new("Part") p.Name = n p.CanCollide = false p.CFrame = at * CFrame.new(5 * i, 0, 0) p.Parent = m
		local j = Instance.new("Motor6D") j.Name = "J" .. n j.Part0, j.Part1, j.C0 = from, p, CFrame.new(5, 0, 0) j.Parent = from
		joints[n], from = j, p
	end
	local c = Instance.new("AnimationController") local an = Instance.new("Animator") an.Parent = c c.Parent = m m.Parent = workspace
	return an, joints, m
end
-- keys: { { time, { A = { cframe, weight, style, direction } } } }; poses nest as the rig does.
local function load(an, keys, priority, loop)
	local k = Instance.new("KeyframeSequence") k.Loop = loop == true k.Priority = Enum.AnimationPriority[priority or "Action"]
	for _, spec in keys do
		local key = Instance.new("Keyframe") key.Time = spec[1]
		local up = Instance.new("Pose") up.Name = "Base" up.Weight = 0 up.Parent = key
		for _, n in names do
			local v = spec[2][n]
			local p = Instance.new("Pose") p.Name = n
			if v then
				p.CFrame, p.Weight = v[1], v[2] or 1
				if v[3] then p.EasingStyle = Enum.PoseEasingStyle[v[3]] end
				if v[4] then p.EasingDirection = Enum.PoseEasingDirection[v[4]] end
			elseif spec[2].gaps then p:Destroy() continue
			else p.Weight = 0 end
			if spec[2].flat then p.Parent = key else p.Parent = up up = p end
		end
		key.Parent = k
	end
	local a = Instance.new("Animation") a.AnimationId = KP:RegisterKeyframeSequence(k)
	return an:LoadAnimation(a)
end
local function show(cf)
	local t = {}
	for i, v in { cf:GetComponents() } do t[i] = (string.format("%.3f", v):gsub("^%-(0%.0*)$", "%1")) end
	return table.concat(t, " ")
end
local ACP = game:GetService("AnimationClipProvider")
local I = Enum.KeyInterpolationMode
-- A curve's keys: { time, value, mode, left tangent, right tangent }.
local function fill(c, keys, rot)
	for _, k in keys do
		local key = if rot then RotationCurveKey.new(k[1], k[2], k[3] or I.Linear) else FloatCurveKey.new(k[1], k[2], k[3] or I.Linear)
		if k[4] then key.LeftTangent = k[4] end
		if k[5] then key.RightTangent = k[5] end
		c:InsertKey(key)
	end
	return c
end
local function channel(class, name, spec, parent)
	local c = Instance.new(class) c.Name = name
	if class == "RotationCurve" then fill(c, spec, true)
	elseif class == "FloatCurve" then fill(c, spec)
	else
		if spec.order then c.RotationOrder = spec.order end
		for axis, keys in spec do
			if axis == "order" then continue end
			local f = c:FindFirstChild(axis)
			if not f then f = Instance.new("FloatCurve") f.Name = axis f.Parent = c end
			fill(f, keys)
		end
	end
	c.Parent = parent
	return c
end
-- parts: { A = { pos = { X = keys }, rot = keys, euler = { X = keys, order } } }, nested as the rig is.
local function curves(parts, loop, priority, shape)
	local clip = Instance.new("CurveAnimation") clip.Loop = loop == true clip.Priority = Enum.AnimationPriority[priority or "Action"]
	local up = clip
	if shape ~= "flat" and shape ~= "no base" then up = Instance.new("Folder") up.Name = "Base" up.Parent = clip end
	for _, n in names do
		local v = parts[n]
		if not v and shape == "gaps" then continue end
		local f = Instance.new(if v and v.class then v.class else "Folder") f.Name = n
		if v then
			if v.pos then channel("Vector3Curve", "Position", v.pos, f) end
			if v.rot then channel("RotationCurve", "Rotation", v.rot, f) end
			if v.euler then channel("EulerRotationCurve", "Rotation", v.euler, f) end
		end
		f.Parent = up
		if shape ~= "flat" then up = f end
	end
	return clip
end
local function J(name, fn) table.insert(jobs, { name, fn }) end
local function loadClip(an, clip)
	local a = Instance.new("Animation") a.AnimationId = ACP:RegisterAnimationClip(clip)
	return an:LoadAnimation(a)
end
-- tracks: { clip = , keys = , at = , weight = , priority = , loop = }
local function hold(name, tracks, only, lengths)
	J(name, function()
		local an, joints, m = rig()
		local on = {}
		for i, t in tracks do on[i] = if t.clip then loadClip(an, t.clip) else load(an, t.keys, t.priority, t.loop) end
		task.wait(0.3)
		for i, t in tracks do on[i]:Play(0, t.weight or 1, 0) on[i].TimePosition = t.at end
		task.wait(0.2)
		local s = {}
		for _, n in names do if not only or only == n then table.insert(s, show(joints[n].Transform)) end end
		if lengths then table.insert(s, string.format("%.3f", on[1].Length)) end
		for _, t in on do t:Stop(0) end
		m:Destroy()
		return table.concat(s, " / ")
	end)
end
local function num(a, b) return seed:NextNumber(a, b) end
local function turn() return CFrame.fromAxisAngle(seed:NextUnitVector(), num(0.2, 3)) end
local z = CFrame.Angles(0, 0, 2)
local line = { { 0, 0 }, { 1, 10 } }
local bend = { { 0, 0, I.Cubic, 0, 0 }, { 1, 10, I.Cubic, 0, 0 } }
local spin = { { 0, CFrame.identity }, { 1, z } }
-- Where between frames the curves are read.
for _, at in { 0, 0.004, 0.1, 0.108, 0.25, 0.258, 0.5, 0.733, 0.996, 1 } do
	hold(`read line {at}`, { { clip = curves({ A = { pos = { X = line }, rot = spin } }), at = at } }, "A")
	hold(`read cubic {at}`, { { clip = curves({ A = { pos = { X = bend } } }), at = at } }, "A")
	hold(`read far {at}`, { { clip = curves({ A = { pos = { X = { { 0, 0, I.Constant }, { 0.11, 1000, I.Constant }, { 0.255, 0, I.Constant }, { 1, 5, I.Constant } } } } }), at = at } }, "A")
end
-- What poses which joint.
for _, shape in { "nested", "flat", "no base", "gaps" } do
	hold(`shape {shape} all`, { { clip = curves({ A = { pos = { X = line } }, B = { pos = { Y = line } }, C = { pos = { Z = line } } }, false, "Action", shape), at = 0.5 } })
	hold(`shape {shape} C`, { { clip = curves({ C = { pos = { Z = line } } }, false, "Action", shape), at = 0.5 } })
end
for _, class in { "Folder", "Configuration", "Model", "Pose", "StringValue" } do
	hold(`class {class}`, { { clip = curves({ A = { class = class, pos = { X = line } } }), at = 0.5 } })
end
-- What is left out.
local part = {
	["position only"] = { pos = { X = line, Y = line, Z = line } }, ["x only"] = { pos = { X = line } }, ["x and z"] = { pos = { X = line, Z = line } },
	["rotation only"] = { rot = spin }, ["no keys"] = { pos = {}, rot = {} }, ["position without keys"] = { pos = {}, rot = spin },
	["rotation without keys"] = { pos = { X = line, Y = line, Z = line }, rot = {} },
	["euler x only"] = { euler = { X = { { 0, 0 }, { 1, 2 } } } }, ["nothing"] = {},
	["keys start late"] = { pos = { X = { { 0.4, 2 }, { 1, 8 } }, Y = line, Z = line }, rot = { { 0.6, z }, { 1, CFrame.identity } } },
	["keys end early"] = { pos = { X = { { 0, 2 }, { 0.2, 8 } }, Y = line, Z = line }, rot = { { 0, CFrame.identity }, { 0.2, z } } },
}
for name, v in part do for _, at in { 0.1, 0.3, 0.7 } do
	hold(`part {name} {at}`, { { clip = curves({ A = v }), at = at } }, "A", true)
	hold(`part over {name} {at}`, { { clip = curves({ A = v }), at = at }, { keys = { { 0, { A = { CFrame.new(50, 60, 70) * CFrame.Angles(0.5, 0, 0) } } } }, at = 0, priority = "Core" } }, "A")
end end
-- What is left out, over another track by half.
for name, v in part do
	hold(`part half {name}`, { { clip = curves({ A = v }), at = 0.3, weight = 0.5 }, { keys = { { 0, { A = { CFrame.new(50, 60, 70) * CFrame.Angles(0.5, 0, 0) } } } }, at = 0, priority = "Core" } }, "A")
	hold(`part half alone {name}`, { { clip = curves({ A = v }), at = 0.3, weight = 0.5 } }, "A")
	hold(`part beside {name}`, { { clip = curves({ A = v }), at = 0.3, weight = 0.75 }, { keys = { { 0, { A = { CFrame.new(50, 60, 70) * CFrame.Angles(0.5, 0, 0) } } } }, at = 0, weight = 0.5 } }, "A")
end
-- Joints to parts of one name, from different parents.
for _, only in { "both", "first", "second", "under neither", "swapped" } do
	J(`twins {only}`, function()
		local an, joints, m = rig()
		local twin = joints.C.Part1 twin.Name = "A"
		local clip = curves({ A = { pos = { X = { { 0, 1 } } } } })
		local base = clip:FindFirstChild("Base")
		local other = Instance.new("Folder") other.Name = "A" channel("Vector3Curve", "Position", { X = { { 0, 2 } } }, other)
		local a = base:FindFirstChild("A")
		if only == "both" then other.Parent = a:FindFirstChild("B")
		elseif only == "second" then other.Parent = a:FindFirstChild("B") a:FindFirstChild("Position"):Destroy()
		elseif only == "under neither" then a:FindFirstChild("Position"):Destroy() other.Parent = clip
		elseif only == "swapped" then a.Name = "Z" local up = Instance.new("Folder") up.Name = "B" up.Parent = base other.Parent = up local more = Instance.new("Folder") more.Name = "A" channel("Vector3Curve", "Position", { X = { { 0, 3 } } }, more) more.Parent = base end
		local t = loadClip(an, clip) task.wait(0.3) t:Play(0, 1, 0) task.wait(0.2)
		local s = string.format("%.2f %.2f %.2f", joints.A.Transform.X, joints.B.Transform.X, joints.C.Transform.X)
		m:Destroy()
		return s
	end)
end
-- Lengths, from curves that pose joints and others.
local function odd(name, build) J(`length {name}`, function()
	local an, _, m = rig()
	local clip = curves({ A = { pos = { X = line } } }) build(clip)
	local t = loadClip(an, clip) task.wait(0.4)
	local n = t.Length m:Destroy()
	return string.format("%.3f", n)
end) end
odd("plain", function() end)
odd("float under the clip", function(c) channel("FloatCurve", "Loose", { { 0, 0 }, { 2, 1 } }, c) end)
odd("float in a folder", function(c) channel("FloatCurve", "Smile", { { 0, 0 }, { 2, 1 } }, c.Base) end)
odd("vector under the clip", function(c) channel("Vector3Curve", "Position", { X = { { 0, 0 }, { 2, 1 } } }, c) end)
odd("rotation under the clip", function(c) channel("RotationCurve", "Rotation", { { 0, z }, { 2, z } }, c) end)
odd("marker under the clip", function(c) local k = Instance.new("MarkerCurve") k.Name = "Hit" k:InsertMarkerAtTime(3, "x") k.Parent = c end)
odd("marker in a folder", function(c) local k = Instance.new("MarkerCurve") k.Name = "Hit" k:InsertMarkerAtTime(3, "x") k.Parent = c.Base end)
odd("late first key", function(c) channel("FloatCurve", "Smile", { { 1.5, 0 }, { 2, 1 } }, c.Base) end)
-- Random clips, some mixed with others.
local MODES, ORDERS = { I.Constant, I.Linear, I.Cubic }, Enum.RotationOrder:GetEnumItems()
local ALL = { "Core", "Idle", "Movement", "Action", "Action2" }
local function keysOf(value, flat)
	local n, t, out = seed:NextInteger(1, 4), if seed:NextNumber() < 0.6 then 0 else num(0.05, 0.5), {}
	for i = 1, n do
		local mode = if flat then I.Linear else MODES[seed:NextInteger(1, 3)]
		local k = { t, value(), mode }
		if mode == I.Cubic and seed:NextNumber() < 0.7 then k[4], k[5] = num(-3, 3), num(-3, 3) end
		table.insert(out, k) t += num(0.1, 0.7)
	end
	return out
end
local function some(value) local v = {} for _, a in { "X", "Y", "Z" } do if seed:NextNumber() < 0.85 then v[a] = keysOf(value) end end return v end
local function randomPart()
	local v = {}
	if seed:NextNumber() < 0.8 then v.pos = some(function() return num(-2, 2) end) end
	local r = seed:NextNumber()
	if r < 0.45 then v.rot = keysOf(turn) elseif r < 0.85 then v.euler = some(function() return num(-3, 3) end) v.euler.order = ORDERS[seed:NextInteger(1, #ORDERS)] end
	return v
end
-- From 161 on they were recorded after the rules were set.
for i = 1, 400 do
	if i == 161 then seed = Random.new(5150) end
	local tracks = {}
	for n = 1, if i <= 80 or i > 340 then 1 else seed:NextInteger(2, 3) do
		local t = { at = num(0, 1.5), weight = if i <= 80 or i > 340 then 1 else seed:NextInteger(1, 15) / 10 }
		if n > 1 and seed:NextNumber() < 0.5 then
			t.keys, t.priority = { { 0, { A = { turn() + seed:NextUnitVector() }, B = { turn() } } } }, ALL[seed:NextInteger(1, 5)]
		else
			local parts = {} for _, name in names do if seed:NextNumber() < 0.75 then parts[name] = randomPart() end end
			t.clip = curves(parts, seed:NextNumber() < 0.5, ALL[seed:NextInteger(1, 5)])
			-- A track past its end would be fading out.
			if not t.clip.Loop and t.at > t.clip.Length then t.at = t.clip.Length * (0.3 + t.at / 3) end
		end
		tracks[n] = t
	end
	hold(`random {i}`, tracks, nil, true)
end
for i, job in jobs do
	left += 1
	task.spawn(function() T(job[1], job[2]) left -= 1 end)
	if i % 60 == 0 then task.wait(0.7) end
end
while left > 0 do task.wait() end
table.sort(out)
