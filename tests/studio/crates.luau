-- Solid models that tumble, stack and roll. `moving` is how many of twenty do after three
-- seconds, `went` how far they went on average, `stand` how many of ten stacks of crates
-- let go a little apart do, and `rolls` how far prisms of sixteen sides got on average.
workspace.Gravity = 196.2
local PRECISE = Enum.CollisionFidelity.PreciseConvexDecomposition
local function solid(props)
	local p = Instance.new("Part") p.Anchored = true
	for k, v in props do (p :: any)[k] = v end
	p.Parent = workspace
	return p
end
local floor = solid({ Size = V(2000, 2, 1000), Position = V(3000, -1, 0) })
local function meet(a, b)
	local u = a:IntersectAsync({ b }, PRECISE) a:Destroy() b:Destroy() u.Parent = nil
	return u
end
local high = CFrame.new(0, 300, 0)
local crate = meet(solid({ Size = V(4, 4, 4), CFrame = high }), solid({ Size = V(8, 4, 8), CFrame = high }))
local slab = meet(solid({ Size = V(2, 5, 3), CFrame = high }), solid({ Size = V(8, 5, 8), CFrame = high }))
local drum = meet(solid({ Size = V(4, 3, 4), CFrame = high }), solid({ Size = V(4, 3, 4), CFrame = high * CFrame.Angles(0, math.pi / 4, 0) }))
local prism = solid({ Size = V(24, 24, 10), CFrame = high })
for i = 1, 3 do prism = meet(prism, solid({ Size = V(24, 24, 10), CFrame = high * CFrame.Angles(0, 0, i * math.pi / 8) })) prism.Parent = workspace end
prism.Parent = nil
local function put(of, cf) local p = of:Clone() p.Anchored = true p.CFrame = cf p.Parent = workspace return p end
local function let(list) for _, p in list do p.Anchored = false p:SetNetworkOwner(nil) end end
local function clear(list) for _, p in list do p:Destroy() end end
for name, of in { crate = crate, slab = slab, drum = drum } do
	local rnd, list, from = Random.new(21), {}, {}
	for i = 1, 20 do
		local turn = CFrame.Angles(rnd:NextNumber(-3, 3), rnd:NextNumber(-3, 3), rnd:NextNumber(-3, 3))
		list[i] = put(of, CFrame.new(2300 + i * 34, rnd:NextNumber(4, 9), 0) * turn) from[i] = list[i].Position
	end
	task.wait(0.3) let(list)
	local moving = {}
	for second = 1, 3 do
		task.wait(1)
		moving[second] = 0
		for _, p in list do if p.AssemblyLinearVelocity.Magnitude + p.AssemblyAngularVelocity.Magnitude > 0.1 then moving[second] += 1 end end
	end
	local far = 0
	for i, p in list do far += ((p.Position - from[i]) * V(1, 0, 1)).Magnitude / 20 end
	T(`{name} moving`, function() return moving[3] end)
	T(`{name} went`, function() return far end)
	clear(list)
end
for _, n in { 3, 5 } do
	local rnd, all, stand, still = Random.new(3), {}, 0, 0
	for s = 1, 10 do
		all[s] = {}
		for i = 0, n - 1 do
			local at = CFrame.new(2400 + s * 60 + rnd:NextNumber(-0.4, 0.4), 2 + i * 4.05, 0)
			all[s][i + 1] = put(crate, at * CFrame.Angles(0, rnd:NextNumber(-0.4, 0.4), 0))
		end
	end
	task.wait(0.3)
	for _, list in all do let(list) end
	task.wait(4)
	for _, list in all do
		local top = list[n]
		if math.abs(top.Position.Y - 4 * n + 2) < 0.6 then stand += 1 end
		if top.AssemblyLinearVelocity.Magnitude < 0.1 then still += 1 end
		clear(list)
	end
	T(`stacks of {n} stand`, function() return stand end)
	T(`stacks of {n} still`, function() return still end)
end
do
	floor.CustomPhysicalProperties = PhysicalProperties.new(1, 1, 0)
	prism.CustomPhysicalProperties = PhysicalProperties.new(0.7, 1, 0)
	local list = {}
	for i = 1, 8 do list[i] = put(prism, CFrame.new(2300, 12, i * 40)) end
	task.wait(0.3) let(list)
	for i, p in list do p.AssemblyLinearVelocity = V(10 + i * 1.5, 0, 0) p.AssemblyAngularVelocity = V(0, 0, -(10 + i * 1.5) / 12) end
	for second = 1, 3 do
		task.wait(1)
		local far = 0
		for _, p in list do far += (p.Position.X - 2300) / 8 end
		T(`rolls {second}`, function() return far end)
	end
	clear(list)
end
