local SS = game:GetService("SoundService")
local JUMP, STEPS, GETUP = "rbxasset://sounds/action_jump.mp3", "rbxasset://sounds/action_footsteps_plastic.mp3", "rbxasset://sounds/action_get_up.mp3"
local function q(v) return tostring(math.floor(v * 10 + 0.5) / 10) end
local home = Instance.new("Folder") home.Name = "HomeS" home.Parent = workspace
local rows = {}
local EV = { "Played", "Paused", "Resumed", "Stopped", "Ended", "Loaded", "DidLoop" }
local function st(s) return (s.Playing and "P" or "-") .. (s.IsPlaying and "I" or "-") .. (s.IsPaused and "Z" or "-") .. (s.IsLoaded and "L" or "-") .. " " .. q(s.TimePosition) end
local function watch(s, name)
	name = name or ""
	for _, e in EV do s[e]:Connect(function(...)
		local a = {}
		for i = 1, select("#", ...) do a[i] = tostring((select(i, ...))):gsub("rbxasset://sounds/", "") end
		table.insert(rows, name .. e .. "(" .. table.concat(a, ",") .. ")" .. "{" .. st(s) .. "}")
	end) end
	for _, p in { "Playing", "TimePosition", "IsPlaying", "IsPaused", "IsLoaded", "TimeLength", "SoundId" } do
		s:GetPropertyChangedSignal(p):Connect(function() table.insert(rows, name .. "~" .. p .. "{" .. st(s) .. "}") end)
	end
	return s
end
local function snd(id, props, parent, wait0)
	local s = Instance.new("Sound")
	if id then s.SoundId = id end
	for k, v in props or {} do s[k] = v end
	watch(s)
	s.Parent = if parent == nil then home else parent or nil
	if id and not wait0 and parent ~= false then local t = os.clock() while not s.IsLoaded and os.clock() - t < 5 do task.wait() end task.wait(0.05) table.clear(rows) end
	return s
end
local function C(name, fn) home:SetAttribute("r", nil)
	table.clear(rows)
	local ok, e = pcall(fn)
	if not ok then table.insert(rows, "error " .. tostring(e):gsub("^[%w%.]*:%d+: ", "S: ")) end
	P(name, table.concat(rows, " "))
	home:ClearAllChildren()
end
local function mark(s, why) table.insert(rows, "|" .. (why or "") .. " " .. (s and st(s) or "")) end

local A, B, D = "rbxasset://sounds/impact_explosion_03.mp3", "rbxasset://sounds/ouch.ogg", "rbxasset://sounds/action_falling.ogg"
local function len(s) table.insert(rows, "len=" .. string.format("%.2f", s.TimeLength)) end

C("order of entering", function()
	local s = watch(Instance.new("Sound")) s.SoundId = STEPS
	home.ChildAdded:Connect(function() mark(s, "ChildAdded") end) home.DescendantAdded:Connect(function() mark(s, "DescendantAdded") end)
	home.ChildRemoved:Connect(function() mark(s, "ChildRemoved") end) home.DescendantRemoving:Connect(function() mark(s, "DescendantRemoving") end)
	s.AncestryChanged:Connect(function() mark(s, "AncestryChanged") end) s:GetPropertyChangedSignal("Parent"):Connect(function() mark(s, "Parent") end)
	s.Parent = home table.insert(rows, "||") s.Parent = nil
end)
C("order of entering with a parent", function()
	local f, g = Instance.new("Folder"), Instance.new("Folder") local s = watch(Instance.new("Sound"), "s.") s.SoundId = STEPS s.Parent = f local t = watch(Instance.new("Sound"), "t.") t.SoundId = STEPS t.Parent = g g.Parent = f
	home.DescendantAdded:Connect(function(o) mark(nil, "DescendantAdded " .. o.ClassName) end) home.DescendantRemoving:Connect(function(o) mark(nil, "DescendantRemoving " .. o.ClassName) end)
	f.AncestryChanged:Connect(function() mark(nil, "AncestryChanged f") end) s.AncestryChanged:Connect(function() mark(nil, "AncestryChanged s") end)
	f.Parent = home table.insert(rows, "||") f.Parent = nil
end)
C("order of a new id", function() local s = snd(STEPS) s.Changed:Connect(function(k) mark(nil, "Changed " .. k) end) s.SoundId = JUMP table.insert(rows, "||") s.SoundId = "" table.insert(rows, "||") s.SoundId = STEPS end)
C("order of Play", function() local s = snd(STEPS) s.Changed:Connect(function(k) mark(nil, "Changed " .. k) end) s:Play() table.insert(rows, "||") s:Pause() table.insert(rows, "||") s:Resume() table.insert(rows, "||") s.TimePosition = 1 table.insert(rows, "||") s:Stop() end)
C("frames to load", function() local n = 0 for _, id in { "rbxasset://sounds/impact_explosion_03.mp3", "rbxasset://sounds/ouch.ogg", "rbxasset://sounds/action_falling.ogg", "rbxasset://sounds/volume_slider.ogg", "rbxasset://sounds/impact_water.mp3" } do local s = Instance.new("Sound") s.SoundId = id s.Parent = home local a = 0 while not s.IsLoaded and a < 60 do task.wait() a += 1 end table.insert(rows, a > 0 and a < 10 and "few" or a == 0 and "none" or "many") end end)
C("Ended: TimePosition", function() local s = snd(STEPS) s.Ended:Once(function() s.TimePosition = 1 mark(s, "moved") end) s:Play() s.TimePosition = 2.2 task.wait(0.6) mark(s) s:Play() mark(s) end)
C("Ended: SoundId", function() local s = snd(JUMP) s.Ended:Once(function() s.SoundId = STEPS mark(s, "id") end) s:Play() task.wait(1) mark(s) s:Play() mark(s) end)
C("Ended: SoundId and Play", function() local s = snd(JUMP) s.Ended:Once(function() s.SoundId = STEPS s:Play() mark(s, "id") end) s:Play() task.wait(1) mark(s) s:Play() mark(s) end)
C("Ended: Parent nil", function() local s = snd(JUMP) s.Ended:Once(function() s.Parent = nil mark(s, "nil") end) s:Play() task.wait(1) mark(s) s.Parent = home mark(s) task.wait(0.2) mark(s) end)
C("Ended: Playing true", function() local s = snd(JUMP) s.Ended:Once(function() s.Playing = true mark(s, "true") end) s:Play() task.wait(1) mark(s) end)
C("Ended: Playing false, true", function() local s = snd(JUMP) s.Ended:Once(function() s.Playing = false s.Playing = true mark(s, "true") end) s:Play() task.wait(0.8) mark(s) end)
C("Ended: Pause, Play", function() local s = snd(JUMP) s.Ended:Once(function() s:Pause() s:Play() mark(s, "played") end) s:Play() task.wait(0.8) mark(s) end)
C("Ended: another plays", function() local s, t = snd(JUMP), snd(JUMP) s.Ended:Once(function() t:Play() mark(t, "t") end) s:Play() task.wait(s.TimeLength * 1.5) mark(s) mark(t) end)
C("Ended: clone plays", function() local s = snd(JUMP) s.Ended:Once(function() local t = s:Clone() mark(t) t.Parent = home mark(t) t:Play() mark(t, "t") task.wait(0.1) mark(t) end) s:Play() task.wait(s.TimeLength * 1.6) mark(s) end)
C("past the end while stopped", function() for _, at in { 2.4, 2.48, 3, 1000, -1, -100 } do local s = snd(STEPS) s.TimePosition = at table.clear(rows) s:Play() table.insert(rows, "at" .. at) mark(s) task.wait(0.15) mark(s) home:SetAttribute("r", (home:GetAttribute("r") or "") .. table.concat(rows, " ") .. ";") end rows = { home:GetAttribute("r") } end)
C("past the end while looped", function() for _, at in { 2.4, 3, 1000, -1 } do local s = snd(STEPS, { Looped = true }) s:Play() s.TimePosition = at table.clear(rows) table.insert(rows, "at" .. at) task.wait(0.2) mark(s) home:SetAttribute("r", (home:GetAttribute("r") or "") .. table.concat(rows, " ") .. ";") end rows = { home:GetAttribute("r") } end)
C("past the end while paused", function() for _, at in { 2.4, 3, -1 } do local s = snd(STEPS) s:Play() task.wait(0.1) s:Pause() s.TimePosition = at table.clear(rows) table.insert(rows, "at" .. at) s:Resume() mark(s) task.wait(0.2) mark(s) home:SetAttribute("r", (home:GetAttribute("r") or "") .. table.concat(rows, " ") .. ";") end rows = { home:GetAttribute("r") } end)
C("Resume keeps what a stop left", function() local s = snd(STEPS) s:Play() task.wait(0.4) s:Stop() s:Resume() mark(s) task.wait(0.2) mark(s) s:Pause() s.Playing = true mark(s) end)
C("Play after a pause and the end", function() local s = snd(STEPS) s.TimePosition = 1 s:Play() s.TimePosition = 2.3 task.wait(0.5) mark(s) s:Play() mark(s) end)
C("position kept by Play", function() local s = snd(STEPS) s.TimePosition = 1 s:Play() task.wait(0.2) s:Play() mark(s) s:Stop() s:Play() mark(s) s.TimePosition = 0.5 s:Pause() s:Play() mark(s) end)
C("while the place stops: PlaybackSpeed 0 to 1", function() local s = snd(STEPS, { PlaybackSpeed = 0 }) s:Play() task.wait(0.2) s.PlaybackSpeed = 1 task.wait(0.2) mark(s) end)
C("in a tool and a character", function()
	local m = Instance.new("Model") local tool = Instance.new("Tool") local h = Instance.new("Part") h.Name = "Handle" h.Parent = tool
	local s = watch(Instance.new("Sound")) s.SoundId = STEPS s.Parent = h tool.Parent = m table.insert(rows, "|") m.Parent = home mark(s, "in") s:Play() mark(s) task.wait(0.2) tool.Parent = game:GetService("ReplicatedStorage") mark(s, "moved") task.wait(0.1) mark(s) tool.Parent = nil mark(s) tool:Destroy()
end)
C("a hundred at once", function() local n = 0 for i = 1, 100 do local s = Instance.new("Sound") s.SoundId = JUMP s.Parent = home s.Ended:Connect(function() n += 1 end) s:Play() end task.wait(1) table.insert(rows, tostring(n)) end)
C("Volume 0", function() local s = snd(JUMP, { Volume = 0 }) s:Play() task.wait(0.8) mark(s) end)
C("SoundGroup", function() local g = Instance.new("SoundGroup") g.Volume = 0 g.Parent = SS local s = snd(JUMP, { SoundGroup = g }) s:Play() task.wait(0.8) mark(s) g:Destroy() table.insert(rows, tostring(s.SoundGroup)) end)
C("far away", function() local p = part({ Position = V(5000, 10, 0), Anchored = true }) local s = snd(JUMP, { RollOffMaxDistance = 10 }, p) s:Play() task.wait(0.8) mark(s) p:Destroy() end)
C("Debris", function() local s = snd(JUMP) s:Play() game:GetService("Debris"):AddItem(s, 0.3) task.wait(0.8) mark(s) table.insert(rows, tostring(s.Parent)) end)
C("changed signals of Stop at 0", function() local s = snd(STEPS) s.PlaybackSpeed = 0 s:Play() s:Stop() mark(s) s.TimePosition = 0 mark(s) s.TimePosition = 0.5 s.TimePosition = 0.5 s:Stop() mark(s) end)
C("errors of methods", function()
	local p = part({}) local h = Instance.new("Humanoid") local rs = game:GetService("RunService")
	for i, f in { function() p.Destroy() end, function() p.GetChildren() end, function() p.GetMass() end, function() h.TakeDamage() end, function() h.TakeDamage(5) end, function() (h :: any).TakeDamage(h) end, function() rs.IsServer() end, function() p.Clone() end, function() p.IsA("Part") end, function() p.FindFirstChild("x") end, function() p.GetPivot() end, function() h.GetState() end, function() p.GetFullName() end, function() game.GetService("Players") end, function() game.Players.GetPlayers() end, function() workspace.GetServerTimeNow() end, function() workspace.GetServerTimeNow(p) end, function() h.GetState(p) end, function() p.GetMass(h) end, function() p:GetMass(1, 2) end } do local ok, e = pcall(f) table.insert(rows, i .. ":" .. tostring(e):gsub("^[%w%.]*:%d+: ", "S: ")) end p:Destroy()
end)
