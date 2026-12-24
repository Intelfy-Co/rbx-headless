-- The legacy hinges and what drives them. A Rotate, RotateP or RotateV lets Part1 turn
-- on Part0 about the Z axis of C0: a Rotate freely, a RotateV at 31 radians a second for
-- each unit of what the surface of Part0 that the axis points out of asks for, and a
-- RotateP toward that as an angle, 0.01 radians each 1/240 s. A VehicleSeat turns the
-- Rotate wheels of its assembly.
return function(host)
	local zero = Vector3.zero
	local kinds = { Rotate = true, RotateP = true, RotateV = true }
	-- A solver's hinge turns about X.
	local TURN = CFrame.fromMatrix(zero, Vector3.zAxis, Vector3.xAxis, Vector3.yAxis)
	local STEP, STEPS = 1 / 240, 4
	local SPIN = 31
	-- After this many frames at rest a wheel sleeps, and a new BaseAngle does not wake it.
	local DOZES = 30
	-- The angle each RotateP has reached, and how long each driven joint has run.
	local kept = host.byObject()
	local hinges = { kinds = kinds }
	host.hinges = hinges
	-- Settings that a driven joint or a seat reads each frame.
	local reads = {}
	for _, face in { "Top", "Bottom", "Left", "Right", "Front", "Back" } do
		for _, k in { "SurfaceInput", "ParamA", "ParamB" } do
			reads[face .. k] = true
		end
	end
	for _, k in { "Throttle", "ThrottleFloat", "Steer", "SteerFloat", "MaxSpeed", "Torque", "TurnSpeed" } do
		reads[k] = true
	end
	hinges.reads = reads
	local function face(axis)
		local x, y, z = math.abs(axis.X), math.abs(axis.Y), math.abs(axis.Z)
		if x >= y and x >= z then
			return if axis.X > 0 then "Right" else "Left"
		elseif y >= z then
			return if axis.Y > 0 then "Top" else "Bottom"
		end
		return if axis.Z > 0 then "Back" else "Front"
	end
	-- What the surface asks for after t seconds.
	local function asked(j, t)
		local part, side = j.Part0, face(j.C0.ZVector)
		local input = part[side .. "SurfaceInput"].Name
		if input == "Constant" then
			return part[side .. "ParamB"]
		elseif input == "Sin" then
			return part[side .. "ParamA"] * math.sin(part[side .. "ParamB"] * t)
		end
		return 0
	end
	local function wrap(a)
		return (a + math.pi) % (2 * math.pi) - math.pi
	end
	-- Joins the two parts' bodies, each given by its key and frame.
	function hinges.join(D, key, c, ka, fa, kb, fb)
		local a = c.Part0.CFrame * c.C0 * TURN
		local b = c.Part1.CFrame * c.C1 * TURN
		local own = { key = key, c = c, kind = "legacy", frame = fa:ToObjectSpace(a) }
		local state = kept[c]
		if not state then
			state = { t = 0, angle = 0, still = 0 }
			if c.ClassName == "RotateP" then
				state.angle = (a:ToObjectSpace(b):ToEulerAnglesXYZ())
			end
			host.keep(kept, c, state)
		end
		own.state = state
		if c.ClassName == "RotateP" then
			D.joint(key, ka, own.frame * CFrame.Angles(state.angle, 0, 0), kb, fb:ToObjectSpace(b), "generic", { locked = 63 })
		else
			D.joint(key, ka, own.frame, kb, fb:ToObjectSpace(b), "hinge", {})
		end
		return own
	end
	-- Drives a joint through the next frame.
	function hinges.drive(D, own)
		local c, state = own.c, own.state
		if c.ClassName == "Rotate" then
			return
		end
		state.t += STEPS * STEP
		local want = asked(c, state.t)
		if c.ClassName == "RotateV" then
			host.engine(own.key, 3, want * SPIN, 3e38, math.huge)
			return
		end
		local left = wrap(want + c.BaseAngle) - state.angle
		local most = 0.01 * STEPS
		if left == 0 or state.still > DOZES then
			state.still += 1
		end
		if want ~= state.want or c.Part1.AssemblyLinearVelocity ~= zero then
			state.want, state.still = want, 0
		end
		if left ~= 0 and state.still <= DOZES then
			state.angle += math.clamp(left, -most, most)
			D.frame(own.key, own.frame * CFrame.Angles(state.angle, 0, 0))
		end
	end
	-- The Rotate joints a seat drives: the active ones on its assembly whose axis is
	-- within 36.87 degrees of the seat's right. None while the assembly is anchored.
	function hinges.of(seat)
		local list, seen, pairs = {}, {}, {}
		if seat.Parent == nil or not seat:FindFirstAncestorWhichIsA("WorldRoot") or host.isGrounded(seat) then
			return list
		end
		local set = {}
		for _, p in host.assemblyParts(seat) do
			set[p] = true
		end
		for p in set do
			for _, j in p:GetJoints() do
				if j.ClassName == "Rotate" and not seen[j] and host.jointActive(j) then
					seen[j] = true
					local mine = if set[j.Part0] then j.Part0 else j.Part1
					local wheel = if mine == j.Part0 then j.Part1 else j.Part0
					local at = seat.CFrame:ToObjectSpace(mine.CFrame * (if mine == j.Part0 then j.C0 else j.C1))
					if math.abs(at.ZVector.X) > 0.8 and not (pairs[mine] and pairs[mine][wheel]) then
						pairs[mine] = pairs[mine] or {}
						pairs[mine][wheel] = true
						table.insert(list, {
							wheel = wheel,
							right = at.X > 0,
							-- The seat turns Part1 against Part0.
							sign = if mine == j.Part0 then 1 else -1,
							axis = at.ZVector,
							way = math.sign(at.ZVector.X),
						})
					end
				end
			end
		end
		return list
	end
	-- How a seat pushes one of its wheels: which way about the seat's right, or nil to
	-- brake, and how strongly.
	local function push(seat, right, speed, yaw)
		local t, s = seat.Throttle, seat.Steer
		if t == 0 and s == 0 then
			return nil, 1
		end
		local fast = speed - seat.MaxSpeed > 1e-3
		if s == 0 then
			local by = if fast then 1 else math.clamp(seat.MaxSpeed - speed - 0.5, 0, 1)
			-- It straightens out by the wheel on the outside.
			if yaw ~= 0 and (t * yaw < 0) == right then
				by += math.min(5 * math.abs(yaw), 1)
			end
			return if fast then nil else t, by
		end
		local limit = seat.TurnSpeed
		local by = math.sqrt(math.abs(2 - if limit == 0 then 1 else math.abs(yaw) / limit))
		local over = math.abs(yaw) - limit > if t == 0 then 1e-4 else -1e-4
		if fast then
			return nil, by
		elseif t == 0 then
			return if over then nil elseif right then -s else s, by
		elseif over then
			return if t < 0 and s > 0 and right then 1 else t, by
		end
		return if right == (s > 0) then nil else t, by
	end
	-- A seat's push on its wheels through the next frame: 1000 times its Torque, up to
	-- 240 radians a second, with the car pushed back. Left alone, it brakes them, less so
	-- below 10 radians a second.
	function hinges.steer(D, seat, list, body)
		local idle = seat.Throttle == 0 and seat.Steer == 0
		local speed = seat:GetVelocityAtPosition(seat.Position).Magnitude
		local turning = seat.AssemblyAngularVelocity
		local car = body(seat)
		for _, h in list do
			local wheel = body(h.wheel)
			local way, by = push(seat, h.right, speed, turning.Y)
			local axis = seat.CFrame:VectorToWorldSpace(h.axis) * h.sign
			local torque = axis * (1000 * seat.Torque * by * (if way then way * h.way else 1))
			local still = idle
				and (h.wheel.AssemblyAngularVelocity - turning):Dot(axis) ^ 2 < 1e-6
			if wheel and car and torque ~= zero and not still then
				local brake = if idle then 10 * math.sign(seat.Torque) else 0
				D.turn(wheel.key, car.key, torque, 240, if way then nil else brake)
			end
		end
	end
end
