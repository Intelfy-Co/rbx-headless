T("order2", function()
	local log, e = {}, Instance.new("BindableEvent")
	local c2
	e.Event:Connect(function(x) table.insert(log, "a" .. x) end)
	c2 = e.Event:Connect(function(x) table.insert(log, "b" .. x) end)
	e.Event:Connect(function(x)
		table.insert(log, "c" .. x)
		if x == 1 then
			c2:Disconnect()
			e.Event:Connect(function(y) table.insert(log, "n" .. y) end)
			e:Fire(2)
		end
	end)
	task.spawn(function() e.Event:Wait() table.insert(log, "w") end)
	e:Fire(1) table.insert(log, "|") e:Fire(3)
	task.wait()
	return table.concat(log, ",")
end)
T("order3", function()
	local log, f = {}, Instance.new("Folder")
	for i = 1, 3 do f.ChildAdded:Connect(function(c) table.insert(log, i .. c.Name) end) end
	for i = 1, 3 do f:GetPropertyChangedSignal("Name"):Connect(function() table.insert(log, "p" .. i) end) end
	for i = 1, 2 do f.Changed:Connect(function() table.insert(log, "C" .. i) end) end
	f.DescendantAdded:Connect(function(c) table.insert(log, "d" .. c.Name) end)
	local x = Instance.new("Folder") x.Name = "x" local y = Instance.new("Folder", x) y.Name = "y"
	for _, o in { x, y } do o.AncestryChanged:Connect(function(c, p) table.insert(log, "A" .. o.Name .. c.Name) end)
		o:GetPropertyChangedSignal("Parent"):Connect(function() table.insert(log, "P" .. o.Name) end) o.Changed:Connect(function(k) table.insert(log, "c" .. o.Name .. k) end) end
	x.Parent = f f.Name = "z" task.wait()
	return table.concat(log, ",")
end)
T("order4", function()
	local log, rs = {}, game:GetService("RunService")
	local cs = {}
	for i = 1, 3 do table.insert(cs, rs.Heartbeat:Connect(function() if #log < 40 then table.insert(log, "h" .. i) end end)) end
	for i = 1, 2 do table.insert(cs, rs.Stepped:Connect(function() if #log < 40 then table.insert(log, "s" .. i) end end)) end
	table.insert(cs, rs.PreSimulation:Connect(function() table.insert(log, "pre") end))
	table.insert(cs, rs.PostSimulation:Connect(function() table.insert(log, "post") end))
	table.insert(cs, rs.PreAnimation:Connect(function() table.insert(log, "anim") end))
	task.wait() table.insert(log, "W") task.wait() table.insert(log, "W")
	task.delay(0, function() table.insert(log, "delay0") end) task.defer(function() table.insert(log, "defer") end)
	task.wait() table.insert(log, "W")
	for _, c in cs do c:Disconnect() end
	return table.concat(log, ",")
end)
T("destroy tree", function()
	local log, function_ = {}, nil
	local m = Instance.new("Folder") m.Name = "M"
	local function mk(n, p) local o = Instance.new("Folder", p) o.Name = n return o end
	local a = mk("A", m) local b = mk("B", a) local c = mk("C", m) local d = mk("D", b)
	m.Parent = workspace
	local watch = { m, a, b, c, d }
	for _, o in watch do
		o.Destroying:Connect(function() table.insert(log, "D" .. o.Name .. ":" .. tostring(o.Parent)) end)
		o.AncestryChanged:Connect(function(x, p) table.insert(log, "A" .. o.Name .. ":" .. x.Name .. ":" .. tostring(p)) end)
		o.ChildRemoved:Connect(function(x) table.insert(log, "CR" .. o.Name .. ":" .. x.Name) end)
		o.DescendantRemoving:Connect(function(x) table.insert(log, "DR" .. o.Name .. ":" .. x.Name) end)
	end
	local w1 = workspace.DescendantRemoving:Connect(function(x) table.insert(log, "WDR:" .. x.Name) end)
	local w2 = workspace.ChildRemoved:Connect(function(x) table.insert(log, "WCR:" .. x.Name) end)
	m:Destroy()
	task.wait() w1:Disconnect() w2:Disconnect()
	return table.concat(log, ",")
end)
T("same writes", function()
	local log = {}
	local p = Instance.new("Part") p.Changed:Connect(function(k) table.insert(log, k) end)
	p.Name = "Part" p.Size = p.Size p.Transparency = 0 p.Color = p.Color p.CFrame = p.CFrame p.Anchored = false p.Material = Enum.Material.Plastic p.Parent = nil
	table.insert(log, "|") p.Position = V(1, 2, 3) table.insert(log, "|") p.CFrame = CFrame.new(4, 5, 6) table.insert(log, "|") p.Size = V(1, 1, 1) table.insert(log, "|") p.Color = Color3.new(1, 0, 0) table.insert(log, "|") p.BrickColor = BrickColor.new("Lime green") table.insert(log, "|") p.Orientation = V(0, 90, 0) table.insert(log, "|") p.Anchored = true table.insert(log, "|") p.Material = Enum.Material.Wood table.insert(log, "|") p.Shape = Enum.PartType.Ball
	table.insert(log, "|") p.Transparency = 0.5 table.insert(log, "|") p.AssemblyLinearVelocity = V(1, 0, 0) table.insert(log, "|") p.CustomPhysicalProperties = PhysicalProperties.new(1, 1, 1)
	task.wait()
	return table.concat(log, ",")
end)
T("hum changed", function()
	local log = {}
	local h = Instance.new("Humanoid") h.Changed:Connect(function(k) table.insert(log, k) end) h.HealthChanged:Connect(function(x) table.insert(log, "HC" .. x) end)
	h.Health = 50 h.Health = 50 table.insert(log, "|") h.MaxHealth = 40 table.insert(log, "|") h.WalkSpeed = 20 table.insert(log, "|") h:TakeDamage(10) h.Health = -5
	local v = Instance.new("IntValue") v.Changed:Connect(function(k) table.insert(log, "V" .. tostring(k)) end) v:GetPropertyChangedSignal("Value"):Connect(function() table.insert(log, "VP") end) v.Value = 5 v.Value = 5 v.Name = "q"
	task.wait() return table.concat(log, ",")
end)
-- Copies
local function keys(t) local s = {} for k, v in t do table.insert(s, typeof(k) .. ":" .. tostring(k) .. "=" .. typeof(v) .. ":" .. (type(v) == "table" and "t" or tostring(v))) end table.sort(s) return table.concat(s, ";") end
local bf = Instance.new("BindableFunction") bf.OnInvoke = function(...) return ... end
for name, t in {
	float = { [1.5] = 1, [2.7] = 2, [-1] = 3, [-2.5] = 4 }, zero = { [0] = 1, [1] = 2, [2] = 3 }, sparse = { [1] = 1, [3] = 3, [10] = 10 }, big = { [5] = 1 }, big2 = { [1e10] = 1 }, mixed = { 1, 2, x = 3, y = 4 }, mixed2 = { x = 1, [5] = 2 }, bool = { [true] = 1, [false] = 2 }, fn = { f = print, a = 1 }, thr = { t = coroutine.create(print), b = buffer.create(2) }, inst = { [workspace] = 1 }, enum = { [Enum.Material.Wood] = 1 }, nested = { a = { 1, 2, z = 3 }, b = { c = {} } }, vals = { a = V(1, 2, 3), b = CFrame.new(), c = Enum.Material.Wood, d = 1 / 0 }, tkey = { [{}] = 1 }, str = { ["1"] = 1, ["2"] = 2 },
	frozen = table.freeze({ 1 }), mt = setmetatable({ a = 1 }, { __index = { q = 1 }, __tostring = function() return "z" end }), nils = { 1, nil, 3, nil, 5 }, trail = { nil, 2 },
} do
	T("copy " .. name, function() local r = bf:Invoke(t) return keys(r), #r, table.isfrozen(r), r == t, getmetatable(r) end)
end
T("copy args", function() return select("#", bf:Invoke(1, nil, nil)), select("#", bf:Invoke()), select("#", bf:Invoke(nil)) end)
T("copy fn", function() local f = function() end return bf:Invoke(f) == f, bf:Invoke(newproxy == nil) end)
T("copy shared", function() local s = { 1 } local r = bf:Invoke({ s, s }) return r[1] == r[2] end)
T("copy meta err", function() local r = bf:Invoke(setmetatable({}, { __metatable = "locked" })) return getmetatable(r) end)
T("copy event", function() local e, g = Instance.new("BindableEvent"), nil e.Event:Connect(function(t) g = t end) local t = { 1, x = 2 } e:Fire(t) task.wait() return g == t, keys(g) end)
T("copy two", function() local e, a, b = Instance.new("BindableEvent"), nil, nil e.Event:Connect(function(t) a = t end) e.Event:Connect(function(t) b = t end) e:Fire({ 1 }) task.wait() return a == b end)
T("invoke err", function() local f = Instance.new("BindableFunction") f.OnInvoke = function() error("inner") end f:Invoke() end)
T("invoke err2", function() local f = Instance.new("BindableFunction") f.OnInvoke = function() error({ a = 1 }) end f:Invoke() end)
-- Model boxes
local function P2(size, cf, parent) local a = Instance.new("Part") a.Anchored = true a.Size = size a.CFrame = cf a.Parent = parent return a end
local R = CFrame.Angles(0, 1, 0)
for name, list in {
	two = { { V(2, 2, 2), CFrame.new() }, { V(4, 1, 1), CFrame.new(10, 0, 0) * R } },
	twoRev = { { V(4, 1, 1), CFrame.new(10, 0, 0) * R }, { V(2, 2, 2), CFrame.new() } },
	small = { { V(2, 2, 2), CFrame.new() }, { V(1, 1, 1), CFrame.new(10, 0, 0) * R } },
	smallRev = { { V(1, 1, 1), CFrame.new(10, 0, 0) * R }, { V(2, 2, 2), CFrame.new() } },
	one = { { V(2, 3, 4), CFrame.new(1, 1, 1) * R } },
	three = { { V(2, 2, 2), CFrame.new() }, { V(4, 1, 1), CFrame.new(10, 0, 0) * R }, { V(1, 1, 1), CFrame.new(0, 5, 0) * CFrame.Angles(0, 0, 0.5) } },
	wide = { { V(3, 1, 1), CFrame.new() }, { V(2, 2, 2), CFrame.new(10, 0, 0) * R } },
	none = {},
} do
	for _, where in { "nil", "ws" } do
		T("box " .. name .. " " .. where, function()
			local m = Instance.new("Model") for _, q in list do P2(q[1], q[2], m) end
			if where == "ws" then m.Parent = workspace end
			local cf, s = m:GetBoundingBox() local _, y = cf:ToOrientation()
			local pv = m:GetPivot() local _, py = pv:ToOrientation() local r = table.pack(cf.Position, y, s, m:GetExtentsSize(), pv.Position, py, m.WorldPivot.Position)
			m:Destroy() return table.unpack(r, 1, r.n)
		end)
	end
end
T("box nested", function() local m, n = Instance.new("Model"), Instance.new("Model") n.Parent = m P2(V(4, 1, 1), CFrame.new(10, 0, 0) * R, n) P2(V(2, 2, 2), CFrame.new(), m) local cf, s = m:GetBoundingBox() local _, y = cf:ToOrientation() return y, s end)
T("box pp", function() local m = Instance.new("Model") P2(V(4, 1, 1), CFrame.new(10, 0, 0) * R, m) local q = P2(V(2, 2, 2), CFrame.new() * CFrame.Angles(0, 0.3, 0), m) m.PrimaryPart = q local cf, s = m:GetBoundingBox() local _, y = cf:ToOrientation() return y, s, m:GetExtentsSize() end)
T("box wp", function() local m = Instance.new("Model") P2(V(4, 1, 1), CFrame.new(10, 0, 0) * R, m) m.WorldPivot = CFrame.Angles(0, 0.3, 0) local cf, s = m:GetBoundingBox() local _, y = cf:ToOrientation() return y, s, m:GetExtentsSize() end)
-- Physics
T("impulse2", function()
	local p = part { Position = V(0, 300, 0) } p:SetNetworkOwner(nil)
	p:ApplyImpulse(V(100, 0, 0)) local a = p.AssemblyLinearVelocity task.wait() local b = p.AssemblyLinearVelocity.X
	p:ApplyImpulse(V(100, 0, 0)) local c = p.AssemblyLinearVelocity.X p:ApplyAngularImpulse(V(0, 100, 0)) local d = p.AssemblyAngularVelocity.Y
	p.AssemblyLinearVelocity = V(5, 0, 0) local e = p.AssemblyLinearVelocity.X p:ApplyImpulse(V(100, 0, 0)) local f = p.AssemblyLinearVelocity.X
	local q = Instance.new("Part") q.Size = V(4, 4, 4) q:ApplyImpulse(V(100, 0, 0)) local g = q.AssemblyLinearVelocity.X
	local z = part { Position = V(0, 340, 0), Anchored = true } z:ApplyImpulse(V(100, 0, 0)) local h = z.AssemblyLinearVelocity.X
	local y = part { Position = V(0, 360, 0) } y:ApplyImpulse(V(100, 0, 0)) local i = y.AssemblyLinearVelocity.X task.wait() local j = y.AssemblyLinearVelocity.X
	p:Destroy() z:Destroy() y:Destroy()
	return a, b, c, d, e, f, g, h, i, j
end)
T("fall frames", function()
	local p = part { Position = V(0, 400, 0) } p:SetNetworkOwner(nil)
	local r = {}
	local c = game:GetService("RunService").Heartbeat:Connect(function(dt) if #r < 8 then table.insert(r, string.format("%.4f/%.3f/%.4f", 400 - p.Position.Y, -p.AssemblyLinearVelocity.Y, dt)) end end)
	task.wait(0.5) c:Disconnect() p:Destroy() return table.concat(r, " ")
end)
T("hinge2", function()
	local r = {}
	for i, cfg in { { 3, 1e9 }, { 10, 1e9 }, { 3, 2000 }, { 1, 1e5 } } do
		local a = part { Anchored = true, Position = V(i * 30, 500, 0) }
		local b = part { Position = V(i * 30, 500, 6), CanCollide = false }
		local x, y = Instance.new("Attachment", a), Instance.new("Attachment", b) y.Position = V(0, 0, -6)
		local h = Instance.new("HingeConstraint") h.Attachment0, h.Attachment1 = x, y h.ActuatorType = Enum.ActuatorType.Motor h.AngularVelocity = cfg[1] h.MotorMaxTorque = cfg[2] h.Parent = a
		b:SetNetworkOwner(nil) r[i] = { a, b, h }
	end
	local s = {}
	for _ = 1, 6 do task.wait(0.25) for i, q in r do table.insert(s, string.format("%.2f", q[2].AssemblyAngularVelocity.X)) end table.insert(s, "/") end
	for _, q in r do q[1]:Destroy() q[2]:Destroy() end
	return table.concat(s, " ")
end)
T("query flags", function()
	local n = {}
	local probe = part { Name = "P", Anchored = true, Size = V(20, 20, 20), Position = V(0, 600, 0) }
	for _, cc in { true, false } do for _, cq in { true, false } do for _, ct in { true, false } do
		local x = part { Name = "x", Anchored = true, Position = V(0, 600, 0), CanCollide = cc, CanQuery = cq, CanTouch = ct }
		local f = OverlapParams.new() f.FilterType = Enum.RaycastFilterType.Include f.FilterDescendantsInstances = { x }
		local rp = RaycastParams.new() rp.FilterType = Enum.RaycastFilterType.Include rp.FilterDescendantsInstances = { x }
		local function b(v) return v and "1" or "0" end
		table.insert(n, b(cc) .. b(cq) .. b(ct) .. "->" .. b(#workspace:GetPartsInPart(probe, f) > 0) .. b(#workspace:GetPartBoundsInBox(CFrame.new(0, 600, 0), V(1, 1, 1), f) > 0) .. b(#workspace:GetPartBoundsInRadius(V(0, 600, 0), 1, f) > 0) .. b(workspace:Raycast(V(0, 650, 0), V(0, -90, 0), rp)) .. b(workspace:Spherecast(V(0, 650, 0), 1, V(0, -90, 0), rp)) .. tostring(x.CanQuery))
		x:Destroy()
	end end end
	probe:Destroy() return table.concat(n, " ")
end)
T("touching", function()
	local a, b, c, d = part { Name = "a", Anchored = true, Position = V(0, 700, 0) }, part { Name = "b", Anchored = true, Position = V(0, 703, 0) }, part { Name = "c", Anchored = true, CanCollide = false, Position = V(3, 700, 0) }, part { Name = "d", Anchored = true, Position = V(0, 700, 4) }
	local function l(p) local s = {} for _, q in p:GetTouchingParts() do table.insert(s, q.Name) end return table.concat(s) end
	local r = table.pack(l(a), l(b), l(c), l(d))
	local cn = c.Touched:Connect(function() end) local r2 = l(c)
	for _, q in { a, b, c, d } do q:Destroy() end
	return r[1], r[2], r[3], r[4], r2
end)
T("bounce trace", function()
	local floor = part { Anchored = true, Size = V(100, 4, 100), Position = V(0, 100, 0) }
	local s = {}
	for i, q in { { Enum.PartType.Ball, 0, 124 }, { Enum.PartType.Ball, 1, 124 }, { Enum.PartType.Block, 0.5, 124 }, { Enum.PartType.Ball, 0.5, 109 }, { Enum.PartType.Ball, 0.5, 104.5 } } do
		local p = part { Position = V(-40 + i * 12, q[3], 0), Shape = q[1], CustomPhysicalProperties = PhysicalProperties.new(1, 0.3, q[2]) } p:SetNetworkOwner(nil)
		task.spawn(function()
			local tops, up, last, low = {}, false, p.Position.Y, 999
			for _ = 1, 240 do task.wait() local y = p.Position.Y low = math.min(low, y) if y > last + 1e-4 then up = true elseif up and y < last then up = false table.insert(tops, string.format("%.3f", last - 104)) end last = y end
			s[i] = table.concat(tops, " ", 1, math.min(#tops, 6)) .. " low " .. string.format("%.3f end %.4f", low - 104, last - 104) p:Destroy()
		end)
	end
	task.wait(5) floor:Destroy() return table.concat(s, " ; ")
end)
T("clock", function()
	local l, r = game:GetService("Lighting"), {}
	for _, v in { -1, 24, 25.5, 30, 48, 12.345, 23.9999 } do l.ClockTime = v table.insert(r, string.format("%.4f", l.ClockTime) .. "=" .. l.TimeOfDay) end
	for _, v in { "25:30", "7", "18:30:15", "-1:00", "abc", 5 } do local ok, e = pcall(function() (l :: any).TimeOfDay = v end) table.insert(r, tostring(ok) .. string.format("%.4f", l.ClockTime) .. "=" .. l.TimeOfDay .. (ok and "" or tostring(e))) end
	for _, v in { -60, 1500 } do l:SetMinutesAfterMidnight(v) table.insert(r, string.format("%.4f", l.ClockTime) .. "=" .. l:GetMinutesAfterMidnight()) end
	return table.concat(r, " ")
end)
for _, where in { "nil", "rs" } do
	local r: any, f: any = Instance.new("RemoteEvent"), Instance.new("RemoteFunction")
	if where == "rs" then r.Parent = game:GetService("ReplicatedStorage") f.Parent = r.Parent end
	T("rm FireServer " .. where, function() r:FireServer() end) T("rm FireClient nil " .. where, function() r:FireClient(nil) end) T("rm FireClient none " .. where, function() r:FireClient() end) T("rm FireClient part " .. where, function() r:FireClient(workspace) end) T("rm fn " .. where, function() r:FireAllClients(print) end) T("rm cyc " .. where, function() local t = {} t.t = t r:FireAllClients(t) end)
	T("rm Invoke " .. where, function() f:InvokeServer() end) T("rm InvokeClient " .. where, function() f:InvokeClient(nil) end) T("rm OnClient " .. where, function() r.OnClientEvent:Connect(print) return "ok" end) T("rm set " .. where, function() f.OnClientInvoke = print return "ok" end) T("rm get " .. where, function() return f.OnServerInvoke end)
end
for _, k in { "JobId", "PlaceId", "CreatorId", "CreatorType", "PlaceVersion", "GameId", "PrivateServerId", "PrivateServerOwnerId", "Name", "ClassName", "Parent" } do T("game " .. k, function() return (game :: any)[k] end) end
for _, k in { "Gravity", "StreamingEnabled", "CurrentCamera", "DistributedGameTime", "FallenPartsDestroyHeight", "AirDensity", "GlobalWind", "Retargeting", "StreamingMinRadius", "Terrain", "PrimaryPart", "FilteringEnabled", "RejectCharacterDeletions", "TouchesUseCollisionGroups", "Name" } do T("ws " .. k, function() return (workspace :: any)[k] end) end
for _, k in { "ClockTime", "TimeOfDay", "Ambient", "OutdoorAmbient", "Brightness", "GeographicLatitude", "EnvironmentDiffuseScale", "ExposureCompensation", "FogEnd", "FogStart", "FogColor", "GlobalShadows", "ShadowSoftness", "Technology", "ColorShift_Top" } do T("lt " .. k, function() return (game:GetService("Lighting") :: any)[k] end) end
for _, k in { "MaxPlayers", "PreferredPlayers", "RespawnTime", "CharacterAutoLoads", "NumPlayers", "LocalPlayer", "BubbleChat", "ClassicChat", "UseStrafingAnimations" } do T("pl " .. k, function() return (game:GetService("Players") :: any)[k] end) end
for _, k in { "AmbientReverb", "DistanceFactor", "DopplerScale", "RolloffScale", "RespectFilteringEnabled", "VolumetricAudio" } do T("ss " .. k, function() return (game:GetService("SoundService") :: any)[k] end) end
for _, k in { "CameraMaxZoomDistance", "CharacterWalkSpeed", "CharacterJumpHeight", "CharacterJumpPower", "CharacterUseJumpPower", "LoadCharacterAppearance", "HealthDisplayDistance", "NameDisplayDistance", "EnableMouseLockOption", "AutoJumpEnabled", "CharacterMaxSlopeAngle", "UserEmotesEnabled", "DevComputerMovementMode" } do T("sp " .. k, function() return (game:GetService("StarterPlayer") :: any)[k] end) end
