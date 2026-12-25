-- Studio's default bodies, from src/bodies.txt: what CreateHumanoidModelFromDescription
-- made of an empty HumanoidDescription on 2026-12-22, with the R15 parts as they are
-- before scaling. Each line is a depth, a class, a name and properties, in the order
-- Studio lists the children.
return function(host, _, text)
	local V, CF = Vector3.new, CFrame.new
	local function read(value)
		local kind, list = string.match(value, "^(%u%u?)%((.*)%)$")
		if kind then
			local n = {}
			for x in string.gmatch(list, "[^,]+") do
				table.insert(n, tonumber(x))
			end
			return if kind == "V" then V(table.unpack(n)) else CF(table.unpack(n))
		end
		local enum, item = string.match(value, "^Enum%.(%w+)%.(%w+)$")
		if enum then
			return Enum[enum][item]
		elseif value == "true" or value == "false" then
			return value == "true"
		end
		return tonumber(value) or value
	end
	-- [rig name] = lines
	local bodies, current, headMesh = {}, nil, nil
	for line in string.gmatch(text, "[^\n]+") do
		local rig = string.match(line, "^# (%w+)$")
		if rig then
			current = {}
			bodies[rig] = current
		else
			local fields = string.split(line, "\t")
			local item = { depth = tonumber(fields[1]), class = fields[2], name = fields[3], set = {} }
			for i = 4, #fields do
				local key, value = string.match(fields[i], "^(%w+)=(.*)$")
				item.set[key] = read(value)
			end
			table.insert(current, item)
			if item.class == "MeshPart" and item.name == "Head" then
				headMesh = item.set.MeshId
			end
		end
	end
	-- Studio keeps the size and place each part and attachment had before scaling.
	local function original(parent, name, value)
		local v = Instance.new("Vector3Value")
		v.Name, v.Value, v.Parent = name, value, parent
	end
	-- The joints' and constraints' ends: a part by name, or the attachments of a rig
	-- attachment pair, which a shoulder's ball socket turns on their JointRotation.
	local rests = {}
	local JOINTS = { Motor6D = true, NoCollisionConstraint = true }
	local function build(kind, joints)
		local m = Instance.new("Model")
		m.Name = "Player"
		local at, parts, links = { [0] = m }, {}, {}
		for _, item in bodies[kind.Name] do
			local class, set = item.class, item.set
			if class == "Humanoid" then
				local h = Instance.new("Humanoid")
				h.RigType = kind
				h.Jump = false
				h.WalkSpeed = 16
				h.MaxHealth = 100
				h.Health = 100
				h.JumpPower = 50
				h.AutoRotate = true
				if kind == Enum.HumanoidRigType.R6 then
					h.HipHeight = 0
				end
				host.newStatus(h)
				Instance.new("Animator").Parent = h
				h.Parent = m
				continue
			elseif class == "Animate" then
				host.animateScript(kind).Parent = m
				continue
			end
			local modern = class == "AnimationConstraint" or class == "BallSocketConstraint" or class == "NoCollisionConstraint"
			local turned = class == "Attachment" and item.name == "JointRotation"
			if not joints and (class == "BallSocketConstraint" or class == "NoCollisionConstraint" or turned) then
				continue
			end
			local o = Instance.new(if modern and not joints then "Motor6D" else class)
			o.Name = item.name
			at[item.depth] = o
			for key, value in set do
				if key == "Part0" or key == "Part1" then
					continue
				elseif key == "FormFactor" then
					host.rawSet(o, key, value)
				elseif key == "Original" then
					original(o, "OriginalPosition", value)
				elseif joints or class ~= "AnimationConstraint" then
					o[key] = value
				end
			end
			if o:IsA("BasePart") then
				parts[item.name] = o
				rests[kind.Name .. item.name] = set.CFrame
				if class == "MeshPart" then
					o.MeshSize = set.Size
				end
			elseif class == "Vector3Value" then
				o.Value = at[item.depth - 1].Size
			end
			if set.Part0 or class == "BallSocketConstraint" then
				table.insert(links, { o, item })
			end
			o.Parent = at[item.depth - 1]
			if kind == Enum.HumanoidRigType.R15 then
				if class == "Attachment" and not set.Original then
					original(o, "OriginalPosition", if turned then o.Parent.Position else o.Position)
				end
			end
		end
		-- Ball sockets come right after their joints and share their parts.
		local p0, p1
		for _, link in links do
			local o, item = link[1], link[2]
			if item.set.Part0 then
				p0, p1 = parts[string.sub(item.set.Part0, 2)], parts[string.sub(item.set.Part1, 2)]
			end
			if JOINTS[item.class] then
				o.Part0, o.Part1 = p0, p1
				continue
			end
			local name = string.gsub(item.name, "BallSocket$", "") .. "RigAttachment"
			local a0, a1 = p0:FindFirstChild(name), p1:FindFirstChild(name)
			if o:IsA("Motor6D") then
				o.Part0, o.Part1, o.C0, o.C1 = p0, p1, a0.CFrame, a1.CFrame
				continue
			elseif item.class == "BallSocketConstraint" then
				a0, a1 = a0:FindFirstChild("JointRotation") or a0, a1:FindFirstChild("JointRotation") or a1
			end
			o.Attachment0, o.Attachment1 = a0, a1
		end
		-- With Motor6Ds, the parts' original sizes come after the joints.
		if not joints then
			for _, part in parts do
				local size = part:FindFirstChild("OriginalSize")
				if size then
					size.Parent = nil
					size.Parent = part
				end
			end
		end
		m.PrimaryPart = if kind == Enum.HumanoidRigType.R6 then parts.Head else parts.HumanoidRootPart
		return m
	end
	-- A new body of a rig, its Humanoid and its parts by name. `joints` is whether the
	-- avatar joint upgrade is on; else R15 joints are Motor6Ds. Bodies are clones of
	-- one built the first time.
	local built = {}
	function host.newBody(kind, joints)
		local key = kind.Name .. tostring(joints)
		built[key] = built[key] or build(kind, joints)
		local m, parts = host.cloneWhole(built[key]), {}
		for _, part in m:GetChildren() do
			if part:IsA("BasePart") then
				parts[part.Name] = part
			end
		end
		return m, m:FindFirstChildOfClass("Humanoid"), parts
	end
	function host.isDefaultHead(part)
		return part.Name == "Head" and host.rawGet(part, "MeshId") == headMesh
	end
	-- CreateHumanoidModelFromDescription leaves the parts where they were before
	-- scaling: they take their places by the joints once in a world.
	function host.restBody(kind, parts)
		for name, part in parts do
			part.CFrame = rests[kind.Name .. name]
		end
	end

	-- A BodyColors in a model with a Humanoid colors all the body's limbs when it comes
	-- into the model and when any of its colors is set, in or out of the world.
	local LIMBS = {
		R6 = { Head = "HeadColor3", Torso = "TorsoColor3" },
		R15 = { Head = "HeadColor3", UpperTorso = "TorsoColor3", LowerTorso = "TorsoColor3" },
	}
	for _, side in { "Left", "Right" } do
		LIMBS.R6[side .. " Arm"], LIMBS.R6[side .. " Leg"] = side .. "ArmColor3", side .. "LegColor3"
		for _, name in { "UpperArm", "LowerArm", "Hand" } do
			LIMBS.R15[side .. name] = side .. "ArmColor3"
		end
		for _, name in { "UpperLeg", "LowerLeg", "Foot" } do
			LIMBS.R15[side .. name] = side .. "LegColor3"
		end
	end
	local function paint(colors)
		local model = colors.Parent
		local h = model and model:IsA("Model") and model:FindFirstChildOfClass("Humanoid")
		if not h then
			return
		end
		for name, key in LIMBS[h.RigType.Name] do
			local part = model:FindFirstChild(name)
			if part and part:IsA("BasePart") then
				part.Color = colors[key]
			end
		end
	end
	local function after(key)
		local previous = host.afterWrite[key]
		host.afterWrite[key] = function(o, ...)
			if previous then
				previous(o, ...)
			end
			if o.ClassName == "BodyColors" and not host.replicating then
				paint(o)
			end
		end
	end
	for _, key in { "Head", "Torso", "LeftArm", "RightArm", "LeftLeg", "RightLeg" } do
		after(key .. "Color3")
	end
	after("Parent")
end
