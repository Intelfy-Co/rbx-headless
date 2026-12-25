local me = game:GetService("Players").LocalPlayer
local input, gui = game:GetService("UserInputService"), game:GetService("GuiService")
local ask = game.ReplicatedStorage:WaitForChild("Ask")
if not me.Character then
	me.CharacterAdded:Wait()
end
local pg = me:WaitForChild("PlayerGui")
local out = {}
local function fmt(v)
	if type(v) == "number" then
		return string.format("%.5g", v)
	elseif typeof(v) == "Vector2" then
		return string.format("%.5g,%.5g", v.X, v.Y)
	elseif typeof(v) == "Vector3" then
		return string.format("%.4f,%.4f,%.4f", v.X, v.Y, v.Z)
	elseif typeof(v) == "UDim2" then
		return string.format("%.4g,%.4g,%.4g,%.4g", v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset)
	elseif typeof(v) == "Rect" then
		return string.format("%.4g,%.4g,%.4g,%.4g", v.Min.X, v.Min.Y, v.Max.X, v.Max.Y)
	elseif typeof(v) == "Color3" then
		return string.format("%.3g,%.3g,%.3g", v.R, v.G, v.B)
	elseif typeof(v) == "EnumItem" then
		return v.Name
	end
	return tostring(v)
end
local function P(name, ...)
	local a = table.pack(...)
	for i = 1, a.n do
		a[i] = fmt(a[i])
	end
	table.insert(out, name .. " = " .. table.concat(a, " | "))
end
local cam, mouse = workspace.CurrentCamera, me:GetMouse()
-- The simulated device takes a moment to reach the client, and the controls' first
-- fade five seconds.
while gui:GetGuiInset().Y == 0 or not pg:FindFirstChild("ThumbstickStart", true) do
	task.wait()
end
task.wait(6)

-- The screen, its areas and the camera.
local function screen(name)
	local kept = cam.CFrame
	cam.CameraType, cam.CFrame = Enum.CameraType.Scriptable, CFrame.new(0, 50, 0)
	task.wait(0.2)
	local size = cam.ViewportSize
	P(name .. " view", size, cam.FieldOfView, cam.DiagonalFieldOfView, cam.MaxAxisFieldOfView, pg.CurrentScreenOrientation)
	P(name .. " mouse's view", mouse.ViewSizeX, mouse.ViewSizeY)
	local top, bottom = gui:GetGuiInset()
	P(name .. " insets", top, bottom, gui.TopbarInset)
	for _, at in { Vector2.zero, size / 2, size, Vector2.new(100, 50), Vector2.new(-47, -20) } do
		local a, b = cam:ViewportPointToRay(at.X, at.Y), cam:ScreenPointToRay(at.X, at.Y)
		P(`{name} ray {fmt(at)}`, a.Origin, a.Direction, b.Origin, b.Direction)
	end
	for _, at in { Vector3.new(0, 50, -10), Vector3.new(5, 53, -10), Vector3.new(-14, 50, -10), Vector3.new(15.2, 50, -10), Vector3.new(0, 57.01, -10) } do
		local a, seen = cam:WorldToViewportPoint(at)
		local b, over = cam:WorldToScreenPoint(at)
		P(`{name} point {at}`, a, seen, b, over)
	end
	for _, view in { 70, 30, 100 } do
		cam.FieldOfView = view
		task.wait(0.1)
		for i, box in { Vector3.new(10, 4, 6), Vector3.new(1, 20, 1), Vector3.new(0.1, 0.1, 0.1) } do
			cam.CFrame = CFrame.new(0, 50, 0)
			cam:ZoomToExtents(CFrame.new(0, 50, -100) * CFrame.Angles(0, 0.3 * i, 0), box)
			P(`{name} zoom {view} {i}`, 100 + cam.CFrame.Z, cam.Focus.Z)
		end
	end
	cam.FieldOfView = 70
	for _, kind in Enum.ScreenInsets:GetEnumItems() do
		local g, all = Instance.new("ScreenGui"), Instance.new("Frame")
		g.ScreenInsets, g.Parent = kind, pg
		all.Size, all.Parent = UDim2.fromScale(1, 1), g
		task.wait(0.1)
		P(`{name} area {kind.Name}`, g.AbsolutePosition, g.AbsoluteSize, all.AbsolutePosition, all.AbsoluteSize, gui:GetInsetArea(kind))
		g:Destroy()
	end
	cam.CameraType, cam.CFrame = Enum.CameraType.Custom, kept
	task.wait(0.2)
end
screen("across")

-- Fingers, whose places count from the whole screen's corner.
local vi = input:CreateVirtualInput()
local S = Enum.UserInputState
local function touch(id, state, x, y)
	vi:SendTouch(id, state, Vector2.new(x, y) - gui:GetInsetArea(Enum.ScreenInsets.None).Min)
end

-- The thumbstick in a line.
local frame
local function look()
	frame = pg:FindFirstChild("DynamicThumbstickFrame", true)
	local list = {}
	for _, o in frame:GetChildren() do
		if o:IsA("ImageLabel") and (o.Visible or o.Name ~= "ThumbstickMiddle") then
			table.insert(list, string.format("%s %d,%d %d %.2f", o.Name:sub(11), o.Position.X.Offset, o.Position.Y.Offset, o.Size.X.Offset, o.ImageTransparency))
		end
	end
	return table.concat(list, "; ")
end
local unit = if math.min(cam.ViewportSize.X, cam.ViewportSize.Y) > 500 then 2 else 1
local row = 200 * unit
P("at rest", look(), frame.AbsolutePosition, frame.AbsoluteSize, frame.Size, frame.Position, frame.BackgroundTransparency)
for _, o in frame:GetChildren() do
	if o:IsA("ImageLabel") then
		P(o.Name, o.Image, o.ImageRectOffset, o.ImageRectSize, o.AnchorPoint, o.ZIndex, o.BackgroundTransparency, o.Visible)
	end
end
touch(1, S.Begin, 100, row)
task.wait(0.8)
P("down", look(), frame.BackgroundTransparency)
touch(1, S.Change, 101, row)
task.wait(0.3)
P("moved by one", look())
for _, d in { 2, 5, 10, 20, 30, 33, 36, 40, 43, 47, 53, 60, 70, 80, 90, 100, 110, 125, 140, 160, 180, 200, 240, 300 } do
	touch(1, S.Change, 100 + d * unit, row)
	task.wait(0.05)
	P(`dragged by {d}`, look())
end
touch(1, S.Change, 60, row - 50)
task.wait(0.05)
P("dragged back", look())
touch(1, S.End, 60, row - 50)
task.wait(0.4)
P("lifted", look())

-- How fast it walks.
local hum, root = me.Character:WaitForChild("Humanoid"), me.Character:WaitForChild("HumanoidRootPart")
local function pace()
	local v = root.AssemblyLinearVelocity
	return string.format("%.2f %.1f", hum.MoveDirection.Magnitude, Vector2.new(v.X, v.Z).Magnitude)
end
touch(1, S.Begin, 150, row)
task.wait(0.1)
for i, d in { 1, 2, 3, 5, 10, 15, 20, 25, 35, 45, 60 } do
	touch(1, S.Change, 150 + d * (if i % 2 == 0 then 1 else -1), row)
	task.wait(0.5)
	P(`walks with {d}`, pace())
end
touch(1, S.Change, 150, row)
task.wait(0.4)
P("back where it came down", look(), pace())
touch(1, S.End, 150, row)
task.wait(0.5)

-- The jump button: held, left, and lifted off it.
local button = pg:FindFirstChild("JumpButton", true)
local middle = button.AbsolutePosition + button.AbsoluteSize / 2
P("jump button", button.AbsolutePosition, button.Size, button.Position, button.ImageRectOffset, button.Visible)
touch(1, S.Begin, middle.X, middle.Y)
task.wait(0.1)
P("jump held", button.ImageRectOffset, hum.FloorMaterial)
touch(1, S.Change, middle.X - 200, middle.Y - 100)
task.wait(0.1)
P("jump left", button.ImageRectOffset)
touch(1, S.End, middle.X - 200, middle.Y - 100)
task.wait(1)

-- The older thumbstick.
ask:InvokeServer("mode", "Thumbstick")
task.wait(0.6)
do
	local stick = pg:FindFirstChild("ThumbstickFrame", true)
	local function knob()
		return `{fmt(stick.Position)} {fmt(stick.Size)} {fmt(stick.StickImage.Position)} {fmt(stick.StickImage.Size)} {fmt(stick.OuterImage.Size)}`
	end
	P("older", knob(), stick.Active, stick.Visible, frame.Visible, button.Visible)
	for _, o in { stick.OuterImage, stick.StickImage } do
		P("older " .. o.Name, o.Image, o.ImageRectOffset, o.ImageRectSize, o.ZIndex)
	end
	local c = stick.AbsolutePosition + stick.AbsoluteSize / 2
	local x, y = c.X + 10, c.Y + 3
	touch(1, S.Begin, x, y)
	task.wait(0.2)
	P("older down", knob())
	for _, d in { 1, 2, 3, 5, 10, 20, 30, 35, 60, 100 } do
		touch(1, S.Change, x + d + 0.3, y - d / 2 + 0.3)
		task.wait(0.4)
		P(`older by {d}`, knob(), pace())
	end
	touch(1, S.End, x + 60, y)
	task.wait(0.2)
	P("older lifted", knob())
end
for _, mode in { "DPad", "ClickToMove", "Scriptable", "Thumbpad", "DynamicThumbstick", "UserChoice" } do
	ask:InvokeServer("mode", mode)
	task.wait(0.4)
	local stick = pg:FindFirstChild("ThumbstickFrame", true)
	P("mode " .. mode, frame.Visible, stick.Visible, button.Visible)
end
gui.TouchControlsEnabled = false
task.wait(0.3)
P("controls off", frame.Visible, button.Visible, frame:FindFirstAncestorOfClass("ScreenGui").Enabled)
gui.TouchControlsEnabled = true
task.wait(0.3)
P("controls on", frame.Visible, button.Visible, frame:FindFirstAncestorOfClass("ScreenGui").Enabled)

-- After a respawn it is back home, and stays faded for a touch that does not move.
ask:InvokeServer("die")
me.CharacterAdded:Wait()
task.wait(2)
P("respawned", look())
touch(1, S.Begin, 100, row)
task.wait(0.8)
P("down again", look())
touch(1, S.End, 100, row)
task.wait(0.3)

-- What the smallest Move does.
hum, root = me.Character:WaitForChild("Humanoid"), me.Character:WaitForChild("HumanoidRootPart")
ask:InvokeServer("mode", "Scriptable")
task.wait(0.5)
for _, m in { 0.0005, 0.001, 0.002, 0.003, 0.004, 0.02, 0.1 } do
	hum:Move(Vector3.new(0, 0, m))
	task.wait(0.4)
	P(`move {m}`, tostring(hum.MoveDirection), string.format("%.1f", root.AssemblyLinearVelocity.Z))
end
hum:Move(Vector3.zero)

-- The Mouse follows fingers.
cam.CameraType, cam.CFrame = Enum.CameraType.Scriptable, CFrame.new(-600, 52, 60) * CFrame.Angles(-0.4, 0, 0)
task.wait(0.2)
local heard = {}
for _, name in { "Move", "Button1Down", "Button1Up" } do
	mouse[name]:Connect(function()
		table.insert(heard, `{name} {mouse.X},{mouse.Y}`)
	end)
end
input.InputBegan:Connect(function(io)
	table.insert(heard, "began " .. io.UserInputType.Name)
end)
input.InputChanged:Connect(function(io)
	table.insert(heard, "changed " .. io.UserInputType.Name)
end)
input.InputEnded:Connect(function(io)
	table.insert(heard, "ended " .. io.UserInputType.Name)
end)
local function say(name)
	local hit = mouse.Hit.Position
	P("mouse " .. name, mouse.X, mouse.Y, input:GetMouseLocation(), mouse.UnitRay.Direction, mouse.Target, Vector2.new(hit.X, hit.Z), table.concat(heard, ", "))
	table.clear(heard)
end
-- A tablet shows the chat window at the left.
local right = 500 * (unit - 1)
for _, step in
	{
		{ "down", 1, S.Begin, 400, 150 },
		{ "moved", 1, S.Change, 450, 170 },
		{ "second down", 2, S.Begin, 500, 100 },
		{ "first moved", 1, S.Change, 420, 160 },
		{ "second moved", 2, S.Change, 510, 120 },
		{ "first up", 1, S.End, 425, 165 },
		{ "second up", 2, S.End, 515, 125 },
	}
do
	touch(step[2], step[3], right + step[4], step[5])
	task.wait(0.2)
	say(step[1])
end
local block = Instance.new("ScreenGui")
local take = Instance.new("Frame")
take.Position, take.Size, take.Active, take.Parent = UDim2.fromOffset(right + 300, 60), UDim2.fromOffset(150, 60), true, block
local press = Instance.new("TextButton")
press.Position, press.Size, press.Parent = UDim2.fromOffset(right + 460, 60), UDim2.fromOffset(100, 60), block
local pass = Instance.new("Frame")
pass.Position, pass.Size, pass.Parent = UDim2.fromOffset(right + 300, 130), UDim2.fromOffset(150, 40), block
block.Parent = pg
task.wait(0.2)
for name, at in { active = Vector2.new(320, 80), button = Vector2.new(480, 80), frame = Vector2.new(320, 145) } do
	touch(1, S.Begin, right + at.X, at.Y)
	task.wait(0.1)
	say(name .. " down")
	touch(1, S.Change, right + at.X + 10, at.Y + 5)
	task.wait(0.1)
	say(name .. " moved")
	touch(1, S.End, right + at.X + 10, at.Y + 5)
	task.wait(0.2)
	say(name .. " up")
end
touch(1, S.Begin, right + 320, 80)
task.wait(0.1)
touch(1, S.Change, right + 420, 220)
task.wait(0.1)
say("from active out")
touch(1, S.End, right + 420, 220)
task.wait(0.1)
say("from active out up")
block:Destroy()

-- Turned upright.
ask:InvokeServer("mode", "UserChoice")
pg.ScreenOrientation = Enum.ScreenOrientation.Portrait
task.wait(3)
screen("upright")
P("upright frame", look(), frame.AbsolutePosition, frame.AbsoluteSize, frame.Size, frame.Position)
P("upright jump button", button.AbsolutePosition, button.Size, button.Position)
ask:InvokeServer("tell", table.concat(out, "\n"))
