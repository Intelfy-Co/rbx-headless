-- Paths, their blocking, and what a server's GUIs measure, with one floor 120 by 120 at
-- height 300. Heights are printed from it.
for _, c in workspace:GetChildren() do if c:IsA("BasePart") and c.ClassName ~= "Terrain" then c:Destroy() end end
local floor = part({ Name = "PathFloor", Anchored = true, Size = V(120, 2, 120), Position = V(0, 299, 0) })
local PS = game:GetService("PathfindingService")
local function way(p) local r = {} for _, w in p:GetWaypoints() do table.insert(r, string.format("%.2f,%.2f,%.2f%s", w.Position.X, w.Position.Y - 300, w.Position.Z, (if w.Action == Enum.PathWaypointAction.Walk then "" else w.Action.Name) .. w.Label)) end return table.concat(r, " ") end
local function clear() for _, c in workspace:GetChildren() do if c.Name == "PathWall" then c:Destroy() end end end
local function boxes(list) clear() for _, b in list do b.Name = "PathWall" b.Anchored = true part(b) end task.wait(0.6) end
local function go(a, b, o) o = o or {} o.WaypointSpacing = o.WaypointSpacing or math.huge local p = PS:CreatePath(o) p:ComputeAsync(a, b) return p.Status.Name .. " " .. way(p) end
local S, F = V(0, 301, 20), V(0, 301, -20)
task.wait(1)
local function wall17() boxes({ { Size = V(47, 12, 2), Position = V(-6.5, 306, 0) } }) end
T("q radius", function() wall17() local r = {} for _, a in { 0.1, 0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3, 3.5, 4, 5, 6, 8, 12 } do table.insert(r, a .. "=" .. go(S, F, { AgentRadius = a })) end return table.concat(r, " ; ") end)
T("q height", function() wall17() local r = {} for _, a in { 0.5, 1, 2, 3, 6, 8, 10 } do table.insert(r, a .. "=" .. go(S, F, { AgentHeight = a })) end return table.concat(r, " ; ") end)
T("q z offset", function() local r = {} for _, z in { 0.1, 0.3, 0.5, 0.9, 1 } do boxes({ { Size = V(47, 12, 2), Position = V(-6.5, 306, z) } }) table.insert(r, z .. "=" .. go(S, F)) end return table.concat(r, " ; ") end)
T("q thin", function() local r = {} for _, z in { 0.2, 0.5, 1 } do boxes({ { Size = V(47, 12, z), Position = V(-6.5, 306, 0) } }) local s = go(S, F) boxes({ { Size = V(47, 12, z), Position = V(-6.5, 306, 0.5) } }) table.insert(r, z .. "=" .. s .. " / " .. go(S, F)) end return table.concat(r, " ; ") end)
T("q tiny over", function() local r = {} for _, e in { 17.001, 17.01, 17.05 } do boxes({ { Size = V(e + 30, 12, 2), Position = V((e - 30) / 2, 306, 0) } }) table.insert(r, e .. "=" .. go(S, F)) end return table.concat(r, " ; ") end)
T("q square turned", function() boxes({ { Size = V(12, 12, 12), CFrame = CFrame.new(1, 306, 0) * CFrame.Angles(0, math.rad(45), 0) } }) return go(S, F) end)
T("q door", function() local r = {} for _, w in { 0.5, 1, 1.5, 2, 3, 4, 6 } do boxes({ { Size = V(65 - w / 2, 12, 2), Position = V(-60 + (65 - w / 2) / 2, 306, 0) }, { Size = V(55 - w / 2, 12, 2), Position = V(60 - (55 - w / 2) / 2, 306, 0) } }) table.insert(r, w .. "=" .. go(S, F) .. " / " .. go(S, F, { AgentRadius = 0.5 }) .. " / " .. go(S, F, { AgentRadius = 4 })) end return table.concat(r, " ; ") end)
T("q door off", function() local r = {} for _, w in { 1, 2, 3 } do boxes({ { Size = V(65.5 - w / 2, 12, 2), Position = V(-60 + (65.5 - w / 2) / 2, 306, 0) }, { Size = V(54.5 - w / 2, 12, 2), Position = V(60 - (54.5 - w / 2) / 2, 306, 0) } }) table.insert(r, w .. "=" .. go(S, F)) end return table.concat(r, " ; ") end)
for _, h in { 3, 6 } do T("q jump or round " .. h, function() local r = {} for _, l in { 4, 8, 12, 16, 24, 32, 40, 50 } do boxes({ { Size = V(l * 2, h, 2), Position = V(0, 300 + h / 2, 0) } }) table.insert(r, l .. "=" .. go(S, F)) end return table.concat(r, " ; ") end) end
T("q near wall", function() local r = {} boxes({ { Size = V(100, 12, 2), Position = V(0, 306, 0) } }) for _, z in { 1.2, 1.5, 2, 2.5 } do table.insert(r, z .. "=" .. go(V(0, 301, z), V(20, 301, 20))) end table.insert(r, "along=" .. go(V(-20, 301, 1.3), V(20, 301, 1.3))) table.insert(r, "to=" .. go(V(-20, 301, 20), V(0, 301, 1.3))) return table.concat(r, " ; ") end)
T("q room", function() boxes({ { Size = V(20, 12, 2), Position = V(0, 306, 9) }, { Size = V(20, 12, 2), Position = V(0, 306, -9) }, { Size = V(2, 12, 20), Position = V(9, 306, 0) }, { Size = V(2, 12, 20), Position = V(-9, 306, 0) } }) return go(V(0, 301, 0), S), go(S, V(0, 301, 0)) end)
T("q floors", function() local r = {} for _, y in { 0.2, 0.3, 0.5, 0.7, 0.9 } do floor.Position = V(0, 299 + y, 0) boxes({}) table.insert(r, y .. "=" .. go(S + V(0, y, 0), F + V(0, y, 0))) end floor.Position = V(0, 299, 0) return table.concat(r, " ; ") end)
T("q modifier spacing", function() boxes({ { Size = V(20, 6, 6), Position = V(0, 303, 0), CanCollide = false } }) local m = Instance.new("PathfindingModifier") m.Label = "Zone" m.Parent = workspace.PathWall task.wait(0.7) return go(S, F, { WaypointSpacing = 4 }) end)
T("q passthrough", function() boxes({ { Size = V(100, 12, 2), Position = V(0, 306, 0) } }) local m = Instance.new("PathfindingModifier") m.PassThrough = true m.Label = "Door" m.Parent = workspace.PathWall task.wait(0.7) return go(S, F), go(S, F, { WaypointSpacing = 4 }) end)
T("q link", function() boxes({ { Size = V(120, 12, 2), Position = V(0, 306, 0) } }) local a, b = Instance.new("Attachment", floor), Instance.new("Attachment", floor) a.WorldPosition, b.WorldPosition = V(10, 300, 5), V(10, 300, -5) local l = Instance.new("PathfindingLink") l.Attachment0, l.Attachment1, l.Label, l.Parent = a, b, "Hop", workspace task.wait(0.7) local s = go(S, F) local t = go(S, F, { Costs = { Hop = 5 } }) l.IsBidirectional = false task.wait(0.7) local u = go(F, S) l:Destroy() a:Destroy() b:Destroy() return s, t, u end)
T("q truss", function() boxes({ { Size = V(20, 20, 20), Position = V(0, 310, 0) } }) local t = Instance.new("TrussPart") t.Name = "PathWall" t.Anchored = true t.Size = V(2, 20, 2) t.Position = V(0, 310, 11) t.Parent = workspace task.wait(0.7) return go(S, V(0, 321, 0), { AgentCanClimb = true }), go(S, V(0, 321, 0)) end)
T("q modifier", function() local r = {} for _, l in { 5, 10, 20 } do boxes({ { Size = V(l * 2, 6, 6), Position = V(0, 303, 0), CanCollide = false } }) local m = Instance.new("PathfindingModifier") m.Label = "Bad" m.Parent = workspace.PathWall task.wait(0.7) for _, c in { 1, math.huge } do table.insert(r, l .. "x" .. c .. "=" .. go(S, F, { Costs = { Bad = c } })) end end return table.concat(r, " ; ") end)
T("q far", function() clear() floor.Size = V(2000, 2, 40) task.wait(1.5) local s = go(V(-900, 301, 0), V(900, 301, 0)) local t = go(V(-400, 301, 0), V(400, 301, 0)) floor.Size = V(120, 2, 120) return s, t end)
local function split(g, h) floor.Size = V(120, 2, 60) floor.Position = V(0, 299, 30) boxes({ { Size = V(120, 2, 40), Position = V(0, 299 + h, -g - 20) } }) end
for _, h in { -20, -2, 2, 3, 6, 7 } do T("r gap rise " .. h, function() local r = {} for _, g in { 0, 1, 2, 3, 4, 5, 6, 7 } do split(g, h) table.insert(r, g .. "=" .. go(S, V(0, 301 + h, -g - 15))) end floor.Size = V(120, 2, 120) floor.Position = V(0, 299, 0) return table.concat(r, " ; ") end) end
for _, h in { -8, 4 } do T("r gap back " .. h, function() local r = {} for _, g in { 1, 2, 3, 4, 5, 6 } do split(g, h) table.insert(r, g .. "=" .. go(V(0, 301 + h, -g - 15), S)) end floor.Size = V(120, 2, 120) floor.Position = V(0, 299, 0) return table.concat(r, " ; ") end) end
T("r goal off", function() boxes({}) local r = {} for _, x in { 61, 65, 70, 75, 80, 81, 85, 90, 100 } do table.insert(r, x .. "=" .. go(S, V(x, 301, 0)) .. " / " .. go(V(x, 301, 0), S)) end return table.concat(r, " ; ") end)
T("r goal high", function() boxes({}) local r = {} for _, y in { 290, 295, 299, 299.5, 305, 310, 315, 320, 325, 330, 340, 360, 400 } do table.insert(r, y .. "=" .. go(S, V(5, y, 0)) .. " / " .. go(V(5, y, 0), S)) end return table.concat(r, " ; ") end)
T("r goal high off", function() boxes({}) local r = {} for _, y in { 305, 310, 315, 320 } do table.insert(r, y .. "=" .. go(S, V(65, y, 0)) .. " / " .. go(S, V(71, y, 0))) end return table.concat(r, " ; ") end)
T("r far block", function() local r = {} for _, h in { 5, 6, 7, 10, 20 } do boxes({ { Size = V(20, h, 20), Position = V(0, 300 + h / 2, 0) } }) table.insert(r, h .. "=" .. go(V(40, 301, 0), V(9, 301, 0)) .. " / " .. go(V(40, 301, 0), V(5, 301, 0)) .. " / " .. go(V(40, 301, 0), V(0, 301 + h, 0))) end return table.concat(r, " ; ") end)
T("r jump lowroof", function() local r = {} for _, c in { 6, 7, 8, 9, 10, 12 } do boxes({ { Size = V(120, 3, 2), Position = V(0, 301.5, 0) }, { Size = V(120, 1, 20), Position = V(0, 300.5 + c, 0) } }) table.insert(r, c .. "=" .. go(S, F)) end return table.concat(r, " ; ") end)
T("r narrow beam", function() local r = {} for _, w in { 0.5, 1, 2, 3, 4 } do split(20, 0) boxes({ { Size = V(120, 2, 40), Position = V(0, 299, -40) }, { Size = V(w, 1, 20), Position = V(0.5, 299.5, -10) } }) table.insert(r, w .. "=" .. go(S, V(0, 301, -40))) end floor.Size = V(120, 2, 120) floor.Position = V(0, 299, 0) return table.concat(r, " ; ") end)
for i, e in { 17, 17.1, 17.25, 17.45, 17.5, 17.55, 17.75, 17.9, 18, 20, 20.5 } do T("p edge " .. e, function() clear() boxes({ { Size = V(e + 30, 12, 2), Position = V((e - 30) / 2, 306, 0) } }) return go(S, F) end) end
for i, e in { 1, 1.2, 1.5, 1.8, 2, 3 } do T("p thick " .. e, function() clear() boxes({ { Size = V(47, 12, 2 * e), Position = V(-6.5, 306, 0) } }) return go(S, F), go(S, F, { AgentRadius = 0.5 }) end) end
T("p tall", function() clear() boxes({ { Size = V(47, 60, 2), Position = V(-6.5, 330, 0) } }) return go(S, F) end)
for _, h in { 5, 10, 20, 40, 60 } do T("p drop " .. h, function() clear() boxes({ { Size = V(20, h, 20), Position = V(0, 300 + h / 2, 0) } }) return go(V(0, 301 + h, 0), V(30, 301, 0)) end) end
T("p into", function() clear() boxes({ { Size = V(20, 10, 20), Position = V(0, 305, 0) } }) return go(V(30, 301, 0), V(9, 301, 0)), go(V(30, 301, 0), V(0, 301, 0)), go(V(30, 301, 0), V(11, 301, 0)), go(V(30, 301, 0), V(-30, 301, 0)) end)
T("p offmesh", function() return go(V(58, 301, 58), V(59.8, 301, -58)), go(V(61, 301, 0), F), go(V(65, 301, 0), F), go(V(75, 301, 0), F) end)
T("p u shape", function() clear() boxes({ { Size = V(30, 12, 2), Position = V(0, 306, -5) }, { Size = V(2, 12, 20), Position = V(-14, 306, 6) }, { Size = V(2, 12, 20), Position = V(14, 306, 6) } }) return go(V(0, 301, 5), V(0, 301, -20)) end)
T("p maze", function() clear() boxes({ { Size = V(80, 12, 2), Position = V(-20, 306, 10) }, { Size = V(80, 12, 2), Position = V(20, 306, -10) } }) return go(V(0, 301, 30), V(0, 301, -30)), go(V(0, 301, 30), V(0, 301, -30), { WaypointSpacing = 4 }) end)
local function run(size, wait, fn, o)
	o = o or { WaypointSpacing = 4 }
	local p = PS:CreatePath(o) p:ComputeAsync(S, F)
	local n = {}
	local function at(s) table.insert(n, s) end
	p.Blocked:Connect(function(i) at("B" .. i) end) p.Unblocked:Connect(function(i) at("U" .. i) end)
	task.wait(wait)
	fn(at, p)
	table.insert(n, "occ") for _, i in { 1, 2, 6, 7, 11 } do table.insert(n, tostring(select(2, pcall(p.CheckOcclusionAsync, p, i)))) end
	table.insert(n, p.Status.Name)
	for _, c in workspace:GetChildren() do if c.Name == "PathWall" then c:Destroy() end end
	task.wait(1)
	return table.concat(n, " ")
end
local function wall(z, x, size) return part({ Name = "PathWall", Anchored = true, Size = size or V(6, 12, 2), Position = V(x or 0, 306, z) }) end
T("b middle", function() return run(nil, 1, function(at) local w = wall(0) at("add") task.wait(1.5) at("gone") w:Destroy() task.wait(1.5) end) end)
T("b middle wide", function() return run(nil, 1, function(at) local w = wall(0, 0, V(60, 12, 2)) at("add") task.wait(1.5) at("gone") w:Destroy() task.wait(1.5) end) end)
T("b z2", function() return run(nil, 1, function(at) local w = wall(2, 0, V(60, 12, 1)) at("add") task.wait(1.5) at("gone") w:Destroy() task.wait(1.5) end) end)
T("b z10", function() return run(nil, 1, function(at) local w = wall(10) at("add") task.wait(1.5) at("gone") w:Destroy() task.wait(1.5) end) end)
T("b z18", function() return run(nil, 1, function(at) local w = wall(18, 0, V(8, 12, 1)) at("add") task.wait(1.5) at("gone") w:Destroy() task.wait(1.5) end) end)
T("b z19", function() return run(nil, 1, function(at) local w = wall(-19, 0, V(8, 12, 1)) at("add") task.wait(1.5) at("gone") w:Destroy() task.wait(1.5) end) end)
T("b two", function() return run(nil, 1, function(at) local w = wall(10) at("add") task.wait(2) local v = wall(-10) at("add2") task.wait(2) at("gone") w:Destroy() task.wait(2) at("gone2") v:Destroy() task.wait(2) end) end)
T("b both", function() return run(nil, 1, function(at) local w = wall(10) local v = wall(-10) at("add") task.wait(2) at("gone") w:Destroy() v:Destroy() task.wait(2) end) end)
T("b slide", function() return run(nil, 1, function(at) local w = wall(0) at("add") task.wait(2) at("near") w.Position = V(3.5, 306, 0) task.wait(2) at("z10") w.Position = V(0, 306, 10) task.wait(2) at("off") w.Position = V(30, 306, 0) task.wait(2) end) end)
for _, x in { 3, 3.4, 3.6, 4, 4.5 } do T("b side " .. x, function() return run(nil, 0.5, function(at) wall(0, x) at("add") task.wait(2) end) end) end
T("b corners only", function() return run(nil, 1, function(at) local w = wall(0) at("add") task.wait(1.5) at("gone") w:Destroy() task.wait(2) end, { WaypointSpacing = math.huge }) end)
for _, h in { 0.5, 1, 2, 4, 7 } do T("b low " .. h, function() return run(nil, 0.5, function(at) local w = part({ Name = "PathWall", Anchored = true, Size = V(60, h, 2), Position = V(0, 300 + h / 2, 0) }) at("add") task.wait(2) end) end) end
T("b loose", function() return run(nil, 1, function(at) local w = part({ Name = "PathWall", Size = V(8, 8, 4), Position = V(0, 304, 0) }) at("add") task.wait(1.5) end) end)
T("b nocollide", function() return run(nil, 1, function(at) local w = wall(0) at("add") task.wait(2) at("open") w.CanCollide = false task.wait(2) at("shut") w.CanCollide = true task.wait(2) end) end)
T("b before", function()
	local p = PS:CreatePath({ WaypointSpacing = 4 }) p:ComputeAsync(S, F) local n = {}
	local w = wall(0) task.wait(1.5) p.Blocked:Connect(function(i) table.insert(n, "B" .. i) end) p.Unblocked:Connect(function(i) table.insert(n, "U" .. i) end) task.wait(1.5) table.insert(n, "gone") w:Destroy() task.wait(2) return table.concat(n, " ")
end)
T("b floor", function() return run(nil, 1, function(at) at("cut") floor.Size = V(120, 2, 50) floor.Position = V(0, 299, 35) task.wait(2) at("back") floor.Size = V(120, 2, 120) floor.Position = V(0, 299, 0) task.wait(2) end) end)
T("b jump", function() local j = part({ Name = "PathFence", Anchored = true, Size = V(120, 3, 2), Position = V(0, 301.5, 0) }) task.wait(1) local s = run(nil, 0.5, function(at, p) at(#p:GetWaypoints()) local w = part({ Name = "PathWall", Anchored = true, Size = V(120, 6, 2), Position = V(0, 306, 0) }) at("add") task.wait(2) at("gone") w:Destroy() task.wait(2) at("fence gone") j:Destroy() task.wait(2) end) j:Destroy() return s end)
-- GUI and camera on the server
T("gui server", function() local r = {} local g = Instance.new("ScreenGui") g.Parent = game:GetService("StarterGui") local f = Instance.new("Frame") f.Size = UDim2.fromScale(0.5, 0.5) f.Position = UDim2.fromScale(0.25, 0.25) f.Parent = g task.wait(0.2) for _, o in { g, f } do table.insert(r, tostring(o.AbsoluteSize) .. "|" .. tostring(o.AbsolutePosition)) end g.IgnoreGuiInset = true task.wait(0.2) table.insert(r, tostring(g.AbsoluteSize) .. "|" .. tostring(g.AbsolutePosition) .. "|" .. tostring(f.AbsolutePosition)) g.Parent = game:GetService("ReplicatedStorage") task.wait(0.2) table.insert(r, tostring(g.AbsoluteSize) .. "|" .. tostring(f.AbsoluteSize)) g:Destroy() table.insert(r, tostring(workspace.CurrentCamera.ViewportSize)) return table.concat(r, " ; ") end)
T("gui server surface", function() local p = part({ Anchored = true, Size = V(8, 6, 2), Position = V(0, 350, 0) }) local g = Instance.new("SurfaceGui") g.Parent = p local f = Instance.new("Frame") f.Size = UDim2.fromScale(0.5, 0.5) f.Parent = g task.wait(0.2) local s = tostring(g.AbsoluteSize) .. "|" .. tostring(f.AbsoluteSize) g.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud g.PixelsPerStud = 20 task.wait(0.2) s ..= " ; " .. tostring(g.AbsoluteSize) .. "|" .. tostring(f.AbsoluteSize) local b = Instance.new("BillboardGui") b.Size = UDim2.new(2, 10, 1, 20) b.Parent = p f.Parent = b task.wait(0.2) s ..= " ; " .. tostring(b.AbsoluteSize) .. "|" .. tostring(f.AbsoluteSize) p:Destroy() return s end)
T("gui new", function() local f = Instance.new("Frame") f.Size = UDim2.new(0.5, 10, 0, 40) local c = Instance.new("Frame") c.Size = UDim2.fromScale(1, 1) c.Parent = f return tostring(f.AbsoluteSize) .. "|" .. tostring(c.AbsoluteSize) .. "|" .. tostring(f.AbsolutePosition) end)
