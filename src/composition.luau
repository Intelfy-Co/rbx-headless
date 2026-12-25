-- SceneAnalysisService's counts of a DataModel's instances by class, in the groups
-- Studio 0.751 sorts every creatable class into (probed on 2026-12-22). Services
-- and network replicators are not counted, nor is GuiService's ScreenshotHud. Nothing is drawn, so no triangles are, which is also what a
-- Studio server answers.
return function(host, env)
	local GROUPS = {
		{ "3D Objects", "Part Terrain Camera Actor CornerWedgePart Flag FlagStand HopperBin IntersectOperation MeshPart Model NegateOperation PartOperation ProceduralModel Seat SkateboardPlatform SpawnLocation Tool TrussPart UnionOperation VehicleSeat ViewportCamera WedgePart WorldModel Status" },
		{ "Physics", "AirController AlignOrientation AlignPosition AngularVelocity AnimationConstraint AtmosphereSensor Attachment BallSocketConstraint BodyAngularVelocity BodyForce BodyGyro BodyPosition BodyThrust BodyVelocity BuoyancySensor ClimbController ControllerManager ControllerPartSensor CylindricalConstraint TouchTransmitter FluidForceSensor Glue GroundController HingeConstraint LineForce LinearVelocity ManualGlue ManualWeld Motor Motor6D NoCollisionConstraint PhysicsActivitySensor Plane PlaneConstraint PrismaticConstraint RigidConstraint RocketPropulsion RodConstraint RopeConstraint Rotate RotateP RotateV Snap SpringConstraint SwimController Torque TorsionSpringConstraint UniversalConstraint VectorForce VelocityMotor Weld WeldConstraint" },
		{ "UI", "AdGui ArcHandles BillboardGui BoxHandleAdornment CanvasGroup ClickDetector ConeHandleAdornment CylinderHandleAdornment Dialog DialogChoice DragDetector FloorWire Frame GuiMain Handles ImageButton ImageHandleAdornment ImageLabel InputActionLabel LineHandleAdornment Path2D PlayerGui ProximityPrompt PyramidHandleAdornment ScreenGui ScrollingFrame SelectionBox SelectionPartLasso SelectionPointLasso SelectionSphere SphereHandleAdornment SurfaceGui SurfaceSelection TextBox TextButton TextChannel TextChannelWindow TextChatCommand TextLabel UIAspectRatioConstraint UIBlur UICorner UIDragDetector UIFlexItem UIGradient UIGridLayout UIListLayout UIPadding UIPageLayout UIScale UIShadow UISizeConstraint UIStroke UITableLayout UITextSizeConstraint VideoDisplay VideoFrame ViewportFrame WireframeHandleAdornment ChatWindowConfiguration ChatInputBarConfiguration BubbleChatConfiguration ChannelTabsConfiguration" },
		{ "Lights", "PointLight SpotLight SurfaceLight" },
		{ "PostProcessing", "Atmosphere BloomEffect BlurEffect Clouds ColorCorrectionEffect ColorGradingEffect DepthOfFieldEffect Highlight Sky SunRaysEffect" },
		{ "Scripts", "BindableEvent BindableFunction LocalScript ModuleScript RemoteEvent RemoteFunction Script" },
		{ "Audio", "AudioCompressor AudioDeviceOutput AudioEmitter AudioEqualizer AudioFader AudioListener AudioPlayer ChorusSoundEffect CompressorSoundEffect DistortionSoundEffect EchoSoundEffect EqualizerSoundEffect FlangeSoundEffect PitchShiftSoundEffect ReverbSoundEffect Sound SoundGroup TremoloSoundEffect Wire" },
		{ "Animation", "Animation AnimationController IKControl KeyframeSequence Animator" },
		{ "Values", "BinaryStringValue BoolValue BrickColorValue CFrameValue Color3Value DoubleConstrainedValue IntConstrainedValue IntValue NumberValue ObjectValue RayValue StringValue Vector3Value" },
		{ "Character", "Accessory AccessoryDescription Accoutrement BodyColors BodyPartDescription CharacterMesh FaceControls Hat Humanoid HumanoidDescription Pants Shirt ShirtGraphic Skin WrapTarget" },
		{ "Textures", "Decal MaterialVariant SurfaceAppearance Texture" },
		{ "Meshes", "BlockMesh CylinderMesh FileMesh SpecialMesh" },
		{ "Particles", "Beam Explosion Fire ParticleEmitter Smoke Sparkles Trail" },
		{ "Services & Storage", "Folder Configuration GeneratedFolder Player" },
		{ "Misc", "Backpack ForceField HapticEffect PathfindingLink PathfindingModifier PlayerScripts StarterGear Team StarterPlayerScripts StarterCharacterScripts" },
	}
	local groupOf = {}
	for i, group in GROUPS do
		for _, class in string.split(group[2], " ") do
			groupOf[class] = i
		end
	end
	host.method("SceneAnalysisService", "GetInstanceCompositionAsync", function(service)
		local counts, total = {}, 0
		for _, o in (service:FindFirstAncestorOfClass("DataModel") or game):GetDescendants() do
			local class = o.ClassName
			local _, isService = host.classInfo(class)
			if not isService and class ~= "ScreenshotHud" and not o:IsA("NetworkReplicator") then
				local i = groupOf[class] or #GROUPS + 1
				counts[i] = counts[i] or {}
				counts[i][class] = (counts[i][class] or 0) + 1
				total += 1
			end
		end
		local children = {}
		for i = 1, #GROUPS + 1 do
			if counts[i] then
				local list, sum = {}, 0
				for class, n in counts[i] do
					table.insert(list, { Name = class, Size = n })
					sum += n
				end
				-- Largest first, and by name among equals so runs agree.
				table.sort(list, function(a, b)
					return if a.Size ~= b.Size then a.Size > b.Size else a.Name < b.Name
				end)
				table.insert(children, { Name = if GROUPS[i] then GROUPS[i][1] else "Unclassified", Children = list, Size = sum })
			end
		end
		return { Name = "InstanceComposition", Children = children, Size = total }
	end)
	host.method("SceneAnalysisService", "GetTriangleCompositionAsync", function()
		return { Name = "TriangleComposition", Children = {}, Sizes = { Triangles = 0, Drawcalls = 0 } }
	end)
	-- No asset is ever downloaded, so none takes memory.
	for name, label in { GetAnimationMemoryAsync = "AnimationMemory", GetAudioMemoryAsync = "AudioMemory" } do
		host.method("SceneAnalysisService", name, function()
			return { Name = label, Children = {}, Size = 0 }
		end)
	end
	-- The collision data that MeshParts and unions were saved with, one entry for those
	-- that have the same, by the first of them. A block's is 15 bytes, which is also what
	-- a shape made while the game runs counts as.
	host.method("SceneAnalysisService", "GetCollisionGeometryMemoryAsync", function(service)
		local list, by, total = {}, {}, 0
		for _, o in (service:FindFirstAncestorOfClass("DataModel") or game):GetService("Workspace"):GetDescendants() do
			if o:IsA("MeshPart") or o:IsA("PartOperation") then
				local ok, data = pcall(host.rawGet, o, "PhysicalConfigData")
				data = if ok and type(data) == "string" and data ~= "" then data else "CSGPHS\3\0\0\0BLOCK"
				local entry = by[data]
				if not entry then
					entry = { Name = o.Name, Size = #data, Owners = {} }
					by[data] = entry
					table.insert(list, entry)
					total += #data
				end
				table.insert(entry.Owners, o)
			end
		end
		for _, entry in list do
			if #entry.Owners > 1 then
				entry.Name ..= ` (+{#entry.Owners - 1} more)`
			end
		end
		return { Name = "CollisionGeometryMemory", Children = list, Size = total }
	end)

	-- Both of the next need every script watched from its start, so that happens only in a
	-- place, or for a test, whose code names them.
	local groups, made = nil, nil
	function host.watchMemory(test)
		local function has(source)
			return string.find(source, "GetScriptMemoryAsync", 1, true) or string.find(source, "GetUnparentedInstancesAsync", 1, true)
		end
		local found = has(test)
		if not found then
			for _, o in game:QueryDescendants("LuaSourceContainer") do
				-- Some of these classes have no Source.
				local ok, source = pcall(host.rawGet, o, "Source")
				if ok and has(source or "") then
					found = true
					break
				end
			end
		end
		if not found then
			return
		end
		-- 255 is the most Luau keeps apart, one of them its own.
		groups = {}
		function host.memoryGroup(script)
			if not script or #groups >= 250 then
				return nil
			end
			local name = `s{#groups + 1}`
			table.insert(groups, { script = script, name = name })
			return name
		end
		made = setmetatable({}, { __mode = "k" })
		-- By the script that made it, which debug.info names past the simulator's own code.
		function host.made(o)
			local level = 2
			while true do
				local source = debug.info(level, "s")
				if not source then
					return
				elseif source ~= "[C]" and not string.match(source, "^%l+$") then
					made[o] = source
					return
				end
				level += 1
			end
		end
		local clone = host.clone
		function host.clone(...)
			local copy = clone(...)
			if copy then
				host.made(copy)
			end
			return copy
		end
	end
	local function named(a, b)
		return a.Name < b.Name
	end
	-- Instances out of the game that a script still holds on to, counted by class.
	host.method("SceneAnalysisService", "GetUnparentedInstancesAsync", function(service)
		local root = service:FindFirstAncestorOfClass("DataModel") or game
		host.collect()
		local by, total = {}, 0
		local runs = {}
		for _, g in groups or {} do
			if g.script:IsDescendantOf(root) then
				runs[g.script:GetFullName()] = true
			end
		end
		for o, source in made or {} do
			if runs[source] and not o:IsDescendantOf(game) and not o:FindFirstAncestorOfClass("DataModel") then
				by[source] = by[source] or {}
				by[source][o.ClassName] = (by[source][o.ClassName] or 0) + 1
			end
		end
		local children = {}
		for source, counts in by do
			local list, sum = {}, 0
			for class, n in counts do
				table.insert(list, { Name = class, Size = n })
				sum += n
			end
			table.sort(list, named)
			table.insert(children, { Name = source, Children = list, Size = sum })
			total += sum
		end
		table.sort(children, named)
		return { Name = "UnparentedInstances", Children = children, Size = total }
	end)
	-- What each script's own threads hold in Luau's heap. Studio's total has its virtual
	-- machine's own memory in it too, and other sizes, since its machine is another build.
	host.method("SceneAnalysisService", "GetScriptMemoryAsync", function(service)
		local root = service:FindFirstAncestorOfClass("DataModel") or game
		env.task.wait()
		local sizes = host.memoryByGroup()
		local services, total = {}, 0
		for _, g in groups or {} do
			local size = sizes[g.name]
			local at = g.script
			if not size or not at:IsDescendantOf(root) then
				continue
			end
			while at.Parent ~= root do
				at = at.Parent
			end
			local top = services[at.Name] or { Name = at.Name, Size = 0, kinds = {} }
			services[at.Name] = top
			local kind = if g.script:IsA("ModuleScript") then "ModuleScripts" else "Scripts"
			local list = top.kinds[kind] or { Name = kind, Children = {}, Size = 0 }
			top.kinds[kind] = list
			table.insert(list.Children, { Name = g.script:GetFullName(), Size = size })
			list.Size += size
			top.Size += size
			total += size
		end
		local children = {}
		for _, top in services do
			local kinds = {}
			for _, list in top.kinds do
				table.sort(list.Children, function(a, b)
					return a.Size > b.Size
				end)
				table.insert(kinds, list)
			end
			table.sort(kinds, named)
			table.insert(children, { Name = top.Name, Children = kinds, Size = top.Size })
		end
		table.sort(children, function(a, b)
			return a.Size > b.Size
		end)
		return { Name = "ScriptMemory", Children = children, Size = total }
	end)
end
