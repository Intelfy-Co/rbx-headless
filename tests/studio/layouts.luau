-- Random trees of GUI objects, odd values among them, and where Studio puts them.
local player = game.Players.LocalPlayer
local seed = 0
local function rnd(n: number): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return math.floor(seed / 65536) % n
end
local function pick(list) return list[rnd(#list) + 1] end
local function item(enum) return pick(enum:GetEnumItems()) end
local function ud(big) return UDim.new(pick({ 0, 0, 0.1, 0.25, 0.5, 1 }), pick({ 0, 0, 5, 10, 25, big or 60, -7 })) end
local function ud2(big)
	local a, b = ud(big), ud(big)
	return UDim2.new(a, b)
end
local gui = Instance.new("ScreenGui")
gui.Name = "Probe" gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")
local function num(n) return string.format("%.5g", if n == 0 then 0 else n) end
local desc
local function set(o, k, v)
	(o :: any)[k] = v
	table.insert(desc, `{k}={tostring(v):gsub("Enum%.%w+%.", "")}`)
end
local layouts, later = {}, {}
function layouts.List(l)
	set(l, "FillDirection", pick({ Enum.FillDirection.Vertical, Enum.FillDirection.Horizontal }))
	set(l, "HorizontalAlignment", item(Enum.HorizontalAlignment))
	set(l, "VerticalAlignment", item(Enum.VerticalAlignment))
	set(l, "Padding", ud(12))
	set(l, "SortOrder", pick({ Enum.SortOrder.Name, Enum.SortOrder.LayoutOrder }))
	if MODE == "flex" then
		set(l, "Wraps", rnd(2) == 0)
		set(l, "HorizontalFlex", item(Enum.UIFlexAlignment))
		set(l, "VerticalFlex", item(Enum.UIFlexAlignment))
		set(l, "ItemLineAlignment", item(Enum.ItemLineAlignment))
	end
end
function layouts.Grid(l)
	set(l, "CellPadding", ud2(8))
	set(l, "CellSize", UDim2.new(pick({ 0, 0.2, 0.5 }), pick({ 20, 50, 33 }), pick({ 0, 0.2, 0.5 }), pick({ 20, 50, 33 })))
	set(l, "FillDirection", item(Enum.FillDirection))
	set(l, "FillDirectionMaxCells", pick({ 0, 0, 1, 2, 3 }))
	set(l, "StartCorner", item(Enum.StartCorner))
	set(l, "HorizontalAlignment", item(Enum.HorizontalAlignment))
	set(l, "VerticalAlignment", item(Enum.VerticalAlignment))
	set(l, "SortOrder", pick({ Enum.SortOrder.Name, Enum.SortOrder.LayoutOrder }))
end
function layouts.Table(l)
	set(l, "FillDirection", item(Enum.FillDirection))
	set(l, "FillEmptySpaceColumns", rnd(2) == 0)
	set(l, "FillEmptySpaceRows", rnd(2) == 0)
	set(l, "MajorAxis", item(Enum.TableMajorAxis))
	set(l, "Padding", ud2(6))
	set(l, "HorizontalAlignment", item(Enum.HorizontalAlignment))
	set(l, "VerticalAlignment", item(Enum.VerticalAlignment))
end
local function extras(o, odds)
	local function add(class, fn)
		if rnd(odds) == 0 then
			local c = Instance.new(class)
			table.insert(desc, "+" .. class)
			fn(c)
			c.Parent = o
		end
	end
	add("UIPadding", function(p)
		for _, side in { "PaddingTop", "PaddingBottom", "PaddingLeft", "PaddingRight" } do
			if rnd(2) == 0 then set(p, side, UDim.new(pick({ 0, 0, 0.1 }), pick({ 0, 4, 9, 20 }))) end
		end
	end)
	add("UISizeConstraint", function(c)
		if rnd(2) == 0 then set(c, "MinSize", Vector2.new(pick({ 0, 30, 90 }), pick({ 0, 30, 90 }))) end
		if rnd(2) == 0 then set(c, "MaxSize", Vector2.new(pick({ 90, 150, math.huge }), pick({ 90, 100, math.huge }))) end
	end)
	add("UIAspectRatioConstraint", function(c)
		set(c, "AspectRatio", pick({ 0.5, 1, 1.5, 3 }))
		set(c, "AspectType", item(Enum.AspectType))
		set(c, "DominantAxis", item(Enum.DominantAxis))
	end)
	add("UIScale", function(c) set(c, "Scale", pick({ 0.5, 1.25, 2 })) end)
	if MODE == "flex" then
		add("UIFlexItem", function(c)
			set(c, "FlexMode", item(Enum.UIFlexMode))
			set(c, "GrowRatio", pick({ 0, 1, 2 }))
			set(c, "ShrinkRatio", pick({ 0, 1, 2 }))
			set(c, "ItemLineAlignment", item(Enum.ItemLineAlignment))
		end)
	end
end
local function make(parent, depth, index)
	local o = Instance.new(if MODE == "scroll" and rnd(3) == 0 then "ScrollingFrame" else "Frame") :: any
	o.Name = pick({ "a", "b", "c" }) .. index
	table.insert(desc, `[{depth}{o.Name}{if o:IsA("ScrollingFrame") then "S" else ""}`)
	set(o, "Size", ud2(80))
	set(o, "Position", ud2(40))
	if rnd(3) == 0 then set(o, "AnchorPoint", Vector2.new(pick({ 0, 0.5, 1 }), pick({ 0, 0.5, 1 }))) end
	if rnd(4) == 0 then set(o, "LayoutOrder", rnd(5) - 2) end
	if rnd(8) == 0 then set(o, "Visible", false) end
	if rnd(6) == 0 then set(o, "SizeConstraint", item(Enum.SizeConstraint)) end
	if MODE == "auto" and rnd(2) == 0 then set(o, "AutomaticSize", item(Enum.AutomaticSize)) end
	if MODE == "border" then set(o, "BorderSizePixel", rnd(4)) set(o, "BorderMode", item(Enum.BorderMode)) end
	if o:IsA("ScrollingFrame") then
		set(o, "CanvasSize", ud2(300))
		if rnd(2) == 0 then set(o, "AutomaticCanvasSize", item(Enum.AutomaticSize)) end
		later[o] = Vector2.new(rnd(3) * 20, rnd(3) * 20)
		set(o, "ScrollBarThickness", pick({ 0, 12, 7 }))
		set(o, "ScrollingDirection", item(Enum.ScrollingDirection))
		set(o, "VerticalScrollBarInset", item(Enum.ScrollBarInset))
		set(o, "HorizontalScrollBarInset", item(Enum.ScrollBarInset))
	end
	extras(o, 7)
	if depth < 3 then
		local kind = pick(KINDS)
		if kind ~= "" then
			local l = Instance.new(`UI{kind}Layout`)
			table.insert(desc, "+" .. kind)
			layouts[kind](l)
			l.Parent = o
		end
		for i = 1, rnd(4) do make(o, depth + 1, i) end
	end
	table.insert(desc, "]")
	o.Parent = parent
	return o
end
local function run(mode, kinds, count)
	MODE, KINDS = mode, kinds
	for n = 1, count do
		seed = n * 7919 + #mode * 104729 + #kinds
		desc = {}
		local root = Instance.new("Frame")
		root.Size = UDim2.fromOffset(400, 300)
		root.Parent = gui
		local top = make(root, 1, 1)
		task.wait()
		for o, at in later do
			o.CanvasPosition = at
		end
		table.clear(later)
		task.wait()
		task.wait()
		local got = {}
		local function walk(o)
			local p, s = o.AbsolutePosition - root.AbsolutePosition, o.AbsoluteSize
			local line = `{o.Name} {num(p.X)} {num(p.Y)} {num(s.X)} {num(s.Y)}`
			if o:IsA("ScrollingFrame") then
				line ..= ` canvas {num(o.AbsoluteCanvasSize.X)} {num(o.AbsoluteCanvasSize.Y)} window {num(o.AbsoluteWindowSize.X)} {num(o.AbsoluteWindowSize.Y)} at {num(o.CanvasPosition.X)} {num(o.CanvasPosition.Y)}`
			end
			local l = o:FindFirstChildWhichIsA("UILayout") :: any
			if l then line ..= ` content {num(l.AbsoluteContentSize.X)} {num(l.AbsoluteContentSize.Y)}` end
			table.insert(got, line)
			local list = {}
			for _, c in o:GetChildren() do if c:IsA("GuiObject") then table.insert(list, c) end end
			table.sort(list, function(a, b) return a.Name:sub(2) < b.Name:sub(2) end)
			for _, c in list do walk(c) end
		end
		walk(top)
		table.insert(out, `{mode} {n} = {table.concat(got, "; ")}`)
		root:Destroy()
	end
end
run("plain", { "" }, 60)
run("list", { "List", "List", "" }, 80)
run("grid", { "Grid", "Grid", "" }, 60)
run("table", { "Table", "Table", "" }, 60)
run("auto", { "", "List", "List", "Grid" }, 80)
run("scroll", { "", "List", "Grid" }, 60)
run("flex", { "List", "List", "" }, 80)
run("border", { "" }, 20)
