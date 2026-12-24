-- What CurveAnimations may hold, their markers and what they become as KeyframeSequences, and RotationCurve tangents.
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
local line = { { 0, 0 }, { 1, 10 } }
local function curve(class, name, parent) local c = Instance.new(class) c.Name = name c.Parent = parent return c end
local function clipWith(build) local c = curves({ A = { pos = { X = line } } }) c.Name = "Clip" build(c) return c end
local function try(name, build)
	J("loads " .. name, function()
		local an, _, m = rig()
		local ok, t = pcall(function() return loadClip(an, clipWith(build)) end)
		m:Destroy()
		return if ok then "a track" else t
	end)
end
try("plain", function() end)
for _, class in { "Configuration", "StringValue", "Pose", "Model", "Folder", "FloatCurve", "Vector3Curve", "EulerRotationCurve", "RotationCurve", "MarkerCurve", "Keyframe", "KeyframeMarker" } do
	try(class .. " under the clip", function(c) curve(class, "Odd", c) end)
	try(class .. " under a folder", function(c) curve(class, "Odd", c.Base) end)
	try(class .. " under a joint", function(c) curve(class, "Odd", c.Base.A) end)
	try(class .. " under Position", function(c) curve(class, "Odd", c.Base.A.Position) end)
	try(class .. " under X", function(c) curve(class, "Odd", c.Base.A.Position:FindFirstChild("X")) end)
	try(class .. " as Position", function(c) curve(class, "Position", c.Base.A.B) end)
	try(class .. " as Rotation", function(c) curve(class, "Rotation", c.Base.A.B) end)
	try(class .. " as a second Position", function(c) curve(class, "Position", c.Base.A) end)
end
try("FloatCurve X twice", function(c) curve("FloatCurve", "X", c.Base.A.Position) end)
try("two joints of one name", function(c) curve("Folder", "A", c.Base) end)
try("two odd ones", function(c) curve("Pose", "Odd", c.Base) curve("Model", "Odder", c.Base.A) end)
try("two odd ones swapped", function(c) curve("Model", "Odder", c.Base.A) curve("Pose", "Odd", c.Base) end)
-- When markers fire.
local function mark(name, build, loop)
	J("markers " .. name, function()
		local an, _, m = rig()
		local clip = clipWith(build) clip.Loop = loop == true
		local t = loadClip(an, clip) task.wait(0.4)
		local heard = {}
		for _, n in { "Hit", "Hop" } do t:GetMarkerReachedSignal(n):Connect(function(v) table.insert(heard, n .. "=" .. tostring(v)) end) end
		t.KeyframeReached:Connect(function(n) table.insert(heard, "keyframe " .. n) end)
		t.Stopped:Connect(function() table.insert(heard, "stopped") end)
		t:Play(0) task.wait(1.4) t:Stop(0) m:Destroy()
		return string.format("%.3f", t.Length), table.concat(heard, " ")
	end)
end
local function hit(parent, name, list) local k = curve("MarkerCurve", name, parent) for _, x in list do k:InsertMarkerAtTime(x[1], x[2]) end end
mark("none", function() end)
mark("under the clip", function(c) hit(c, "Hit", { { 0.5, "a" } }) end)
mark("in a folder", function(c) hit(c.Base, "Hit", { { 0.5, "a" } }) end)
mark("in a joint", function(c) hit(c.Base.A, "Hit", { { 0.5, "a" } }) end)
mark("under Position", function(c) hit(c.Base.A:FindFirstChild("Position"), "Hit", { { 0.5, "a" } }) end)
mark("several", function(c) hit(c.Base, "Hit", { { 0, "a" }, { 0.4, "b" }, { 1, "c" } }) hit(c.Base, "Hop", { { 0.2, "d" }, { 0.4, "e" } }) end)
mark("under the clip, late", function(c) hit(c, "Hit", { { 0.5, "a" }, { 1.2, "b" } }) end)
mark("in a folder, late", function(c) hit(c.Base, "Hit", { { 1.2, "b" } }) end)
mark("no value", function(c) hit(c.Base, "Hit", { { 0.5, "" } }) end)
mark("looped", function(c) hit(c.Base, "Hit", { { 0.5, "a" } }) end, true)
local function seqOf(name, build)
	J("sequence " .. name, function()
		local clip = clipWith(build) clip.Loop = false clip.Priority = Enum.AnimationPriority.Movement
		local q = KP:GetKeyframeSequenceAsync(ACP:RegisterAnimationClip(clip))
		local s = { q.ClassName, q.Name, tostring(q.Loop), tostring(q.Priority), #q:GetChildren() }
		for n, k in q:GetKeyframes() do
			if n > 3 and n < #q:GetKeyframes() - 1 then continue end
			local t = { string.format("%s@%.4f", k.Name, k.Time) }
			for _, d in k:GetDescendants() do
				table.insert(t, d.ClassName .. ":" .. d.Parent.Name .. "." .. d.Name .. (if d:IsA("Pose") then string.format("(%s %.2f %s %s)", tostring(d.Weight), d.CFrame.X, d.EasingStyle.Name, d.EasingDirection.Name) elseif d:IsA("KeyframeMarker") then "=" .. d.Value else ""))
			end
			table.insert(s, table.concat(t, " "))
		end
		return table.concat(s, "; ")
	end)
end
seqOf("plain", function() end)
seqOf("with markers", function(c) hit(c.Base, "Hit", { { 0, "a" }, { 0.02, "b" }, { 0.0333, "c" }, { 1, "d" } }) hit(c, "Hop", { { 0.99, "e" } }) end)
seqOf("odd length", function(c) curves({ A = { pos = { X = { { 0, 0 }, { 1.01, 1 } } } } }).Base.A:FindFirstChild("Position").Parent = c.Base.A.B end)
seqOf("a joint with no curves", function(c) c.Base.A:FindFirstChild("Position"):Destroy() end)
seqOf("a float", function(c) channel("FloatCurve", "Smile", { { 0, 0 }, { 1, 1 } }, c.Base) end)
J("times", function()
	local an, _, m = rig()
	local t = loadClip(an, clipWith(function() end)) task.wait(0.4)
	local s = {}
	for _, n in { "End", "Keyframe", "Start", "" } do local ok, v = pcall(t.GetTimeOfKeyframe, t, n) table.insert(s, n .. ":" .. tostring(v)) end
	m:Destroy()
	return table.concat(s, " ")
end)
J("registers active", function() return (select(2, pcall(function() return ACP:RegisterActiveAnimationClip(clipWith(function() end)) end))) end)
do
	local I = Enum.KeyInterpolationMode
	local function A(x) return CFrame.Angles(0, 0, x) end
	local function R(name, keys, ats)
		T("curve " .. name, function()
			local c = Instance.new("RotationCurve")
			for _, k in keys do
				local key = RotationCurveKey.new(k[1], k[2], k[3] or I.Cubic)
				if k[4] then key.LeftTangent = k[4] end
				if k[5] then key.RightTangent = k[5] end
				c:InsertKey(key)
			end
			local s = {}
			for _, at in ats do
				local axis, angle = c:GetValueAtTime(at):ToAxisAngle()
				table.insert(s, string.format("%.4f", angle * (if axis.Z < 0 then -1 else 1)))
			end
			for _, k in c:GetKeys() do table.insert(s, tostring(k.LeftTangent) .. "," .. tostring(k.RightTangent)) end
			return table.concat(s, " ")
		end)
	end
	local at = { 0.1, 0.25, 0.5, 0.75, 0.9 }
	R("none", { { 0, A(0) }, { 1, A(2) } }, at)
	for _, v in { -3, -1, 0, 0.5, 1, 2, 3, 100 } do
		R(`right {v}`, { { 0, A(0), nil, nil, v }, { 1, A(2) } }, at)
		R(`left {v}`, { { 0, A(0) }, { 1, A(2), nil, v } }, at)
		R(`both {v}`, { { 0, A(0), nil, nil, v }, { 1, A(2), nil, v } }, at)
		R(`unused {v}`, { { 0, A(0), nil, v }, { 1, A(2), nil, nil, v } }, at)
		R(`into linear {v}`, { { 0, A(0), nil, nil, v }, { 1, A(2), I.Linear, v } }, at)
	end
	local at2 = { 0.2, 0.5, 1, 1.5, 1.8 }
	R("none, two seconds", { { 0, A(0) }, { 2, A(2) } }, at2)
	R("right 1, two seconds", { { 0, A(0), nil, nil, 1 }, { 2, A(2) } }, at2)
	R("left 1, two seconds", { { 0, A(0) }, { 2, A(2), nil, 1 } }, at2)
	R("right 1, half turn", { { 0, A(0), nil, nil, 1 }, { 1, A(1) } }, at)
	R("small right 1", { { 0, A(0), nil, nil, 1 }, { 1, A(0.1) } }, at)
	local at3 = { 0.25, 0.5, 0.75, 1.25, 1.5, 1.75, 2.25, 2.5, 2.75 }
	R("three even", { { 0, A(0) }, { 1, A(1) }, { 2, A(2) } }, at3)
	R("four bent", { { 0, A(0) }, { 1, A(1) }, { 2, A(1.2) }, { 3, A(3) } }, at3)
	R("four back", { { 0, A(0) }, { 1, A(1) }, { 2, A(-1) }, { 3, A(1) } }, at3)
	R("four uneven", { { 0, A(0) }, { 0.5, A(1) }, { 2, A(1.2) }, { 3, A(3) } }, at3)
	R("middle tangents", { { 0, A(0) }, { 1, A(1), nil, 1, 1 }, { 2, A(1.2), nil, 1, 1 }, { 3, A(3) } }, at3)
	R("after linear", { { 0, A(0), I.Linear }, { 1, A(1) }, { 2, A(1.2), I.Linear }, { 3, A(3) } }, at3)
	R("after constant", { { 0, A(0), I.Constant }, { 1, A(1) }, { 2, A(1.2), I.Constant }, { 3, A(3) } }, at3)
end
for i, job in jobs do
	left += 1
	task.spawn(function() T(job[1], job[2]) left -= 1 end)
	if i % 60 == 0 then task.wait(0.7) end
end
while left > 0 do task.wait() end
table.sort(out)
