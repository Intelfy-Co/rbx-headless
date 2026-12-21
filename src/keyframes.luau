-- Keyframe sequences. KeyframeSequence, Keyframe and Pose list and parent their
-- keyframes, poses and markers, as Studio does. KeyframeSequenceProvider builds
-- sequences from the headless.animations fixtures, and registers sequences under
-- temporary IDs that Animator:LoadAnimation plays: a hash of the sequence's
-- content from RegisterKeyframeSequence, or active://N from
-- RegisterActiveKeyframeSequence, which follows later edits.
return function(host, env)
	local method, headless = host.method, env.headless

	local function shown(v)
		return if type(v) == "number" then "double" else typeof(v)
	end
	local function instanceArg(v)
		if v ~= nil and typeof(v) ~= "Instance" then
			error(`Unable to cast {shown(v)} to Instance`, 3)
		end
		return v
	end
	-- Adding parents any instance, as Roblox documents; removing unparents only a child.
	local function adder(class, name)
		method(class, name, function(o, child)
			child = instanceArg(child)
			if child then
				child.Parent = o
			end
		end)
	end
	local function remover(class, name)
		method(class, name, function(o, child)
			child = instanceArg(child)
			if child and child.Parent == o then
				child.Parent = nil
			end
		end)
	end
	local function lister(class, name, kind)
		method(class, name, function(o)
			local list = {}
			for _, child in o:GetChildren() do
				if child:IsA(kind) then
					table.insert(list, child)
				end
			end
			return list
		end)
	end
	adder("KeyframeSequence", "AddKeyframe")
	remover("KeyframeSequence", "RemoveKeyframe")
	lister("KeyframeSequence", "GetKeyframes", "Keyframe")
	adder("Keyframe", "AddPose")
	remover("Keyframe", "RemovePose")
	lister("Keyframe", "GetPoses", "Pose")
	adder("Keyframe", "AddMarker")
	remover("Keyframe", "RemoveMarker")
	lister("Keyframe", "GetMarkers", "KeyframeMarker")
	adder("Pose", "AddSubPose")
	remover("Pose", "RemoveSubPose")
	lister("Pose", "GetSubPoses", "Pose")

	-- A sequence as an animation fixture: each keyframe's Poses, nested or not, pose
	-- the joints named after them, its markers fire at its time, and the sequence lasts
	-- until its last keyframe.
	local function clipOf(seq)
		local keyframes, markers, length = {}, {}, 0
		for _, k in seq:GetChildren() do
			if not k:IsA("Keyframe") then
				continue
			end
			local poses = {}
			local function walk(parent)
				for _, p in parent:GetChildren() do
					if p:IsA("Pose") then
						poses[p.Name] = { CFrame = p.CFrame, EasingStyle = p.EasingStyle, EasingDirection = p.EasingDirection }
						walk(p)
					end
				end
			end
			walk(k)
			table.insert(keyframes, { name = k.Name, time = k.Time, poses = poses })
			for _, m in k:GetChildren() do
				if m:IsA("KeyframeMarker") then
					table.insert(markers, { name = m.Name, time = k.Time, value = m.Value })
				end
			end
			length = math.max(length, k.Time)
		end
		table.sort(keyframes, function(a, b)
			return a.time < b.time
		end)
		return { length = length, looped = seq.Loop, priority = seq.Priority, keyframes = keyframes, markers = markers }
	end
	-- Registered IDs: a hash holds a copy of the sequence, active://N the sequence.
	local registered, active = {}, 0
	function host.registeredClip(id)
		local seq = registered[id]
		return if seq then clipOf(seq) else nil
	end
	local function serialize(seq)
		local parts = { seq.Name, tostring(seq.Loop), tostring(seq.Priority) }
		local function walk(o, depth)
			for _, child in o:GetChildren() do
				local line = `{depth}:{child.ClassName}:{child.Name}`
				if child:IsA("Keyframe") then
					line ..= `:{child.Time}`
				elseif child:IsA("Pose") then
					line ..= `:{tostring(child.CFrame)}:{child.EasingStyle}:{child.EasingDirection}:{child.Weight}`
				elseif child:IsA("KeyframeMarker") then
					line ..= `:{child.Value}`
				end
				table.insert(parts, line)
				walk(child, depth + 1)
			end
		end
		walk(seq, 1)
		return table.concat(parts, "\n")
	end
	local function hash(text)
		local digest = host.hashBytes(text, "Md5")
		return (string.gsub(digest, ".", function(c)
			return string.format("%02x", string.byte(c))
		end))
	end
	-- Anything other than a KeyframeSequence registers as an empty one, without an
	-- error, as in Studio.
	local function sequenceArg(v)
		v = instanceArg(v)
		return if v and v:IsA("KeyframeSequence") then v else Instance.new("KeyframeSequence")
	end
	method("KeyframeSequenceProvider", "RegisterKeyframeSequence", function(_, seq)
		seq = sequenceArg(seq)
		local id = hash(serialize(seq))
		registered[id] = seq:Clone()
		return id
	end)
	method("KeyframeSequenceProvider", "RegisterActiveKeyframeSequence", function(_, seq)
		seq = sequenceArg(seq)
		local id = `active://{active}`
		active += 1
		registered[id] = seq
		return id
	end)

	-- A fixture as a KeyframeSequence: a Keyframe for each keyframe, with a Pose for
	-- each pose directly under it, and markers on the keyframe at their time, or on a
	-- new one there.
	local function sequenceOf(data)
		local seq = Instance.new("KeyframeSequence")
		seq.Loop = data.looped == true
		if typeof(data.priority) == "EnumItem" then
			seq.Priority = data.priority
		end
		local at = {}
		local function keyframe(time, name)
			local k = Instance.new("Keyframe")
			k.Name, k.Time, k.Parent = name or "Keyframe", time, seq
			at[time] = at[time] or k
			return k
		end
		for _, entry in data.keyframes or {} do
			local k = keyframe(entry.time or 0, entry.name)
			for name, pose in entry.poses or {} do
				local p = Instance.new("Pose")
				p.Name = name
				if typeof(pose) == "CFrame" then
					p.CFrame = pose
				elseif type(pose) == "table" then
					p.CFrame = pose.CFrame or CFrame.identity
					p.EasingStyle = pose.EasingStyle or Enum.PoseEasingStyle.Linear
					p.EasingDirection = pose.EasingDirection or Enum.PoseEasingDirection.In
				end
				p.Parent = k
			end
		end
		for _, entry in data.markers or {} do
			local time = entry.time or 0
			local m = Instance.new("KeyframeMarker")
			m.Name, m.Value = entry.name or "", if entry.value ~= nil then tostring(entry.value) else ""
			m.Parent = at[time] or keyframe(time)
		end
		return seq
	end
	method("KeyframeSequenceProvider", "GetKeyframeSequenceAsync", function(_, id)
		if type(id) ~= "string" then
			error(`Unable to cast {shown(id)} to ContentId`, 2)
		end
		env.task.wait()
		local seq = registered[id]
		if seq then
			return seq:Clone()
		end
		local all = headless.animations or {}
		local data = all[id] or all[tonumber(string.match(id, "%d+$") or "")]
		if type(data) ~= "table" then
			host.limit("missingAnimation")
			error(`KeyframeSequenceProvider:GetKeyframeSequenceAsync failed to load {id}`, 2)
		end
		return sequenceOf(data)
	end)
	-- A user's animations come from headless.userAnimations[userId], a list of entries
	-- returned as given, 50 to a page; Roblox does not document the page size.
	for _, name in { "GetAnimationsAsync", "GetAnimations" } do
		method("KeyframeSequenceProvider", name, function(_, userId)
			if type(userId) ~= "number" then
				error(`Unable to cast {shown(userId)} to int64`, 2)
			end
			env.task.wait()
			local list = {}
			for _, entry in (headless.userAnimations or {})[userId] or {} do
				table.insert(list, entry)
			end
			return host.pages("InventoryPages", list, 50)
		end)
	end
end
