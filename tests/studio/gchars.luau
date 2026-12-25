local TS = game:GetService("TextService")
local PG = game.Players.LocalPlayer:WaitForChild("PlayerGui")
local g = Instance.new("ScreenGui") g.Parent = PG
local fonts = { Enum.Font.GothamBold, Enum.Font.Gotham, Enum.Font.FredokaOne, Enum.Font.SourceSans }
local list = {}
local function add(f, t, s) local l = Instance.new("TextLabel") l.Font = f l.Text = t l.TextSize = s l.Size = UDim2.fromOffset(9000, 200) l.Parent = g table.insert(list, { `{f.Name} {s} {t}`, l }) end
local chars = "+$0123456789./sR·-:%,()!?&'#*x "
for _, f in fonts do
	for _, c in utf8.codes(chars) do local ch = utf8.char(c) add(f, "n" .. ch:rep(20) .. "n", 14) end
	for _, t in { "$1", "+$", "$0", "0.", ".1", "18", "8/", "/s", "R$", "l ·", "· R", "$49", "1/2", "(5)", "50%", "x1.1", "10:30", "a-b" } do for _, s in { 13, 14, 100 } do add(f, t, s) end end
end
task.wait(6)
for _, e in list do P(e[1], e[2].TextBounds.X) end
