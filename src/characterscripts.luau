-- The scripts Roblox gives each character in Play: an Animate LocalScript and a
-- Health Script, unless StarterCharacterScripts holds an instance of that name.
-- Animate's values are those of Roblox's default script for the rig; its source
-- is the simulator's own, following what Roblox's does.
return function(host)
	local STANDARD = "http://www.roblox.com/asset/?id="
	-- Each value, its animations as {name, id, weight}. A weight of nil has no
	-- Weight NumberValue. The last is how fast it goes along, which Roblox keeps as an
	-- attribute of the R15 walk and run.
	local R15 = {
		{ "mood", { { "Animation1", 14366558676 } } },
		{ "cheer", { { "CheerAnim", 507770677 } } },
		{ "climb", { { "ClimbAnim", 507765644 } } },
		{ "dance", { { "Animation1", 507771019, 10 }, { "Animation2", 507771955, 10 }, { "Animation3", 507772104, 10 } } },
		{ "dance2", { { "Animation1", 507776043, 10 }, { "Animation2", 507776720, 10 }, { "Animation3", 507776879, 10 } } },
		{ "dance3", { { "Animation1", 507777268, 10 }, { "Animation2", 507777451, 10 }, { "Animation3", 507777623, 10 } } },
		{ "fall", { { "FallAnim", 507767968 } } },
		{ "idle", { { "Animation1", 507766388, 9 }, { "Animation2", 507766666, 1 } } },
		{ "jump", { { "JumpAnim", 507765000 } } },
		{ "laugh", { { "LaughAnim", 507770818 } } },
		{ "point", { { "PointAnim", 507770453 } } },
		{ "run", { { "RunAnim", 913376220, nil, 12.8 } } },
		{ "sit", { { "SitAnim", 2506281703 } } },
		{ "swim", { { "Swim", 913384386 } } },
		{ "swimidle", { { "SwimIdle", 913389285 } } },
		{ "toollunge", { { "ToolLungeAnim", 522638767 } } },
		{ "toolnone", { { "ToolNoneAnim", 507768375 } } },
		{ "toolslash", { { "ToolSlashAnim", 522635514 } } },
		{ "walk", { { "WalkAnim", 913402848, nil, 6.4 } } },
		{ "wave", { { "WaveAnim", 507770239 } } },
	}
	local R6 = {
		{ "idle", { { "Animation1", 180435571, 9 }, { "Animation2", 180435792, 1 } } },
		{ "walk", { { "WalkAnim", 180426354 } } },
		{ "run", { { "RunAnim", 180426354 } } },
		{ "jump", { { "JumpAnim", 125750702 } } },
		{ "climb", { { "ClimbAnim", 180436334 } } },
		{ "toolnone", { { "ToolNoneAnim", 182393478 } } },
		{ "fall", { { "FallAnim", 180436148 } } },
		{ "sit", { { "SitAnim", 178130996 } } },
	}

	-- The default scripts' animations play without fixtures and are not reported
	-- as missing, so a place that keeps them passes --strict.
	local DEFAULT = {}
	for _, rig in { R15, R6 } do
		for _, entry in rig do
			for _, a in entry[2] do
				DEFAULT[a[2]] = true
			end
		end
	end
	function host.defaultAnimation(animation)
		local id = typeof(animation) == "Instance" and animation:IsA("Animation") and animation.AnimationId
		return id and DEFAULT[tonumber(string.match(id, "%d+$") or "")] == true or false
	end

	-- Runs on the owning client. Every 0.1 seconds, the step of Roblox's Animate
	-- loop, it reads the Humanoid's state and move speed and plays the matching
	-- animation from its values, picked at random by weight, as Roblox's script
	-- does. Changed values apply from the next animation it picks.
	local ANIMATE = [==[
local Character = script.Parent
local Humanoid = Character:FindFirstChild("Humanoid")
if not Humanoid then
	return
end
local animator = Humanoid:WaitForChild("Animator")
local S = Enum.HumanoidStateType
local EMOTES = { wave = false, point = false, dance = true, dance2 = true, dance3 = true, laugh = false, cheer = false }
local loaded = {}
local current, currentAnim, currentName, runTrack = nil, nil, "", nil
local toolTrack, toolAnim = nil, nil
local emoting = false
local pose = "Standing"

local function heightScale()
	if not Humanoid.AutomaticScalingEnabled then
		return 1
	end
	local scale = Humanoid.HipHeight / 2
	local damp = script:FindFirstChild("ScaleDampeningPercent")
	if damp and damp:IsA("NumberValue") then
		scale = 1 + (Humanoid.HipHeight - 2) * damp.Value / 2
	end
	return if scale > 0 then scale else 1
end

local function track(animation)
	local entry = loaded[animation]
	if not entry or entry.id ~= animation.AnimationId then
		entry = { id = animation.AnimationId, track = animator:LoadAnimation(animation) }
		loaded[animation] = entry
	end
	return entry.track
end

-- One of a value's animations, at random by their Weight values.
local function roll(name)
	local value = script:FindFirstChild(name)
	if not value then
		return nil
	end
	local choices, total = {}, 0
	for _, child in value:GetChildren() do
		if child:IsA("Animation") then
			local weight = child:FindFirstChild("Weight")
			local w = if weight and weight:IsA("NumberValue") then weight.Value else 1
			table.insert(choices, { child, w })
			total += w
		end
	end
	if #choices == 0 then
		return nil
	end
	local pick = math.random() * total
	for _, choice in choices do
		pick -= choice[2]
		if pick <= 0 then
			return choice[1]
		end
	end
	return choices[#choices][1]
end

local function stopAll()
	for _, t in { current, runTrack, toolTrack } do
		t:Stop(0)
	end
	current, currentAnim, currentName, runTrack, toolTrack, toolAnim = nil, nil, "", nil, nil, nil
	emoting = false
end

local function switch(animation, name, fade)
	if animation == currentAnim then
		return
	end
	if current then
		current:Stop(fade)
	end
	if runTrack then
		runTrack:Stop(fade)
		runTrack = nil
	end
	current, currentAnim, currentName = track(animation), animation, name
	current:Play(fade)
	if name == "walk" then
		local run = roll("run")
		if run then
			runTrack = track(run)
			runTrack:Play(fade)
		end
	end
end

local function play(name, fade)
	local animation = roll(name)
	if animation then
		switch(animation, name, fade)
		emoting = false
	end
end

-- A value's animation, unless one of its animations already plays.
local function keep(name, fade)
	if currentName ~= name or emoting then
		play(name, fade)
	end
end

-- The walk and run tracks blend by speed, 1 being 16 studs a second, as Roblox's
-- script blends them.
local function setRunSpeed(speed)
	local runSpeed = speed / 16 * 1.25 / heightScale()
	local walkWeight, runWeight, warp = 0.0001, 0.0001, 1
	if runSpeed <= 0.5 then
		walkWeight, warp = 1, runSpeed / 0.5
	elseif runSpeed < 1 then
		runWeight = (runSpeed - 0.5) / 0.5
		walkWeight = 1 - runWeight
	else
		runWeight, warp = 1, runSpeed
	end
	current:AdjustWeight(walkWeight)
	current:AdjustSpeed(warp)
	if runTrack then
		runTrack:AdjustWeight(runWeight)
		runTrack:AdjustSpeed(warp)
	end
end

script:WaitForChild("PlayEmote").OnInvoke = function(emote)
	if pose ~= "Standing" then
		return
	end
	if EMOTES[emote] ~= nil then
		play(emote, 0.1)
		emoting = true
		return true, current
	elseif typeof(emote) == "Instance" and emote:IsA("Animation") then
		switch(emote, emote.Name, 0.1)
		emoting = true
		return true, current
	end
	return false
end

play("idle", 0.1)
local last = Humanoid:GetState()
local jumpTime = 0
-- A jump is brief, so the Jumping event starts the jump animation, as Roblox's
-- script does.
Humanoid.Jumping:Connect(function(active)
	if active and pose ~= "Dead" then
		play("jump", 0.1)
		jumpTime = 0.31
		pose = "Jumping"
	end
end)
while true do
	local dt = task.wait(0.1)
	if not (Character.Parent and Humanoid.Parent) then
		break
	end
	jumpTime -= dt
	local s = Humanoid:GetState()
	local speed = Humanoid.MoveDirection.Magnitude * Humanoid.WalkSpeed
	if s == S.Dead or s == S.GettingUp or s == S.FallingDown or s == S.PlatformStanding or s == S.Ragdoll or s == S.Physics then
		if pose ~= "Dead" then
			stopAll()
		end
		pose = "Dead"
	elseif s == S.Jumping then
		if last ~= S.Jumping then
			play("jump", 0.1)
			jumpTime = 0.31
		end
		pose = "Jumping"
	elseif s == S.Freefall then
		if jumpTime <= 0 then
			keep("fall", 0.2)
		end
		pose = "FreeFall"
	elseif s == S.Climbing then
		keep("climb", 0.1)
		current:AdjustSpeed(speed / heightScale() / 5)
		pose = "Climbing"
	elseif s == S.Seated then
		keep("sit", 0.5)
		pose = "Seated"
	elseif s == S.Swimming then
		speed /= heightScale()
		if speed > 1 then
			keep("swim", 0.4)
			current:AdjustSpeed(speed / 10)
			pose = "Swimming"
		else
			keep("swimidle", 0.4)
			pose = "Standing"
		end
	elseif speed > 0.75 * heightScale() then
		keep("walk", 0.2)
		if currentName == "walk" then
			setRunSpeed(speed)
		end
		pose = "Running"
	else
		if not emoting and currentName ~= "idle" then
			play("idle", 0.2)
		end
		pose = "Standing"
	end
	last = s
	-- A held tool with a handle plays toolnone.
	local tool = Character:FindFirstChildOfClass("Tool")
	if tool and tool:FindFirstChild("Handle") and pose ~= "Dead" then
		local animation = roll("toolnone")
		if animation and animation ~= toolAnim then
			if toolTrack then
				toolTrack:Stop(0)
			end
			toolAnim, toolTrack = animation, track(animation)
			toolTrack.Priority = Enum.AnimationPriority.Idle
			toolTrack:Play(0.1)
		end
	elseif toolTrack then
		toolTrack:Stop(0)
		toolTrack, toolAnim = nil, nil
	end
end
]==]

	-- Regenerates the Humanoid by 1% of its MaxHealth a second, in one-second steps,
	-- as Roblox's default Health script does.
	local HEALTH = [==[
local Humanoid = script.Parent:FindFirstChild("Humanoid")
if not Humanoid then
	return
end
while true do
	while Humanoid.Health < Humanoid.MaxHealth do
		local dt = wait(1)
		Humanoid.Health = math.min(Humanoid.Health + dt * 0.01 * Humanoid.MaxHealth, Humanoid.MaxHealth)
	end
	Humanoid.HealthChanged:Wait()
end
]==]

	local function animate(rig)
		local script = Instance.new("LocalScript")
		script.Name = "Animate"
		script.Source = ANIMATE
		local function extra(class, name, value)
			local o = Instance.new(class)
			o.Name = name
			if value then
				o.Value = value
			end
			o.Parent = script
		end
		local r6 = rig == Enum.HumanoidRigType.R6
		for i, entry in if r6 then R6 else R15 do
			if i == 2 and not r6 then
				extra("NumberValue", "ScaleDampeningPercent", 1)
			end
			local value = Instance.new("StringValue")
			value.Name = entry[1]
			for _, a in entry[2] do
				local animation = Instance.new("Animation")
				animation.Name = a[1]
				animation.AnimationId = STANDARD .. a[2]
				if a[3] then
					local weight = Instance.new("NumberValue")
					weight.Name = "Weight"
					weight.Value = a[3]
					weight.Parent = animation
				end
				if a[4] then
					animation:SetAttribute("LinearVelocity", Vector2.new(0, a[4]))
				end
				animation.Parent = value
			end
			value.Parent = script
		end
		extra("BindableFunction", "PlayEmote")
		if r6 then
			extra("NumberValue", "ScaleDampeningPercent", 1)
		end
		return script
	end
	host.animateScript = animate

	-- Adds the defaults StarterCharacterScripts does not replace to a character.
	function host.defaultCharacterScripts(model, starter)
		local h = model:FindFirstChildOfClass("Humanoid")
		if not (starter and starter:FindFirstChild("Animate")) and not model:FindFirstChild("Animate") then
			animate(if h then h.RigType else Enum.HumanoidRigType.R15).Parent = model
		end
		if not (starter and starter:FindFirstChild("Health")) and not model:FindFirstChild("Health") then
			local health = Instance.new("Script")
			health.Name = "Health"
			health.Source = HEALTH
			health.Parent = model
		end
	end
end
