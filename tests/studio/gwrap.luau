local pg = game.Players.LocalPlayer:WaitForChild("PlayerGui")
local part = Instance.new("Part") part.Anchored = true part.Size = Vector3.new(8, 6, 1) part.Position = Vector3.new(0, 60, -30) part.Parent = workspace
local function new(c, p, t) local o = Instance.new(c) for k, v in t or {} do o[k] = v end o.Parent = p return o end
local WORDS = ("some words to wrap here "):rep(12)
for _, scale in { 0, .5, 1.25 } do for _, w in { { .3, 0 }, { 0, 240 }, { .2, 80 }, { .25, 0 } } do for _, at in { UDim2.new(), UDim2.fromScale(.1, .1), UDim2.fromOffset(80, 60), UDim2.fromScale(.4, 0) } do for _, ax in { 0, .5, 1 } do
	local g = new("SurfaceGui", nil, { SizingMode = Enum.SurfaceGuiSizingMode.FixedSize, CanvasSize = Vector2.new(800, 600), Adornee = part })
	if scale ~= 0 then new("UIScale", g, { Scale = scale }) end
	local l = new("TextLabel", g, { Size = UDim2.new(w[1], w[2], 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, TextSize = 20, Text = WORDS, Position = at, AnchorPoint = Vector2.new(ax, 0) })
	g.Parent = pg task.wait(.05)
	P(`{scale} w {w[1]} {w[2]} at {at} anchor {ax}`, l.AbsoluteSize, l.AbsolutePosition, l.TextBounds) g:Destroy()
end end end end
