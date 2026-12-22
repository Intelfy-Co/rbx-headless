-- How large texts are, where they wrap, and what labels report about theirs.
local TS = game:GetService("TextService")
local texts = { "Hello World again and again", "The quick brown fox jumps over the lazy dog, then naps.", "AVATAR To. We're 100% OK!", "a Supercalifragilistic word", "one  two   three", " lead and trail ", "x\ny z\n\nlong last line here", "", " ", "\n", "Café naïve – “quoted”…", "123,456,789 coins", "\tTab\tbed" }
local fonts = { Enum.Font.SourceSans, Enum.Font.GothamBold, Enum.Font.Arial, Enum.Font.Legacy, Enum.Font.Code, Enum.Font.FredokaOne, Enum.Font.BuilderSans, Enum.Font.LuckiestGuy, Enum.Font.Kalam }
for _, f in fonts do
	for i, t in texts do
		for _, s in { 7, 14, 21.5, 60 } do
			local row = {}
			for _, w in { 1e5, 300, 110, 40 } do
				local ok, r = pcall(TS.GetTextSize, TS, t, s, f, Vector2.new(w, 1e5))
				table.insert(row, if ok then `{r.X},{r.Y}` else r)
			end
			table.insert(out, `size {f.Name} {i} {s} = ` .. table.concat(row, " "))
		end
	end
end
for _, h in { 0, 10, 14, 27, 28, 30, -5 } do local r = TS:GetTextSize(texts[1], 14, fonts[1], Vector2.new(60, h)) table.insert(out, `height {h} = {r.X},{r.Y}`) end
for _, s in { 0, -1, 0.4, 0.5, 1, 1.5, 100.4, 150 } do local ok, r = pcall(TS.GetTextSize, TS, "ab", s, fonts[1], Vector2.new(1e4, 1e4)) table.insert(out, `font size {s} = {if ok then `{r.X},{r.Y}` else r}`) end
local p = Instance.new("GetTextBoundsParams")
for _, s in { 0, -1, 0.4, 1.5, 14.5, 14, 100.4, 150 } do
	p.Text = texts[1] p.Size = s p.Width = 90 p.Font = Font.fromEnum(fonts[1])
	local ok, r = pcall(TS.GetTextBoundsAsync, TS, p) table.insert(out, `bounds {s} = {if ok then `{r.X},{r.Y}` else r}`)
end
p.Size = 20
for _, rich in { "a <b>bold</b> <font size=\"40\">Big</font>", "a <b>bold", "a < b", "<i>it</i> &amp; &lt;", "<font face=\"GothamBold\">Hi</font> yo", "<uc>upper</uc> <sc>Small</sc>", "<!--c-->x<br/>yy", "<font color=\"#fff\" weight=\"bold\">w</font>", "<zz>q</zz>", "<b>x</i>", "a &nope; b", "<font size=20>q</font>", "<font size='30'>q</font>", "<B>cap</B>", "<stroke color=\"#000\">s</stroke>", "<mark>m</mark>", "<font>f</font>", "x > y", "a & b", "<b >sp</b >", "<uppercase>u</uppercase><smallcaps>Sm all</smallcaps>", "<font weight=\"900\">w9</font>", "<font family=\"rbxasset://fonts/families/Roboto.json\">Rob</font>", "<font size=\"0\">zero</font>", "<font size=\"150\">h</font>" } do
	p.Text = rich p.RichText = true p.Width = 0
	local ok, r = pcall(TS.GetTextBoundsAsync, TS, p) table.insert(out, `{(string.gsub(rich, "=", ":"))} = {if ok then `{r.X},{r.Y}` else r}`)
end
local g = Instance.new("ScreenGui") g.ResetOnSpawn = false g.Parent = game.Players.LocalPlayer:WaitForChild("PlayerGui")
local cases = {}
local rng = Random.new(16)
local function pick(t) return t[rng:NextInteger(1, #t)] end
for i = 1, 519 do
	local l = Instance.new(pick({ "TextLabel", "TextButton", "TextBox" }))
	local d = {}
	local function set(k, v) (l :: any)[k] = v table.insert(d, `{k}:{(string.gsub(tostring(v), "Enum%.%w+%.", ""):gsub("^ ", "~"):gsub("^$", "(none)"))}`) end
	set("Text", pick(texts))
	set("Font", pick(fonts))
	set("TextSize", pick({ 8, 14, 14, 18, 24, 36, 60 }))
	set("Size", UDim2.fromOffset(pick({ 20, 50, 75, 100, 150, 200, 300, 600 }), pick({ 10, 20, 30, 50, 80, 120, 250 })))
	if rng:NextNumber() < 0.55 then set("TextWrapped", true) end
	if rng:NextNumber() < 0.4 then set("TextScaled", true) end
	if rng:NextNumber() < 0.2 then set("LineHeight", pick({ 1.1, 1.25, 1.5, 2 })) end
	if rng:NextNumber() < 0.15 then set("TextTruncate", pick({ Enum.TextTruncate.AtEnd, Enum.TextTruncate.SplitWord })) end
	if rng:NextNumber() < 0.25 then set("AutomaticSize", pick(Enum.AutomaticSize:GetEnumItems())) end
	if rng:NextNumber() < 0.15 then local c = Instance.new("UIScale") c.Scale = pick({ 0.5, 0.75, 1.3, 2 }) c.Parent = l table.insert(d, "Scale:" .. c.Scale) end
	if rng:NextNumber() < 0.15 then local c = Instance.new("UITextSizeConstraint") c.MinTextSize = pick({ 1, 9, 20 }) c.MaxTextSize = pick({ 20, 30, 100 }) c.Parent = l table.insert(d, `Range:{c.MinTextSize}-{c.MaxTextSize}`) end
	if rng:NextNumber() < 0.15 then local c = Instance.new("UIPadding") c.PaddingLeft = UDim.new(0, 8) c.PaddingTop = UDim.new(0, 4) c.PaddingRight = UDim.new(0.05, 0) c.Parent = l table.insert(d, "Pad") end
	l.Parent = g
	table.insert(cases, { `{i} {l.ClassName} ` .. (string.gsub(table.concat(d, " "), "[\n\t]", "~")), l })
end
task.wait(0.5)
for _, c in cases do
	local l = c[2]
	table.insert(out, `{c[1]} = {l.TextBounds.X},{l.TextBounds.Y}{if l.TextFits then "" else " nofit"} size {l.AbsoluteSize.X},{l.AbsoluteSize.Y}`)
end
g:Destroy()
