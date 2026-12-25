-- Accessories on a character, and the R15 body scales.
-- On the server, an Accoutrement parented to a Model with a Humanoid is worn: its
-- Handle joins the body part whose Attachment shares a name with one of its own, by an
-- AccessoryRigidConstraint on an R15 body and an AccessoryWeld on others, or the Head
-- by a HeadWeld when no name matches. Taking it off takes that joint with it.
-- An R15 body with AutomaticScalingEnabled takes its size from the NumberValues in its
-- Humanoid whenever one of them changes and whenever it enters the Workspace.
return function(host, env)
	local get, method = host.rawGet, host.method
	local LEAST = 0.01
	local NAMES = {}
	for _, name in host.SCALES do
		NAMES[name] = true
	end
	local R15 = Enum.HumanoidRigType.R15
	local function served(o)
		return env.game ~= nil and not host.original(o) and o:FindFirstAncestorOfClass("DataModel") == env.game
	end
	local function same(a, b)
		return (a - b).Magnitude < 1e-6
	end

	---- Sizes
	-- A part's or attachment's value at scale 1, kept in a Vector3Value inside it.
	local function original(o, name, now)
		local v = o:FindFirstChild(name)
		if not (v and v:IsA("Vector3Value")) then
			v = Instance.new("Vector3Value")
			v.Name, v.Value, v.Parent = name, now, o
		end
		return v.Value
	end
	function host.keepOriginals(part)
		original(part, "OriginalSize", part.Size)
		for _, a in part:GetChildren() do
			if a:IsA("Attachment") then
				original(a, "OriginalPosition", a.Position)
			end
		end
	end
	local function scalesOf(h)
		local s = host.scalesOf(h)
		for _, key in { "WidthScale", "HeightScale", "DepthScale", "HeadScale" } do
			-- Nothing shrinks past a hundredth, where NaN goes too.
			s[key] = if s[key] > LEAST then s[key] else LEAST
		end
		return s
	end
	host.bodyScales = scalesOf
	local function scaled(h)
		for name in NAMES do
			local v = h:FindFirstChild(name)
			if v and v:IsA("NumberValue") then
				return true
			end
		end
		return false
	end
	-- Legs made for different proportions would end up of different lengths, so the
	-- shorter one stretches to match the longer.
	local LEG = { { "UpperLeg", "Hip", "Knee" }, { "LowerLeg", "Knee", "Ankle" }, { "Foot", "Ankle" } }
	local function stretch(model, factors)
		local lengths, legs = {}, {}
		for _, side in { "Left", "Right" } do
			local length, list = 0, {}
			for _, item in LEG do
				local part = model:FindFirstChild(side .. item[1])
				local top = part and part:FindFirstChild(side .. item[2] .. "RigAttachment")
				local low = part and item[3] and part:FindFirstChild(side .. item[3] .. "RigAttachment")
				if not (factors[part] and top) or (item[3] and not low) then
					return
				end
				local from = original(top, "OriginalPosition", top.Position).Y
				local to = if low
					then original(low, "OriginalPosition", low.Position).Y
					else -original(part, "OriginalSize", part.Size).Y / 2
				length += (from - to) * factors[part].Y
				table.insert(list, part)
			end
			table.insert(lengths, length)
			table.insert(legs, list)
		end
		local most = math.max(lengths[1], lengths[2])
		for i, length in lengths do
			if length > 0 and most - length > 1e-4 then
				for _, part in legs[i] do
					local f = factors[part]
					factors[part] = Vector3.new(f.X, f.Y * most / length, f.Z)
				end
			end
		end
	end
	-- [Handle] = the Scale its AccessoryDescription gave it, which OriginalSize leaves out.
	host.fitted = host.byObject()
	-- Scales an accessory's Handle as the body part it is on.
	local function scaleHandle(handle, part, s)
		local before = original(handle, "OriginalSize", handle.Size) * (host.fitted[handle] or Vector3.one)
		local f = host.partScale(handle, s, part)
		local size = before * f
		local last = handle.Size / before
		if same(size, handle.Size) then
			return
		end
		handle.Size = size
		local ratio = f / last
		for _, o in handle:GetDescendants() do
			local p = o.Parent
			if o:IsA("Attachment") and (p == handle or p:IsA("Attachment")) then
				o.Position *= ratio
			elseif o:IsA("SpecialMesh") and p == handle and o.MeshType ~= Enum.MeshType.Head then
				o.Scale *= ratio
			end
		end
	end
	-- The body part an accessory's Handle is joined to, its joint, and whether
	-- attachments that share a name made it.
	local function joint(accessory, handle, model)
		for _, c in handle:GetChildren() do
			if c.Name == "AccessoryRigidConstraint" and c:IsA("RigidConstraint") and c.Attachment1 then
				local part = host.attachmentPart(c.Attachment1)
				if part and part.Parent == model then
					return part, c, true
				end
			elseif c.Name == "AccessoryWeld" and c:IsA("Weld") and c.Part1 and c.Part1.Parent == model then
				return c.Part1, c, true
			end
		end
		local head = model:FindFirstChild("Head")
		for _, c in if head then head:GetChildren() else {} do
			if c.Name == "HeadWeld" and c:IsA("Weld") and c.Part1 == handle then
				return head, c, false
			end
		end
		return nil
	end
	local function handleOf(accessory)
		local handle = accessory:FindFirstChild("Handle")
		return if handle and handle:IsA("BasePart") then handle else nil
	end
	-- Sizes an R15 body, and what it wears, from its scale values.
	local resting = {}
	function host.settleBodies()
		for model in resting do
			resting[model] = nil
			host.placeJoints(model)
		end
	end
	function host.sizeBody(h, live)
		local model = h.Parent
		local s = scalesOf(h)
		local factors = {}
		for _, part in model:GetChildren() do
			if part:IsA("BasePart") then
				host.keepOriginals(part)
				factors[part] = host.partScale(part, s)
			end
		end
		stretch(model, factors)
		local changed = false
		for part, f in factors do
			local size = part.OriginalSize.Value * f
			if not same(size, part.Size) then
				part.Size = size
				changed = true
			end
			for _, a in part:GetChildren() do
				if a:IsA("Attachment") then
					local at = a.OriginalPosition.Value * f
					-- The body hangs from the bottom of the RootPart.
					if a.Name == "RootRigAttachment" and part.Name == "HumanoidRootPart" then
						local torso = model:FindFirstChild("LowerTorso")
						at = if torso and torso:FindFirstChild(a.Name) then Vector3.new(at.X, -size.Y / 2, at.Z) else a.Position
					end
					if not same(at, a.Position) then
						a.Position = at
						changed = true
					end
				end
			end
		end
		for _, a in model:GetChildren() do
			local handle = a:IsA("Accoutrement") and handleOf(a)
			if handle and (a:IsA("Accessory") or host.fitted[handle]) then
				-- One whose body part was replaced scales as a plain part.
				local link = handle:FindFirstChild("AccessoryRigidConstraint")
				local part = joint(a, handle, model) or link and handle or model:FindFirstChild("Head")
				if part then
					scaleHandle(handle, part, s)
				end
			end
		end
		host.rigFriction(model)
		if changed then
			host.syncRigJoints(model)
			if live then
				-- The joints place the resized parts at the next step.
				resting[model] = true
			else
				host.placeJoints(model, true)
			end
		end
		return changed
	end
	-- [humanoid] = the scales its body was last sized by.
	local applied = setmetatable({}, { __mode = "k" })
	local function scalesKey(h)
		local s = host.scalesOf(h)
		return `{s.WidthScale} {s.HeightScale} {s.DepthScale} {s.HeadScale} {s.BodyTypeScale} {s.ProportionScale}`
	end
	local busy = false
	local function rescale(h, gone)
		local model = h.Parent
		if
			busy
			or host.scalingModel
			or not (model and model:IsA("Model"))
			or h.RigType ~= R15
			or not h.AutomaticScalingEnabled
			or not model:FindFirstChild("HumanoidRootPart")
			or not (gone or scaled(h))
		then
			return
		end
		busy = true
		-- What it wears without a joint is joined on.
		for _, a in model:GetChildren() do
			local handle = a:IsA("Accoutrement") and handleOf(a)
			if handle and served(h) then
				local _, link = joint(a, handle, model)
				if not link or (link:IsA("Weld") and link.Name == "AccessoryWeld") then
					host.wear(a, h, false, true)
				end
			end
		end
		host.sizeBody(h, true)
		host.refit(h)
		applied[h] = scalesKey(h)
		busy = false
	end
	-- Sizes a body whose parts were replaced, without joining anything on.
	function host.sizeAgain(h)
		if h.RigType == R15 and h.AutomaticScalingEnabled and scaled(h) then
			host.holdScales(host.sizeBody, h, true)
			host.refit(h)
		end
	end
	-- Runs fn while changes to the scale values size nothing.
	function host.holdScales(fn, ...)
		local was = busy
		busy = true
		fn(...)
		busy = was
	end
	-- A body answers to its scale values once it has been in the Workspace, and from then
	-- on anywhere.
	local woken = host.byObject()
	local function living(h)
		return get(h, "ClassName") == "Humanoid"
			and not host.original(h)
			and (woken[h] or h:FindFirstAncestorWhichIsA("Workspace") ~= nil)
	end
	local function scaleValue(o, key)
		if key ~= "Value" and key ~= "Name" then
			return
		end
		-- A value renamed to something else leaves the body as it is.
		if get(o, "ClassName") ~= "NumberValue" or not NAMES[get(o, "Name")] then
			return
		end
		local h = o.Parent
		if h and living(h) and applied[h] ~= scalesKey(h) then
			rescale(h)
		end
	end
	for _, key in { "Value", "Name" } do
		local after = host.afterWrite[key]
		host.afterWrite[key] = function(o, ...)
			if after then
				after(o, ...)
			end
			scaleValue(o, key)
		end
	end
	local afterAuto = host.afterWrite.AutomaticScalingEnabled
	host.afterWrite.AutomaticScalingEnabled = function(h, on, ...)
		if afterAuto then
			afterAuto(h, on, ...)
		end
		if on and living(h) then
			rescale(h)
		end
	end

	---- Wearing
	-- The first of the model's parts, other accessories aside, to share an
	-- attachment's name with the Handle.
	local function match(handle, model)
		for _, a in handle:GetChildren() do
			if a:IsA("Attachment") then
				for _, part in model:GetChildren() do
					if part:IsA("BasePart") then
						for _, b in part:GetChildren() do
							if b:IsA("Attachment") and b.Name == a.Name then
								return a, b, part
							end
						end
					end
				end
			end
		end
		return nil
	end
	host.matchPart = match
	-- What a description is putting on, of any class of Accoutrement.
	local described = nil
	local function wear(accessory, h, built, sized)
		local model, handle = h.Parent, handleOf(accessory)
		if not handle then
			return
		end
		local a, b, part = match(handle, model)
		handle.CanCollide, handle.Anchored = false, false
		local r15 = h.RigType == R15
		if sized and (accessory:IsA("Accessory") or accessory == described) and (part or r15 or not model:FindFirstChild("Head")) then
			original(handle, "OriginalSize", handle.Size)
			if part and r15 then
				scaleHandle(handle, part, scalesOf(h))
			end
		end
		local _, link, matched = joint(accessory, handle, model)
		if link and not matched then
			return
		elseif not part then
			local head = model:FindFirstChild("Head")
			if head and head:IsA("BasePart") and not link then
				local weld = Instance.new("Weld")
				weld.Name = "HeadWeld"
				weld.Part0, weld.Part1 = head, handle
				weld.C0, weld.C1 = CFrame.new(0, 0.5, 0), accessory.AttachmentPoint
				handle.CFrame = head.CFrame * weld.C0 * weld.C1:Inverse()
				weld.Parent = head
			end
			return
		end
		local rigid = r15 and not built and host.avatarJointUpgrade()
		for _, c in handle:GetChildren() do
			if c.Name == "AccessoryWeld" and c:IsA("Weld") then
				c:Destroy()
			elseif rigid and c.Name == "AccessoryRigidConstraint" and c:IsA("RigidConstraint") and c.Attachment1 == b then
				return
			end
		end
		if rigid then
			link = Instance.new("RigidConstraint")
			link.Name = "AccessoryRigidConstraint"
			link.Attachment0, link.Attachment1 = a, b
		else
			link = Instance.new("Weld")
			link.Name = "AccessoryWeld"
			link.Part0, link.Part1 = handle, part
			link.C0, link.C1 = a.CFrame, b.CFrame
		end
		link.Parent = handle
		handle.CFrame = part.CFrame * b.CFrame * a.CFrame:Inverse()
	end
	host.wear = wear
	-- What is taken off keeps its size but for the body's scales. One that hung by its
	-- attachments, or a Hat, lands four studs above and eight in front of the character.
	local function shed(accessory, handle, model, to)
		local part, link = joint(accessory, handle, model)
		if not link then
			return
		end
		local rigid = link:IsA("RigidConstraint")
		link:Destroy()
		local h = model:FindFirstChildOfClass("Humanoid")
		if accessory:IsA("Accessory") and h and h.RigType == R15 then
			local s = scalesOf(h)
			s.WidthScale, s.HeightScale, s.DepthScale, s.HeadScale = 1, 1, 1, 1
			scaleHandle(handle, part, s)
		end
		local root = model:FindFirstChild("HumanoidRootPart")
		if
			root
			and root:IsA("BasePart")
			and (rigid or not accessory:IsA("Accessory"))
			and to
			and (to:IsA("Workspace") or to:FindFirstAncestorOfClass("Workspace"))
		then
			handle.CFrame = root.CFrame * CFrame.new(0, 4, -8)
			handle.CanCollide = true
			handle.AssemblyLinearVelocity = root.AssemblyLinearVelocity
		end
	end
	local function wearer(model)
		return model and model:IsA("Model") and model:FindFirstChildOfClass("Humanoid")
	end
	-- After an instance moved between parents, before AncestryChanged.
	function host.accessoryMoved(o, class, from, to)
		if host.replicating then
			return
		end
		if class == "Accessory" or class == "Hat" or class == "Accoutrement" then
			local handle = handleOf(o)
			if not handle or host.original(o) then
				return
			end
			local h = to and served(o) and wearer(to)
			if from and from:IsA("Model") and not (h and h.RigType == R15) then
				shed(o, handle, from, to)
			end
			if h then
				wear(o, h, false, true)
			end
		elseif class == "NumberValue" then
			-- One that leaves counts as 1, or 0 for the body type.
			local h = to or from
			if NAMES[get(o, "Name")] and living(h) and not host.isDying(h) then
				rescale(h, not to)
			end
		elseif get(o, "Name") == "Handle" then
			if from and from:IsA("Accoutrement") and from.Parent and not host.original(from) then
				local _, link = joint(from, o, from.Parent)
				if link then
					link:Destroy()
				end
			end
			if to and to:IsA("Accoutrement") and served(to) and handleOf(to) == o then
				local h = wearer(to.Parent)
				if h then
					wear(to, h)
				end
			end
		end
	end
	-- A character that enters the Workspace, or a model there that gets a Humanoid. An
	-- R15 body without scale values leaves the accessories already there alone.
	local function enter(h)
		local from = host.cameFrom
		if get(h, "ClassName") == "Humanoid" and not host.original(h) then
			host.keep(woken, h, true)
		end
		if
			get(h, "ClassName") ~= "Humanoid"
			or not served(h)
			or (from and (from:IsA("Workspace") or from:FindFirstAncestorWhichIsA("Workspace")))
		then
			return
		end
		local model = h.Parent
		if not (model and model:IsA("Model")) then
			return
		end
		for _, a in model:GetChildren() do
			local handle = h.RigType ~= R15 and a:IsA("Accoutrement") and handleOf(a)
			if handle and not joint(a, handle, model) then
				wear(a, h)
			end
		end
		rescale(h)
	end
	host.enterBody = enter
	method("Humanoid", "AddAccessory", function(h, accessory)
		if typeof(accessory) ~= "Instance" or not accessory:IsA("Accoutrement") then
			error("AddAccessory should be passed a valid Accessory object.", 0)
		end
		local model = h.Parent
		-- What another character wears stays there.
		if not model or accessory.Parent ~= model and wearer(accessory.Parent) then
			return
		elseif accessory.Parent ~= model then
			accessory.Parent = model
		elseif served(h) then
			wear(accessory, h)
		end
	end)
	-- A description's accessories are welded on before the body is in the game.
	function host.dressWith(h, accessory)
		described = accessory
		h:AddAccessory(accessory)
		if not h:FindFirstAncestorOfClass("DataModel") then
			wear(accessory, h, true, true)
		end
		described = nil
	end
end
