local out = {}
local function P(name, ...) local t = table.pack(...) for i = 1, t.n do t[i] = tostring(t[i]) end table.insert(out, name .. " = " .. table.concat(t, " | ")) end
local ask = game.ReplicatedStorage:WaitForChild("AskMore")
local fonts = { Enum.Font.SourceSans, Enum.Font.GothamBold, Enum.Font.FredokaOne }
local list = {}
local function labels(where, gui)
	for _, f in fonts do
		for _, t in { "i", "o", "W", "1", "s" } do
			for _, n in { 1, 2, 3, 10 } do
				for _, s in { 14, 21, 57 } do
					local l = Instance.new("TextLabel") l.Font = f l.Text = t:rep(n) l.TextSize = s l.Size = UDim2.fromOffset(5000, 100) l.Parent = gui
					table.insert(list, { `{where} {f.Name} {t} {n} {s}`, l })
				end
			end
		end
	end
end
local PG = game.Players.LocalPlayer:WaitForChild("PlayerGui")
local cam = workspace.CurrentCamera
local part = Instance.new("Part") part.Anchored = true part.Size = Vector3.new(20, 10, 1) part.Position = Vector3.new(20, 60, 0) part.Parent = workspace
local s1 = Instance.new("SurfaceGui") s1.CanvasSize = Vector2.new(1000, 600) s1.Adornee = part s1.Parent = PG labels("client surface", s1)
local s2 = Instance.new("ScreenGui") s2.Parent = PG labels("client screen", s2)
local s3 = Instance.new("BillboardGui") s3.Size = UDim2.fromOffset(300, 200) s3.Adornee = part s3.Parent = PG labels("client billboard", s3)
cam.CameraType = Enum.CameraType.Scriptable cam.CFrame = CFrame.lookAt(Vector3.new(10, 62, 40), Vector3.new(10, 60, 0))
task.wait(6)
for _, e in list do P(e[1], e[2].TextBounds.X) end
ask:FireServer(table.concat(out, "\n"))
