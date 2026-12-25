-- The ScreenGui that bubbles go into. Players.BubbleChat is off unless a place turns it on.
game:GetService("ReplicatedStorage"):WaitForChild("DefaultChatSystemChatEvents")
local gui = Instance.new("ScreenGui")
gui.Name, gui.ResetOnSpawn = "BubbleChat", false
gui.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
