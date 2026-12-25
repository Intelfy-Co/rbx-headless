-- Members Roblox lists but has not switched on, or that answer without doing
-- anything: scripts get the same refusal or the same fixed value here. What each
-- answers follows Studio 0.751 on 2026-12-22.
return function(host, env)
	local method, event, property = host.method, host.event, host.property
	local derive, expect, stored = host.derivedProps.derive, host.derivedProps.expect, host.derivedProps.stored

	---- Refusals, by class and method
	local CONTROL = "ControlState is not enabled"
	local SAFETY = "Safety callback API is not enabled"
	local IMAGES = "AnimatedImage is not enabled"
	local BETA = "Beta is not enabled"
	host.ownArguments = host.ownArguments or {}
	local REFUSED = {
		ControlState = {
			AddBoolField = CONTROL,
			AddCFrameField = CONTROL,
			AddInstanceField = CONTROL,
			AddIntField = CONTROL,
			AddNumberField = CONTROL,
			AddUnitVector3Field = CONTROL,
			AddVector2Field = CONTROL,
			AddVector3Field = CONTROL,
			SetField = CONTROL,
			UpdateFields = CONTROL,
			HasField = "ControlState.HasField is not enabled",
		},
		AnimationPlayer = {
			GetParameter = "AnimationPlayer:GetParameter is not available yet!",
			SetParameter = "AnimationPlayer:SetParameter is not available yet!",
		},
		AnimationClipProvider = {
			AddAnimatedImageClipAsync = IMAGES,
			GetAnimatedImageClipFramesAsync = IMAGES,
			GetAnimatedImageClipsAsync = IMAGES,
			GetAnimatedImageClipsChangedSignal = IMAGES,
			GetAnimatedImageFrameIndexAtTimeAsync = IMAGES,
			GetClipEvaluatorAsync = "AnimationClipProvider:GetClipEvaluatorAsync is not currently enabled",
		},
		Animator = { RegisterEvaluationParallelCallback = "RegisterEvaluationParallelCallback is not enabled!" },
		AudioStreamReader = {
			Peek = "AudioStreamReader is not enabled",
			Read = "AudioStreamReader is not enabled",
		},
		AudioStreamWriter = {
			Space = "AudioStreamWriter is not enabled",
			Write = "AudioStreamWriter is not enabled",
		},
		LayerCollector = { GetLayoutNodeTree = "Internal Permission is required for this feature." },
		AuthService = {
			CanPromptAccountLinkAsync = "AuthService:CanPromptAccountLinkAsync: API is not yet enabled.",
			PromptAccountLinkAsync = "AuthService:PromptAccountLinkAsync: API is not yet enabled.",
		},
		ControllerPartSensor = { GetExtents = "ControllerPartSensor:GetExtents is not enabled" },
		FeatureMatchingService = { CreateTable = "FeatureMatchingService:CreateTable is not yet enabled" },
		FeatureMatchingTable = { GetSchema = "FeatureMatchingTable:GetSchema is not yet enabled" },
		GeometryService = {
			BakeToMeshAsync = "GeometryService:BakeToMeshAsync: This API is not available yet",
			SplitApartAsync = "GeometryService:SplitApartAsync: This API is not yet released!",
		},
		GuiService = {
			DismissNotification = "GuiService:DismissNotification is not yet enabled!",
			SendNotification = "GuiService:SendNotification is not yet enabled!",
		},
		HttpRbxApiService = { RequestLimitedAsync = "RequestLimitedAsync is disabled" },
		InputBinding = { Recalibrate = "InputBinding:Recalibrate() is not enabled" },
		MarketplaceService = { CanUsersTransferRobuxAsync = "CanUsersTransferRobuxAsync is not enabled" },
		MeshPart = { GetSurfaceSlotsAsync = "MeshPart:GetSurfaceSlotsAsync is not yet enabled" },
		MLService = { CreateSessionAsync = "MLService is not enabled" },
		ModerationService = { BindViolationProcessor = SAFETY, MockViolationCallbackAsync = SAFETY },
		MemoryStoreService = { GetDistributedCounter = "MemoryStoreDistributedCounter is not enabled." },
		OpenCloudService = { GetApiV1 = "API is not enabled" },
		SocialService = { PromptRateExperienceAsync = "SocialService:PromptRateExperienceAsync is not yet enabled." },
		ScriptService = { ResolveModulePath = "ScriptService:ResolveModulePath is not enabled" },
		Terrain = {
			ClearVoxelsAsync_beta = BETA,
			IterateVoxelsAsync_beta = BETA,
			ModifyVoxelsAsync_beta = BETA,
			ReadVoxelsAsync_beta = BETA,
			WriteVoxelsAsync_beta = BETA,
		},
		UniqueIdLookupService = {
			GetOrCreateUniqueIdRemoteCommand = "The current thread cannot call 'GetOrCreateUniqueIdRemoteCommand' (lacking capability RemoteCommand)",
		},
		VideoPlayer = { LoadAsync = "VideoPlayer:loadAsync is not enabled" },
	}
	-- These name the calling script, as an error raised in it would.
	local POSITIONED = { ScriptService = true }
	-- These refuse before looking at their arguments.
	local FIRST = { AudioStreamReader = true, AudioStreamWriter = true }
	for class, members in REFUSED do
		for name, message in members do
			if FIRST[class] then
				host.ownArguments[`{class}.{name}`] = true
			end
			method(class, name, function()
				error(message, if POSITIONED[class] then 2 else 0)
			end)
		end
	end
	-- The queue service's errors are tables.
	method("QueueService", "GetStandardQueue", function()
		error({ Code = "AccessDenied", Message = "QueueService is not enabled.", Retryable = false }, 0)
	end)

	-- It can be read, and calling it says that it is not there.
	method("TestService", "ScopeTime", function()
		error("ScopeTime is not a valid member of TestService", 0)
	end)
	-- No ad ever tells of anything, so what a script sets is not kept.
	property("AdGui", "OnAdEvent", function()
		error("OnAdEvent is a callback member of AdGui; you can only set the callback value, get is not available", 0)
	end)
	host.isCallback.OnAdEvent = true
	host.setter("AdGui", "OnAdEvent", function() end)
	-- No operation is known to it, on the server either.
	method("OpenCloudService", "InvokeAsync", function(service)
		local root = service:FindFirstAncestorOfClass("DataModel")
		error(if root and root ~= game then "InvokeAsync should only be called from the server." else "Unable to find version.", 0)
	end)
	derive("VoiceChatInternal", {
		VoiceChatState = {
			function()
				error("VoiceChatInternal API security check failed", 0)
			end,
			function()
				error("Unable to assign property VoiceChatState. Property is read only", 0)
			end,
		},
	})

	---- Points, which Roblox took away in 2018: none are kept
	method("PointsService", "AwardPoints", function(_, id, amount)
		return id, 0, amount
	end)
	method("PointsService", "GetAwardablePoints", function()
		return 2147483647
	end)
	for _, name in { "GetPointBalance", "GetGamePointBalance" } do
		method("PointsService", name, function()
			return 0
		end)
	end

	---- The profiler's data
	-- Nothing records the frames of a run, so every slot is empty, as the unused ones are
	-- in Studio. Studio answers wrong arguments the way Luau's own libraries do.
	local function positioned(name, kinds)
		host.ownArguments[`MicroProfilerService.{name}`] = true
		method("MicroProfilerService", name, function(_, ...)
			local given = table.pack(...)
			for i, kind in kinds do
				local v = given[i]
				if i > given.n then
					error(`missing argument #{i + 1} ({kind} expected)`, 2)
				elseif env.typeof(v) ~= kind and not (kind == "number" and tonumber(v)) then
					error(`invalid argument #{i + 1} ({kind} expected, got {env.typeof(v)})`, 2)
				end
			end
			return 0
		end)
	end
	positioned("GetDataInRange", { "number", "number", "number", "buffer", "number" })
	positioned("ProcessCommand", { "buffer", "number", "number" })
	method("MicroProfilerService", "GetDataSize", function()
		return 0
	end)

	---- Methods that answer without doing anything
	local function answers(class, names, make)
		for _, name in names do
			method(class, name, make or function() end)
		end
	end
	local function empty()
		return {}
	end
	local function zero()
		return 0
	end
	answers("ControlState", { "GetState", "GetChangedState" }, empty)
	answers("ControlState", { "GetReplicationWeight" }, zero)
	answers("RenderingTest", { "RenderdocTriggerCapture" })
	answers("AnimationPlayer", { "Play", "Pause", "Stop" })
	answers("JointsService", {
		"ClearJoinAfterMoveJoints",
		"CreateJoinAfterMoveJoints",
		"SetJoinAfterMoveInstance",
		"SetJoinAfterMoveTarget",
		"ShowPermissibleJoints",
	})
	-- A ValueCurve accepts keys and keeps none.
	method("ValueCurve", "InsertKey", function(_, key)
		if key == nil then
			error("Argument 1 missing or nil", 0)
		elseif typeof(key) ~= "ValueCurveKey" then
			error(`Unable to cast {host.castName(key)} to ValueCurveKey`, 0)
		end
		return {}
	end)
	answers("ValueCurve", { "GetKeys", "GetKeyIndicesAtTime", "InsertKeyValue" }, empty)
	answers("ValueCurve", { "RemoveKeyAtIndex", "SetKeys" }, zero)
	answers("ValueCurve", { "GetKeyAtIndex" }, host.noValueKey)
	answers("CompositeValueCurve", { "GetComponentCurves" }, empty)
	for _, class in { "ValueCurve", "CompositeValueCurve" } do
		answers(class, { "GetValueAtTime" }, function()
			return nil
		end)
	end

	---- Events nothing fires while the feature is off
	for class, names in
		{
			ControlState = { "OnStateChanged" },
			AnimationPlayer = { "Ended", "Stopped" },
			NotificationService = { "Roblox17sConnectionChanged", "Roblox17sEventReceived" },
			PointsService = { "PointsAwarded" },
			MicroProfilerService = { "DataChanged" },
			-- Nothing is drawn, and no video has subtitles.
			RenderingTest = { "TestFramesCountdownAboutToStart" },
			VideoFrame = { "SubtitlesChanged" },
			-- Only Studio changes what is selected.
			Selection = { "SelectionChanged" },
		}
	do
		for _, name in names do
			property(class, name, function(o)
				return event(o, name)
			end)
		end
	end

	---- Properties
	local function fixed(value)
		return {
			function()
				return value
			end,
		}
	end
	-- A property that keeps what a script writes and starts at a default.
	local function kept(key, kind, default)
		return {
			stored(key, default),
			function(_, v)
				expect(key, kind, v)
			end,
		}
	end
	derive("ValueCurve", { Length = fixed(0), ValueType = fixed("nil") })
	derive("AnimationPlayer", { IsPlaying = fixed(false), TimePosition = kept("TimePosition", "number", 0) })
	for _, class in { "AudioStreamReader", "AudioStreamWriter" } do
		derive(class, { SampleRate = fixed(48000), SampleFormat = fixed(Enum.AudioSampleFormat.Float32) })
	end
	derive("FeatureMatchingTable", { SchemaName = fixed("") })
	-- No ad is ever served, so a placement has no reward and shows nothing.
	derive("AdPlacement", {
		RewardId = fixed(""),
		RewardName = fixed(""),
		RewardImageContent = fixed(Content.none),
		Visible = fixed(false),
	})
	for _, class in { "Smoke", "Sparkles" } do
		derive(class, { LocalTransparencyModifier = kept("LocalTransparencyModifier", "number", 0) })
	end
	derive("AirController", { LinearImpulse = kept("LinearImpulse", "Vector3", Vector3.zero) })
	derive("PhysicsActivitySensor", {
		-- It read true for parts at rest, anchored, falling and out of the world.
		Active = fixed(true),
		Position = kept("Position", "Vector3", Vector3.zero),
		Size = kept("Size", "Vector3", Vector3.zero),
	})
	-- An animation that moved a rig's root left these alone.
	derive("Animator", { RootMotion = fixed(CFrame.identity), RootMotionWeight = fixed(0) })
	-- A label on screen resolved nothing for keys, modifiers, names or images.
	derive("InputActionLabel", { ResolvedText = fixed(""), ResolvedImageContent = fixed(Content.none) })
	derive("RenderingTest", {
		Orientation = kept("Orientation", "Vector3", Vector3.zero),
		Position = kept("Position", "Vector3", Vector3.zero),
	})
	derive("AssetDeliveryProxy", {
		Interface = kept("Interface", "string", ""),
		Port = kept("Port", "number", 0),
		StartServer = kept("StartServer", "boolean", false),
	})
	derive("IncrementalPatchBuilder", {
		AddPathsToBundle = kept("AddPathsToBundle", "boolean", false),
		BuildDebouncePeriod = kept("BuildDebouncePeriod", "number", 0.1),
		HighCompression = kept("HighCompression", "boolean", false),
		SerializePatch = kept("SerializePatch", "boolean", true),
		UseFileLevelCompressionInsteadOfChunk = kept("UseFileLevelCompressionInsteadOfChunk", "boolean", false),
		ZstdCompression = kept("ZstdCompression", "boolean", false),
	})
	derive("StarterGear", { Loaded = fixed(false) })
	derive("Selection", { SelectionThickness = fixed(0.019999999552965164) })
	-- How long a clip lasts, read from its keys.
	derive("AnimationClip", {
		Length = {
			function(clip)
				local data = host.clipData(clip)
				return if data then data.length else 0
			end,
		},
	})

	---- The core GUI's settings
	-- No core GUI is drawn, so these keep what scripts write.
	derive("BaseCoreGuiConfiguration", { Enabled = kept("Enabled", "boolean", true) })
	local OPEN = { PlayerListConfiguration = true, CapturesViewConfiguration = false, SelfViewConfiguration = false }
	for class, open in OPEN do
		derive(class, { Open = kept("Open", "boolean", open) })
		derive("CoreGuiConfiguration", {
			[class] = {
				function(service)
					host.fillService(service, host.serviceContents.CoreGuiConfiguration)
					return service:FindFirstChildOfClass(class)
				end,
			},
		})
	end
	derive("ScreenshotHud", {
		CameraButtonIcon = kept("CameraButtonIcon", "string", ""),
		CameraButtonIconContent = kept("CameraButtonIconContent", "Content", Content.none),
		CameraButtonPosition = kept("CameraButtonPosition", "UDim2", UDim2.new()),
		CloseButtonPosition = kept("CloseButtonPosition", "UDim2", UDim2.new()),
		CloseWhenScreenshotTaken = kept("CloseWhenScreenshotTaken", "boolean", true),
		ExperienceNameOverlayEnabled = kept("ExperienceNameOverlayEnabled", "boolean", true),
		HideCoreGuiForCaptures = kept("HideCoreGuiForCaptures", "boolean", true),
		HidePlayerGuiForCaptures = kept("HidePlayerGuiForCaptures", "boolean", true),
		UsernameOverlayEnabled = kept("UsernameOverlayEnabled", "boolean", false),
		Visible = kept("Visible", "boolean", false),
	})
end
