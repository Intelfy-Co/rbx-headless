-- The server's side of seatk.luau.
local ev = Instance.new("RemoteEvent") ev.Name = "Do" ev.Parent = game.ReplicatedStorage
local seat = Instance.new("VehicleSeat") seat.Anchored = true seat.Position = Vector3.new(20, 1, 0) seat.Parent = workspace
ev.OnServerEvent:Connect(function(p, k, v) if k == "sit" then seat:Sit(p.Character.Humanoid) end end)
