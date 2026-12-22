-- What avatar rules do to a character when they are applied: each category an
-- AvatarRules tree or table holds, and every omitted category at its defaults.
-- Rules are read once, when applied, and a new application undoes the last one's
-- collision changes. On an R6 rig only the classic clothing and body part
-- overrides apply.
-- Layered clothing is not fitted to the body, so ClothingMode's limit changes
-- nothing.
return function(host)
	local CATEGORIES = {
		"AvatarBodyRules",
		"AvatarAnimationRules",
		"AvatarCollisionRules",
		"AvatarAccessoryRules",
		"AvatarClothingRules",
	}
	-- Each category as an instance: the tree's own, one built from the table, or a
	-- new one with Roblox's defaults. The rules were validated before this.
	local function categories(rules)
		local out = {}
		for _, class in CATEGORIES do
			local given
			if typeof(rules) == "Instance" then
				given = rules:FindFirstChildOfClass(class)
			elseif type(rules) == "table" and type(rules.AvatarRules) == "table" then
				local props = rules.AvatarRules[class]
				if type(props) == "table" then
					given = Instance.new(class)
					for key, value in props do
						local current = given[key]
						if typeof(current) == "EnumItem" and typeof(value) ~= "EnumItem" then
							value = if type(value) == "number"
								then current.EnumType:FromValue(value)
								else current.EnumType[value]
						end
						given[key] = value
					end
				end
			end
			out[class] = given or Instance.new(class)
		end
		return out
	end
	-- The box around the character's body parts, its direct BaseParts, in the
	-- HumanoidRootPart's frame.
	local function bodyBox(character, root)
		local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge
		for _, p in character:GetChildren() do
			if p:IsA("BasePart") and p.Name ~= "CollisionPart" and p.Name ~= "HitboxPart" then
				local cf = root.CFrame:ToObjectSpace(p.CFrame)
				for _, x in { -1, 1 } do
					for _, y in { -1, 1 } do
						for _, z in { -1, 1 } do
							local c = cf * (p.Size / 2 * Vector3.new(x, y, z))
							lo, hi = lo:Min(c), hi:Max(c)
						end
					end
				end
			end
		end
		return lo, hi
	end
	host.avatarBodyBox = bodyBox

	-- Collision rules. With SingleCollider an invisible CollisionPart welded to the
	-- HumanoidRootPart does the character's colliding, its top level with the body's,
	-- or reaching down to the floor when it is taller than the body, and every other
	-- part stops colliding. TouchAndQueryDetectionMode picks which parts keep CanTouch
	-- and CanQuery: the character's parts, the collider, or a massless HitboxPart that
	-- goes when the character dies. Legacy collision boxes change nothing here, since
	-- every part already collides as a box.
	local saved = {}
	local Mode, Detect = Enum.AvatarSettingsCollisionMode, Enum.AvatarSettingsTouchAndQueryDetectionMode
	local function collision(character, h, root, rules)
		local last = saved[character]
		saved[character] = nil
		if last then
			for part, v in last do
				if part.Parent then
					part.CanCollide, part.CanTouch, part.CanQuery = v[1], v[2], v[3]
				end
			end
		end
		for _, name in { "CollisionPart", "HitboxPart" } do
			local old = character:FindFirstChild(name)
			if old and old:IsA("BasePart") then
				old:Destroy()
			end
		end
		if rules.CollisionMode ~= Mode.SingleCollider then
			return
		end
		local lo, hi = bodyBox(character, root)
		local size = rules.SingleColliderSize
		local y = if size.Y <= hi.Y - lo.Y then hi.Y - size.Y / 2 else lo.Y + size.Y / 2
		local function box(name, s, cf, collide)
			local p = Instance.new("Part")
			p.Name, p.Size, p.Transparency, p.CanCollide = name, s, 1, collide
			p.CFrame = cf
			local weld = Instance.new("WeldConstraint")
			weld.Part0, weld.Part1, weld.Parent = root, p, p
			return p
		end
		local collider = box("CollisionPart", size, root.CFrame * CFrame.new(0, y, 0), true)
		local mode = rules.TouchAndQueryDetectionMode
		local hitbox
		if mode == Detect.UseHitbox then
			hitbox = box("HitboxPart", rules.HitboxSize, root.CFrame * CFrame.new(0, (lo.Y + hi.Y) / 2, 0), false)
			hitbox.Massless = true
			h.Died:Once(function()
				hitbox:Destroy()
			end)
		end
		local keep = {}
		for _, p in character:GetDescendants() do
			if p:IsA("BasePart") then
				keep[p] = { p.CanCollide, p.CanTouch, p.CanQuery }
				p.CanCollide = false
				if mode ~= Detect.UseParts then
					p.CanTouch, p.CanQuery = false, false
				end
			end
		end
		saved[character] = keep
		collider.CanTouch = mode == Detect.UseCollider
		collider.CanQuery = mode == Detect.UseCollider
		collider.Parent = character
		if hitbox then
			hitbox.Parent = character
		end
	end

	-- Accessory and clothing overrides: -1 keeps a slot, 0 empties it, and a positive
	-- ID fills it from headless.assets, by AccessoryType for accessories and layered
	-- clothing, or by class for classic clothing.
	local RIGID = {
		HeadAccessoryOverride = "Hat",
		HairAccessoryOverride = "Hair",
		FaceAccessoryOverride = "Face",
		NeckAccessoryOverride = "Neck",
		ShoulderAccessoryOverride = "Shoulder",
		FrontAccessoryOverride = "Front",
		BackAccessoryOverride = "Back",
		WaistAccessoryOverride = "Waist",
	}
	local LAYERED = {
		JacketAccessoryOverride = "Jacket",
		SweaterAccessoryOverride = "Sweater",
		ShirtAccessoryOverride = "Shirt",
		TShirtAccessoryOverride = "TShirt",
		PantsAccessoryOverride = "Pants",
		ShortsAccessoryOverride = "Shorts",
		DressSkirtAccessoryOverride = "DressSkirt",
		LeftShoeAccessoryOverride = "LeftShoe",
		RightShoeAccessoryOverride = "RightShoe",
	}
	local CLASSIC = { ClassicShirtOverride = "Shirt", ClassicPantsOverride = "Pants", ClassicTShirtOverride = "ShirtGraphic" }
	local function override(character, h, slots, rules)
		for key, slot in slots do
			local id = rules[key]
			if id == -1 then
				continue
			end
			for _, a in character:GetChildren() do
				if a:IsA("Accessory") and a.AccessoryType == Enum.AccessoryType[slot] then
					a:Destroy()
				end
			end
			local found = id > 0 and host.avatarAsset(id, "Accessory")
			if found then
				h:AddAccessory(found)
			end
		end
	end
	local function classic(character, rules)
		for key, class in CLASSIC do
			local id = rules[key]
			if id == -1 then
				continue
			end
			for _, c in character:GetChildren() do
				if c.ClassName == class then
					c:Destroy()
				end
			end
			local found = id > 0 and host.avatarAsset(id, class)
			if found then
				found.Parent = character
			end
		end
	end
	-- A rigid accessory's Handle, and the Handle attachment that joins the character.
	local function rigid(character, a)
		local handle = a:IsA("Accessory") and a:FindFirstChild("Handle")
		if not (handle and handle:IsA("BasePart")) or handle:FindFirstChildOfClass("WrapLayer") then
			return nil
		end
		for _, att in handle:GetChildren() do
			if att:IsA("Attachment") then
				for _, b in character:GetDescendants() do
					if b:IsA("Attachment") and b.Name == att.Name and b.Parent:IsA("BasePart") and not b:IsDescendantOf(a) then
						return handle, att
					end
				end
			end
		end
		return handle, nil
	end
	-- With CustomLimit, a rigid accessory whose Handle box leaves the body box,
	-- widened by LimitBounds percent of the body's size on each side, is removed, or
	-- with Scale shrunk toward its attachment until it fits: removed instead when the
	-- attachment is outside, or the fit is under 5% or 0.01 studs.
	local Limit = Enum.AvatarSettingsAccessoryLimitMethod
	local function limit(character, root, rules)
		local lo, hi = bodyBox(character, root)
		local grow = (hi - lo) * rules.LimitBounds / 100
		lo, hi = lo - grow, hi + grow
		local eps = 1e-4
		local function inside(p)
			return p.X >= lo.X - eps and p.Y >= lo.Y - eps and p.Z >= lo.Z - eps and p.X <= hi.X + eps and p.Y <= hi.Y + eps and p.Z <= hi.Z + eps
		end
		for _, a in character:GetChildren() do
			local handle, att = rigid(character, a)
			if not handle then
				continue
			end
			local cf = root.CFrame:ToObjectSpace(handle.CFrame)
			local corners, fits = {}, true
			for _, x in { -1, 1 } do
				for _, y in { -1, 1 } do
					for _, z in { -1, 1 } do
						local c = cf * (handle.Size / 2 * Vector3.new(x, y, z))
						table.insert(corners, c)
						fits = fits and inside(c)
					end
				end
			end
			if fits then
				continue
			end
			local p = att and cf * att.Position
			if rules.LimitMethod ~= Limit.Scale or not (p and inside(p)) then
				a:Destroy()
				continue
			end
			local s = 1
			for _, c in corners do
				for _, axis in { "X", "Y", "Z" } do
					local d = c[axis] - p[axis]
					if c[axis] > hi[axis] and d > 0 then
						s = math.min(s, (hi[axis] - p[axis]) / d)
					elseif c[axis] < lo[axis] and d < 0 then
						s = math.min(s, (lo[axis] - p[axis]) / d)
					end
				end
			end
			local size = handle.Size * s
			if s < 0.05 or math.min(size.X, size.Y, size.Z) < 0.01 then
				a:Destroy()
				continue
			end
			local at = att.WorldPosition
			handle.Size = size
			for _, child in handle:GetChildren() do
				if child:IsA("Attachment") then
					child.Position *= s
				elseif child:IsA("SpecialMesh") then
					child.Scale *= s
				end
			end
			handle.CFrame += at - att.WorldPosition
			local weld = handle:FindFirstChild("AccessoryWeld")
			if weld and weld:IsA("Weld") and weld.Part0 == handle then
				weld.C0 = att.CFrame
			end
		end
	end
	-- Without sound or VFX, those instances inside the character's accessories go;
	-- without emissives, every SurfaceAppearance in the character stops glowing.
	-- EnableSpawnEffects changes nothing, as no spawn effect plays.
	local VFX = { "ParticleEmitter", "Sparkles", "Light", "Smoke", "Trail", "Fire" }
	local function effects(character, rules)
		for _, a in character:GetChildren() do
			if not a:IsA("Accessory") then
				continue
			end
			for _, d in a:GetDescendants() do
				local drop = not rules.EnableSound and (d:IsA("Sound") or d:IsA("Script"))
				for _, class in VFX do
					drop = drop or (not rules.EnableVFX and d:IsA(class))
				end
				if drop and not host.isDestroyed(d) then
					d:Destroy()
				end
			end
		end
		if not rules.EnableEmissives then
			for _, d in character:GetDescendants() do
				if d:IsA("SurfaceAppearance") then
					d.EmissiveStrength = 0
				end
			end
		end
	end

	-- Body part overrides, on either rig: -1 keeps the slot, 0 puts the standard part
	-- back and a positive ID loads that body part asset, as a description's would.
	local PARTS = {
		{ "TorsoOverride", "Torso" },
		{ "HeadOverride", "Head" },
		{ "LeftArmOverride", "LeftArm" },
		{ "RightArmOverride", "RightArm" },
		{ "LeftLegOverride", "LeftLeg" },
		{ "RightLegOverride", "RightLeg" },
	}
	local function bodyParts(h, rules)
		for _, entry in PARTS do
			local id = rules[entry[1]]
			if id ~= -1 then
				host.loadBodySlot(h, entry[2], id)
			end
		end
	end
	-- Body rules on an R15 rig: CustomBuild clamps each body scale into its range, then
	-- CustomScale scales the character to fit CustomWorldHeight, its body box's height
	-- in studs. Depth has no range.
	local BUILD = {
		HeightScale = { "BodyHeightScale", "CustomBuildHeight" },
		WidthScale = { "BodyWidthScale", "CustomBuildWidth" },
		DepthScale = { "BodyDepthScale" },
		HeadScale = { "HeadScale", "CustomBuildHead" },
		BodyTypeScale = { "BodyTypeScale", "CustomBuildBodyType" },
		ProportionScale = { "BodyProportionScale", "CustomBuildProportions" },
	}
	local function body(character, h, root, rules)
		if rules.BuildMode == Enum.AvatarSettingsBuildMode.CustomBuild then
			local want, change = {}, false
			for key, names in BUILD do
				local v = h:FindFirstChild(names[1])
				local now = if v and v:IsA("NumberValue") then v.Value else 1
				local range = names[2] and rules[names[2]]
				want[key] = if range then math.clamp(now, range.Min, range.Max) else now
				change = change or want[key] ~= now
			end
			if change then
				host.scaleBody(h, want)
			end
		end
		if rules.ScaleMode == Enum.AvatarSettingsScaleMode.CustomScale then
			local lo, hi = bodyBox(character, root)
			local height = hi.Y - lo.Y
			local range = rules.CustomWorldHeight
			local fit = math.clamp(height, range.Min, range.Max)
			if height > 0 and math.abs(fit - height) > 1e-6 then
				-- Roblox does not document whether the fit changes how the character
				-- moves; here its speed and jump stay as the game set them.
				local walk, power, jump = h.WalkSpeed, h.JumpPower, h.JumpHeight
				character:ScaleTo(character:GetScale() * fit / height)
				h.WalkSpeed, h.JumpPower, h.JumpHeight = walk, power, jump
			end
		end
	end
	-- Animation rules on an R15 rig. AnimationPacksMode sets the experience-wide
	-- StarterPlayer.AllowCustomAnimations, which Animate scripts read: false for
	-- StandardR15 without overrides, true otherwise, as Studio sets it. StandardR6
	-- writes the R6-style clips Studio writes into every Animation of the
	-- character's Animate script but mood. Then each override writes into it, 0
	-- restoring the standard R15 clip of Roblox's default Animate script and a
	-- positive ID setting that clip.
	local R6 = {
		cheer = { CheerAnim = 12521021991 },
		climb = { ClimbAnim = 120984708189086 },
		dance = { Animation1 = 12521009666, Animation2 = 12521151637, Animation3 = 12521015053 },
		dance2 = { Animation1 = 12521169800, Animation2 = 12521173533, Animation3 = 12521027874 },
		dance3 = { Animation1 = 12521178362, Animation2 = 12521181508, Animation3 = 12521184133 },
		fall = { FallAnim = 12520972571 },
		idle = { Animation1 = 12521158637, Animation2 = 12521162526 },
		jump = { JumpAnim = 12520880485 },
		laugh = { LaughAnim = 12521018724 },
		point = { PointAnim = 12521007694 },
		run = { RunAnim = 12518152696 },
		sit = { SitAnim = 12520993168 },
		swim = { Swim = 12518152696 },
		swimidle = { SwimIdle = 12521158637 },
		toollunge = { ToolLungeAnim = 12521002003 },
		toolnone = { ToolNoneAnim = 12520996634 },
		toolslash = { ToolSlashAnim = 12520999032 },
		walk = { WalkAnim = 12518152696 },
		wave = { WaveAnim = 12521004586 },
	}
	local ANIMATIONS = {
		{ "ClimbAnimationOverride", "climb", "ClimbAnim", 507765644 },
		{ "FallAnimationOverride", "fall", "FallAnim", 507767968 },
		{ "IdleAnimationOverride", "idle", "Animation1", 507766388 },
		{ "IdleAltAnimationOverride", "idle", "Animation2", 507766666 },
		{ "JumpAnimationOverride", "jump", "JumpAnim", 507765000 },
		{ "MoodAnimationOverride", "mood", "Animation1", 14366558676 },
		{ "RunAnimationOverride", "run", "RunAnim", 913376220 },
		{ "SwimAnimationOverride", "swim", "Swim", 913384386 },
		{ "SwimIdleAnimationOverride", "swimidle", "SwimIdle", 913389285 },
		{ "WalkAnimationOverride", "walk", "WalkAnim", 913402848 },
	}
	local function animations(character, rules)
		local Packs = Enum.AvatarSettingsAnimationPacksMode
		local custom = rules.AnimationPacksMode ~= Packs.StandardR15
		for _, entry in ANIMATIONS do
			custom = custom or rules[entry[1]] >= 0
		end
		game:GetService("StarterPlayer").AllowCustomAnimations = custom
		local animate = character:FindFirstChild("Animate")
		if not animate then
			return
		end
		if rules.AnimationPacksMode == Packs.StandardR6 then
			for _, value in animate:GetChildren() do
				local clips = R6[value.Name]
				if clips and value:IsA("StringValue") then
					for _, animation in value:GetChildren() do
						local id = animation:IsA("Animation") and clips[animation.Name]
						if id then
							animation.AnimationId = "rbxassetid://" .. id
						end
					end
				end
			end
		end
		for _, entry in ANIMATIONS do
			local id = rules[entry[1]]
			local value = id >= 0 and animate:FindFirstChild(entry[2])
			local animation = value and value:FindFirstChild(entry[3])
			if animation and animation:IsA("Animation") then
				animation.AnimationId = "rbxassetid://" .. (if id == 0 then entry[4] else id)
			end
		end
	end

	-- The rig a character loads with under rules: their AvatarBodyRules' AvatarType,
	-- or nil for the game's avatar type when they have none.
	function host.avatarRulesRig(rules)
		local has = if typeof(rules) == "Instance"
			then rules:FindFirstChildOfClass("AvatarBodyRules") ~= nil
			else type(rules.AvatarRules.AvatarBodyRules) == "table"
		return if has then categories(rules).AvatarBodyRules.AvatarType else nil
	end

	-- Applies rules, or the defaults for nil, to a Humanoid's character.
	function host.applyAvatarRules(h, rules)
		local character = h.Parent
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if not (root and root:IsA("BasePart")) then
			return
		end
		local cats = categories(rules)
		local clothing = cats.AvatarClothingRules
		classic(character, clothing)
		bodyParts(h, cats.AvatarBodyRules)
		if h.RigType ~= Enum.HumanoidRigType.R15 then
			return
		end
		body(character, h, root, cats.AvatarBodyRules)
		animations(character, cats.AvatarAnimationRules)
		local accessories = cats.AvatarAccessoryRules
		override(character, h, RIGID, accessories)
		override(character, h, LAYERED, clothing)
		effects(character, accessories)
		if accessories.AccessoryMode == Enum.AvatarSettingsAccessoryMode.CustomLimit then
			limit(character, root, accessories)
		end
		collision(character, h, root, cats.AvatarCollisionRules)
	end
end
