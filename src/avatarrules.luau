-- What avatar rules do to a character when they are applied: each category an
-- AvatarRules tree or table holds, and every omitted category at its defaults.
-- Rules are read once, when applied, and a new application undoes the last one's
-- collision changes. On an R6 rig only the classic clothing overrides apply.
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
		if h.RigType ~= Enum.HumanoidRigType.R15 then
			return
		end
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
