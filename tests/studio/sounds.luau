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
local function C(name, fn)
	table.clear(rows)
	local ok, e = pcall(fn)
	if not ok then table.insert(rows, "error " .. tostring(e):gsub("^[%w%.]*:%d+: ", "S: ")) end
	P(name, table.concat(rows, " "))
	home:ClearAllChildren()
end
local function mark(s, why) table.insert(rows, "|" .. (why or "") .. " " .. (s and st(s) or "")) end
C("fresh sound", function() local s = snd(nil) mark(s) for _, p in { "Volume", "PlaybackSpeed", "Looped", "RollOffMode", "RollOffMaxDistance", "RollOffMinDistance", "EmitterSize", "TimeLength", "PlayOnRemove", "PlaybackLoudness", "SoundId", "SoundGroup", "Pitch", "MaxDistance", "MinDistance", "isPlaying", "RespectFilteringEnabled", "PlaybackRegionsEnabled", "PlaybackRegion", "LoopRegion" } do local ok, v = pcall(function() return s[p] end) table.insert(rows, p .. "=" .. tostring(v)) end end)
C("no id: play stop", function() local s = snd(nil) s:Play() mark(s, "play") task.wait(0.3) mark(s) s:Stop() mark(s, "stop") task.wait(0.1) end)
C("no id: play pause resume", function() local s = snd(nil) s:Play() mark(s) task.wait(0.1) s:Pause() mark(s, "pause") task.wait(0.1) s:Resume() mark(s, "resume") task.wait(0.1) mark(s) end)
C("no id: Playing = true", function() local s = snd(nil) s.Playing = true mark(s) task.wait(0.2) mark(s) s.Playing = false mark(s) task.wait(0.1) end)
C("no id: TimePosition", function() local s = snd(nil) s.TimePosition = 2 mark(s) task.wait(0.1) mark(s) s:Play() mark(s, "play") task.wait(0.1) mark(s) end)
C("missing file: play", function() local s = snd("rbxasset://sounds/no_such_file.mp3", nil, nil, true) task.wait(0.3) mark(s) s:Play() mark(s, "play") task.wait(0.3) mark(s) s:Stop() mark(s, "stop") task.wait(0.1) end)
C("bad id: play", function() local s = snd("not an id", nil, nil, true) task.wait(0.3) mark(s) s:Play() mark(s, "play") task.wait(0.3) mark(s) end)
C("loading", function() local s = snd(JUMP, nil, nil, true) mark(s, "at once") local t = 0 while not s.IsLoaded and t < 300 do task.wait() t += 1 end mark(s) task.wait(0.2) end)
C("play before it loads", function() local s = snd("rbxasset://sounds/impact_water.mp3", nil, nil, true) s:Play() mark(s, "play") task.wait(0.4) mark(s) end)
C("length", function() local r = {} for _, n in { "action_jump.mp3", "action_get_up.mp3", "action_footsteps_plastic.mp3", "action_falling.ogg", "oof.ogg", "ouch.ogg", "impact_explosion_03.mp3" } do local s = snd("rbxasset://sounds/" .. n) table.insert(r, n .. "=" .. string.format("%.3f", s.TimeLength)) end rows = r end)
C("play to the end", function() local s = snd(JUMP) s:Play() mark(s, "play") task.wait(s.TimeLength + 0.4) mark(s) end)
C("play twice", function() local s = snd(STEPS) s:Play() mark(s) task.wait(0.3) s:Play() mark(s, "again") task.wait(0.2) mark(s) end)
C("play stop", function() local s = snd(STEPS) s:Play() task.wait(0.3) mark(s) s:Stop() mark(s, "stop") task.wait(0.1) mark(s) s:Stop() task.wait(0.1) mark(s, "again") end)
C("play pause play", function() local s = snd(STEPS) s:Play() task.wait(0.4) s:Pause() mark(s, "pause") task.wait(0.2) mark(s) s:Play() mark(s, "play") task.wait(0.2) mark(s) end)
C("play pause resume", function() local s = snd(STEPS) s:Play() task.wait(0.4) s:Pause() mark(s, "pause") task.wait(0.2) mark(s) s:Resume() mark(s, "resume") task.wait(0.2) mark(s) s:Resume() mark(s, "resume") task.wait(0.1) mark(s) end)
C("pause twice, stop", function() local s = snd(STEPS) s:Play() task.wait(0.4) s:Pause() s:Pause() mark(s, "pause") task.wait(0.1) s:Stop() mark(s, "stop") task.wait(0.1) mark(s) end)
C("stop pause resume while stopped", function() local s = snd(STEPS) s:Stop() mark(s, "stop") task.wait(0.1) s:Pause() mark(s, "pause") task.wait(0.1) s:Resume() mark(s, "resume") task.wait(0.3) mark(s) end)
C("Playing writes", function() local s = snd(STEPS) s.Playing = true mark(s, "true") task.wait(0.3) mark(s) s.Playing = false mark(s, "false") task.wait(0.1) mark(s) s.Playing = true mark(s, "true") task.wait(0.2) mark(s) end)
C("Playing true twice", function() local s = snd(STEPS) s:Play() task.wait(0.3) s.Playing = true mark(s) task.wait(0.1) mark(s) end)
C("Playing false after pause", function() local s = snd(STEPS) s:Play() task.wait(0.3) s:Pause() task.wait(0.1) table.clear(rows) s.Playing = false mark(s) task.wait(0.1) mark(s) s:Resume() mark(s, "resume") task.wait(0.1) mark(s) end)
C("TimePosition while stopped", function() local s = snd(STEPS) s.TimePosition = 2 mark(s) task.wait(0.1) mark(s) s:Play() mark(s, "play") task.wait(0.2) mark(s) end)
C("TimePosition while stopped, Playing", function() local s = snd(STEPS) s.TimePosition = 2 s.Playing = true mark(s) task.wait(0.2) mark(s) end)
C("TimePosition while stopped, Resume", function() local s = snd(STEPS) s.TimePosition = 2 s:Resume() mark(s) task.wait(0.2) mark(s) end)
C("TimePosition while playing", function() local s = snd(STEPS) s:Play() task.wait(0.2) s.TimePosition = 3 mark(s) task.wait(0.2) mark(s) s.TimePosition = -1 mark(s, "-1") task.wait(0.1) mark(s) s.TimePosition = 1000 mark(s, "1000") task.wait(0.2) mark(s) end)
C("TimePosition while paused", function() local s = snd(STEPS) s:Play() task.wait(0.2) s:Pause() s.TimePosition = 3 mark(s) task.wait(0.1) mark(s) s:Resume() mark(s, "resume") task.wait(0.2) mark(s) end)
C("play at the end", function() local s = snd(JUMP) s:Play() task.wait(s.TimeLength + 0.3) table.clear(rows) s:Play() mark(s, "play") task.wait(0.1) mark(s) s:Stop() end)
C("resume after the end", function() local s = snd(JUMP) s:Play() task.wait(s.TimeLength + 0.3) table.clear(rows) s:Resume() mark(s, "resume") task.wait(0.1) mark(s) end)
C("speed 2", function() local s = snd(STEPS, { PlaybackSpeed = 2 }) s:Play() task.wait(0.5) mark(s) s.PlaybackSpeed = 0.5 task.wait(0.4) mark(s) s.PlaybackSpeed = 0 mark(s) task.wait(0.3) mark(s) s.PlaybackSpeed = -1 mark(s, tostring(s.PlaybackSpeed)) task.wait(0.2) mark(s) s.PlaybackSpeed = 100 mark(s, tostring(s.PlaybackSpeed)) end)
C("speed 0 from the start", function() local s = snd(JUMP, { PlaybackSpeed = 0 }) s:Play() mark(s) task.wait(0.3) mark(s) end)
C("looped", function() local s = snd(JUMP, { Looped = true }) s:Play() task.wait(s.TimeLength * 2.5) mark(s) s.Looped = false task.wait(s.TimeLength + 0.2) mark(s) end)
C("looped set while playing", function() local s = snd(JUMP) s:Play() task.wait(0.1) s.Looped = true task.wait(s.TimeLength * 1.3) mark(s) s:Stop() mark(s) end)
C("looped, played again", function() local s = snd(JUMP, { Looped = true }) s:Play() task.wait(s.TimeLength * 1.5) s:Play() mark(s, "again") task.wait(s.TimeLength * 1.3) mark(s) s:Stop() end)
C("SoundId while playing", function() local s = snd(STEPS) s:Play() task.wait(0.3) s.SoundId = GETUP mark(s, "set") task.wait(0.3) mark(s) end)
C("SoundId while stopped", function() local s = snd(STEPS) s.SoundId = GETUP mark(s, "set") task.wait(0.3) mark(s) end)
C("SoundId emptied while playing", function() local s = snd(STEPS) s:Play() task.wait(0.3) s.SoundId = "" mark(s, "set") task.wait(0.3) mark(s) end)
C("SoundId same while playing", function() local s = snd(STEPS) s:Play() task.wait(0.3) s.SoundId = STEPS mark(s, "set") task.wait(0.3) mark(s) end)
C("out of the world", function() local s = snd(STEPS, nil, false) mark(s) task.wait(0.2) mark(s) s:Play() mark(s, "play") task.wait(0.2) mark(s) s.Parent = home mark(s, "parent") task.wait(0.4) mark(s) end)
C("unparented while playing", function() local s = snd(STEPS) s:Play() task.wait(0.3) s.Parent = nil mark(s, "nil") task.wait(0.2) mark(s) s.Parent = home mark(s, "back") task.wait(0.2) mark(s) end)
C("moved while playing", function() local s = snd(STEPS) s:Play() task.wait(0.3) s.Parent = game:GetService("ReplicatedStorage") mark(s) task.wait(0.2) mark(s) s:Destroy() end)
C("destroyed while playing", function() local s = snd(STEPS) s:Play() task.wait(0.3) s:Destroy() mark(s, "destroy") task.wait(0.2) mark(s) end)
C("cloned while playing", function() local s = snd(STEPS) s:Play() task.wait(0.3) table.clear(rows) local c = s:Clone() mark(c) c.Parent = home mark(c, "in") task.wait(0.3) mark(c) mark(s) end)
C("Playing before the parent", function() local s = snd(STEPS, { Playing = true }, nil, true) mark(s) task.wait(0.5) mark(s) end)
C("Playing and TimePosition before the parent", function() local s = snd(STEPS, { TimePosition = 2, Playing = true }, nil, true) mark(s) task.wait(0.5) mark(s) end)
C("in ServerStorage or ReplicatedStorage", function() local s = snd(STEPS, nil, game:GetService("ReplicatedStorage")) mark(s) s:Play() mark(s) task.wait(0.2) mark(s) s:Destroy() end)
C("PlayOnRemove", function() local s = snd(STEPS, { PlayOnRemove = true }) s:Destroy() mark(s) task.wait(0.2) mark(s) end)
C("PlayLocalSound", function() local s = snd(STEPS) table.insert(rows, tostring((pcall(SS.PlayLocalSound, SS, s)))) mark(s) task.wait(0.2) mark(s) end)
C("PlayLocalSound errors", function() for _, v in { false, workspace, "x" } do local ok, e = pcall(SS.PlayLocalSound, SS, v or nil) table.insert(rows, tostring(ok) .. ":" .. tostring(e)) end end)
C("regions", function() local s = snd(STEPS, { PlaybackRegionsEnabled = true, PlaybackRegion = NumberRange.new(1, 1.5) }) mark(s, tostring(s.TimeLength > 1.6)) s:Play() mark(s) task.wait(0.8) mark(s) end)
C("loop regions", function() local s = snd(STEPS, { PlaybackRegionsEnabled = true, Looped = true, PlaybackRegion = NumberRange.new(1, 3), LoopRegion = NumberRange.new(1.2, 1.6) }) s:Play() mark(s) task.wait(1.2) mark(s) end)
C("in order", function() local a = snd(JUMP) local b = snd(JUMP) watch(b, "b.") a:Play() b:Play() task.wait(a.TimeLength + 0.3) end)
C("Ended plays again", function() local s = snd(JUMP) local n = 0 s.Ended:Connect(function() n += 1 if n < 3 then s:Play() end end) s:Play() task.wait(s.TimeLength * 3 + 0.6) mark(s, tostring(n)) end)
C("writes", function() local s = snd(nil) for _, w in { { "Volume", 20 }, { "Volume", -1 }, { "PlaybackSpeed", 1e9 }, { "PlaybackSpeed", -3 }, { "RollOffMaxDistance", -1 }, { "RollOffMinDistance", -1 }, { "Pitch", 3 }, { "Volume", 0 / 0 }, { "TimePosition", "a" }, { "SoundId", 123 }, { "SoundId", "123" }, { "TimeLength", 1 }, { "IsLoaded", true }, { "IsPlaying", true }, { "IsPaused", true }, { "PlaybackLoudness", 1 }, { "isPlaying", true }, { "Playing", 1 }, { "Looped", nil } } do local ok, e = pcall(function() s[w[1]] = w[2] end) local r, v = pcall(function() return s[w[1]] end) table.insert(rows, w[1] .. "<-" .. tostring(w[2]) .. ":" .. (ok and "" or tostring(e):gsub("^[%w%.]*:%d+: ", "S: ")) .. ">" .. tostring(v)) end end)
C("methods called wrong", function() local s = snd(nil) for _, f in { function() s.Play() end, function() s:play() mark(s) end, function() s:pause() mark(s) end, function() s:stop() end, function() s:Play(1, 2) end, function() s:Playy() end } do local ok, e = pcall(f) table.insert(rows, tostring(ok) .. ":" .. tostring(e):gsub("^[%w%.]*:%d+: ", "S: ")) end end)
