local pg = game.Players.LocalPlayer:WaitForChild("PlayerGui")
workspace.CurrentCamera.CameraType = Enum.CameraType.Scriptable
local part = Instance.new("Part") part.Anchored = true part.Size = Vector3.new(8, 6, 1) part.Position = Vector3.new(0, 60, -30) part.Parent = workspace
local function new(c, p, t) local o = Instance.new(c) for k, v in t or {} do o[k] = v end o.Parent = p return o end
local S, O, N = UDim2.fromScale, UDim2.fromOffset, UDim2.new
local cases, order = {}, {}
local function case(name, f) cases[name] = f table.insert(order, name) end
local WORDS = ("some words to wrap here "):rep(12)
local function pad(g) new("UIPadding", g, { PaddingLeft = UDim.new(.1, 10), PaddingRight = UDim.new(.05, 4), PaddingTop = UDim.new(0, 20) }) end
local function three(g) local h = new("Frame", g, { Size = N(.5, 100, 0, 40), AnchorPoint = Vector2.new(1, 0), Position = N(1, -16, 0, 16) }) return { new("Frame", g, { Size = S(1, 1) }), h, new("Frame", h, { Size = N(.5, 10, .5, 10), Position = N(.25, 3, .25, 3) }), new("Frame", g, { Size = N(.5, 10, .5, 10), Position = S(.5, .5), AnchorPoint = Vector2.new(.5, .5) }) } end
case("plain", three)
case("pad", function(g) pad(g) return three(g) end)
case("list", function(g) new("UIListLayout", g, { Padding = UDim.new(.1, 3) }) local a = new("Frame", g, { Size = N(.5, 10, .1, 10) }) return { a, new("Frame", g, { Size = O(50, 50) }), new("Frame", a, { Size = S(.5, .5) }) } end)
case("listpad", function(g) new("UIListLayout", g, { Padding = UDim.new(.1, 3) }) pad(g) return { new("Frame", g, { Size = N(.5, 10, .1, 10) }), new("Frame", g, { Size = O(50, 50) }) } end)
case("listhidden", function(g) new("UIListLayout", g) return { new("Frame", g, { Size = S(.5, .5) }), new("Frame", g, { Size = S(.5, .5), Visible = false }) } end)
case("listflex", function(g) new("UIListLayout", g, { FillDirection = Enum.FillDirection.Horizontal, HorizontalFlex = Enum.UIFlexAlignment.Fill }) return { new("Frame", g, { Size = O(50, 50) }), new("Frame", g, { Size = O(50, 50) }) } end)
case("grid", function(g) new("UIGridLayout", g, { CellSize = N(.2, 5, .2, 5), CellPadding = N(.01, 2, .01, 2) }) local t = {} for i = 1, 6 do t[i] = new("Frame", g) end return t end)
case("table", function(g) new("UITableLayout", g, { FillEmptySpaceColumns = true }) local t = {} for i = 1, 2 do local r = new("Frame", g, { Size = N(1, 0, 0, 40) }) t[#t + 1] = r for j = 1, 2 do t[#t + 1] = new("Frame", r, { Size = O(60, 40) }) end end return t end)
case("page", function(g) new("UIPageLayout", g, { Padding = UDim.new(.1, 0) }) return { new("Frame", g, { Size = S(1, 1) }), new("Frame", g, { Size = S(.5, .5) }) } end)
case("auto", function(g) local a = new("Frame", g, { Size = S(.1, .1), AutomaticSize = Enum.AutomaticSize.XY }) return { a, new("Frame", a, { Size = O(300, 200) }), new("TextLabel", g, { Size = S(.3, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, TextSize = 20, Text = WORDS, Position = S(.1, .1) }) } end)
case("autofull", function(g) return { new("TextLabel", g, { AutomaticSize = Enum.AutomaticSize.XY, TextWrapped = true, TextSize = 30, Text = WORDS }) } end)
case("autopad", function(g) pad(g) return { new("TextLabel", g, { AutomaticSize = Enum.AutomaticSize.XY, TextWrapped = true, TextSize = 30, Text = WORDS, Position = S(.1, .1) }) } end)
case("scroll", function(g) local s = new("ScrollingFrame", g, { Size = S(.5, .5), CanvasSize = S(1, 1) }) return { s, new("Frame", s, { Size = S(.5, .5) }), new("Frame", s, { Size = O(100, 100), Position = O(10, 10) }) } end)
case("scrollpad", function(g) pad(g) local s = new("ScrollingFrame", g, { Size = S(.5, .5), CanvasSize = S(1, 1) }) return { s, new("Frame", s, { Size = S(.5, .5) }) } end)
case("scrolldeep", function(g) local f = new("Frame", g, { Size = S(.5, .5) }) local s = new("ScrollingFrame", f, { Size = S(.5, .5), CanvasSize = S(1, 1) }) return { f, s, new("Frame", s, { Size = S(.5, .5) }) } end)
case("scrollauto", function(g) local s = new("ScrollingFrame", g, { Size = S(.5, .5), CanvasSize = S(0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y }) return { s, new("Frame", s, { Size = N(1, 0, 0, 900) }) } end)
case("group", function(g) local s = new("CanvasGroup", g, { Size = S(.5, .5) }) return { s, new("Frame", s, { Size = S(.5, .5) }) } end)
case("folder", function(g) return { new("Frame", new("Folder", g), { Size = S(.5, .5) }) } end)
case("axes", function(g) return { new("Frame", g, { Size = N(.2, 0, .2, 0), SizeConstraint = Enum.SizeConstraint.RelativeYY }), new("Frame", g, { Size = N(.2, 5, .2, 0), SizeConstraint = Enum.SizeConstraint.RelativeXX }) } end)
case("axespad", function(g) pad(g) return { new("Frame", g, { Size = N(.2, 0, .2, 0), SizeConstraint = Enum.SizeConstraint.RelativeYY }), new("Frame", g, { Size = N(.2, 5, .2, 0), SizeConstraint = Enum.SizeConstraint.RelativeXX }) } end)
local function ratio(name, r, t, w) case(name, function(g) if w then pad(g) end local s = new("Frame", g, { Size = S(.9, .9), AnchorPoint = Vector2.new(.5, .5), Position = S(.5, .5) }) local c = new("UIAspectRatioConstraint", s, t) c.AspectRatio = r return { s } end) end
ratio("ratio fit", 2) ratio("ratio tall", .5, { AspectType = Enum.AspectType.ScaleWithParentSize }) ratio("ratio wide", 3, { AspectType = Enum.AspectType.ScaleWithParentSize, DominantAxis = Enum.DominantAxis.Height }) ratio("ratio pad", 3, { AspectType = Enum.AspectType.ScaleWithParentSize, DominantAxis = Enum.DominantAxis.Height }, true)
case("limit", function(g) local s = new("Frame", g, { Size = S(1, 1) }) new("UISizeConstraint", s, { MaxSize = Vector2.new(300, 200) }) return { s } end)
case("own", function(g) local a = new("Frame", g, { Size = N(.5, 10, .5, 10), AnchorPoint = Vector2.new(.5, 0), Position = S(.5, 0) }) new("UIScale", a, { Scale = 1.5 }) return { a, new("Frame", a, { Size = N(.5, 10, .5, 10) }) } end)
case("text", function(g) return { new("TextLabel", g, { Size = S(.25, .25), TextSize = 20, TextWrapped = true, Text = WORDS }), new("TextLabel", g, { Size = S(.25, .1), TextScaled = true, Text = "Hello there" }) } end)
for _, kind in { "surface", "screen" } do for _, scale in { 1.25, 1, .5, 0 } do for _, name in order do
	local g = if kind == "surface" then new("SurfaceGui", nil, { SizingMode = Enum.SurfaceGuiSizingMode.FixedSize, CanvasSize = Vector2.new(800, 600), Adornee = part }) else new("ScreenGui")
	if kind == "surface" or scale == 1.25 then
		new("UIScale", g, { Scale = scale })
		local list = cases[name](g) g.Parent = pg task.wait(.05)
		for i, o in list do P(`{kind} {scale} {name} {i}`, o.AbsoluteSize, o.AbsolutePosition, o:IsA("TextLabel") and o.TextBounds or nil) end
	end
	g:Destroy()
end end end
