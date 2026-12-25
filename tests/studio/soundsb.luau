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
C("new id while stopped", function() local s = snd(STEPS) len(s) s.SoundId = A mark(s, "set") len(s) task.wait(0.5) mark(s) len(s) s.SoundId = "" mark(s, "none") len(s) task.wait(0.1) len(s) s.SoundId = STEPS mark(s) len(s) end)
C("new id while playing", function() local s = snd(STEPS) s:Play() task.wait(0.3) table.clear(rows) s.SoundId = D mark(s, "set") len(s) task.wait(0.5) mark(s) len(s) s:Stop() end)
C("missing id while playing", function() local s = snd(STEPS) s:Play() task.wait(0.3) table.clear(rows) s.SoundId = "rbxasset://sounds/none1.mp3" mark(s, "set") len(s) task.wait(0.5) mark(s) len(s) s:Stop() mark(s) end)
C("missing id twice", function() local s = snd(nil) s.SoundId = "rbxasset://sounds/none2.mp3" task.wait(0.4) table.insert(rows, "|") local t = snd(nil) t.SoundId = "rbxasset://sounds/none2.mp3" table.insert(rows, "|") task.wait(0.4) end)
C("two load at once", function() local s, t = snd(nil), snd(nil) s.SoundId = B t.SoundId = B mark(s) mark(t) task.wait(0.4) mark(s) mark(t) end)
C("Ended: Stop", function() local s = snd(JUMP) s.Ended:Once(function() s:Stop() mark(s, "stopped") end) s:Play() task.wait(1) mark(s) end)
C("Ended: Pause", function() local s = snd(JUMP) s.Ended:Once(function() s:Pause() mark(s, "paused") end) s:Play() task.wait(1) mark(s) end)
C("Ended: Resume", function() local s = snd(JUMP) s.Ended:Once(function() s:Resume() mark(s, "resumed") end) s:Play() task.wait(1) mark(s) end)
C("Ended: TimePosition", function() local s = snd(STEPS) s.Ended:Once(function() s.TimePosition = 1 mark(s, "moved") end) s:Play() s.TimePosition = 1.8 task.wait(0.6) mark(s) s:Play() mark(s) end)
C("Ended: Looped", function() local s = snd(JUMP) s.Ended:Once(function() s.Looped = true mark(s, "looped") end) s:Play() task.wait(1) mark(s) end)
C("Ended: Play deferred", function() local s = snd(JUMP) s.Ended:Once(function() task.defer(s.Play, s) end) s:Play() task.wait(1.6) mark(s) end)
C("Ended: Play after a wait", function() local s = snd(JUMP) s.Ended:Once(function() task.wait() s:Play() mark(s) end) s:Play() task.wait(1.6) mark(s) end)
C("Ended:Wait then Play", function() local s = snd(JUMP) s:Play() s.Ended:Wait() mark(s, "ended") s:Play() mark(s, "play") task.wait(0.2) mark(s) end)
C("Ended: Destroy", function() local s = snd(JUMP) s.Ended:Once(function() s:Destroy() mark(s) end) s:Play() task.wait(1) mark(s) end)
C("Ended with Playing changed", function() local s = snd(JUMP) s.Ended:Once(function() s.Playing = false mark(s) end) s:Play() task.wait(1) mark(s) s.Playing = true mark(s) task.wait(0.1) mark(s) end)
C("DidLoop: Stop", function() local s = snd(JUMP, { Looped = true }) s.DidLoop:Once(function() s:Stop() mark(s) end) s:Play() task.wait(1) mark(s) end)
C("DidLoop: Looped false", function() local s = snd(JUMP, { Looped = true }) s.DidLoop:Once(function() s.Looped = false mark(s) end) s:Play() task.wait(1.6) mark(s) end)
C("DidLoop: Play", function() local s = snd(JUMP, { Looped = true }) s.DidLoop:Once(function() s:Play() mark(s) end) s:Play() task.wait(1.1) mark(s) end)
C("loops counted over a pause", function() local s = snd(JUMP, { Looped = true }) s:Play() task.wait(s.TimeLength * 1.5) s:Pause() task.wait(0.1) s:Resume() task.wait(s.TimeLength) s:Stop() s:Play() task.wait(s.TimeLength * 1.5) end)
C("loops with Playing", function() local s = snd(JUMP, { Looped = true }) s.Playing = true task.wait(s.TimeLength * 1.5) s.Playing = false s.Playing = true task.wait(s.TimeLength) s.TimePosition = 0 task.wait(s.TimeLength * 1.2) mark(s) end)
C("outside: Stop Pause Resume", function() local s = snd(STEPS, nil, false) s:Resume() mark(s, "resume") s:Pause() mark(s, "pause") s:Play() mark(s, "play") s:Stop() mark(s, "stop") s:Stop() mark(s, "stop") s.Playing = true mark(s, "Playing") s.Playing = false mark(s) end)
C("outside: TimePosition, Play", function() local s = snd(STEPS, nil, false) s.TimePosition = 1 mark(s) s:Play() mark(s, "play") task.wait(0.2) s.Parent = home mark(s, "in") task.wait(0.3) mark(s) end)
C("outside: Play, TimePosition, Stop", function() local s = snd(STEPS, nil, false) s:Play() s.TimePosition = 1 mark(s) s:Stop() mark(s, "stop") s.Parent = home mark(s, "in") task.wait(0.2) mark(s) end)
C("outside: PlaybackSpeed", function() local s = snd(STEPS, { PlaybackSpeed = 2 }, false) s:Play() s.Parent = home task.wait(0.5) mark(s) end)
C("destroyed: Play", function() local s = snd(STEPS) s:Destroy() mark(s) s:Play() mark(s) task.wait(0.2) mark(s) end)
C("paused while leaving", function() local s = snd(STEPS) s:Play() task.wait(0.3) s:Pause() table.clear(rows) s.Parent = nil mark(s) s.Parent = home mark(s) task.wait(0.2) mark(s) s:Resume() mark(s) task.wait(0.2) mark(s) end)
C("stopped while outside", function() local s = snd(STEPS) s:Play() task.wait(0.3) s.Parent = nil table.clear(rows) s:Stop() mark(s) s.Parent = home mark(s) s:Play() task.wait(0.2) mark(s) end)
C("played again while outside", function() local s = snd(STEPS) s:Play() task.wait(0.5) s.Parent = nil table.clear(rows) s:Play() mark(s) s.Parent = home mark(s) task.wait(0.2) mark(s) end)
C("clone of a paused one", function() local s = snd(STEPS) s:Play() task.wait(0.4) s:Pause() table.clear(rows) local c = watch(s:Clone()) mark(c) c.Parent = home mark(c) c:Resume() task.wait(0.2) mark(c) len(c) end)
C("clone of a playing one", function() local s = snd(STEPS) s:Play() task.wait(0.4) table.clear(rows) local c = watch(s:Clone(), "c.") mark(c) c.Parent = home mark(c) task.wait(0.2) mark(c) len(c) end)
C("with its parent", function() local s = snd(STEPS) local f = Instance.new("Folder") f.Parent = home s.Parent = f s:Play() task.wait(0.2) table.clear(rows) f.Parent = nil mark(s) f.Parent = home mark(s) task.wait(0.2) mark(s) f:Destroy() mark(s) end)
C("in an odd place", function() for _, p in { game:GetService("Lighting"), game:GetService("ReplicatedFirst"), SS, game:GetService("TestService"), workspace.Terrain } do local s = snd(STEPS, nil, p) table.clear(rows) s:Play() task.wait(0.15) local r = p.Name .. " " .. st(s) s:Destroy() table.clear(rows) home:SetAttribute("r", (home:GetAttribute("r") or "") .. r .. ";") end table.insert(rows, home:GetAttribute("r")) end)
C("regions: TimePosition", function() local s = snd(STEPS, { PlaybackRegionsEnabled = true, PlaybackRegion = NumberRange.new(0.5, 1.5) }) s.TimePosition = 1 s:Play() mark(s) s:Stop() mark(s) s.TimePosition = 1.7 s:Play() mark(s) task.wait(0.1) mark(s) s:Pause() s:Resume() mark(s) s.TimePosition = 0.1 task.wait(0.2) mark(s) s.TimePosition = 1.9 task.wait(0.2) mark(s) end)
C("regions: Playing", function() local s = snd(STEPS, { PlaybackRegionsEnabled = true, PlaybackRegion = NumberRange.new(0.5, 1.5) }) s.Playing = true mark(s) task.wait(0.2) mark(s) end)
C("odd regions", function() for _, r in { NumberRange.new(5, 6), NumberRange.new(-3, -1), NumberRange.new(-1, 0.4), NumberRange.new(1.7, 9), NumberRange.new(0.5, 0.5) } do local s = snd(STEPS, { PlaybackRegionsEnabled = true }) s.PlaybackRegion = r s:Play() table.insert(rows, tostring(r)) mark(s) task.wait(0.15) mark(s) home:SetAttribute("r", (home:GetAttribute("r") or "") .. table.concat(rows, " ") .. ";") end rows = { home:GetAttribute("r") } end)
C("Play then Stop at once", function() local s = snd(STEPS) s:Play() s:Stop() mark(s) task.wait(0.2) mark(s) end)
C("Play then Pause at once", function() local s = snd(STEPS) s:Play() s:Pause() mark(s) task.wait(0.2) mark(s) s:Resume() task.wait(0.2) mark(s) end)
C("TimePosition then Stop, Play", function() local s = snd(STEPS) s:Play() task.wait(0.1) s.TimePosition = 1 s:Stop() mark(s) s:Play() mark(s) task.wait(0.1) s:Pause() s.TimePosition = 1.5 s:Play() mark(s) end)
C("TimePosition set while playing, Play", function() local s = snd(STEPS) s:Play() s.TimePosition = 1 task.wait(0.2) s:Play() mark(s) task.wait(0.2) s:Stop() s:Play() mark(s) end)
C("Played: Stop", function() local s = snd(STEPS) s.Played:Once(function() s:Stop() mark(s) end) s:Play() mark(s) task.wait(0.2) mark(s) end)
C("Stopped: Play", function() local s = snd(STEPS) s.Stopped:Once(function() s:Play() mark(s) end) s:Play() s:Stop() mark(s) task.wait(0.2) mark(s) end)
C("Loaded: Play", function() local s = snd(nil) s.Loaded:Once(function() s:Play() mark(s) end) s.SoundId = STEPS mark(s) task.wait(0.2) mark(s) end)
C("odd ids", function() for _, id in { "rbxasset://sounds\\action_jump.mp3", "rbxasset://Sounds/action_jump.mp3", " rbxasset://sounds/action_jump.mp3", "rbxasset://sounds/action_jump", "action_jump.mp3", "rbxassetid://0", "0" } do local s = snd(nil) s.SoundId = id task.wait(0.3) home:SetAttribute("r", (home:GetAttribute("r") or "") .. s.SoundId .. " " .. st(s) .. ";") end rows = { home:GetAttribute("r") } end)
C("SoundContent", function() local s = snd(STEPS) local ok, v = pcall(function() return (s :: any).AudioContent end) table.insert(rows, tostring(ok) .. tostring(v)) end)
