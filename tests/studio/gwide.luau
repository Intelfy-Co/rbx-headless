-- How wide a character is on a ScreenGui, SurfaceGui and BillboardGui, on a server and a client.
local ask = Instance.new("RemoteEvent") ask.Name = "AskMore" ask.Parent = game.ReplicatedStorage
ask.OnServerEvent:Connect(function(_, text) local v = Instance.new("StringValue") v.Name = "More" v.Value = text v.Parent = game.ReplicatedStorage end)
local fonts = { Enum.Font.SourceSans, Enum.Font.GothamBold, Enum.Font.FredokaOne }
local list = {}
local function labels(where, gui)
	for _, f in fonts do
		for _, t in { "i", "o", "W", "1", "s" } do
			for _, n in { 1, 2, 3, 10, 100 } do
				for _, s in { 14, 21, 57 } do
					if n < 100 or s == 14 then
						local l = Instance.new("TextLabel") l.Font = f l.Text = t:rep(n) l.TextSize = s l.Size = UDim2.fromOffset(5000, 100) l.Parent = gui
						table.insert(list, { `{where} {f.Name} {t} {n} {s}`, l })
					end
				end
			end
		end
	end
end
local part = Instance.new("Part") part.Anchored = true part.Size = V(20, 10, 1) part.Position = V(0, 60, 0) part.Parent = workspace
local s1 = Instance.new("SurfaceGui") s1.CanvasSize = Vector2.new(1000, 600) s1.Parent = part labels("server surface", s1)
local s2 = Instance.new("ScreenGui") s2.Parent = game:GetService("StarterGui") labels("server screen", s2)
local TS = game:GetService("TextService")
task.wait(6)
for _, e in list do P(e[1], e[2].TextBounds.X) end
for _, t in { "i", "o", "W" } do for _, n in { 1, 2, 10 } do for _, s in { 14, 21, 57 } do P(`server GetTextSize {t} {n} {s}`, TS:GetTextSize(t:rep(n), s, fonts[1], Vector2.new(1e4, 1e4)).X) end end end
local more = game.ReplicatedStorage:WaitForChild("More", 60)
table.insert(out, more.Value)
