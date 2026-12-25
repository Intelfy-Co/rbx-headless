local RS, UIS = game:GetService("ReplicatedStorage"), game:GetService("UserInputService")
local ev = RS:WaitForChild("Say")
local me = game.Players.LocalPlayer
local V = Vector3.new
if not me.Character then me.CharacterAdded:Wait() end
local ch = me.Character
local h, root = ch:WaitForChild("Humanoid"), ch:WaitForChild("HumanoidRootPart")
task.wait(4)
local vi = UIS:CreateVirtualInput()
local log, t0 = {}, os.clock()
local function note(s) table.insert(log, string.format("%.2f %s", os.clock() - t0, s)) end
local function watch(root)
	for _, s in root:GetChildren() do if s:IsA("Sound") then
		local was = {}
		for _, k in { "Playing", "PlaybackSpeed", "SoundId", "Looped" } do s:GetPropertyChangedSignal(k):Connect(function() note(`{s.Name}.{k}={(s :: any)[k]} v={string.format("%.3f", s.Volume)} t={string.format("%.2f", s.TimePosition)}`) end) end
		s.Played:Connect(function() note(s.Name .. " Played") end)
		s.Stopped:Connect(function() note(s.Name .. " Stopped") end)
		s.Paused:Connect(function() note(s.Name .. " Paused") end)
		s.Resumed:Connect(function() note(s.Name .. " Resumed") end)
		s.Ended:Connect(function() note(s.Name .. " Ended") end)
		local n = 0
		s:GetPropertyChangedSignal("Volume"):Connect(function() n += 1 if n % 6 == 1 or s.Name == "Landing" then note(string.format("%s.Volume=%.3f vy=%.1f", s.Name, s.Volume, root.AssemblyLinearVelocity.Y)) end end)
	end end
end
watch(root)
h.StateChanged:Connect(function(a, b) note(`-- {a.Name}>{b.Name} v={math.floor(root.AssemblyLinearVelocity.Magnitude * 10) / 10}`) end)
local function step(name, fn, secs) log, t0 = {}, os.clock() fn() task.wait(secs or 1.5) ev:FireServer(name, table.concat(log, "\n   ")) end
local function key(k, d) vi:SendKey(d, k, false) end
local K = Enum.KeyCode
local function at(p) ch:PivotTo(CFrame.new(p)) end
step("sounds", function() for _, s in root:GetChildren() do if s:IsA("Sound") then note(`{s.Name} {s.Volume} {s.PlaybackSpeed} {s.TimeLength}`) end end end, 0.1)
step("walk", function() key(K.D, true) task.wait(1) key(K.D, false) end)
step("slow walk", function() h.WalkSpeed = 4 key(K.A, true) task.wait(1) key(K.A, false) h.WalkSpeed = 16 end)
step("crawl", function() h.WalkSpeed = 0.4 key(K.A, true) task.wait(1) key(K.A, false) h.WalkSpeed = 16 end)
step("fast walk", function() h.WalkSpeed = 40 key(K.A, true) task.wait(0.8) key(K.A, false) h.WalkSpeed = 16 end)
step("jump", function() key(K.Space, true) task.wait(0.1) key(K.Space, false) end, 2)
step("jump walking", function() key(K.D, true) task.wait(0.5) key(K.Space, true) task.wait(0.1) key(K.Space, false) task.wait(1) key(K.D, false) end, 1)
for _, y in { 6, 10, 20, 40, 90 } do step("fall " .. y, function() at(V(0, y, 0)) end, 3.2) end
step("climb", function() at(V(0, 3, -16)) task.wait(0.3) key(K.W, true) task.wait(2) key(K.W, false) task.wait(0.5) key(K.S, true) task.wait(0.5) key(K.S, false) end, 0.5)
step("climb off", function() at(V(0, 3, 10)) end, 1.5)
step("dive", function() at(V(60, 25, 60)) end, 2.5)
step("swim", function() key(K.D, true) task.wait(1) key(K.D, false) end, 1.5)
step("out", function() at(V(0, 3, 10)) end, 1.5)
step("sit", function() h.Sit = true end, 1)
step("stand", function() h.Sit = false end, 1)
step("trip", function() h:ChangeState(Enum.HumanoidStateType.FallingDown) end, 1.5)
step("ragdoll", function() h:ChangeState(Enum.HumanoidStateType.Ragdoll) end, 1.5)
step("get up", function() h:ChangeState(Enum.HumanoidStateType.GettingUp) end, 1.5)
step("stand frozen", function() root.Anchored = true key(K.D, true) task.wait(0.5) key(K.D, false) root.Anchored = false end, 1)
step("platform", function() h.PlatformStand = true task.wait(0.5) h.PlatformStand = false end, 1.5)
step("a sound taken out", function() local r = root:FindFirstChild("Running") if r then r.Parent = nil end key(K.D, true) task.wait(0.5) key(K.D, false) if r then r.Parent = root end key(K.A, true) task.wait(0.5) key(K.A, false) end, 1)
step("a sound destroyed", function() local r = root:FindFirstChild("Jumping") if r then r:Destroy() end key(K.Space, true) task.wait(0.1) key(K.Space, false) end, 1.5)
step("died", function() ev:FireServer("kill") end, 2)
local new = me.Character ~= ch and me.Character or me.CharacterAdded:Wait()
local r2 = new:WaitForChild("HumanoidRootPart")
log, t0 = {}, os.clock() for i = 1, 8 do local n = {} for _, s in r2:GetChildren() do if s:IsA("Sound") then table.insert(n, s.Name) end end note(table.concat(n, ",")) task.wait() end
ev:FireServer("new character", table.concat(log, "\n   "))
ev:FireServer("end", "")
