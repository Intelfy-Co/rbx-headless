local me = game:GetService("Players").LocalPlayer
local input, cas, prompts = game:GetService("UserInputService"), game:GetService("ContextActionService"), game:GetService("ProximityPromptService")
local ask = game.ReplicatedStorage:WaitForChild("Ask")
if not me.Character then
	me.CharacterAdded:Wait()
end
local pg, area = me:WaitForChild("PlayerGui"), game:GetService("GuiService")
while area:GetGuiInset().Y == 0 or not pg:FindFirstChild("ThumbstickStart", true) do
	task.wait()
end
task.wait(6)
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
local Begin, Change, End = Enum.UserInputState.Begin, Enum.UserInputState.Change, Enum.UserInputState.End
local B1, T = Enum.UserInputType.MouseButton1, Enum.UserInputType.Touch
local function place(name)
	if typeof(name) == "Vector2" then
		return name
	end
	local at = if typeof(name) == "Vector3" then name else workspace:FindFirstChild(name, true).Position
	local p = cam:WorldToScreenPoint(at)
	return Vector2.new(p.X // 1, p.Y // 1)
end
local function touch(id, state, on)
	vi:SendTouch(id, state, place(on) - area:GetInsetArea(Enum.ScreenInsets.None).Min)
	task.wait(0.05)
end
local function tap(on)
	touch(1, Begin, on)
	touch(1, End, on)
	task.wait(0.1)
end
local function action(name, result)
	return function(got, state, io)
		note(`{got} {state.Name} {io.UserInputType.Name}`)
		return result
	end
end
local hum = me.Character:WaitForChild("Humanoid")
ask:InvokeServer("tool", { Name = "One" })
ask:InvokeServer("tool", { Name = "Manual", ManualActivationOnly = true })
local one, manual = me.Backpack:WaitForChild("One"), me.Backpack:WaitForChild("Manual")
for _, tool in { one, manual } do
	for _, e in { "Activated", "Deactivated" } do
		(tool :: any)[e]:Connect(function() note(`{e} {tool.Name}`) end)
	end
end
flush("start")
local size = cam.ViewportSize
-- On the thumbstick's side and the other, a detector and nothing.
for _, name in { "A", "B", "Plain", "Own", "Inner" } do
	tap(name)
	flush("tap " .. name)
end
touch(1, Begin, "Own")
task.wait(0.6)
flush("held on Own")
touch(1, End, "Own")
flush("long press on Own")
touch(1, Begin, "Own")
touch(1, Change, "Inner")
touch(1, Change, "Own")
touch(1, End, "Own")
flush("off Own and back")
touch(1, Begin, "Own")
touch(1, Change, place("Own") + Vector2.new(3, 0))
touch(1, End, place("Own") + Vector2.new(3, 0))
flush("a little drag on Own")
touch(1, Begin, "Own")
touch(1, Change, place("Own") + Vector2.new(9, 0))
touch(1, End, place("Own") + Vector2.new(9, 0))
flush("more of a drag on Own")
touch(1, Begin, "Own")
touch(2, Begin, "Inner")
touch(1, End, "Own")
touch(2, End, "Inner")
flush("two fingers")
local free = Vector2.new(size.X * 0.7, 40) // 1
mouse.Button1Down:Connect(function() note("mouse down") end)
mouse.Button1Up:Connect(function() note("mouse up") end)
input.TouchTap:Connect(function(_, sunk) note(`tap {sunk}`) end)
input.TouchTapInWorld:Connect(function(_, sunk) note(`world {sunk}`) end)
input.TouchLongPress:Connect(function(_, state, sunk) note(`long {state.Name} {sunk}`) end)
input.InputBegan:Connect(function(io, sunk) note(`began {io.UserInputType.Name} {sunk}`) end)
input.InputEnded:Connect(function(io, sunk) note(`ended {io.UserInputType.Name} {sunk}`) end)
tap("Own")
flush("order on Own")
for _, tool in { one, manual } do
	hum:EquipTool(tool)
	task.wait(0.2)
	flush(tool.Name .. " in the hand")
	touch(1, Begin, free)
	flush(tool.Name .. " down")
	touch(1, End, free)
	flush(tool.Name .. " up")
	tap("Own")
	flush(tool.Name .. " on Own")
	tap("A")
	flush(tool.Name .. " on A")
	touch(1, Begin, free)
	task.wait(0.7)
	touch(1, End, free)
	flush(tool.Name .. " long press")
	touch(1, Begin, free)
	for i = 1, 5 do
		touch(1, Change, free + Vector2.new(i * 8, 0))
	end
	touch(1, End, free + Vector2.new(40, 0))
	flush(tool.Name .. " drag")
	touch(1, Begin, free)
	touch(2, Begin, free + Vector2.new(60, 0))
	touch(1, End, free)
	touch(2, End, free + Vector2.new(60, 0))
	flush(tool.Name .. " two fingers")
end
hum:EquipTool(one)
task.wait(0.2)
table.clear(heard)
ask:InvokeServer("heard")
-- The jump button, a frame, and buttons.
local jump = pg:FindFirstChild("JumpButton", true)
tap(jump.AbsolutePosition + jump.AbsoluteSize // 2)
flush("the jump button")
local gui = Instance.new("ScreenGui")
gui.Parent = pg
local function cover(class, set)
	local o = Instance.new(class)
	o.AnchorPoint, o.Position, o.Size = Vector2.one / 2, UDim2.fromOffset(free.X, free.Y), UDim2.fromOffset(60, 40)
	for k, v in set or {} do
		o[k] = v
	end
	o.Parent = gui
	task.wait(0.2)
	return o
end
for _, c in { { "Frame" }, { "Frame", { Active = true } }, { "TextButton" }, { "TextButton", { Active = false } } } do
	local o = cover(c[1], c[2])
	tap(free)
	flush(`{c[1]} {if c[2] then tostring(c[2].Active) else ""} tapped`)
	o:Destroy()
end
-- Actions bound to touches, and to the mouse's button.
for _, kind in { T, B1 } do
	for _, result in { Enum.ContextActionResult.Sink, Enum.ContextActionResult.Pass } do
		cas:BindAction("act", action("act", result), false, kind)
		touch(1, Begin, free)
		touch(1, Change, free + Vector2.new(2, 0))
		touch(1, End, free)
		task.wait(0.1)
		flush(`{kind.Name} bound, {result.Name}`)
		cas:UnbindAction("act")
		table.clear(heard)
	end
end
hum:UnequipTools()
task.wait(0.2)
table.clear(heard)
ask:InvokeServer("heard")
cas:BindAction("act", action("act"), false, T)
tap("Own")
flush("Own with touches bound")
cas:UnbindAction("act")
table.clear(heard)
local o = cover("TextButton")
cas:BindAction("act", action("act"), false, T)
tap(free)
flush("a button with touches bound")
cas:UnbindAction("act")
o:Destroy()
ask:InvokeServer("tell", table.concat(out, "\n"))
