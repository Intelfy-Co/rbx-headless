-- Rides for `skates.luau`, in a LocalScript.
local me = game:GetService("Players").LocalPlayer
local b = workspace:WaitForChild("Mine", 200):WaitForChild("SkateboardPlatform")
local lines, ctl = {}, nil
local function L(name, ...) local s = {} for _, v in table.pack(...) do table.insert(s, tostring(v)) end table.insert(lines, name .. " = " .. table.concat(s, " | ")) end
for i, e in { "Equipped", "Unequipped", "equipped", "unequipped" } do (b :: any)[e]:Connect(function(...)
	local a = table.pack(...) L(#lines .. " " .. e, a.n, a[1].ClassName, a[2] and a[2].ClassName, b.ControllingHumanoid ~= nil, b.Controller ~= nil, b:FindFirstChildOfClass("Motor6D") ~= nil)
	ctl = ctl or b.Controller
end) end
b.MoveStateChanged:Connect(function(a, c) L(#lines .. " moves", c.Name, a.Name) end)
b.Changed:Connect(function(k) if k == "Throttle" or k == "Steer" or k == "ControllingHumanoid" or k == "Controller" then L(#lines .. " changed", k, (b :: any)[k]) end end)
local t0 = os.clock() while not b.ControllingHumanoid and os.clock() - t0 < 15 do task.wait() end
task.wait(0.5)
if ctl then
	local h = me.Character.Humanoid
	L("controller", ctl.Name, ctl.Parent, ctl.Throttle, ctl.Steer, h:GetState().Name, h.PlatformStand, h == b.ControllingHumanoid)
	L("button", pcall(ctl.GetButton, ctl, Enum.Button.Jump)) ctl:BindButton(Enum.Button.Jump, "Jump") L("bound", ctl:GetButton(Enum.Button.Jump))
	L("write", pcall(function() ctl.Throttle = 1 end))
	b.Throttle = 1 task.wait(0.4) L("driven", b.AssemblyLinearVelocity.Z < -15) b.Throttle = -1 b.Steer = 1 task.wait(0.2)
	h.PlatformStand = false task.wait(0.4) L("after", h:GetState().Name, b.Throttle, b.Steer, b.Controller, ctl.Parent)
end
game.ReplicatedStorage:WaitForChild("Say"):FireServer(table.concat(lines, "\n"))
