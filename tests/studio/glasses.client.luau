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
ask:InvokeServer("glasses")
cam.CFrame = CFrame.new(O) * CFrame.Angles(0, math.pi, 0)
task.wait(0.5)
for i = 1, 8 do
	move("T" .. i)
	flush("behind glass " .. i)
end
move("T1")
flush("the first again")
for _, t in { 0.95, 0.951, 0.95, 0.96, 0.95 } do
	ask:InvokeServer("clearer", t)
	flush(`{#out} the first at {t}`)
end
for i, t in { 0.95, 0.951, 0.95, 0.949 } do
	workspace.G1.Transparency = t
	flush(`{i} here at {t}`)
end
for _, set in { { "Transparency", 1 }, { "CanCollide", true }, { "CanQuery", false }, { "CanQuery", true }, { "CanCollide", false }, { "CanTouch", true }, { "CanCollide", true }, { "Transparency", 0.96 }, { "Locked", true }, { "CanQuery", false }, { "CanCollide", false }, { "CanQuery", false } } do
	ask:InvokeServer("glass", set)
	flush(`{#out} {set[1]} {set[2]}`)
end
ask:InvokeServer("destroy", "G1")
flush("no glass")
move("G4")
move("T4")
for _, set in { { "Transparency", 1 }, { "CanCollide", false }, { "CanTouch", false }, { "CanQuery", false } } do
	workspace.G4[set[1]] = set[2]
	flush(`T4 {#out} {set[1]} {set[2]}`)
end
workspace.G4:Destroy()
flush("T4 alone")
note(tostring(mouse.Target))
flush("target")
ask:InvokeServer("tell", table.concat(out, "\n"))
