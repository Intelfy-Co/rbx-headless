-- The order of GetChildren after children leave, move and are destroyed.
local function made(n, class) local f = Instance.new(class or "Folder") for i = 1, n do local c = Instance.new("Folder") c.Name = tostring(i) c.Parent = f end return f end
local function names(f) local t = {} for _, c in f:GetChildren() do table.insert(t, c.Name) end return table.concat(t, " ") end
for _, n in { 1, 2, 3, 5, 9, 16, 17, 20, 21, 33, 40, 100 } do
	for _, i in { 1, 2, n // 2 + 1, n - 1, n } do
		if i >= 1 and i <= n then
			local f = made(n) f:FindFirstChild(tostring(i)).Parent = nil
			P(`remove {i} of {n}`, names(f))
		end
	end
end
for _, how in { "Destroy", "Remove", "reparent", "clear one", "debris" } do
	local f = made(7) local o = f["3"] local g = Instance.new("Folder")
	if how == "Destroy" then o:Destroy() elseif how == "Remove" then o:Remove() elseif how == "reparent" then o.Parent = g elseif how == "clear one" then o:ClearAllChildren() else game:GetService("Debris"):AddItem(o, 0) task.wait(.2) end
	P("by " .. how, names(f))
end
do local f = made(8) f["2"]:Destroy() f["4"]:Destroy() P("two", names(f)) f["1"]:Destroy() P("three", names(f)) local c = Instance.new("Folder") c.Name = "new" c.Parent = f P("then one more", names(f)) end
do local f = made(6) local o = f["2"] o.Parent = nil o.Parent = f P("out and in", names(f)) o.Parent = f P("same parent again", names(f)) end
do local f = made(6) local o = f["2"] for i = 1, 3 do local c = o:Clone() c.Name = "c" .. i c.Parent = f end o:Destroy() P("split into three", names(f)) end
do local f = made(6) for _, c in f:GetChildren() do if tonumber(c.Name) % 2 == 0 then c:Destroy() end end P("evens destroyed", names(f)) end
do local f = made(6) local t = {} f.ChildRemoved:Connect(function(c) table.insert(t, c.Name) end) f:ClearAllChildren() task.wait() P("ClearAllChildren leaves", table.concat(t, " ")) end
do local f = made(6) local t = {} for _, c in f:GetChildren() do c.Destroying:Connect(function() table.insert(t, c.Name) end) end f:Destroy() task.wait() P("Destroy leaves", table.concat(t, " ")) end
do local f = made(5, "Model") f.Parent = workspace f["2"]:Destroy() P("in workspace", names(f)) P("clone of it", names(f:Clone())) local d = {} for _, x in f:GetDescendants() do table.insert(d, x.Name) end P("descendants", table.concat(d, " ")) f:Destroy() end
do local f = made(6) for i = 1, 6 do f[tostring(i)].Name = "x" f:GetChildren()[i]:SetAttribute("n", i) end f:GetChildren()[2]:Destroy() P("first of a name", f:FindFirstChild("x"):GetAttribute("n"), f.x:GetAttribute("n")) f:GetChildren()[1]:Destroy() P("first after the first left", f:FindFirstChild("x"):GetAttribute("n"), f:FindFirstChildOfClass("Folder"):GetAttribute("n"), f:FindFirstChildWhichIsA("Instance"):GetAttribute("n")) end
do local rng = Random.new(5) local f = made(30) for k = 1, 60 do local all = f:GetChildren() if #all > 0 and rng:NextNumber() < 0.55 then all[rng:NextInteger(1, #all)]:Destroy() else local c = Instance.new("Folder") c.Name = "n" .. k c.Parent = f end if k % 10 == 0 then P(`after {k} changes`, names(f)) end end end
do local f = made(5) local t = {} f.ChildRemoved:Connect(function(c) table.insert(t, c.Name .. ":" .. names(f)) end) f["2"].Parent = nil task.wait() P("order seen in ChildRemoved", t[1]) end
