for _, o in workspace:GetChildren() do if o:IsA("SpawnLocation") then o:Destroy() end end
local pad = Instance.new("SpawnLocation") pad.Size = V(6, 1, 6) pad.Position = V(0, 0.5, 0) pad.Anchored = true pad.Duration = 0 pad.Parent = workspace
local Players, SP = game:GetService("Players"), game:GetService("StarterPlayer")
local p = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
if not p.Character then p.CharacterAdded:Wait() end
task.wait(1)
local blank = Instance.new("HumanoidDescription")
local function body(rig) local m = Players:CreateHumanoidModelFromDescription(blank, rig or Enum.HumanoidRigType.R15) m.Name = "StarterCharacter" return m end
local function part(m, name, size, at) local q = Instance.new("Part") q.Name = name q.Size = size q.Position = at q.Parent = m return q end
local function block(noRoot, noHead, noHumanoid)
	local m = Instance.new("Model") m.Name = "StarterCharacter"
	local r = if noRoot then nil else part(m, "HumanoidRootPart", V(2, 2, 2), V(40, 60, 40))
	local h = if noHead then nil else part(m, "Head", V(1, 1, 1), V(40, 61.5, 40))
	if r and h then local w = Instance.new("Weld") w.Part0 = r w.Part1 = h w.C0 = CFrame.new(0, 1.5, 0) w.Parent = r end
	if not noHumanoid then Instance.new("Humanoid").Parent = m end
	return m
end
local function extras(m) local n = 0 for _, o in m:GetChildren() do if o:IsA("Accoutrement") or o:IsA("Clothing") or o:IsA("ShirtGraphic") then n += 1 end end return n end
local function kinds(m)
	local n = {} for _, o in m:GetChildren() do if not o:IsA("BasePart") and not o:IsA("Accessory") and not o:IsA("Clothing") then table.insert(n, o.ClassName .. ":" .. o.Name) end end
	table.sort(n) return table.concat(n, " ")
end
local looked = false
-- Where on the pad, and how far the feet are above 0.
local function spot(r, h)
	local aside = math.abs(r.Position.X) + math.abs(r.Position.Z) > 1e-3
	return (if aside then "aside" else "centre") .. string.format(" %.2f", r.Position.Y - (if h then h.HipHeight else 0) - r.Size.Y / 2)
end
local function settings(h) return `{h.WalkSpeed} {h.JumpPower} {string.format("%.2f", h.JumpHeight)} {h.UseJumpPower} {h.MaxSlopeAngle} {h.AutoJumpEnabled} {if SP:FindFirstChild("StarterCharacter") and not looked then string.format("%.2f", h.HipHeight) else "own"} {h.MaxHealth} {h.Health} {h.DisplayName == p.DisplayName} {h.RigType.Name} {h.BreakJointsOnDeath} {h.RequiresNeck}` end
local function C(name, make, after)
	T(name, function()
		local log = {}
		looked = false
		local made = table.pack(make())
		local old = p.Character
		local links = {
			p.CharacterAdded:Connect(function(c) table.insert(log, "added " .. tostring(c.Name == p.Name) .. tostring(c.Parent) .. #c:GetChildren() - extras(c) .. tostring(p:HasAppearanceLoaded())) end),
			p.CharacterAppearanceLoaded:Connect(function() looked = true table.insert(log, "looks") end),
			p.CharacterRemoving:Connect(function() table.insert(log, "removing") end),
		}
		local ok, e = pcall(function() p:LoadCharacter() end)
		if not ok then table.insert(log, "E:" .. tostring(e)) end
		local c = p.Character
		if c and c ~= old then
			local h, r = c:FindFirstChildOfClass("Humanoid"), c:FindFirstChild("HumanoidRootPart")
			table.insert(log, "[" .. kinds(c) .. "]") table.insert(log, "primary " .. tostring(c.PrimaryPart) .. " in " .. tostring(c.Parent))
			if r then table.insert(log, spot(r, h)) end
			if h then table.insert(log, h.Name .. " " .. settings(h)) end
			task.wait(0.4)
			if h then table.insert(log, h:GetState().Name .. " " .. h.Health .. " " .. tostring(c.Parent)) end
			if r and h then table.insert(log, (string.format("%.1f", r.Position.Y - h.HipHeight - r.Size.Y / 2):gsub("^%-0%.0$", "0.0"))) end
			if after then table.insert(log, tostring(after(c, h, r))) end
		else
			table.insert(log, "none " .. tostring(c == nil))
		end
		for _, l in links do l:Disconnect() end
		for i = 1, made.n do if typeof(made[i]) == "Instance" then made[i]:Destroy() end end
		SP.CharacterWalkSpeed, SP.CharacterJumpHeight, SP.CharacterMaxSlopeAngle, SP.LoadCharacterAppearance = 16, 7.2, 89, true
		task.wait(0.1)
		return (table.concat(log, "; "):gsub(p.Name, "ME"))
	end)
end
local function put(o) o.Parent = SP return o end
C("body", function() return put(body()) end)
C("body r6", function() return put(body(Enum.HumanoidRigType.R6)) end)
C("block", function() return put(block()) end)
C("block no root", function() return put(block(true)) end)
C("block no head", function() return put(block(false, true)) end)
C("block no humanoid", function() return put(block(false, false, true)) end)
C("empty model", function() local m = Instance.new("Model") m.Name = "StarterCharacter" return put(m) end)
C("folder", function() local m = Instance.new("Folder") m.Name = "StarterCharacter" return put(m) end)
C("two", function() local a, b = body(), block() b.Name = "StarterCharacter" put(a) put(b) return a, b end)
C("body with settings", function() local m = body() m.Humanoid.WalkSpeed = 30 m.Humanoid.JumpHeight = 12 m.Humanoid.MaxHealth = 250 m.Humanoid.Health = 80 m.Humanoid.MaxSlopeAngle = 40 m.Humanoid.DisplayName = "Zed" return put(m) end)
C("body under game settings", function() SP.CharacterWalkSpeed = 24 SP.CharacterJumpHeight = 9 SP.CharacterMaxSlopeAngle = 50 return put(body()) end)
C("body own speed under game settings", function() SP.CharacterWalkSpeed = 24 local m = body() m.Humanoid.WalkSpeed = 30 return put(m) end)
C("body with scripts", function() local m = body() local s = Instance.new("Script") s.Name = "Health" s.Parent = m local x = Instance.new("Folder") x.Name = "Extra" x.Parent = m return put(m) end)
C("body and character scripts", function() local f = Instance.new("Folder") f.Name = "Mine" f.Parent = SP.StarterCharacterScripts return put(body()), f end)
C("block anchored", function() local m = block() m.HumanoidRootPart.Anchored = true return put(m) end)
C("block tall", function() local m = block() m.Humanoid.HipHeight = 4 return put(m) end)
C("block turned", function() local m = block() m:PivotTo(CFrame.new(5, 5, 5) * CFrame.Angles(0, 1, 0)) return put(m) end)
C("block primary head", function() local m = block() m.PrimaryPart = m.Head return put(m) end)
C("block unarchivable", function() local m = block() m.Archivable = false return put(m) end)
C("body no appearance", function() SP.LoadCharacterAppearance = false return put(body()) end)
C("no appearance", function() SP.LoadCharacterAppearance = false end)
C("body tool", function() local m = body() local t = Instance.new("Tool") t.RequiresHandle = false t.Name = "A" t.Parent = m return put(m) end, function(c) return tostring(c:FindFirstChild("A")) .. #p.Backpack:GetChildren() end)
local function human(f) local h = Instance.new("Humanoid") h.Name = "StarterHumanoid" if f then f(h) end return put(h) end
C("humanoid", function() return human() end)
C("humanoid speed", function() return human(function(h) h.WalkSpeed = 30 h.JumpHeight = 12 h.MaxHealth = 250 h.Health = 80 h.HipHeight = 5 h.DisplayName = "Zed" h.AutoRotate = false end) end, function(_, h) return h.AutoRotate end)
C("humanoid under game settings", function() SP.CharacterWalkSpeed = 24 return human(function(h) h.WalkSpeed = 30 end) end)
C("humanoid child", function() return human(function(h) local f = Instance.new("Folder") f.Name = "Kid" f.Parent = h h:SetAttribute("a", 1) h:AddTag("tag") h.BreakJointsOnDeath = false end) end, function(_, h) return tostring(h:FindFirstChild("Kid")) .. tostring(h:GetAttribute("a")) .. tostring(h:HasTag("tag")) end)
C("humanoid r6", function() return human(function(h) h.RigType = Enum.HumanoidRigType.R6 end) end)
C("humanoid and body", function() local h = human(function(h) h.WalkSpeed = 30 end) return h, put(body()) end)
C("wrong name", function() local h = human(function(h) h.WalkSpeed = 30 end) h.Name = "Humanoid" return h end)
C("plain", function() end)
