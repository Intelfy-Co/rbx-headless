-- What animation tracks report as they play, in order, and where they are at times that
-- lie well between two reports.
local jobs, slot = {}, 0
local function J(name, fn) table.insert(jobs, { name, function() slot += 1 local s = {} fn(s, Vector3.new(slot * 20, 700, 300)) return table.concat(s, " ") end }) end
local function f(v) return (string.format("%.2f", v):gsub("^%-(0%.?0*)$", "%1")) end
local function part(at, props) local p = Instance.new("Part") p.Size = Vector3.one * 2 p.Position = at p.Anchored = true for k, v in props or {} do (p :: any)[k] = v end p.Parent = workspace return p end
-- Animation tracks
local KP = game:GetService("KeyframeSequenceProvider")
local function sequence(loop, priority, length, turn, markers, first)
	local k = Instance.new("KeyframeSequence") k.Loop = loop k.Priority = Enum.AnimationPriority[priority]
	for i = 0, 2 do
		local key = Instance.new("Keyframe") key.Time = length * i / 2 key.Name = "K" .. i
		local a = Instance.new("Pose") a.Name = "Base" a.Weight = 0 a.Parent = key
		local b = Instance.new("Pose") b.Name = "Arm" b.CFrame = CFrame.new(turn * i, 0, 0) b.Weight = 1 b.EasingStyle = Enum.PoseEasingStyle.Linear b.Parent = a
		if markers and (i > 0 or first) then local m = Instance.new("KeyframeMarker") m.Name = "Mark" m.Value = "v" .. i m.Parent = key end
		key.Parent = k
	end
	local an = Instance.new("Animation") an.AnimationId = KP:RegisterKeyframeSequence(k) return an
end
local function rig(at)
	local m = Instance.new("Model") local a, b = part(at, { Name = "Base" }), part(at + Vector3.new(3, 0, 0), { Name = "Arm", Anchored = false })
	a.Parent, b.Parent = m, m local j = Instance.new("Motor6D") j.Name = "J" j.Part0, j.Part1, j.C0 = a, b, CFrame.new(3, 0, 0) j.Parent = a m.PrimaryPart = a
	local c = Instance.new("AnimationController") local an = Instance.new("Animator") an.Parent = c c.Parent = m m.Parent = workspace
	return an, j
end

local function A(name, fn, loop, length, markers, first)
	J(name, function(s, at)
		local an, j = rig(at) local t = an:LoadAnimation(sequence(loop or false, "Action", length or 0.4, 1, markers ~= false, first))
		task.wait(0.5)
		t.Stopped:Connect(function() table.insert(s, "stopped") end) t.Ended:Connect(function() table.insert(s, "ended") end) t.DidLoop:Connect(function() table.insert(s, "loop") end)
		t.KeyframeReached:Connect(function(k) table.insert(s, k) end) t:GetMarkerReachedSignal("Mark"):Connect(function(v) table.insert(s, "m" .. v) end)
		local function p(...) for _, v in { ... } do table.insert(s, if type(v) == "number" then f(v) else tostring(v)) end end
		fn(t, p, j, an)
		-- How many turns a loop gets through in the time depends on the frames.
		if loop then for i = #s, 10, -1 do s[i] = nil end end
	end)
end
for _, c in { { 1, 0.39 }, { 1, 0.41 }, { 1, 0.35 }, { 2, 0.39 }, { 2, 0.41 }, { 2, 0.35 }, { 0.5, 0.19 }, { 0.5, 0.21 }, { 3, 0.39 }, { 3, 0.41 }, { 1.3, 0.39 } } do for _, m in { true, false } do
	A(`end {c[1]} {c[2]} {m}`, function(t, p) t:Play(0, 1, c[1]) task.wait(1) p(t.IsPlaying, t.TimePosition) end, false, c[2], m)
end end
A("end faded", function(t) t:Play(0.1) task.wait(1) end)
A("end weight 0", function(t) t:Play(0, 0) task.wait(1) end)
A("end fade 0", function(t) t:Play(0) task.wait(0.3) t:Stop(0) task.wait(0.3) end)
A("stopped in step", function(t, p) t.KeyframeReached:Connect(function() t:Stop(0) end) t:Play(0) task.wait(0.6) p(t.IsPlaying) end)
A("played in stopped", function(t, p) local n = 0 t.Stopped:Connect(function() n += 1 if n == 1 then t:Play(0) end end) t:Play(0) task.wait(1.15) p(t.IsPlaying) end)
for _, l in { true, false } do
	A(`first marker {l}`, function(t) t:Play(0) task.wait(1.1) end, l, 0.4, true, true)
	A(`back first marker {l}`, function(t) t:Play(0, 1, -1) task.wait(1.1) end, l, 0.4, true, true)
	A(`back {l}`, function(t, p) t:Play(0, 1, -1) p(t.TimePosition) task.wait(0.1) p(t.IsPlaying) task.wait(1) p(t.IsPlaying) end, l)
	A(`back fast {l}`, function(t, p) t:Play(0, 1, -2.3) task.wait(0.8) end, l)
	A(`back from 0.3 {l}`, function(t, p) t:Play(0, 1, -1) t.TimePosition = 0.3 p(t.TimePosition) task.wait(1) end, l)
	A(`turned back {l}`, function(t, p) t:Play(0) task.wait(0.25) t:AdjustSpeed(-1) task.wait(1) end, l)
	A(`turned forward {l}`, function(t, p) t:Play(0, 1, -1) task.wait(0.25) t:AdjustSpeed(1) task.wait(1) end, l)
	A(`paused {l}`, function(t, p, j) t:Play(0, 1, 0) t.TimePosition = 0.3 task.wait(0.2) p(j.Transform.X, t.IsPlaying, t.TimePosition) t:AdjustSpeed(1) task.wait(0.35) end, l)
	for _, to in { 0.05, 0.13, 0.27, 0.33, 0.5, 0.7, 5, -1, -0.15, 0.4, 0.8 } do
		A(`from {to} {l}`, function(t, p) t:Play(0) t.TimePosition = to p(t.TimePosition) task.wait(0.8) end, l)
		A(`seek {to} {l}`, function(t, p) t:Play(0) task.wait(0.1) t.TimePosition = to p(t.TimePosition) task.wait(0.8) end, l)
		A(`back seek {to} {l}`, function(t, p) t:Play(0, 1, -1) task.wait(0.1) t.TimePosition = to p(t.TimePosition) task.wait(0.8) end, l)
	end
	A(`stop fading {l}`, function(t, p) t:Play(0) task.wait(0.1) t:Stop(0.8) for i = 1, 4 do task.wait(0.14) p(t.IsPlaying) end p(t.WeightCurrent < 0.5) task.wait(0.5) end, l)
end
A("fade in", function(t, p) t:Play(0.4) p(t.WeightCurrent, t.WeightTarget) task.wait(0.2) p(t.WeightCurrent) task.wait(0.3) p(t.WeightCurrent) end, true)
A("weight 0.5", function(t, p, j) t:Play(0, 0.5) task.wait(0.15) p(t.WeightCurrent) end, true)
A("adjust weight", function(t, p) t:Play(0) t:AdjustWeight(0.2, 0.4) task.wait(0.15) p(t.WeightCurrent) task.wait(0.4) p(t.WeightCurrent) end, true)
A("play again", function(t, p) t:Play(0) task.wait(0.25) t:Play(0) task.wait(0.1) p(t.TimePosition) task.wait(0.65) end)
A("hold end", function(t, p, j) t:Play(0) task.wait(0.35) t:AdjustSpeed(0) task.wait(0.3) p(t.IsPlaying) end)
A("playing list", function(t, p, j, an) p(#an:GetPlayingAnimationTracks()) t:Play(0) p(#an:GetPlayingAnimationTracks()) task.wait(0.1) t:Stop(0.2) p(#an:GetPlayingAnimationTracks()) task.wait(0.4) p(#an:GetPlayingAnimationTracks()) end, true)
A("destroy", function(t, p) t:Play(0) task.wait(0.1) t:Destroy() p(t.IsPlaying) task.wait(0.2) p(t.IsPlaying) end, true)
A("times", function(t, p) for _, k in { "K1", "Zip", "K2" } do p(pcall(t.GetTimeOfKeyframe, t, k)) end p(t.Length) end)
local function two(name, pa, pb, wa, wb)
	J("blend " .. name, function(s, at)
		local an, j = rig(at) local a, b = an:LoadAnimation(sequence(true, pa, 4000, 4000)), an:LoadAnimation(sequence(true, pb, 4000, 8000))
		a:Play(0, wa, 0) b:Play(0, wb, 0) a.TimePosition = 1 b.TimePosition = 1 task.wait(0.2) table.insert(s, f(j.Transform.X))
	end)
end
two("same", "Action", "Action", 1, 1) two("higher", "Action", "Idle", 1, 1) two("half higher", "Action", "Idle", 0.5, 1) two("low weights", "Action", "Action", 0.2, 0.2) two("uneven", "Action", "Action", 1, 0.5) two("three quarters", "Movement", "Idle", 0.75, 0.5) two("over one", "Action", "Idle", 2, 1) two("core", "Core", "Idle", 1, 1)
table.sort(jobs, function(a, b) return a[1] < b[1] end)
local left = #jobs
for _, j in jobs do task.spawn(function() T(j[1], j[2]) left -= 1 end) end
while left > 0 do task.wait() end
table.sort(out)
