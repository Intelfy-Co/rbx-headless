local me = game:GetService("Players").LocalPlayer
local lines = game.ReplicatedStorage:WaitForChild("Lines")
local ask = game.ReplicatedStorage:WaitForChild("Ask")
local cam = workspace.CurrentCamera
local function say(...)
	lines:FireServer(string.format(...))
end
local function listen(character)
	local h = character:WaitForChild("Humanoid")
	h.Seated:Connect(function(on, seat)
		say("Seated %s %s", tostring(on), seat and seat.Name or "nil")
	end)
	h.StateChanged:Connect(function(a, b)
		if a.Name == "Seated" or b.Name == "Seated" or b.Name == "Dead" then
			say("%s>%s", a.Name, b.Name)
		end
	end)
	h.Died:Connect(function()
		say("Died")
	end)
	for _, key in { "Sit", "SeatPart" } do
		h:GetPropertyChangedSignal(key):Connect(function()
			say("%s %s", key, tostring(h[key]))
		end)
	end
end
me.CharacterAdded:Connect(listen)
if me.Character then
	task.spawn(listen, me.Character)
end
cam:GetPropertyChangedSignal("CameraSubject"):Connect(function()
	say("subject %s", cam.CameraSubject and cam.CameraSubject.Name or "nil")
end)
ask:InvokeServer()
