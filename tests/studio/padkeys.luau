-- What a bound action hears of a gamepad's keys from the keyboard.
local UIS = game:GetService("UserInputService")
local CAS = game:GetService("ContextActionService")
local vi = UIS:CreateVirtualInput()
task.wait(3)
local K = Enum.KeyCode
local log = {}
local function v(x) return string.format("%.5g,%.5g,%.5g", x.X, x.Y, x.Z) end
local function said() task.wait(0.1) local s = table.concat(log, ", ") table.clear(log) return "[" .. s .. "]" end
for _, k in { "Thumbstick2", "Thumbstick1Up", "ButtonX", "ButtonR2", "MouseWheel", "MouseLeftButton", "TouchPosition", "E" } do
	for _, moved in { false, true } do
		T(k .. (if moved then ", the mouse moved" else ""), function()
			if moved then vi:SendMousePosition(Vector2.new(700, 400)) task.wait(0.1) end
			CAS:BindActionAtPriority("x", function(_, s, io) table.insert(log, s.Name .. " " .. io.UserInputType.Name .. " " .. v(io.Position) .. " " .. v(io.Delta)) return Enum.ContextActionResult.Pass end, false, 5000, K[k])
			local c = UIS.InputBegan:Connect(function(io) table.insert(log, "UIS " .. v(io.Position)) end)
			vi:SendKey(true, K[k], false) local x = said() vi:SendKey(false, K[k], false) local y = said()
			CAS:UnbindAction("x") c:Disconnect() table.clear(log)
			return x, y, tostring(UIS.MouseBehavior), v(Vector3.new(UIS:GetMouseLocation().X, UIS:GetMouseLocation().Y, 0))
		end)
	end
end
