-- How keyframes pose joints: a pose's curve towards the next one, and how the tracks that
-- pose a joint mix. All as Studio did it on 2026-12-23; tests/studio/poses.luau holds it.
return function(host)
	local Style, Direction = Enum.PoseEasingStyle, Enum.PoseEasingDirection
	local max, min, pi, sin, sqrt = math.max, math.min, math.pi, math.sin, math.sqrt

	---- Curves
	local function bounce(t)
		if t < 1 / 2.75 then
			return 7.5625 * t * t
		elseif t < 2 / 2.75 then
			t -= 1.5 / 2.75
			return 7.5625 * t * t + 0.75
		elseif t < 2.5 / 2.75 then
			t -= 2.25 / 2.75
			return 7.5625 * t * t + 0.9375
		end
		t -= 2.625 / 2.75
		return 7.5625 * t * t + 0.984375
	end
	-- What an elastic is off by at `t`, as it settles, over a period of `p`.
	local function swing(t, p)
		return 2 ^ (-10 * t) * sin((t - p / 4) * 2 * pi / p)
	end
	local function cubic(t, direction)
		if direction == Direction.In then
			return t ^ 3
		elseif direction == Direction.Out then
			return 1 - (1 - t) ^ 3
		end
		return if t < 0.5 then 4 * t ^ 3 else 1 - 4 * (1 - t) ^ 3
	end
	local CURVES = {
		-- The next pose at once, halfway or only when its time comes.
		[Style.Constant] = function(t, direction)
			return if direction == Direction.In or direction == Direction.InOut and t >= 0.5 then 1 else 0
		end,
		-- CubicV2 put right that In and Out are the wrong way around.
		[Style.Cubic] = function(t, direction)
			return cubic(t, if direction == Direction.In then Direction.Out elseif direction == Direction.Out then Direction.In else direction)
		end,
		[Style.CubicV2] = cubic,
		[Style.Bounce] = function(t, direction)
			if direction == Direction.Out then
				return bounce(t)
			elseif direction == Direction.In then
				return 1 - bounce(1 - t)
			end
			-- Both halves bounce as they come in.
			return if t < 0.5 then (1 - bounce(1 - 2 * t)) / 2 else 1 - bounce(2 - 2 * t) / 2
		end,
		[Style.Elastic] = function(t, direction)
			if t <= 0 or t >= 1 then
				return t
			elseif direction == Direction.In then
				return -swing(1 - t, 0.3)
			elseif direction == Direction.Out then
				return 1 + swing(t, 0.3)
			end
			local u = 2 * t - 1
			return if u < 0 then -swing(-u, 0.45) / 2 else 1 + swing(u, 0.45) / 2
		end,
	}

	---- Poses of a clip
	-- A frame as its position, unit quaternion and rotation vector, its axis times its angle.
	local function take(cf)
		local x, y, z, a, b, c, d, e, f, g, h, i = cf:GetComponents()
		local sum, qx, qy, qz, qw = a + e + i, 0, 0, 0, 1
		if sum > 0 then
			qx, qy, qz, qw = h - f, c - g, d - b, 1 + sum
		elseif a > e and a > i then
			qx, qy, qz, qw = 1 + a - e - i, b + d, c + g, h - f
		elseif e > i then
			qx, qy, qz, qw = b + d, 1 + e - a - i, f + h, c - g
		else
			qx, qy, qz, qw = c + g, f + h, 1 + i - a - e, d - b
		end
		local n = sqrt(qx * qx + qy * qy + qz * qz + qw * qw)
		if qw < 0 then
			n = -n
		end
		qx, qy, qz, qw = qx / n, qy / n, qz / n, qw / n
		local s = sqrt(qx * qx + qy * qy + qz * qz)
		local turn = if s > 0 then 2 * math.atan2(s, qw) / s else 0
		return { x, y, z, qx, qy, qz, qw, qx * turn, qy * turn, qz * turn }
	end
	-- Whether Studio reads a clip as one pose a step, at even steps from 0 to its last
	-- keyframe: with every pose Linear, the same parts in each keyframe, and no gap between
	-- two more than a tenth longer or shorter than the first.
	local function isEven(lists, times)
		local gap = if times[2] then times[2] - times[1] else 0
		for i = 3, #times do
			if math.abs(times[i] - times[i - 1] - gap) > 0.10001 * gap then
				return false
			end
		end
		for _, list in lists do
			if #list ~= #times then
				return false
			end
			for _, one in ipairs(list) do
				if one.curve then
					return false
				end
			end
		end
		return gap > 0
	end
	-- The poses that a fixture's keyframes hold, in time order, one list for each part and
	-- the part that its pose hangs from in a KeyframeSequence. One with a Weight of 0 is as
	-- good as missing, and other weights change nothing.
	function host.posesOf(data)
		local lists, byKey, times = {}, {}, {}
		for _, k in data.samples or data.keyframes or {} do
			table.insert(times, k.time)
			for name, pose in k.poses or {} do
				local entry = if typeof(pose) == "CFrame" then { CFrame = pose } else pose
				if type(entry) ~= "table" or typeof(entry.CFrame) ~= "CFrame" then
					error(`headless.animations: the {name} pose at {k.time} needs a CFrame`, 0)
				end
				if entry.Weight and entry.Weight <= 0 then
					continue
				end
				name = entry.part or name
				local under = entry.under
				local key = if under then `{name}\0{under}` else name
				local list = byKey[key]
				if not list then
					-- A curve clip without a Rotation channel says nothing of the rotation.
					list = { name = name, under = under, turns = not entry.still }
					byKey[key] = list
					table.insert(lists, list)
				end
				local style = entry.EasingStyle or Style.Linear
				table.insert(list, {
					time = k.time,
					at = take(entry.CFrame),
					curve = CURVES[style],
					direction = entry.EasingDirection or Direction.In,
				})
			end
		end
		table.sort(times)
		local last = if isEven(lists, times) then times[#times] else nil
		-- A curve clip's joints choose among its Folders of their name.
		if data.folders then
			local byName = {}
			for _, f in data.folders do
				byName[f.name] = byName[f.name] or {}
				table.insert(byName[f.name], { under = f.under, list = f.key and byKey[f.key] })
			end
			lists.byName = byName
		end
		for _, list in ipairs(lists) do
			table.sort(list, function(a, b)
				return a.time < b.time
			end)
			list.last = last
			-- A part that joins in after the first keyframe is not posed before.
			list.from = if list[1].time > times[1] then list[1].time else -math.huge
		end
		return if lists[1] then lists else nil
	end
	-- The pose between two. A clip of even steps blends quaternions and makes them whole
	-- again, any other clip blends rotation vectors, each the shorter way around.
	local function between(p, q, t, even)
		local s = 1 - t
		local x, y, z = p[1] * s + q[1] * t, p[2] * s + q[2] * t, p[3] * s + q[3] * t
		if even then
			if p[4] * q[4] + p[5] * q[5] + p[6] * q[6] + p[7] * q[7] < 0 then
				t = -t
			end
			local a, b, c, d = p[4] * s + q[4] * t, p[5] * s + q[5] * t, p[6] * s + q[6] * t, p[7] * s + q[7] * t
			local n = sqrt(a * a + b * b + c * c + d * d)
			return if n == 0 then { x, y, z, 0, 0, 0, 1 } else { x, y, z, a / n, b / n, c / n, d / n }
		end
		if p[4] * q[4] + p[5] * q[5] + p[6] * q[6] + p[7] * q[7] < 0 then
			-- The larger turn is nearer to the other one the other way around its axis.
			local first = sqrt(p[8] * p[8] + p[9] * p[9] + p[10] * p[10])
			local second = sqrt(q[8] * q[8] + q[9] * q[9] + q[10] * q[10])
			if first > second then
				s *= 1 - 2 * pi / first
			else
				t *= 1 - 2 * pi / second
			end
		end
		local a, b, c = p[8] * s + q[8] * t, p[9] * s + q[9] * t, p[10] * s + q[10] * t
		local angle = sqrt(a * a + b * b + c * c)
		local n = if angle > 0 then sin(angle / 2) / angle else 0
		return { x, y, z, a * n, b * n, c * n, math.cos(angle / 2) }
	end
	-- The pose at a time, or nil.
	local function sample(list, time)
		if list.last then
			local at = math.clamp(time / list.last, 0, 1) * (#list - 1)
			local i = min(math.floor(at), #list - 2)
			return between(list[i + 1].at, list[i + 2].at, at - i, true)
		elseif time < list.from then
			return nil
		elseif time <= list[1].time then
			return list[1].at
		end
		for i = 1, #list - 1 do
			local a, b = list[i], list[i + 1]
			if time < b.time then
				local t = (time - a.time) / (b.time - a.time)
				return between(a.at, b.at, if a.curve then a.curve(t, a.direction) else t)
			end
		end
		return list[#list].at
	end

	---- Mixing
	-- The part, or bone, that a joint hangs from.
	local function above(joint)
		local class = joint.ClassName
		local o = if class == "Bone" then joint.Parent elseif class == "Motor6D" then joint.Part0 else host.attachmentPart(joint.Attachment0)
		return o and o.Name
	end
	local function higher(x, y)
		return x.rank > y.rank
	end
	-- What tracks make of each joint's Transform. Those of the highest priority count by
	-- their weights, up to 1 in all, each lower priority for what is left, and the rest is
	-- the joint's own rest. Weights in one priority that add up to more than 1 count for
	-- more in the rotation, though not in the position. A clip that does not turn a joint
	-- takes up its share without pulling the rotation back.
	function host.mixPoses(tracks, joints)
		local mixed = {}
		local function add(t, rank, w, joint, list)
			local levels = mixed[joint]
			if not levels then
				levels = {}
				mixed[joint] = levels
			end
			local at = w > 0 and sample(list, t.TimePosition)
			if at then
				local level
				for _, l in levels do
					if l.rank == rank then
						level = l
					end
				end
				if not level then
					level = { rank = rank, total = 0 }
					table.insert(levels, level)
				end
				level.total += w
				table.insert(level, { at, w, list.turns })
			end
		end
		for _, t in tracks do
			local w = max(t.WeightCurrent, 0)
			if not t._poses then
				continue
			end
			-- Core is the lowest priority, though its value is the highest.
			local rank = if t.Priority == Enum.AnimationPriority.Core then -1 else t.Priority.Value
			-- In a curve clip a joint follows the Folder of its part's name in one of its
			-- parent's, even an empty one, or else the first of its name.
			for name, folders in t._poses.byName or {} do
				for _, joint in joints[name] or {} do
					local from, chosen = above(joint), folders[1]
					for _, f in folders do
						if f.under == from then
							chosen = f
							break
						end
					end
					if chosen.list then
						add(t, rank, w, joint, chosen.list)
					end
				end
			end
			for _, list in ipairs(if t._poses.byName then {} else t._poses) do
				for _, j in joints[list.name] or {} do
					if not list.under or list.under == above(j) then
						add(t, rank, w, j, list)
						break
					end
				end
			end
		end
		local out = {}
		for joint, levels in mixed do
			table.sort(levels, higher)
			local left, x, y, z, qx, qy, qz, qw = 1, 0, 0, 0, 0, 0, 0, 0
			for _, level in levels do
				local share = min(level.total, left)
				if share <= 0 then
					break
				end
				left -= share
				-- Each rotation takes the side of those before it: in its priority first, and
				-- then the priority as a whole.
				local a, b, c, d = 0, 0, 0, 0
				for _, one in ipairs(level) do
					local at, w = one[1], one[2] / level.total * share
					x, y, z = x + at[1] * w, y + at[2] * w, z + at[3] * w
					if not one[3] then
						continue
					end
					w *= max(level.total, 1)
					if a * at[4] + b * at[5] + c * at[6] + d * at[7] < 0 then
						w = -w
					end
					a, b, c, d = a + at[4] * w, b + at[5] * w, c + at[6] * w, d + at[7] * w
				end
				local side = if a * qx + b * qy + c * qz + d * qw < 0 then -1 else 1
				qx, qy, qz, qw = qx + a * side, qy + b * side, qz + c * side, qw + d * side
			end
			local n = sqrt(qx * qx + qy * qy + qz * qz + qw * qw)
			if left > 1e-6 then
				local s = if n == 0 then 0 else (1 - left) / n
				if qw < 0 then
					s = -s
				end
				qx, qy, qz, qw = qx * s, qy * s, qz * s, qw * s + left
				n = sqrt(qx * qx + qy * qy + qz * qz + qw * qw)
			end
			out[joint] = if n == 0 or qx == 0 and qy == 0 and qz == 0
				then CFrame.new(x, y, z)
				else CFrame.new(x, y, z, qx / n, qy / n, qz / n, qw / n)
		end
		return out
	end
end
