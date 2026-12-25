local g = Instance.new("ScreenGui") g.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
local list = {}
local function add(f, t, rich, wide) local l = Instance.new("TextLabel") l.Font = f l.RichText = rich or false l.TextWrapped = wide ~= nil l.TextSize = 100 l.Text = t l.Size = UDim2.fromOffset(wide or 9000, 900) l.Parent = g table.insert(list, l) end
for _, f in { Enum.Font.GothamBold, Enum.Font.SourceSans } do
	for _, t in { "/s", "x/s", "x /s", "hello /s", "x1/s", "x\n/s", "x\n1/s", "xxxxxx\n/s/s/s/s", "1/s", "1/sx", "1/sx/s", "1/s x/s", " /s", "é/s", "\"A\"", "(To)", "x \"A\"", "1. A", "$Y", "A$Y", "-T", "T-T", "x/s\n/s", "/s\nx/s", "a/s\n1111/s", "<b>x</b>/s", "x<b>/s</b>", "x/<b>s</b>", "100%To", "3v3 1v1" } do for _, rich in { false, true } do add(f, t, rich) end end
	for _, w in { 60, 130, 200, 420 } do add(f, "xxx /s/s /s /s", false, w) add(f, "1/s /s/s \"A\" /s", false, w) end
end
task.wait(8)
for i, l in list do P(`{l.Font.Name} {(l.Text:gsub("\n", "|"))} rich {l.RichText} {l.TextWrapped and l.Size.X.Offset or ""}`, l.TextBounds.X, l.TextBounds.Y) end
