-- ClickDetectors, tools, prompts and bound actions as a mouse and keys reach them. The
-- server tells what it hears after each step of the LocalScript.
local heard = {}
local function note(text)
	table.insert(heard, text)
end
local ask = Instance.new("RemoteFunction")
ask.Name = "Ask"
local told
local function listen(d)
	d.MouseClick:Connect(function(p, ...) note(`click {d.Parent.Name} {p.ClassName} {select("#", ...)}`) end)
	d.RightMouseClick:Connect(function(p) note(`right {d.Parent.Name}`) end)
	d.MouseHoverEnter:Connect(function(p) note(`enter {d.Parent.Name}`) end)
	d.MouseHoverLeave:Connect(function(p) note(`leave {d.Parent.Name}`) end)
end
workspace.DescendantAdded:Connect(function(d)
	if d:IsA("ClickDetector") then
		listen(d)
	end
end)
local function part(name, at, props, parent)
	local p = Instance.new("Part")
	p.Name, p.Anchored, p.Size, p.Position = name, true, Vector3.new(4, 4, 4), at
	for k, v in props or {} do
		(p :: any)[k] = v
	end
	p.Parent = parent or workspace
	return p
end
local function detector(p, reach)
	local d = Instance.new("ClickDetector")
	if reach then
		d.MaxActivationDistance = reach
	end
	d.Parent = p
	return d
end
local O = Vector3.new(0, 500, 0)
function ask.OnServerInvoke(p, what, a)
	if what == "tell" then
		told = a
		return
	elseif what == "heard" then
		local all = table.concat(heard, ", ")
		table.clear(heard)
		return all
	elseif what == "build" then
		-- In a row 30 studs from the camera, and the character beside it.
		detector(part("A", O + Vector3.new(-18, 0, -30)))
		detector(part("B", O + Vector3.new(-12, 0, -30)))
		local far = detector(part("Far", O + Vector3.new(-6, 0, -30)), 5)
		part("Plain", O + Vector3.new(0, 0, -30))
		local model = Instance.new("Model")
		model.Name = "Model"
		model.Parent = workspace
		part("Inner", O + Vector3.new(6, 0, -30), nil, model)
		detector(model)
		local both = part("Own", O + Vector3.new(12, 0, -30), nil, model)
		detector(both)
		local off = detector(part("Zero", O + Vector3.new(18, 0, -30)), 0)
		-- In front of others.
		detector(part("Behind", O + Vector3.new(-18, 10, -30)))
		part("Glass", O + Vector3.new(-18, 10, -25), { Transparency = 0.94 })
		detector(part("Behind2", O + Vector3.new(-12, 10, -30)))
		part("Clear", O + Vector3.new(-12, 10, -25), { Transparency = 0.95 })
		detector(part("Behind3", O + Vector3.new(-6, 10, -30)))
		part("Unasked", O + Vector3.new(-6, 10, -25), { CanCollide = false, CanQuery = false })
		detector(part("Behind4", O + Vector3.new(0, 10, -30)))
		part("Thin", O + Vector3.new(0, 10, -25), { CanCollide = false })
		detector(part("Unseen", O + Vector3.new(6, 10, -30), { Transparency = 1 }))
		p.Character:PivotTo(CFrame.new(O + Vector3.new(0, -8, -20)))
		p.Character.HumanoidRootPart.Anchored = true
	elseif what == "walk" then
		p.Character:PivotTo(CFrame.new(a))
	elseif what == "reach" then
		workspace[a[1]].ClickDetector.MaxActivationDistance = a[2]
	elseif what == "destroy" then
		workspace[a]:Destroy()
	elseif what == "tool" then
		local tool = Instance.new("Tool")
		tool.Name, tool.RequiresHandle = a.Name, false
		for k, v in a do
			(tool :: any)[k] = v
		end
		for _, e in { "Activated", "Deactivated", "Equipped", "Unequipped" } do
			(tool :: any)[e]:Connect(function(...) note(`{e} {tool.Name} {select("#", ...)}`) end)
		end
		tool.Parent = p.Backpack
	elseif what == "glasses" then
		-- See-through parts in front of others.
		for i, t in { 0.9, 0.94, 0.949, 0.95, 0.951, 0.96, 0.99, 1 } do
			local x = -22 + 6 * i
			detector(part("T" .. i, O + Vector3.new(x, 0, 40)), 100)
			part("G" .. i, O + Vector3.new(x * 0.75, 0, 30), { Size = Vector3.new(3.5, 3.5, 1), Transparency = t, CanCollide = false })
		end
	elseif what == "clearer" then
		workspace.G1.Transparency = a
	elseif what == "glass" then
		workspace.G1[a[1]] = a[2]
	elseif what == "relisten" then
		p.Character.One.Equipped:Connect(function(...) note(`late {select("#", ...)}`) end)
		note("listening")
	elseif what == "prompt" then
		local at = part(a.Name, O + a.At)
		local prompt = Instance.new("ProximityPrompt")
		for k, v in a.Set do
			(prompt :: any)[k] = v
		end
		for _, e in { "Triggered", "TriggerEnded", "PromptButtonHoldBegan", "PromptButtonHoldEnded" } do
			(prompt :: any)[e]:Connect(function(...) note(`{e} {a.Name} {select("#", ...)}`) end)
		end
		prompt.Parent = at
	elseif what == "set" then
		workspace[a[1]].ProximityPrompt[a[2]] = a[3]
	end
	return
end
ask.Parent = game.ReplicatedStorage
while not told do
	task.wait(0.1)
end
out = told:split("\n")
