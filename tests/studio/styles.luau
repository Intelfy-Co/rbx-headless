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

for _, sel in {
	"Frame", "TextLabel", "GuiObject", "GuiButton", "Instance", "TextButton, TextLabel", "TextButton,ImageButton", "Frame,", ",Frame", "", " ", "*",
	".Big", ".Primary", ".Missing", "#A", "#B", "#Nope", "# A", ". Big", "Frame.Big", "Frame .Big", ".Big.Primary", ".Big .Primary", "TextButton.Big.Primary", ".Primary.Big", "Frame#A", "#A.Big", "#A Frame", "#AFrame", ".BigFrame", "Frame#D.Panel", ".Big#C",
	"Frame > TextLabel", "Frame>TextLabel", "Frame >> TextLabel", "Frame>>TextLabel", "#A > #D > #E", "#A >> #E", "#A > #E", "#A > #H", "#A >> #H", "> Frame", ">> Frame", ">Frame", "Frame >", "Frame > > TextLabel", "Frame >>> TextLabel", "ScreenGui > Frame", "ScreenGui", "#Screen > .Big", "Folder > Frame", "> #A > #D", ">> #D > #E", "#A > .Big, #E", "#A > .Big, > #I",
	":Idle", "TextButton:Idle", ":Hover", ":Press", ":NonInteractable", "TextButton:NonInteractable", "Frame:Idle", ": Idle", ":idle", ":Focus", ":Hover:Press", ":Idle.Big", "TextLabel:NonInteractable", ":NonDefault", ":Default",
	"Frame::UICorner", "::UICorner", "Frame:: UICorner", "TextButton::UIStroke", "::Frame", "::Nope", "::Part", "Frame::UICorner#Round", "Frame::UICorner > Frame", "::UICorner::UIStroke", "UICorner",
	"frame", "Nope", "Part", "Frame TextLabel", "FrameTextLabel", "Frame+TextLabel", "Frame ~ TextLabel", "Frame[Name=A]", "(Frame)", "!Frame", "Frame:not(.Big)", "\"Frame\"", "$Token", "Frame;", "Frame{}", "-Frame", "1Frame", ".1", ".Big-One", ".Big_One", "#A-1", "#\u{e9}", "Frame\nTextLabel", "\tFrame\t", "Frame/* c */", "//Frame",
	"@Nope", "@TV", "@ViewportDisplaySizeSmall", "@ViewportDisplaySizeMedium", "@ViewportDisplaySizeLarge", "@PreferredInputTouch", "@PreferredInputKeyboardAndMouse", "@PreferredInputGamepad", "@ReducedMotionEnabledTrue", "@ReducedMotionEnabledFalse", "@PreferredTextSizeMedium", "@PreferredTextSizeLarge", "@ViewportDisplaySizeLarge Frame", "@ViewportDisplaySizeLarge > Frame", "@ViewportDisplaySizeLarge >> Frame", "Frame@ViewportDisplaySizeLarge", "Frame @ViewportDisplaySizeLarge", "@",
} do
	T("select " .. string.gsub(sel, "[^ -~]", function(c) return string.format("\\%d", string.byte(c)) end), function()
		local screen, list, corner = tree()
		local s = sheet({ { sel, { BackgroundTransparency = 0.123 } } }, screen)
		task.wait() task.wait()
		local rule = s:GetStyleRules()[1]
		local text = hit(list, "BackgroundTransparency", 0.123)
		local kept, err = rule.Selector, rule.SelectorError
		clean()
		local function plain(x) return (string.gsub(x, "[^ -~]", function(c) return string.format("\\%d", string.byte(c)) end)) end
		return text, plain(kept), plain(err)
	end)
end

-- When a value shows, and what the property itself says.
T("when it shows", function()
	local screen, list = tree()
	local a = list[1]
	local out = {}
	local function say(n) table.insert(out, n .. ":" .. S(a:GetStyled("BackgroundTransparency")) .. "/" .. S(a.BackgroundTransparency)) end
	say("before")
	local s, link = sheet({ { "Frame", { BackgroundTransparency = 0.5 } } }, screen)
	say("linked")
	task.defer(function() say("deferred") end)
	task.wait() say("a wait")
	local rule = s:GetStyleRules()[1]
	rule:SetProperty("BackgroundTransparency", 0.25) say("set") task.wait() say("set, a wait")
	rule.Selector = "TextLabel" say("other") task.wait() say("other, a wait")
	rule.Selector = "Frame" task.wait() say("back")
	a.BackgroundTransparency = 0.75 say("own") task.wait() say("own, a wait")
	a.BackgroundTransparency = 0 task.wait() say("own default")
	a:ResetPropertyToDefault("BackgroundTransparency") task.wait() say("reset")
	link.StyleSheet = nil say("unlinked") task.wait() say("unlinked, a wait")
	link.StyleSheet = s task.wait() say("linked again")
	link:Destroy() task.wait() say("link gone")
	clean()
	return table.concat(out, " ")
end)
T("the property reads", function()
	local screen, list = tree()
	sheet({ { "GuiObject", { BackgroundColor3 = C3(1, 2, 3), Size = UDim2.fromOffset(50, 60), Visible = true, LayoutOrder = 5, ZIndex = 3 } } }, screen)
	task.wait() task.wait()
	local a = list[1]
	local r = { S(a.BackgroundColor3), S(a.Size), S(a.AbsoluteSize), S(a.LayoutOrder), S(a:GetStyled("Size")), S(a:GetStyled("AbsoluteSize")), S(a:GetStyled("LayoutOrder")), S(list[6].Visible), S(list[6]:GetStyled("Visible")) }
	clean()
	return table.concat(r, " ")
end)
for name, q in {
	["GetStyled no such"] = function(a) return a:GetStyled("Nope") end,
	["GetStyled none"] = function(a) return a:GetStyled() end,
	["GetStyled number"] = function(a) return a:GetStyled(5) end,
	["GetStyled Name"] = function(a) return a:GetStyled("Name") end,
	["GetStyled Parent"] = function(a) return a:GetStyled("Parent") end,
	["GetStyled ClassName"] = function(a) return a:GetStyled("ClassName") end,
	["GetStyled method"] = function(a) return a:GetStyled("Destroy") end,
	["GetStyled lower"] = function(a) return a:GetStyled("backgroundTransparency") end,
	["GetStyled phantom"] = function(a) return a:GetStyled("CornerRadius", "::UICorner") end,
	["GetStyled phantom stroke"] = function(a) return a:GetStyled("Thickness", "::UIStroke") end,
	["GetStyled phantom plain"] = function(a) return a:GetStyled("CornerRadius", "UICorner") end,
	["GetStyled phantom no such"] = function(a) return a:GetStyled("CornerRadius", "::Nope") end,
	["GetStyled phantom wrong"] = function(a) return a:GetStyled("Nope", "::UICorner") end,
	["GetStyled phantom empty"] = function(a) return a:GetStyled("BackgroundTransparency", "") end,
	["GetStyled phantom part"] = function(a) return a:GetStyled("Size", "::Part") end,
	["signal no such"] = function(a) return typeof(a:GetStyledPropertyChangedSignal("Nope")) end,
	["signal"] = function(a) return typeof(a:GetStyledPropertyChangedSignal("Size")) end,
	["signal none"] = function(a) return typeof(a:GetStyledPropertyChangedSignal()) end,
	["part"] = function() return Instance.new("Part"):GetStyled("Size") end,
	["folder"] = function() return Instance.new("Folder"):GetStyled("Name") end,
} do
	T("ask " .. name, function()
		local screen, list = tree()
		sheet({ { "Frame", { BackgroundTransparency = 0.5 } }, { "Frame::UICorner", { CornerRadius = UDim.new(0, 7) } } }, screen)
		task.wait() task.wait()
		local r = table.pack(pcall(q, list[1]))
		clean()
		if not r[1] then error(r[2], 0) end
		return S(r[2])
	end)
end

-- What a rule takes.
for name, f in {
	["SetProperty no such"] = function(r) r:SetProperty("Nope", 5) return S(r:GetProperty("Nope")) end,
	["SetProperty wrong type"] = function(r) r:SetProperty("BackgroundTransparency", "x") return S(r:GetProperty("BackgroundTransparency")) end,
	["SetProperty Color3 for number"] = function(r) r:SetProperty("BackgroundTransparency", C3(1, 1, 1)) return S(r:GetProperty("BackgroundTransparency")) end,
	["SetProperty nil"] = function(r) r:SetProperty("BackgroundTransparency", 1) r:SetProperty("BackgroundTransparency", nil) return S(r:GetProperty("BackgroundTransparency")) end,
	["SetProperty token"] = function(r) r:SetProperty("BackgroundColor3", "$Red") return S(r:GetProperty("BackgroundColor3")) end,
	["SetProperty Name"] = function(r) r:SetProperty("Name", "x") return S(r:GetProperty("Name")) end,
	["SetProperty Parent"] = function(r) r:SetProperty("Parent", workspace) return S(r:GetProperty("Parent")) end,
	["SetProperty enum"] = function(r) r:SetProperty("TextXAlignment", Enum.TextXAlignment.Left) return S(r:GetProperty("TextXAlignment")) end,
	["SetProperty enum name"] = function(r) r:SetProperty("TextXAlignment", "Left") return S(r:GetProperty("TextXAlignment")) end,
	["SetProperty table"] = function(r) r:SetProperty("Size", {}) return S(r:GetProperty("Size")) end,
	["SetProperty function"] = function(r) r:SetProperty("Size", print) return S(r:GetProperty("Size")) end,
	["SetProperty instance"] = function(r) r:SetProperty("Adornee", workspace) return S(r:GetProperty("Adornee")) end,
	["SetProperty none"] = function(r) r:SetProperty() end,
	["SetProperty one"] = function(r) r:SetProperty("Size") return S(r:GetProperty("Size")) end,
	["SetProperty number key"] = function(r) r:SetProperty(5, 5) return S(r:GetProperty("5")) end,
	["SetProperty number"] = function(r) r:SetProperty("ZIndex", 2.7) return S(r:GetProperty("ZIndex")) end,
	["SetProperty Material"] = function(r) r:SetProperty("Material", Enum.Material.Wood) return S(r:GetProperty("Material")) end,
	["SetProperty read only"] = function(r) r:SetProperty("AbsoluteSize", Vector2.new(1, 1)) return S(r:GetProperty("AbsoluteSize")) end,
	["SetProperty deprecated"] = function(r) r:SetProperty("BackgroundColor", BrickColor.Red()) return S(r:GetProperty("BackgroundColor")) end,
	["GetProperty none"] = function(r) return S(r:GetProperty()) end,
	["GetProperty missing"] = function(r) return S(r:GetProperty("Size")) end,
	["GetProperties"] = function(r) r:SetProperties({ ZIndex = 2, Size = UDim2.new(), Nope = 1 }) local o = {} for k, v in r:GetProperties() do table.insert(o, k .. "=" .. S(v)) end table.sort(o) return table.concat(o, " ") end,
	["SetProperties replaces"] = function(r) r:SetProperties({ ZIndex = 2 }) r:SetProperties({ LayoutOrder = 2 }) local o = {} for k, v in r:GetProperties() do table.insert(o, k .. "=" .. S(v)) end return table.concat(o, " ") end,
	["SetProperties list"] = function(r) r:SetProperties({ 1, 2 }) local o = {} for k, v in r:GetProperties() do table.insert(o, k .. "=" .. S(v)) end return table.concat(o, " ") end,
	["SetProperties none"] = function(r) r:SetProperties() end,
	["SetProperties string"] = function(r) r:SetProperties("x") end,
	["Selector number"] = function(r) r.Selector = 5 return r.Selector end,
	["Selector nil"] = function(r) r.Selector = nil return r.Selector end,
	["Priority 2.7"] = function(r) r.Priority = 2.7 return r.Priority end,
	["Index"] = function(r) return r.Index end,
	["defaults"] = function(r) return r.Name, r.Selector, r.SelectorError, r.Priority, r.Archivable end,
	["Transition"] = function(r) r:SetPropertyTransition("Size", TweenInfo.new(1)) return S(r:GetPropertyTransitions().Size) end,
	["Transition no such"] = function(r) r:SetPropertyTransition("Nope", TweenInfo.new(1)) return S(r:GetPropertyTransitions().Nope) end,
	["Transition nil"] = function(r) r:SetPropertyTransition("Size", nil) return S(next(r:GetPropertyTransitions())) end,
	["Transition number"] = function(r) r:SetPropertyTransition("Size", 5) return S(r:GetPropertyTransitions().Size) end,
	["Transition default"] = function(r) return S(r:GetDefaultPropertyTransition()) end,
	["Transition set default"] = function(r) r:SetDefaultPropertyTransition(TweenInfo.new(2)) return S(r:GetDefaultPropertyTransition()) end,
	["Transition bad default"] = function(r) r:SetDefaultPropertyTransition("x") return S(r:GetDefaultPropertyTransition()) end,
} do
	T("rule " .. name, function()
		return f(Instance.new("StyleRule"))
	end)
end

-- Rules in sheets: order, priorities and derived sheets.
local function order(list)
	local o = {}
	for _, r in list do table.insert(o, r.Name) end
	return table.concat(o, "")
end
T("InsertStyleRule", function()
	local s = Instance.new("StyleSheet")
	local out = {}
	for i, p in { false, 5, 5, -1, false, 0 } do
		local r = Instance.new("StyleRule") r.Name = tostring(i)
		if p then s:InsertStyleRule(r, p) else s:InsertStyleRule(r) end
		table.insert(out, order(s:GetStyleRules()) .. ":" .. r.Priority .. ":" .. r.Index .. ":" .. tostring(r.Parent == s))
	end
	return table.concat(out, " ")
end)
T("SetStyleRules", function()
	local s, r = Instance.new("StyleSheet"), {}
	for i = 1, 4 do r[i] = Instance.new("StyleRule") r[i].Name = tostring(i) r[i].Priority = 10 - i end
	r[1].Parent = s
	s:SetStyleRules({ r[3], r[2], r[4] })
	local o = {}
	for i = 1, 4 do table.insert(o, r[i].Priority .. "/" .. r[i].Index .. "/" .. tostring(r[i].Parent)) end
	return order(s:GetStyleRules()), table.concat(o, " "), #s:GetChildren()
end)
for name, f in {
	["InsertStyleRule nil"] = function(s) s:InsertStyleRule() end,
	["InsertStyleRule Part"] = function(s) s:InsertStyleRule(Instance.new("Part")) return #s:GetChildren() end,
	["InsertStyleRule sheet"] = function(s) s:InsertStyleRule(Instance.new("StyleSheet")) return #s:GetChildren() end,
	["InsertStyleRule text"] = function(s) s:InsertStyleRule(Instance.new("StyleRule"), "x") return #s:GetChildren() end,
	["SetStyleRules nil"] = function(s) s:SetStyleRules() end,
	["SetStyleRules part"] = function(s) s:SetStyleRules({ Instance.new("Part") }) return #s:GetChildren() end,
	["SetStyleRules twice"] = function(s) local r = Instance.new("StyleRule") s:SetStyleRules({ r, r }) return #s:GetStyleRules() end,
	["SetDerives nil"] = function(s) s:SetDerives() end,
	["SetDerives self"] = function(s) s:SetDerives({ s }) return #s:GetDerives() end,
	["SetDerives rule"] = function(s) s:SetDerives({ Instance.new("StyleRule") }) return #s:GetDerives() end,
	["SetDerives twice"] = function(s) local d = Instance.new("StyleSheet") s:SetDerives({ d, d }) return #s:GetDerives(), #s:GetChildren() end,
	["SetDerives"] = function(s)
		local a, b = Instance.new("StyleSheet"), Instance.new("StyleSheet") a.Name, b.Name = "a", "b"
		s:SetDerives({ a, b })
		local o = {}
		for _, c in s:GetChildren() do table.insert(o, c.ClassName .. "/" .. c.Name .. "/" .. c.Priority .. "/" .. c.Index .. "/" .. c.StyleSheet.Name) end
		return order(s:GetDerives()), table.concat(o, " ")
	end,
	["SetDerives again"] = function(s)
		local a, b = Instance.new("StyleSheet"), Instance.new("StyleSheet") a.Name, b.Name = "a", "b"
		s:SetDerives({ a }) s:SetDerives({ b })
		return order(s:GetDerives()), #s:GetChildren()
	end,
	["a rule in a rule"] = function(s) local r, q = Instance.new("StyleRule"), Instance.new("StyleRule") r.Parent, q.Parent = s, r return #s:GetStyleRules(), #r:GetStyleRules() end,
	["link a rule"] = function() local l = Instance.new("StyleLink") l.StyleSheet = Instance.new("StyleRule") return tostring(l.StyleSheet) end,
	["defaults"] = function(s) local l, d = Instance.new("StyleLink"), Instance.new("StyleDerive") return s.Name, l.Name, tostring(l.StyleSheet), d.Name, d.Priority, d.Index, tostring(d.StyleSheet) end,
} do
	T("sheet " .. name, function()
		return f(Instance.new("StyleSheet"))
	end)
end
T("StyleRulesChanged", function()
	local s, n, out = new("StyleSheet", RS), 0, {}
	table.insert(made, s)
	s.StyleRulesChanged:Connect(function() n += 1 end)
	local function did(what) task.wait() table.insert(out, what .. n) n = 0 end
	local r = Instance.new("StyleRule")
	r.Parent = s did("parent")
	r.Selector = "Frame" did("selector")
	r.Priority = 4 did("priority")
	r:SetProperty("ZIndex", 4) did("property")
	r:SetProperty("ZIndex", 4) did("same")
	local q = Instance.new("StyleRule") q.Parent = r did("nested")
	q.Selector = "Frame" did("nested selector")
	s:SetAttribute("Red", C3(1, 1, 1)) did("attribute")
	r.Name = "x" did("name")
	r:SetPropertyTransition("Size", TweenInfo.new(1)) did("transition")
	Instance.new("StyleDerive").Parent = s did("derive")
	r.Parent = nil did("gone")
	clean()
	return table.concat(out, " ")
end)

-- Which of several rules wins. Each case sets the same property several times.
local function win(name, build)
	T("win " .. name, function()
		local screen, list = tree()
		local s = new("StyleSheet", RS)
		table.insert(made, s)
		local function rule(parent, sel, v, priority)
			local r = new("StyleRule", nil, { Selector = sel, Priority = priority or 0 })
			if v then r:SetProperty("LayoutOrder", v) end
			r.Parent = parent
			return r
		end
		build(s, rule, screen)
		new("StyleLink", screen, { StyleSheet = s })
		task.wait() task.wait()
		local o = {}
		for _, x in list do table.insert(o, x.Name .. S(x:GetStyled("LayoutOrder"))) end
		clean()
		return table.concat(o, " ")
	end)
end
win("later", function(s, r) r(s, "GuiObject", 1) r(s, "Frame", 2) r(s, "GuiObject", 3) end)
win("specific first", function(s, r) r(s, "#A", 1) r(s, "Frame", 2) r(s, "GuiObject", 3) end)
win("priority", function(s, r) r(s, "GuiObject", 1, 5) r(s, "Frame", 2, 3) r(s, "TextLabel", 3) end)
win("negative", function(s, r) r(s, "GuiObject", 1) r(s, "Frame", 2, -3) end)
win("nested", function(s, r) local a = r(s, "Frame", 1) r(a, "TextLabel", 2) r(a, ".Big", 3) r(a, "> .Primary", 4) end)
win("nested priority", function(s, r) local a = r(s, "Frame", 1) r(a, ">> GuiObject", 2, -5) r(s, "GuiObject", 3, 1) end)
win("nested high", function(s, r) local a = r(s, "Frame", 1) r(a, ">> GuiObject", 2, 50) r(s, "GuiObject", 3, 1) end)
win("nested state", function(s, r) local a = r(s, "GuiObject", 1) r(a, ":NonInteractable", 2) end)
win("nested name", function(s, r) local a = r(s, "Frame", nil) r(a, "#D", 2) r(a, "#A", 3) end)
win("nested class", function(s, r) local a = r(s, "Frame", nil) r(a, "Frame", 2) end)
win("nested tag", function(s, r) local a = r(s, "Frame", nil) r(a, ".Panel", 2) r(a, ".Primary", 3) end)
win("nested list", function(s, r) local a = r(s, "#A, #D", nil) r(a, "> TextLabel, > TextButton", 2) end)
win("nested twice", function(s, r) local a = r(s, "#A", nil) local b = r(a, "> #D", 2) r(b, "> #E", 3) end)
win("nested empty parent", function(s, r) local a = r(s, "", 1) r(a, "Frame", 2) end)
win("nested bad parent", function(s, r) local a = r(s, "Nope!", 1) r(a, "Frame", 2) end)
win("nested query", function(s, r) local a = r(s, "@ViewportDisplaySizeSmall", nil) r(a, "Frame", 2) local b = r(s, "@ViewportDisplaySizeMedium", nil) r(b, "Frame", 3) local c = r(s, "@ViewportDisplaySizeLarge", nil) r(c, "Frame", 4) end)
win("derive", function(s, r) local d = new("StyleSheet", RS) table.insert(made, d) r(d, "GuiObject", 9, 100) r(s, "Frame", 1) s:SetDerives({ d }) end)
win("derives", function(s, r)
	local d, e = new("StyleSheet", RS), new("StyleSheet", RS) table.insert(made, d) table.insert(made, e)
	r(d, "GuiObject", 9) r(e, "Frame", 8) s:SetDerives({ d, e }) r(s, "TextLabel", 1)
end)
win("derives turned", function(s, r)
	local d, e = new("StyleSheet", RS), new("StyleSheet", RS) table.insert(made, d) table.insert(made, e)
	r(d, "GuiObject", 9) r(e, "Frame", 8) s:SetDerives({ e, d })
end)
win("derive priority", function(s, r)
	local d, e = new("StyleSheet", RS), new("StyleSheet", RS) table.insert(made, d) table.insert(made, e)
	r(d, "GuiObject", 9) r(e, "Frame", 8)
	new("StyleDerive", s, { StyleSheet = d, Priority = 10 }) new("StyleDerive", s, { StyleSheet = e, Priority = 1 })
end)
win("derive chain", function(s, r)
	local d, e = new("StyleSheet", RS), new("StyleSheet", RS) table.insert(made, d) table.insert(made, e)
	r(e, "GuiObject", 9) r(d, "TextLabel", 8) d:SetDerives({ e }) s:SetDerives({ d })
end)
win("derive circle", function(s, r)
	local d = new("StyleSheet", RS) table.insert(made, d)
	r(d, "GuiObject", 9) r(s, "Frame", 8) d:SetDerives({ s }) s:SetDerives({ d })
end)
win("nearer link", function(s, r, screen)
	r(s, "GuiObject", 1) r(s, "TextLabel", 2)
	local d = new("StyleSheet", RS) table.insert(made, d) r(d, "Frame", 7)
	new("StyleLink", screen.A.D, { StyleSheet = d })
end)
win("two links", function(s, r, screen)
	r(s, "GuiObject", 1)
	local d = new("StyleSheet", RS) table.insert(made, d) r(d, "Frame", 7)
	new("StyleLink", screen, { StyleSheet = d })
end)
win("empty near link", function(s, r, screen) r(s, "GuiObject", 1) new("StyleLink", screen.A.D) end)
win("own values", function(s, r, screen) r(s, "GuiObject", 5) screen.A.LayoutOrder = 3 screen.A.B.LayoutOrder = 0 screen.A.C.LayoutOrder = 1 screen.A.C.LayoutOrder = 0 end)
win("sheet outside", function(s, r) r(s, "GuiObject", 5) s.Parent = nil end)
win("sheet in workspace", function(s, r) r(s, "GuiObject", 5) s.Parent = workspace end)
win("sheet in the gui", function(s, r, screen) r(s, "GuiObject", 5) s.Parent = screen end)

-- Tokens.
local function tok(name, build)
	T("token " .. name, function()
		local screen, list = tree()
		local s = new("StyleSheet", RS)
		table.insert(made, s)
		local r = new("StyleRule", s, { Selector = "GuiObject" })
		new("StyleLink", screen, { StyleSheet = s })
		local change = build(s, r, screen)
		task.wait() task.wait()
		local a = list[1]
		local function look() return S(a:GetStyled("BackgroundColor3")) .. " " .. S(a:GetStyled("LayoutOrder")) .. " " .. S(a:GetStyled("BackgroundTransparency")) end
		local o = look()
		if change then change() task.wait() task.wait() o ..= " then " .. look() end
		clean()
		return o
	end)
end
tok("color", function(s, r) s:SetAttribute("Red", C3(255, 0, 0)) r:SetProperty("BackgroundColor3", "$Red") return function() s:SetAttribute("Red", C3(9, 0, 0)) end end)
tok("missing", function(s, r) r:SetProperty("BackgroundColor3", "$Red") return function() s:SetAttribute("Red", C3(9, 0, 0)) end end)
tok("wrong type", function(s, r) s:SetAttribute("Red", 5) r:SetProperty("BackgroundColor3", "$Red") end)
tok("number", function(s, r) s:SetAttribute("N", 5) r:SetProperty("LayoutOrder", "$N") end)
tok("fraction for int", function(s, r) s:SetAttribute("N", 5.7) r:SetProperty("LayoutOrder", "$N") end)
tok("string number", function(s, r) s:SetAttribute("N", "5") r:SetProperty("LayoutOrder", "$N") end)
tok("through a token", function(s, r) s:SetAttribute("N", "$M") s:SetAttribute("M", 5) r:SetProperty("LayoutOrder", "$N") end)
tok("token circle", function(s, r) s:SetAttribute("N", "$M") s:SetAttribute("M", "$N") r:SetProperty("LayoutOrder", "$N") end)
tok("derived", function(s, r) local d = new("StyleSheet", RS) table.insert(made, d) d:SetAttribute("N", 7) s:SetDerives({ d }) r:SetProperty("LayoutOrder", "$N") return function() s:SetAttribute("N", 8) end end)
tok("derived rule, own token", function(s, r) local d = new("StyleSheet", RS) table.insert(made, d) d:SetAttribute("N", 7) s:SetAttribute("N", 6) new("StyleRule", d, { Selector = "GuiObject" }):SetProperty("LayoutOrder", "$N") s:SetDerives({ d }) end)
tok("on the rule", function(s, r) r:SetAttribute("N", 3) r:SetProperty("LayoutOrder", "$N") end)
tok("on the rule and sheet", function(s, r) s:SetAttribute("N", 4) r:SetAttribute("N", 3) r:SetProperty("LayoutOrder", "$N") end)
tok("on the gui", function(s, r, screen) screen:SetAttribute("N", 3) r:SetProperty("LayoutOrder", "$N") end)
tok("odd name", function(s, r) s:SetAttribute("a_b", 3) r:SetProperty("LayoutOrder", "$a_b") end)
tok("space", function(s, r) s:SetAttribute("N", 3) r:SetProperty("LayoutOrder", "$ N") end)
tok("wins when missing", function(s, r) r:SetProperty("LayoutOrder", 4) local q = new("StyleRule", s, { Selector = "GuiObject" }) q:SetProperty("LayoutOrder", "$N") end)
tok("raw wrong type", function(s, r) r:SetProperty("BackgroundTransparency", "x") end)
tok("raw int", function(s, r) r:SetProperty("LayoutOrder", 2.7) end)
tok("resolved", function(s, r) s:SetAttribute("N", 3) r:SetProperty("LayoutOrder", "$N") return function() r:SetProperty("LayoutOrder", nil) end end)

-- Signals.
T("signals", function()
	local screen, list = tree()
	local a, out = list[1], {}
	local function log(x) table.insert(out, x) end
	a.StyledPropertiesChanged:Connect(function(...) log("all" .. select("#", ...)) end)
	a:GetStyledPropertyChangedSignal("BackgroundTransparency"):Connect(function(...) log("one" .. select("#", ...) .. S(a:GetStyled("BackgroundTransparency"))) end)
	a:GetPropertyChangedSignal("BackgroundTransparency"):Connect(function() log("plain") end)
	a.Changed:Connect(function(k) log("Changed" .. k) end)
	local s, link = sheet({ { "Frame", { BackgroundTransparency = 0.5 } } }, screen)
	log("|") task.wait() task.wait() log("|")
	s:GetStyleRules()[1]:SetProperty("BackgroundTransparency", 0.25) log("s") task.wait() log("|")
	s:GetStyleRules()[1]:SetProperty("ZIndex", 4) log("z") task.wait() log("|")
	s:GetStyleRules()[1]:SetProperty("ZIndex", 4) log("same") task.wait() log("|")
	a.BackgroundTransparency = 0.7 log("own") task.wait() log("|")
	a.BackgroundTransparency = 0 log("back") task.wait() log("|")
	a.Name = "x" log("name") task.wait() log("|")
	a:AddTag("New") log("tag") task.wait() log("|")
	link:Destroy() log("gone") task.wait() log("|")
	clean()
	return table.concat(out, " ")
end)
T("styled layout", function()
	local screen, list = tree()
	local layout = new("UIListLayout", screen.A)
	sheet({ { "Frame", { Size = UDim2.fromOffset(300, 200) } }, { "TextLabel", { Size = UDim2.new(1, 0, 0, 20) } }, { "UIListLayout", { Padding = UDim.new(0, 5) } }, { "#A::UIPadding", { PaddingTop = UDim.new(0, 11), PaddingLeft = UDim.new(0, 4) } } }, screen)
	task.wait(0.2)
	local o = {}
	for _, x in list do table.insert(o, x.Name .. S(x.AbsolutePosition) .. "/" .. S(x.AbsoluteSize)) end
	clean()
	return table.concat(o, " ")
end)

-- Random sheets over the tree.
local PARTS = { "Frame", "TextLabel", "TextButton", "GuiObject", "GuiButton", ".Big", ".Primary", ".Panel", "#A", "#D", "#E", "Frame.Big", "TextButton.Primary", ":Idle", ":NonInteractable" }
for seed = 1, 60 do
	T("random " .. seed, function()
		local rng = Random.new(seed)
		local screen, list = tree()
		local function pick(t) return t[rng:NextInteger(1, #t)] end
		local function selector(nested)
			local s = if nested and rng:NextNumber() < 0.4 then pick({ "> ", ">> " }) else ""
			s ..= pick(PARTS)
			for _ = 1, rng:NextInteger(0, 2) do s ..= pick({ " > ", " >> ", ", " }) .. pick(PARTS) end
			return s
		end
		local value = 0
		local function fill(parent, depth)
			for _ = 1, rng:NextInteger(1, 4) do
				local r = new("StyleRule", nil, { Selector = selector(depth > 0), Priority = if rng:NextNumber() < 0.3 then rng:NextInteger(-3, 3) else 0 })
				for _, k in { "LayoutOrder", "ZIndex" } do
					if rng:NextNumber() < 0.7 then value += 1 r:SetProperty(k, value) end
				end
				r.Parent = parent
				if depth < 2 and rng:NextNumber() < 0.4 then fill(r, depth + 1) end
			end
		end
		local sheets = {}
		for i = 1, rng:NextInteger(1, 3) do
			sheets[i] = new("StyleSheet", RS)
			table.insert(made, sheets[i])
			fill(sheets[i], 0)
			for j = 1, i - 1 do
				if rng:NextNumber() < 0.6 then new("StyleDerive", sheets[i], { StyleSheet = sheets[j], Priority = rng:NextInteger(0, 2) }) end
			end
		end
		new("StyleLink", screen, { StyleSheet = sheets[#sheets] })
		if rng:NextNumber() < 0.3 then new("StyleLink", screen.A.D, { StyleSheet = sheets[1] }) end
		task.wait() task.wait()
		local o = {}
		for _, x in list do table.insert(o, x.Name .. S(x:GetStyled("LayoutOrder")) .. "/" .. S(x:GetStyled("ZIndex"))) end
		clean()
		return table.concat(o, " ")
	end)
end
