-- On a floor.
local RS = game:GetService("ReplicatedStorage")
local ev = Instance.new("RemoteEvent") ev.Name = "Say" ev.Parent = RS
local done = false
workspace.Terrain:FillBlock(CFrame.new(60, -10, 60), V(40, 28, 40), Enum.Material.Water)
local truss = Instance.new("TrussPart") truss.Anchored = true truss.Size = V(2, 40, 2) truss.Position = V(0, 20, -20) truss.Parent = workspace
local d = Instance.new("SpawnLocation") d.Anchored = true d.Size = V(12, 1, 12) d.Position = V(0, 0.5, 20) d.Transparency = 1 d.Parent = workspace
ev.OnServerEvent:Connect(function(p, k, t)
	if k == "end" then done = true
	elseif k == "kill" then p.Character.Humanoid.Health = 0
	else P(k, "\n   " .. t:gsub(p.Name, "Player1"):gsub(tostring(p.UserId), "1")) end
end)
while not done do task.wait(0.1) end
