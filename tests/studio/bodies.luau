-- How an R15 body takes its size from its scale values, and how accessories go on and
-- come off. Every body is anchored high above everything else.
local Players = game:GetService("Players")
local R15, R6 = Enum.HumanoidRigType.R15, Enum.HumanoidRigType.R6
local SIDE = { "Head", "UpperTorso", "LowerTorso", "LeftUpperArm", "LeftLowerArm", "LeftHand", "LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "HumanoidRootPart" }
local spot = 0
local function body(kind, parent)
	spot += 1
	local m = Players:CreateHumanoidModelFromDescriptionAsync(Instance.new("HumanoidDescription"), kind or R15)
	m:PivotTo(CFrame.new(spot % 12 * 20 - 120, 304, spot // 12 * 20 - 4000))
	m.HumanoidRootPart.Anchored = true
	if parent ~= false then
		m.Parent = parent or workspace
	end
	return m, m.Humanoid
end
local function hat(at, class)
	local a, h = Instance.new(class or "Accessory"), Instance.new("Part")
	a.Name, h.Name, h.Size = "Hat", "Handle", V(1, 1, 1)
	if at then
		local t = Instance.new("Attachment")
		t.Name, t.Position, t.Parent = at, V(0, -0.5, 0), h
	end
	h.Parent = a
	return a, h
end
local function v3(v)
	-- Zero is written without its sign.
	return string.format("%.3f,%.3f,%.3f", math.round(v.X * 1000) / 1000 + 0, math.round(v.Y * 1000) / 1000 + 0, math.round(v.Z * 1000) / 1000 + 0)
end
local function tag(p, kind)
	local t = p:FindFirstChild("AvatarPartScaleType")
	if t then
		t:Destroy()
	end
	if kind ~= "none" then
		t = Instance.new("StringValue")
		t.Name, t.Value, t.Parent = "AvatarPartScaleType", kind, p
	end
end
local function joints(m, h)
	local list = {}
	for _, o in { m, h } do
		for _, c in o:GetDescendants() do
			if c:IsA("JointInstance") and (c.Part0 == h or c.Part1 == h) then
				table.insert(list, `{c.Name} {c.Part0}-{c.Part1} {v3(c.C0.Position)} {v3(c.C1.Position)}`)
			elseif c:IsA("RigidConstraint") and c.Attachment0 and c.Attachment0.Parent == h then
				table.insert(list, `{c.Name} {c.Attachment0}-{c.Attachment1 and c.Attachment1.Parent}`)
			end
		end
		if h:IsDescendantOf(m) then
			break
		end
	end
	return if list[1] then table.concat(list, " + ") else "loose"
end
local function sizes(m)
	local list = { string.format("hip %.3f", m.Humanoid.HipHeight) }
	for _, name in { "Head", "UpperTorso", "LeftUpperArm", "LeftLowerLeg", "RightLowerLeg", "LeftFoot", "RightFoot", "HumanoidRootPart" } do
		local p = m:FindFirstChild(name)
		if p then
			table.insert(list, name .. " " .. v3(p.Size))
		end
	end
	return table.concat(list, " ")
end

for _, kind in { "none", "Classic", "ProportionsNormal", "ProportionsSlender", "Odd" } do
	for _, other in { "none", "ProportionsNormal", "ProportionsSlender" } do
		local m, h = body()
		local handles = {}
		for _, p in m:GetChildren() do
			if p:IsA("BasePart") then
				p.OriginalSize.Value = V(1, 1, 1)
				tag(p, kind)
				if table.find(SIDE, p.Name) then
					local a, handle = hat("T" .. p.Name)
					handle["T" .. p.Name]:Clone().Parent = p
					tag(handle, other)
					a.Parent = m
					handles[p.Name] = handle
				end
			end
		end
		for _, at in { { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0.4, 0.7 }, { 1.5, -0.5 } } do
			T(`scale {kind} wearing {other} at {at[1]} {at[2]}`, function()
				h.BodyTypeScale.Value, h.BodyProportionScale.Value = at[1], at[2]
				local list = {}
				for _, name in SIDE do
					table.insert(list, `{name} {v3(m[name].Size)} {v3(handles[name].Size)}`)
				end
				return table.concat(list, " ")
			end)
		end
		m:Destroy()
	end
end

local function change(name, fn, parent)
	T("change " .. name, function()
		local m, h = body(R15, parent)
		local log = {}
		h:GetPropertyChangedSignal("HipHeight"):Connect(function()
			table.insert(log, "hip")
		end)
		local seen = fn(m, h, log)
		task.wait()
		local answer = `{sizes(m)} | {v3(m.UpperTorso.NeckRigAttachment.Position)} {v3(m.HumanoidRootPart.RootRigAttachment.Position)} | {table.concat(log, " ")} {seen or ""}`
		m:Destroy()
		return answer
	end)
end
for _, name in { "BodyHeightScale", "BodyWidthScale", "BodyDepthScale", "HeadScale", "BodyTypeScale", "BodyProportionScale" } do
	for _, value in { 0.7, 1.3, 5 } do
		change(`{name} to {value}`, function(_, h) h[name].Value = value end)
	end
	change(name .. " destroyed", function(_, h) h[name].Value = 0.5 h[name]:Destroy() end)
	change(name .. " renamed", function(_, h) h[name].Value = 0.5 h[name].Name = "x" h.x.Value = 2 end)
	change(name .. " renamed and back", function(_, h) h[name].Name = "x" h.x.Value = 2 h.x.Name = name end)
	change(name .. " replaced", function(_, h) h[name]:Destroy() local v = Instance.new("NumberValue") v.Name, v.Value, v.Parent = name, 0.5, h end)
	change(name .. " as an IntValue", function(_, h) h[name]:Destroy() local v = Instance.new("IntValue") v.Name, v.Value, v.Parent = name, 2, h end)
end
change("nothing", function() end)
change("a hip in the world", function(_, h) h.HipHeight = 3 end)
change("a hip, then the same scale", function(_, h) h.HipHeight = 3 h.HeadScale.Value = 1 end)
change("a hip, then a scale", function(_, h) h.HipHeight = 3 h.HeadScale.Value = 1.1 end)
change("a hip, then scaling again", function(_, h) h.HipHeight = 3 h.AutomaticScalingEnabled = false h.AutomaticScalingEnabled = true end)
change("a scale with scaling off", function(_, h) h.AutomaticScalingEnabled = false h.BodyHeightScale.Value = 1.3 end)
change("a scale with scaling off, then on", function(_, h) h.AutomaticScalingEnabled = false h.BodyHeightScale.Value = 1.3 h.AutomaticScalingEnabled = true end)
change("a scale in ReplicatedStorage", function(_, h) h.BodyHeightScale.Value = 1.3 end, game.ReplicatedStorage)
change("a scale outside, then in", function(m, h) h.HipHeight = 3 h.BodyHeightScale.Value = 1.3 m.Parent = workspace end, false)
change("a hip outside, then in", function(m, h) h.HipHeight = 3 m.Parent = workspace end, false)
change("a hip outside with scaling off, then in", function(m, h) h.HipHeight = 3 h.AutomaticScalingEnabled = false m.Parent = workspace end, false)
change("no values outside, then in", function(m, h) h.HipHeight = 3 for _, v in h:GetChildren() do if v:IsA("NumberValue") then v:Destroy() end end m.Parent = workspace end, false)
change("into a folder", function(m, h) h.HipHeight = 3 local f = Instance.new("Folder", workspace) m.Parent = f m.Parent = workspace f:Destroy() end)
change("a part's size", function(m) m.LeftFoot.Size = V(2, 2, 2) end)
change("a part's size, then a scale", function(m, h) m.LeftFoot.Size = V(2, 2, 2) h.HeadScale.Value = 1.1 end)
change("a part's OriginalSize", function(m) m.LeftFoot.OriginalSize.Value = V(1, 0.6, 1) end)
change("a longer foot", function(m, h) m.LeftFoot.OriginalSize.Value = V(1, 0.6, 1) h.HeadScale.Value = 1.1 end)
change("a longer shin", function(m, h) m.LeftLowerLeg.LeftKneeRigAttachment.OriginalPosition.Value = V(0, 1, 0) h.HeadScale.Value = 1.1 end)
change("a shin of another kind", function(m, h) tag(m.LeftLowerLeg, "ProportionsNormal") h.HeadScale.Value = 1.1 end)
change("no OriginalSize", function(m, h) for _, o in m:GetDescendants() do if o.Name == "OriginalSize" then o:Destroy() end end h.HeadScale.Value = 1.1 return v3(m.LeftFoot.OriginalSize.Value) end)
change("no OriginalPosition", function(m, h) for _, o in m:GetDescendants() do if o.Name == "OriginalPosition" then o:Destroy() end end h.HeadScale.Value = 1.1 return v3(m.LeftFoot.LeftAnkleRigAttachment.OriginalPosition.Value) end)
change("another part", function(m, h) local p = Instance.new("Part") p.Name, p.Size, p.Anchored, p.Parent = "Extra", V(1, 1, 1), true, m h.BodyWidthScale.Value = 2 return v3(p.Size) .. " " .. #p:GetChildren() end)
change("no foot", function(m, h) m.RightFoot:Destroy() h.BodyHeightScale.Value = 1.3 end)
change("no feet", function(m, h) m.RightFoot:Destroy() m.LeftFoot:Destroy() h.BodyHeightScale.Value = 1.3 end)
change("no thighs", function(m, h) m.RightUpperLeg:Destroy() m.LeftUpperLeg:Destroy() h.BodyHeightScale.Value = 1.3 end)
change("no lower torso", function(m, h) m.LowerTorso:Destroy() h.BodyHeightScale.Value = 1.3 end)
change("no root attachment", function(m, h) m.LowerTorso.RootRigAttachment:Destroy() h.BodyHeightScale.Value = 1.3 end)
change("ScaleTo", function(m, h) m:ScaleTo(2) return h.BodyHeightScale.Value .. " " .. h.HeadScale.Value .. " " .. h.BodyTypeScale.Value .. " " .. v3(m.LeftFoot.OriginalSize.Value) end)
change("ScaleTo, then a scale", function(m, h) m:ScaleTo(2) h.BodyHeightScale.Value = 1.2 return m:GetScale() end)
change("a clone in ReplicatedStorage", function(m, h) local c = m:Clone() c.Humanoid.HipHeight = 3 c.Humanoid.BodyHeightScale.Value = 1.3 c.Parent = game.ReplicatedStorage local before = sizes(c) c.Parent = workspace local after = sizes(c) c:Destroy() return before .. " / " .. after end)

-- Accessories: their joint, the place of the Handle and what it holds.
local function wearing(name, kind, fn)
	T(`{kind.Name} {name}`, function()
		local m, h = body(kind)
		local log = {}
		local function note(handle, label)
			local kids = {}
			for _, c in handle:GetChildren() do
				if not c:IsA("TouchTransmitter") then
					table.insert(kids, c.Name)
				end
			end
			table.insert(log, `{label or ""} [{joints(m, handle)}] {v3(m.HumanoidRootPart.CFrame:PointToObjectSpace(handle.Position))} {v3(handle.Size)} {table.concat(kids, ",")}`)
		end
		fn(m, h, note)
		m:Destroy()
		for _, o in workspace:GetChildren() do
			if o:IsA("Accoutrement") then
				o:Destroy()
			end
		end
		return table.concat(log, " | ")
	end)
end
for _, kind in { R15, R6 } do
	for _, at in { "HatAttachment", "NeckAttachment", "LeftShoulderAttachment", "WaistBackAttachment", "RightGripAttachment", "BodyFrontAttachment", "Nope", false } do
		for _, class in { "Accessory", "Hat" } do
			wearing(`{class} at {at}`, kind, function(m, _, note)
				local a, handle = hat(at or nil, class)
				a.Parent = m
				note(handle)
			end)
		end
	end
	wearing("AddAccessory", kind, function(m, h, note) local a, handle = hat("HatAttachment") h:AddAccessory(a) note(handle) h:AddAccessory(a) note(handle, "again") end)
	wearing("AttachmentPoint", kind, function(m, _, note) local a, handle = hat() a.AttachmentPoint = CFrame.new(0, 0.3, 0) a.Parent = m note(handle) end)
	wearing("a renamed Handle", kind, function(m, _, note) local a, handle = hat("HatAttachment") handle.Name = "Other" a.Parent = m note(handle) handle.Name = "Handle" note(handle, "back") end)
	wearing("a Handle that comes late", kind, function(m, _, note) local a, handle = hat("HatAttachment") handle.Parent = nil a.Parent = m handle.Parent = a note(handle) end)
	wearing("a Handle taken out", kind, function(m, _, note) local a, handle = hat("HatAttachment") a.Parent = m handle.Parent = nil note(handle) end)
	wearing("a mesh", kind, function(m, _, note)
		local a, handle = hat("HatAttachment")
		local mesh, inner = Instance.new("SpecialMesh"), Instance.new("Attachment")
		mesh.MeshType, mesh.Offset, mesh.Parent = Enum.MeshType.FileMesh, V(0, 0.1, 0), handle
		inner.Position, inner.Parent = V(1, 1, 1), handle.HatAttachment
		a.Parent = m
		note(handle, `{v3(mesh.Scale)} {v3(mesh.Offset)} {v3(inner.Position)}`)
	end)
	wearing("in a folder", kind, function(m, _, note) local a, handle = hat("HatAttachment") local f = Instance.new("Folder", m) a.Parent = f note(handle) end)
	wearing("a clone", kind, function(m, _, note) local a, handle = hat("HatAttachment") a.Parent = m local c = m:Clone() note(c.Hat.Handle, "outside") c:Destroy() end)
	wearing("on a body in ReplicatedStorage", kind, function(m, _, note) m.Parent = game.ReplicatedStorage local a, handle = hat("HatAttachment") a.Parent = m note(handle) end)
	wearing("on a body outside", kind, function(m, h, note) m.Parent = nil local a, handle = hat("HatAttachment") h:AddAccessory(a) note(handle) handle.Position = V(0, 0, 0) m.Parent = workspace note(handle, "in") end)
	wearing("a scaled body", kind, function(m, h, note)
		local v = h:FindFirstChild("BodyWidthScale") or Instance.new("NumberValue", h)
		v.Name, v.Value = "BodyWidthScale", 1.4
		local a, handle = hat("LeftShoulderAttachment")
		a.Parent = m
		note(handle)
		v.Value = 0.8
		task.wait()
		note(handle, "thinner")
		a.Parent = workspace
		note(handle, "off")
	end)
	wearing("a model without a Humanoid", kind, function(m, h, note) h.Parent = nil local a, handle = hat("HatAttachment") a.Parent = m note(handle) h.Parent = m note(handle, "with one") end)
end
for _, where in { "workspace", "a folder", "ReplicatedStorage", "nil" } do
	wearing("off to " .. where, R15, function(m, _, note)
		local a, handle = hat("HatAttachment")
		a.Parent = m
		local f = Instance.new("Folder", workspace)
		a.Parent = if where == "workspace" then workspace elseif where == "a folder" then f elseif where == "nil" then nil else game.ReplicatedStorage
		note(handle)
		a:Destroy()
		f:Destroy()
	end)
	wearing("unmatched off to " .. where, R15, function(m, _, note)
		local a, handle = hat()
		a.Parent = m
		note(handle)
		local f = Instance.new("Folder", workspace)
		a.Parent = if where == "workspace" then workspace elseif where == "a folder" then f elseif where == "nil" then nil else game.ReplicatedStorage
		note(handle)
		a:Destroy()
		f:Destroy()
	end)
end
