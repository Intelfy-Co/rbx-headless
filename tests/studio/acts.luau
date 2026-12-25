-- On a floor.
local UIS, Players = game:GetService("UserInputService"), game:GetService("Players")
local CAS = game:GetService("ContextActionService")
local me = Players.LocalPlayer
game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.Chat, false)
if not me.Character then me.CharacterAdded:Wait() end
local root = me.Character:WaitForChild("HumanoidRootPart")
local hum = me.Character:WaitForChild("Humanoid")
local ev = game.ReplicatedStorage:WaitForChild("Do")
task.wait(3)
local vi = UIS:CreateVirtualInput()
local function key(k, down) vi:SendKey(down, Enum.KeyCode[k], false) end
local function v3(v) return string.format("%.1f,%.1f,%.1f", v.X, v.Y, v.Z) end
local cam = workspace.CurrentCamera
local Pass, Sink = Enum.ContextActionResult.Pass, Enum.ContextActionResult.Sink
local heard = {}
local function say(name) return function(n, s, io) table.insert(heard, `{name}:{n}:{s.Name}:{io.KeyCode.Name}:{io.UserInputType.Name}`) end end
local function tell() local t = table.concat(heard, " ") table.clear(heard) return t end
UIS.InputBegan:Connect(function(io, gone) if io.KeyCode ~= Enum.KeyCode.Unknown then table.insert(heard, `began:{io.KeyCode.Name}:{gone}`) end end)
UIS.InputEnded:Connect(function(io, gone) if io.KeyCode ~= Enum.KeyCode.Unknown then table.insert(heard, `ended:{io.KeyCode.Name}:{gone}`) end end)
local function press(...) for _, k in { ... } do key(k, true) end task.wait(0.15) local d = v3(hum.MoveDirection) for _, k in { ... } do key(k, false) end task.wait(0.1) return d end
local ok, why = pcall(function()
	for _, k in { "W", "Up", "A", "Left", "Right", "Space", "I", "E", "PageUp", "LeftShift" } do local ok2, e = pcall(press, k) P("plain " .. k, if ok2 then e else e:sub(1, 90), tell()) task.wait(if k == "Space" then 0.8 else 0) end
	for _, a in { "CharacterForward", "CharacterBackward", "CharacterLeft", "CharacterRight", "CharacterJump" } do
		local f = say("own")
		CAS:BindAction("mine", function(...) f(...) return Pass end, false, Enum.PlayerActions[a])
		local bits = {}
		for _, k in { "W", "S", "A", "D", "Up", "Down", "Left", "Right", "Space", "E", "ButtonA", "DPadUp", "Thumbstick1" } do local ok2, e = pcall(press, k) table.insert(bits, k .. "=" .. (if ok2 then e else "refused") .. " " .. tell()) end
		P("pass " .. a, "\n   " .. table.concat(bits, "\n   "))
		CAS:UnbindAction("mine") tell()
	end
	local f = say("sinks")
	CAS:BindAction("sinks", function(...) f(...) return Sink end, false, Enum.KeyCode.W)
	P("W sunk", press("W"), tell()) P("Up beside it", press("Up"), tell())
	CAS:UnbindAction("sinks") tell()
	CAS:BindAction("sinks", function(...) f(...) return Sink end, false, Enum.PlayerActions.CharacterForward)
	P("forward sunk", press("W"), tell()) P("Up too", press("Up"), tell())
	CAS:UnbindAction("sinks") tell()
	CAS:BindActionAtPriority("sinks", function(...) f(...) return Sink end, false, 1999, Enum.KeyCode.W)
	P("W below", press("W"), tell()) CAS:UnbindAction("sinks") tell()
	CAS:BindActionAtPriority("sinks", function(...) f(...) return Sink end, false, 1999, Enum.PlayerActions.CharacterForward)
	P("forward below", press("W"), tell()) CAS:UnbindAction("sinks") tell()
	key("W", true) task.wait(0.1)
	CAS:BindAction("sinks", function(...) f(...) return Sink end, false, Enum.KeyCode.W) task.wait(0.1)
	P("bound while W is held", v3(hum.MoveDirection), tell()) key("W", false) task.wait(0.1) P("then let go", v3(hum.MoveDirection), tell())
	CAS:UnbindAction("sinks") tell()
	key("W", true) task.wait(0.1)
	CAS:BindAction("sinks", function(...) f(...) return Sink end, false, Enum.PlayerActions.CharacterForward) task.wait(0.1)
	P("forward bound while W is held", v3(hum.MoveDirection), tell()) key("W", false) task.wait(0.1) P("let go of that", v3(hum.MoveDirection), tell())
	CAS:UnbindAction("sinks") tell()
	CAS:UnbindAction("moveForwardAction") P("moveForwardAction unbound", press("W"), press("S")) tell()
	local c = require(me.PlayerScripts.PlayerModule):GetControls() c:Disable() c:Enable() task.wait(0.1) P("bound again", press("W")) tell()
	key("W", true) key("D", true) task.wait(0.1) key("W", false) task.wait(0.1) P("D stays", v3(hum.MoveDirection)) key("D", false) task.wait(0.1) tell()
	CAS:UnbindAllActions() P("all unbound", press("W"), press("Space")) task.wait(1) c:Disable() c:Enable() tell()
	-- A box in focus.
	local gui = Instance.new("ScreenGui") gui.Parent = me.PlayerGui local box = Instance.new("TextBox") box.Size = UDim2.fromOffset(200, 50) box.Parent = gui task.wait(0.3)
	key("W", true) task.wait(0.1) box:CaptureFocus() task.wait(0.1) P("focused with W held", v3(hum.MoveDirection), v3(c:GetMoveVector())) box:ReleaseFocus() task.wait(0.1) P("focus let go", v3(hum.MoveDirection), v3(c:GetMoveVector())) key("W", false) task.wait(0.1) tell()
	tell()
end)
P("ran", ok, why)
