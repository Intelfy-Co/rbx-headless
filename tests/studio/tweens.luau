-- Tweens: their states, events, values and errors.
local TS, RS = game:GetService("TweenService"), game:GetService("RunService")
local L = Enum.EasingStyle.Linear
local jobs = {}
local function J(name, fn) table.insert(jobs, { name, fn }) end
local function num(v, goal, info) local o = Instance.new("NumberValue") o.Value = v o.Parent = workspace local t = goal and TS:Create(o, info or TweenInfo.new(0.2, L), { Value = goal }) return o, t end
local function near(v) return string.format("%.1f", v) end
local function log(t, into) t.Completed:Connect(function(s) table.insert(into, s.Name) end) t:GetPropertyChangedSignal("PlaybackState"):Connect(function() table.insert(into, "=" .. t.PlaybackState.Name) end) end
local function J2(name, fn) J(name, function() local s = {} fn(s) return table.concat(s, " ") end) end
J2("plain", function(s) local o, t = num(0, 10) log(t, s) table.insert(s, t.PlaybackState.Name) t:Play() table.insert(s, t.PlaybackState.Name) task.wait(0.4) table.insert(s, near(o.Value)) table.insert(s, t.PlaybackState.Name) end)
J2("play twice", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.1) t:Play() task.wait(0.4) table.insert(s, near(o.Value)) end)
J2("play again after end", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.4) o.Value = 4 t:Play() task.wait(0.4) table.insert(s, near(o.Value)) end)
J2("pause and play", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.1) t:Pause() local v = o.Value task.wait(0.2) table.insert(s, tostring(o.Value == v)) table.insert(s, t.PlaybackState.Name) t:Play() task.wait(0.05) table.insert(s, tostring(o.Value > v)) task.wait(0.3) table.insert(s, near(o.Value)) end)
J2("cancel", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.1) t:Cancel() local v = o.Value task.wait(0.1) table.insert(s, tostring(v > 0 and o.Value == v)) table.insert(s, t.PlaybackState.Name) end)
J2("cancel then play", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.1) t:Cancel() task.wait(0.05) t:Play() task.wait(0.4) table.insert(s, near(o.Value)) end)
J2("cancel idle", function(s) local o, t = num(0, 10) log(t, s) t:Cancel() task.wait(0.1) table.insert(s, t.PlaybackState.Name) end)
J2("pause idle", function(s) local o, t = num(0, 10) log(t, s) t:Pause() task.wait(0.1) table.insert(s, t.PlaybackState.Name) t:Play() task.wait(0.4) table.insert(s, near(o.Value)) end)
J2("pause twice", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.05) t:Pause() t:Pause() task.wait(0.1) table.insert(s, t.PlaybackState.Name) end)
J2("cancel paused", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.1) t:Pause() task.wait(0.05) t:Cancel() task.wait(0.05) table.insert(s, t.PlaybackState.Name) table.insert(s, tostring(o.Value > 0)) end)
J2("cancel done", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.4) t:Cancel() task.wait(0.1) table.insert(s, t.PlaybackState.Name .. near(o.Value)) end)
J2("pause done", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.4) t:Pause() task.wait(0.1) table.insert(s, t.PlaybackState.Name) end)
J2("two on one property", function(s) local o, t = num(0, 10, TweenInfo.new(0.5, L)) local u = TS:Create(o, TweenInfo.new(0.2, L), { Value = -10 }) log(t, s) u.Completed:Connect(function(x) table.insert(s, "u" .. x.Name) end) t:Play() task.wait(0.2) u:Play() task.wait(0.05) table.insert(s, t.PlaybackState.Name) task.wait(0.6) table.insert(s, near(o.Value)) end)
J2("two on two properties", function(s) local p = Instance.new("Part") p.Anchored = true p.Parent = workspace local t, u = TS:Create(p, TweenInfo.new(0.3, L), { Transparency = 1 }), TS:Create(p, TweenInfo.new(0.2, L), { Reflectance = 1 }) log(t, s) t:Play() task.wait(0.1) u:Play() task.wait(0.4) table.insert(s, p.Transparency .. " " .. p.Reflectance) end)
J2("overlap of properties", function(s) local p = Instance.new("Part") p.Transparency = 0 p.Anchored = true p.Parent = workspace local t, u = TS:Create(p, TweenInfo.new(0.4, L), { Transparency = 1, Reflectance = 1 }), TS:Create(p, TweenInfo.new(0.1, L), { Reflectance = 0.5 }) log(t, s) t:Play() task.wait(0.1) u:Play() task.wait(0.6) table.insert(s, near(p.Transparency) .. " " .. near(p.Reflectance)) end)
J2("same tween twice made", function(s) local o, t = num(0, 10) local u = TS:Create(o, TweenInfo.new(0.2, L), { Value = 10 }) log(t, s) log(u, s) t:Play() u:Play() task.wait(0.4) table.insert(s, near(o.Value)) end)
J2("set during", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.1) o.Value = 100 local v = o.Value task.wait() task.wait() table.insert(s, tostring(o.Value < 12)) task.wait(0.3) table.insert(s, near(o.Value)) end)
J2("destroy during", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.1) o:Destroy() task.wait(0.3) table.insert(s, near(o.Value)) table.insert(s, t.PlaybackState.Name) end)
J2("destroy tween during", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.1) t:Destroy() local v = o.Value task.wait(0.3) table.insert(s, near(o.Value)) table.insert(s, tostring(o.Value == v)) table.insert(s, t.PlaybackState.Name) end)
J2("unparented object", function(s) local o, t = num(0, 10) o.Parent = nil log(t, s) t:Play() task.wait(0.4) table.insert(s, near(o.Value)) end)
J2("object leaves", function(s) local o, t = num(0, 10) log(t, s) t:Play() task.wait(0.1) o.Parent = nil task.wait(0.4) table.insert(s, near(o.Value)) end)
J2("delay", function(s) local o, t = num(0, 10, TweenInfo.new(0.2, L, Enum.EasingDirection.Out, 0, false, 0.3)) log(t, s) t:Play() table.insert(s, t.PlaybackState.Name) task.wait(0.15) table.insert(s, t.PlaybackState.Name .. o.Value) o.Value = 5 task.wait(0.2) table.insert(s, tostring(o.Value >= 5)) task.wait(0.4) table.insert(s, near(o.Value)) end)
J2("pause in delay", function(s) local o, t = num(0, 10, TweenInfo.new(0.2, L, Enum.EasingDirection.Out, 0, false, 0.4)) log(t, s) t:Play() task.wait(0.1) t:Pause() task.wait(0.6) table.insert(s, t.PlaybackState.Name) t:Play() task.wait(0.05) table.insert(s, t.PlaybackState.Name .. near(o.Value)) task.wait(0.8) table.insert(s, near(o.Value)) end)
J2("cancel in delay", function(s) local o, t = num(0, 10, TweenInfo.new(0.2, L, Enum.EasingDirection.Out, 0, false, 0.2)) log(t, s) t:Play() task.wait(0.1) t:Cancel() task.wait(0.4) table.insert(s, near(o.Value)) end)
J2("repeat 2", function(s) local o, t = num(0, 10, TweenInfo.new(0.1, L, Enum.EasingDirection.Out, 2)) log(t, s) local drops, last = 0, 0 local c = o.Changed:Connect(function(v) if v < last then drops += 1 end last = v end) t:Play() task.wait(0.5) table.insert(s, drops .. " " .. near(o.Value)) end)
J2("reverse", function(s) local o, t = num(0, 10, TweenInfo.new(0.1, L, Enum.EasingDirection.Out, 0, true)) log(t, s) t:Play() task.wait(0.4) table.insert(s, near(o.Value)) end)
J2("reverse repeat delay", function(s) local o, t = num(0, 10, TweenInfo.new(0.1, L, Enum.EasingDirection.Out, 1, true, 0.1)) log(t, s) t:Play() local at = os.clock() t.Completed:Wait() table.insert(s, near(os.clock() - at)) table.insert(s, near(o.Value)) end)
J2("repeat delay", function(s) local o, t = num(0, 10, TweenInfo.new(0.1, L, Enum.EasingDirection.Out, 2, false, 0.1)) log(t, s) t:Play() local at = os.clock() t.Completed:Wait() local took = os.clock() - at table.insert(s, tostring(took > 0.55 and took < 0.75)) end)
J2("forever", function(s) local o, t = num(0, 10, TweenInfo.new(0.05, L, Enum.EasingDirection.Out, -1)) log(t, s) t:Play() task.wait(0.4) table.insert(s, t.PlaybackState.Name) t:Cancel() task.wait(0.05) table.insert(s, t.PlaybackState.Name) end)
J2("repeat -5", function(s) local o, t = num(0, 10, TweenInfo.new(0.05, L, Enum.EasingDirection.Out, -5)) log(t, s) t:Play() task.wait(0.4) table.insert(s, t.PlaybackState.Name) t:Cancel() end)
J2("time 0", function(s) local o, t = num(0, 10, TweenInfo.new(0)) log(t, s) t:Play() table.insert(s, near(o.Value) .. t.PlaybackState.Name) task.wait(0.1) table.insert(s, near(o.Value)) end)
J2("time -1", function(s) local o, t = num(0, 10, TweenInfo.new(-1)) log(t, s) t:Play() task.wait(0.1) table.insert(s, near(o.Value) .. t.PlaybackState.Name) end)
J2("no goals", function(s) local o = num(0) local t = TS:Create(o, TweenInfo.new(0.1), {}) log(t, s) t:Play() task.wait(0.3) table.insert(s, t.PlaybackState.Name) end)
J2("goal is value", function(s) local o, t = num(10, 10) local n = 0 o.Changed:Connect(function() n += 1 end) log(t, s) t:Play() task.wait(0.4) table.insert(s, n) end)
J2("start read at play", function(s) local o, t = num(0, 10) log(t, s) o.Value = 9 t:Play() task.wait() task.wait() table.insert(s, tostring(o.Value >= 9)) end)
J2("play in completed", function(s) local o, t = num(0, 10) local n = 0 t.Completed:Connect(function(x) n += 1 table.insert(s, x.Name) if n < 3 then o.Value = 0 t:Play() end end) t:Play() task.wait(0.9) table.insert(s, near(o.Value)) end)
J2("completed value", function(s) local o, t = num(0, 10) t.Completed:Connect(function() table.insert(s, tostring(o.Value)) table.insert(s, t.PlaybackState.Name) end) t:Play() task.wait(0.4) end)
J2("cancelled value", function(s) local o, t = num(0, 10) t.Completed:Connect(function() table.insert(s, t.PlaybackState.Name) end) t:Play() task.wait(0.1) t:Cancel() table.insert(s, "after call") task.wait(0.1) end)
J2("properties", function(s) local o, t = num(0, 10) table.insert(s, tostring(t.Instance == o)) table.insert(s, tostring(t.TweenInfo)) table.insert(s, t.ClassName .. t.Name .. tostring(t.Parent)) end)
-- How values of each type move: a number tween of the same length tells how far it is.
local function mid(name, class, key, from, to, read, lerp, style, dir)
	J("mid " .. name, function()
		local info = TweenInfo.new(0.4, style or L, dir or Enum.EasingDirection.Out)
		local clock, ct = num(0, 1, info)
		local o = Instance.new(class) if o:IsA("BasePart") then o.Anchored = true end o[key] = from o.Parent = workspace
		local t = TS:Create(o, info, { [key] = to })
		ct:Play() t:Play() task.wait(0.2) ct:Pause() t:Pause()
		local a = clock.Value
		local want, got = read(lerp(from, to, a)), read(o[key])
		local worst = 0 for i, v in want do worst = math.max(worst, math.abs(v - got[i])) end
		return if worst < 2e-3 and a > 0.2 and a < 0.95 then "as lerped" else table.concat(got, " ") .. " at " .. a
	end)
end
local function v3(v) return { v.X, v.Y, v.Z } end
local function method(a, b, t) return a:Lerp(b, t) end
mid("Vector3", "Part", "Size", Vector3.new(1, 2, 3), Vector3.new(9, 4, 3), v3, method)
mid("CFrame", "Part", "CFrame", CFrame.new(0, 900, 0), CFrame.new(9, 930, 0) * CFrame.Angles(1, 2, 0.5), function(c) return { c:GetComponents() } end, method)
mid("Color3", "Part", "Color", Color3.new(1, 0, 0), Color3.new(0, 0, 1), function(c) return { math.round(c.R * 50), math.round(c.G * 50), math.round(c.B * 50) } end, method)
mid("UDim2", "Frame", "Size", UDim2.new(0, 0, 1, 10), UDim2.new(1, 100, 0, 30), function(u) return { u.X.Scale, u.X.Offset / 1000, u.Y.Scale, u.Y.Offset / 1000 } end, method)
mid("UDim", "UICorner", "CornerRadius", UDim.new(0, 0), UDim.new(1, 100), function(u) return { u.Scale, u.Offset / 1000 } end, function(a, b, t) return UDim.new(t, math.floor(100 * t)) end)
mid("Vector2", "Frame", "AnchorPoint", Vector2.new(0, 1), Vector2.new(1, 0), function(v) return { v.X, v.Y } end, method)
mid("Rect", "ImageLabel", "SliceCenter", Rect.new(0, 0, 0, 0), Rect.new(100, 200, 300, 400), function(r) return { r.Min.X / 1000, r.Min.Y / 1000, r.Max.X / 1000, r.Max.Y / 1000 } end, function(a, b, t) return Rect.new(100 * t, 200 * t, 300 * t, 400 * t) end)
mid("int", "IntValue", "Value", 0, 1000, function(v) return { math.round(v / 50) } end, function(a, b, t) return 1000 * t end)
mid("bool", "Part", "CanCollide", false, true, function(v) return { if v then 1 else 0 } end, function(a, b, t) return t >= 0.5 end)
for _, style in Enum.EasingStyle:GetEnumItems() do for _, dir in { "In", "InOut" } do
	J(`ease {style.Name} {dir}`, function()
		local a, at = num(0, 1, TweenInfo.new(0.4, L))
		local b, bt = num(0, 1, TweenInfo.new(0.4, style, Enum.EasingDirection[dir]))
		at:Play() bt:Play() task.wait(0.15) at:Pause() bt:Pause()
		return math.abs(TS:GetValue(a.Value, style, Enum.EasingDirection[dir]) - b.Value) < 1e-3
	end)
end end
-- What a tween refuses.
local part = Instance.new("Part")
for name, fn in {
	["bad name"] = function() TS:Create(part, TweenInfo.new(), { Nope = 1 }) end,
	["bad type"] = function() TS:Create(part, TweenInfo.new(), { Transparency = Vector3.zero }) end,
	["a string"] = function() TS:Create(part, TweenInfo.new(), { Name = "x" }) end,
	["an enum"] = function() TS:Create(part, TweenInfo.new(), { Material = Enum.Material.Neon }) end,
	["read only"] = function() TS:Create(part, TweenInfo.new(), { Mass = 1 }) end,
	["a brickcolor"] = function() TS:Create(part, TweenInfo.new(), { BrickColor = BrickColor.Red() }) end,
	["number for vector"] = function() TS:Create(part, TweenInfo.new(), { Size = 1 }) end,
	["string number"] = function() TS:Create(part, TweenInfo.new(), { Transparency = "0.5" }) end,
	["no info"] = function() TS:Create(part, nil, { Transparency = 1 }) end,
	["no goals table"] = function() TS:Create(part, TweenInfo.new()) end,
	["nil part"] = function() TS:Create(nil, TweenInfo.new(), {}) end,
	["array"] = function() TS:Create(part, TweenInfo.new(), { 1, 2 }) end,
	["set instance"] = function() local t = TS:Create(part, TweenInfo.new(), {}) t.Instance = nil end,
	["new Tween"] = function() Instance.new("Tween") end,
	["sequence"] = function() TS:Create(Instance.new("ParticleEmitter"), TweenInfo.new(), { Size = NumberSequence.new(1) }) end,
	["range"] = function() TS:Create(Instance.new("ParticleEmitter"), TweenInfo.new(), { Speed = NumberRange.new(1) }) end,
	["ray"] = function() TS:Create(Instance.new("RayValue"), TweenInfo.new(), { Value = Ray.new(Vector3.zero, Vector3.one) }) end,
	["font"] = function() TS:Create(Instance.new("TextLabel"), TweenInfo.new(), { FontFace = Font.new("a") }) end,
	["object"] = function() TS:Create(Instance.new("ObjectValue"), TweenInfo.new(), { Value = part }) end,
} do J("refuse " .. name, function() local ok, e = pcall(fn) return ok or tostring(e):gsub("^[^:]*:%d+: ", "") end) end
do
local TS = game:GetService("TweenService")
local L = Enum.EasingStyle.Linear
local function J(name, fn) table.insert(jobs, { name, function() local s = {} fn(s) return table.concat(s, " ") end }) end
local function near(v) return string.format("%.1f", v) end
local function log(t, into, tag) t.Completed:Connect(function(s) table.insert(into, (tag or "") .. s.Name) end) t:GetPropertyChangedSignal("PlaybackState"):Connect(function() table.insert(into, (tag or "") .. "=" .. t.PlaybackState.Name) end) end
local function part() local p = Instance.new("Part") p.Anchored = true p.Parent = workspace return p end
local function tw(o, time, goals, delay, rep, rev) return TS:Create(o, TweenInfo.new(time, L, Enum.EasingDirection.Out, rep or 0, rev or false, delay or 0), goals) end
local function num(v) local o = Instance.new("NumberValue") o.Value = v o.Parent = workspace return o end
local function pr(s, p) table.insert(s, near(p.Transparency) .. "/" .. near(p.Reflectance)) end
J("cancel done twice", function(s) local o = num(0) local t = tw(o, 0.1, { Value = 10 }) log(t, s) t:Play() task.wait(0.3) t:Cancel() task.wait(0.05) t:Cancel() task.wait(0.05) table.insert(s, near(o.Value)) end)
J("cancel twice", function(s) local o = num(0) local t = tw(o, 0.3, { Value = 10 }) log(t, s) t:Play() task.wait(0.1) t:Cancel() task.wait(0.05) t:Cancel() task.wait(0.05) end)
J("cancel in completed", function(s) local o = num(0) local t = tw(o, 0.1, { Value = 10 }) log(t, s) local n = 0 t.Completed:Connect(function() n += 1 if n == 1 then t:Cancel() end end) t:Play() task.wait(0.4) end)
J("taken then pause and play", function(s) local p = part() local t, u = tw(p, 0.5, { Transparency = 1, Reflectance = 1 }), tw(p, 0.1, { Reflectance = 0.3 }) log(t, s) t:Play() task.wait(0.1) u:Play() task.wait(0.2) t:Pause() pr(s, p) t:Play() task.wait(0.5) pr(s, p) end)
J("taken then played again", function(s) local p = part() local t, u = tw(p, 0.2, { Transparency = 1, Reflectance = 1 }), tw(p, 0.1, { Reflectance = 0.3 }) log(t, s) t:Play() task.wait(0.1) u:Play() task.wait(0.4) pr(s, p) t:Play() task.wait(0.4) pr(s, p) end)
J("taken by repeats", function(s) local p = part() local t, u = tw(p, 0.2, { Transparency = 1, Reflectance = 1 }, 0, 2), tw(p, 0.05, { Reflectance = 0.3 }) log(t, s) t:Play() task.wait(0.1) u:Play() task.wait(0.8) pr(s, p) end)
J("taken one by one", function(s) local p = part() local t, u, v = tw(p, 0.6, { Transparency = 1, Reflectance = 1 }), tw(p, 0.1, { Reflectance = 0.3 }), tw(p, 0.1, { Transparency = 0.4 }) log(t, s) t:Play() task.wait(0.1) u:Play() task.wait(0.1) v:Play() task.wait(0.8) pr(s, p) end)
J("taken while paused", function(s) local p = part() local t, u = tw(p, 0.3, { Transparency = 1, Reflectance = 1 }), tw(p, 0.1, { Reflectance = 0.3 }) log(t, s) t:Play() task.wait(0.1) t:Pause() u:Play() task.wait(0.2) table.insert(s, near(p.Reflectance)) t:Play() task.wait(0.4) pr(s, p) end)
J("taken whole while paused", function(s) local p = part() local t, u = tw(p, 0.3, { Reflectance = 1 }), tw(p, 0.1, { Reflectance = 0.3 }) log(t, s) t:Play() task.wait(0.1) t:Pause() u:Play() task.wait(0.2) table.insert(s, t.PlaybackState.Name) t:Play() task.wait(0.4) pr(s, p) end)
J("taken by a delayed one", function(s) local p = part() local t, u = tw(p, 0.4, { Reflectance = 1 }), tw(p, 0.1, { Reflectance = 0.3 }, 0.2) log(t, s) log(u, s, "u") t:Play() task.wait(0.1) u:Play() task.wait(0.1) table.insert(s, tostring(p.Reflectance > 0.4)) task.wait(0.6) pr(s, p) end)
J("older taken back", function(s) local p = part() local t, u = tw(p, 0.5, { Reflectance = 1 }), tw(p, 0.4, { Reflectance = -1 }) log(t, s) log(u, s, "u") t:Play() task.wait(0.1) u:Play() task.wait(0.1) t:Play() task.wait(0.8) pr(s, p) end)
J("delay start read late", function(s) local o = num(0) local t = tw(o, 0.4, { Value = 10 }, 0.3) t:Play() task.wait(0.15) o.Value = 50 task.wait(0.2) table.insert(s, tostring(o.Value > 35)) task.wait(0.6) table.insert(s, near(o.Value)) end)
J("repeat start kept", function(s) local o = num(0) local t = tw(o, 0.2, { Value = 10 }, 0, 1) t:Play() task.wait(0.1) o.Value = 50 task.wait(0.15) table.insert(s, tostring(o.Value < 11)) task.wait(0.4) table.insert(s, near(o.Value)) end)
J("repeat delay start", function(s) local o = num(0) local t = tw(o, 0.2, { Value = 10 }, 0.2, 1) log(t, s) t:Play() task.wait(0.5) o.Value = 50 task.wait(0.15) table.insert(s, tostring(o.Value > 12)) task.wait(0.4) table.insert(s, near(o.Value)) end)
J("between repeats", function(s) local o = num(0) local t = tw(o, 0.1, { Value = 10 }, 0.2, 1) t:Play() task.wait(0.4) table.insert(s, near(o.Value)) task.wait(0.4) table.insert(s, near(o.Value)) end)
J("negative delay", function(s) local o = num(0) local t = tw(o, 0.1, { Value = 10 }, -1) log(t, s) t:Play() task.wait(0.3) table.insert(s, near(o.Value)) end)
J("repeat reverse value", function(s) local o = num(0) local t = tw(o, 0.1, { Value = 10 }, 0, 1, true) local top, n = 0, 0 o.Changed:Connect(function(v) if v >= 9 and top < 9 then n += 1 end top = v end) t:Play() task.wait(0.7) table.insert(s, n .. " " .. near(o.Value)) end)
J("destroy object paused", function(s) local o = num(0) local t = tw(o, 0.2, { Value = 10 }) log(t, s) t:Play() task.wait(0.1) t:Pause() o:Destroy() t:Play() task.wait(0.3) table.insert(s, near(o.Value)) end)
J("cancel then value back", function(s) local o = num(0) local t = tw(o, 0.4, { Value = 10 }) t:Play() task.wait(0.2) t:Cancel() local v = o.Value t:Play() task.wait() task.wait() table.insert(s, tostring(o.Value >= v)) end)
J("whole number", function(s) local o = Instance.new("IntValue") local seen = {} o.Changed:Connect(function(v) if v % 1 ~= 0 then table.insert(s, "part") end end) local t = tw(o, 0.2, { Value = 3.7 }) t:Play() task.wait(0.4) table.insert(s, o.Value) end)
J("part position", function(s) local p = part() p.CFrame = CFrame.Angles(0, 1, 0) tw(p, 0.1, { Position = Vector3.new(0, 700, 0) }):Play() tw(p, 0.1, { Orientation = Vector3.new(0, 90, 0) }):Play() task.wait(0.3) table.insert(s, tostring(p.Position) .. " " .. near(p.Orientation.Y)) end)
J("cframe and position", function(s) local p = part() local a, b = tw(p, 0.4, { CFrame = CFrame.new(0, 800, 0) }), tw(p, 0.1, { Position = Vector3.new(0, 700, 0) }) log(a, s) a:Play() task.wait(0.1) b:Play() task.wait(0.6) table.insert(s, tostring(p.Position)) end)
local pt = part()
for name, goals in { ["mixed table"] = { 1, Transparency = 1 }, ["one item"] = { 1 }, ["holes"] = { [2] = 1 }, ["bool key"] = { [true] = 1 }, ["object key"] = { [pt] = 1 }, ["nan"] = { Transparency = 0 / 0 }, ["inf"] = { Transparency = math.huge }, ["attribute"] = { ["@x"] = 1 } } do
	J("goals " .. name, function(s) local ok, e = pcall(function() TS:Create(pt, TweenInfo.new(), goals) end) table.insert(s, tostring(ok or tostring(e):gsub("^[^:]*:%d+: ", ""))) end)
end
for name, fn in {
	["PlaybackState"] = function(t) t.PlaybackState = Enum.PlaybackState.Playing end,
	["TweenInfo"] = function(t) t.TweenInfo = TweenInfo.new(3) end,
	["Instance"] = function(t) t.Instance = pt end,
	["Parent"] = function(t) t.Parent = workspace return t.Parent.Name end,
	["Clone"] = function(t) local c = t:Clone() return tostring(c and c.ClassName) .. tostring(c and c.Instance) end,
	["new"] = function() local t = Instance.new("Tween") return tostring(t.Instance) .. t.PlaybackState.Name .. tostring(t.TweenInfo) end,
	["new play"] = function() local t = Instance.new("Tween") t:Play() return t.PlaybackState.Name end,
	["nil create"] = function() local t = TS:Create(nil, TweenInfo.new(0.1), {}) t:Play() return t.PlaybackState.Name end,
} do
	J("tween " .. name, function(s) local t = tw(pt, 1, { Transparency = 1 }) local ok, e = pcall(fn, t) table.insert(s, tostring(ok) .. " " .. tostring(e):gsub("^[^:]*:%d+: ", "")) end)
end
end
-- Played again: how long it waits, and what it says meanwhile.
for name, fn in {
	["after end"] = function(t, play, o) play() task.wait(0.8) o.Value = 0 play() task.wait(0.8) end,
	["after cancel in play"] = function(t, play, o) play() task.wait(0.5) t:Cancel() task.wait(0.1) o.Value = 0 play() task.wait(0.8) end,
	["after cancel in delay"] = function(t, play) play() task.wait(0.1) t:Cancel() task.wait(0.1) play() task.wait(0.8) end,
	["start read"] = function(t, play, o) play() task.wait(0.8) o.Value = 0 play() task.wait(0.2) o.Value = -20 task.wait(0.8) end,
	["pause while waiting"] = function(t, play, o) play() task.wait(0.8) o.Value = 0 play() task.wait(0.1) t:Pause() task.wait(0.6) t:Play() task.wait(0.8) end,
	["play while waiting"] = function(t, play, o) play() task.wait(0.8) o.Value = 0 play() task.wait(0.2) t:Play() task.wait(0.8) end,
} do
	J2("again " .. name, function(s)
		local o, t = num(0, 10, TweenInfo.new(0.2, L, Enum.EasingDirection.Out, 0, false, 0.4)) local from
		local function at() return "@" .. near(os.clock() - from) end
		t:GetPropertyChangedSignal("PlaybackState"):Connect(function() table.insert(s, "=" .. t.PlaybackState.Name) end)
		t.Completed:Connect(function(v) table.insert(s, v.Name .. at()) end)
		fn(t, function() from = os.clock() table.insert(s, "play") t:Play() end, o)
	end)
end
table.sort(jobs, function(a, b) return a[1] < b[1] end)
local left = #jobs
for _, j in jobs do task.spawn(function() T(j[1], j[2]) left -= 1 end) end
while left > 0 do task.wait() end
table.sort(out)
