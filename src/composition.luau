-- SceneAnalysisService's counts of a DataModel's instances by class, in the groups
-- Studio 0.751 sorts every creatable class into (probed on 2026-12-22). Services
-- and network replicators are not counted, nor is GuiService's ScreenshotHud. Nothing is drawn, so no triangles are, which is also what a
-- Studio server answers.
return function(host)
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
end
