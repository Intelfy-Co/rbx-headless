-- What a UIScale right in a gui scales: offsets, and of the scales only some.
local function probe(prefix, run)
	for line in run():gmatch("[^\n]+") do
		local name, answer = line:match("^(.-) = (.*)$")
		if name then P(prefix .. " " .. name, answer) end
	end
end
probe("gui scale", function()
local out = {}
local function add(c, p, t) local o = Instance.new(c) for k, v in t or {} do o[k] = v end o.Parent = p return o end
local function n(v) return string.format("%.2f,%.2f", v.X, v.Y) end
local function show(name, g, ...) g.Parent = game:GetService("StarterGui") task.wait(0.05) local s = {} for _, o in { ... } do table.insert(s, n(o.AbsolutePosition) .. ":" .. n(o.AbsoluteSize)) end table.insert(out, name .. " = " .. table.concat(s, "  ")) g:Destroy() end
for _, sc in { 0.5, 1.2, 2 } do
	local function gui() local g = Instance.new("SurfaceGui") g.SizingMode = "FixedSize" g.CanvasSize = Vector2.new(1000, 800) add("UIScale", g, { Scale = sc }) return g end
	local U, O, F = UDim2.new, UDim2.fromOffset, UDim2.fromScale
	local g, a, b, k
	g = gui() a = add("Frame", g, { Size = U(0.5, 10, 0.5, 10), Position = U(0.5, 20, 0.5, 20), AnchorPoint = Vector2.new(0.5, 0.5) }) show("anchor " .. sc, g, a)
	g = gui() a = add("Frame", g, { Size = F(0.5, 0.5) }) add("UISizeConstraint", a, { MaxSize = Vector2.new(400, 300) }) k = add("Frame", a, { Size = F(0.5, 0.5) }) show("constraint " .. sc, g, a, k)
	for _, l in { "UIListLayout", "UIGridLayout", "UITableLayout", "UIPageLayout" } do
		g = gui() local y = add(l, g) if l == "UIGridLayout" then y.CellSize = U(0.2, 0, 0.1, 10) end if l == "UITableLayout" then y.FillEmptySpaceColumns = true end a = add("Frame", g, { Size = U(1, 0, 0, 50) }) b = add("Frame", g, { Size = F(0.5, 0.1) }) k = add("Frame", b, { Size = U(0.5, 5, 0.5, 5) }) show(l .. " " .. sc, g, a, b, k)
	end
	for _, w in { "None", "All", "X" } do g = gui() add("UIListLayout", g, { FillDirection = "Horizontal", HorizontalFlex = if w == "None" then "None" else "Fill", Wraps = w == "X", HorizontalAlignment = "Center", VerticalAlignment = "Bottom" }) a = add("Frame", g, { Size = U(0.3, 0, 0, 50) }) b = add("Frame", g, { Size = F(0.4, 0.1) }) k = add("Frame", g, { Size = F(0.4, 0.1) }) show("row " .. w .. " " .. sc, g, a, b, k) end
	g = gui() add("UIPadding", g, { PaddingLeft = UDim.new(0.1, 5), PaddingTop = UDim.new(0, 10) }) a = add("Frame", g, { Size = F(1, 1) }) show("padding " .. sc, g, a)
	g = gui() add("UIListLayout", g) add("UIPadding", g, { PaddingLeft = UDim.new(0.1, 5), PaddingTop = UDim.new(0, 10) }) a = add("Frame", g, { Size = F(1, 0.5) }) show("padded list " .. sc, g, a)
	for _, w in { "X", "Y", "XY" } do
		for _, z in { F(0.5, 0.5), U(0, 30, 0, 30), F(0.05, 0.05) } do
			g = gui() a = add("Frame", g, { AutomaticSize = w, Size = z }) b = add("Frame", a, { Size = O(100, 40) }) show(`auto {w} {z} ` .. sc, g, a, b)
			g = gui() a = add("Frame", g, { AutomaticSize = w, Size = z }) add("UIListLayout", a) b = add("Frame", a, { Size = O(100, 40) }) show(`auto list {w} {z} ` .. sc, g, a, b)
			g = gui() a = add("Frame", g, { AutomaticSize = w, Size = z }) b = add("Frame", a, { Size = F(0.5, 0.5) }) show(`auto scaled {w} {z} ` .. sc, g, a, b)
			g = gui() a = add("ImageLabel", g, { AutomaticSize = w, Size = z }) show(`auto image {w} {z} ` .. sc, g, a)
			g = gui() a = add("TextLabel", g, { AutomaticSize = w, Size = z, TextSize = 20, Text = "", TextWrapped = false }) show(`auto text {w} {z} ` .. sc, g, a)
			g = gui() a = add("TextLabel", g, { AutomaticSize = w, Size = z, TextSize = 20, Text = "Hi", TextWrapped = true }) show(`auto wrap {w} {z} ` .. sc, g, a)
		end
	end
	g = gui() a = add("Frame", g, { Size = F(0.5, 0.5) }) add("UIAspectRatioConstraint", a, { AspectRatio = 1 }) show("aspect " .. sc, g, a)
	g = gui() a = add("Frame", g, { Size = F(0.5, 0.5), SizeConstraint = "RelativeYY" }) show("yy " .. sc, g, a)
	g = gui() a = add("Frame", g, { Size = F(0.5, 0.5), Position = O(10, 10) }) add("UIScale", a, { Scale = 0.5 }) b = add("Frame", a, { Size = U(1, 5, 1, 5) }) show("own scale " .. sc, g, a, b)
	for _, z in { U(0, 0, 2, 100), U(1, 0, 0, 0), U(0, 0, 0, 900) } do for _, au in { "None", "Y" } do for _, li in { false, true } do g = gui() a = add("ScrollingFrame", g, { Size = F(0.5, 0.5), CanvasSize = z, AutomaticCanvasSize = au }) if li then add("UIListLayout", a) end b = add("Frame", a, { Size = U(1, 0, 0.5, 0) }) k = add("Frame", a, { Size = U(1, 0, 0, 300) }) show(`scrolling {z} {au} {li} ` .. sc, g, a, b, k) end end end
	g = gui() a = add("Folder", g) b = add("Frame", a, { Size = U(0.5, 10, 0.5, 10) }) show("folder " .. sc, g, b)
	g = gui() a = add("CanvasGroup", g, { Size = F(1, 1) }) b = add("Frame", a, { Size = U(0.5, 10, 0.5, 10) }) show("group " .. sc, g, a, b)
	g = gui() a = add("Frame", g, { Size = F(0.5, 0.5) }) b = add("Frame", a, { Size = U(0.5, 10, 0.5, 10), Position = F(0.5, 0.5) }) show("deep " .. sc, g, a, b)
end
return table.concat(out, "\n")
end)
