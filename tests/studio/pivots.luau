-- Where models pivot after TranslateBy, MoveTo, PivotTo and ScaleTo.
local ground = part{ Size = V(200, 4, 200), CFrame = CFrame.new(0, -2, 0), Anchored = true, Parent = workspace }
ground.Parent = workspace
local function s(c)
	local x, y, z = c:ToOrientation()
	return string.format("%.2f %.2f %.2f yaw %.1f", c.X, c.Y, c.Z, math.deg(y))
end
local function show(m)
	local a = {}
	for _, p in m:GetChildren() do if p:IsA("BasePart") then table.insert(a, s(p.CFrame)) end end
	local at, size = m:GetBoundingBox()
	return s(m:GetPivot()), s(m.WorldPivot), table.concat(a, " ; "), s(at), string.format("%.2f %.2f %.2f", size.X, size.Y, size.Z)
end
local function model(kind, root)
	local m = Instance.new("Model")
	local a = part{ Name = "A", Size = V(4, 2, 1), CFrame = CFrame.new(3, 25, 2) * CFrame.Angles(0, .5, 0), Anchored = true, Parent = m }
	local b = part{ Name = root and "HumanoidRootPart" or "B", Size = V(2, 2, 8), CFrame = CFrame.new(-1, 26, -2) * CFrame.Angles(0, .5, 0), Anchored = true, Parent = m }
	a.Parent = m b.Parent = m
	if kind == "set" then m.WorldPivot = CFrame.new(1, 28, 9) * CFrame.Angles(0, 1, 0)
	elseif kind == "primary" then m.PrimaryPart = b
	elseif kind == "offset" then b.PivotOffset = CFrame.new(1, 2, 3) * CFrame.Angles(0, .3, 0) m.PrimaryPart = b
	elseif kind == "both" then m.WorldPivot = CFrame.new(1, 28, 9) m.PrimaryPart = b
	elseif kind == "turned" then b.PivotOffset = CFrame.new(1, 2, 3) * CFrame.Angles(0, .3, 0) m.WorldPivot = CFrame.new(1, 28, 9) * CFrame.Angles(0, 1, 0) m.PrimaryPart = b
	elseif kind == "empty" then a:Destroy() b:Destroy()
	elseif kind == "emptySet" then a:Destroy() b:Destroy() m.WorldPivot = CFrame.new(1, 28, 9) end
	return m
end
for _, kind in { "new", "set", "primary", "offset", "both", "turned", "empty", "emptySet" } do
	for _, place in { "workspace", "nowhere" } do
		local function go(name, fn)
			local m = model(kind)
			m.Parent = if place == "workspace" then workspace else nil
			T(`{kind} {place} {name}`, function() fn(m) return show(m) end)
			m:Destroy()
		end
		go("made", function() end)
		go("TranslateBy", function(m) m:TranslateBy(V(5, 6, 7)) end)
		go("MoveTo", function(m) m:MoveTo(V(50, 40, 10)) end)
		go("MoveTo twice", function(m) m:MoveTo(V(50, 40, 10)) m:MoveTo(V(30, 60, 10)) end)
		go("MoveTo, part moved", function(m) m:MoveTo(V(50, 40, 10)) local p = m:FindFirstChildWhichIsA("BasePart") if p then p.CFrame += V(8, 0, 0) end end)
		go("PivotTo, part moved", function(m) m:PivotTo(CFrame.new(50, 40, 10)) local p = m:FindFirstChildWhichIsA("BasePart") if p then p.CFrame += V(8, 0, 0) end end)
		go("MoveTo ground", function(m) m:MoveTo(V(50, 0, 10)) end)
		go("ScaleTo", function(m) m:ScaleTo(2) end)
		go("ScaleTo, part moved", function(m) m:ScaleTo(2) local p = m:FindFirstChildWhichIsA("BasePart") if p then p.CFrame += V(8, 0, 0) end end)
		go("PivotTo, TranslateBy", function(m) m:PivotTo(CFrame.new(50, 40, 10)) m:TranslateBy(V(1, 2, 3)) end)
		go("clone", function(m) m:TranslateBy(V(1, 2, 3)) local c = m:Clone() for _, p in m:GetChildren() do p:Destroy() end for _, p in c:GetChildren() do p.Parent = m end end)
	end
end
local m = model("new", true) m.Parent = workspace m:MoveTo(V(50, 40, 10)) P("root part MoveTo", show(m)) m:Destroy()
local m = model("turned") m.Parent = workspace m.PrimaryPart = nil P("primary cleared", show(m)) m:Destroy()
m = model("turned") m.Parent = workspace m.B.Parent = workspace P("primary left", show(m)) m:Destroy() workspace.B:Destroy()
m = model("turned") m.Parent = workspace m.B:Destroy() P("primary destroyed", show(m)) m:Destroy()
m = model("new") m.Parent = workspace m.PrimaryPart = m.A P("primary given", show(m)) m.PrimaryPart = nil P("and taken", show(m)) m:Destroy()
