local RS, CS = game:GetService("ReplicatedStorage"), game:GetService("CollectionService")
local gui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
local C3 = Color3.fromRGB
local made = {}
local function new(class, parent, props, tags)
	local o = Instance.new(class) :: any
	for k, v in props or {} do o[k] = v end
	for _, t in tags or {} do o:AddTag(t) end
	o.Parent = parent
	return o
end
-- A tree with every kind of place a selector can point at.
local function tree()
	local screen = new("ScreenGui", gui, { Name = "Screen", ResetOnSpawn = false })
	local a = new("Frame", screen, { Name = "A" }, { "Big" })
	local b = new("TextLabel", a, { Name = "B" })
	local c = new("TextButton", a, { Name = "C" }, { "Primary", "Big" })
	local d = new("Frame", a, { Name = "D" }, { "Panel" })
	local e = new("ImageButton", d, { Name = "E" }, { "Primary" })
	local f = new("TextLabel", d, { Name = "F", Visible = false })
	local g = new("Folder", a, { Name = "G" })
	local h = new("Frame", g, { Name = "H" })
	local i = new("TextButton", screen, { Name = "I", Interactable = false })
	local corner = new("UICorner", c, { Name = "UICorner" })
	local list = { a, b, c, d, e, f, h, i }
	table.insert(made, screen)
	return screen, list, corner
end
local function sheet(rules, screen)
	local s = new("StyleSheet", RS)
	table.insert(made, s)
	for _, r in rules do
		local rule = new("StyleRule", nil, { Selector = r[1], Priority = r[3] or 0 })
		rule:SetProperties(r[2])
		rule.Parent = s
	end
	local link = new("StyleLink", screen, { StyleSheet = s })
	return s, link
end
local function clean()
	for _, o in made do o:Destroy() end
	made = {}
end
local function hit(list, key, value)
	local out = {}
	for _, o in list do
		local ok, v = pcall(o.GetStyled, o, key)
		if ok and typeof(v) == "number" and math.abs(v - value) < 1e-4 then table.insert(out, o.Name) end
	end
	return table.concat(out, "")
end
local function S(v)
	if typeof(v) == "Color3" then return "#" .. v:ToHex() end
	if type(v) == "number" then return string.format("%.4g", v) end
	return tostring(v)
end


local function plain(x) return (string.gsub(x, "[^ -~]", function(c) return string.format("\\%d", string.byte(c)) end)) end
task.wait(0.5)
do -- The first sheet of a session takes a few frames.
	local screen = tree()
	sheet({ { "Frame", { LayoutOrder = 1 } } }, screen)
	task.wait(0.5)
	clean()
end

for _, sel in {
	"Frame, Nope", "Nope, Frame", "Frame, TextLabel TextButton", "Frame.", "Frame#", "Frame:", "Frame@", "Frame::", "Frame > Nope", "Frame >", "Frame .Big Nope", "Frame Frame", "GuiObject Frame", "Frame GuiObject", "#A #D", "#A#D", ".Big > ", "Frame[", "Frame[x", "Frame[]", "[Name=A]", "Frame]", "Frame[Name=A].Big", "Frame[Name=A] > TextLabel", "Frame, > TextLabel", "Frame:Idle:Hover", "TextButton:HOVER", "TextButton:nonInteractable", "@nope Frame", "TextButton :Idle", "Frame > :Idle", "::UICorner, Frame", "Frame > ::UICorner", "Frame >> ::UICorner", ".Big::UICorner.x", "Frame::UICorner Frame", "Frame::UIStroke::UIGradient", "Frame::UIStroke::UICorner", "Frame::UIGradient::UIStroke", "Frame::UIListLayout::UIGradient", "Frame:Idle::UICorner", "Frame::UICorner:Idle", "Frame::UICorner@TV", "Frame::UICorner, .Big",
	"frame.Big", ".big", "#a", "GuiBase2d", "GuiBase", "LayerCollector", "Object", "BasePart", "UIComponent", "UILayout", "UIStroke", "StyleRule", "Folder", "Frame # A", "Frame.Big .", "Frame > .", "@Nope, Frame", "Frame,,TextLabel", "Frame, ,TextLabel",
	"Frame  >  TextLabel", "Frame\t>\tTextLabel", "Frame ::UICorner", ".Big ::UICorner", "Frame:Idle > TextLabel", ">", ">>", "> > Frame", ">> .Big > .Primary", "> .Big > .Primary", "ScreenGui >> #E", "#Screen", "> TextLabel",
} do
	T("select " .. plain(sel), function()
		local screen, list, corner = tree()
		local s = sheet({ { sel, { BackgroundTransparency = 0.123, CornerRadius = UDim.new(0, 3), Thickness = 9, Color = ColorSequence.new(C3(1, 2, 3)) } } }, screen)
		task.wait() task.wait()
		local rule = s:GetStyleRules()[1]
		local ph = {}
		for _, o in list do
			for _, c in { "::UICorner", "::UIStroke", "::UIStroke::UIGradient" } do
				local ok, v = pcall(o.GetStyled, o, if c == "::UICorner" then "CornerRadius" elseif c == "::UIStroke" then "Thickness" else "Enabled", c)
				if ok then table.insert(ph, o.Name .. c .. S(v)) end
			end
		end
		local text = hit(list, "BackgroundTransparency", 0.123) .. " " .. table.concat(ph, " ") .. " " .. S(corner:GetStyled("CornerRadius"))
		local kept, err = rule.Selector, rule.SelectorError
		clean()
		return text, plain(err)
	end)
end
T("pseudo classes", function()
	local out = {}
	local screen = tree()
	local s = sheet({ { "Frame", { LayoutOrder = 3 } } }, screen)
	for _, c in { "UICorner", "UIStroke", "UIGradient", "UIPadding", "UIListLayout", "UIGridLayout", "UITableLayout", "UIPageLayout", "UIAspectRatioConstraint", "UISizeConstraint", "UITextSizeConstraint", "UIScale", "UIFlexItem", "UIDragDetector", "UIShadow", "UIContainerQuery", "Path2D", "ImageLabel", "TextLabel", "ViewportFrame", "StyleQuery", "StyleLink", "Folder", "UIComponent", "UIBase", "Sound", "Camera", "Highlight" } do
		local r = new("StyleRule", s, { Selector = "Frame::" .. c })
		local q = new("StyleRule", s, { Selector = "Frame::" .. c .. "#Name" })
		table.insert(out, c .. "=" .. (if r.SelectorError == "" then "yes" else r.SelectorError) .. "/" .. (if q.SelectorError == "" then "yes" else "no"))
	end
	clean()
	return table.concat(out, " ")
end)
-- A rule below one whose selector ends in a pseudo-instance crashes Studio 0.751: never ask.
local OUTER = { "Frame", "GuiObject", ".Big", "#A", "TextButton", "Frame, TextButton", "#A > #D", "Frame > .Big", ":Idle", "@PreferredInputKeyboardAndMouse", "", "Nope", "Frame Frame", "> Frame", ">> .Big", "Frame TextLabel", "Frame, Nope" }
local INNER = { "Frame", "GuiObject", "TextLabel", "TextButton", ".Big", ".Primary", "#A", "#E", ":Idle", ":NonInteractable", "> .Primary", ">> TextLabel", "> Frame", "Frame, TextLabel", ".Big, .Panel", "Frame.Big", "Frame > TextLabel", ".Big > TextButton", "#D > #E", "@PreferredInputKeyboardAndMouse", "", "Nope", "::UICorner", "GuiButton" }
for _, a in OUTER do
	T("nested in " .. a, function()
		local out = {}
		local screens = {}
		for i, b in INNER do
			local screen, list = tree()
			local s = new("StyleSheet", RS)
			table.insert(made, s)
			local x = new("StyleRule", s, { Selector = a })
			local y = new("StyleRule", x, { Selector = b })
			y:SetProperty("LayoutOrder", 7)
			new("StyleLink", screen, { StyleSheet = s })
			screens[i] = { list, y }
		end
		task.wait() task.wait()
		for i, b in INNER do table.insert(out, "[" .. b .. "]" .. hit(screens[i][1], "LayoutOrder", 7) .. (if screens[i][2].SelectorError ~= "" then "!" .. screens[i][2].SelectorError else "")) end
		clean()
		return table.concat(out, " ")
	end)
end
-- Values of other types.
local VALUES = {
	number = 5, fraction = 2.7, half = 2.5, minus = -2.5, big = 1e10, inf = math.huge, nan = 0 / 0, word = "abc", digits = "5", decimal = "0.25", yes = true, yesWord = "true", hex = "#ff8000", hexBare = "ff8000", hexShort = "#f80", rgb = "255, 128, 0", color = C3(10, 20, 30), brick = BrickColor.Red(), v2 = Vector2.new(1, 2), v3 = V(1, 2, 3), udim = UDim.new(0.5, 3), udim2 = UDim2.new(0.5, 3, 0.25, 4), rect = Rect.new(1, 2, 3, 4), enum = Enum.TextXAlignment.Left, enumOther = Enum.SortOrder.Name, enumWord = "Left", font = Font.fromEnum(Enum.Font.Arcade), fontEnum = Enum.Font.Arcade, fontWord = "Arcade", image = "rbxassetid://5", colors = ColorSequence.new(C3(1, 2, 3)), numbers = NumberSequence.new(0.5), range = NumberRange.new(1, 2), cf = CFrame.new(1, 2, 3), empty = "", content = Content.fromUri("rbxassetid://7"),
}
local KEYS = { "LayoutOrder", "BackgroundTransparency", "BackgroundColor3", "BorderColor3", "BorderSizePixel", "Size", "AnchorPoint", "Visible", "Rotation", "TextXAlignment", "Font", "FontFace", "Text", "TextSize", "AutomaticSize", "Name", "BackgroundColor", "TextTruncate", "Active", "NextSelectionUp", "Modal", "LineHeight", "MaxVisibleGraphemes" }
for _, key in KEYS do
	T("value " .. key, function()
		local names, out = {}, {}
		for n in VALUES do table.insert(names, n) end
		table.sort(names)
		local screen = new("ScreenGui", gui, { ResetOnSpawn = false }) table.insert(made, screen)
		local s = sheet({}, screen)
		local labels = {}
		for i, n in names do
			labels[i] = new("TextButton", screen, { Name = "L" .. i })
			new("StyleRule", s, { Selector = "#L" .. i }):SetProperty(key, VALUES[n])
		end
		local bare = new("TextButton", screen, { Name = "Bare" })
		task.wait() task.wait()
		for i, n in names do
			local ok, v = pcall(labels[i].GetStyled, labels[i], key)
			if not ok then clean() return v end
			if S(v) ~= S(bare:GetStyled(key)) and S(v) ~= labels[i].Name then table.insert(out, n .. ":" .. S(v)) end
		end
		clean()
		return table.concat(out, " ")
	end)
end
for _, key in { "ScrollBarImageColor3", "CanvasSize", "ScrollingDirection", "Image", "ImageRectOffset", "SliceCenter", "ScaleType", "ImageContent", "TileSize" } do
	T("value " .. key, function()
		local names, out = {}, {}
		for n in VALUES do table.insert(names, n) end
		table.sort(names)
		local screen = new("ScreenGui", gui, { ResetOnSpawn = false }) table.insert(made, screen)
		local s = sheet({}, screen)
		local class = if string.find("ScrollBarImageColor3 CanvasSize ScrollingDirection", key) then "ScrollingFrame" else "ImageLabel"
		local labels = {}
		for i, n in names do
			labels[i] = new(class, screen, { Name = "L" .. i })
			new("StyleRule", s, { Selector = "#L" .. i }):SetProperty(key, VALUES[n])
		end
		local bare = new(class, screen, { Name = "Bare" })
		task.wait() task.wait()
		for i, n in names do
			local v = labels[i]:GetStyled(key)
			if S(v) ~= S(bare:GetStyled(key)) then table.insert(out, n .. ":" .. S(v)) end
		end
		clean()
		return table.concat(out, " ")
	end)
end
-- When styles are worked out in a frame.
T("phases", function()
	local RunS = game:GetService("RunService")
	local screen, list = tree()
	local a, out = list[1], {}
	local s = sheet({ { "Frame", { LayoutOrder = 1 } } }, screen)
	task.wait(0.1)
	local r = s:GetStyleRules()[1]
	local on = false
	local cons = {}
	local v = 1
	for _, n in { "PreRender", "PreAnimation", "PreSimulation", "PostSimulation", "Heartbeat" } do
		table.insert(cons, (RunS :: any)[n]:Connect(function()
			if on and #out < 12 then table.insert(out, n .. S(a:GetStyled("LayoutOrder"))) end
		end))
	end
	table.insert(cons, a:GetStyledPropertyChangedSignal("LayoutOrder"):Connect(function() if on then table.insert(out, "signal" .. S(a:GetStyled("LayoutOrder"))) end end))
	RunS.Heartbeat:Wait()
	on = true
	r:SetProperty("LayoutOrder", 2)
	RunS.PreRender:Wait() table.insert(out, "|")
	r:SetProperty("LayoutOrder", 3)
	RunS.PreSimulation:Wait() table.insert(out, "|")
	r:SetProperty("LayoutOrder", 4)
	task.wait() task.wait()
	for _, c in cons do c:Disconnect() end
	clean()
	return table.concat(out, " ")
end)
T("a new object", function()
	local screen, list = tree()
	local s = sheet({ { "Frame", { LayoutOrder = 1 } }, { ".Tag", { LayoutOrder = 2 } }, { "#Named", { LayoutOrder = 3 } } }, screen)
	task.wait(0.1)
	local out = {}
	local x = new("Frame", screen)
	local function say(n) table.insert(out, n .. S(x:GetStyled("LayoutOrder"))) end
	say("new") task.wait() say("a wait") x:AddTag("Tag") say("tag") task.wait() say("a wait") x.Name = "Named" say("name") task.wait() say("a wait")
	x.Parent = nil say("gone") task.wait() say("a wait") x.Parent = screen say("back") task.wait() say("a wait")
	x.Parent = workspace say("moved") task.wait() say("a wait") x:Destroy()
	clean()
	return table.concat(out, " ")
end)
T("transition in time", function()
	local out = {}
	for _, q in { { 0, 1 }, { 0.2, 0.8 }, { 1, 0.5 } } do
		local screen, list = tree()
		local a = list[1]
		local s = sheet({ { "Frame", { BackgroundTransparency = q[1] } } }, screen)
		local r = s:GetStyleRules()[1]
		r:SetPropertyTransition("BackgroundTransparency", TweenInfo.new(0.3, Enum.EasingStyle.Linear))
		task.wait(0.2)
		r:SetProperty("BackgroundTransparency", q[2])
		table.insert(out, S(a:GetStyled("BackgroundTransparency")))
		task.wait(0.15)
		local v = a:GetStyled("BackgroundTransparency")
		table.insert(out, if math.abs(v - (q[1] + q[2]) / 2) < 0.1 then "half" else S(v))
		task.wait(0.3)
		table.insert(out, S(a:GetStyled("BackgroundTransparency")))
		task.wait(0.3)
		table.insert(out, S(a:GetStyled("BackgroundTransparency")))
		clean()
	end
	return table.concat(out, " ")
end)
T("transition signals", function()
	local screen, list = tree()
	local a = list[1]
	local s = sheet({ { "Frame", { BackgroundTransparency = 0.2 } } }, screen)
	local r = s:GetStyleRules()[1]
	r:SetPropertyTransition("BackgroundTransparency", TweenInfo.new(0.2, Enum.EasingStyle.Linear))
	task.wait(0.2)
	local n, all = 0, 0
	a:GetStyledPropertyChangedSignal("BackgroundTransparency"):Connect(function() n += 1 end)
	a.StyledPropertiesChanged:Connect(function() all += 1 end)
	r:SetProperty("BackgroundTransparency", 0.8)
	task.wait(0.5)
	clean()
	return if n > 5 then "many" else n, if all > 5 then "many" else all
end)
for name, f in {
	["first link"] = function(s, link, r) link.StyleSheet = s end,
	["selector"] = function(s, link, r, q) q.Selector = "Frame" end,
	["rule removed"] = function(s, link, r) r.Parent = nil end,
	["own value"] = function(s, link, r, q, a) a.BackgroundTransparency = 0.9 end,
	["token"] = function(s, link, r) s:SetAttribute("T", 0.9) end,
	["default only"] = function(s, link, r) r:SetPropertyTransition("BackgroundTransparency", nil) r:SetDefaultPropertyTransition(TweenInfo.new(0.3, Enum.EasingStyle.Linear)) r:SetProperty("BackgroundTransparency", 0.9) end,
	["other rule's"] = function(s, link, r, q) q:SetProperty("BackgroundTransparency", 0.9) q.Selector = "Frame" end,
	["new rule's"] = function(s, link, r, q) r:SetPropertyTransition("BackgroundTransparency", nil) q:SetPropertyTransition("BackgroundTransparency", TweenInfo.new(0.3, Enum.EasingStyle.Linear)) q:SetProperty("BackgroundTransparency", 0.9) q.Selector = "Frame" end,
	["token info"] = function(s, link, r) s:SetAttribute("I", TweenInfo.new(0.3, Enum.EasingStyle.Linear)) r:SetPropertyTransition("BackgroundTransparency", "$I") r:SetProperty("BackgroundTransparency", 0.9) end,
	["delay"] = function(s, link, r) r:SetPropertyTransition("BackgroundTransparency", TweenInfo.new(0.2, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 0, false, 0.12)) r:SetProperty("BackgroundTransparency", 0.9) end,
	["repeats"] = function(s, link, r) r:SetPropertyTransition("BackgroundTransparency", TweenInfo.new(0.15, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 1, true)) r:SetProperty("BackgroundTransparency", 0.9) end,
	["unlink"] = function(s, link) link.StyleSheet = nil end,
} do
	T("ease " .. name, function()
		local screen, list = tree()
		local a = list[1]
		local s, link = sheet({ { "Frame", { BackgroundTransparency = if name == "token" then "$T" else 0.1 } }, { "Nope", { BackgroundTransparency = 0.5 } } }, screen)
		s:SetAttribute("T", 0.1)
		local r, q = s:GetStyleRules()[1], s:GetStyleRules()[2]
		r:SetPropertyTransition("BackgroundTransparency", TweenInfo.new(0.3, Enum.EasingStyle.Linear))
		if name == "first link" then link.StyleSheet = nil end
		task.wait(0.4)
		local before = a:GetStyled("BackgroundTransparency")
		f(s, link, r, q, a)
		task.wait(0.15)
		local mid = a:GetStyled("BackgroundTransparency")
		task.wait(0.4)
		local after = a:GetStyled("BackgroundTransparency")
		clean()
		local t = if before == after then "same" else string.format("%.1f", (mid - before) / (after - before))
		return S(before) .. " " .. t .. " " .. S(after)
	end)
end
-- Tokens again.
local function tok(name, build)
	T("token " .. name, function()
		local screen, list = tree()
		local s, d = new("StyleSheet", RS), new("StyleSheet", RS)
		table.insert(made, s) table.insert(made, d)
		new("StyleLink", screen, { StyleSheet = s })
		s:SetDerives({ d })
		build(s, d)
		task.wait() task.wait()
		local o = S(list[1]:GetStyled("LayoutOrder"))
		clean()
		return o
	end)
end
local function rule(p, v, sel) local r = new("StyleRule", p, { Selector = sel or "GuiObject" }) if v then r:SetProperty("LayoutOrder", v) end return r end
tok("derived rule, only the outer sheet has it", function(s, d) s:SetAttribute("N", 6) rule(d, "$N") end)
tok("on the parent rule", function(s) local p = rule(s) p:SetAttribute("N", 4) rule(p, "$N", ":Idle") end)
tok("on the parent rule and the sheet", function(s) s:SetAttribute("N", 6) local p = rule(s) p:SetAttribute("N", 4) rule(p, "$N", ":Idle") end)
tok("on a sibling rule", function(s) rule(s):SetAttribute("N", 4) rule(s, "$N") end)
tok("sheet over derived", function(s, d) s:SetAttribute("N", 6) d:SetAttribute("N", 5) rule(s, "$N") end)
tok("wrong type in the sheet, right in derived", function(s, d) s:SetAttribute("N", "x") d:SetAttribute("N", 5) rule(s, "$N") end)
tok("token to a token in derived", function(s, d) s:SetAttribute("N", "$M") d:SetAttribute("M", 5) rule(s, "$N") end)
tok("token in derived to one in the sheet", function(s, d) d:SetAttribute("N", "$M") s:SetAttribute("M", 5) rule(s, "$N") end)
tok("double dollar", function(s) s:SetAttribute("N", 5) rule(s, "$$N") end)
tok("only a dollar", function(s) rule(s, "$") end)
-- What sheets hold.
for name, f in {
	["names"] = function(s, d) d.Name = "Base" s:SetDerives({ d }) local x = s:GetChildren()[1] return x.Name, x.Priority, x.ClassName end,
	["names of two"] = function(s, d) local e = new("StyleSheet", RS, { Name = "Other" }) s:SetDerives({ d, e }) local a, b = s:GetChildren()[1], s:GetChildren()[2] return a.Name, a.Priority, b.Name, b.Priority end,
	["derives none"] = function(s, d) new("StyleDerive", s) return #s:GetDerives() end,
	["derives and rules"] = function(s, d) s:SetDerives({ d }) rule(s, 1) return #s:GetStyleRules(), #s:GetDerives(), #s:GetChildren() end,
	["rename the sheet"] = function(s, d) s:SetDerives({ d }) d.Name = "New" task.wait() return s:GetChildren()[1].Name end,
	["priorities"] = function(s) local a = new("StyleRule") s:InsertStyleRule(a) local b = new("StyleRule") s:InsertStyleRule(b) local c = new("StyleRule", s) local e = new("StyleRule") s:InsertStyleRule(e, 0) return a.Priority, b.Priority, c.Priority, e.Priority end,
	["priorities after a high one"] = function(s) new("StyleRule", s, { Priority = 7 }) new("StyleRule", s, { Priority = -7 }) local b = new("StyleRule") s:InsertStyleRule(b) return b.Priority end,
	["set rules"] = function(s) local a, b, c = new("StyleRule", s, { Priority = 7 }), new("StyleRule", nil, { Priority = 5 }), new("StyleRule") s:SetStyleRules({ c, b }) return a.Priority, tostring(a.Parent), b.Priority, c.Priority, #s:GetStyleRules() end,
	["set no rules"] = function(s) local a = new("StyleRule", s) s:SetStyleRules({}) return tostring(a.Parent), #s:GetStyleRules() end,
	["insert its own"] = function(s) local a, b = new("StyleRule", s), new("StyleRule", s) s:InsertStyleRule(a) return a.Priority, b.Priority end,
} do
	T("sheets " .. name, function()
		local s, d = new("StyleSheet", RS), new("StyleSheet", RS)
		table.insert(made, s) table.insert(made, d)
		local r = table.pack(pcall(f, s, d))
		clean()
		if not r[1] then error(r[2], 0) end
		return table.unpack(r, 2, r.n)
	end)
end
-- Selectors in GetStyled.
for _, sel in { "::UICorner", "::UICorner ", " ::UICorner", "::uicorner", "::UIStroke::UIGradient", "::UIStroke", "::UIPadding#Name", "::UICorner::UIStroke", "UICorner", "::", ":Idle", ".Big", "Frame", "::Frame", "::UICorner, ::UIStroke", "Frame::UICorner", "> ::UICorner", "::UIListLayout", "::Nope" } do
	T("ask with " .. sel, function()
		local screen, list = tree()
		sheet({ { "Frame::UICorner", { CornerRadius = UDim.new(0, 7) } }, { "Frame::UIStroke::UIGradient", { Rotation = 7 } } }, screen)
		task.wait() task.wait()
		local r = table.pack(pcall(list[1].GetStyled, list[1], if string.find(sel, "orner") then "CornerRadius" elseif string.find(sel, "Gradient") then "Rotation" else "Name", sel))
		clean()
		if not r[1] then error(r[2], 0) end
		return S(r[2])
	end)
end
for _, q in { { "CornerRadius", "x" }, { "x", ".Big" }, { "x", "x" }, { "x", "UICorner" }, { "x", "" }, { "x", "::x" }, { "x", "::UICorner" }, { "Name", "x" }, { "Name", 5 }, { "Name", "::UICorner x" }, { "x", "::UIStroke" } } do
	T(`ask {q[1]} of {q[2]}`, function()
		local screen, list = tree()
		sheet({ { "Frame::UICorner", { CornerRadius = UDim.new(0, 7) } } }, screen)
		task.wait() task.wait()
		local r = table.pack(pcall(list[1].GetStyled, list[1], q[1], q[2]))
		clean()
		if not r[1] then error(r[2], 0) end
		return S(r[2])
	end)
end
T("ask a corner that is there", function()
	local screen, list, corner = tree()
	corner.CornerRadius = UDim.new(0, 99)
	sheet({ { "TextButton::UICorner", { CornerRadius = UDim.new(0, 7) } }, { "UICorner", { CornerRadius = UDim.new(0, 6) } } }, screen)
	task.wait() task.wait()
	local c = list[3]
	local r = S(c:GetStyled("CornerRadius", "::UICorner")) .. " " .. S(corner:GetStyled("CornerRadius"))
	clean()
	return r
end)
T("styles of others", function()
	local screen, list = tree()
	local p = new("Part", screen) local st = new("UIStroke", list[1])
	sheet({ { "Part", { Transparency = 0.5 } }, { "Folder", { Name = "Z" } }, { "UIStroke", { Thickness = 4 } }, { "ScreenGui", { DisplayOrder = 4 } }, { "Frame > UIStroke", { Color = C3(1, 1, 1) } } }, screen)
	task.wait() task.wait()
	local r = S(p:GetStyled("Transparency")) .. " " .. S(list[1].Parent.A.G:GetStyled("Name")) .. " " .. S(st:GetStyled("Thickness")) .. " " .. S(screen:GetStyled("DisplayOrder")) .. " " .. S(st:GetStyled("Color"))
	clean()
	return r
end)
T("layout pieces", function()
	local out = {}
	for _, q in {
		{ "Frame::UIListLayout", { Padding = UDim.new(0, 3) } }, { "Frame::UIGridLayout", { CellSize = UDim2.fromOffset(30, 30) } }, { "TextButton::UISizeConstraint", { MaxSize = Vector2.new(50, 9) } }, { "TextButton::UIAspectRatioConstraint", { AspectRatio = 4 } }, { "Frame::UIScale", { Scale = 0.5 } }, { "Frame::UIPadding", { PaddingTop = UDim.new(0, 10) } }, { "TextButton", { AnchorPoint = Vector2.new(0.5, 0.5) } }, { "TextButton", { AutomaticSize = Enum.AutomaticSize.XY } }, { "TextButton", { Visible = false } }, { "TextButton", { Position = UDim2.fromOffset(5, 6), Size = UDim2.fromScale(0.5, 0.5) } }, { "UIListLayout", { Padding = UDim.new(0, 9), HorizontalAlignment = Enum.HorizontalAlignment.Right } }, { "TextButton", { LayoutOrder = -1 } }, { "Frame", { Rotation = 90 } },
	} do
		local screen = new("ScreenGui", gui, { ResetOnSpawn = false }) table.insert(made, screen)
		local f = new("Frame", screen, { Size = UDim2.fromOffset(200, 100) })
		local a = new("TextLabel", f, { Name = "a", Size = UDim2.fromOffset(40, 20) })
		local b = new("TextButton", f, { Name = "b" })
		if q[1] ~= "TextButton" or q[2].AutomaticSize == nil then b.Size = UDim2.fromOffset(60, 20) end
		if q[2].Size then b.Size = UDim2.new() end
		if string.find(q[1], "^UIList") or q[2].LayoutOrder then new("UIListLayout", f, { SortOrder = Enum.SortOrder.LayoutOrder }) end
		sheet({ q }, screen)
		task.wait(0.1)
		table.insert(out, q[1] .. " " .. S(a.AbsolutePosition - f.AbsolutePosition) .. "/" .. S(a.AbsoluteSize) .. "/" .. S(b.AbsolutePosition - f.AbsolutePosition) .. "/" .. S(b.AbsoluteSize) .. "/" .. S(f.AbsoluteSize) .. "/" .. S(b.AbsoluteRotation))
		clean()
	end
	return table.concat(out, "; ")
end)
-- Queries of one's own.
for name, q in {
	min = { MinSize = Vector2.new(100, 100) }, ["min too big"] = { MinSize = Vector2.new(400, 100) }, ["min exact"] = { MinSize = Vector2.new(300, 200) }, max = { MaxSize = Vector2.new(400, 400) }, ["max exact"] = { MaxSize = Vector2.new(300, 200) }, ["max one"] = { MaxSize = Vector2.new(200, 400) }, ratio = { AspectRatioRange = NumberRange.new(1, 2) }, ["ratio exact"] = { AspectRatioRange = NumberRange.new(1.5, 2) }, ["ratio top"] = { AspectRatioRange = NumberRange.new(1, 1.5) }, none = {}, both = { MinSize = Vector2.new(100, 100), MaxSize = Vector2.new(200, 200) }, input = { PreferredInput = Enum.PreferredInput.KeyboardAndMouse }, touch = { PreferredInput = Enum.PreferredInput.Touch },
} do
	T("query " .. name, function()
		local screen, list = tree()
		local a = list[1]
		a.Size = UDim2.fromOffset(300, 200)
		local x = new("StyleQuery", a, { Name = "Q" })
		x:SetConditions(q)
		sheet({ { "@Q", { LayoutOrder = 1 } }, { "@Q > TextLabel", { ZIndex = 2 } }, { "TextButton@Q", { LayoutOrder = 3 } }, { "Frame@Q", { Rotation = 4 } } }, screen)
		task.wait(0.1)
		local o = { tostring(x.IsActive) }
		for _, l in { 1, 2, 3, 4, 5 } do table.insert(o, list[l].Name .. S(list[l]:GetStyled("LayoutOrder")) .. S(list[l]:GetStyled("ZIndex")) .. S(list[l]:GetStyled("Rotation"))) end
		clean()
		return table.concat(o, " ")
	end)
end
for name, f in {
	["bad name"] = function(q) q:SetCondition("Nope", 1) return S(q:GetCondition("Nope")) end,
	["bad type"] = function(q) q:SetCondition("MinSize", 1) return S(q:GetCondition("MinSize")) end,
	["nil"] = function(q) q:SetCondition("MinSize", Vector2.one) q:SetCondition("MinSize", nil) return S(q:GetCondition("MinSize")) end,
	["get none"] = function(q) return q:GetCondition() end,
	["set none"] = function(q) return q:SetCondition() end,
	["replace"] = function(q) q:SetConditions({ MinSize = Vector2.one }) q:SetConditions({ MaxSize = Vector2.one }) local o = {} for k, v in q:GetConditions() do table.insert(o, k .. S(v)) end table.sort(o) return table.concat(o, " ") end,
	["enum word"] = function(q) q:SetCondition("PreferredInput", "Touch") return S(q:GetCondition("PreferredInput")) end,
	["list"] = function(q) q:SetConditions({ 1 }) return "?" end,
	["string"] = function(q) q:SetConditions("x") return "?" end,
	["alone"] = function(q) return q.IsActive end,
	["read"] = function(q) return q.MinSize end,
	["write"] = function(q) q.MinSize = Vector2.one return S(q:GetCondition("MinSize")) end,
} do
	T("conditions " .. name, function()
		return f(Instance.new("StyleQuery"))
	end)
end
