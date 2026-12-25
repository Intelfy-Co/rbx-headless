-- A Humanoid's limbs, accessories by its methods, and the joints
-- BuildRigFromAttachments and ReplaceBodyPartR15 make, as Studio showed on 2026-12-25.
return function(host, env)
	local method = host.method
	local R15 = Enum.HumanoidRigType.R15

	---- Limbs, told by name alone, whatever the class
	local LIMBS = {
		Head = "Head",
		UpperTorso = "Torso",
		LowerTorso = "Torso",
		Torso = "Torso",
		["Left Arm"] = "LeftArm",
		["Right Arm"] = "RightArm",
		["Left Leg"] = "LeftLeg",
		["Right Leg"] = "RightLeg",
	}
	for _, side in { "Left", "Right" } do
		for _, piece in { "UpperArm", "LowerArm", "Hand" } do
			LIMBS[side .. piece] = side .. "Arm"
		end
		for _, piece in { "UpperLeg", "LowerLeg", "Foot" } do
			LIMBS[side .. piece] = side .. "Leg"
		end
	end
	local PARTS = {}
	for _, item in Enum.BodyPartR15:GetEnumItems() do
		if item ~= Enum.BodyPartR15.Unknown then
			PARTS[if item == Enum.BodyPartR15.RootPart then "HumanoidRootPart" else item.Name] = item
		end
	end
	method("Humanoid", "GetLimb", function(h, part)
		if part == nil then
			error("GetLimb must be passed a non-nil part.", 0)
		elseif part:IsA("BasePart") and part.Parent ~= h.Parent then
			error("Part is not a child of Humanoid", 0)
		end
		local limb = part.Parent == h.Parent and LIMBS[part.Name]
		return if limb then Enum.Limb[limb] else Enum.Limb.Unknown
	end)
	method("Humanoid", "GetBodyPartR15", function(h, part)
		if part == nil then
			error("GetBodyPartR15 must be passed a non-nil part.", 0)
		elseif typeof(part) ~= "Instance" then
			error(`Unable to cast {typeof(part)} to Instance`, 2)
		elseif part.Parent ~= h.Parent then
			error("Part does not have the same parent as Humanoid", 0)
		end
		return PARTS[part.Name] or Enum.BodyPartR15.Unknown
	end)

	---- Accessories: every Accoutrement of the humanoid's parent, Hats too
	method("Humanoid", "GetAccessories", function(h)
		local list = {}
		for _, child in if h.Parent then h.Parent:GetChildren() else {} do
			if child:IsA("Accoutrement") then
				table.insert(list, child)
			end
		end
		return list
	end)
	method("Humanoid", "RemoveAccessories", function(h)
		for _, accessory in h:GetAccessories() do
			accessory:Destroy()
		end
	end)

	---- The rig's joints
	-- Upper angle, lowest and highest twist, and friction by the mass of the joint's
	-- outer part. Any other joint but the Root turns freely.
	local LIMITS = {
		Neck = { 45, -40, 40, 48.78413 },
		Waist = { 20, -40, 20, 17.472995 },
		Shoulder = { 110, -85, 85, 54.994474 },
		Elbow = { 20, 5, 120, 71.22866 },
		Wrist = { 30, -10, 10, 72.32482 },
		Hip = { 40, -5, 80, 26.075598 },
		Knee = { 5, -120, -5, 76.465 },
		Ankle = { 10, -10, 10, 114.49064 },
	}
	for _, name in { "Shoulder", "Elbow", "Wrist", "Hip", "Knee", "Ankle" } do
		LIMITS["Left" .. name], LIMITS["Right" .. name], LIMITS[name] = LIMITS[name], LIMITS[name], nil
	end
	-- The body parts that never hit each other, each pair's constraint in the first.
	local APART = { { "Head", "HumanoidRootPart" }, { "UpperTorso", "HumanoidRootPart" }, { "LeftUpperLeg", "RightUpperLeg" } }
	for _, side in { "Left", "Right" } do
		for _, pair in {
			{ "Head", side .. "UpperArm" },
			{ "UpperTorso", side .. "UpperLeg" },
			{ "UpperTorso", side .. "LowerLeg" },
			{ "UpperTorso", side .. "LowerArm" },
			{ "LowerTorso", side .. "UpperArm" },
			{ "LowerTorso", side .. "LowerLeg" },
			{ side .. "UpperArm", side .. "Hand" },
			{ side .. "UpperLeg", side .. "Foot" },
		} do
			table.insert(APART, pair)
		end
	end
	-- How a shoulder's ball socket is turned, in the torso and in the arm.
	local TURNS = {
		LeftShoulder = { CFrame.new(0, 0, 0, -1, 0, 0, 0, 1, 0, 0, 0, -1), CFrame.new(0, 0, 0, 0, -1, 0, -1, 0, 0, 0, 0, -1) },
		RightShoulder = { CFrame.new(), CFrame.new(0, 0, 0, 0, 1, 0, -1, 0, 0, 0, 0, 1) },
	}
	local function friction(ball, name)
		local part, limit = ball.Parent, LIMITS[name]
		local most = if limit and not part.Massless then limit[4] * host.ownMass(part, true) else 0
		if math.abs(ball.MaxFrictionTorque - most) > 1e-4 then
			ball.MaxFrictionTorque = most
		end
	end
	-- After the body's parts changed size.
	function host.rigFriction(model)
		for _, part in model:GetChildren() do
			for _, ball in if part:IsA("BasePart") then part:GetChildren() else {} do
				if ball:IsA("BallSocketConstraint") then
					local name = string.match(ball.Name, "^(.+)BallSocket$")
					if name and LIMITS[name] then
						friction(ball, name)
					end
				end
			end
		end
	end
	local function turned(attachment, cf)
		local inner = attachment:FindFirstChild("JointRotation")
		if not inner then
			inner = Instance.new("Attachment")
			inner.Name, inner.CFrame, inner.Parent = "JointRotation", cf, attachment
		end
		return inner
	end
	-- Joints already there, by name, are set right again, but not switched on.
	local function join(name, from, to, a0, a1, modern)
		local joint = to:FindFirstChild(name) or from:FindFirstChild(name)
		local fresh = not joint
		if fresh then
			joint = Instance.new(if modern then "AnimationConstraint" else "Motor6D")
			joint.Name = name
		end
		if joint:IsA("AnimationConstraint") then
			joint.IsKinematic, joint.MaxForce, joint.MaxTorque = true, 0, 3000
			joint.Attachment0, joint.Attachment1 = a0, a1
		elseif joint:IsA("Motor6D") then
			joint.Part0, joint.Part1, joint.C0, joint.C1 = from, to, a0.CFrame, a1.CFrame
		end
		if fresh then
			joint.Parent = to
		end
		if not modern or name == "Root" then
			return
		end
		local ball = to:FindFirstChild(name .. "BallSocket")
		if not (ball and ball:IsA("BallSocketConstraint")) then
			ball = Instance.new("BallSocketConstraint")
			ball.Name = name .. "BallSocket"
		end
		local limit, turn = LIMITS[name], TURNS[name]
		ball.LimitsEnabled, ball.TwistLimitsEnabled = limit ~= nil, limit ~= nil
		if limit then
			ball.UpperAngle, ball.TwistLowerAngle, ball.TwistUpperAngle = limit[1], limit[2], limit[3]
		end
		ball.Attachment0 = if turn then turned(a0, turn[1]) else a0
		ball.Attachment1 = if turn then turned(a1, turn[2]) else a1
		if ball.Parent ~= to then
			ball.Parent = to
		end
		friction(ball, name)
	end
	local function rigAttachments(part)
		local found = {}
		for _, child in part:GetChildren() do
			if child:IsA("Attachment") and child.Name:find("RigAttachment$") then
				found[child.Name] = child
			end
		end
		for _, child in part:GetChildren() do
			if child:IsA("Bone") then
				for _, inner in child:GetDescendants() do
					if inner:IsA("Attachment") and inner.Name:find("RigAttachment$") then
						found[inner.Name] = inner
					end
				end
			end
		end
		return found
	end
	-- From the root out, each rig attachment joins its part to the one that has its
	-- namesake. With the avatar joint upgrade off, the joints are Motor6Ds alone.
	local function buildRig(h)
		local model = h.Parent
		local root = model and model:FindFirstChild("HumanoidRootPart")
		if not root then
			error("Humanoid has no HumanoidRootPart.", 0)
		end
		local modern = host.avatarJointUpgrade()
		local parts, visited = {}, {}
		for _, o in model:GetDescendants() do
			if o:IsA("BasePart") then
				table.insert(parts, o)
			end
		end
		local function walk(part)
			visited[part] = true
			local mine, names = rigAttachments(part), {}
			for name in mine do
				table.insert(names, name)
			end
			table.sort(names)
			for _, name in names do
				for _, other in parts do
					local twin = not visited[other] and other:FindFirstChild(name)
					if twin and twin:IsA("Attachment") then
						join(string.sub(name, 1, -14), part, other, mine[name], twin, modern)
						walk(other)
						break
					end
				end
			end
		end
		walk(root)
		for _, pair in if modern then APART else {} do
			local a, b = model:FindFirstChild(pair[1]), model:FindFirstChild(pair[2])
			if a and b and a:IsA("BasePart") and b:IsA("BasePart") then
				local name = pair[2] .. "NoCollision"
				local c = a:FindFirstChild(name)
				local fresh = not (c and c:IsA("NoCollisionConstraint"))
				if fresh then
					c = Instance.new("NoCollisionConstraint")
					c.Name = name
				end
				c.Part0, c.Part1 = a, b
				if fresh then
					c.Parent = a
				end
			end
		end
		if h.AutomaticScalingEnabled then
			if h.RigType == R15 then
				host.refit(h)
			else
				local hip = host.presetHip(model)
				if hip then
					h.HipHeight = hip
				end
			end
		end
	end
	method("Humanoid", "BuildRigFromAttachments", function(h)
		buildRig(h)
	end)
	-- The new part joins the body under its own name, the old one goes, even when it is
	-- the same, and the rig is built again: only a part with the right rig attachment is
	-- joined, and without a root part that fails.
	method("Humanoid", "ReplaceBodyPartR15", function(h, which, part)
		if typeof(which) ~= "EnumItem" or which.EnumType ~= Enum.BodyPartR15 then
			error(`Unable to cast {typeof(which)} to BodyPartR15`, 2)
		elseif typeof(part) ~= "Instance" or not part:IsA("BasePart") then
			error("ReplaceBodyPartR15 must be passed a non-nil BasePart.", 0)
		end
		local model = h.Parent
		local name = if which == Enum.BodyPartR15.RootPart then "HumanoidRootPart" else which.Name
		local old = which ~= Enum.BodyPartR15.Unknown and model and model:FindFirstChild(name)
		if not old or not old:IsA("BasePart") then
			return false
		end
		part.Parent = model
		host.bodyPartSwapped(h, old, part)
		old:Destroy()
		buildRig(h)
		host.sizeAgain(h)
		return true
	end)
end
