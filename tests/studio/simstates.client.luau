local Run = game:GetService("RunService")
local me = game.Players.LocalPlayer
if not me.Character then me.CharacterAdded:Wait() end
local hum = me.Character:WaitForChild("Humanoid") local root = me.Character:WaitForChild("HumanoidRootPart")
local ask, ev = game.ReplicatedStorage:WaitForChild("Ask"), game.ReplicatedStorage:WaitForChild("Go")
task.wait(3)
require(me.PlayerScripts.PlayerModule):GetControls():Disable()
ask.OnClientInvoke = function(what, a, b)
	if what == "enabled" then return hum:GetStateEnabled(a) elseif what == "set" then hum:SetStateEnabled(a, b) elseif what == "jump" then hum.Jump = true
	else
		local all = {}
		for _, from in { "RenderStepped", "Stepped", "Heartbeat", "wait" } do
			local log = {}
			if from == "wait" then task.wait() else Run[from]:Wait() end
			hum.Jump = true
			for i = 1, 3 do
				for _, k in { "RenderStepped", "Stepped", "Heartbeat" } do
					if not (i == 1 and (from == "Heartbeat" or from == "wait" or (from == "Stepped" and k ~= "Heartbeat") or (from == "RenderStepped" and k == "RenderStepped"))) then
						Run[k]:Wait() table.insert(log, k:sub(1, 1) .. (if hum.Jump then "+" else "-") .. hum:GetState().Name:sub(1, 2))
					end
				end
			end
			table.insert(all, from .. ": " .. table.concat(log, " ")) task.wait(1.5)
		end
		return table.concat(all, "; ")
	end
	return
end
ev:FireServer()
