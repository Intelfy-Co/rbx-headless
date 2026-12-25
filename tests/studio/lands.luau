local Run = game:GetService("RunService")
local floor = Instance.new("Part") floor.Anchored = true floor.Size = V(2000, 2, 400) floor.Position = V(900, 99, 0) floor.Parent = workspace
local D = Instance.new("HumanoidDescription")
for _, k in { "R15", "R6" } do
	local base = game.Players:CreateHumanoidModelFromDescription(D, (Enum.HumanoidRigType :: any)[k])
	local a = base:FindFirstChild("Animate") if a then a:Destroy() end
	local all, logs = {}, {}
	for i = 1, 48 do
		local m = base:Clone() m.Parent = workspace m:PivotTo(CFrame.new(i * 14, 103.2, 0)) m.HumanoidRootPart:SetNetworkOwner(nil) all[i] = m
	end
	task.wait(1.5)
	local heights = {} for i = 1, 48 do heights[i] = if i <= 20 then 4 + i * 0.7 elseif i <= 40 then 18 + (i - 20) * 3.1 else 90 + (i - 40) * 40 end
	local cons = {}
	for i, m in all do
		local root, h = m.HumanoidRootPart, m.Humanoid
		local log, from, last = {}, nil, "" logs[i] = log
		table.insert(cons, h.StateChanged:Connect(function(a, b) if b == Enum.HumanoidStateType.Landed then table.insert(log, last) from = 5 end table.insert(log, string.format("%s %.3f/%.2f", b.Name, root.Position.Y - 100, root.AssemblyLinearVelocity.Y)) end))
		table.insert(cons, Run.Heartbeat:Connect(function() local now = string.format("%.3f/%.2f", root.Position.Y - 100, root.AssemblyLinearVelocity.Y) last = now if from and from > 0 then from -= 1 table.insert(log, now) end end))
		m:PivotTo(CFrame.new(i * 14, 100 + heights[i], 0))
	end
	task.wait(3.5)
	for i, m in all do P(`{k} from {string.format("%.1f", heights[i])}`, table.concat(logs[i], " ")) end
	for _, c in cons do c:Disconnect() end for _, m in all do m:Destroy() end
end
