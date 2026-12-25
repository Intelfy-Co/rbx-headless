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
local K, J, L = Enum.KeyCode.K, Enum.KeyCode.J, Enum.KeyCode.L
local function bind(name, priority, ...)
	local label = name
	cas:BindActionAtPriority(name, function(got, state)
		note(`{label} {state.Name}`)
	end, false, priority, ...)
	note("bound " .. name)
end
local function unbind(name)
	cas:UnbindAction(name)
	note("unbound " .. name)
end
bind("a", 10, K, J)
bind("b", 5, K)
flush("b under a")
unbind("b")
flush("b gone from under a")
bind("b", 20, J, K)
flush("b over a on both")
bind("c", 15, K, L)
flush("c between")
unbind("a")
flush("a gone from the bottom")
unbind("c")
flush("c gone from under b")
bind("b", 1, L)
flush("b bound to another key")
unbind("b")
bind("a", 10, K, K)
flush("a twice on one key")
unbind("a")
flush("a gone from one key")
bind("a", 10)
flush("a on no key")
unbind("a")
flush("a gone from no key")
bind("a", 10, K, J)
bind("a", 10, K, J)
flush("a again")
cas:UnbindAllActions()
bind("a", 10, K)
flush("a after all were unbound")
-- One that fails, and one that waits.
cas:UnbindAllActions()
cas:BindAction("bad", function(_, state)
	note(`bad {state.Name}`)
	error("bad action")
end, false, K)
bind("under", 5, K)
key(K, true)
flush("an action that fails")
key(K, false)
cas:UnbindAllActions()
flush("and its end")
cas:BindAction("waits", function(_, state)
	note(`waits {state.Name}`)
	task.wait(0.1)
	note("waited")
	return Enum.ContextActionResult.Pass
end, false, K)
bind("under", 5, K)
key(K, true)
flush("an action that waits")
key(K, false)
flush("and lets go")
cas:UnbindAction("waits")
note("unbound waits")
flush("waits gone")
cas:UnbindAllActions()
-- Results that are not what they should be.
for i, r in { false, true, 0, 1, "Pass", "Sink", Enum.ContextActionResult.Sink } do
	cas:BindAction("r", function(_, state)
		if state == Enum.UserInputState.Begin then
			note("r")
		end
		return r
	end, false, K)
	bind("under", 5, K)
	table.clear(heard)
	key(K, true)
	key(K, false)
	flush(`result {typeof(r)} {tostring(r)}`)
	cas:UnbindAllActions()
end

-- Listening to Equipped once a tool is held.
ask:InvokeServer("tool", { Name = "One" })
local one = me.Backpack:WaitForChild("One")
local hum = me.Character:WaitForChild("Humanoid")
local function listen2(name)
	return function(...)
		note(`{name} {select("#", ...)} {typeof((...))}`)
	end
end
one.Equipped:Connect(listen2("first"))
hum:EquipTool(one)
flush("equipped")
one.Equipped:Connect(listen2("second"))
note("connected")
flush("second listener")
one.Equipped:Once(listen2("once"))
note("once")
flush("once")
one.Unequipped:Connect(listen2("unequipped"))
one.Activated:Connect(listen2("activated"))
note("others")
flush("others")
hum:UnequipTools()
one.Equipped:Connect(listen2("third"))
note("away")
flush("away")
hum:EquipTool(one)
flush("again")
ask:InvokeServer("relisten")
flush("server listens late")
-- Two tools in the hand at once.
ask:InvokeServer("tool", { Name = "Two" })
local two = me.Backpack:WaitForChild("Two")
two.Parent = me.Character
for _, t in { one, two } do
	t.Activated:Connect(function() note("on " .. t.Name) end)
	t.Deactivated:Connect(function() note("off " .. t.Name) end)
end
flush("both held")
table.clear(heard)
move(SKY)
click(SKY)
flush("click with both")
one.Enabled = false
click(SKY)
flush("the first one off")
-- With the mouse's events and an action that takes the press only.
hum:UnequipTools()
one.Enabled = true
hum:EquipTool(one)
flush("one again")
cas:BindAction("press", function(_, state)
	return if state == Enum.UserInputState.Begin then Enum.ContextActionResult.Sink else Enum.ContextActionResult.Pass
end, false, B1)
click(SKY)
flush("press taken")
cas:UnbindAllActions()
-- The first press on a button the mouse did not move onto.
local gui = Instance.new("ScreenGui")
gui.IgnoreGuiInset = true
gui.Parent = me.PlayerGui
local at = place("A")
local o = Instance.new("TextButton")
o.AnchorPoint, o.Position, o.Size, o.Parent = Vector2.one / 2, UDim2.fromOffset(at.X, at.Y), UDim2.fromOffset(60, 60), gui
input.InputBegan:Connect(function(io, sunk) if io.UserInputType == B1 then note(`began {sunk}`) end end)
input.InputEnded:Connect(function(io, sunk) if io.UserInputType == B1 then note(`ended {sunk}`) end end)
o.MouseButton1Down:Connect(function() note("button down") end)
o.Activated:Connect(function() note("button activated") end)
o.MouseEnter:Connect(function() note("button enter") end)
task.wait(0.2)
click("A")
flush("button without a move")
click("A")
flush("button once more")
move(SKY)
move("A")
click("A")
flush("button with a move")
ask:InvokeServer("tell", table.concat(out, "\n"))
