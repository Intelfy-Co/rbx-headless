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

local function say(name, value)
	table.insert(out, `{name} = {value}`)
end
-- What a LocalScript may set of its own player.
local logged = {}
game:GetService("LogService").MessageOut:Connect(function(text, kind)
	if text:find("Insuff") then
		table.insert(logged, `{kind.Name} {text}`)
	end
end)
for _, name in { "AutoJumpEnabled", "CameraMaxZoomDistance", "CameraMinZoomDistance", "CameraMode", "CanLoadCharacterAppearance", "Character", "CharacterAppearanceId", "DevCameraOcclusionMode", "DevComputerCameraMode", "DevComputerMovementMode", "DevEnableMouseLock", "DevTouchCameraMode", "DevTouchMovementMode", "DisplayName", "GameplayPaused", "HasVerifiedBadge", "HealthDisplayDistance", "LocaleId", "NameDisplayDistance", "Neutral", "PartyId", "ReplicationFocus", "RespawnLocation", "Team", "TeamColor", "UserId", "Name", "Parent", "Archivable" } do
	local ok, err = pcall(function()
		me[name] = me[name]
	end)
	local okay, other = pcall(function()
		local v = me[name]
		if typeof(v) == "EnumItem" then
			for _, item in v.EnumType:GetEnumItems() do
				if item ~= v then
					me[name] = item
					break
				end
			end
		elseif type(v) == "boolean" then
			me[name] = not v
		elseif type(v) == "number" then
			me[name] = v + 1
		else
			return
		end
		me[name] = v
	end)
	say(`set {name}`, `{ok} {err} | {okay} {other}`)
end
task.wait(0.5)
say("what the output said", table.concat(logged, ", "))
me.CameraMinZoomDistance = 12.5
task.wait(1)
-- The Focus of a camera left to scripts.
cam.CameraType = Enum.CameraType.Scriptable
local function where(name)
	local rel = cam.CFrame:ToObjectSpace(cam.Focus)
	say(name, `{v3(cam.CFrame.Position)} | {v3(cam.CFrame.LookVector)} | {v3(cam.CFrame.UpVector)} | {v3(cam.Focus.Position)} | {v3(cam.Focus.LookVector)} | {v3(rel.Position)}`)
end
where("scriptable at once")
task.wait()
where("scriptable, a frame on")
task.wait(0.5)
where("scriptable, later")
cam.CFrame = CFrame.new(5, 600, 7) * CFrame.Angles(0.3, 0.4, 0)
where("moved at once")
game:GetService("RunService").RenderStepped:Wait()
where("moved, at RenderStepped")
task.wait(0.5)
where("moved, later")
cam.Focus = CFrame.new(1, 2, 3)
where("focus set at once")
task.wait(0.5)
where("focus set, later")
cam.CameraType = Enum.CameraType.Fixed
task.wait(0.5)
where("fixed")
cam.CameraType = Enum.CameraType.Custom
task.wait(1)
-- What fades.
local function near(z)
	me.CameraMinZoomDistance = 0.5
	me.CameraMaxZoomDistance = z
	me.CameraMinZoomDistance = z
	task.wait(1.5)
end
local function shades(name)
	local list = {}
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") or d:IsA("Decal") then
			table.insert(list, string.format("%s %.2f", d.Name, d.LocalTransparencyModifier))
		end
	end
	table.sort(list)
	say(name, table.concat(list, ", "))
end
local function part(name, parent)
	local p = Instance.new("Part")
	p.Name, p.CanCollide, p.Massless, p.Size = name, false, true, Vector3.one
	local w = Instance.new("Weld")
	w.Part0, w.Part1, w.Parent = root, p, p
	p.Parent = parent or character
	return p
end
local own = part("Own")
local sticker = Instance.new("Decal")
sticker.Name, sticker.Parent = "Sticker", own
local hat = Instance.new("Accessory")
hat.Name = "Hat"
local handle = part("Handle", hat)
hat.Parent = character
local tool = Instance.new("Tool")
tool.Name = "Sword"
local grip = Instance.new("Part")
grip.Name, grip.Size, grip.Parent = "Handle", Vector3.one, tool
local blade = part("Blade", tool)
blade.Weld.Part0 = grip
tool.Parent = character
local folder = Instance.new("Folder")
folder.Parent = character
part("Filed", folder)
near(0.5)
shades("first person")
part("Late")
task.wait(0.2)
shades("a part added in first person")
own.LocalTransparencyModifier = 0.2
task.wait(0.2)
say("a modifier set", string.format("%.2f", own.LocalTransparencyModifier))
tool.Parent = me.Backpack
task.wait(0.2)
say("a tool put away", string.format("%.2f", grip.LocalTransparencyModifier))
tool.Parent = character
own.Parent = workspace
task.wait(0.2)
say("a part taken out", string.format("%.2f", own.LocalTransparencyModifier))
for _, z in { 0.9, 1, 1.1, 1.2, 1.24, 1.26, 1.3, 1.4, 1.5, 1.6, 1.9 } do
	near(z)
	say("fade at " .. z, string.format("%.4f", root.LocalTransparencyModifier))
end
-- How fast.
local function fade(name, from, to)
	near(from)
	me.CameraMinZoomDistance = 0.5
	me.CameraMaxZoomDistance = to
	me.CameraMinZoomDistance = to
	local seen, start, took = {}, os.clock(), 0
	while os.clock() - start < 1 do
		game:GetService("RunService").RenderStepped:Wait()
		local shade = string.format("%.2f", root.LocalTransparencyModifier)
		if shade ~= seen[#seen] then
			table.insert(seen, shade)
			took = os.clock() - start
		end
	end
	say(name, string.format("to %s in %.1f", seen[#seen], took))
end
fade("in to first person", 12, 0.5)
fade("out of first person", 0.5, 12)
fade("in to 1", 12, 1)
fade("1 to 1.2", 1, 1.2)
-- In a vehicle.
near(12)
me.CameraMinZoomDistance, me.CameraMaxZoomDistance = 0.5, 400
ask:InvokeServer("seat", "VehicleSeat")
task.wait(1)
shades("in a vehicle")
me.CameraMaxZoomDistance = 0.5
task.wait(1.5)
shades("in a vehicle, first person")
tell("in a vehicle, first person's view", 0.2, workspace.Seat)
me.CameraMaxZoomDistance = 400
me.CameraMinZoomDistance = 12
task.wait(1)
cam.CameraType = Enum.CameraType.Scriptable
hum.Sit = false
task.wait(1)
say("out of it", `{cam.CameraType.Name} {cam.CameraSubject == hum}`)
ask:InvokeServer("scrap")
cam.CameraType = Enum.CameraType.Custom
task.wait(0.5)
-- Another subject near its eyes.
near(1)
cam.CameraSubject = own
own.Anchored = true
task.wait(1)
shades("another subject")
cam.CameraSubject = hum
task.wait(1)
cam.CameraType = Enum.CameraType.Scriptable
task.wait(0.5)
shades("scriptable")
cam.CFrame = CFrame.new(O + Vector3.new(30, 30, 30))
task.wait(1)
shades("scriptable, away")
cam.CameraType = Enum.CameraType.Custom
near(12)
shades("away")

end
local ok, err = pcall(main)
if not ok then
	table.insert(out, "error = " .. tostring(err))
end
ask:InvokeServer("tell", table.concat(out, "\n"))
