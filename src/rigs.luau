-- Animation graph nodes' input pins, and lookups on rig descriptions, following
-- Studio's readings on 2026-12-22 where Roblox's reference leaves them open.
return function(host, env)
	local method, event = host.method, host.event
	local function text(value, n, level)
		if value == nil then
			error(`Argument {n} missing or nil`, level + 1)
		elseif type(value) == "number" then
			return tostring(value)
		elseif type(value) ~= "string" then
			error(`Unable to cast {typeof(value)} to string`, level + 1)
		end
		return value
	end

	-- A node's pins live in its hidden InputPinData, in the form Studio saves, so
	-- places, clones and clients' copies carry them: a version, a count and each name
	-- after its length. Setting NodeType to another type resets them.
	do
		local FIXED = {
			AddNode = { "Base", "Additive" },
			CompositeNode = { "Base" },
			GraphOutput = { "Pose" },
			MaskNode = { "Pose" },
			OneShotNode = { "Base", "OneShot" },
			OverNode = { "Base", "Over" },
			SpeedNode = { "Pose" },
			SubtractNode = { "A", "B" },
		}
		local function pinsOf(node)
			local ok, blob = pcall(host.rawGet, node, "InputPinData")
			local list = {}
			if not ok or type(blob) ~= "string" or #blob < 8 then
				return list
			end
			pcall(function()
				local _, count, at = string.unpack("<I4I4", blob)
				for _ = 1, count do
					local name
					name, at = string.unpack("<s4", blob, at)
					table.insert(list, name)
				end
			end)
			return list
		end
		local function store(node, list)
			local out = { string.pack("<I4I4", 1, #list) }
			for _, name in list do
				table.insert(out, string.pack("<s4", name))
			end
			host.rawSet(node, "InputPinData", table.concat(out))
			if host.replicate then
				host.replicate(node, "InputPinData")
			end
			event(node, "InputPinsChanged"):fire()
		end
		host.property("AnimationNodeDefinition", "InputPinsChanged", function(node)
			return event(node, "InputPinsChanged")
		end)
		method("AnimationNodeDefinition", "GetOrderedInputPinNames", pinsOf)
		method("AnimationNodeDefinition", "AddInputPin", function(node, pin)
			pin = text(pin, 1, 2)
			local list = pinsOf(node)
			table.insert(list, pin)
			store(node, list)
		end)
		-- Fires InputPinsChanged even when no pin has the name, as Studio does.
		method("AnimationNodeDefinition", "RemoveInputPin", function(node, pin)
			pin = text(pin, 1, 2)
			local list = pinsOf(node)
			local at = table.find(list, pin)
			if at then
				table.remove(list, at)
			end
			store(node, list)
		end)
		-- An array holding anything but strings changes nothing, and raises nothing.
		method("AnimationNodeDefinition", "SetOrderedInputPinNames", function(node, pins)
			if pins == nil then
				error("Argument 1 missing or nil", 2)
			elseif type(pins) ~= "table" then
				error(`Unable to cast {typeof(pins)} to Array`, 2)
			end
			for _, pin in pins do
				if type(pin) ~= "string" then
					return
				end
			end
			store(node, table.move(pins, 1, #pins, 1, {}))
		end)
		local types = {}
		local previous = host.deviceWrite
		host.deviceKeys.NodeType = true
		function host.deviceWrite(o, k, v)
			if k == "NodeType" and o.ClassName == "AnimationNodeDefinition" then
				types[o] = o.NodeType
			end
			return previous(o, k, v)
		end
		local after = host.afterWrite.NodeType
		host.afterWrite.NodeType = function(node, ...)
			if after then
				after(node, ...)
			end
			local old = types[node]
			types[node] = nil
			if old ~= nil and old ~= node.NodeType then
				store(node, FIXED[node.NodeType.Name] or {})
			end
		end
	end

	-- Joints by name: the standard names and the R15 body part each one moves, in any
	-- letter case.
	do
		local JOINTS = {
			"Root", "Waist", "Spine", "Chest", "Neck", "HeadBase",
			"LeftClavicle", "LeftShoulder", "LeftElbow", "LeftWrist",
			"RightClavicle", "RightShoulder", "RightElbow", "RightWrist",
			"LeftHip", "LeftKnee", "LeftAnkle", "LeftToeBase",
			"RightHip", "RightKnee", "RightAnkle", "RightToeBase",
		}
		local R15 = {
			"Root", "Waist", "Neck", "LeftShoulder", "LeftElbow", "LeftWrist", "RightShoulder", "RightElbow",
			"RightWrist", "LeftHip", "LeftKnee", "LeftAnkle", "RightHip", "RightKnee", "RightAnkle",
		}
		local R6 = { "Root", "Neck", "LeftShoulder", "RightShoulder", "LeftHip", "RightHip" }
		local byName = { lowertorso = "Root", uppertorso = "Waist", head = "Neck" }
		for _, joint in JOINTS do
			byName[string.lower(joint)] = joint
		end
		for part, joint in {
			UpperArm = "Shoulder",
			LowerArm = "Elbow",
			Hand = "Wrist",
			UpperLeg = "Hip",
			LowerLeg = "Knee",
			Foot = "Ankle",
		} do
			for _, side in { "Left", "Right" } do
				byName[string.lower(side .. part)] = side .. joint
			end
		end
		for name, list in { GetJointNames = JOINTS, GetR15JointNames = R15, GetR6JointNames = R6 } do
			method("HumanoidRigDescription", name, function()
				return table.clone(list)
			end)
		end
		method("HumanoidRigDescription", "GetJointFromName", function(rig, name)
			local joint = byName[string.lower(text(name, 1, 2))]
			return if joint then rig[joint] else nil
		end)
	end

	-- Finger controls are kept, clamped, for each finger. In Studio on 2026-12-22 they
	-- moved no joint, SetFingerTip left them as they were and GetFingerTip returned
	-- zero, as Roblox documents, so they do the same here. Other indices do nothing.
	do
		local controls = {}
		local function finger(index, level)
			if index == nil then
				error("Argument 1 missing or nil", level + 1)
			elseif type(index) ~= "number" then
				error(`Unable to cast {typeof(index)} to int`, level + 1)
			end
			index = math.floor(index)
			return if index >= 1 and index <= 5 then index else nil
		end
		local function vector(v, level)
			if v == nil then
				error("Argument 2 missing or nil", level + 1)
			elseif typeof(v) ~= "Vector3" then
				error(`Unable to cast {if type(v) == "number" then "double" else typeof(v)} to Vector3`, level + 1)
			end
			return v
		end
		method("DigitsRigDescription", "GetFingerControl", function(rig, index)
			index = finger(index, 2)
			return if index and controls[rig] then controls[rig][index] or Vector3.zero else Vector3.zero
		end)
		method("DigitsRigDescription", "SetFingerControl", function(rig, index, v)
			index, v = finger(index, 2), vector(v, 2)
			if index then
				controls[rig] = controls[rig] or {}
				controls[rig][index] =
					Vector3.new(math.clamp(v.X, 0, 1), math.clamp(v.Y, -1, 1), math.clamp(v.Z, -1, 1))
			end
		end)
		method("DigitsRigDescription", "GetFingerTip", function(_, index)
			finger(index, 2)
			return Vector3.zero
		end)
		method("DigitsRigDescription", "SetFingerTip", function(_, index, point)
			finger(index, 2)
			vector(point, 2)
		end)
	end
end
