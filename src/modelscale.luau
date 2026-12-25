-- Model:ScaleTo and GetScale. A model's scale is its own Scale property, so clones,
-- clients and saved places keep it. Every number below was read in Studio on
-- 2026-12-21, by scaling each class it creates by 2 and 3.
return function(host, env)
	local method, get = host.method, host.rawGet
	local LEAST, MOST = Vector3.one * 0.001, Vector3.one * 2048
	-- The power of the scale each property is multiplied by: 1 for lengths and speeds,
	-- 3 for forces and torques, 2 for stiffness and 2.5 for damping.
	local POWERS = {
		Accoutrement = { AttachmentPoint = 1 },
		AirController = { BalanceMaxTorque = 3, LinearImpulse = 1, MoveMaxForce = 3, TurnMaxTorque = 3 },
		AlignOrientation = { MaxTorque = 3 },
		AlignPosition = { MaxAxesForce = 3, MaxForce = 3, MaxVelocity = 1 },
		AngularVelocity = { MaxTorque = 3 },
		AnimationConstraint = { MaxForce = 3, MaxTorque = 3, Transform = 1 },
		Attachment = { CFrame = 1 },
		BallSocketConstraint = { MaxFrictionTorque = 3, Radius = 1 },
		Beam = { CurveSize0 = 1, CurveSize1 = 1, Width0 = 1, Width1 = 1 },
		BillboardGui = {
			DistanceLowerLimit = 1,
			DistanceStep = 1,
			DistanceUpperLimit = 1,
			MaxDistance = 1,
			Size = 1,
			StudsOffset = 1,
			StudsOffsetWorldSpace = 1,
		},
		BodyAngularVelocity = { MaxTorque = 3, P = 2 },
		BodyForce = { Force = 3 },
		BodyGyro = { D = 2.5, MaxTorque = 3, P = 2 },
		BodyPosition = { D = 2.5, MaxForce = 3, P = 2 },
		BodyThrust = { Force = 3, Location = 1 },
		BodyVelocity = { MaxForce = 3, P = 2, Velocity = 1 },
		ClickDetector = { MaxActivationDistance = 1 },
		ClimbController = { BalanceMaxTorque = 3, MoveMaxForce = 3 },
		ControllerManager = { BaseMoveSpeed = 1 },
		ControllerPartSensor = { SearchDistance = 1 },
		CylindricalConstraint = { MotorMaxTorque = 3, ServoMaxTorque = 3 },
		DataModelMesh = { Offset = 1 },
		Dialog = { TriggerOffset = 1 },
		DigitsRigDescription = {},
		DragDetector = { DragFrame = 1, MaxDragTranslation = 1, MinDragTranslation = 1 },
		Explosion = { BlastPressure = 2, BlastRadius = 1 },
		Fire = { Heat = 1, Size = 1 },
		GroundController = { BalanceMaxTorque = 3, GroundOffset = 1, StandForce = 3, StandSpeed = 1 },
		HingeConstraint = { MotorMaxTorque = 3, Radius = 1, ServoMaxTorque = 3 },
		Humanoid = {
			CameraOffset = 1,
			HealthDisplayDistance = 1,
			HipHeight = 1,
			JumpHeight = 1,
			JumpPower = 0.5,
			NameDisplayDistance = 1,
			WalkSpeed = 1,
		},
		HumanoidRigDescription = {},
		IKControl = { EndEffectorOffset = 1, Offset = 1 },
		JointInstance = { C0 = 1, C1 = 1 },
		LineForce = { Magnitude = 1, MaxForce = 3 },
		LinearVelocity = {
			LineVelocity = 1,
			MaxAxesForce = 3,
			MaxForce = 3,
			MaxPlanarAxesForce = 3,
			PlaneVelocity = 1,
			VectorVelocity = 1,
		},
		ParticleEmitter = { Acceleration = 1, Size = 1, Speed = 1 },
		ProximityPrompt = { MaxActivationDistance = 1 },
		RocketPropulsion = { MaxSpeed = 1, MaxThrust = 3, MaxTorque = 3, ThrustD = 2.5, ThrustP = 2, TurnD = 2.5, TurnP = 2 },
		RodConstraint = { Length = 1, Thickness = 1 },
		RopeConstraint = { Length = 1, Thickness = 1, WinchForce = 3, WinchSpeed = 1, WinchTarget = 1 },
		SlidingBallConstraint = {
			LowerLimit = 1,
			MotorMaxForce = 3,
			ServoMaxForce = 3,
			Size = 1,
			Speed = 1,
			TargetPosition = 1,
			UpperLimit = 1,
			Velocity = 1,
		},
		Smoke = { RiseVelocity = 1, Size = 1 },
		Sound = { RollOffMaxDistance = 1, RollOffMinDistance = 1 },
		SpringConstraint = {
			Damping = 2.5,
			FreeLength = 1,
			MaxForce = 3,
			MaxLength = 1,
			MinLength = 1,
			Radius = 1,
			Stiffness = 2,
			Thickness = 1,
		},
		ProceduralModel = { Size = 1 },
		SurfaceGui = { PixelsPerStud = -1 },
		SwimController = { PitchMaxTorque = 3, RollMaxTorque = 3 },
		Texture = { OffsetStudsU = 1, OffsetStudsV = 1, StudsPerTileU = 1, StudsPerTileV = 1 },
		Tool = { Grip = 1 },
		Torque = { Torque = 3 },
		TorsionSpringConstraint = { Damping = 2.5, MaxTorque = 3, Radius = 1, Stiffness = 2 },
		Trail = { MaxLength = 1, MinLength = 1 },
		UniversalConstraint = { Radius = 1 },
		VectorForce = { Force = 3 },
		VehicleSeat = { MaxSpeed = 1, Torque = 3 },
	}
	for _, finger in { "Thumb", "Index", "Middle", "Ring", "Pinky" } do
		POWERS.DigitsRigDescription[finger .. "Range"] = 1
		for i = 1, 3 do
			POWERS.DigitsRigDescription[`{finger}{i}TposeAdjustment`] = 1
		end
	end
	for _, bone in { "Root", "Waist", "Spine", "Chest", "Neck", "HeadBase" } do
		POWERS.HumanoidRigDescription[bone .. "TposeAdjustment"] = 1
	end
	for _, side in { "Left", "Right" } do
		for _, bone in { "Clavicle", "Shoulder", "Elbow", "Wrist", "Hip", "Knee", "Ankle", "ToeBase" } do
			POWERS.HumanoidRigDescription[side .. bone .. "TposeAdjustment"] = 1
		end
	end
	-- Each class's powers, its ancestors' included.
	local byClass = {}
	local function powersOf(o)
		local all = byClass[o.ClassName]
		if all == nil then
			all = {}
			for class, powers in POWERS do
				if o:IsA(class) then
					for k, power in powers do
						all[k] = power
					end
				end
			end
			all = if next(all) then all else false
			byClass[o.ClassName] = all
		end
		return all
	end

	local function times(v, f)
		local t = typeof(v)
		if t == "CFrame" then
			return v.Rotation + v.Position * f
		elseif t == "NumberRange" then
			return NumberRange.new(v.Min * f, v.Max * f)
		elseif t == "NumberSequence" then
			local points = {}
			for i, k in v.Keypoints do
				points[i] = NumberSequenceKeypoint.new(k.Time, k.Value * f, k.Envelope * f)
			end
			return NumberSequence.new(points)
		elseif t == "UDim2" then
			return UDim2.new(v.X.Scale * f, v.X.Offset, v.Y.Scale * f, v.Y.Offset)
		end
		return v * f
	end

	-- The first ScaleTo keeps each property's value, so scaling back gives exactly it.
	-- A value changed since then is scaled from what it is now. Keyed strongly by
	-- instance, as other state is.
	local originals = {}
	local function scaled(o, k, now, ratio, power, same)
		local kept = originals[o]
		if not kept then
			kept = {}
			originals[o] = kept
		end
		local entry = kept[k]
		if not (entry and (if same then same(now, entry.last) else now == entry.last)) then
			entry = { base = now, factor = 1 }
			kept[k] = entry
		end
		entry.factor *= ratio
		-- A product within rounding of 1 is the original size again.
		if math.abs(entry.factor - 1) < 1e-12 then
			entry.factor = 1
		end
		return if entry.factor == 1 then entry.base else times(entry.base, entry.factor ^ power), entry
	end
	local function near(a, b)
		return (a - b).Magnitude <= 1e-4 * math.max(1, b.Magnitude / 100)
	end

	local function trussSize(size, base)
		-- A truss stays 2 studs across and only its length scales.
		local axis = if base.X > 2 then "X" elseif base.Y > 2 then "Y" elseif base.Z > 2 then "Z" else "X"
		local n = math.max(size[axis], 2)
		return Vector3.new(if axis == "X" then n else 2, if axis == "Y" then n else 2, if axis == "Z" then n else 2)
	end
	local function scalePart(p, ratio, center)
		local size, entry = scaled(p, "Size", p.Size, ratio, 1)
		size = if p.ClassName == "TrussPart" then trussSize(size, entry.base) else size:Max(LEAST):Min(MOST)
		local offset, place = scaled(p, "Position", center:PointToObjectSpace(p.Position), ratio, 1, near)
		p.Size = size
		entry.last = p.Size
		host.place(p, p.CFrame.Rotation + center:PointToWorldSpace(offset))
		place.last = center:PointToObjectSpace(p.Position)
		local pivot = p.PivotOffset
		if pivot.Position ~= Vector3.zero then
			p.PivotOffset, entry = scaled(p, "PivotOffset", pivot, ratio, 1)
			entry.last = p.PivotOffset
		end
		local v = p.AssemblyLinearVelocity
		if v ~= Vector3.zero then
			local root = p.AssemblyRootPart
			if root == nil or root == p then
				p.AssemblyLinearVelocity = v * ratio
			end
		end
	end
	local function scaleProperty(o, k, power, ratio)
		-- A property the instance model has no value for has nothing to scale.
		local ok, now = pcall(function()
			return o[k]
		end)
		if not ok or now == nil then
			return
		end
		local v, entry = scaled(o, k, now, ratio, power)
		if k == "PixelsPerStud" then
			v = math.max(v, 1)
		end
		if v ~= now then
			-- Scaling goes past the ranges scripts are kept to, as in Studio.
			host.unlimited = true
			o[k] = v
			host.unlimited = false
		end
		entry.last = o[k]
	end

	-- An instance's scale: 1 for anything but a Model.
	function host.scaleOf(m)
		return if m and m:IsA("Model") then get(m, "Scale") else 1
	end
	method("Model", "GetScale", host.scaleOf)
	method("Model", "ScaleTo", function(m, s)
		if s == nil then
			error("Argument 1 missing or nil", 2)
		end
		local n = if type(s) == "number" or type(s) == "string" then tonumber(s) else nil
		if not n then
			error(`Unable to cast {typeof(s)} to float`, 2)
		elseif n <= 0 then
			error("Only positive non-zero scale values are allowed.", 2)
		end
		-- Scales are 32-bit floats. One that is not finite changes nothing.
		n = Vector3.new(n, 0, 0).X
		if n ~= n or n == math.huge or n == 0 then
			return
		end
		local old = host.scaleOf(m)
		if n == old then
			return
		end
		local ratio = n / old
		local center = m:GetPivot()
		local function scale(o)
			if o.ClassName == "Humanoid" then
				-- A body's scale values keep the size it now has.
				for _, key in { "WidthScale", "HeightScale", "DepthScale", "HeadScale" } do
					local v = o:FindFirstChild(host.SCALES[key])
					if v and v:IsA("NumberValue") then
						v.Value *= ratio
					end
				end
			end
			if o:IsA("BasePart") then
				if o.ClassName == "Terrain" then
					return
				end
				scalePart(o, ratio, center)
			elseif o ~= m and o:IsA("Model") then
				-- A model inside takes the scale on top of its own.
				local ok, pivot = pcall(get, o, "WorldPivot")
				if ok and pivot then
					o.WorldPivot = pivot.Rotation + center * (center:PointToObjectSpace(pivot.Position) * ratio)
				end
				host.rawSet(o, "Scale", host.scaleOf(o) * ratio)
			end
			for k, power in powersOf(o) or {} do
				scaleProperty(o, k, power, ratio)
			end
			-- Only a file mesh's Scale is a size; the others scale with their part.
			if o:IsA("FileMesh") and (o.ClassName ~= "SpecialMesh" or o.MeshType == Enum.MeshType.FileMesh) then
				scaleProperty(o, "Scale", 1, ratio)
			end
		end
		-- The pivot is read first, since parts move as they scale, and joints place
		-- nothing until all have.
		host.scalingModel = true
		host.whileWeldsRest(m, function()
			scale(m)
			for _, o in m:GetDescendants() do
				scale(o)
			end
		end)
		host.scalingModel = false
		host.rawSet(m, "Scale", n)
	end)
end
