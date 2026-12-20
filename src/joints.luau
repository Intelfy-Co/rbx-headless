-- Joint, accessory and alignment properties derived from others. A Motor's
-- CurrentAngle turns toward its DesiredAngle by at most MaxVelocity each 1/60 s and
-- turns Part1 about C0's Z axis where joints place parts: living characters and
-- rigs whose root is anchored. Bodies under rigid-body dynamics do not follow it.
return function(host, env, heartbeat)
	local method, derive = host.method, host.derive
	local angles, moving = {}, {}
	local clock
	function host.motorAngle(j)
		return angles[j] or 0
	end
	local function repose(m)
		local model = m:FindFirstAncestorWhichIsA("Model")
		if model then
			host.placeJoints(model)
		end
	end
	local function step(dt)
		for m in moving do
			if host.isDestroyed(m) or m.MaxVelocity <= 0 then
				moving[m] = nil
				continue
			end
			local current, goal = angles[m] or 0, m.DesiredAngle
			local reach = m.MaxVelocity * dt * 60
			local angle = current + math.clamp(goal - current, -reach, reach)
			angles[m] = angle
			if angle == goal then
				moving[m] = nil
			end
			repose(m)
		end
		if not next(moving) and clock then
			clock:Disconnect()
			clock = nil
		end
	end
	local function move(m)
		if (angles[m] or 0) ~= m.DesiredAngle and m.MaxVelocity > 0 then
			moving[m] = true
			clock = clock or heartbeat:Connect(step)
		end
	end
	host.watchChanges(function(o, key)
		if (key == "DesiredAngle" or key == "MaxVelocity") and o:IsA("Motor") then
			move(o)
		end
	end)
	method("Motor", "SetDesiredAngle", function(m, value)
		if type(value) ~= "number" then
			error(`invalid argument #1 to 'SetDesiredAngle' (number expected, got {typeof(value)})`, 2)
		end
		m.DesiredAngle = value
	end)
	derive("Motor", {
		CurrentAngle = {
			function(m)
				local original = host.original and host.original(m)
				return angles[original or m] or 0
			end,
			function(m, v)
				if type(v) ~= "number" then
					error(`Unable to assign property CurrentAngle. float expected, got {typeof(v)}`, 0)
				end
				angles[m] = v
				repose(m)
				move(m)
				return true
			end,
		},
	})
	-- A joint is active while it is enabled and it and both its distinct parts are in
	-- the same WorldRoot, as for WeldConstraint. Roblox may also turn off a rigid joint
	-- that is redundant or closes a cycle; the simulator does not.
	local function rootOf(o)
		return o and o:FindFirstAncestorWhichIsA("WorldRoot")
	end
	derive("JointInstance", {
		Active = {
			function(j)
				local a, b, root = j.Part0, j.Part1, rootOf(j)
				return j.Enabled and root ~= nil and a ~= nil and b ~= nil and a ~= b and rootOf(a) == root and rootOf(b) == root
			end,
		},
	})
	derive("Motor6D", {
		ParentName = {
			function(j)
				return if j.Part0 then j.Part0.Name else ""
			end,
		},
		ChildName = {
			function(j)
				return if j.Part1 then j.Part1.Name else ""
			end,
		},
	})
	-- A frame from a position and X and Y axes, made orthonormal.
	local function frame(at, x, y)
		x = if x.Magnitude > 1e-9 then x.Unit else Vector3.xAxis
		y -= x * y:Dot(x)
		y = if y.Magnitude > 1e-9 then y.Unit else x:Cross(Vector3.zAxis).Unit
		return CFrame.fromMatrix(at, x, y)
	end
	local function vector(name, v)
		if typeof(v) ~= "Vector3" then
			error(`Unable to assign property {name}. Vector3 expected, got {typeof(v)}`, 0)
		end
		return v
	end
	-- The hidden Accoutrement properties are AttachmentPoint's position and axes.
	local function point(key, read, write)
		return {
			function(a)
				return read(a.AttachmentPoint)
			end,
			function(a, v)
				a.AttachmentPoint = write(a.AttachmentPoint, vector(key, v))
				return true
			end,
		}
	end
	derive("Accoutrement", {
		AttachmentPos = point("AttachmentPos", function(cf)
			return cf.Position
		end, function(cf, v)
			return CFrame.new(v) * cf.Rotation
		end),
		AttachmentForward = point("AttachmentForward", function(cf)
			return cf.LookVector
		end, function(cf, v)
			return CFrame.lookAt(cf.Position, cf.Position + v, cf.UpVector)
		end),
		AttachmentRight = point("AttachmentRight", function(cf)
			return cf.RightVector
		end, function(cf, v)
			return frame(cf.Position, v, cf.UpVector)
		end),
		AttachmentUp = point("AttachmentUp", function(cf)
			return cf.UpVector
		end, function(cf, v)
			local f = frame(cf.Position, v, cf.RightVector)
			return CFrame.fromMatrix(cf.Position, f.UpVector, f.RightVector)
		end),
	})
	-- PrimaryAxis and SecondaryAxis are the X and Y axes of the goal CFrame.
	-- LookAtPosition is kept for AlignType PrimaryAxisLookAt, which is not simulated.
	local lookAt = {}
	derive("AlignOrientation", {
		PrimaryAxis = {
			function(c)
				return c.CFrame.RightVector
			end,
			function(c, v)
				c.CFrame = frame(c.CFrame.Position, vector("PrimaryAxis", v), c.CFrame.UpVector)
				return true
			end,
		},
		SecondaryAxis = {
			function(c)
				return c.CFrame.UpVector
			end,
			function(c, v)
				local f = frame(c.CFrame.Position, vector("SecondaryAxis", v), c.CFrame.RightVector)
				c.CFrame = CFrame.fromMatrix(c.CFrame.Position, f.UpVector, f.RightVector)
				return true
			end,
		},
		LookAtPosition = {
			function(c)
				return lookAt[c] or Vector3.zero
			end,
			function(c, v)
				lookAt[c] = vector("LookAtPosition", v)
				return true
			end,
		},
	})
	-- The legacy hinges a VehicleSeat drives: Rotate, RotateP and RotateV joints on
	-- the parts joined to it.
	local HINGES = { Rotate = true, RotateP = true, RotateV = true }
	derive("VehicleSeat", {
		AreHingesDetected = {
			function(seat)
				local ok, parts = pcall(seat.GetConnectedParts, seat, true)
				if not ok then
					return 0
				end
				local set, seen, n = {}, {}, 0
				for _, p in parts do
					set[p] = true
				end
				set[seat] = true
				for p in set do
					for _, j in p:GetJoints() do
						if HINGES[j.ClassName] and not seen[j] then
							seen[j] = true
							n += 1
						end
					end
				end
				return n
			end,
		},
	})
	-- A controller is active while it is its manager's ActiveController and drove the
	-- RootPart on the latest step; one that cannot, such as a GroundController with no
	-- floor sensed, stays set and is tried again each step.
	derive("ControllerBase", {
		Active = {
			function(c)
				local manager = c.Parent
				return manager ~= nil
					and manager:IsA("ControllerManager")
					and manager.ActiveController == c
					and host.controllerActive ~= nil
					and host.controllerActive(c)
			end,
		},
	})
end
