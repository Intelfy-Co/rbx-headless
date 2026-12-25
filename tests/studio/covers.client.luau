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
local function key(code, down)
	vi:SendKey(down, code, false)
	task.wait(0.05)
end
-- What a press needs, when the mouse left and came back before the lift.
move("A")
press("A", true)
move("B")
move("A")
press("A", false)
flush("left and back")
press("A", true)
move(SKY)
move("A")
press("A", false)
flush("over the sky and back")
-- Inner and Own are parts of one model: over from one to the other.
move("Inner")
press("Inner", true)
move("Own")
press("Own", false)
flush("within the model")
-- What an interface does to a mouse at rest.
move("A")
flush("on A")
local gui = Instance.new("ScreenGui")
gui.IgnoreGuiInset = true
gui.Parent = me.PlayerGui
local function cover(class, set)
	local at = place("A")
	local o = Instance.new(class)
	o.AnchorPoint, o.Position, o.Size = Vector2.one / 2, UDim2.fromOffset(at.X, at.Y), UDim2.fromOffset(60, 60)
	for k, v in set or {} do
		o[k] = v
	end
	o.Parent = gui
	task.wait(0.2)
	return o
end
for _, c in { { "Frame" }, { "Frame", { Active = true } }, { "TextButton" }, { "TextButton", { Active = false } }, { "TextButton", { Active = false, Interactable = false } }, { "TextLabel" }, { "TextBox" }, { "ScrollingFrame" }, { "ImageButton", { Visible = false } } } do
	local o = cover(c[1], c[2])
	local name = c[1]
	for k, v in c[2] or {} do
		name ..= ` {k} {v}`
	end
	flush(name .. " appears")
	click("A")
	flush(name .. " clicked")
	move(SKY)
	move("A")
	flush(name .. " back on it")
	o:Destroy()
	flush(name .. " gone")
end
-- Pressed on it, covered, and let go.
press("A", true)
local o = cover("TextButton")
press("A", false)
flush("covered before the lift")
o:Destroy()
flush("uncovered")
-- Bound actions and the hover.
local function action(name, result)
	return function(got, state, io)
		note(`{got} {state.Name} {io and io.UserInputType.Name} {io and io.UserInputState.Name} {io and io.KeyCode.Name}`)
		return result
	end
end
cas:BindAction("moves", action("moves"), false, Enum.UserInputType.MouseMovement)
flush("movement bound")
move("B")
flush("over B with the movement bound")
cas:UnbindAction("moves")
note("after")
flush("movement unbound")
-- What Unbind and Bind tell the functions.
local K, J = Enum.KeyCode.K, Enum.KeyCode.J
cas:BindAction("one", action("one"), false, K, J)
cas:BindAction("one", action("one again"), false, K)
note("bound again")
flush("one bound twice")
cas:BindAction("two", action("two"), false, K)
note("bound two")
flush("two over one")
key(K, true)
flush("K down")
cas:BindAction("three", action("three"), false, K)
note("bound three")
flush("three while K is down")
key(K, false)
flush("K up")
cas:UnbindAction("three")
note("unbound three")
flush("three unbound")
key(K, true)
cas:UnbindAction("two")
note("unbound two")
flush("two unbound while K is down")
key(K, false)
flush("K up after")
cas:UnbindAllActions()
note("unbound all")
flush("all unbound")
cas:BindAction("p", action("p", Enum.ContextActionResult.Pass), false, K)
cas:BindActionAtPriority("low", action("low"), false, 100, K)
key(K, true)
flush("passed on")
cas:UnbindAction("p")
note("unbound p")
flush("p unbound")
key(K, false)
flush("low alone")
cas:UnbindAction("low")
cas:UnbindAction("none")
flush("nothing left")

-- Tools and detectors.
local function watch(tool)
	for _, e in { "Activated", "Deactivated", "Equipped", "Unequipped" } do
		(tool :: any)[e]:Connect(function(...) note(`{e} {tool.Name} {select("#", ...)}`) end)
	end
end
for _, set in { { Name = "One" }, { Name = "Manual", ManualActivationOnly = true }, { Name = "Off", Enabled = false } } do
	ask:InvokeServer("tool", set)
	watch(me.Backpack:WaitForChild(set.Name))
end
flush("tools")
local character, hum = me.Character, me.Character:WaitForChild("Humanoid")
for _, name in { "One", "Manual", "Off" } do
	move("A")
	flush("on A before " .. name)
	hum:EquipTool(me.Backpack[name])
	flush(name .. " in the hand")
	click("A")
	flush(name .. " clicked on A")
	click("A", B2)
	flush(name .. " right clicked on A")
	move("B")
	flush(name .. " over B")
	hum:UnequipTools()
	flush(name .. " put away on B")
	click("B")
	flush(name .. " away, click B")
end
hum:EquipTool(me.Backpack.One)
flush("One once more")
local b = cover("TextButton")
click("A")
flush("on a button")
press("A", true)
b:Destroy()
press("A", false)
flush("button gone before the lift")
press("A", true)
b = cover("TextButton")
press("A", false)
flush("button there before the lift")
b:Destroy()
b = cover("Frame")
click("A")
flush("on a frame")
b:Destroy()
cas:BindAction("grab", action("grab"), false, B1)
click("A")
flush("button bound")
cas:UnbindAction("grab")
flush("button free")
cas:BindAction("pass", action("pass", Enum.ContextActionResult.Pass), false, B1)
click("A")
flush("button passed")
cas:UnbindAction("pass")
press("A", true)
press("A", true, B2)
press("A", false, B2)
press("A", false)
flush("both buttons")
press("A", true)
character.One.Enabled = false
press("A", false)
flush("off before the lift")
press("A", true)
character.One.Enabled = true
press("A", false)
flush("on before the lift")
press("A", true)
hum:UnequipTools()
hum:EquipTool(me.Backpack.One)
press("A", false)
flush("put away and back before the lift")
mouse.Button1Down:Connect(function() note("mouse down") end)
mouse.Button1Up:Connect(function() note("mouse up") end)
character.One.Equipped:Connect(function(m)
	note(`icon {m == mouse}`)
	m.Button1Down:Connect(function() note("tool mouse down") end)
	m.Button1Up:Connect(function() note("tool mouse up") end)
end)
hum:UnequipTools()
hum:EquipTool(me.Backpack.One)
click("A")
flush("the tool's mouse")
hum:UnequipTools()
hum:EquipTool(me.Backpack.One)
hum:EquipTool(me.Backpack.Off)
hum:EquipTool(me.Backpack.One)
hum:EquipTool(me.Backpack.Manual)
flush("one after another")
local names = {}
for _, t in character:GetChildren() do
	if t:IsA("Tool") then
		table.insert(names, t.Name)
	end
end
note(table.concat(names, " "))
flush("held")
hum:UnequipTools()
table.clear(heard)
ask:InvokeServer("heard")
-- What reaches actions through an interface.
input.InputBegan:Connect(function(io, sunk) if io.UserInputType ~= Enum.UserInputType.MouseMovement then note(`began {io.UserInputType.Name} {sunk}`) end end)
input.InputEnded:Connect(function(io, sunk) if io.UserInputType ~= Enum.UserInputType.MouseMovement then note(`ended {io.UserInputType.Name} {sunk}`) end end)
input.InputChanged:Connect(function(io, sunk) note(`changed {io.UserInputType.Name} {sunk}`) end)
for _, c in { { "Frame" }, { "Frame", { Active = true } }, { "TextButton" }, { "TextButton", { Active = false } } } do
	for _, result in { Enum.ContextActionResult.Sink, Enum.ContextActionResult.Pass } do
		cas:BindAction("mouse", action("act", result), false, B1, Enum.UserInputType.MouseMovement)
		move(SKY)
		local on = cover(c[1], c[2])
		table.clear(heard)
		local name = `{c[1]} {if c[2] then tostring(c[2].Active) else ""} {result.Name}`
		move("A")
		flush(name .. ": moved")
		press("A", true)
		flush(name .. ": pressed")
		press("A", false)
		flush(name .. ": let go")
		press("A", true)
		table.clear(heard)
		press(SKY, false)
		flush(name .. ": let go elsewhere")
		press(SKY, true)
		table.clear(heard)
		press("A", false)
		flush(name .. ": pressed elsewhere")
		cas:UnbindAction("mouse")
		on:Destroy()
	end
end
ask:InvokeServer("tell", table.concat(out, "\n"))
