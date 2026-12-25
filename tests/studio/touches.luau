-- A finger on Roblox's touch controls and on the world, and the camera on a screen with
-- cutouts. The LocalScript sends the fingers and tells its answers at the end.
local floor = Instance.new("Part")
floor.Name, floor.Anchored, floor.Size, floor.Position = "Floor", true, Vector3.new(600, 2, 600), Vector3.new(-600, 21, 0)
floor.Parent = workspace
workspace.Baseplate.Name = "Floor"
local told
local ask = Instance.new("RemoteFunction")
ask.Name = "Ask"
ask.OnServerInvoke = function(p, what, a)
	local hum = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
	if what == "mode" then
		p.DevTouchMovementMode = Enum.DevTouchMovementMode[a]
		p.DevComputerMovementMode = if a == "Scriptable"
			then Enum.DevComputerMovementMode.Scriptable
			else Enum.DevComputerMovementMode.UserChoice
	elseif what == "die" then
		hum.Health = 0
	elseif what == "tell" then
		told = a
	end
end
ask.Parent = game.ReplicatedStorage
while not told do
	task.wait(0.1)
end
out = told:split("\n")
