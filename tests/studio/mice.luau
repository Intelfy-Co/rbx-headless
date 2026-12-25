local me = game:GetService("Players").LocalPlayer
local input = game:GetService("UserInputService")
if not me.Character then
	me.CharacterAdded:Wait()
end
task.wait(4)
local mouse, cam = me:GetMouse(), workspace.CurrentCamera
cam.CameraType = Enum.CameraType.Scriptable
local vi = input:CreateVirtualInput()
local function v3(v)
	return string.format("%.5g,%.5g,%.5g", v.X, v.Y, v.Z)
end
local function name(o)
	return if o then o.Name else "nil"
end
local function aim(at, to)
	cam.CFrame = CFrame.lookAt(at, to)
	task.wait(0.1)
end
local middle = cam.ViewportSize / 2 - Vector2.new(0, 58)
vi:SendMousePosition(middle + Vector2.new(0, 58))
local function say(n)
	local hit = mouse.Hit
	P(n, name(mouse.Target), mouse.TargetSurface.Name, v3(hit.Position), v3(hit.LookVector), v3(hit.UpVector))
end
local function part(props)
	local p = Instance.new("Part")
	p.Anchored, p.Size, p.Name = true, Vector3.new(4, 4, 4), "Block"
	for k, v in props do
		(p :: any)[k] = v
	end
	p.Parent = workspace
	return p
end
local O = Vector3.new(0, 3000, 0)
aim(O, O - Vector3.zAxis)
P("ray", v3(mouse.UnitRay.Origin), v3(mouse.UnitRay.Direction), v3(mouse.Origin.Position), v3(mouse.Origin.LookVector), mouse.X, mouse.Y)
say("nothing")
for _, d in { 5, 500, 999, 1001, 2000, 4999, 5001, 9990, 9999, 10010, 14000 } do
	local p = part({ Size = Vector3.new(400, 400, 2), Position = O - Vector3.zAxis * (d + 1) })
	task.wait(0.15)
	say("a part at " .. d)
	p:Destroy()
end
local P0 = O - Vector3.zAxis * 20
local far = part({ Name = "Behind", Size = Vector3.new(40, 40, 2), Position = O - Vector3.zAxis * 60 })
for n, props in
	{
		glass = { Transparency = 0.5 },
		invisible = { Transparency = 1 },
		["no collision"] = { CanCollide = false },
		["no query"] = { CanCollide = false, CanQuery = false },
		["no query but collides"] = { CanQuery = false },
		["no touch"] = { CanTouch = false },
		locked = { Locked = true },
		ball = { Shape = Enum.PartType.Ball },
		cylinder = { Shape = Enum.PartType.Cylinder },
		wedge = { Shape = Enum.PartType.Wedge },
		turned = { CFrame = CFrame.new(P0) * CFrame.Angles(0, math.pi / 2, 0) },
		tipped = { CFrame = CFrame.new(P0) * CFrame.Angles(0.6, 0.3, 0.2) },
		ungrouped = { CollisionGroup = "Default" },
	}
do
	local p = part({ Position = P0, Name = n })
	for k, v in props do
		(p :: any)[k] = v
	end
	task.wait(0.15)
	say("through " .. n)
	p:Destroy()
end
do
	local p = part({ Position = P0, Name = "Outer" })
	local inner = part({ Position = P0 + Vector3.zAxis * 5, Name = "Inner" })
	inner.Parent = p
	task.wait(0.15)
	say("no filter")
	mouse.TargetFilter = inner
	say("filter of the inner part")
	mouse.TargetFilter = p
	say("filter of the outer part")
	mouse.TargetFilter = workspace
	say("filter of the workspace")
	mouse.TargetFilter = nil
	say("filter taken away")
	-- From inside a part.
	p.Size, p.Position = Vector3.new(20, 20, 20), O
	inner:Destroy()
	task.wait(0.15)
	say("from inside")
	p:Destroy()
end
do
	local model = Instance.new("Model")
	model.Name = "Holder"
	local p = part({ Position = P0, Name = "Held" })
	p.Parent = model
	model.Parent = workspace
	task.wait(0.15)
	say("in a model")
	model:Destroy()
	local tool = Instance.new("Tool")
	local h = part({ Position = P0, Name = "Handle" })
	h.Parent = tool
	tool.Parent = workspace
	task.wait(0.15)
	say("a tool's handle")
	tool:Destroy()
	local hat = Instance.new("Accessory")
	h = part({ Position = P0, Name = "Handle" })
	h.Parent = hat
	hat.Parent = workspace
	task.wait(0.15)
	say("an accessory's handle")
	hat:Destroy()
end
for n, turn in { over = CFrame.Angles(-math.pi / 2, 0, 0), under = CFrame.Angles(math.pi / 2, 0, 0), aslant = CFrame.Angles(-0.7, 0.9, 0), rolled = CFrame.Angles(-0.7, 0.9, 0) * CFrame.Angles(0, 0, 0.8) } do
	local p = part({ Position = P0, Name = "Target" })
	cam.CFrame = CFrame.new(P0) * turn * CFrame.new(0, 0, 20)
	task.wait(0.15)
	say("from " .. n)
	p:Destroy()
end
far:Destroy()
-- Terrain.
workspace.Terrain:FillBlock(CFrame.new(P0), Vector3.new(16, 16, 16), Enum.Material.Grass)
aim(O, O - Vector3.zAxis)
task.wait(0.3)
say("terrain")
workspace.Terrain:FillBlock(CFrame.new(P0), Vector3.new(16, 16, 16), Enum.Material.Water)
task.wait(0.3)
say("water")
workspace.Terrain:Clear()
-- Off the middle, where the mouse is told in whole pixels.
part({ Position = P0, Size = Vector3.new(400, 400, 2), Name = "Wall" })
for _, at in { Vector2.new(600, 100), Vector2.new(733, 77), Vector2.new(1000, 500), Vector2.new(620, -30) } do
	vi:SendMousePosition(at + Vector2.new(0, 58))
	task.wait(0.15)
	say(`at {at.X},{at.Y}`)
	local r = cam:ScreenPointToRay(at.X, at.Y)
	P(`ray at {at.X},{at.Y}`, v3(mouse.UnitRay.Origin), v3(mouse.UnitRay.Direction), v3(r.Origin), v3(r.Direction), mouse.UnitRay.Direction.Magnitude)
end
workspace.Wall:Destroy()
vi:SendMousePosition(middle + Vector2.new(0, 58))
task.wait(0.1)

aim(O, O - Vector3.zAxis)
-- How far it reaches.
do
	local function hits(d, size, up)
		local p = part({ Size = size, Position = O - Vector3.zAxis * (d + size.Z / 2) })
		task.wait(0.12)
		local r = workspace:Raycast(O, Vector3.zAxis * -14999)
		local ok = mouse.Target == p
		local cast = r and r.Instance == p
		p:Destroy()
		return ok, cast
	end
	for n, size in { wide = Vector3.new(400, 400, 2), small = Vector3.new(20, 20, 20), huge = Vector3.new(2000, 2000, 2000) } do
		local low, high = 1000, 9000
		while high - low > 0.6 do
			local mid = (low + high) / 2
			if hits(mid, size) then low = mid else high = mid end
		end
		P("reach " .. n, low, high, select(2, hits(4900, size)), select(2, hits(9000, size)))
	end
	for _, d in { 1500, 2500, 3500, 4500, 6000, 8000, 9500 } do
		P("wide at " .. d, hits(d, Vector3.new(400, 400, 2)))
	end
	-- Aslant, from a camera elsewhere.
	cam.CFrame = CFrame.lookAt(O, O + Vector3.new(3, 1, 2))
	local dir = cam.CFrame.LookVector
	local low, high = 1000, 9000
	while high - low > 0.6 do
		local mid = (low + high) / 2
		local p = part({ Size = Vector3.new(400, 400, 2), CFrame = CFrame.lookAlong(O + dir * (mid + 1), dir) })
		task.wait(0.12)
		if mouse.Target == p then low = mid else high = mid end
		p:Destroy()
	end
	P("reach aslant", low, high)
end
-- The player's own character, which it looks past.
local character = me.Character
local root = character:WaitForChild("HumanoidRootPart")
root.Anchored = true
root.CFrame = CFrame.new(O)
local wall = part({ Name = "Wall", Size = Vector3.new(60, 60, 2), Position = O - Vector3.zAxis * 30 })
aim(O + Vector3.new(0, 0, 12), O)
local function own(n) task.wait(0.15) P(n, name(mouse.Target), name(mouse.Target and mouse.Target.Parent)) end
own("own character")
do
	local extra = part({ Position = O + Vector3.zAxis * 6 })
	own("a part in front")
	extra.Parent = character
	own("a part in the character")
	local m = Instance.new("Model") m.Parent = character extra.Parent = m
	own("a part in a model in the character")
	extra.Parent = wall
	own("a part in the wall")
	mouse.TargetFilter = wall
	own("with the wall filtered")
	mouse.TargetFilter = extra
	own("with the part filtered")
	mouse.TargetFilter = nil
	extra:Destroy()
	local tool = Instance.new("Tool") tool.RequiresHandle = false tool.Parent = me.Backpack
	local h = part({ Name = "Held", Anchored = true }) h.Parent = tool
	tool.Parent = character
	h.Position = O + Vector3.zAxis * 6
	own("a held tool")
	tool:Destroy()
	character.Archivable = true
	local other = character:Clone() other.Name = "Other" other:PivotTo(CFrame.new(O)) other.Parent = workspace
	character:PivotTo(CFrame.new(O + Vector3.xAxis * 300))
	task.wait(0.15)
	P("another character", name(mouse.Target and mouse.Target.Parent))
	me.Character = nil
	other:Destroy()
	character:PivotTo(CFrame.new(O))
	own("a character that is no longer one's own")
	me.Character = character
	own("and is again")
end
