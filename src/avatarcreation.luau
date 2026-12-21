-- AvatarCreationService. GetValidationRules returns the UGC validation rules
-- Studio returned on 2026-12-21: Roblox's reference gives their shape but not
-- their values. Each call returns a fresh table.
return function(host)
	local V, UV = Vector3.new, Vector2.new
	local A = Enum.AssetType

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
end
