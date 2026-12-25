local UIS = game:GetService("UserInputService")
local me = game.Players.LocalPlayer
game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.Chat, false)
local ev = game.ReplicatedStorage:WaitForChild("Go")
task.wait(3)
local vi = UIS:CreateVirtualInput()
ev.OnClientEvent:Connect(function(list)
	for _, s in list do if type(s) == "number" then task.wait(s) else vi:SendKey(s:sub(1, 1) == "+", Enum.KeyCode[s:sub(2)], false) end end
end)
ev:FireServer()
