-- What a table looks like once an event or a function has carried it to its handler,
-- and the names new instances start with. Studio playtests showed both on 2026-12-22.
return function(host, typeof)
	-- Roblox names some types differently inside a converted key.
	local NAMES = {
		CFrame = "CoordinateFrame",
		EnumItem = "token",
		BrickColor = "int",
		Enum = "null",
		["function"] = "Function",
		table = "Table",
	}
	local function called(key)
		local kind = typeof(key)
		if kind == "number" then
			return string.format("%d", if key < 0 then math.ceil(key) else math.floor(key))
		elseif kind == "boolean" then
			error("Invalid table key type used", 0)
		elseif kind == "string" then
			return key
		end
		return `<{NAMES[kind] or kind}> ({tostring(key)})`
	end

	-- What the network has no form for.
	local UNSENT = {
		["function"] = true,
		RaycastParams = true,
		OverlapParams = true,
		RaycastResult = true,
		RBXScriptSignal = true,
		RBXScriptConnection = true,
		SharedTable = true,
		CatalogSearchParams = true,
	}
	-- Copies a value for its receiver. A table with a length is a list, and only its
	-- numbered items go along; any other table gets string keys. Metatables, frozen
	-- state and shared subtables are lost. Threads, proxies and enums themselves are
	-- dropped and buffers are copied. A bindable passes functions on as they are; a
	-- remote drops them, rounds rotations and maps instances to the receiver's own, with
	-- nil for one it does not have.
	local DROPPED = { thread = true, userdata = true, Enum = true, Enums = true }
	local function copy(value, remote, map, open)
		local kind = host.typeName(value)
		if kind == "Instance" or kind == "Object" then
			return if map then map[value] else value
		elseif DROPPED[kind] or remote and UNSENT[kind] then
			return nil
		elseif kind == "CFrame" and remote then
			return host.sentFrame(value)
		elseif kind == "Random" and remote then
			return value:Clone()
		elseif kind == "buffer" then
			local bytes = buffer.create(buffer.len(value))
			buffer.copy(bytes, 0, value)
			return bytes
		elseif kind ~= "table" then
			return value
		end
		open = open or {}
		if open[value] then
			error("tables cannot be cyclic", 0)
		end
		open[value] = true
		local count, result = rawlen(value), nil
		if count > 0 then
			result = table.create(count)
			for i = 1, count do
				result[i] = copy(rawget(value, i), remote, map, open)
			end
		else
			result = {}
			for key, item in next, value do
				key = called(key)
				result[key] = copy(item, remote, map, open)
			end
		end
		open[value] = nil
		return result
	end
	host.keyName, host.dropped = called, DROPPED
	local function each(remote, map, ...)
		local args = table.pack(...)
		for i = 1, args.n do
			local kind = type(args[i])
			if kind ~= "number" and kind ~= "string" and kind ~= "boolean" and kind ~= "nil" then
				args[i] = copy(args[i], remote, map)
			end
		end
		return table.unpack(args, 1, args.n)
	end
	function host.copyArgs(...)
		return each(false, nil, ...)
	end
	function host.remoteArgs(map, ...)
		return each(true, map, ...)
	end

	---- The names Instance.new gives where they differ from the class's
	local START = {
		Value = "BinaryStringValue BoolValue BrickColorValue CFrameValue Color3Value DoubleConstrainedValue IntConstrainedValue IntValue NumberValue ObjectValue RayValue StringValue Vector3Value",
		Mesh = "BlockMesh CylinderMesh FileMesh SpecialMesh",
		Clothing = "Pants Shirt",
		Event = "BindableEvent",
		Function = "BindableFunction",
		["Body Colors"] = "BodyColors",
		["Shirt Graphic"] = "ShirtGraphic",
		PlaneConstraint = "Plane",
		Folder = "GeneratedFolder",
		Message = "Hint",
		CornerWedge = "CornerWedgePart",
		Wedge = "WedgePart",
		Truss = "TrussPart",
		Union = "UnionOperation",
		NegativePart = "NegateOperation",
		Intersection = "IntersectOperation",
		Pose = "NumberPose",
		Bloom = "BloomEffect",
		Blur = "BlurEffect",
		ColorCorrection = "ColorCorrectionEffect",
		ColorGrading = "ColorGradingEffect",
		DepthOfField = "DepthOfFieldEffect",
		SunRays = "SunRaysEffect",
		Instance = "AnimationGraphDefinition AnimationNodeDefinition AnimationValueNodeDefinition AnimationValueOutputDefinition Annotation WorkspaceAnnotation AudioSearchParams BubbleChatMessageProperties CompositeValueCurve CurveAnimation DataStoreGetOptions DataStoreIncrementOptions DataStoreOptions DataStoreSetOptions EulerRotationCurve ExperienceInviteOptions FloatCurve FunctionalTest GetTextBoundsParams HiddenSurfaceRemovalAsset HumanoidController MarkerCurve PartOperationAsset ReflectionMetadata ReflectionMetadataCallbacks ReflectionMetadataClass ReflectionMetadataClasses ReflectionMetadataEnum ReflectionMetadataEnumItem ReflectionMetadataEnums ReflectionMetadataEvents ReflectionMetadataFunctions ReflectionMetadataMember ReflectionMetadataProperties ReflectionMetadataYieldFunctions RotationCurve StateMachineTransitionDefinition TeleportOptions TextChatMessageProperties ValueCurve Vector3Curve VehicleController VisualizationMode VisualizationModeCategory",
	}
	host.startNames = {}
	for text, classes in START do
		for _, class in string.split(classes, " ") do
			host.startNames[class] = text
		end
	end
end
