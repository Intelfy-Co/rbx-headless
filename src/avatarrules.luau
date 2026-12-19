-- What avatar rules do to a character when they are applied: each category an
-- AvatarRules tree or table holds, and every omitted category at its defaults.
-- Rules are read once, when applied, and a new application undoes the last one's
-- collision changes. On an R6 rig only the classic clothing overrides apply.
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

	-- Applies rules, or the defaults for nil, to a Humanoid's character.
	function host.applyAvatarRules(h, rules)
		local character = h.Parent
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if not (root and root:IsA("BasePart")) then
			return
		end
		local cats = categories(rules)
		if h.RigType == Enum.HumanoidRigType.R15 then
			collision(character, h, root, cats.AvatarCollisionRules)
		end
	end
end
