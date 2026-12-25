local me = game:GetService("Players").LocalPlayer
local input, cas, prompts = game:GetService("UserInputService"), game:GetService("ContextActionService"), game:GetService("ProximityPromptService")
local ask = game.ReplicatedStorage:WaitForChild("Ask")
if not me.Character then
	me.CharacterAdded:Wait()
end
task.wait(3)
game.StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat, false)
local out, heard = {}, {}
local function note(text)
	table.insert(heard, text)
end
local function flush(name)
	task.wait(0.3)
	table.insert(out, `{name} = {table.concat(heard, ", ")} | {ask:InvokeServer("heard")}`)
	table.clear(heard)
end
local function listen(d)
	d.MouseClick:Connect(function(p) note(`click {d.Parent.Name}`) end)
	d.RightMouseClick:Connect(function(p) note(`right {d.Parent.Name}`) end)
	d.MouseHoverEnter:Connect(function(p) note(`enter {d.Parent.Name}`) end)
	d.MouseHoverLeave:Connect(function(p) note(`leave {if d.Parent then d.Parent.Name else "gone"}`) end)
end
workspace.DescendantAdded:Connect(function(d)
	if d:IsA("ClickDetector") then
		listen(d)
	end
end)
local cam, mouse = workspace.CurrentCamera, me:GetMouse()
cam.CameraType = Enum.CameraType.Scriptable
local O = Vector3.new(0, 500, 0)
cam.CFrame = CFrame.new(O)
ask:InvokeServer("build")
task.wait(1)
cam.CFrame = CFrame.new(O)
local vi = input:CreateVirtualInput()
local B1, B2 = Enum.UserInputType.MouseButton1, Enum.UserInputType.MouseButton2
local function place(name)
	local at = if typeof(name) == "Vector3" then name else workspace:FindFirstChild(name, true).Position
	local p = cam:WorldToViewportPoint(at)
	return Vector2.new(p.X // 1, p.Y // 1)
end
local function move(to)
	vi:SendMousePosition(place(to))
	task.wait(0.1)
end
local function press(on, down, button)
	vi:SendMouseButton(place(on), button or B1, down)
	task.wait(0.05)
end
local function click(on, button)
	press(on, true, button)
	press(on, false, button)
end
local SKY = O + Vector3.new(0, -14, -30)
move(SKY)
flush("sky")
for _, name in { "A", "B", "Far", "Plain", "Inner", "Own", "Zero", "Behind", "Behind2", "Behind3", "Behind4", "Unseen" } do
	move(name)
	flush("over " .. name)
	click(name)
	flush("click " .. name)
end
move(SKY)
flush("back over the sky")
move("A")
click("A", B2)
flush("right click")
-- Pressed on one and let go on another.
press("A", true)
press("B", false)
flush("A to B")
press("A", true)
move("B")
press("A", false)
flush("A, B and A again")
press(SKY, true)
press("A", false)
flush("sky to A")
press("A", true)
press("A", true, B2)
press("A", false)
press("A", false, B2)
flush("both buttons")
press("A", true)
press(SKY, false)
flush("A to the sky")
-- Two parts of one model, whose detector is one.
press("Inner", true)
press("Own", false)
flush("Inner to Own")
-- What the interface takes.
do
	local gui = Instance.new("ScreenGui")
	gui.IgnoreGuiInset = true
	local at = place("A")
	local frame = Instance.new("Frame")
	frame.AnchorPoint, frame.Position, frame.Size = Vector2.one / 2, UDim2.fromOffset(at.X, at.Y), UDim2.fromOffset(60, 60)
	frame.Parent = gui
	gui.Parent = me.PlayerGui
	move(SKY)
	flush("frame, before")
	move("A")
	click("A")
	flush("under a frame")
	frame.Active = true
	move(SKY)
	move("A")
	click("A")
	flush("under an active frame")
	local button = Instance.new("TextButton")
	button.AnchorPoint, button.Position, button.Size, button.Parent = frame.AnchorPoint, frame.Position, frame.Size, gui
	frame:Destroy()
	move(SKY)
	move("A")
	click("A")
	flush("under a button")
	press("A", true)
	button:Destroy()
	press("A", false)
	flush("button gone before the lift")
	gui:Destroy()
end
-- How far it reaches from the character, which looks from its root.
move(SKY)
flush("gui gone")
for _, reach in { 21.5, 23, 24, 25, 26, 27, 28 } do
	ask:InvokeServer("reach", { "A", reach })
	task.wait(0.2)
	click("A")
	flush("reach " .. reach)
end
ask:InvokeServer("reach", { "A", 32 })
-- The hover ends when the character walks away.
move("A")
flush("near")
ask:InvokeServer("walk", O + Vector3.new(100, -8, -20))
flush("walked away")
click("A")
flush("click from away")
ask:InvokeServer("walk", O + Vector3.new(0, -8, -20))
flush("back")
-- A camera that turns moves what is under the mouse.
cam.CFrame = CFrame.new(O) * CFrame.Angles(0, 0.3, 0)
flush("turned")
cam.CFrame = CFrame.new(O)
flush("turned back")
ask:InvokeServer("destroy", "A")
flush("destroyed")
-- A bound action that takes the button.
cas:BindAction("grab", function(name, state)
	note(`{name} {state.Name}`)
end, false, B1)
move("B")
click("B")
flush("button bound")
cas:UnbindAction("grab")
cas:BindAction("pass", function(name, state)
	note(`{name} {state.Name}`)
	return Enum.ContextActionResult.Pass
end, false, B1)
click("B")
flush("button bound and passed")
cas:UnbindAction("pass")
-- With InputBegan and the Mouse, in order.
local links = {
	input.InputBegan:Connect(function(io, sunk) if io.UserInputType ~= Enum.UserInputType.MouseMovement then note(`began {io.UserInputType.Name} {sunk}`) end end),
	input.InputEnded:Connect(function(io, sunk) if io.UserInputType ~= Enum.UserInputType.MouseMovement then note(`ended {io.UserInputType.Name} {sunk}`) end end),
	mouse.Button1Down:Connect(function() note("mouse down") end),
	mouse.Button1Up:Connect(function() note("mouse up") end),
}
click("B")
flush("order")

-- Tools.
local function watch(tool)
	for _, e in { "Activated", "Deactivated", "Equipped", "Unequipped" } do
		(tool :: any)[e]:Connect(function(...) note(`{e} {tool.Name} {select("#", ...)}`) end)
	end
end
me.Backpack.ChildAdded:Connect(function(o) note(`backpack + {o.Name}`) end)
me.Backpack.ChildRemoved:Connect(function(o) note(`backpack - {o.Name}`) end)
local character, hum = me.Character, me.Character:WaitForChild("Humanoid")
character.ChildAdded:Connect(function(o) note(`character + {o.Name}`) end)
character.ChildRemoved:Connect(function(o) note(`character - {o.Name}`) end)
for _, set in { { Name = "One" }, { Name = "Manual", ManualActivationOnly = true }, { Name = "Off", Enabled = false }, { Name = "Two" } } do
	ask:InvokeServer("tool", set)
	watch(me.Backpack:WaitForChild(set.Name))
	flush("given " .. set.Name)
end
local function key(code, down)
	vi:SendKey(down, code, false)
	task.wait(0.05)
end
hum:EquipTool(me.Backpack.One)
flush("equip One")
move(SKY)
click(SKY)
flush("click with One")
click("B")
flush("click a detector with One")
press(SKY, true)
hum:UnequipTools()
flush("put away while held")
press(SKY, false)
flush("lifted")
hum:EquipTool(me.Backpack.One)
hum:EquipTool(me.Backpack.Two)
flush("One then Two")
character.Two:Activate()
flush("Activate")
character.Two:Activate()
flush("Activate again")
character.Two:Deactivate()
flush("Deactivate")
character.Two:Deactivate()
flush("Deactivate again")
click(SKY)
flush("click with Two")
hum:EquipTool(me.Backpack.Manual)
click(SKY)
flush("click with Manual")
character.Manual:Activate()
flush("Activate Manual")
hum:EquipTool(me.Backpack.Off)
click(SKY)
flush("click with Off")
character.Off:Activate()
flush("Activate Off")
hum:UnequipTools()
flush("put away")
me.Backpack.One.Parent = character
flush("One by Parent")
me.Backpack.Two.Parent = character
flush("Two by Parent")
hum:UnequipTools()
flush("put both away")
for _, link in links do
	link:Disconnect()
end

-- Prompts.
for _, e in { "PromptShown", "PromptHidden", "PromptTriggered", "PromptTriggerEnded", "PromptButtonHoldBegan", "PromptButtonHoldEnded" } do
	(prompts :: any)[e]:Connect(function(prompt, ...) note(`{e} {prompt.Parent and prompt.Parent.Name}`) end)
end
local E, F = Enum.KeyCode.E, Enum.KeyCode.F
local function prompt(name, at, set)
	ask:InvokeServer("prompt", { Name = name, At = at, Set = set })
	local p = workspace:WaitForChild(name):WaitForChild("ProximityPrompt")
	for _, e in { "Triggered", "TriggerEnded", "PromptButtonHoldBegan", "PromptButtonHoldEnded", "PromptShown", "PromptHidden" } do
		(p :: any)[e]:Connect(function(...) note(`own {e} {name} {select("#", ...)}`) end)
	end
	return p
end
local near = O + Vector3.new(0, -8, -20)
local p1 = prompt("P1", Vector3.new(3, -8, -26), { RequiresLineOfSight = false })
flush("prompt shown")
key(E, true)
flush("E down")
key(E, false)
flush("E up")
key(F, true)
key(F, false)
flush("another key")
ask:InvokeServer("set", { "P1", "HoldDuration", 0.5 })
task.wait(0.2)
key(E, true)
key(E, false)
flush("too short a hold")
key(E, true)
task.wait(0.6)
flush("held")
key(E, false)
flush("held, let go")
key(E, true)
ask:InvokeServer("set", { "P1", "Enabled", false })
flush("turned off while held")
key(E, false)
flush("off, let go")
ask:InvokeServer("set", { "P1", "Enabled", true })
flush("on again")
key(E, true)
ask:InvokeServer("walk", O + Vector3.new(100, -8, -20))
flush("walked away while held")
key(E, false)
flush("away, let go")
ask:InvokeServer("walk", near)
flush("back at the prompt")
ask:InvokeServer("set", { "P1", "HoldDuration", 0 })
key(E, true)
ask:InvokeServer("walk", O + Vector3.new(100, -8, -20))
flush("triggered, then away")
key(E, false)
flush("triggered, away, let go")
ask:InvokeServer("walk", near)
flush("back once more")
p1:InputHoldBegin()
flush("InputHoldBegin")
p1:InputHoldEnd()
flush("InputHoldEnd")
-- A second one, and which of them shows.
local p2 = prompt("P2", Vector3.new(-6, -8, -26), { RequiresLineOfSight = false })
flush("a second prompt")
cam.CFrame = CFrame.lookAt(O + Vector3.new(0, -4, 0), O + Vector3.new(-6, -8, -26))
flush("looking at the second")
cam.CFrame = CFrame.lookAt(O + Vector3.new(0, -4, 0), O + Vector3.new(3, -8, -26))
flush("looking at the first")
ask:InvokeServer("set", { "P2", "KeyboardKeyCode", F })
flush("the second on F")
key(F, true)
key(F, false)
flush("F")
ask:InvokeServer("set", { "P2", "Exclusivity", Enum.ProximityPromptExclusivity.AlwaysShow })
flush("the second always")
ask:InvokeServer("set", { "P1", "Exclusivity", Enum.ProximityPromptExclusivity.OneGlobally })
flush("the first alone")
prompts.MaxPromptsVisible = 0
flush("none allowed")
prompts.MaxPromptsVisible = 16
prompts.Enabled = false
flush("service off")
prompts.Enabled = true
flush("service on")
cam.CFrame = CFrame.lookAt(O, O + Vector3.zAxis)
flush("camera turned away")
-- How far a prompt reaches.
ask:InvokeServer("destroy", "P2")
ask:InvokeServer("set", { "P1", "MaxActivationDistance", 10 })
cam.CFrame = CFrame.lookAt(O + Vector3.new(0, -4, 0), O + Vector3.new(3, -8, -26))
for _, d in { 14, 12.5, 11.5, 10.5, 9.8 } do
	ask:InvokeServer("walk", O + Vector3.new(3, -8, -26 + d))
	flush("prompt at " .. d)
end
ask:InvokeServer("tell", table.concat(out, "\n"))
