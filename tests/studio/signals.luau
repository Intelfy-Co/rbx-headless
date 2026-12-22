local RS = game:GetService("RunService")
T("stages", function()
	local log, on, cs = {}, true, {}
	for _, n in { "PreAnimation", "Stepped", "PreSimulation", "PostSimulation", "Heartbeat" } do
		table.insert(cs, (RS :: any)[n]:Connect(function()
			if not on then return end
			table.insert(log, n)
			task.defer(function() table.insert(log, "d" .. n) end)
			task.delay(0, function() table.insert(log, "l" .. n) end)
			task.spawn(function() task.wait() table.insert(log, "w" .. n) end)
		end))
	end
	task.wait() table.insert(log, "W") task.defer(function() table.insert(log, "dW") end) task.wait() table.insert(log, "W") task.wait() table.insert(log, "W")
	on = false for _, c in cs do c:Disconnect() end
	return table.concat(log, ",")
end)
T("waits order", function()
	local log = {}
	task.delay(0, function() table.insert(log, "a") end) task.spawn(function() task.wait() table.insert(log, "b") end) task.delay(0.001, function() table.insert(log, "c") end) task.spawn(function() task.wait(0.02) table.insert(log, "e") end) task.delay(0.01, function() table.insert(log, "f") end) task.defer(function() table.insert(log, "g") task.defer(function() table.insert(log, "h") end) task.wait() table.insert(log, "i") end)
	task.wait(0.1) return table.concat(log, ",")
end)
T("conn after destroy", function()
	local f = Instance.new("Folder") local e = Instance.new("BindableEvent") local n = 0
	local a, b = f.ChildAdded:Connect(function() end), e.Event:Connect(function() n += 1 end)
	f:Destroy() e:Destroy() e:Fire() task.wait()
	local c = e.Event:Connect(function() n += 10 end) e:Fire() task.wait()
	local d = f.Changed:Connect(function() n += 100 end) f.Name = "z" task.wait()
	return a.Connected, b.Connected, n, c.Connected, d.Connected
end)
T("queued disconnect", function()
	local e, log = Instance.new("BindableEvent"), {}
	local c = e.Event:Connect(function(x) table.insert(log, x) end) e:Fire(1) c:Disconnect() e:Fire(2)
	local o = e.Event:Once(function(x) table.insert(log, "o" .. x) end) e:Fire(3) e:Fire(4)
	local d = e.Event:Connect(function(x) table.insert(log, "d" .. x) end) e:Fire(5) e:Destroy()
	table.insert(log, tostring(d.Connected) .. tostring(o.Connected)) task.wait() return table.concat(log, ",")
end)
T("depth", function()
	local e, n = Instance.new("BindableEvent"), 0
	e.Event:Connect(function() n += 1 if n < 5000 then e:Fire() end end) e:Fire() task.wait(0.2) local a = n
	local m = 0 local function again() m += 1 if m < 5000 then task.defer(again) end end task.defer(again) task.wait(0.2)
	local f, k = Instance.new("Folder"), 0 f.Changed:Connect(function() k += 1 if k < 5000 then f.Name = "n" .. k end end) f.Name = "q" task.wait(0.2)
	local r, q = Instance.new("BindableEvent"), 0 r.Event:Connect(function() q += 1 if q < 5000 then task.defer(function() r:Fire() end) end end) r:Fire() task.wait(0.5)
	return a, m, k, q
end)
T("logs", function() local s = {} for _, l in game:GetService("LogService"):GetLogHistory() do if string.find(l.message, "aximum") or string.find(l.message, "re%-entr") then table.insert(s, l.message) end end return s[1], s[2], s[3], s[4], #s end)
T("handler destroys", function()
	local f, log = Instance.new("Folder"), {}
	f.ChildAdded:Connect(function() table.insert(log, "1") end) f.ChildAdded:Connect(function() table.insert(log, "2") f:Destroy() end)
	Instance.new("Part").Parent = f task.wait() return table.concat(log, ",")
end)
T("handler reparents", function()
	local f, log = Instance.new("Folder"), {} local p = Instance.new("Part")
	f.ChildAdded:Connect(function(c) table.insert(log, "1" .. tostring(c.Parent)) end) f.ChildAdded:Connect(function(c) table.insert(log, "2" .. tostring(c.Parent)) task.defer(function() c:Destroy() end) end) f.ChildAdded:Connect(function(c) table.insert(log, "3") pcall(function() c.Parent = nil end) end)
	f.ChildRemoved:Connect(function() table.insert(log, "R") end)
	p.Parent = f task.wait() return table.concat(log, ",")
end)
T("wait ret", function() local e = Instance.new("BindableEvent") task.delay(0.05, function() e:Fire(1, nil, { 2 }) end) local r = table.pack(e.Event:Wait()) return r.n, r[1], r[3][1] end)
T("attrs", function()
	local log, f = {}, Instance.new("Folder") f.Changed:Connect(function(k) table.insert(log, "C" .. k) end) f.AttributeChanged:Connect(function(k) table.insert(log, "A" .. k) end) f:GetAttributeChangedSignal("x"):Connect(function() table.insert(log, "x" .. tostring(f:GetAttribute("x"))) end)
	f:SetAttribute("x", 1) f:SetAttribute("x", 2) f:AddTag("t") f:SetAttribute("y", 1) f:SetAttribute("x", nil) task.wait() return table.concat(log, ",")
end)
T("changed gui", function()
	local log, f = {}, Instance.new("Frame") f.Changed:Connect(function(k) table.insert(log, k) end)
	for _, w in { { "Position", UDim2.fromOffset(1, 1) }, { "Size", UDim2.fromOffset(9, 9) }, { "Visible", false }, { "BackgroundColor3", Color3.new(1, 0, 0) }, { "BorderColor3", Color3.new(1, 0, 0) }, { "Rotation", 5 }, { "ZIndex", 4 }, { "BackgroundTransparency", 1 } } do (f :: any)[w[1]] = w[2] table.insert(log, "|") end
	local t: any = Instance.new("TextLabel") t.Changed:Connect(function(k) table.insert(log, k) end) t.Text = "hi" table.insert(log, "|") t.TextSize = 20 table.insert(log, "|") t.Font = Enum.Font.Arial table.insert(log, "|") t.TextColor3 = Color3.new(1, 0, 0) table.insert(log, "|") t.TextScaled = true table.insert(log, "|") t.RichText = true
	task.wait() return table.concat(log, ",")
end)
T("changed misc", function()
	local log = {}
	local function go(class, writes) local o: any = Instance.new(class) table.insert(log, "[" .. class .. "]") o.Changed:Connect(function(k) table.insert(log, tostring(k)) end) for _, w in writes do o[w[1]] = w[2] task.wait() table.insert(log, "|") end return o end
	go("Humanoid", { { "JumpPower", 20 }, { "JumpHeight", 3 }, { "UseJumpPower", false }, { "HipHeight", 3 }, { "Sit", true }, { "DisplayName", "x" }, { "PlatformStand", true }, { "AutoRotate", false } })
	go("PointLight", { { "Color", Color3.new(1, 0, 0) }, { "Range", 3 }, { "Range", 100 }, { "Brightness", 2 } }) go("Attachment", { { "Position", V(1, 1, 1) }, { "CFrame", CFrame.new(2, 2, 2) }, { "Orientation", V(0, 90, 0) }, { "Axis", V(0, 1, 0) }, { "Visible", true } })
	go("Model", { { "PrimaryPart", Instance.new("Part") }, { "WorldPivot", CFrame.new(1, 1, 1) } }) go("Weld", { { "C0", CFrame.new(1, 1, 1) }, { "Part0", workspace.Baseplate }, { "Enabled", false } }) go("Sound", { { "SoundId", "rbxassetid://1" }, { "Volume", 1 }, { "TimePosition", 1 }, { "Looped", true }, { "Pitch", 2 }, { "PlaybackSpeed", 3 }, { "Playing", true } })
	go("Decal", { { "Texture", "rbxassetid://1" }, { "Transparency", 1 }, { "Color3", Color3.new(1, 0, 0) } }) go("Tool", { { "Grip", CFrame.new(1, 1, 1) }, { "GripPos", V(2, 2, 2) }, { "Enabled", false }, { "ToolTip", "x" } }) go("Camera", { { "CFrame", CFrame.new(1, 1, 1) }, { "FieldOfView", 50 }, { "CameraType", Enum.CameraType.Scriptable } })
	go("Team", { { "TeamColor", BrickColor.new("Really red") } }) go("SpawnLocation", { { "TeamColor", BrickColor.new("Really red") } }) go("ObjectValue", { { "Value", workspace } }) go("NumberValue", { { "Value", 3 } }) go("Script", { { "Disabled", true }, { "Enabled", true } }) go("Beam", { { "Width0", 3 } }) go("ScreenGui", { { "Enabled", false } }) go("BoolValue", { { "Value", true } }) go("BillboardGui", { { "Size", UDim2.fromOffset(1, 1) }, { "MaxDistance", 5 } }) go("ParticleEmitter", { { "Rate", 5 }, { "Enabled", false } }) go("Highlight", { { "FillColor", Color3.new() } })
	return table.concat(log, ",")
end)
T("lighting changed", function() local log, l = {}, game:GetService("Lighting") local c = l.Changed:Connect(function(k) table.insert(log, k) end) local d = l.LightingChanged:Connect(function(k) table.insert(log, "L" .. tostring(k)) end) for _, w in { { "ClockTime", 5 }, { "TimeOfDay", "06:00:00" }, { "Ambient", Color3.new(1, 0, 0) }, { "Brightness", 4 }, { "FogEnd", 50 }, { "GeographicLatitude", 20 } } do (l :: any)[w[1]] = w[2] task.wait() table.insert(log, "|") end l:SetMinutesAfterMidnight(50) task.wait() c:Disconnect() d:Disconnect() return table.concat(log, ",") end)
T("workspace changed", function() local log = {} local w: any = workspace local c = w.Changed:Connect(function(k) if k ~= "DistributedGameTime" then table.insert(log, k) end end) w.Gravity = 50 w.Gravity = 196.2 w.Name = "W" w.Name = "Workspace" w.GlobalWind = V(1, 0, 0) w.GlobalWind = V(0, 0, 0) task.wait() c:Disconnect() return table.concat(log, ",") end)
T("vectors of parts", function() local p = Instance.new("Part") p.CFrame = CFrame.new(1, 2, 3) * CFrame.Angles(0.3, 0.2, 0.1) return p.Orientation, p.Rotation, p.CFrame:ToEulerAnglesXYZ() end)
T("angles", function() local r = {} for i, a in { { 0.1, 0.2, 0.3 }, { 1, 2, 3 }, { -0.5, 0.7, 2.2 } } do for _, f in { CFrame.Angles, CFrame.fromEulerAnglesYXZ, CFrame.fromOrientation } do local t = { f(a[1], a[2], a[3]):GetComponents() } for j = 4, 12 do t[j] = string.format("%.9g", t[j]) end table.insert(r, table.concat(t, " ", 4)) end end return table.concat(r, " / ") end)
T("axisangle", function() local r = {} for _, c in { CFrame.fromAxisAngle(V(1, 2, 3), 0.7), CFrame.lookAt(V(1, 2, 3), V(4, 6, 9)), CFrame.new(1, 2, 3, 0.1, 0.2, 0.3, 0.9), CFrame.Angles(1, 2, 3) * CFrame.new(1, 2, 3) * CFrame.Angles(0.1, 0.2, 0.3), CFrame.Angles(1, 2, 3):Lerp(CFrame.Angles(0, 1, 0), 0.3), (CFrame.new(5, 5, 5) * CFrame.Angles(1, 2, 3)):Inverse() } do local t = { c:GetComponents() } for j = 1, 12 do t[j] = string.format("%.9g", t[j]) end table.insert(r, table.concat(t, " ")) end return table.concat(r, " / ") end)
T("unitvec", function() local r, o = Random.new(42), {} for _ = 1, 6 do local u = r:NextUnitVector() table.insert(o, string.format("%.9g %.9g %.9g", u.X, u.Y, u.Z)) end return table.concat(o, " / ") end)
