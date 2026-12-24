-- How poses ease between keyframes, find their joints, and mix with other tracks'.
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
local function J(name, fn) table.insert(jobs, { name, fn }) end
-- Sets tracks at their times and reads the joints.
local function hold(name, tracks, only)
	J(name, function()
		local an, joints, m = rig()
		local on = {}
		for i, t in tracks do on[i] = load(an, t.keys, t.priority, t.loop) end
		task.wait(0.3)
		for i, t in tracks do on[i]:Play(0, t.weight or 1, 0) on[i].TimePosition = t.at end
		task.wait(0.2)
		local s = {}
		for _, n in names do if not only or only == n then table.insert(s, show(joints[n].Transform)) end end
		for _, t in on do t:Stop(0) end
		m:Destroy()
		return table.concat(s, " / ")
	end)
end
local function turn() return CFrame.fromAxisAngle(seed:NextUnitVector(), seed:NextNumber(0.2, 3)) + seed:NextUnitVector() * seed:NextNumber(0, 3) end

local a, b = CFrame.new(0, 0, 0), CFrame.new(100, 0, 0) * CFrame.Angles(0, 0, 1)
for _, style in { "Linear", "Constant", "Elastic", "Cubic", "Bounce", "CubicV2" } do for _, dir in { "In", "Out", "InOut" } do
	for _, t in { 0.05, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 0.95 } do
		hold(`ease {style} {dir} {t}`, { { keys = { { 0, { A = { a, 1, style, dir } } }, { 1, { A = { b, 1 } } } }, at = t } }, "A")
	end
end end
for i = 1, 20 do
	local p, q = turn(), turn()
	hold(`turn {i}`, { { keys = { { 0, { A = { p } } }, { 2, { A = { q } } } }, at = seed:NextNumber(0.1, 1.9) } }, "A")
end
-- Pose weights, and poses a keyframe leaves out.
for i, c in { { 1, 1 }, { 0, 1 }, { 1, 0 }, { 0, 0 }, { 0.5, 0.5 }, { 0.2, 0.8 }, { 1, 0.5 }, { 2, 1 }, { 0.5, 1 } } do
	for _, t in { 0.25, 0.75 } do
		hold(`weights {c[1]} {c[2]} at {t}`, { { keys = { { 0, { A = { CFrame.new(10, 0, 0), c[1] } } }, { 1, { A = { CFrame.new(20, 0, 0), c[2] } } } }, at = t } }, "A")
		hold(`weights {c[1]} {c[2]} at {t} over another`, { { keys = { { 0, { A = { CFrame.new(10, 0, 0), c[1] } } }, { 1, { A = { CFrame.new(20, 0, 0), c[2] } } } }, at = t }, { keys = { { 0, { A = { CFrame.new(100, 0, 0) } } }, { 1, { A = { CFrame.new(100, 0, 0) } } } }, at = 0.5, priority = "Idle" } }, "A")
	end
end
for _, loop in { false, true } do for _, t in { 0.1, 0.4, 0.6, 0.9, 1.4, 1.6, 1.9 } do
	local w, x, y = { CFrame.new(10, 0, 0) }, { CFrame.new(20, 0, 0) }, { CFrame.new(40, 0, 0) }
	hold(`gap in the middle {t} {loop}`, { { keys = { { 0, { gaps = true, A = w } }, { 1, { gaps = true, B = x } }, { 2, { gaps = true, A = y } } }, at = t, loop = loop } })
	hold(`gap at the start {t} {loop}`, { { keys = { { 0, { gaps = true, B = w } }, { 1, { gaps = true, A = x } }, { 2, { gaps = true, A = y } } }, at = t, loop = loop } })
	hold(`gap at the end {t} {loop}`, { { keys = { { 0, { gaps = true, A = w } }, { 1, { gaps = true, A = x } }, { 2, { gaps = true, B = y } } }, at = t, loop = loop } })
	hold(`late start {t} {loop}`, { { keys = { { 0.5, { A = w } }, { 1.5, { A = x } }, { 2, { B = y } } }, at = t, loop = loop } })
end end
hold("flat poses", { { keys = { { 0, { flat = true, A = { CFrame.new(1, 0, 0) }, B = { CFrame.new(2, 0, 0) }, C = { CFrame.new(3, 0, 0) } } }, { 1, { flat = true, A = { CFrame.new(1, 0, 0) }, B = { CFrame.new(2, 0, 0) }, C = { CFrame.new(3, 0, 0) } } } }, at = 0.5 } })
-- Tracks that mix.
local PRI = { "Core", "Idle", "Movement", "Action", "Action2", "Action4" }
local function still(cf, w) return { { 0, { A = { cf, w } } }, { 1, { A = { cf, w } } } } end
for i = 1, 60 do
	local tracks = {}
	for n = 1, if i <= 20 then 2 else seed:NextInteger(2, 4) do
		local weight = seed:NextInteger(1, 12) / 10
		tracks[n] = { keys = still(turn(), if i > 40 then seed:NextInteger(0, 4) / 4 else 1), at = 0.5, weight = weight, priority = if i <= 10 then "Action" else PRI[seed:NextInteger(1, 6)] }
	end
	hold(`mix {i}`, tracks, "A")
end
do
local STYLES, DIRS = { "Linear", "Linear", "Constant", "Elastic", "Cubic", "Bounce", "CubicV2" }, { "In", "Out", "InOut" }
local function pose() return { turn(), seed:NextInteger(0, 5) / 4, STYLES[seed:NextInteger(1, 7)], DIRS[seed:NextInteger(1, 3)] } end
local ALL = { "Core", "Idle", "Movement", "Action", "Action2", "Action3", "Action4" }
for i = 1, 320 do
	-- The last 200 were recorded after the rules were set.
	if i == 1 or i == 121 then seed = Random.new(if i == 1 then 4242 else 90210) end
	local regular = i > 120 and seed:NextNumber() < 0.3
	local tracks = {}
	for n = 1, seed:NextInteger(1, 4) do
		local keys, at = {}, seed:NextInteger(0, 3) / 4
		for k = 1, seed:NextInteger(1, 4) do
			local poses = {}
			for _, name in names do if regular or seed:NextNumber() < 0.7 then poses[name] = if regular then { turn() } else pose() end end
			keys[k] = { at, poses } at += seed:NextInteger(1, 8) / 8
		end
		tracks[n] = { keys = keys, at = seed:NextNumber(0, math.max(keys[#keys][1] - 0.02, 0)), weight = seed:NextInteger(0, 15) / 10, priority = ALL[seed:NextInteger(1, 7)], loop = true }
	end
	hold(`random {i}`, tracks)
end
-- How poses find their joints. `tree` is { name, cframe, children… }.
local function nest(name, tree, change)
	J(`nest {name}`, function()
		local an, joints, m = rig()
		if change then change(m, joints) end
		local k = Instance.new("KeyframeSequence") k.Loop = true
		for t = 0, 1 do
			local key = Instance.new("Keyframe") key.Time = t key.Parent = k
			local function grow(b, up) local p = Instance.new("Pose") p.Name = b[1] p.CFrame = CFrame.new(b[2], 0, 0) p.Parent = up for i = 3, #b do grow(b[i], p) end end
			for _, b in tree do grow(b, key) end
		end
		local a = Instance.new("Animation") a.AnimationId = KP:RegisterKeyframeSequence(k)
		local t = an:LoadAnimation(a) task.wait(0.3) t:Play(0, 1, 0) t.TimePosition = 0.5 task.wait(0.2)
		local s = {}
		for _, d in m:GetDescendants() do if d:IsA("Motor6D") or d:IsA("Bone") or d:IsA("AnimationConstraint") then table.insert(s, `{d.Name} {string.format("%.2f", d.Transform.X)}`) end end
		table.sort(s) m:Destroy()
		return table.concat(s, " / ")
	end)
end
nest("as the rig", { { "Base", 0, { "A", 1, { "B", 2, { "C", 3 } } } } })
nest("root with a frame", { { "Base", 7, { "A", 1, { "B", 2, { "C", 3 } } } } })
nest("another root", { { "Other", 0, { "A", 1, { "B", 2, { "C", 3 } } } } })
nest("from A", { { "A", 1, { "B", 2, { "C", 3 } } } })
nest("from B", { { "B", 2, { "C", 3 } } })
nest("A left out", { { "Base", 0, { "B", 2, { "C", 3 } } } })
nest("A named wrong", { { "Base", 0, { "Z", 1, { "B", 2, { "C", 3 } } } } })
nest("side by side", { { "Base", 0, { "A", 1 }, { "B", 2 }, { "C", 3 } } })
nest("two trees", { { "Base", 0, { "A", 1 } }, { "A", 0, { "B", 2 } }, { "B", 0, { "C", 3 } } })
nest("turned around", { { "C", 0, { "B", 1, { "A", 2, { "Base", 3 } } } } })
nest("twice", { { "Base", 0, { "A", 1 }, { "A", 5 } } })
nest("under an extra", { { "Extra", 0, { "Base", 4, { "A", 1, { "B", 2 } } } } })
nest("a joint the other way", { { "Base", 0, { "A", 1, { "B", 2, { "C", 3 } } } } }, function(m, j) j.B.Part0, j.B.Part1 = j.B.Part1, j.B.Part0 end)
nest("a joint gone", { { "Base", 0, { "A", 1, { "B", 2, { "C", 3 } } } } }, function(m, j) j.A:Destroy() end)
nest("a joint off", { { "Base", 0, { "A", 1, { "B", 2, { "C", 3 } } } } }, function(m, j) j.B.Enabled = false end)
nest("a weld", { { "Base", 0, { "A", 1, { "B", 2, { "C", 3 } } } } }, function(m, j) local w = Instance.new("Weld") w.Part0, w.Part1, w.C0, w.Parent = j.B.Part0, j.B.Part1, j.B.C0, j.B.Parent j.B:Destroy() end)
nest("no PrimaryPart", { { "Base", 0, { "A", 1, { "B", 2, { "C", 3 } } } } }, function(m) m.PrimaryPart = nil end)
nest("same names", { { "Base", 0, { "A", 1, { "A", 2, { "C", 3 } } } } }, function(m, j) j.B.Part1.Name = "A" end)
local function bones(m)
	local x = Instance.new("Bone") x.Name = "X" x.Position = Vector3.new(0, 1, 0) x.Parent = m.Base
	local y = Instance.new("Bone") y.Name = "Y" y.Position = Vector3.new(0, 1, 0) y.Parent = x
end
nest("bones", { { "Base", 0, { "X", 1, { "Y", 2 } }, { "A", 3 } } }, bones)
nest("bones alone", { { "X", 1, { "Y", 2 } } }, bones)
nest("bones side by side", { { "Base", 0, { "X", 1 }, { "Y", 2 } } }, bones)
nest("bones under another part", { { "Base", 0, { "A", 3, { "X", 1, { "Y", 2 } } } } }, bones)
local function constrained(m, j)
	local a, b = Instance.new("Attachment"), Instance.new("Attachment") a.Position = Vector3.new(5, 0, 0) a.Parent, b.Parent = j.B.Part0, j.B.Part1
	local c = Instance.new("AnimationConstraint") c.Name = "K" c.Attachment0, c.Attachment1 = a, b c.Parent = j.B.Part1 j.B:Destroy()
end
nest("a constraint", { { "Base", 0, { "A", 1, { "B", 2, { "C", 3 } } } } }, constrained)
nest("a constraint alone", { { "Base", 0, { "B", 2, { "C", 3 } } } }, constrained)
for _, w in { -1, -0.5, 0.001, 0.01, 5 } do
	hold(`track weight {w}`, { { keys = { { 0, { A = { CFrame.new(8, 0, 0) } } } }, at = 0, weight = w, loop = true }, { keys = { { 0, { A = { CFrame.new(0, 8, 0) } } } }, at = 0, priority = "Idle", loop = true } }, "A")
	hold(`pose weight {w}`, { { keys = { { 0, { A = { CFrame.new(8, 0, 0), w } } } }, at = 0, loop = true }, { keys = { { 0, { A = { CFrame.new(0, 8, 0) } } } }, at = 0, priority = "Idle", loop = true } }, "A")
end
end
do
	seed = Random.new(7)
local p, q, r = turn(), turn(), turn()
local I = CFrame.identity
local function V(name, keys, loop, at, weight, more) local tr = { { keys = keys, at = at or 0.3, loop = loop, weight = weight } } for _, m in more or {} do table.insert(tr, m) end hold("way " .. name, tr, "A") end
for _, loop in { false, true } do
	V(`plain {loop}`, { { 0, { A = { p } } }, { 1, { A = { q } } } }, loop)
	V(`weights {loop}`, { { 0, { A = { p, 0.5 } } }, { 1, { A = { q, 0.75 } } } }, loop)
	V(`first weight {loop}`, { { 0, { A = { p, 0.5 } } }, { 1, { A = { q } } } }, loop)
	V(`late {loop}`, { { 0.25, { A = { p } } }, { 1.25, { A = { q } } } }, loop, 0.55)
	V(`three keys {loop}`, { { 0, { A = { p } } }, { 1, { A = { q } } }, { 2, { A = { r } } } }, loop)
	V(`three keys, second span {loop}`, { { 0, { A = { r } } }, { 1, { A = { p } } }, { 2, { A = { q } } } }, loop, 1.3)
	V(`cubic {loop}`, { { 0, { A = { p, 1, "CubicV2", "InOut" } } }, { 1, { A = { q } } } }, loop)
	V(`cubic last {loop}`, { { 0, { A = { p } } }, { 1, { A = { q, 1, "CubicV2", "InOut" } } } }, loop)
	V(`cubic later {loop}`, { { 0, { A = { p } } }, { 1, { A = { q, 1, "CubicV2", "InOut" } } }, { 2, { A = { r } } } }, loop)
	V(`cubic before {loop}`, { { 0, { A = { r, 1, "CubicV2", "InOut" } } }, { 1, { A = { p } } }, { 2, { A = { q } } } }, loop, 1.3)
	V(`constant later {loop}`, { { 0, { A = { p } } }, { 1, { A = { q, 1, "Constant", "Out" } } }, { 2, { A = { r } } } }, loop)
	V(`cubic on B {loop}`, { { 0, { A = { p }, B = { I, 1, "CubicV2", "InOut" } } }, { 1, { A = { q }, B = { I } } } }, loop)
	V(`linear out {loop}`, { { 0, { A = { p, 1, "Linear", "Out" } } }, { 1, { A = { q } } } }, loop)
	V(`linear on B {loop}`, { { 0, { A = { p }, B = { I } } }, { 1, { A = { q }, B = { I } } } }, loop)
	V(`left out between {loop}`, { { 0, { A = { p } } }, { 0.5, { B = { I } } }, { 1, { A = { q } } } }, loop)
	V(`left out after {loop}`, { { 0, { A = { p } } }, { 1, { A = { q } } }, { 2, { B = { I } } } }, loop)
	V(`gone between {loop}`, { { 0, { gaps = true, A = { p } } }, { 0.5, { gaps = true } }, { 1, { gaps = true, A = { q } } } }, loop)
	V(`track half {loop}`, { { 0, { A = { p } } }, { 1, { A = { q } } } }, loop, 0.3, 0.5)
	V(`with another {loop}`, { { 0, { A = { p } } }, { 1, { A = { q } } } }, loop, 0.3, 1, { { keys = { { 0, { B = { p } } }, { 1, { B = { q } } } }, at = 0.3, loop = loop } })
end
end
do
local z = CFrame.Angles(0, 0, 2)
local function V(name, times, ats)
	for _, at in ats do
		local keys = {}
		for i, t in times do keys[i] = { t, { A = { CFrame.new(i * 10, 0, 0) * (if i % 2 == 0 then z else CFrame.identity) } } } end
		hold(`spaced {name} at {at}`, { { keys = keys, at = at, loop = true } }, "A")
	end
end
V("0 1 2", { 0, 1, 2 }, { 0.3, 1.3 })
V("0 0.2 1", { 0, 0.2, 1 }, { 0.1, 0.3, 0.6, 0.9 })
V("0 0.9 1 2", { 0, 0.9, 1, 2 }, { 0.3, 0.95, 1.4 })
V("0.25 0.75 1.25", { 0.25, 0.75, 1.25 }, { 0.1, 0.25, 0.3, 0.5, 0.75, 0.9, 1.2 })
V("0.5 1", { 0.5, 1 }, { 0.1, 0.5, 0.6, 0.9 })
V("0.2 0.5 1", { 0.2, 0.5, 1 }, { 0.1, 0.3, 0.6, 0.9 })
for _, off in { 0.0001, 0.0005, 0.001, 0.002, 0.005, 0.01, 0.02, 0.05 } do V(`0 1+{off} 2`, { 0, 1 + off, 2 }, { 0.3, 1.3 }) end
for _, off in { 0.0001, 0.001, 0.01, 0.05 } do V(`{off} 1 2`, { off, 1, 2 }, { 0.3, 1.3 }) end
for _, off in { 0.0001, 0.001, 0.003, 0.01 } do V(`tenths, one off by {off}`, { 0, 0.1, 0.2 + off, 0.3, 0.4 }, { 0.05, 0.17, 0.33 }) end
V("thirtieths", { 0, 0.0333, 0.0667, 0.1, 0.1333 }, { 0.02, 0.05, 0.08, 0.12 })
V("skipping thirtieths", { 0, 1/30, 3/30, 4/30, 8/30 }, { 0.02, 0.05, 0.12, 0.2 })
V("alone", { 0.5 }, { 0, 0.4 })
V("same times", { 0, 1, 1, 2 }, { 0.3, 1.3 })
local function E(name, times)
	local keys = {}
	for i, t in times do keys[i] = { t, { A = { CFrame.new(i * 10, 0, 0) * (if i % 2 == 0 then z else CFrame.identity) } } } end
	local n = #times
	local at = times[1] + (times[2] - times[1]) * 0.23
	J("even " .. name, function()
		local an, joints, m = rig()
		local t = load(an, keys, "Action", true) task.wait(0.3) t:Play(0, 1, 0) t.TimePosition = at task.wait(0.2)
		local _, _, r = joints.A.Transform:ToEulerAnglesXYZ() m:Destroy()
		return if math.abs(r - 0.46) < 0.003 then "vectors" elseif math.abs(joints.A.Transform.X - 10 - at / times[n] * (n - 1) * 10) < 0.01 then "even" else "?"
	end)
end
local STEPS = { 0.05, 0.08, 0.09, 0.11, 0.12, 0.15, 0.2, 0.3 }
for _, x in STEPS do
	E(`A middle {x}`, { 0, 1 + x, 2 }) E(`B middle {-x}`, { 0, 1 - x, 2 })
	E(`C tenths {x}`, { 0, 0.1 + x / 10, 0.2 }) E(`D tens {x}`, { 0, 10 + x * 10, 20 })
	E(`E last longer {x}`, { 0, 1, 2, 3, 4 + x }) E(`F last shorter {x}`, { 0, 1, 2, 3, 4 - x })
	E(`G first longer {x}`, { 0, 1 + x, 2 + x, 3 + x, 4 + x }) E(`H first shorter {x}`, { 0, 1 - x, 2 - x, 3 - x, 4 - x })
	E(`I one of five {x}`, { 0, 1, 2 + x, 3, 4 }) E(`J late {x}`, { 3, 4 + x, 5 })
	E(`K drifting {x}`, { 0, 1, 2 + x, 3 + 3 * x, 4 + 6 * x })
end
end
for i, job in jobs do
	left += 1
	task.spawn(function() T(job[1], job[2]) left -= 1 end)
	if i % 60 == 0 then task.wait(0.7) end
end
while left > 0 do task.wait() end
table.sort(out)
