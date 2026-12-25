-- Deprecated members that games still call, on top of the members that replaced them.
-- What the reference leaves open follows Studio's answers on 2026-12-22.
return function(host, env, heartbeat)
	local method, property, event = host.method, host.property, host.event
	local headless = env.headless

	---- GUI tweens
	-- A tween of an object's Position or Size. An object has one of each at a time: a
	-- second is refused unless it overrides. TweenSizeAndPosition starts both, which end
	-- on their own but share one callback, called once: Completed when the last ends,
	-- Canceled when either is overridden. A tween goes on while its object is out of the
	-- DataModel, and then ends without its callback.
	do
		local running, connection = {}, nil
		-- Those overridden since the last step, which hear of it then.
		local overridden = {}
		local TweenService = game:GetService("TweenService")
		local function find(obj, key)
			for i, t in running do
				if t.obj == obj and t.key == key then
					return t, i
				end
			end
			return nil
		end
		local function report(group, status)
			if not group.reported then
				group.reported = true
				if group.callback then
					env.task.spawn(group.callback, status)
				end
			end
		end
		local function step(dt)
			local gone = overridden
			overridden = {}
			for _, group in gone do
				report(group, Enum.TweenStatus.Canceled)
			end
			for _, t in table.clone(running) do
				local at = table.find(running, t)
				if not at then
					continue
				end
				t.elapsed += dt
				local x = if t.time > 0 then math.min(1, t.elapsed / t.time) else 1
				t.obj[t.key] = if x >= 1 then t.goal else t.from:Lerp(t.goal, TweenService:GetValue(x, t.style, t.direction))
				if x >= 1 then
					table.remove(running, at)
					t.group.left -= 1
					if t.group.left == 0 and t.obj:FindFirstAncestorOfClass("DataModel") then
						report(t.group, Enum.TweenStatus.Completed)
					end
				end
			end
			if #running == 0 and connection then
				connection:Disconnect()
				connection = nil
			end
		end
		local function start(obj, goals, direction, style, time, override, callback)
			if not obj:FindFirstAncestorOfClass("DataModel") then
				error("Can only tween objects in the workspace", 0)
			end
			for _, goal in goals do
				if not override and find(obj, goal[1]) then
					return false
				end
			end
			local group = { callback = callback, left = #goals }
			for _, goal in goals do
				local old, i = find(obj, goal[1])
				if old then
					table.remove(running, i)
					table.insert(overridden, old.group)
				end
				table.insert(running, {
					obj = obj,
					key = goal[1],
					from = obj[goal[1]],
					goal = goal[2],
					direction = direction or Enum.EasingDirection.Out,
					style = style or Enum.EasingStyle.Quad,
					time = time or 1,
					elapsed = 0,
					group = group,
				})
			end
			connection = connection or heartbeat:Connect(step)
			return true
		end
		method("GuiObject", "TweenPosition", function(obj, position, ...)
			return start(obj, { { "Position", position } }, ...)
		end)
		method("GuiObject", "TweenSize", function(obj, size, ...)
			return start(obj, { { "Size", size } }, ...)
		end)
		method("GuiObject", "TweenSizeAndPosition", function(obj, size, position, ...)
			return start(obj, { { "Size", size }, { "Position", position } }, ...)
		end)
	end

	---- Characters
	-- The Animator that loads the track is made when there is none.
	for _, class in { "Humanoid", "AnimationController" } do
		method(class, "LoadAnimation", function(o, animation)
			if animation == nil or not animation:IsA("Animation") then
				error("LoadAnimation requires an Animation object", 0)
			elseif animation.AnimationId == "" then
				error("LoadAnimation requires the asset id to not be empty", 0)
			end
			local animator = o:FindFirstChildOfClass("Animator")
			if not animator then
				animator = Instance.new("Animator")
				animator.Parent = o
			end
			return animator:LoadAnimation(animation)
		end)
	end
	-- The unfinished status library: Studio adds none, and none of its events fires.
	for _, name in
		{ "AddStatus", "AddCustomStatus", "HasStatus", "HasCustomStatus", "RemoveStatus", "RemoveCustomStatus" }
	do
		method("Humanoid", name, function()
			return false
		end)
	end
	method("Humanoid", "GetStatuses", function()
		return {}
	end)
	for _, name in { "StatusAdded", "StatusRemoved", "CustomStatusAdded", "CustomStatusRemoved" } do
		property("Humanoid", name, function(h)
			return event(h, name)
		end)
	end

	---- Old names of methods and events that work the same
	for class, names in {
		AssetService = { GetAssetIdsForPackage = "GetAssetIdsForPackageAsync", SearchAudio = "SearchAudioAsync" },
		BadgeService = { AwardBadge = "AwardBadgeAsync", UserHasBadge = "UserHasBadgeAsync" },
		ContextActionService = { BindActionToInputTypes = "BindAction" },
		Humanoid = {
			ApplyDescription = "ApplyDescriptionAsync",
			ApplyDescriptionReset = "ApplyDescriptionResetAsync",
			PlayEmote = "PlayEmoteAsync",
		},
		InsertService = { GetFreeDecals = "GetFreeDecalsAsync", GetFreeModels = "GetFreeModelsAsync" },
		LocalizationService = { GetTranslatorForPlayer = "GetTranslatorForPlayerAsync" },
		MarketplaceService = { PlayerOwnsAsset = "PlayerOwnsAssetAsync", PlayerOwnsBundle = "PlayerOwnsBundleAsync" },
		Model = { GetModelSize = "GetExtentsSize" },
		Players = {
			CreateHumanoidModelFromUserId = "CreateHumanoidModelFromUserIdAsync",
			GetHumanoidDescriptionFromOutfitId = "GetHumanoidDescriptionFromOutfitIdAsync",
			GetHumanoidDescriptionFromUserId = "GetHumanoidDescriptionFromUserIdAsync",
		},
	} do
		for old, current in names do
			method(class, old, function(o, ...)
				return o[current](o, ...)
			end)
		end
	end
	for class, names in {
		BasePart = { StoppedTouching = "TouchEnded" },
		CaptureService = { CaptureSaved = "UserCaptureSaved" },
	} do
		for old, current in names do
			property(class, old, function(o)
				return o[current]
			end)
		end
	end
	---- Player data and appearance
	-- The data persistence before data stores: Studio takes every save, keeps nothing
	-- and loads the defaults.
	for kind, default in { Boolean = false, Instance = false, Number = 0, String = "" } do
		for _, prefix in { "Save", "save" } do
			method("Player", prefix .. kind, function() end)
		end
		for _, prefix in { "Load", "load" } do
			method("Player", prefix .. kind, function()
				return if kind == "Instance" then nil else default
			end)
		end
	end
	for _, name in { "WaitForDataReady", "waitForDataReady" } do
		method("Player", name, function()
			return true
		end)
	end
	host.derive("Player", {
		DataReady = {
			function()
				return false
			end,
		},
		DataComplexity = {
			function()
				return 0
			end,
		},
	})
	do
		local written = {}
		host.derive("Player", {
			CharacterAppearance = {
				function(p)
					return written[p]
						or `https://avatar.roblox.com/v2/avatar/avatar-fetch/?placeId={game.PlaceId}&userId={p.UserId}`
				end,
				function(p, v)
					if type(v) ~= "string" then
						error(`Unable to assign property CharacterAppearance. string expected, got {typeof(v)}`, 0)
					end
					written[p] = v
					return true
				end,
			},
		})
	end
	method("Player", "GetFriendsOnline", function(p, count)
		return p:GetFriendsOnlineAsync(count)
	end)
	method("Player", "GetRoleInGroup", function(p, id)
		return p:GetRoleInGroupAsync(id)
	end)
	-- Roblox removed best friends, so nobody has any.
	method("Player", "IsBestFriendsWith", function()
		env.task.wait()
		return false
	end)
	-- Puts one asset where it belongs. A classic head takes decals and meshes, as
	-- documented; in Studio an R15 character's MeshPart head took none.
	method("Player", "LoadCharacterAppearance", function(p, asset)
		local character = p.Character
		local head = character and character:FindFirstChild("Head")
		if asset:IsA("Tool") then
			asset.Parent = p:FindFirstChildOfClass("StarterGear")
		elseif asset:IsA("Decal") or asset:IsA("DataModelMesh") then
			if head and not head:IsA("MeshPart") then
				asset.Parent = head
			end
		elseif
			asset:IsA("Accoutrement")
			or asset:IsA("CharacterAppearance")
			or asset:IsA("BasePart")
		then
			asset.Parent = character
		end
	end)
	-- What the user's avatar wears, in a Model: its scales, colors, clothing and
	-- accessories. Roblox's model also has folders of body part meshes for each rig.
	method("Players", "GetCharacterAppearanceAsync", function(service, id)
		local description = service:GetHumanoidDescriptionFromUserIdAsync(id)
		local avatar = service:CreateHumanoidModelFromDescriptionAsync(description, Enum.HumanoidRigType.R15)
		local model = Instance.new("Model")
		for name, value in {
			BodyDepthScale = description.DepthScale,
			BodyHeightScale = description.HeightScale,
			BodyProportionScale = description.ProportionScale,
			BodyTypeScale = description.BodyTypeScale,
			BodyWidthScale = description.WidthScale,
			HeadScale = description.HeadScale,
		} do
			local scale = Instance.new("NumberValue")
			scale.Name, scale.Value, scale.Parent = name, value, model
		end
		local colors = Instance.new("BodyColors")
		for _, limb in { "Head", "LeftArm", "LeftLeg", "RightArm", "RightLeg", "Torso" } do
			colors[limb .. "Color3"] = description[limb .. "Color"]
		end
		colors.Parent = model
		for _, o in avatar:GetChildren() do
			if (o:IsA("CharacterAppearance") and not o:IsA("BodyColors")) or o:IsA("Accoutrement") then
				o.Parent = model
			end
		end
		avatar:Destroy()
		return model
	end)
	---- Dragging
	-- The mouse or a finger drags a GUI object whose Draggable and Active are on, from a
	-- press on it or anything inside it, by the offset it moves. DragBegin has the
	-- position before the press and fires without any movement; DragStopped has the
	-- pointer's. Studio's own drags end a pixel or two behind the pointer.
	do
		local held, drag = {}, {}
		for _, name in { "DragBegin", "DragStopped" } do
			property("GuiObject", name, function(o)
				return event(o, name)
			end)
		end
		function drag.target(input, at)
			for _, o in host.guiUnderMouse(input, at) do
				local up = o
				while up and up:IsA("GuiObject") do
					if up.Draggable and up.Active then
						return up
					end
					up = up.Parent
				end
				if o.Active or o:IsA("GuiButton") or o:IsA("TextBox") then
					return nil
				end
			end
			return nil
		end
		function drag.press(input, o, x, y)
			held[input] = { object = o, from = o.Position, x = x, y = y, moved = false }
			event(o, "DragBegin"):fire(o.Position)
		end
		function drag.move(input, x, y)
			local d = held[input]
			if not d or (x == d.x and y == d.y and not d.moved) then
				return
			elseif host.isDestroyed(d.object) or not d.object.Draggable then
				held[input] = nil
				return
			end
			d.moved = true
			d.object.Position = d.from + UDim2.fromOffset(x - d.x, y - d.y)
		end
		-- Whether the press that ends moved an object.
		function drag.release(input, x, y)
			local d = held[input]
			held[input] = nil
			if d and not host.isDestroyed(d.object) then
				event(d.object, "DragStopped"):fire(x, y)
			end
			return d ~= nil and d.moved
		end
		host.guiDrag = drag
	end

	---- Camera
	-- Panning turns the camera about its Focus to a multiple of 45 degrees and tilting to
	-- a multiple of 10, up to 81, keeping its distance: both round where it is first, as
	-- measured in Studio.
	do
		local function turn(cam, change)
			local pitch, yaw = cam.CFrame:ToEulerAnglesYXZ()
			local focus = cam.Focus.Position
			local distance = (cam.CFrame.Position - focus).Magnitude
			pitch, yaw = change(math.deg(pitch), math.deg(yaw))
			cam.CFrame = CFrame.new(focus)
				* CFrame.fromEulerAnglesYXZ(math.rad(pitch), math.rad(yaw), 0)
				* CFrame.new(0, 0, distance)
		end
		method("Camera", "PanUnits", function(cam, units)
			turn(cam, function(pitch, yaw)
				return pitch, (math.round(yaw / 45) - units) * 45
			end)
		end)
		method("Camera", "TiltUnits", function(cam, units)
			turn(cam, function(pitch, yaw)
				return math.clamp((math.round(pitch / 10) + units) * 10, -81, 81), yaw
			end)
			return true
		end)
		-- Neither has worked since Roblox moved its camera to scripts.
		for _, name in { "GetPanSpeed", "GetTiltSpeed" } do
			method("Camera", name, function()
				return 0
			end)
		end
		-- The mode only matters to the touch controls Roblox removed.
		method("Camera", "SetCameraPanMode", function() end)
		-- How far the near plane must move toward the Focus to clear every solid part
		-- between them, along the view through its center and corners.
		method("Camera", "GetLargestCutoffDistance", function(cam, ignore)
			local world = cam:FindFirstAncestorOfClass("Workspace")
			if not world then
				return 0
			end
			local cf, near = cam.CFrame, -cam.NearPlaneZ
			local toFocus = cam.Focus.Position - cf.Position
			local reach = toFocus.Magnitude - near
			if reach <= 0 then
				return 0
			end
			local height = near * math.tan(math.rad(cam.FieldOfView) / 2)
			local view = cam.ViewportSize
			local width = height * (if view.Y > 0 then view.X / view.Y else 1)
			local params = env.RaycastParams.new()
			params.IgnoreWater, params.RespectCanCollide = true, true
			local largest = 0
			for _, corner in { { 0, 0 }, { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } } do
				local offset = cf.RightVector * corner[1] * width + cf.UpVector * corner[2] * height
				local skip = table.clone(ignore)
				-- From the Focus out, the first part met is the last to clear.
				while true do
					params.FilterDescendantsInstances = skip
					local hit = world:Raycast(cam.Focus.Position + offset, -toFocus.Unit * reach, params)
					if not hit then
						break
					elseif hit.Instance:IsA("Terrain") or hit.Instance.Transparency <= 0.95 then
						largest = math.max(largest, reach - hit.Distance)
						break
					end
					table.insert(skip, hit.Instance)
				end
			end
			return largest
		end)
	end

	---- Analytics
	-- The PlayFab and early analytics events, recorded in headless.analytics with the
	-- player, when there is one, apart from the arguments.
	for name, player in {
		FireCustomEvent = true,
		FireEvent = false,
		FireInGameEconomyEvent = true,
		FireLogEvent = true,
		FirePlayerProgressionEvent = true,
	} do
		method("AnalyticsService", name, function(_, ...)
			local args = table.pack(...)
			local id
			if player then
				local first = args[1]
				id = if typeof(first) == "Instance" and first:IsA("Player") then first.UserId else nil
				args = table.pack(select(2, ...))
			end
			table.insert(headless.analytics, { method = name, userId = id, args = args })
		end)
	end
	---- Terrain cells
	-- The voxel terrain's stand-ins for the block terrain it replaced, as measured in
	-- Studio. Setting a cell keeps its block's share of the volume but not its
	-- orientation, and reading one gives the block nearest the cell's occupancy.
	do
		local M, C, B = Enum.Material, Enum.CellMaterial, Enum.CellBlock
		local MATERIALS = {
			[C.Empty] = M.Air,
			[C.Grass] = M.Grass,
			[C.Sand] = M.Sand,
			[C.Brick] = M.Brick,
			[C.Granite] = M.Slate,
			[C.Asphalt] = M.Asphalt,
			[C.Iron] = M.Concrete,
			[C.Aluminum] = M.Concrete,
			[C.Gold] = M.Concrete,
			[C.WoodPlank] = M.WoodPlanks,
			[C.WoodLog] = M.WoodPlanks,
			[C.Gravel] = M.Asphalt,
			[C.CinderBlock] = M.Concrete,
			[C.MossyStone] = M.Pavement,
			[C.Cement] = M.Concrete,
			[C.RedPlastic] = M.Sandstone,
			[C.BluePlastic] = M.Ice,
			[C.Water] = M.Water,
		}
		-- Every other solid reads as Grass.
		local CELLS = {
			[M.Air] = C.Empty,
			[M.Sand] = C.Sand,
			[M.Brick] = C.Brick,
			[M.Slate] = C.Granite,
			[M.Asphalt] = C.Asphalt,
			[M.Concrete] = C.Cement,
			[M.WoodPlanks] = C.WoodPlank,
			[M.Pavement] = C.MossyStone,
			[M.Sandstone] = C.RedPlastic,
			[M.Ice] = C.BluePlastic,
			[M.Water] = C.Water,
		}
		local SHARES = {
			[B.Solid] = 1,
			[B.VerticalWedge] = 0.5,
			[B.CornerWedge] = 86 / 256,
			[B.InverseCornerWedge] = 171 / 256,
			[B.HorizontalWedge] = 0.5,
		}
		local function region(lo, hi)
			return Region3.new(lo * 4, (hi + Vector3.one) * 4)
		end
		local function read(t, x, y, z)
			local at = Vector3.new(x, y, z)
			local materials, shares = t:ReadVoxels(region(at, at), 4)
			return materials[1][1][1], shares[1][1][1]
		end
		local function fill(t, lo, hi, material, share)
			local n = hi - lo + Vector3.one
			if n.X < 1 or n.Y < 1 or n.Z < 1 then
				return
			end
			local materials, shares = {}, {}
			for i = 1, n.X do
				materials[i], shares[i] = {}, {}
				for j = 1, n.Y do
					materials[i][j], shares[i][j] = table.create(n.Z, material), table.create(n.Z, share)
				end
			end
			t:WriteVoxels(region(lo, hi), 4, materials, shares)
		end
		local function cells(t, lo, hi, material, block)
			local kind = MATERIALS[material]
			fill(t, lo, hi, kind, if kind == M.Air then 0 elseif kind == M.Water then 1 else SHARES[block])
		end
		local function wide(v)
			return Vector3.new(v.X, v.Y, v.Z)
		end
		method("Terrain", "SetCell", function(t, x, y, z, material, block)
			local at = Vector3.new(x, y, z)
			cells(t, at, at, material, block)
		end)
		method("Terrain", "SetCells", function(t, area, material, block)
			cells(t, wide(area.Min), wide(area.Max), material, block)
		end)
		method("Terrain", "SetWaterCell", function(t, x, y, z)
			local at = Vector3.new(x, y, z)
			fill(t, at, at, M.Water, 1)
		end)
		method("Terrain", "GetCell", function(t, x, y, z)
			local material, share = read(t, x, y, z)
			local block = B.Solid
			if material ~= M.Air and material ~= M.Water then
				if share < 1 / 6 then
					material = M.Air
				elseif share < 1 / 3 then
					block = B.CornerWedge
				elseif share <= 0.5 then
					block = B.VerticalWedge
				elseif share < 5 / 6 then
					block = B.InverseCornerWedge
				end
			end
			return CELLS[material] or C.Grass, block, Enum.CellOrientation.NegZ
		end)
		method("Terrain", "GetWaterCell", function(t, x, y, z)
			return read(t, x, y, z) == M.Water, Enum.WaterForce.None, Enum.WaterDirection.NegX
		end)
		-- Voxels have no wedges to fit.
		method("Terrain", "AutowedgeCell", function()
			return false
		end)
		method("Terrain", "AutowedgeCells", function() end)
		for _, class in { "Terrain", "TerrainRegion" } do
			host.derive(class, {
				IsSmooth = {
					function()
						return true
					end,
				},
			})
		end
	end
	-- Preload queues the asset and returns.
	method("ContentProvider", "Preload", function(provider, id)
		env.task.spawn(provider.PreloadAsync, provider, { id })
	end)
	method("Chat", "FilterStringForPlayerAsync", function(chat, text, player)
		return chat:FilterStringAsync(text, player, player)
	end)
	-- GetCollection and its events only ever covered these two classes.
	do
		local COLLECTED = { Configuration = true, CustomEventReceiver = true }
		method("CollectionService", "GetCollection", function(service, class)
			return if COLLECTED[class] and service.Parent then service.Parent:QueryDescendants(class) else {}
		end)
		local watched = {}
		for name, source in { ItemAdded = "DescendantAdded", ItemRemoved = "DescendantRemoving" } do
			property("CollectionService", name, function(service)
				local signal = event(service, name)
				watched[service] = watched[service] or {}
				if not watched[service][name] and service.Parent then
					watched[service][name] = true
					service.Parent[source]:Connect(function(o)
						if COLLECTED[o.ClassName] then
							signal:fire(o)
						end
					end)
				end
				return signal
			end)
		end
	end

	-- Both find the path FindPathAsync does, up to 512 studs.
	for _, name in { "ComputeRawPathAsync", "ComputeSmoothPathAsync" } do
		method("PathfindingService", name, function(service, start, finish, distance)
			if distance > 512 then
				error("MaxDistance is too large", 0)
			end
			return service:FindPathAsync(start, finish)
		end)
	end

	---- The DataModel and services
	-- ItemChanged fires for a change to any property of anything in the DataModel.
	do
		local watched = nil
		property("DataModel", "ItemChanged", function(root)
			if not watched then
				watched = {}
				host.watchChanges(function(o, key)
					local at = if host.isDestroyed(o) then nil else o:FindFirstAncestorOfClass("DataModel")
					if at and watched[at] then
						event(at, "ItemChanged"):fire(o, key)
					end
				end)
			end
			watched[root] = true
			return event(root, "ItemChanged")
		end)
	end
	-- OnClose runs with the BindToClose callbacks. It can only be assigned.
	do
		local callback = nil
		property("DataModel", "OnClose", function()
			error("OnClose is a callback member of DataModel; you can only set the callback value, get is not available", 0)
		end)
		host.setter("DataModel", "OnClose", function(root, fn)
			if root ~= game then
				return
			elseif callback == nil then
				root:BindToClose(function()
					if callback then
						callback()
					end
				end)
			end
			callback = fn or false
		end)
	end
	for class, list in {
		DataModel = { GetMessage = "", GetRemoteBuildMode = false, IsGearTypeAllowed = false },
		BadgeService = { IsLegal = true },
	} do
		for name, value in list do
			method(class, name, function()
				return value
			end)
		end
	end
	method("BadgeService", "IsDisabled", function(service, id)
		if not (headless.badges or {})[id] then
			error("Failed to retrieve badge information.", 2)
		end
		return not service:GetBadgeInfoAsync(id).IsEnabled
	end)
	method("BasePart", "GetRenderCFrame", function(p)
		return p.CFrame
	end)
	method("Path", "GetPointCoordinates", function(path)
		local points = {}
		for i, waypoint in path:GetWaypoints() do
			points[i] = waypoint.Position
		end
		return points
	end)
	method("SocialService", "PromptLinkSharing", function(service, ...)
		return service:PromptLinkSharingAsync(...)
	end)
	method("InsertService", "Insert", function(service, o)
		if o == nil then
			error("instance must be non-nil", 0)
		end
		o.Parent = service.Parent:GetService("Workspace")
	end)
	-- Sets are gone from Roblox, and every request for one fails.
	for _, name in { "GetBaseCategories", "GetBaseSets", "GetCollection", "GetUserCategories", "GetUserSets" } do
		method("InsertService", name, function()
			error("LuaWebService error", 0)
		end)
	end
	-- Nothing is left behind these, in Studio either.
	for class, names in {
		AdService = { "ShowVideoAd" },
		InsertService = { "ApproveAssetId", "ApproveAssetVersionId" },
		Teams = { "RebalanceTeams" },
		UIGridStyleLayout = { "SetCustomSortFunction" },
	} do
		for _, name in names do
			method(class, name, function() end)
		end
	end
	for class, name in { AdService = "VideoAdClosed", BasePart = "OutfitChanged", DataModel = "AllowedGearTypeChanged" } do
		property(class, name, function(o)
			return event(o, name)
		end)
	end

	---- Models and attachments
	method("Model", "move", function(model, position)
		model:MoveTo(position)
	end)
	method("Model", "GetModelCFrame", function(model)
		return (model:GetBoundingBox())
	end)
	-- Both do nothing in Studio.
	for _, name in { "SetIdentityOrientation", "ResetOrientationToIdentity" } do
		method("Model", name, function() end)
	end
	for _, axis in { "Axis", "SecondaryAxis" } do
		method("Attachment", "Get" .. axis, function(o)
			return o[axis]
		end)
		method("Attachment", "Set" .. axis, function(o, value)
			o[axis] = value
		end)
	end

	---- Localization tables, by key alone
	do
		local function entry(list, key)
			for i, e in list do
				if e.Key == key then
					return e, i
				end
			end
			return nil
		end
		method("LocalizationTable", "SetEntry", function(t, key, locale, text)
			local list = t:GetEntries()
			local e = entry(list, key)
			if not e then
				e = { Key = key, Source = "", Context = "", Example = "", Values = {} }
				table.insert(list, e)
				-- A new entry's first text is its source, in the table's own language.
				e.Source = if string.lower(locale) == t.SourceLocaleId then text else ""
			end
			locale = string.lower(locale)
			e.Values[locale] = text
			t:SetEntries(list)
		end)
		method("LocalizationTable", "GetString", function(t, locale, key)
			local e = entry(t:GetEntries(), key)
			if not e then
				error(`LocalizationTable does not contain key "{key}"`, 0)
			end
			local text = e.Values[string.lower(locale)]
			if not text then
				error(`LocalizationTable entry with key "{key}" does not contain locale "{locale}"`, 0)
			end
			return text
		end)
		method("LocalizationTable", "RemoveKey", function(t, key)
			local list = t:GetEntries()
			local _, i = entry(list, key)
			if i then
				table.remove(list, i)
				t:SetEntries(list)
			end
		end)
		-- Contents are a JSON array with a key and values for each entry, and its
		-- source, context and example when it has them. Studio writes an example as
		-- "examples", though it reads "example".
		method("LocalizationTable", "GetContents", function(t)
			local out = {}
			for i, e in t:GetEntries() do
				local fields = {}
				for _, field in { { "key", e.Key }, { "context", e.Context }, { "examples", e.Example }, { "source", e.Source } } do
					if field[2] ~= "" then
						table.insert(fields, `"{field[1]}":{host.toJSON(field[2])}`)
					end
				end
				local locales, values = {}, {}
				for locale in e.Values do
					table.insert(locales, locale)
				end
				table.sort(locales)
				for n, locale in locales do
					values[n] = `{host.toJSON(locale)}:{host.toJSON(e.Values[locale])}`
				end
				table.insert(fields, `"values":\{{table.concat(values, ",")}}`)
				out[i] = `\{{table.concat(fields, ",")}}`
			end
			return `[{table.concat(out, ",")}]`
		end)
		method("LocalizationTable", "SetContents", function(t, contents)
			local ok, list = pcall(host.fromJSON, contents)
			if not ok then
				-- A whole value with more behind it is told apart from a broken one.
				local why = "Invalid value."
				if not string.find(contents, "%S") then
					why = "The document is empty."
				else
					for i in string.gmatch(contents, "()%s") do
						if pcall(host.fromJSON, string.sub(contents, 1, i)) then
							why = "The document root must not be followed by other values."
						end
					end
					if string.find(contents, "^%s*-?%d+[,%s]") then
						why = "The document root must not be followed by other values."
					end
				end
				error(`JSON parse error: {why}`, 0)
			elseif type(list) ~= "table" or not string.find(contents, "^%s*%[") then
				error("Root is not an array", 0)
			end
			for _, e in list do
				if type(e) ~= "table" then
					error("Entry is not an object", 0)
				elseif e.values == nil then
					error('Entry does not have "values"', 0)
				elseif type(e.values) ~= "table" or #e.values > 0 then
					error('Entry "values" is not an object', 0)
				end
				for _, value in e.values do
					if type(value) ~= "string" then
						error("Entry values value is not a string", 0)
					end
				end
				if (e.key or "") == "" and (e.source or "") == "" then
					error("Cannot create entry with empty source text and no key.", 0)
				end
			end
			local entries = {}
			for i, e in list do
				entries[i] = {
					Key = e.key or "",
					Source = e.source or "",
					Context = e.context or "",
					Example = e.example or "",
					Values = e.values,
				}
			end
			t:SetEntries(entries)
		end)
	end

	---- Old properties
	-- A value of another type than kind is refused, and comes back converted if it can be.
	local function alias(class, old, read, write, kind)
		host.derive(class, {
			[old] = {
				read,
				write and function(o, v)
					if kind and typeof(v) ~= kind then
						error(`Unable to assign property {old}. {kind} expected, got {typeof(v)}`, 0)
					end
					write(o, v)
					return true
				end,
			},
		})
	end
	local function renamed(class, old, current)
		alias(class, old, function(o)
			return o[current]
		end, function(o, v)
			o[current] = v
		end)
	end
	renamed("Sound", "Pitch", "PlaybackSpeed")
	renamed("Sound", "MaxDistance", "RollOffMaxDistance")
	renamed("Sound", "MinDistance", "RollOffMinDistance")
	renamed("Sound", "EmitterSize", "RollOffMinDistance")
	renamed("TorsionSpringConstraint", "LimitEnabled", "LimitsEnabled")
	-- FontSize is the TextSize in steps, rounded up to the next one.
	local SIZES = { 8, 9, 10, 11, 12, 14, 18, 24, 28, 32, 36, 48, 60, 96 }
	for _, class in { "TextLabel", "TextButton", "TextBox" } do
		renamed(class, "TextWrap", "TextWrapped")
		alias(class, "FontSize", function(o)
			for _, size in SIZES do
				if o.TextSize <= size then
					return Enum.FontSize["Size" .. size]
				end
			end
			return Enum.FontSize.Size96
		end, function(o, v)
			o.TextSize = tonumber(string.match(v.Name, "%d+")) :: number
		end, "EnumItem")
	end
	renamed("LocalizationTable", "DevelopmentLanguage", "SourceLocaleId")
	renamed("GuiObject", "Localize", "AutoLocalize")
	renamed("LayerCollector", "Localize", "AutoLocalize")
	renamed("AudioPlayer", "AssetId", "Asset")
	alias("Players", "NumPlayers", function(players)
		return #players:GetPlayers()
	end)
	local modal = {}
	alias("UserInputService", "ModalEnabled", function(input)
		return modal[input] == true
	end, function(input, on)
		modal[input] = on
	end, "boolean")
	alias("Workspace", "FilteringEnabled", function()
		return true
	end)
	-- Transparency reads the background's and sets the text's with it.
	alias("GuiObject", "Transparency", function(o)
		return o.BackgroundTransparency
	end, function(o, v)
		if o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox") then
			o.TextTransparency = v
		end
		o.BackgroundTransparency = v
	end)
	for class, names in {
		GuiBase3d = { Color = "Color3" },
		SelectionBox = { SurfaceColor = "SurfaceColor3" },
		SelectionSphere = { SurfaceColor = "SurfaceColor3" },
	} do
		for old, current in names do
			alias(class, old, function(o)
				return host.brickColor(o[current])
			end, function(o, v)
				o[current] = v.Color
			end, "BrickColor")
		end
	end
	alias("ParticleEmitter", "VelocitySpread", function(o)
		return o.SpreadAngle.X
	end, function(o, v)
		o.SpreadAngle = Vector2.new(v, v)
	end, "number")
	-- Rotation turns about X, then Y, then Z, where Orientation goes by Y, X and Z.
	alias("Attachment", "Rotation", function(o)
		local x, y, z = o.CFrame:ToEulerAnglesXYZ()
		return Vector3.new(math.deg(x), math.deg(y), math.deg(z))
	end, function(o, v)
		o.CFrame = CFrame.new(o.Position) * CFrame.fromEulerAnglesXYZ(math.rad(v.X), math.rad(v.Y), math.rad(v.Z))
	end, "Vector3")
	for _, class in { "TextLabel", "TextButton", "TextBox" } do
		alias(class, "TextColor", function(o)
			return host.brickColor(o.TextColor3)
		end, function(o, v)
			o.TextColor3 = v.Color
		end, "BrickColor")
	end
	-- These keep what is written and do nothing else. A client reads what the server wrote.
	for class, list in {
		Decal = { Shiny = 20, Specular = 0 },
		Lighting = { ShadowColor = Color3.new(0.7, 0.7, 0.72) },
		Team = { AutoColorCharacters = true, Score = 0 },
		TeleportService = { CustomizedTeleportUI = false },
	} do
		for name, default in list do
			local written = {}
			alias(class, name, function(o)
				local v = written[o]
				if v == nil and host.original then
					v = written[host.original(o) or o]
				end
				return if v == nil then default else v
			end, function(o, v)
				written[o] = if name == "Score" then math.round(v) else v
			end, typeof(default))
		end
	end
	-- These read the same whatever is written.
	for class, list in {
		PathfindingService = { EmptyCutoff = 0 },
		Pose = { MaskWeight = 0 },
		Workspace = { InterpolationThrottling = Enum.InterpolationThrottlingMode.Default },
	} do
		for name, value in list do
			alias(class, name, function()
				return value
			end, function() end)
		end
	end
	for _, name in { "IsModalDialog", "IsWindows" } do
		alias("GuiService", name, function()
			return false
		end)
	end
	alias("DataModel", "GearGenreSetting", function()
		return Enum.GearGenreSetting.AllGenres
	end)
	alias("DataModel", "VIPServerId", function(root)
		return root.PrivateServerId
	end)
	alias("DataModel", "VIPServerOwnerId", function(root)
		return root.PrivateServerOwnerId
	end)
	alias("UserInputService", "UserHeadCFrame", function(input)
		return input:GetUserCFrame(Enum.UserCFrame.Head)
	end)
	property("UserInputService", "UserCFrameChanged", function(input)
		return input.Parent:GetService("VRService").UserCFrameChanged
	end)
	-- Friction and Elasticity no longer do anything; they keep what is written.
	for name, default in { Elasticity = 0.5, Friction = Vector3.new(0.3, 0, 0).X } do
		local written = {}
		alias("BasePart", name, function(o)
			return written[o] or default
		end, function(o, v)
			written[o] = Vector3.new(v, 0, 0).X
		end, "number")
	end
	alias("BasePart", "SpecificGravity", function(o)
		return PhysicalProperties.new(o.Material).Density
	end)

	---- Controllers
	-- A bound button is pressed while its key is held on the controller's client: the
	-- items of Enum.Button have their keys' KeyCode values.
	do
		local bound, held = {}, {}
		local function binding(controller)
			bound[controller] = bound[controller] or {}
			return bound[controller]
		end
		property("Controller", "ButtonChanged", function(o)
			return event(o, "ButtonChanged")
		end)
		method("Controller", "BindButton", function(controller, button, caption)
			binding(controller)[button.Value] = caption
		end)
		method("Controller", "UnbindButton", function(controller, button)
			binding(controller)[button.Value] = nil
		end)
		method("Controller", "GetButton", function(controller, button)
			if not binding(controller)[button.Value] then
				error("Button has not been bound. Call BindButton first.", 0)
			end
			local world = controller:FindFirstAncestorOfClass("DataModel")
			return world ~= nil and held[world] ~= nil and held[world][button.Value] == true
		end)
		-- A key changed on a client.
		local boards = host.controllerKey
		function host.controllerKey(world, key, down)
			boards(world, key, down)
			held[world] = held[world] or {}
			if (held[world][key.Value] == true) == down then
				return
			end
			held[world][key.Value] = down
			for controller, buttons in table.clone(bound) do
				if buttons[key.Value] and controller:FindFirstAncestorOfClass("DataModel") == world then
					event(controller, "ButtonChanged"):fire(Enum.Button:FromValue(key.Value))
				end
			end
		end
	end

	-- Velocity is a part's own at its center, which a spin about the assembly's center
	-- of mass adds to, and RotVelocity the assembly's. Turning keeps the first. In the
	-- world a new velocity reports what it changes.
	do
		local function spinOf(p)
			local spin = p.AssemblyAngularVelocity
			local arm = if host.worldRootOf(p) then p.Position - p.AssemblyCenterOfMass else Vector3.zero
			return spin:Cross(arm)
		end
		local function velocity(p)
			return p.AssemblyLinearVelocity + spinOf(p)
		end
		-- What the assembly's velocities report is left out when one of these sets them.
		local quiet = false
		local function set(p, key, value)
			quiet = true
			local ok, err = pcall(function()
				p[key] = value
			end)
			quiet = false
			if not ok then
				error(err, 0)
			end
		end
		local function push(p, v)
			set(p, "AssemblyLinearVelocity", v - spinOf(p))
		end
		host.derive("BasePart", {
			Velocity = { velocity, push },
			RotVelocity = {
				function(p)
					return p.AssemblyAngularVelocity
				end,
				function(p, w)
					local v = velocity(p)
					set(p, "AssemblyAngularVelocity", w)
					push(p, v)
				end,
			},
		})
		for key, names in {
			AssemblyLinearVelocity = { "AssemblyLinearVelocity", "Velocity" },
			AssemblyAngularVelocity = { "AssemblyAngularVelocity", "Velocity", "RotVelocity" },
		} do
			host.beforeReport[key] = function(p)
				return if not quiet and host.worldRootOf(p) then names else {}
			end
		end
		for _, key in { "Velocity", "RotVelocity", "AssemblyLinearVelocity" } do
			host.keptKeys[key] = "BasePart"
		end
	end

	---- Studio's old part dragger
	-- It keeps track of a drag and refuses calls out of order, but moves nothing in a
	-- running place, as in Studio. faults.luau keeps it out of the tree.
	do
		local dragging = {}
		method("Dragger", "MouseDown", function(d, part, _, parts)
			if dragging[d] then
				error("Call to LuaDragger::mouseDown when already dragging", 0)
			elseif not table.find(parts, part) then
				error("Mouse part needs to be in the list of drag parts when you call Dragger::MouseDown", 0)
			end
			dragging[d] = true
		end)
		method("Dragger", "MouseMove", function(d)
			if not dragging[d] then
				error("Call to LuaDragger::mouseMove without mouseDown", 0)
			end
		end)
		method("Dragger", "MouseUp", function(d)
			if not dragging[d] then
				error("Call to LuaDragger::mouseUp without mouseDown", 0)
			end
			dragging[d] = nil
		end)
		method("Dragger", "AxisRotate", function() end)
	end
	-- An impulse for each unit of mass of the assembly, so a rider's counts too.
	method("SkateboardPlatform", "ApplySpecificImpulse", function(board, j)
		board:ApplyImpulse(j * board.AssemblyMass)
	end)
end
