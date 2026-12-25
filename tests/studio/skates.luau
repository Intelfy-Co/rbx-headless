-- Skateboards: who gets on and off, what drives them, and what a rider's client hears.
local Players, RS = game:GetService("Players"), game:GetService("RunService")
local p = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
local ch = p.Character or p.CharacterAdded:Wait()
local ICE = PhysicalProperties.new(0.7, 0, 0, 100, 1)
part({ Name = "Ice", Anchored = true, Size = V(2000, 4, 2000), Position = V(0, 48, 0), CustomPhysicalProperties = ICE })
local n = 0
local function board(o)
	n += 1
	local m = Instance.new("Model") m.Name = "Board"
	local b = Instance.new("SkateboardPlatform") b.Size = o.size or V(3, 1, 8) b.CustomPhysicalProperties = PhysicalProperties.new(o.density or 0.7, 0, 0, 100, 1)
	b.Position = V((n % 9 - 4) * 60, 50 + b.Size.Y / 2, -100) b.Parent = m m.PrimaryPart = b m.Parent = workspace b:SetNetworkOwner(nil)
	return m, b
end
local function dummy(kind, at)
	local d = Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), kind or Enum.HumanoidRigType.R15)
	d.Name = "Npc" d.Parent = workspace d:PivotTo(at) return d, d:FindFirstChildOfClass("Humanoid")
end
local function motor(b) return b:FindFirstChildOfClass("Motor6D") end
local function r2(v) return math.round(v * 20) / 20 end
local function ridden(o, fn) local m, b = board(o) local d, h = dummy(o.rig, CFrame.new(b.Position + V(0, 4, 0))) task.wait(1.2) b:SetNetworkOwner(nil) fn(b, h, d) d:Destroy() m:Destroy() end
P("new", (function() local b = Instance.new("SkateboardPlatform") return b.Throttle, b.Steer, b.StickyWheels, b.Controller, b.ControllingHumanoid end)())
for _, c in { { "r15" }, { "r6", nil, Enum.HumanoidRigType.R6 }, { "thick", V(3, 2, 8) }, { "small", V(2, 1, 2) } } do
	ridden({ size = c[2], rig = c[3] }, function(b, h) local j = motor(b) P("on " .. c[1], b.ControllingHumanoid == h, h:GetState().Name, h.PlatformStand, j and j.Name, j and j.Part0 == b, j and j.Part1.Name, j and tostring(j.C0), j and tostring(j.C1), #b:GetChildren(), b.Controller) end)
end
for _, how in { "platform", "jump", "state", "motor", "health", "sit", "gone" } do
	ridden({}, function(b, h, d)
		b.Throttle = -1 b.Steer = 1 task.wait(0.1)
		if how == "platform" then h.PlatformStand = false elseif how == "jump" then h.Jump = true elseif how == "state" then h:ChangeState(Enum.HumanoidStateType.Jumping) elseif how == "motor" then motor(b):Destroy() elseif how == "health" then h.Health = 0 elseif how == "sit" then h.Sit = true else d.Parent = nil end
		task.wait(0.5) P("off " .. how, b.ControllingHumanoid ~= nil, motor(b) ~= nil, h.PlatformStand, h:GetState().Name, b.Throttle, b.Steer)
	end)
end
local function off(b, h, d) h.PlatformStand = false task.wait(0.2) d:PivotTo(b.CFrame + V(20, 3, 0)) end
for _, t in { 1, 2.5, 3.5 } do
	ridden({}, function(b, h, d) off(b, h, d) task.wait(t) d:PivotTo(b.CFrame + V(0, 4, 0)) task.wait(1) P("again after " .. t, b.ControllingHumanoid == h) end)
	ridden({}, function(b, h, d) off(b, h, d) local d2, h2 = dummy(nil, CFrame.new(b.Position + V(0, 4, 25))) task.wait(t) d2:PivotTo(b.CFrame + V(0, 4, 0)) task.wait(1) P("another after " .. t, b.ControllingHumanoid == h2) d2:Destroy() end)
end
ridden({}, function(b, h, d) off(b, h, d) local m2, b2 = board({}) task.wait(0.3) d:PivotTo(b2.CFrame + V(0, 4, 0)) task.wait(1) P("another board", b2.ControllingHumanoid == h) m2:Destroy() end)
ridden({}, function(b, h) h.PlatformStand = false task.wait(4) P("still on it", b.ControllingHumanoid == h) h.Jump = true task.wait(1) P("a jump later", b.ControllingHumanoid == h) end)
for _, how in { "bare", "anchored", "platformstand", "nocollide", "second" } do
	local m, b = board({}) if how == "bare" then b.Parent = workspace elseif how == "anchored" then b.Anchored = true elseif how == "nocollide" then b.CanCollide = false end
	local d, h = dummy(nil, CFrame.new(b.Position + V(0, 4, 0))) if how == "platformstand" then h.PlatformStand = true end task.wait(1.2)
	P("on " .. how, b.ControllingHumanoid == h, motor(b) ~= nil, h:GetState().Name)
	if how == "second" then local d2, h2 = dummy(nil, CFrame.new(b.Position + V(0, 4, 3.3))) task.wait(1) P("second", b.ControllingHumanoid == h, #b:GetChildren(), h2:GetState().Name) d2:Destroy() end
	d:Destroy() m:Destroy() b:Destroy()
end
local function speeds(b, count, every)
	local s = {} for i = 1, count do for _ = 1, every do RS.Heartbeat:Wait() end local v = b.CFrame:VectorToObjectSpace(b.AssemblyLinearVelocity) table.insert(s, string.format("%.0f/%.0f/%.2f", math.abs(v.X), math.round(v.Z) + 0, r2(b.AssemblyAngularVelocity.Y) + 0)) end return table.concat(s, " ")
end
for _, c in { { "push", {}, 1, 0 }, { "push heavy", { density = 3 }, 1, 0 }, { "brake", {}, -1, 0, -20 }, { "brake back", {}, -1, 0, 20 }, { "brake still", {}, -1, 0 }, { "fast", {}, 1, 0, -60 }, { "coast", {}, 0, 0, -20 } } do
	local m, b = board(c[2]) task.wait(0.3) if c[5] then b.AssemblyLinearVelocity = V(0, 0, c[5]) end b.Throttle, b.Steer = c[3], c[4] task.wait(1.2) P("empty " .. c[1], speeds(b, 3, 6)) m:Destroy()
end
for _, c in { { "steer", 0, 1 }, { "steer left", 0, -1 }, { "both", 1, 0 } } do
	ridden({ density = 2 }, function(b) b.Throttle, b.Steer = c[2], c[3] RS.Heartbeat:Wait() P("ridden " .. c[1], speeds(b, 4, 15)) b.Steer = 0 P("ridden off " .. c[1], speeds(b, 3, 15)) end)
end
for _, c in { { "x", V(10, 0, 0) }, { "z", V(0, 0, 15) } } do
	ridden({}, function(b) b.AssemblyLinearVelocity = V(1, 0, 1) RS.Heartbeat:Wait() b:ApplySpecificImpulse(c[2]) task.wait(0.1) P("impulse " .. c[1], math.round(b.AssemblyLinearVelocity.X), math.round(b.AssemblyLinearVelocity.Z)) end)
end
ridden({}, function(b)
	local got = {} b.MoveStateChanged:Connect(function(a, c) table.insert(got, c.Name .. ">" .. a.Name) end)
	for _, step in { { 1, 0.2 }, { 0, 0.2 }, { -1, 1 }, { 0, 0.2 } } do b.Throttle = step[1] task.wait(step[2]) end b.AssemblyLinearVelocity = V(0, 0, 0) task.wait(0.2)
	for _, v in { 0.5, 0.9, 1.1, 3 } do table.insert(got, tostring(v)) b.AssemblyLinearVelocity = V(v, 0, 0) task.wait(0.2) b.AssemblyLinearVelocity = V(0, 0, 0) task.wait(0.2) end
	b.Anchored = true b.Throttle = 1 task.wait(0.2) P("states", table.concat(got, " "))
end)
do
	local h = Instance.new("Humanoid") for _, k in { "PlatformStand", "Sit", "Jump", "AutoRotate" } do (h :: any)[k] = not (h :: any)[k] local c = h:Clone() P("clone " .. k, (h :: any)[k], (c :: any)[k]) end
	h.TargetPoint = V(1, 2, 3) h.WalkToPoint = V(1, 2, 3) h.WalkSpeed = 5 local c = h:Clone() P("clone more", h.TargetPoint, c.TargetPoint, c.WalkSpeed, c.WalkToPoint)
end
-- The player's own ride.
local e = Instance.new("RemoteEvent") e.Name = "Say" e.Parent = game.ReplicatedStorage
local said e.OnServerEvent:Connect(function(_, t) said = t end)
local m, b = board({}) m.Name = "Mine" b.Position = V(0, 50.5, 80) b:SetNetworkOwnershipAuto()
b.MoveStateChanged:Connect(function(a, c) table.insert(out, "server moves " .. c.Name .. ">" .. a.Name) end)
for _, k in { "Equipped", "Unequipped" } do (b :: any)[k]:Connect(function() table.insert(out, "server " .. k) end) end
task.wait(0.5) ch:PivotTo(CFrame.new(0, 54, 80))
local t0 = os.clock() while not said and os.clock() - t0 < 40 do task.wait(0.1) end
for _, l in string.split(said or "no client", "\n") do table.insert(out, "client " .. l) end
