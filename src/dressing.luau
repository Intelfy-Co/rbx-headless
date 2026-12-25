-- Applying a HumanoidDescription, as Studio showed on 2026-12-25. The Humanoid keeps a
-- copy of the last one applied as its HumanoidDescription child, and applying another
-- changes only what differs from that copy: what is new goes on, then what is gone
-- comes off, and what stays keeps its objects. An asset is told by its AssetId, or by
-- the Instance it was given as. Scales and body colors are always set.
return function(host, env)
	local method = host.method
	local R15 = Enum.HumanoidRigType.R15
	local UNKNOWN = Enum.AccessoryType.Unknown
	local DEFAULT_FACE = "rbxasset://textures/face.png"
	local DEFAULT_CLOTHES = { Shirt = 855777285, Pants = 867826313 }
	local function fail(text)
		error("Humanoid::ApplyDescription() " .. text, 0)
	end

	---- What a description asks for
	-- Property and asset type, in the order Studio lists them in its errors.
	local LOOKS = {
		{ "RightLeg", "RightLeg", "body" },
		{ "LeftLeg", "LeftLeg", "body" },
		{ "Torso", "Torso", "body" },
		{ "LeftArm", "LeftArm", "body" },
		{ "Face", "Face", "face" },
		{ "Shirt", "Shirt", "clothes", "Shirt" },
		{ "RightArm", "RightArm", "body" },
		{ "Head", "Head", "body" },
		{ "Pants", "Pants", "clothes", "Pants" },
		{ "GraphicTShirt", "TShirt", "clothes", "ShirtGraphic" },
	}
	local MOVES = { "Walk", "Run", "Fall", "Jump", "Swim", "Climb", "Idle", "Mood" }
	local RIGID = {}
	for _, name in { "Hat", "Hair", "Face", "Neck", "Shoulder", "Front", "Back", "Waist" } do
		RIGID[Enum.AccessoryType[name]] = true
	end
	local function read(desc)
		local list, byKey = {}, {}
		local function add(kind, sort, id, instance, child, class)
			if not instance and id == 0 then
				return
			end
			local key = instance or `id {id}`
			local item = { key = key, kind = kind, sort = sort, id = id, instance = instance, child = child, class = class }
			table.insert(list, item)
			byKey[key] = byKey[key] or {}
			table.insert(byKey[key], item)
		end
		local parts, worn = {}, {}
		for _, child in desc:GetChildren() do
			if child:IsA("BodyPartDescription") then
				local name = child.BodyPart.Name
				parts[name] = parts[name] or child
			elseif child:IsA("AccessoryDescription") then
				table.insert(worn, child)
			end
		end
		local function accessories(layered)
			for _, child in worn do
				if child.IsLayered == layered then
					local name = child.AccessoryType.Name
					add(if name == "Hat" or name == "Unknown" then name else name .. "Accessory", "accessory", child.AssetId, child.Instance, child)
				end
			end
		end
		for _, look in LOOKS do
			local part = look[3] == "body" and parts[look[2]] or nil
			add(look[2], look[3], desc[look[1]], part and part.Instance, part, look[4])
		end
		accessories(false)
		for _, name in MOVES do
			add(name .. "Animation", "animation", desc[name .. "Animation"])
		end
		accessories(true)
		return list, byKey
	end
	local function checkOnce(list, byKey)
		local out = {}
		for _, item in list do
			local uses = byKey[item.key]
			if #uses > 1 and uses[1] == item then
				local kinds = {}
				for _, use in uses do
					table.insert(kinds, use.kind)
				end
				local what = if item.instance then `Instance {item.instance.Name}` else `Asset ID {item.id} `
				table.insert(out, `{what} is used for AssetTypes {table.concat(kinds, ", ")}.`)
			end
		end
		if #out > 0 then
			fail("HumanoidDescription has the same asset used more than once: " .. table.concat(out, " "))
		end
	end

	---- What is on a character
	-- [humanoid] = { [asset] = what applying it added }, kept whatever happens to it.
	local worn = host.byObject()
	-- [AccessoryDescription of an applied copy] = its accessory.
	local shownBy = host.byObject()
	local function accoutrement(source)
		if source:IsA("Accoutrement") then
			return source
		end
		local inside = source:GetChildren()
		return if #inside == 1 and inside[1]:IsA("Accoutrement") then inside[1] else nil
	end
	-- Position moves a rigid accessory from where its attachments put it, in the body
	-- part's scale, Rotation turns its Handle in place and Scale sizes it. The Handle's
	-- attachment takes the offset.
	local function fit(h, rec, child)
		local handle = rec.inst:FindFirstChild("Handle")
		if not (rec.at and handle and handle:IsA("BasePart") and rec.inst.Parent == h.Parent) then
			return
		end
		local a, b, part = host.matchPart(handle, h.Parent)
		if a ~= rec.at then
			return
		end
		local f = if h.RigType == R15 then host.partScale(handle, host.bodyScales(h), part) else Vector3.one
		local original = handle:FindFirstChild("OriginalSize")
		if original and original:IsA("Vector3Value") then
			local grown = child.Scale / (host.fitted[handle] or Vector3.one)
			host.keep(host.fitted, handle, child.Scale)
			handle.Size = original.Value * f * child.Scale
			for _, o in handle:GetChildren() do
				if o:IsA("SpecialMesh") and o.MeshType ~= Enum.MeshType.Head then
					o.Scale *= grown
				end
			end
		end
		local turn = child.Rotation
		local back = (CFrame.new(rec.base.Position * f * child.Scale) * rec.base.Rotation):Inverse()
		local at = CFrame.new(back.Position + child.Position * f)
			* CFrame.fromOrientation(math.rad(turn.X), math.rad(turn.Y), math.rad(turn.Z))
			* back.Rotation
		if a.CFrame:FuzzyEq(at:Inverse(), 1e-6) then
			return
		end
		a.CFrame = at:Inverse()
		-- Off its joint, the Handle moves without the body.
		for _, c in handle:GetChildren() do
			if c.Name == "AccessoryWeld" and c:IsA("Weld") or c.Name == "AccessoryRigidConstraint" then
				c.Parent = nil
				if c:IsA("Weld") then
					c.C0 = a.CFrame
				end
				handle.CFrame = part.CFrame * b.CFrame * at
				c.Parent = handle
				return
			end
		end
		handle.CFrame = part.CFrame * b.CFrame * at
	end
	-- A clone's Handle keeps its Scale.
	function host.carryFits(o, copy)
		for handle, scale in host.eachKept(host.fitted) do
			local path, at = {}, handle
			while at and at ~= o do
				local above = at.Parent
				table.insert(path, 1, if above then table.find(above:GetChildren(), at) else 0)
				at = above
			end
			local twin = at and copy
			for _, place in path do
				twin = twin and twin:GetChildren()[place]
			end
			if twin and twin.ClassName == handle.ClassName then
				host.keep(host.fitted, twin, scale)
			end
		end
	end
	-- Returns what is on, or nil for an Instance without an accessory of its type.
	local function putOn(h, item)
		local child, found = item.child, nil
		if item.instance then
			local source = accoutrement(item.instance)
			found = source and source:Clone()
			if not found then
				return nil
			end
		else
			found = host.avatarAsset(item.id, "Accessory")
			if not found then
				return {}
			end
		end
		local handle = found:FindFirstChild("Handle")
		local wrap = handle and handle:FindFirstChildWhichIsA("WrapLayer")
		if not wrap and not RIGID[child.AccessoryType] then
			return nil
		elseif wrap and h.RigType ~= R15 then
			-- An R6 body has nothing for clothes to wrap.
			return { layered = true }
		end
		if found:IsA("Accessory") then
			found.AccessoryType = child.AccessoryType
		end
		if wrap and child.IsLayered then
			wrap.Order, wrap.Puffiness = child.Order, child.Puffiness
		end
		local rec = { inst = found, layered = wrap ~= nil }
		if handle and handle:IsA("BasePart") and not wrap then
			rec.at = host.matchPart(handle, h.Parent)
			rec.base = rec.at and rec.at.CFrame
		end
		host.dressWith(h, found)
		if child.Position ~= Vector3.zero or child.Rotation ~= Vector3.zero or child.Scale ~= Vector3.one then
			fit(h, rec, child)
		end
		return rec
	end
	local function setFace(model, texture)
		local head = model:FindFirstChild("Head")
		local face = head and head:FindFirstChild("face")
		if face and face:IsA("Decal") then
			face.Texture = texture
		end
	end
	-- A body part's Instance counts for the Head, as a part: one named Head takes the
	-- Head's place, and any other joins it.
	local function putBody(h, item)
		if not item.instance then
			host.loadBodySlot(h, item.kind, item.id)
			return {}
		elseif item.kind ~= "Head" or not item.instance:IsA("BasePart") then
			return {}
		end
		local part = item.instance:Clone()
		if part.Name == "Head" then
			host.loadBodySlot(h, "Head", part)
		else
			part.Parent = h.Parent
		end
		return { inst = part, slot = "Head" }
	end

	local BODY = { "Head", "Torso", "LeftArm", "RightArm", "LeftLeg", "RightLeg" }
	local CLOTHES = { Shirt = true, Pants = true, ShirtGraphic = true }
	local function cachedOf(h)
		for _, child in h:GetChildren() do
			if child:IsA("HumanoidDescription") then
				return child
			end
		end
		return nil
	end
	-- What a new character's description is checked for before the old one leaves.
	function host.checkDescription(desc)
		local list, byKey = read(desc)
		checkOnce(list, byKey)
		for _, item in list do
			if item.sort == "accessory" and item.child.AccessoryType == UNKNOWN then
				fail("Unexpected number of assets returned from the back-end")
			end
		end
	end
	-- `load` waits for assets; a new body's come at once. `later` takes functions that
	-- put the accessories on.
	local function apply(h, desc, reset, load, later)
		local model = h.Parent
		local r15 = h.RigType == R15
		local root = model and model:FindFirstChild("HumanoidRootPart")
		local list, byKey = read(desc)
		checkOnce(list, byKey)
		if r15 and not (root and root:IsA("BasePart")) then
			fail("Humanoid has no HumanoidRootPart")
		end
		local cached = cachedOf(h)
		local on = worn[h]
		if not on then
			on = {}
			host.keep(worn, h, on)
		end
		local had, leaving = {}, {}
		for _, item in if cached then read(cached) else {} do
			had[item.key] = item
			if not byKey[item.key] then
				table.insert(leaving, item)
			end
		end
		for key, rec in on do
			if reset and rec.inst and rec.inst.Parent ~= model then
				-- A reset puts back what was taken off by hand.
				on[key], had[key] = nil, nil
			elseif not had[key] and not byKey[key] then
				table.insert(leaving, { key = key, kind = rec.kind, sort = rec.sort })
			end
		end
		local new, waits = {}, false
		for _, item in list do
			if not had[item.key] then
				if item.sort == "accessory" and item.child.AccessoryType == UNKNOWN then
					fail("Unexpected number of assets returned from the back-end")
				end
				table.insert(new, item)
				waits = waits or not item.instance
			end
		end
		for _, item in list do
			local old = had[item.key]
			if old and old.kind ~= item.kind then
				fail("The current and new HumanoidDescription have common assets in different properties")
			elseif not old and on[item.key] then
				fail("The current HumanoidDescription does not match the assets currently applied to the character. Did you edit the character?")
			end
		end
		if load and waits then
			env.task.wait()
		end
		local dropped, twinOf = {}, {}
		local function note(child)
			local twin = twinOf[child]
			local rec = on[child.Instance or `id {child.AssetId}`]
			if dropped[child] then
				twin:Destroy()
			elseif rec then
				if rec.inst or rec.layered then
					twin.IsLayered = rec.layered
				end
				if rec.inst then
					host.keep(shownBy, twin, rec.inst)
				end
			end
		end
		if model:IsA("Model") then
			if reset then
				-- Clothes and accessories no description added go first.
				local mine = {}
				for _, rec in on do
					if rec.inst then
						mine[rec.inst] = true
					end
				end
				local loose = {}
				for _, o in model:GetChildren() do
					if CLOTHES[o.ClassName] and not mine[o] then
						table.insert(loose, o)
					end
				end
				for _, o in model:GetChildren() do
					if o:IsA("Accessory") and not mine[o] then
						table.insert(loose, o)
					end
				end
				for _, o in loose do
					o:Destroy()
				end
			end
			for _, sort in { "body", "clothes", "face", "animation", "accessory" } do
				for _, item in new do
					if item.sort ~= sort then
						continue
					end
					local rec = {}
					if sort == "body" then
						rec = putBody(h, item)
					elseif sort == "clothes" then
						-- Any clothing will do, and what is none gets the default shirt or pants.
						local wrong
						rec.inst, wrong = host.avatarAsset(item.id, "CharacterAppearance")
						local default = DEFAULT_CLOTHES[item.class]
						if wrong and default then
							host.logError(game, `Asset id {item.id} should reference a CharacterAppearance Instance`)
							rec.inst = Instance.new(item.class)
							rec.inst[item.class .. "Template"] = `http://www.roblox.com/asset/?id={default}`
						end
						local old = rec.inst and model:FindFirstChildOfClass(item.class)
						if old then
							old:Destroy()
						end
						if rec.inst then
							rec.inst.Parent = model
						end
					elseif sort == "face" then
						local decal = host.avatarAsset(item.id, "Decal")
						if decal then
							setFace(model, decal.Texture)
						end
					elseif sort == "animation" then
						host.loadBodyAnimation(model, item.kind, item.id)
					else
						if later then
							table.insert(later, function()
								local worn = putOn(h, item)
								if worn then
									worn.kind, worn.sort = item.kind, sort
									on[item.key] = worn
								else
									dropped[item.child] = true
								end
								note(item.child)
							end)
							continue
						end
						rec = putOn(h, item)
						if not rec then
							dropped[item.child] = true
							continue
						end
					end
					rec.kind, rec.sort = item.kind, sort
					on[item.key] = rec
				end
			end
			for _, item in list do
				local rec = had[item.key] and on[item.key]
				if rec and rec.at then
					fit(h, rec, item.child)
				end
			end
			host.applyMakeup(model, desc)
			-- What the new one lacks: standard body parts come back, and the rest goes.
			local slots = {}
			for _, slot in BODY do
				local gone = reset
				for _, item in leaving do
					gone = gone or item.sort == "body" and item.kind == slot
				end
				for _, item in list do
					gone = gone and item.kind ~= slot
				end
				if gone then
					table.insert(slots, slot)
				end
			end
			if #slots > 0 then
				host.restoreBody(h, slots, reset)
			end
			if desc.Face == 0 then
				for _, item in leaving do
					if item.sort == "face" then
						setFace(model, DEFAULT_FACE)
					end
				end
			end
			for _, item in leaving do
				local rec = on[item.key]
				if rec then
					on[item.key] = nil
					if rec.inst then
						rec.inst:Destroy()
					end
				end
			end
			if r15 then
				host.scaleBody(h, desc)
				-- Offsets go by the body's axes, whichever way the Handle is turned.
				for _, item in new do
					local rec = item.sort == "accessory" and on[item.key]
					if rec and rec.at then
						fit(h, rec, item.child)
					end
				end
			end
			host.colorBody(model, desc)
		end
		-- The copy leaves out what could not be worn, and says which are layered.
		local copy = desc:Clone()
		copy.Name = "HumanoidDescription"
		local twins = copy:GetChildren()
		for i, child in desc:GetChildren() do
			if child:IsA("AccessoryDescription") then
				twinOf[child] = twins[i]
				note(child)
			end
		end
		if cached then
			cached:Destroy()
		end
		copy.Parent = h
		return copy
	end
	host.dress = apply

	local function applyDescription(h, desc, reset)
		if typeof(desc) ~= "Instance" or not desc:IsA("HumanoidDescription") then
			error("Argument 1 is invalid: expected 'HumanoidDescription' instance type", 0)
		elseif not h:FindFirstAncestorWhichIsA("DataModel") then
			fail("DataModel was not available")
		end
		host.descriptionApplied(h, apply(h, desc, reset, true))
	end
	method("Humanoid", "ApplyDescriptionAsync", function(h, desc)
		applyDescription(h, desc)
	end)
	method("Humanoid", "ApplyDescriptionResetAsync", function(h, desc)
		applyDescription(h, desc, true)
	end)
	-- A Humanoid without one gets a blank one.
	method("Humanoid", "GetAppliedDescription", function(h)
		local cached = cachedOf(h)
		if not cached then
			cached = Instance.new("HumanoidDescription")
			cached.Parent = h
		end
		return cached:Clone()
	end)
	-- The accessory an applied description's AccessoryDescription put on the character,
	-- kept even after it leaves. Clients' copies of what the server applied have none.
	method("AccessoryDescription", "GetAppliedInstance", function(item)
		local desc = item.Parent
		if not (desc and desc:IsA("HumanoidDescription")) then
			error("AccessoryDescription is not parented to a HumanoidDescription. Did you call ApplyDescription()?", 0)
		elseif not (desc.Parent and desc.Parent:IsA("Humanoid")) then
			error("HumanoidDescription is not parented to a Humanoid. Did you call ApplyDescription()?", 0)
		elseif not shownBy[item] then
			error("Instance not found in the Humanoid. Check if you called ApplyDescription() on the server or client.", 0)
		end
		return shownBy[item]
	end)
end
