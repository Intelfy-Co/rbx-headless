-- Joint, accessory and alignment properties derived from others. A Motor's
-- CurrentAngle turns toward its DesiredAngle by at most MaxVelocity each 1/60 s and
-- turns Part1 about C0's Z axis where joints place parts.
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
	end, { DesiredAngle = true, MaxVelocity = true })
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
	derive("JointInstance", { Active = { host.jointActive } })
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
			return host.turnAxis(cf, "Forward", v)
		end),
		AttachmentRight = point("AttachmentRight", function(cf)
			return cf.RightVector
		end, function(cf, v)
			return host.turnAxis(cf, "Right", v)
		end),
		AttachmentUp = point("AttachmentUp", function(cf)
			return cf.UpVector
		end, function(cf, v)
			return host.turnAxis(cf, "Up", v)
		end),
	})
	-- PrimaryAxis and SecondaryAxis are the X and Y axes of the goal CFrame. A new
	-- A SpecialMesh that is given a mesh or a texture becomes a FileMesh first.
	for _, key in { "MeshId", "MeshContent", "TextureId", "TextureContent" } do
		local before, after = host.beforeReport[key], host.afterWrite[key]
		local function filed(o)
			if o.ClassName == "SpecialMesh" and o.MeshType ~= Enum.MeshType.FileMesh then
				o.MeshType = Enum.MeshType.FileMesh
			end
		end
		host.compared[key] = true
		host.beforeReport[key] = function(o, ...)
			filed(o)
			return before and before(o, ...)
		end
		host.afterWrite[key] = function(o, value, parent, same)
			if not same then
				filed(o)
			end
			return after and after(o, value, parent, same)
		end
	end
	-- PrimaryAxis levels the frame about it. A new SecondaryAxis leaves a Z axis along
	-- the primary one, as Studio does, so solvers read only X and Y. An axis without a
	-- direction changes nothing.
	-- LookAtPosition is the frame's position, for AlignType PrimaryAxisLookAt.
	-- PrimaryAxisOnly takes AlignType from AllAxes to Parallel. PrimaryAxis
	-- reports on going between the two types of whole parallel axes and the others.
	local WHOLE = { [Enum.AlignType.Parallel] = true, [Enum.AlignType.Perpendicular] = true }
	host.beforeReport.AlignType = function(c, v, prior)
		if c:IsA("AlignOrientation") and WHOLE[c.AlignType] ~= WHOLE[prior] then
			host.propertyChanged(c, "PrimaryAxis")
		end
	end
	host.beforeReport.PrimaryAxisOnly = function(c, v)
		if v and c.AlignType == Enum.AlignType.AllAxes then
			c.AlignType = Enum.AlignType.Parallel
		end
	end
	local alignOnly = host.afterWrite.PrimaryAxisOnly
	host.afterWrite.PrimaryAxisOnly = function(c, v, ...)
		if alignOnly then
			alignOnly(c, v, ...)
		end
		host.beforeReport.PrimaryAxisOnly(c, v)
	end
	derive("AlignOrientation", {
		PrimaryAxis = {
			function(c)
				return c.CFrame.RightVector
			end,
			function(c, v)
				local x = vector("PrimaryAxis", v).Unit
				if (x - x) ~= Vector3.zero then
					return true
				end
				local z = x:Cross(Vector3.yAxis)
				z = if z.Magnitude > 0 then z.Unit else Vector3.zAxis
				host.assign(c, "CFrame", CFrame.fromMatrix(c.CFrame.Position, x, z:Cross(x), z), { "PrimaryAxis", "SecondaryAxis", "CFrame" })
				return true
			end,
		},
		SecondaryAxis = {
			function(c)
				return c.CFrame.UpVector
			end,
			function(c, v)
				local cf = c.CFrame
				local x, z = cf.XVector, cf.ZVector
				vector("SecondaryAxis", v)
				local y = (v - v:Dot(x) * x).Unit
				if (y - y) == Vector3.zero then
					host.assign(c, "CFrame", host.math.frame(cf.Position, x, y, x * y:Dot(z)), { "SecondaryAxis", "CFrame" })
				end
				return true
			end,
		},
		LookAtPosition = {
			function(c)
				return c.CFrame.Position
			end,
			function(c, v)
				host.assign(c, "CFrame", CFrame.new(vector("LookAtPosition", v)) * c.CFrame.Rotation, { "LookAtPosition", "CFrame" })
				return true
			end,
		},
	})
	-- The legacy hinges a VehicleSeat drives (src/hinges.luau).
	derive("VehicleSeat", {
		AreHingesDetected = {
			function(seat)
				return #host.hinges.of(seat)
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
