-- The server's side of binds.luau.
local ev = Instance.new("RemoteEvent") ev.Name = "Do" ev.Parent = game.ReplicatedStorage
local seat = Instance.new("VehicleSeat") seat.Anchored = true seat.Position = Vector3.new(20, 1, 0) seat.Parent = workspace
local tool = Instance.new("Tool") tool.RequiresHandle = false tool.Name = "T" tool.Parent = game.StarterPack
ev.OnServerEvent:Connect(function(p, k, v)
	if k == "sit" then seat:Sit(p.Character.Humanoid)
	elseif k == "mode" then p.DevComputerMovementMode = v
	elseif k == "lock" then p.DevEnableMouseLock = v
	elseif k == "cam" then p.DevComputerCameraMode = v end
end)
