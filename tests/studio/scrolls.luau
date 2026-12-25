local UIS = game:GetService("UserInputService")
local gui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
local out, rows = {}, {}
local s = Instance.new("ScreenGui") s.Name, s.ResetOnSpawn = "S", false s.Parent = gui
local function n(v) return string.format("%g", math.round(v * 100) / 100) end
game:GetService("Players").LocalPlayer.CameraMinZoomDistance = 12
local vi = UIS:CreateVirtualInput()
local T = Enum.UserInputState
while game:GetService("GuiService"):GetGuiInset().Y == 0 do task.wait() end
task.wait(3)
local inset = game:GetService("GuiService"):GetGuiInset()

local function pull(name, moves, o)
	o = o or {}
	local f = Instance.new("ScrollingFrame") f.Position, f.Size, f.CanvasSize = UDim2.fromOffset(40, 40), UDim2.fromOffset(200, o.high or 200), o.canvas or UDim2.fromOffset(0, 1200)
	for k, v in o.props or {} do f[k] = v end
	f.CanvasPosition = o.from or Vector2.new(0, o.at or 0) f.Parent = s
	task.wait(0.2)
	local got = {}
	local function row() local p = f.CanvasPosition table.insert(got, if p.X ~= 0 or o.wide then n(p.X) .. "/" .. n(p.Y) else n(p.Y)) end
	local at = f.AbsolutePosition + Vector2.new(90, (o.high or 200) / 2) + inset
	vi:SendTouch(1, T.Begin, at) task.wait(0.05)
	for _, by in moves do at += if type(by) == "number" then Vector2.new(0, by) else by vi:SendTouch(1, T.Change, at) task.wait() row() end
	-- Rests until the finger throws nothing.
	task.wait(0.4) row()
	vi:SendTouch(1, T.End, at)
	task.wait(1.2)
	table.insert(got, "then") row()
	table.insert(out, name .. " = " .. table.concat(got, " "))
	f:Destroy()
	task.wait(0.1)
end
local function M(...) local l = {} local a = { ... } for i = 1, #a, 2 do for _ = 1, a[i + 1] do table.insert(l, a[i]) end end return l end
for _, v in { 2, 4, 7, 10, 20, 35, 60 } do pull(`down {v} a frame`, M(v, 12)) end
for _, h in { 100, 400 } do for _, v in { 4, 20 } do pull(`down {v} a frame in {h}`, M(v, 12), { high = h }) end end
for _, a in { 5, 30, 100 } do for _, v in { 4, 20 } do pull(`down {v} a frame from {a}`, M(v, 14), { at = a }) end end
for _, v in { -4, -20, -60 } do pull(`up {-v} a frame at the end`, M(v, 12), { at = 1000 }) end
for _, v in { -4, -20 } do pull(`up {-v} a frame near the end`, M(v, 14), { at = 970 }) end
for _, v in { 5, -5, 40 } do pull(`{v} a frame in the middle`, M(v, 8), { at = 500 }) end
pull("down and back", M(10, 10, -10, 14))
pull("down, then a jump", M(10, 10, 60, 1, 1, 4))
pull("a jump, then slowly", M(60, 1, 2, 10))
pull("13 pixels, then 8 a frame", M(13, 1, 8, 10))
pull("back a little, then on", M(10, 8, -10, 2, 10, 5))
pull("back by small moves, then on", M(10, 8, -3, 4, 3, 8))
pull("back inside, then out", M(10, 6, -10, 5, 10, 6))
pull("through both ends", M(30, 5, -120, 11, 60, 4))
local W, V = UDim2.fromOffset(1200, 1200), Vector2.new
pull("slanted, no width to scroll", M(V(3, 10), 8), { wide = true, at = 300 })
pull("sideways, no width to scroll", M(V(10, 0), 8), { wide = true })
pull("sideways, always elastic", M(V(10, 0), 8), { wide = true, props = { ElasticBehavior = Enum.ElasticBehavior.Always } })
pull("slanted, both ways", M(V(4, -10), 8), { wide = true, canvas = W })
for _, v in { V(10, 0), V(10, 1), V(20, 19), V(13, 10), V(11, 3), V(4, 3), V(-20, 21), V(60, 50) } do
	pull(`both ways {v}`, M(v, 9), { canvas = W, wide = true, from = V(300, 300) })
end
for _, v in { V(5, 6), V(6, 5), V(5, 11), V(10, 10) } do pull(`one way {v}`, M(v, 9), { wide = true, at = 300 }) end
pull("never elastic", M(10, 6, -10, 4), { props = { ElasticBehavior = Enum.ElasticBehavior.Never } })
pull("only across, moved down", M(10, 6), { props = { ScrollingDirection = Enum.ScrollingDirection.X } })
pull("not enabled", M(-10, 6), { props = { ScrollingEnabled = false } })
pull("no canvas to scroll", M(10, 6), { canvas = UDim2.fromOffset(0, 100) })
pull("no canvas, always elastic", M(10, 6), { canvas = UDim2.fromOffset(0, 100), props = { ElasticBehavior = Enum.ElasticBehavior.Always } })
pull("straight 11 px", M(-11, 1))
pull("straight 12 px", M(-12, 1, -3, 3))
pull("a pan of 5.99 a frame", M(5.99, 6))
local V = Vector2.new
-- The move at which the canvas first shows a change, and where it is then and at last.
local function go(v, many, wide, o)
	o = o or {}
	local f = Instance.new("ScrollingFrame") f.Position, f.Size, f.CanvasSize = UDim2.fromOffset(40, 40), UDim2.fromOffset(200, 200), if wide then UDim2.fromOffset(wide, 1200) else UDim2.fromOffset(0, 1200)
	for k, x in o.props or {} do f[k] = x end
	local x0 = if wide then math.floor((f.CanvasSize.X.Offset - 188) / 2) else 0
	f.CanvasPosition = V(x0, 500) f.Parent = s
	task.wait(0.1)
	local base = f.CanvasPosition
	local at = f.AbsolutePosition + V(100, 100) + inset
	vi:SendTouch(1, T.Begin, at) for _ = 1, o.hold or 2 do task.wait() end
	local first, where = 0, base
	for k = 1, many do
		at += if type(v) == "function" then v(k) else v
		vi:SendTouch(1, T.Change, at) for _ = 1, o.gap or 1 do task.wait() end
		if first == 0 and f.CanvasPosition ~= base then first, where = k, f.CanvasPosition - base end
	end
	task.wait(0.35)
	local last = f.CanvasPosition - base
	vi:SendTouch(1, T.End, at) task.wait(0.05)
	f:Destroy() task.wait(0.05)
	return `{first} at {n(where.X)}/{n(where.Y)} last {n(last.X)}/{n(last.Y)}`
end
local function test(name, ...) table.insert(out, name .. " = " .. go(...) .. " ; " .. go(...)) end
for _, w in { 200, 1200 } do
	for _, v in { V(0, -10), V(0.3, -4), V(0.5, -4), V(1, -4), V(2, -4), V(0.5, -10), V(1, -10), V(2, -10), V(3, -10), V(4, -10), V(5, -10), V(0, -20), V(1, -20), V(4, -20), V(6, -20), V(8, -20), V(10, -0.5), V(10, 0) } do test(`{w} {n(v.X)},{n(v.Y)}`, v, 12, w) end
end
for _, v in { V(10, -7), V(5, -4), V(7, -10), V(4, -5), V(8, -9), V(16, -15), V(6, -6.5) } do test(`1200 {n(v.X)},{n(v.Y)}`, v, 12, 1200) test(`one way {n(v.X)},{n(v.Y)}`, v, 12) end
test("200, a step aside at 1", function(k) return V(if k == 1 then 6 else 0, -10) end, 14, 200)
test("200, a step aside at 5", function(k) return V(if k == 5 then 6 else 0, -10) end, 14, 200)
test("200, 12 aside at 5", function(k) return V(if k == 5 then 12 else 0, -10) end, 14, 200)
test("200, 1 aside from 5", function(k) return V(if k >= 5 then 1 else 0, -10) end, 14, 200)
test("200 1,-10 every 2nd frame", V(1, -10), 12, 200, { gap = 2 })
test("200 1,-10 every 4th frame", V(1, -10), 12, 200, { gap = 4 })
test("200 0,-10 every 4th frame", V(0, -10), 12, 200, { gap = 4 })
test("200 1,-10 after 20 frames", V(1, -10), 12, 200, { hold = 20 })
test("200 0,-10 long", V(0, -3), 60, 200)
test("200 0,-10, ScrollingDirection Y", V(0, -10), 12, 200, { props = { ScrollingDirection = Enum.ScrollingDirection.Y } })
test("200 0,-10, no elastic", V(0, -10), 12, 200, { props = { ElasticBehavior = Enum.ElasticBehavior.Never } })
test("one way 10,-7 every 4th frame", V(7, -10), 12, nil, { gap = 4 })
