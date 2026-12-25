local me = game:GetService("Players").LocalPlayer
local input = game:GetService("UserInputService")
local ask = game.ReplicatedStorage:WaitForChild("Ask")
local settings = UserSettings():GetService("UserGameSettings")
if not me.Character then
	me.CharacterAdded:Wait()
end
task.wait(2)
game.StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat, false)
local out = {}
local function main()
local cam = workspace.CurrentCamera
local character, root, hum
local O = Vector3.new(0, 500, 0)
local function v3(v)
	return string.format("%.3f,%.3f,%.3f", v.X + 0, v.Y + 0, v.Z + 0):gsub("%-0%.000", "0.000")
end
-- The camera from the root, what it looks at, and what goes with it.
local function tell(name, wait, from)
	task.wait(wait or 1)
	local base = (from or root).CFrame
	local rel = base:ToObjectSpace(cam.CFrame)
	local faded = {}
	for _, p in character:GetDescendants() do
		if p:IsA("BasePart") and p.LocalTransparencyModifier > 0 then
			table.insert(faded, string.format("%s %.2f", p.Name, p.LocalTransparencyModifier))
		end
	end
	table.sort(faded)
	local list = {
		v3(rel.Position),
		v3(rel.LookVector),
		"focus " .. v3(base:PointToObjectSpace(cam.Focus.Position)),
		string.format("far %.3f", (cam.CFrame.Position - cam.Focus.Position).Magnitude),
		input.MouseBehavior.Name,
		settings.RotationType.Name,
		`{#faded} faded{if #faded < 4 then " " .. table.concat(faded, " ") else " to " .. faded[1]:match("%S+$")}`,
	}
	table.insert(out, `{name} = {table.concat(list, " | ")}`)
end
local function load(rig)
	ask:InvokeServer("load", rig)
	repeat
		task.wait()
	until me.Character and me.Character:GetPivot().Position.Y > 400 and me.Character:FindFirstChild("HumanoidRootPart")
	character = me.Character
	root, hum = character.HumanoidRootPart, character:WaitForChild("Humanoid")
	task.wait(1)
end
local function pivot(cf)
	ask:InvokeServer("pivot", cf)
end
local HOME = CFrame.new(O + Vector3.new(0, 3, 0))
load("R15")
tell("R15", 2)
table.insert(out, `subject = {cam.CameraSubject == hum} {cam.CameraType.Name} {cam.FieldOfView} {me.CameraMode.Name} {me.CameraMinZoomDistance} {me.CameraMaxZoomDistance} {me.DevCameraOcclusionMode.Name} {me.DevComputerCameraMode.Name} {root.Size}`)
-- Walls behind the character.
cam.CFrame = CFrame.lookAt(root.Position + Vector3.new(0, 1.5, 12), root.Position + Vector3.new(0, 1.5, 0))
tell("level")
local wall = Instance.new("Part")
wall.Name, wall.Anchored, wall.Size = "Wall", true, Vector3.new(30, 30, 1)
wall.Parent = workspace
for _, z in { 11.5, 10, 6, 3, 1.5, 0.8 } do
	wall.CFrame = HOME * CFrame.new(0, 0, z)
	tell("wall at " .. z)
end
wall.CFrame = HOME * CFrame.new(0, 0, 6)
for _, t in { 0.1, 0.2, 0.24, 0.25, 0.26, 0.5, 1 } do
	wall.Transparency = t
	tell("wall of transparency " .. t)
end
wall.Transparency = 0
wall.CanCollide = false
tell("wall without collisions")
wall.CanQuery = false
tell("wall without queries")
wall.CanCollide, wall.CanQuery = true, true
tell("wall again")
for _, w in { 8, 4, 2, 1, 0.5 } do
	wall.Size = Vector3.new(w, 30, 1)
	tell("wall as wide as " .. w)
end
wall.Size = Vector3.new(4, 30, 1)
for _, x in { 1, 2, 2.5, 3, 4 } do
	wall.CFrame = HOME * CFrame.new(x, 0, 6)
	tell("wall aside by " .. x)
end
wall.Size = Vector3.new(30, 30, 1)
wall.CFrame = HOME * CFrame.new(0, 0, 6) * CFrame.Angles(0.5, 0, 0)
tell("wall that leans")
wall.CFrame = HOME * CFrame.new(0, 0, 6) * CFrame.Angles(0, 0.8, 0)
tell("wall that turns")
wall.CFrame = HOME * CFrame.new(0, 0, 6)
ask:InvokeServer("set", { "DevCameraOcclusionMode", Enum.DevCameraOcclusionMode.Invisicam })
tell("invisicam")
table.insert(out, string.format("invisicam's wall = %.3f", wall.LocalTransparencyModifier))
ask:InvokeServer("set", { "DevCameraOcclusionMode", Enum.DevCameraOcclusionMode.Zoom })
tell("zoom occlusion")
table.insert(out, string.format("the wall after = %.3f", wall.LocalTransparencyModifier))
wall:Destroy()
tell("wall gone")
-- The ground stops a camera that looks up.
cam.CFrame = CFrame.lookAt(root.Position + Vector3.new(0, -6, 12), root.Position)
tell("from under the ground")
cam.CFrame = CFrame.lookAt(root.Position + Vector3.new(0, 1.5, 12), root.Position + Vector3.new(0, 1.5, 0))
end
local ok, err = pcall(main)
if not ok then
	table.insert(out, "error = " .. tostring(err))
end
ask:InvokeServer("tell", table.concat(out, "\n"))
