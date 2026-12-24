-- Keyframe sequences. KeyframeSequence, Keyframe and Pose list and parent their
-- keyframes, poses and markers, as Studio does. KeyframeSequenceProvider builds
-- sequences from the headless.animations fixtures, and registers sequences under
-- temporary IDs that Animator:LoadAnimation plays: a hash of the sequence's
-- content from RegisterKeyframeSequence, or active://N from
-- RegisterActiveKeyframeSequence, which follows later edits. AnimationClipProvider
-- shares those IDs and also takes CurveAnimations.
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
						-- One counts for the joint to a part of its name from its parent's.
						poses[if p.Parent == k then p.Name else `{p.Name}\0{p.Parent.Name}`] = {
							part = p.Name,
							CFrame = p.CFrame,
							EasingStyle = p.EasingStyle,
							EasingDirection = p.EasingDirection,
							Weight = if p.Parent == k then 0 else p.Weight,
							under = p.Parent.Name,
						}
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
	-- A CurveAnimation as an animation fixture. Each Folder is a joint, wherever it is
	-- nested, whose Position and Rotation curves pose it, sampled on every 60 Hz frame
	-- and at the last key; MarkerCurves fire under their names. Curves for other
	-- channels, such as FaceControls, pose nothing here.
	local function curveClip(anim)
		local joints, markers, length = {}, {}, 0
		local function last(curve)
			if curve:IsA("FloatCurve") or curve:IsA("RotationCurve") then
				for _, k in curve:GetKeys() do
					length = math.max(length, k.Time)
				end
			end
		end
		for _, d in anim:GetDescendants() do
			if d:IsA("MarkerCurve") then
				for _, m in d:GetMarkers() do
					table.insert(markers, { name = d.Name, time = m.Time, value = m.Value })
					length = math.max(length, m.Time)
				end
			elseif d:IsA("Folder") then
				local position, rotation = d:FindFirstChild("Position"), d:FindFirstChild("Rotation")
				position = position and position:IsA("Vector3Curve") and position or nil
				rotation = rotation and (rotation:IsA("RotationCurve") or rotation:IsA("EulerRotationCurve")) and rotation or nil
				if position or rotation then
					table.insert(joints, { name = d.Name, position = position, rotation = rotation })
				end
			end
			-- A curve right under the clip is no channel of a joint.
			if d.Parent ~= anim then
				last(d)
			end
		end
		local keyframes = {}
		for i = 0, if joints[1] then math.ceil(length * 60 - 1e-6) else -1 do
			local time, poses = math.min(i / 60, length), {}
			for _, j in joints do
				local cf = CFrame.identity
				if j.rotation then
					cf = if j.rotation:IsA("RotationCurve")
						then j.rotation:GetValueAtTime(time) or cf
						else j.rotation:GetRotationAtTime(time)
				end
				if j.position then
					local v = j.position:GetValueAtTime(time)
					cf += Vector3.new(v[1] or 0, v[2] or 0, v[3] or 0)
				end
				poses[j.name] = cf
			end
			table.insert(keyframes, { name = "Keyframe", time = time, poses = poses })
		end
		return { length = length, looped = anim.Loop, priority = anim.Priority, keyframes = keyframes, markers = markers }
	end
	-- Registered IDs: a hash holds a copy of the clip, active://N the clip.
	local registered, active = {}, 0
	function host.clipData(clip)
		return if clip:IsA("CurveAnimation") then curveClip(clip) elseif clip:IsA("KeyframeSequence") then clipOf(clip) else nil
	end
	function host.registeredClip(id)
		local seq = registered[id]
		return seq and host.clipData(seq)
	end
	local function serialize(seq)
		local parts = { seq.ClassName, seq.Name, tostring(seq.Loop), tostring(seq.Priority) }
		local function walk(o, depth)
			for _, child in o:GetChildren() do
				local line = `{depth}:{child.ClassName}:{child.Name}`
				if child:IsA("Keyframe") then
					line ..= `:{child.Time}`
				elseif child:IsA("Pose") then
					line ..= `:{tostring(child.CFrame)}:{child.EasingStyle}:{child.EasingDirection}:{child.Weight}`
				elseif child:IsA("KeyframeMarker") then
					line ..= `:{child.Value}`
				elseif child:IsA("FloatCurve") or child:IsA("RotationCurve") or child:IsA("MarkerCurve") then
					-- The keys as places save them, which copies share exactly.
					line ..= `:{host.rawGet(child, "ValuesAndTimes")}`
				elseif child:IsA("EulerRotationCurve") then
					line ..= `:{child.RotationOrder}`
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
	local function register(clip)
		local id = hash(serialize(clip))
		registered[id] = clip:Clone()
		return id
	end
	local function registerActive(clip)
		local id = `active://{active}`
		active += 1
		registered[id] = clip
		return id
	end
	method("KeyframeSequenceProvider", "RegisterKeyframeSequence", function(_, seq)
		return register(sequenceArg(seq))
	end)
	method("KeyframeSequenceProvider", "RegisterActiveKeyframeSequence", function(_, seq)
		if headless.runMode ~= true then
			error("Usage error: RegisterActiveKeyframeSequence can only be used in Solo mode.", 0)
		end
		return registerActive(sequenceArg(seq))
	end)
	-- AnimationClipProvider refuses anything that is not a clip.
	local function clipArg(v)
		if v ~= nil and typeof(v) ~= "Instance" then
			error("Unable to cast value to Object", 3)
		elseif not (v and v:IsA("AnimationClip")) then
			error("Invalid AnimationClip instance passed to registerAnimationClip", 3)
		end
		return v
	end
	method("AnimationClipProvider", "RegisterAnimationClip", function(_, clip)
		return register(clipArg(clip))
	end)
	method("AnimationClipProvider", "RegisterActiveAnimationClip", function(_, clip)
		return registerActive(clipArg(clip))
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
	-- KeyframeSequenceProvider gives a CurveAnimation as a KeyframeSequence, as in Studio.
	local function asSequence(clip)
		return if clip:IsA("CurveAnimation") then sequenceOf(curveClip(clip)) else clip:Clone()
	end
	local function fixtureOf(id)
		local all = headless.animations or {}
		return all[id] or all[tonumber(string.match(id, "%d+$") or "")]
	end
	-- A clip registered here, a copy for a hash and the clip itself for an active ID, or
	-- a fixture as a KeyframeSequence; a fixture may also be an AnimationClip, copied.
	method("AnimationClipProvider", "GetAnimationClipAsync", function(_, id)
		if id == nil then
			error("Argument 1 missing or nil", 2)
		elseif type(id) ~= "string" then
			error(`Unable to cast {shown(id)} to ContentId`, 2)
		end
		env.task.wait()
		local clip = registered[id]
		if clip then
			return if string.match(id, "^active://") then clip else clip:Clone()
		end
		local data = fixtureOf(id)
		if typeof(data) == "Instance" and data:IsA("AnimationClip") then
			return data:Clone()
		elseif type(data) == "table" then
			return sequenceOf(data)
		elseif id == "" then
			error("Invalid animation id '<error: null id>': ", 2)
		end
		host.limit("missingAnimation")
		error(`Animation failed to load, assetId: {id}`, 2)
	end)
	method("KeyframeSequenceProvider", "GetKeyframeSequenceAsync", function(_, id)
		if type(id) ~= "string" then
			error(`Unable to cast {shown(id)} to ContentId`, 2)
		end
		env.task.wait()
		local seq = registered[id]
		if seq then
			return asSequence(seq)
		end
		local data = fixtureOf(id)
		if typeof(data) == "Instance" and data:IsA("AnimationClip") then
			return asSequence(data)
		end
		if type(data) ~= "table" then
			host.limit("missingAnimation")
			error(`KeyframeSequenceProvider:GetKeyframeSequenceAsync failed to load {id}`, 2)
		end
		return sequenceOf(data)
	end)
	-- A user's animations come from headless.userAnimations[userId], a list of entries
	-- returned as given, 50 to a page; Roblox does not document the page size.
	local function lists(class, name, kind)
		method(class, name, function(_, userId)
			if kind == "User" then
				if userId == nil then
					error("Argument 1 missing or nil", 2)
				end
				userId = host.userIdOf(userId)
			end
			if type(userId) ~= "number" then
				error(`Unable to cast {shown(userId)} to {kind}`, 2)
			elseif kind == "User" and userId <= 0 then
				error("AnimationClipProvider:GetAnimations userId is not a positive number!", 2)
			end
			env.task.wait()
			local list = {}
			for _, entry in (headless.userAnimations or {})[userId] or {} do
				table.insert(list, entry)
			end
			return host.pages("InventoryPages", list, 50)
		end)
	end
	for _, name in { "GetAnimationsAsync", "GetAnimations" } do
		lists("KeyframeSequenceProvider", name, "int64")
		lists("AnimationClipProvider", name, "User")
	end
end
