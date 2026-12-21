-- AvatarCreationService. GetValidationRules returns the UGC validation rules
-- Studio returned on 2026-12-21: Roblox's reference gives their shape but not
-- their values. Each call returns a fresh table. Creation tokens, prompt answers
-- and moderation come from headless.avatarCreation, and headless.avatarCreationLog
-- records each prompt.
return function(host, env, signal)
	local V, UV = Vector3.new, Vector2.new
	local A = Enum.AssetType
	local headless, task = env.headless, env.task

	-- Accessory attachments, by asset type: each attachment's name, offset and size,
	-- and whether rigid accessories are allowed.
	local ACCESSORIES = {
		BackAccessory = { true, { "BodyBackAttachment", V(0, 0, 0.75), V(10, 7, 4.5) } },
		DressSkirtAccessory = { false, { "WaistCenterAttachment", V(), V(8, 8, 8) } },
		EyebrowAccessory = {
			false,
			{ "FaceFrontAttachment", V(), V(1.5, 0.5, 0.5) },
			{ "FaceCenterAttachment", V(), V(1.5, 0.5, 0.5) },
		},
		EyelashAccessory = {
			false,
			{ "FaceFrontAttachment", V(), V(1.5, 0.5, 0.5) },
			{ "FaceCenterAttachment", V(), V(1.5, 0.5, 0.5) },
		},
		FaceAccessory = {
			true,
			{ "FaceFrontAttachment", V(), V(3, 2, 2) },
			{ "FaceCenterAttachment", V(), V(3, 2, 2) },
		},
		FrontAccessory = { true, { "BodyFrontAttachment", V(), V(3, 3, 3) } },
		HairAccessory = { true, { "HairAttachment", V(0, -0.5, 0.25), V(3, 5, 3.5) } },
		Hat = { true, { "HatAttachment", V(), V(3, 4, 3) } },
		JacketAccessory = { false, { "BodyFrontAttachment", V(), V(8, 8, 8) } },
		LeftShoeAccessory = { false, { "LeftFootAttachment", V(), V(8, 8, 8) } },
		NeckAccessory = { true, { "NeckAttachment", V(), V(3, 3, 2) } },
		PantsAccessory = { false, { "WaistCenterAttachment", V(), V(8, 8, 8) } },
		RightShoeAccessory = { false, { "RightFootAttachment", V(), V(8, 8, 8) } },
		ShirtAccessory = { false, { "BodyFrontAttachment", V(), V(8, 8, 8) } },
		ShortsAccessory = { false, { "WaistCenterAttachment", V(), V(8, 8, 8) } },
		ShoulderAccessory = {
			true,
			{ "NeckAttachment", V(), V(7, 3, 3) },
			{ "LeftCollarAttachment", V(), V(3, 3, 3) },
			{ "RightCollarAttachment", V(), V(3, 3, 3) },
			{ "LeftShoulderAttachment", V(), V(3, 3, 3) },
			{ "RightShoulderAttachment", V(), V(3, 3, 3) },
		},
		SweaterAccessory = { false, { "BodyFrontAttachment", V(), V(8, 8, 8) } },
		TShirtAccessory = { false, { "BodyFrontAttachment", V(), V(8, 8, 8) } },
		WaistAccessory = {
			true,
			{ "WaistBackAttachment", V(0, -0.25, 0), V(4, 3.5, 7) },
			{ "WaistFrontAttachment", V(0, -0.25, 0), V(4, 3.5, 7) },
			{ "WaistCenterAttachment", V(0, -0.25, 0), V(4, 3.5, 7) },
		},
	}

	-- Where a body part's attachments may sit, in the part's space: anywhere within
	-- 1.59 studs of its center (a float just under 1.59, as in Studio), or only on one
	-- side of a 0.09-stud margin.
	local B, M = 1.58999991, 0.09
	local SIDES = {
		all = { V(-B, -B, -B), V(B, B, B) },
		top = { V(-B, M, -B), V(B, B, B) },
		bottom = { V(-B, -B, -B), V(B, -M, B) },
		front = { V(-B, -B, -B), V(B, B, -M) },
		back = { V(-B, -B, M), V(B, B, B) },
		left = { V(-B, -B, -B), V(-M, B, B) },
		right = { V(M, -B, -B), V(B, B, B) },
		neck = { V(-B, M, -B), V(B, 1.59, B) },
	}
	local function limb(side, kind)
		local upper, lower, hand = `{side}Upper{kind}`, `{side}Lower{kind}`, `{side}{if kind == "Arm" then "Hand" else "Foot"}`
		if kind == "Arm" then
			return {
				[hand] = { [`{side}GripAttachment`] = "all", [`{side}WristRigAttachment`] = "top" },
				[lower] = { [`{side}ElbowRigAttachment`] = "top", [`{side}WristRigAttachment`] = "bottom" },
				[upper] = {
					[`{side}ElbowRigAttachment`] = "bottom",
					[`{side}ShoulderAttachment`] = "top",
					[`{side}ShoulderRigAttachment`] = "top",
				},
			}
		end
		return {
			[hand] = { [`{side}AnkleRigAttachment`] = "top", [`{side}FootAttachment`] = "all" },
			[lower] = { [`{side}AnkleRigAttachment`] = "bottom", [`{side}KneeRigAttachment`] = "top" },
			[upper] = { [`{side}HipRigAttachment`] = "top", [`{side}KneeRigAttachment`] = "bottom" },
		}
	end
	local LIMB_MIN, LIMB_MAX = V(0.149999991, 0.5, 0.149999991), V(2, 4.5, 2)
	local BODY_PARTS = {
		DynamicHead = {
			V(0.5, 0.5, 0.5),
			V(3, 3, 3),
			{
				Head = {
					FaceCenterAttachment = "all",
					FaceFrontAttachment = "front",
					HairAttachment = "top",
					HatAttachment = "top",
					NeckRigAttachment = "bottom",
				},
			},
		},
		LeftArm = { LIMB_MIN, LIMB_MAX, limb("Left", "Arm") },
		LeftLeg = { LIMB_MIN, LIMB_MAX, limb("Left", "Leg") },
		RightArm = { LIMB_MIN, LIMB_MAX, limb("Right", "Arm") },
		RightLeg = { LIMB_MIN, LIMB_MAX, limb("Right", "Leg") },
		Torso = {
			V(0.399999976, 0.649999976, 0.399999976),
			V(4, 4, 4),
			{
				LowerTorso = {
					LeftHipRigAttachment = "left",
					RightHipRigAttachment = "right",
					RootRigAttachment = "all",
					WaistBackAttachment = "back",
					WaistCenterAttachment = "all",
					WaistFrontAttachment = "front",
					WaistRigAttachment = "top",
				},
				UpperTorso = {
					BodyBackAttachment = "back",
					BodyFrontAttachment = "front",
					LeftCollarAttachment = "left",
					LeftShoulderRigAttachment = "left",
					NeckAttachment = "neck",
					NeckRigAttachment = "top",
					RightCollarAttachment = "right",
					RightShoulderRigAttachment = "right",
					WaistRigAttachment = "bottom",
				},
			},
		},
	}
	-- Texture limits: 2048 for every map, 1024 for makeup.
	local TEXTURED = {
		"BackAccessory",
		"DressSkirtAccessory",
		"DynamicHead",
		"EyeMakeup",
		"EyebrowAccessory",
		"EyelashAccessory",
		"FaceAccessory",
		"FaceMakeup",
		"FrontAccessory",
		"HairAccessory",
		"Hat",
		"JacketAccessory",
		"LeftArm",
		"LeftLeg",
		"LeftShoeAccessory",
		"LipMakeup",
		"NeckAccessory",
		"PantsAccessory",
		"RightArm",
		"RightLeg",
		"RightShoeAccessory",
		"ShirtAccessory",
		"ShortsAccessory",
		"ShoulderAccessory",
		"SweaterAccessory",
		"TShirtAccessory",
		"Torso",
		"WaistAccessory",
	}
	local MAKEUP = { EyeMakeup = true, FaceMakeup = true, LipMakeup = true }

	local function bounds(min, max)
		return {
			Classic = { MinSize = min, MaxSize = max },
			ProportionsNormal = { MinSize = min, MaxSize = max },
			ProportionsSlender = { MinSize = min, MaxSize = max },
		}
	end
	local function uv(min, max)
		return { MinBound = min, MaxBound = max }
	end
	local function rules()
		local accessories = {}
		for name, entry in ACCESSORIES do
			local list = {}
			for i = 2, #entry do
				local a = entry[i]
				table.insert(list, { Name = a[1], Offset = a[2], Size = a[3] })
			end
			accessories[A[name]] = { Attachments = list, RigidAllowed = entry[1] }
		end
		local bodyParts = {}
		for name, entry in BODY_PARTS do
			local subParts = {}
			for part, attachments in entry[3] do
				subParts[part] = {}
				for attachment, side in attachments do
					local box = SIDES[side]
					subParts[part][attachment] = { LowerBound = box[1], UpperBound = box[2] }
				end
			end
			bodyParts[A[name]] = { Bounds = bounds(entry[1], entry[2]), SubParts = subParts }
		end
		local textures = {}
		for _, name in TEXTURED do
			local size = if MAKEUP[name] then 1024 else 2048
			textures[A[name]] = { ColorMapSize = size, MetalnessMapSize = size, NormalMapSize = size, RoughnessMapSize = size }
		end
		return {
			AccessoryRules = accessories,
			BodyPartRules = bodyParts,
			FullBodyRules = { Bounds = bounds(V(1, 4, 0.5), V(8, 10, 4)) },
			MakeupRules = {
				ExcludeUVBounds = {
					[A.FaceMakeup] = {
						LeftEye = uv(UV(3.39162993, 0.579589963), UV(3.45409989, 0.601539969)),
						Lips = uv(UV(3.46288991, 0.407249987), UV(3.53710985, 0.438449979)),
						RightEye = uv(UV(3.54443002, 0.579569995), UV(3.60837984, 0.601539969)),
					},
				},
				IncludeUVBounds = {
					[A.EyeMakeup] = uv(UV(3.35882807, 0.499844015), UV(3.64116001, 0.653667986)),
					[A.LipMakeup] = uv(UV(3.42617607, 0.379465014), UV(3.57382393, 0.474703014)),
				},
				ReferenceCageMeshId = 0,
				WrapTextureTransferUVBounds = uv(UV(3.23828006, 0.190429002), UV(3.75976992, 0.867187977)),
			},
			MeshRules = {
				AccessoryMaxTriangles = 4000,
				BodyPartMaxTriangles = {
					[A.DynamicHead] = 4000,
					[A.LeftArm] = 1248,
					[A.LeftLeg] = 1248,
					[A.RightArm] = 1248,
					[A.RightLeg] = 1248,
					[A.Torso] = 1750,
				},
				CageMeshMaxDistanceFromRenderMesh = 1,
				MeshPartBoundsMax = 4,
				MeshPartBoundsMin = 0.05,
				MeshVertColor = Color3.new(1, 1, 1),
			},
			TextureRules = { AssetTextureLimits = textures, MaxTextureSize = 1024 },
		}
	end
	host.method("AvatarCreationService", "GetValidationRules", function()
		return rules()
	end)

	-- Creation tokens are headless.avatarCreation.tokens[tokenId], each with the
	-- details GetBatchTokenDetailsAsync returns and its AvatarAssetType (nil for an
	-- avatar token). A prompt shows on the next frame and the player's answer is
	-- headless.avatarCreation.answer, a result enum item or a function of the player,
	-- the method's name and its arguments, Success by default. Created assets, bundles
	-- and outfits get new IDs, and after headless.avatarCreation.moderationDelay
	-- seconds (1 by default) the player's client fires the moderation events with
	-- headless.avatarCreation.moderation, ReviewedApproved by default.
	headless.avatarCreation = headless.avatarCreation or {}
	headless.avatarCreationLog = {}
	local function fixture()
		return headless.avatarCreation or {}
	end
	local function shown(v)
		return if type(v) == "number" then "double" else typeof(v)
	end
	for _, name in { "AvatarAssetModerationCompleted", "AvatarModerationCompleted", "AvatarOutfitModerationCompleted" } do
		host.property("AvatarCreationService", name, function(o)
			return host.event(o, name)
		end)
	end
	local ids = 0
	local function newId()
		ids += 1
		return tostring(ids)
	end
	-- The calling side's player for a prompt: any player on the server, only the
	-- LocalPlayer on a client. Returns the server's Player.
	local function target(svc, player, name)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			error(`Unable to cast {shown(player)} to Player`, 3)
		end
		local root = svc:FindFirstAncestorOfClass("DataModel")
		if root and root ~= game then
			if player ~= root:GetService("Players").LocalPlayer then
				error(`{name} can only prompt the LocalPlayer on a client`, 3)
			end
			return host.original(player) or player
		end
		return player
	end
	local function token(id, kind)
		if type(id) ~= "string" then
			error(`Unable to cast {shown(id)} to string`, 3)
		end
		local t = (fixture().tokens or {})[id]
		return t ~= nil and t.AvatarAssetType == kind, t
	end
	local function answer(player, name, ...)
		local v = fixture().answer
		if type(v) == "function" then
			v = v(player, name, ...)
		end
		return v
	end
	-- After a success, the player's client hears about moderation.
	local function moderate(player, assets, outfit, outfitType)
		local status = fixture().moderation or Enum.ModerationStatus.ReviewedApproved
		task.delay(fixture().moderationDelay or 1, function()
			if player.Parent == nil then
				return
			end
			host.onClient(player, function()
				local svc = headless.clientGame(player):GetService("AvatarCreationService")
				for _, id in assets do
					host.event(svc, "AvatarAssetModerationCompleted"):fire(tonumber(id), status)
				end
				if outfit then
					if outfitType == Enum.OutfitType.Avatar then
						host.event(svc, "AvatarModerationCompleted"):fire(tonumber(outfit), status)
					end
					host.event(svc, "AvatarOutfitModerationCompleted"):fire(tonumber(outfit), status, outfitType)
				end
			end)
		end)
	end
	local function hasChild(o, class)
		for _, d in o:GetDescendants() do
			if d:IsA(class) then
				return true
			end
		end
		return false
	end
	local MAKEUP = { FaceMakeup = true, LipMakeup = true, EyeMakeup = true }
	-- A makeup asset is a Decal with exactly one WrapTextureTransfer child; an
	-- accessory is an Accessory, or holds one, with a MeshPart.
	local function validAsset(o, kind)
		if MAKEUP[kind.Name] then
			local transfers = 0
			for _, c in o:GetChildren() do
				if c:IsA("WrapTextureTransfer") then
					transfers += 1
				end
			end
			return o:IsA("Decal") and transfers == 1
		end
		local accessory = if o:IsA("Accessory") then o else o:FindFirstChildOfClass("Accessory")
		return accessory ~= nil and hasChild(accessory, "MeshPart")
	end

	host.method("AvatarCreationService", "GetBatchTokenDetailsAsync", function(_, list)
		if type(list) ~= "table" then
			error(`Unable to cast {shown(list)} to Array`, 2)
		end
		task.wait()
		local out = {}
		for _, id in list do
			local t = (fixture().tokens or {})[id]
			if not t then
				error(`Invalid avatar creation token: {id}`, 2)
			end
			table.insert(out, {
				Name = t.Name or "",
				Description = t.Description or "",
				UniverseId = t.UniverseId or game.GameId,
				CreatorId = t.CreatorId or game.CreatorId,
				CreatorType = t.CreatorType or Enum.CreatorType.User,
				OnSale = t.OnSale ~= false,
				Price = t.Price or 0,
				OffSaleReasons = table.clone(t.OffSaleReasons or {}),
			})
		end
		return out
	end)

	host.method("AvatarCreationService", "PromptCreateAvatarAssetAsync", function(svc, tokenId, player, asset, kind)
		local p = target(svc, player, "PromptCreateAvatarAssetAsync")
		if typeof(asset) ~= "Instance" then
			error(`Unable to cast {shown(asset)} to Instance`, 2)
		elseif not (typeof(kind) == "EnumItem" and kind.EnumType == Enum.AvatarAssetType) then
			error(`Unable to cast {shown(kind)} to AvatarAssetType`, 2)
		end
		local valid = token(tokenId, kind)
		table.insert(headless.avatarCreationLog, { kind = "asset", player = p, token = tokenId, asset = asset, assetType = kind })
		task.wait()
		local R = Enum.PromptCreateAssetResult
		if not valid then
			return R.TokenInvalid, "The creation token is not valid for this asset type"
		elseif not validAsset(asset, kind) then
			return R.UGCValidationFailed, "The asset instance is not valid for its type"
		end
		local result = answer(p, "PromptCreateAvatarAssetAsync", tokenId, asset, kind) or R.Success
		if result ~= R.Success then
			return result, "The asset was not created"
		end
		local id = newId()
		moderate(p, { id })
		return R.Success, id
	end)

	-- A HumanoidDescription for a new avatar holds a BodyPartDescription for each of
	-- the six body parts, whose Instance is a Folder of MeshParts.
	local PARTS = { "Head", "Torso", "LeftArm", "RightArm", "LeftLeg", "RightLeg" }
	local function validAvatar(d)
		local found = {}
		for _, c in d:GetChildren() do
			if c:IsA("BodyPartDescription") and c.Instance and c.Instance:IsA("Folder") and hasChild(c.Instance, "MeshPart") then
				found[c.BodyPart.Name] = true
			end
		end
		for _, name in PARTS do
			if not found[name] then
				return false
			end
		end
		return true
	end
	host.method("AvatarCreationService", "PromptCreateAvatarAsync", function(svc, tokenId, player, description)
		local p = target(svc, player, "PromptCreateAvatarAsync")
		if typeof(description) ~= "Instance" or not description:IsA("HumanoidDescription") then
			error(`Unable to cast {shown(description)} to HumanoidDescription`, 2)
		end
		local valid = token(tokenId, nil)
		table.insert(headless.avatarCreationLog, { kind = "avatar", player = p, token = tokenId, description = description })
		task.wait()
		local R = Enum.PromptCreateAvatarResult
		if not valid then
			return R.TokenInvalid, "The avatar creation token is not valid"
		elseif not validAvatar(description) then
			return R.InvalidHumanoidDescription, "The HumanoidDescription needs a BodyPartDescription for each body part"
		end
		local result = answer(p, "PromptCreateAvatarAsync", tokenId, description) or R.Success
		if result ~= R.Success then
			return result, "The avatar was not created"
		end
		local bundle, outfit = newId(), newId()
		moderate(p, {}, outfit, Enum.OutfitType.Avatar)
		return R.Success, bundle, outfit
	end)

	-- A makeup look of two to six assets, from the server. Each asset's result is
	-- the answer for it (a PromptCreateAssetResult, or a function of the player, the
	-- method's name and the entry), and the look is made when every asset is.
	local LOOK = { FaceMakeup = true, LipMakeup = true, EyeMakeup = true, EyebrowAccessory = true, EyelashAccessory = true }
	host.method("AvatarCreationService", "PromptCreateMakeupAsync", function(svc, player, entries, headColor)
		local root = svc:FindFirstAncestorOfClass("DataModel")
		if root and root ~= game then
			error("PromptCreateMakeupAsync can only be called from the server", 2)
		end
		local p = target(svc, player, "PromptCreateMakeupAsync")
		if type(entries) ~= "table" or #entries < 2 or #entries > 6 then
			error("makeupAssetEntries must hold between two and six entries", 2)
		elseif headColor ~= nil and typeof(headColor) ~= "Color3" then
			error(`Unable to cast {shown(headColor)} to Color3`, 2)
		end
		for i, e in entries do
			local kind = type(e) == "table" and e.AvatarAssetType
			if
				type(e) ~= "table"
				or type(e.TokenId) ~= "string"
				or typeof(e.Instance) ~= "Instance"
				or not (typeof(kind) == "EnumItem" and kind.EnumType == Enum.AvatarAssetType and LOOK[kind.Name])
				or type(e.SortOrder) ~= "number"
			then
				error(`makeupAssetEntries[{i}] needs a TokenId, Instance, makeup AvatarAssetType and SortOrder`, 2)
			end
		end
		table.insert(headless.avatarCreationLog, { kind = "makeup", player = p, entries = entries, headColor = headColor })
		task.wait()
		local O, R = Enum.PromptCreateOutfitResult, Enum.PromptCreateAssetResult
		for _, e in entries do
			if not token(e.TokenId, e.AvatarAssetType) then
				return O.UGCValidationFailed, `The creation token {e.TokenId} is not valid for {e.AvatarAssetType.Name}`, {}
			elseif not validAsset(e.Instance, e.AvatarAssetType) then
				return O.UGCValidationFailed, `The {e.AvatarAssetType.Name} instance is not valid`, {}
			end
		end
		local whole = answer(p, "PromptCreateMakeupAsync", entries)
		if whole == O.PermissionDenied or whole == O.Timeout or whole == O.NoUserInput then
			return whole
		end
		local results, made = {}, {}
		for _, e in entries do
			local r = fixture().assetAnswer
			if type(r) == "function" then
				r = r(p, "PromptCreateMakeupAsync", e)
			end
			if (r or R.Success) == R.Success then
				local id = newId()
				table.insert(made, id)
				table.insert(results, { Result = R.Success, AssetId = id })
			else
				table.insert(results, { Result = R.UploadFailed })
			end
		end
		if #made == 0 then
			return O.CreationFailure, "No makeup asset was created", results
		elseif #made < #entries then
			moderate(p, made)
			return O.PartialSuccess, "A makeup asset failed to upload, so the look was not created", results
		end
		local outfit = newId()
		moderate(p, made, outfit, Enum.OutfitType.Makeup)
		return O.Success, outfit, results
	end)

	-- Avatar generation, on the server: a session, a selfie, 2D previews and the
	-- generated avatar, each taking headless.avatarCreation.generationTime seconds (a
	-- frame by default) and failing with headless.avatarCreation.generationError, a
	-- message or a function of the method's name and its inputs. A session request's
	-- callback gets headless.avatarCreation.session's SessionTime, Allowed2DGenerations
	-- and Allowed3DGenerations (600, 5 and 1 by default, which Roblox does not
	-- document) after its WaitTime (0 by default), unless its connection is
	-- disconnected first. The selfie prompt returns a new FileId, or raises
	-- "Name: description" for headless.avatarCreation.selfieError, one of Roblox's
	-- error names. Each preview and avatar counts against its session's allowance.
	local SELFIE = {
		SelfieConsentDenied = "Selfie consent not accepted",
		QRTooManyRequests = "Failure to generate QR url due to too many requests; please wait and try again later",
		MediaPermissionsDenied = "Permissions not granted for taking photo",
		FeatureUnavailable = "Feature not available for player",
		GenerationInProgress = "Generation already in progress for player",
	}
	local sessions, files, previews, generations = {}, {}, {}, {}
	local function serverOnly(svc, name)
		local root = svc:FindFirstAncestorOfClass("DataModel")
		if root and root ~= game then
			error(`{name} can only be called from the server`, 3)
		end
	end
	local function work(name, inputs, progress)
		if progress ~= nil and type(progress) ~= "function" then
			error(`Unable to cast {shown(progress)} to function`, 3)
		end
		local e = fixture().generationError
		if type(e) == "function" then
			e = e(name, inputs)
		end
		local t = fixture().generationTime
		if t then
			task.wait(t)
		else
			task.wait()
		end
		if type(e) == "string" then
			error(e, 3)
		end
		if progress then
			progress({ Progress = 1 })
		end
	end
	local function params(v, keys)
		if type(v) ~= "table" then
			error(`Unable to cast {shown(v)} to Dictionary`, 3)
		end
		for _, key in keys do
			if type(v[key]) ~= "string" then
				error(`{key} must be a string`, 3)
			end
		end
		return v
	end
	local function session(id, kind)
		local s = sessions[id]
		if not s or s.player.Parent == nil then
			error("Invalid avatar generation session", 3)
		elseif s.used[kind] >= s.info[kind] then
			error(`The session has no {kind} left`, 3)
		end
		return s
	end
	host.method("AvatarCreationService", "RequestAvatarGenerationSessionAsync", function(svc, player, callback)
		serverOnly(svc, "RequestAvatarGenerationSessionAsync")
		target(svc, player, "RequestAvatarGenerationSessionAsync")
		if type(callback) ~= "function" then
			error(`Unable to cast {shown(callback)} to function`, 2)
		end
		task.wait()
		local f = fixture().session or {}
		local ready = signal()
		local connection = ready:Connect(callback)
		local waitTime = f.WaitTime or 0
		task.delay(waitTime, function()
			if not connection.Connected or player.Parent == nil then
				return
			end
			local info = {
				SessionId = newId(),
				SessionTime = f.SessionTime or 600,
				Allowed2DGenerations = f.Allowed2DGenerations or 5,
				Allowed3DGenerations = f.Allowed3DGenerations or 1,
			}
			sessions[info.SessionId] = { player = player, info = info, used = { Allowed2DGenerations = 0, Allowed3DGenerations = 0 } }
			task.delay(info.SessionTime, function()
				sessions[info.SessionId] = nil
			end)
			ready:fire(table.clone(info))
		end)
		return connection, waitTime
	end)
	host.method("AvatarCreationService", "PromptSelectAvatarGenerationImageAsync", function(svc, player)
		serverOnly(svc, "PromptSelectAvatarGenerationImageAsync")
		local p = target(svc, player, "PromptSelectAvatarGenerationImageAsync")
		table.insert(headless.avatarCreationLog, { kind = "selfie", player = p })
		task.wait()
		local failure = fixture().selfieError
		if type(failure) == "function" then
			failure = failure(p)
		end
		if failure then
			error(`{failure}: {SELFIE[failure] or failure}`, 2)
		end
		local id = newId()
		files[id] = p
		return id
	end)
	host.method("AvatarCreationService", "GenerateAvatar2DPreviewAsync", function(svc, args, progress)
		serverOnly(svc, "GenerateAvatar2DPreviewAsync")
		params(args, { "SessionId", "FileId" })
		local s = session(args.SessionId, "Allowed2DGenerations")
		if files[args.FileId] ~= s.player then
			error("Invalid FileId", 2)
		end
		s.used.Allowed2DGenerations += 1
		work("GenerateAvatar2DPreviewAsync", args, progress)
		local id = newId()
		previews[id] = { session = args.SessionId, prompt = args.TextPrompt }
		return id
	end)
	-- A preview loads on a client as a blank 512 by 512 EditableImage, or the image
	-- headless.avatarCreation.preview returns for the preview ID and text prompt.
	host.method("AvatarCreationService", "LoadAvatar2DPreviewAsync", function(svc, id)
		local root = svc:FindFirstAncestorOfClass("DataModel")
		if not root or root == game then
			error("LoadAvatar2DPreviewAsync can only be called from a client", 2)
		elseif type(id) ~= "string" then
			error(`Unable to cast {shown(id)} to string`, 2)
		end
		local preview = previews[id]
		task.wait()
		if not preview then
			error("Invalid previewId", 2)
		end
		local make = fixture().preview
		local image = if type(make) == "function" then make(id, preview.prompt) else nil
		return image or root:GetService("AssetService"):CreateEditableImage({ Size = Vector2.new(512, 512) })
	end)
	host.method("AvatarCreationService", "GenerateAvatarAsync", function(svc, args, progress)
		serverOnly(svc, "GenerateAvatarAsync")
		params(args, { "SessionId", "PreviewId" })
		local s = session(args.SessionId, "Allowed3DGenerations")
		if not previews[args.PreviewId] or previews[args.PreviewId].session ~= args.SessionId then
			error("Invalid PreviewId", 2)
		end
		s.used.Allowed3DGenerations += 1
		work("GenerateAvatarAsync", args, progress)
		local id = newId()
		generations[id] = { player = s.player, preview = args.PreviewId, inputs = args }
		return id
	end)
	-- Auto-setup, on the server: a Body model and accessory models, each holding a
	-- MeshPart, become a generated avatar in generationTime, failing with
	-- generationError. Roblox's mesh processing runs in its cloud, so the result is
	-- the avatar fixture's, given the inputs.
	local function holdsMesh(model)
		if model:IsA("MeshPart") then
			return true
		end
		return model:FindFirstChildWhichIsA("MeshPart", true) ~= nil
	end
	local function setupModel(v, what)
		if typeof(v) ~= "Instance" or not v:IsA("Model") then
			error(`{what} must be a Model`, 4)
		elseif not holdsMesh(v) then
			error(`{what} has no MeshPart`, 4)
		end
	end
	host.method("AvatarCreationService", "AutoSetupAvatarAsync", function(svc, player, args, progress)
		serverOnly(svc, "AutoSetupAvatarAsync")
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			error(`Unable to cast {shown(player)} to Player`, 2)
		elseif type(args) ~= "table" then
			error(`Unable to cast {shown(args)} to Dictionary`, 2)
		end
		if args.Body ~= nil then
			setupModel(args.Body, "Body")
		end
		local accessories = args.Accessories
		if type(accessories) ~= "table" then
			error("Accessories must be an array", 2)
		end
		for i, a in accessories do
			if type(a) ~= "table" then
				error(`Accessories[{i}] must be a table`, 2)
			elseif typeof(a.AccessoryType) ~= "EnumItem" or a.AccessoryType.EnumType ~= Enum.AccessoryType then
				error(`Accessories[{i}].AccessoryType must be an AccessoryType`, 2)
			elseif type(a.IsLayered) ~= "boolean" then
				error(`Accessories[{i}].IsLayered must be a boolean`, 2)
			end
			setupModel(a.Instance, `Accessories[{i}].Instance`)
		end
		if args.Body == nil and #accessories == 0 then
			error("AutoSetupAvatarAsync needs a Body or an accessory", 2)
		end
		work("AutoSetupAvatarAsync", args, progress)
		local id = newId()
		generations[id] = { player = player, setup = args, inputs = args }
		return id
	end)
	-- The generated avatar is headless.avatarCreation.avatar(generationId, inputs), a
	-- HumanoidDescription, or by default one with a BodyPartDescription for each body
	-- part holding a Folder with one MeshPart, and after auto-setup an
	-- AccessoryDescription for each accessory, whose Instance is an Accessory holding
	-- copies of the model's MeshParts, the first named Handle. Each load returns a
	-- copy; once the server and the player's client have both loaded it, the ID is
	-- spent.
	local function setupAccessory(entry)
		local accessory = Instance.new("Accessory")
		accessory.Name = entry.Instance.Name
		local meshes = {}
		for _, d in entry.Instance:GetDescendants() do
			if d:IsA("MeshPart") then
				table.insert(meshes, d)
			end
		end
		for i, mesh in meshes do
			local copy = mesh:Clone()
			if i == 1 then
				copy.Name = "Handle"
			end
			copy.Parent = accessory
		end
		local a = Instance.new("AccessoryDescription")
		a.AccessoryType, a.IsLayered, a.Instance = entry.AccessoryType, entry.IsLayered, accessory
		return a
	end
	local function defaultAvatar()
		local d = Instance.new("HumanoidDescription")
		for _, part in PARTS do
			local folder = Instance.new("Folder")
			folder.Name = part
			local mesh = Instance.new("MeshPart")
			mesh.Name = part
			mesh.Parent = folder
			local b = Instance.new("BodyPartDescription")
			b.BodyPart, b.Instance, b.Parent = Enum.BodyPart[part], folder, d
		end
		return d
	end
	host.method("AvatarCreationService", "LoadGeneratedAvatarAsync", function(svc, id)
		if type(id) ~= "string" then
			error(`Unable to cast {shown(id)} to string`, 2)
		end
		task.wait()
		local g = generations[id]
		if not g then
			error("Invalid generationId", 2)
		end
		local root = svc:FindFirstAncestorOfClass("DataModel")
		local onClient = root ~= nil and root ~= game
		if onClient and host.original(root:GetService("Players").LocalPlayer) ~= g.player then
			error("Invalid generationId", 2)
		end
		g[if onClient then "client" else "server"] = true
		if g.client and g.server then
			generations[id] = nil
		end
		local make = fixture().avatar
		local avatar = if type(make) == "function" then make(id, g.inputs) else nil
		if avatar then
			return avatar:Clone()
		end
		local d = defaultAvatar()
		for _, entry in (g.setup and g.setup.Accessories or {}) do
			setupAccessory(entry).Parent = d
		end
		return d
	end)
end
