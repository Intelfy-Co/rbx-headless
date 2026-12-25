local me = game:GetService("Players").LocalPlayer
local input, area = game:GetService("UserInputService"), game:GetService("GuiService")
local ask = game.ReplicatedStorage:WaitForChild("Ask")
if not me.Character then
	me.CharacterAdded:Wait()
end
local pg = me:WaitForChild("PlayerGui")
task.wait(9)
local out, heard = {}, {}
for _, e in { "TouchTap", "TouchTapInWorld", "TouchLongPress", "TouchPan", "TouchSwipe", "InputBegan", "InputEnded" } do
	(input :: any)[e]:Connect(function(...)
		local a = { ... }
		table.insert(heard, e .. " " .. tostring(a[#a]))
	end)
end
local vi = input:CreateVirtualInput()
local Begin, Change, End = Enum.UserInputState.Begin, Enum.UserInputState.Change, Enum.UserInputState.End
local function touch(state, x, y)
	vi:SendTouch(1, state, Vector2.new(x, y) - area:GetInsetArea(Enum.ScreenInsets.None).Min)
	task.wait(0.05)
end
local function try(name, x, y)
	table.clear(heard)
	touch(Begin, x, y)
	touch(End, x, y)
	task.wait(0.3)
	table.insert(out, `{name} tap = {table.concat(heard, ", ")}`)
	table.clear(heard)
	touch(Begin, x, y)
	task.wait(0.6)
	touch(End, x, y)
	task.wait(0.3)
	table.insert(out, `{name} hold = {table.concat(heard, ", ")}`)
	table.clear(heard)
	touch(Begin, x, y)
	touch(Change, x + 20, y)
	touch(End, x + 20, y)
	task.wait(0.3)
	table.insert(out, `{name} pan = {table.concat(heard, ", ")}`)
end
local function screen()
	local g = Instance.new("ScreenGui")
	g.Parent = pg
	return g
end
local function put(g, class, x, set)
	local o = Instance.new(class)
	o.Position, o.Size = UDim2.fromOffset(x, 20), UDim2.fromOffset(60, 40)
	for k, v in set or {} do
		o[k] = v
	end
	o.Parent = g
	return o
end
try("nothing", 520, 40)
local one = screen()
local a = put(one, "Frame", 500, { Active = true })
local b = put(one, "Frame", 600)
task.wait(0.2)
try("active", 520, 40)
try("inactive", 620, 40)
local two = screen()
local c = put(two, "TextButton", 700)
task.wait(0.2)
try("button", 720, 40)
b.TouchTap:Connect(function() end)
try("active, other hears", 520, 40)
try("inactive that hears", 620, 40)
try("button of another screen", 720, 40)
b.Parent = nil
try("the hearer gone", 520, 40)
c.TouchPan:Connect(function() end)
try("button hears pans", 720, 40)
c.Active = false
try("inactive button", 720, 40)
local jump = pg:FindFirstChild("JumpButton", true)
if jump and jump.Visible then
	local at = jump.AbsolutePosition + jump.AbsoluteSize / 2
	try("jump button", at.X // 1, at.Y // 1)
end
ask:InvokeServer("tell", table.concat(out, "\n"))
