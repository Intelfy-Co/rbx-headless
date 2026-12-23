-- Debris, explosions, and the joints and characters near them.
local RS, Debris = game:GetService("RunService"), game:GetService("Debris")
local jobs, slot = {}, 0
local function J(name, fn) table.insert(jobs, { name, function() slot += 1 local s = {} fn(s, Vector3.new(slot * 80, 500, 300)) return table.concat(s, " ") end }) end
local function f(v, n) return (string.format("%." .. (n or 1) .. "f", v):gsub("^%-(0%.?0*)$", "%1")) end
local function part(at, props) local p = Instance.new("Part") p.Size = Vector3.one * 2 p.Position = at p.Anchored = true for k, v in props or {} do (p :: any)[k] = v end p.Parent = workspace return p end
-- Debris
J("debris time", function(s, at) local p = part(at) Debris:AddItem(p, 0.3) task.wait(0.2) table.insert(s, tostring(p.Parent)) task.wait(0.2) table.insert(s, tostring(p.Parent)) end)
J("debris again longer", function(s, at) local p = part(at) Debris:AddItem(p, 0.2) Debris:AddItem(p, 0.6) task.wait(0.4) table.insert(s, tostring(p.Parent)) task.wait(0.4) table.insert(s, tostring(p.Parent)) end)
J("debris again shorter", function(s, at) local p = part(at) Debris:AddItem(p, 0.6) Debris:AddItem(p, 0.2) task.wait(0.4) table.insert(s, tostring(p.Parent)) end)
J("debris zero", function(s, at) local p = part(at) Debris:AddItem(p, 0) table.insert(s, tostring(p.Parent)) task.wait(0.1) table.insert(s, tostring(p.Parent)) end)
J("debris negative", function(s, at) local p = part(at) Debris:AddItem(p, -1) task.wait(0.1) table.insert(s, tostring(p.Parent)) end)
J("debris default", function(s, at) local p = part(at) Debris:AddItem(p) task.wait(1) table.insert(s, tostring(p.Parent)) end)
J("debris unparented", function(s, at) local p = part(at) p.Parent = nil local n = 0 p.Destroying:Connect(function() n += 1 end) Debris:AddItem(p, 0.1) task.wait(0.3) table.insert(s, n) end)
J("debris order", function(s, at) local a, b = part(at, { Name = "a" }), part(at, { Name = "b" }) for _, p in { a, b } do p.Destroying:Connect(function() table.insert(s, p.Name) end) end Debris:AddItem(b, 0.1) Debris:AddItem(a, 0.1) task.wait(0.3) end)
J("debris nil", function(s) table.insert(s, tostring((pcall(function() Debris:AddItem(nil :: any, 1) end)))) end)
-- Explosions
local function boom(name, props, dist, partProps, after)
	J("boom " .. name, function(s, at)
		local p = part(at + dist, partProps) p.Anchored = false if p.CanCollide then p:SetNetworkOwner(nil) end
		local e = Instance.new("Explosion") e.Position = at for k, v in props do (e :: any)[k] = v end
		local hits = {} e.Hit:Connect(function(o, d) table.insert(hits, o.Name .. "@" .. f(d, 2)) end)
		e.Parent = workspace
		local g = 196.2 for i = 1, 4 do RS.PostSimulation:Wait() end
		local v = p.AssemblyLinearVelocity
		table.insert(s, table.concat(hits, ",")) table.insert(s, f(v.X / 5, 0) .. "," .. f((v.Y) / 20, 0) .. "," .. f(v.Z / 5, 0)) table.insert(s, tostring(p.Parent))
		if after then after(s, p, e) end
	end)
end
boom("default", {}, Vector3.new(3, 0, 0)) boom("near", {}, Vector3.new(0.5, 0, 0)) boom("edge", {}, Vector3.new(4.5, 0, 0)) boom("far", {}, Vector3.new(6, 0, 0)) boom("up", {}, Vector3.new(0, 3, 0))
boom("radius 10", { BlastRadius = 10 }, Vector3.new(8, 0, 0)) boom("pressure", { BlastPressure = 100000 }, Vector3.new(3, 0, 0)) boom("none", { BlastPressure = 0 }, Vector3.new(3, 0, 0))
boom("big part", {}, Vector3.new(3, 0, 0), { Size = Vector3.new(2, 8, 8) }) boom("heavy", {}, Vector3.new(3, 0, 0), { CustomPhysicalProperties = PhysicalProperties.new(7, 0.3, 0.5) }) boom("no collide", {}, Vector3.new(3, 0, 0), { CanCollide = false }) boom("no query", {}, Vector3.new(3, 0, 0), { CanQuery = false })
boom("leaves", {}, Vector3.new(3, 0, 0), nil, function(s, _, e) table.insert(s, tostring(e.Parent)) task.wait(1) table.insert(s, tostring(e.Parent)) task.wait(3) table.insert(s, tostring(e.Parent)) end)
for name, percent in { all = 1, half = 0.5, zero = 0 } do
	J("boom joints " .. name, function(s, at)
		local a, b = part(at + Vector3.new(3, 0, 0)), part(at + Vector3.new(5, 0, 0), { Anchored = false })
		local w = Instance.new("WeldConstraint") w.Part0, w.Part1 = a, b w.Parent = a
		local c, d = part(at + Vector3.new(0, 0, 3)), part(at + Vector3.new(0, 0, 5), { Anchored = false })
		local m = Instance.new("Weld") m.Part0, m.Part1, m.C0 = c, d, CFrame.new(0, 0, 2) m.Parent = c
		local e = Instance.new("Explosion") e.Position = at e.BlastRadius = 8 e.DestroyJointRadiusPercent = percent e.Parent = workspace
		task.wait(0.1) table.insert(s, tostring(w.Parent ~= nil and w.Enabled)) table.insert(s, tostring(m.Parent) .. tostring(m.Enabled))
	end)
end
-- Several parts, several blasts, and what each Hit reports.
J("cluster", function(s, at)
	local all = {}
	for i = 1, 6 do local d = CFrame.Angles(0, i, 0) * Vector3.new(i, 0, 0) local p = part(at + d, { Name = "p" .. i, Size = Vector3.one, CanCollide = false }) p.Anchored = i % 2 == 0 table.insert(all, p) end
	local e = Instance.new("Explosion") e.Position = at local hits = {} e.Hit:Connect(function(o, d) table.insert(hits, o.Name .. "@" .. f(d, 2)) end) e.Parent = workspace
	task.wait(0.1) table.sort(hits) table.insert(s, table.concat(hits, ","))
end)
for name, props in { invisible = { Visible = false }, craters = { ExplosionType = Enum.ExplosionType.Craters }, quiet = { ExplosionType = Enum.ExplosionType.NoCraters } } do boom(name, props, Vector3.new(3, 0, 0)) end
for name, props in { trigger = { CanQuery = false }, untouchable = { CanTouch = false }, ball = { Shape = Enum.PartType.Ball }, massless = { Massless = true } } do boom(name, {}, Vector3.new(3, 0, 0), props) end
J("moved after", function(s, at)
	local p = part(at + Vector3.new(3, 0, 0)) local n = 0
	local e = Instance.new("Explosion") e.Hit:Connect(function() n += 1 end) e.Position = at + Vector3.new(0, 200, 0) e.Parent = workspace e.Position = at
	task.wait(0.1) table.insert(s, n) e.Position = at task.wait(0.1) table.insert(s, n) e.Parent = nil e.Parent = workspace task.wait(0.1) table.insert(s, n)
end)
J("clone", function(s, at)
	local p = part(at + Vector3.new(3, 0, 0)) local n = 0
	local e = Instance.new("Explosion") e.Position = at e.Parent = workspace task.wait(0.1)
	local c = e:Clone() c.Hit:Connect(function() n += 1 end) c.Parent = workspace task.wait(0.1) table.insert(s, n)
end)
-- Characters near a blast
for _, d in { 0, 3, 5, 6, 7, 7.5, 8, 10 } do for _, pct in { 1, 0 } do for _, rig in { "R15", "R6" } do
	J(`man {rig} {d} {pct}`, function(s, at)
		local m = game:GetService("Players"):CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), (Enum.HumanoidRigType :: any)[rig])
		part(at - Vector3.new(0, 4, 0), { Size = Vector3.new(60, 1, 60) })
		m:PivotTo(CFrame.new(at + Vector3.new(d, 0, 0))) m.Parent = workspace
		local h = m:FindFirstChildOfClass("Humanoid")
		task.wait(0.8)
		h.StateChanged:Connect(function(_, n) table.insert(s, n.Name) end)
		local e = Instance.new("Explosion") e.Position = at e.BlastRadius = 6 e.DestroyJointRadiusPercent = pct e.Parent = workspace
		task.wait(0.4) local n = 0 for _, o in m:GetDescendants() do if o:IsA("JointInstance") or o:IsA("Constraint") then n += 1 end end
		table.insert(s, f(h.Health) .. "/" .. n)
	end)
end end end
-- Joints that break
for _, class in { "Weld", "Motor6D", "WeldConstraint", "RigidConstraint", "HingeConstraint", "NoCollisionConstraint", "ManualWeld", "Snap", "Glue", "Motor", "Rotate", "AnimationConstraint", "BallSocketConstraint", "RopeConstraint" } do
	J("breaks " .. class, function(s, at)
		local a, b = part(at + Vector3.new(3, 0, 0)), part(at + Vector3.new(5, 0, 0), { Anchored = false })
		local j: any = Instance.new(class)
		if j:IsA("Constraint") then local x, y = Instance.new("Attachment"), Instance.new("Attachment") x.Parent, y.Parent = a, b j.Attachment0, j.Attachment1 = x, y else j.Part0, j.Part1 = a, b end
		j.Parent = a
		j.Changed:Connect(function(k) table.insert(s, k) end) j.AncestryChanged:Connect(function() table.insert(s, "moved") end) j.Destroying:Connect(function() table.insert(s, "destroying") end)
		local e = Instance.new("Explosion") e.Position = at e.BlastRadius = 8 e.Parent = workspace
		task.wait(0.1)
		-- Studio takes a broken WeldConstraint out of the tree at some times and switches it
		-- off at others.
		if j:IsA("WeldConstraint") then table.clear(s) table.insert(s, tostring(j.Parent ~= nil and j.Enabled) .. tostring(j.Active)) return end
		table.insert(s, tostring(j.Parent) .. tostring(j.Enabled) .. tostring(j.Active))
	end)
end
table.sort(jobs, function(a, b) return a[1] < b[1] end)
local left = #jobs
for _, j in jobs do task.spawn(function() T(j[1], j[2]) left -= 1 end) end
while left > 0 do task.wait() end
table.sort(out)
