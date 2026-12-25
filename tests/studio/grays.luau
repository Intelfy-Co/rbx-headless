-- Raycasts on blocks and balls to the last bit, and text on a server's SurfaceGuis.
local function g9(x) return string.format("%.9g", x) end
local function v9(v) return g9(v.X) .. "," .. g9(v.Y) .. "," .. g9(v.Z) end
local rng = Random.new(11)
local function cast(name, cf, size, o, d, shape)
	local p = Instance.new("Part") p.Anchored = true p.Size = size p.CFrame = cf p.Shape = shape or Enum.PartType.Block p.Parent = workspace
	local params = RaycastParams.new() params.FilterType = Enum.RaycastFilterType.Include params.FilterDescendantsInstances = { p }
	local h = workspace:Raycast(o, d, params)
	P(name, if h then v9(h.Position) .. " d " .. g9(h.Distance) .. " n " .. v9(h.Normal) else "none")
	p:Destroy()
end
for i, len in { 300, 200, 100, 77, 41.3, 5000 } do
	cast(`down low {len}`, CFrame.new(3, .5, 7), V(20, 1, 20), V(1.1 * i, 30.7, 2.3 * i), V(0, -len, 0))
end
for i = 1, 30 do
	local size = V(rng:NextNumber(1, 60), rng:NextNumber(1, 60), rng:NextNumber(1, 60))
	local at = V(rng:NextNumber(-900, 900), rng:NextNumber(0, 200), rng:NextNumber(-900, 900))
	local cf = if i % 3 == 0 then CFrame.new(at) * CFrame.Angles(rng:NextNumber(-3, 3), rng:NextNumber(-3, 3), 0) else CFrame.new(at)
	local dir = rng:NextUnitVector()
	local o = at - dir * rng:NextNumber(60, 150)
	cast(`block {i}`, cf, size, o, dir * rng:NextNumber(200, 400))
end
for i = 1, 8 do
	local at = V(rng:NextNumber(-90, 90), rng:NextNumber(0, 20), rng:NextNumber(-90, 90)) local dir = rng:NextUnitVector()
	cast(`ball {i}`, CFrame.new(at), V(6, 6, 6), at - dir * 40 + V(.3, .4, .5), dir * 100, Enum.PartType.Ball)
end
local part = Instance.new("Part") part.Anchored = true part.Size = V(20, 10, 1) part.Position = V(0, 60, 0) part.Parent = workspace
local gui = Instance.new("SurfaceGui") gui.CanvasSize = Vector2.new(1000, 600) gui.Parent = part
local texts = { [3] = "123,456 coins", [4] = "Hello World again" }
local list = {}
for _, f in { Enum.Font.FredokaOne, Enum.Font.GothamBold, Enum.Font.SourceSans, Enum.Font.BuilderSans } do
	for i = 3, 4 do local t = texts[i]
		for _, how in { "size 21", "size 57", "size 14.5", "scaled 21", "scaled 21.384", "scaled 57.12", "scaled 57", "wide 34", "stroke 21" } do
			local l = Instance.new("TextLabel") l.Font = f l.Text = t l.TextWrapped = true
			local kind, n = how:match("(%a+) ([%d%.]+)") n = tonumber(n)
			l.Size = UDim2.fromOffset(if kind == "wide" then 120 else 900, n)
			if kind == "size" then l.TextSize = n l.Size = UDim2.fromOffset(900, 100) else l.TextScaled = true end
			if kind == "stroke" then local s = Instance.new("UIStroke") s.Thickness = 3 s.Parent = l end
			l.Parent = gui
			table.insert(list, { `{f.Name} {i} {how}`, l })
		end
	end
end
task.wait(1)
for _, e in list do P("server surface " .. e[1], e[2].TextBounds.X, e[2].TextBounds.Y) end
