-- Where labels that size themselves are measured, and what they then say of their text.
local pg = game.Players.LocalPlayer:WaitForChild("PlayerGui")
local gui = Instance.new("ScreenGui") gui.Name = "FitsProbe" gui.ResetOnSpawn = false gui.Parent = pg
local function wait3() for i = 1, 3 do task.wait() end end
local A = Enum.AutomaticSize
for _, pauto in { A.None, A.X, A.Y, A.XY } do
	for _, lauto in { A.X, A.Y, A.XY } do
		for sn, size in { offset = UDim2.fromOffset(20, 10), scale = UDim2.new(0.1, 0, 0.05, 0), mixed = UDim2.new(0.1, 0, 0, 24) } do
			for _, lay in { "none", "UIListLayout", "UIGridLayout" } do
				for _, wrap in { false, true } do
					local f = Instance.new("Frame") f.Size = UDim2.fromOffset(200, 200) f.AutomaticSize = pauto
					if lay ~= "none" then Instance.new(lay).Parent = f end
					local l = Instance.new("TextLabel") l.Size = size l.Text = "Buy now for 250" l.TextSize = 14 l.Font = Enum.Font.Gotham l.AutomaticSize = lauto l.TextWrapped = wrap
					l.Parent = f f.Parent = gui
					wait3()
					local a = l.TextFits
					local s = l.AbsoluteSize
					l.Text = "Buy now for 2500" wait3()
					out[#out + 1] = `parent {pauto.Name} label {lauto.Name} {sn} {lay} wrap {wrap} = {a} {l.TextFits} {l.TextBounds.X} {l.TextBounds.Y} size {s.X} {s.Y}`
					f:Destroy()
				end
			end
		end
	end
end
gui:Destroy()
