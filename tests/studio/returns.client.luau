-- The client's side of returns.luau.
local RS = game:GetService("ReplicatedStorage")
local ask = RS:WaitForChild("Ask")
local last, log, on = os.clock(), {}, false
local function path(o) local s = o.Name while o.Parent and o.Parent ~= workspace and o.Parent ~= game do o = o.Parent s = o.Name .. "." .. s end return s end
workspace.DescendantAdded:Connect(function(o) last = os.clock() if on then table.insert(log, "+" .. path(o) .. "(" .. #o:GetChildren() .. ")") end end)
workspace.DescendantRemoving:Connect(function(o) last = os.clock() if on then table.insert(log, "-" .. path(o)) end end)
local function quiet() local t = os.clock() last = t while os.clock() - last < 0.4 and os.clock() - t < 10 do task.wait(0.05) end end
local function tree(o)
	local s, kids = {}, o:GetChildren()
	table.sort(kids, function(a, b) return a.Name < b.Name end)
	for _, k in kids do table.insert(s, tree(k)) end
	return o.Name .. (if #s > 0 then "{" .. table.concat(s, " ") .. "}" else "")
end
local kept, names = {}, {}
local commands = {
	watch = function() on = true return "" end,
	log = function()
		quiet() local l = {}
		for _, e in log do if string.find(e, "Back") or string.find(e, "Other") or string.find(e, "Kinds.Player") or string.find(e, "^~") then table.insert(l, e) end end
		log = {} return table.concat(l, " ")
	end,
	tree = function(name) quiet() return tree(workspace[name]) end,
	each = function(name) quiet() return tree(workspace[name]) end,
	meddle = function()
		for _, p in workspace.Back:GetChildren() do
			kept[p.Name] = p table.insert(names, p.Name)
			local n = p.Name
			p.AncestryChanged:Connect(function(o, to) table.insert(log, "~" .. n .. ">" .. (if to then to.Name else "nil")) end)
			p.Destroying:Connect(function() table.insert(log, "~!" .. n) end)
		end
		table.sort(names)
		kept.props.Transparency = 0.5 kept.props.Color = Color3.new(0, 1, 0) kept.props.value.Value = "mine" kept.props.Position += Vector3.new(0, 5, 0)
		kept.renamed.Name = "other name" kept.moved.Parent = workspace.Other kept.nilled.Parent = nil kept.destroyed:Destroy()
		kept.attr:SetAttribute("N", 7) kept.attr:SetAttribute("Mine", 1) kept.attr:AddTag("mine")
		kept.child.kid:Destroy() local f = Instance.new("Folder") f.Name = "mine" f.Parent = kept.child local g = Instance.new("Folder") g.Name = "deep" g.Parent = kept.child.value
		return ""
	end,
	back = function()
		quiet() local s = {}
		for _, n in names do
			local p = kept[n]
			local now = workspace.Back:FindFirstChild(p.Name)
			table.insert(s, string.format("%s: %s in %s, %s, N %s Mine %s tag %s, value %s, trans %.1f green %.1f y %.0f", n, tree(p), if p.Parent then p.Parent.Name else "nil", if now == p then "same" elseif now then "another" else "none", tostring(p:GetAttribute("N")), tostring(p:GetAttribute("Mine")), tostring(p:HasTag("mine")), if p:FindFirstChild("value") then p.value.Value else "-", p.Transparency, p.Color.G, p.Position.Y))
		end
		return table.concat(s, "; ")
	end,
}
ask.OnClientInvoke = function(cmd, ...) return commands[cmd](...) end
RS:WaitForChild("Ready"):FireServer()
