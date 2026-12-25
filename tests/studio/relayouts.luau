local gui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
local RunS = game:GetService("RunService")
local made = {}
local function new(class, parent, props)
	local o = Instance.new(class)
	for k, v in props or {} do (o :: any)[k] = v end
	o.Parent = parent
	return o
end
local function clean() for _, o in made do o:Destroy() end made = {} end
local function S(v)
	if type(v) == "number" then return string.format("%.4g", v) end
	return (string.gsub(tostring(v), " ", ""))
end
local KEYS = { "AbsoluteSize", "AbsolutePosition", "AbsoluteRotation", "AbsoluteContentSize", "AbsoluteCellSize", "AbsoluteCellCount", "AbsoluteCanvasSize", "AbsoluteWindowSize", "TextBounds", "TextFits", "CanvasPosition" }
-- Every signal of the objects in the order they fire, with the value then.
local heard
local function log(x) table.insert(heard, x) end
local function listen(o, short)
	for _, k in KEYS do
		local ok = pcall(function() return (o :: any)[k] end)
		if ok then
			o:GetPropertyChangedSignal(k):Connect(function() log(short .. "." .. string.gsub(k, "[a-z]", "") .. string.sub(k, -4) .. S((o :: any)[k])) end)
		end
	end
	o.Changed:Connect(function(k) log(short .. "~" .. string.gsub(k, "[a-z]", "") .. string.sub(k, -4)) end)
end
local marks = {}
local on = false
for _, n in { "PreRender", "PreAnimation", "PreSimulation", "PostSimulation", "Heartbeat" } do
	(RunS :: any)[n]:Connect(function() if on then log("<" .. n .. ">") end end)
end
local function screenOf()
	local s = new("ScreenGui", gui, { Name = "S", ResetOnSpawn = false })
	table.insert(made, s)
	return s
end
task.wait(0.5)
-- What a change fires, and when. The change comes just after a Heartbeat wait.
local function change(name, build, act)
	T(name, function()
		heard = {}
		local s = screenOf()
		local a = new("Frame", s, { Name = "A", Size = UDim2.fromOffset(200, 100), Position = UDim2.fromOffset(10, 20) })
		local b = new("Frame", a, { Name = "B", Size = UDim2.fromScale(0.5, 0.5) })
		local x = if build then build(a, b, s) else nil
		task.wait(0.1)
		listen(a, "a") listen(b, "b") listen(s, "s")
		if x then listen(x, "x") end
		RunS.Heartbeat:Wait()
		on = true
		act(a, b, x, s)
		log("done")
		task.wait()
		log("wait")
		task.wait()
		on = false
		clean()
		return table.concat(heard, " ")
	end)
end
change("size", nil, function(a) a.Size = UDim2.fromOffset(100, 100) end)
change("size read after", nil, function(a, b) a.Size = UDim2.fromOffset(100, 100) log("read" .. S(b.AbsoluteSize)) end)
change("position", nil, function(a) a.Position = UDim2.fromOffset(30, 20) end)
change("both", nil, function(a) a.Position = UDim2.fromOffset(30, 20) a.Size = UDim2.fromOffset(100, 100) end)
change("there and back", nil, function(a) a.Size = UDim2.fromOffset(100, 100) a.Size = UDim2.fromOffset(200, 100) end)
change("there and back, read", nil, function(a) a.Size = UDim2.fromOffset(100, 100) local _ = a.AbsoluteSize a.Size = UDim2.fromOffset(200, 100) end)
change("twice", nil, function(a) a.Size = UDim2.fromOffset(100, 100) a.Size = UDim2.fromOffset(50, 100) end)
change("rotation", nil, function(a) a.Rotation = 30 end)
change("anchor", nil, function(a) a.AnchorPoint = Vector2.new(0.5, 0.5) end)
change("same absolute", nil, function(a) a.Size = UDim2.new(0, 200, 0, 100) a.Position = UDim2.new(0, 10, 0, 20) end)
change("hidden", nil, function(a) a.Visible = false a.Size = UDim2.fromOffset(100, 100) end)
change("hidden before", function(a) a.Visible = false end, function(a) a.Size = UDim2.fromOffset(100, 100) end)
change("screen off", function(a, b, s) s.Enabled = false end, function(a) a.Size = UDim2.fromOffset(100, 100) end)
change("screen turned off", nil, function(a, b, x, s) s.Enabled = false a.Size = UDim2.fromOffset(100, 100) end)
change("inset", nil, function(a, b, x, s) s.IgnoreGuiInset = true end)
change("scale", nil, function(a) new("UIScale", a, { Scale = 0.5 }) end)
change("padding", nil, function(a) new("UIPadding", a, { PaddingTop = UDim.new(0, 10) }) end)
change("a layout comes", nil, function(a) new("UIListLayout", a, { HorizontalAlignment = Enum.HorizontalAlignment.Right }) end)
change("list grows", function(a) return new("UIListLayout", a, { Padding = UDim.new(0, 3) }) end, function(a) new("Frame", a, { Size = UDim2.fromOffset(20, 20) }) end)
change("list padding", function(a, b) b:Clone().Parent = a return new("UIListLayout", a, { Padding = UDim.new(0, 3) }) end, function(a, b, x) x.Padding = UDim.new(0, 9) end)
change("grid", function(a, b) b:Clone().Parent = a return new("UIGridLayout", a, {}) end, function(a, b, x) x.CellSize = UDim2.fromOffset(30, 30) end)
change("grid size", function(a, b) b:Clone().Parent = a return new("UIGridLayout", a, { CellSize = UDim2.fromScale(0.5, 0.2) }) end, function(a, b, x) a.Size = UDim2.fromOffset(100, 100) end)
change("text", function(a) return new("TextLabel", a, { Text = "Hello", TextSize = 20, AutomaticSize = Enum.AutomaticSize.XY }) end, function(a, b, x) x.Text = "Hello there" end)
change("text size", function(a) return new("TextLabel", a, { Text = "Hello", TextSize = 20, Size = UDim2.fromOffset(50, 20) }) end, function(a, b, x) x.TextSize = 30 end)
change("text read", function(a) return new("TextLabel", a, { Text = "Hello", TextSize = 20, Size = UDim2.fromOffset(50, 20) }) end, function(a, b, x) x.TextSize = 30 log(S(x.TextBounds)) end)
change("scrolled", function(a) local f = new("ScrollingFrame", a, { Size = UDim2.fromOffset(100, 50), CanvasSize = UDim2.fromOffset(0, 300) }) return f end, function(a, b, x) x.CanvasPosition = Vector2.new(0, 40) end)
change("scrolled with a child", function(a, b) local f = new("ScrollingFrame", a, { Size = UDim2.fromOffset(100, 50), CanvasSize = UDim2.fromOffset(0, 300) }) b.Parent = f return f end, function(a, b, x) x.CanvasPosition = Vector2.new(0, 40) end)
change("canvas", function(a) return new("ScrollingFrame", a, { Size = UDim2.fromOffset(100, 50), CanvasSize = UDim2.fromOffset(0, 300) }) end, function(a, b, x) x.CanvasSize = UDim2.fromOffset(0, 200) end)
change("canvas grows", function(a) return new("ScrollingFrame", a, { Size = UDim2.fromOffset(100, 50), CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y }) end, function(a, b, x) new("Frame", x, { Size = UDim2.fromOffset(20, 200) }) end)
change("window", function(a) return new("ScrollingFrame", a, { Size = UDim2.fromOffset(100, 50), CanvasSize = UDim2.fromOffset(0, 300) }) end, function(a, b, x) x.Size = UDim2.fromOffset(100, 70) end)
change("moved to another", function(a, b, s) return new("Frame", s, { Name = "C", Size = UDim2.fromOffset(40, 40), Position = UDim2.fromOffset(300, 300) }) end, function(a, b, x) b.Parent = x end)
change("taken out", nil, function(a, b) b.Parent = nil end)
change("taken out and back", nil, function(a, b) b.Parent = nil b.Parent = a end)
change("destroyed", nil, function(a, b) b:Destroy() end)
change("screen taken out", nil, function(a, b, x, s) s.Parent = nil end)
change("tween", nil, function(a) game:GetService("TweenService"):Create(a, TweenInfo.new(0), { Size = UDim2.fromOffset(100, 100) }):Play() end)
change("in a folder", function(a, b) local f = new("Folder", a) b.Parent = f return b end, function(a) a.Size = UDim2.fromOffset(100, 100) end)
for _, n in { "PreRender", "PreAnimation", "PreSimulation", "PostSimulation" } do
	change("from " .. n, nil, function(a) (RunS :: any)[n]:Wait() a.Size = UDim2.fromOffset(100, 100) log("set") end)
end
-- A new object, listened to from the start.
local function fresh(name, make)
	T("new " .. name, function()
		heard = {}
		local s = screenOf()
		local host = new("Frame", s, { Size = UDim2.fromOffset(200, 100), Position = UDim2.fromOffset(10, 20) })
		task.wait(0.1)
		RunS.Heartbeat:Wait()
		on = true
		make(host, s)
		log("done")
		task.wait() log("wait") task.wait()
		on = false
		clean()
		return table.concat(heard, " ")
	end)
end
fresh("frame", function(p) local f = Instance.new("Frame") listen(f, "f") f.Size = UDim2.fromOffset(5, 5) f.Parent = p end)
fresh("frame, size after", function(p) local f = Instance.new("Frame") listen(f, "f") f.Parent = p f.Size = UDim2.fromOffset(5, 5) end)
fresh("frame, nothing set", function(p) local f = Instance.new("Frame") listen(f, "f") f.Parent = p end)
fresh("frame at the origin", function(p, s) local f = Instance.new("Frame") listen(f, "f") f.Parent = s end)
fresh("frame, heard after", function(p) local f = Instance.new("Frame") f.Size = UDim2.fromOffset(5, 5) f.Parent = p listen(f, "f") end)
fresh("frame, read then heard", function(p) local f = Instance.new("Frame") f.Size = UDim2.fromOffset(5, 5) f.Parent = p local _ = f.AbsoluteSize listen(f, "f") end)
fresh("frame, loose", function(p) local f = Instance.new("Frame") listen(f, "f") f.Size = UDim2.fromOffset(5, 5) end)
fresh("label", function(p) local f = Instance.new("TextLabel") listen(f, "f") f.Text = "Hi" f.Size = UDim2.fromOffset(50, 50) f.Parent = p end)
fresh("tree", function(p) local f = Instance.new("Frame") local g = Instance.new("Frame") g.Size = UDim2.fromScale(1, 1) g.Parent = f listen(g, "g") listen(f, "f") f.Size = UDim2.fromOffset(5, 5) f.Parent = p end)
fresh("list", function(p) local l = Instance.new("UIListLayout") listen(l, "l") l.Parent = p new("Frame", p, { Size = UDim2.fromOffset(5, 5) }) end)
fresh("screen", function() local s = Instance.new("ScreenGui") listen(s, "s") table.insert(made, s) s.Parent = gui end)
fresh("scroller", function(p) local f = Instance.new("ScrollingFrame") listen(f, "f") f.Size = UDim2.fromOffset(50, 50) f.Parent = p end)
-- Folders and the like between GUI objects.
for _, class in { "Folder", "Configuration", "Model", "StringValue", "Part", "LocalScript", "ScreenGui", "UIListLayout", "UIStroke", "Actor", "Tool", "SurfaceGui", "ViewportFrame", "Path2D" } do
	T("held by a " .. class, function()
		local s = screenOf()
		local a = new("Frame", s, { Size = UDim2.fromOffset(200, 100), Position = UDim2.fromOffset(10, 20), Rotation = 10 })
		new("UIPadding", a, { PaddingTop = UDim.new(0, 10) })
		local x = new(class, a)
		local h = new("Frame", x, { Size = UDim2.fromScale(0.5, 0.5), Position = UDim2.fromScale(0.1, 0.1) })
		local i = new("Frame", h, { Size = UDim2.fromScale(0.5, 0.5) })
		local t = new(class, s)
		local j = new("Frame", t, { Size = UDim2.fromScale(0.5, 0.5) })
		task.wait() task.wait()
		local r = S(h.AbsolutePosition) .. "/" .. S(h.AbsoluteSize) .. "/" .. S(h.AbsoluteRotation) .. " " .. S(i.AbsolutePosition) .. "/" .. S(i.AbsoluteSize) .. " " .. S(j.AbsolutePosition) .. "/" .. S(j.AbsoluteSize)
		clean()
		return r
	end)
end
T("folder and layouts", function()
	local heard = {}
	for _, q in { "UIListLayout", "UIGridLayout", "UITableLayout", "UIPageLayout", "UIScale", "UISizeConstraint", "AutomaticSize", "Canvas", "Scroll" } do
		local s = screenOf()
		local a = new(if q == "Scroll" then "ScrollingFrame" else "Frame", s, { Size = UDim2.fromOffset(200, 100) })
		if q == "Scroll" then a.CanvasSize = UDim2.fromOffset(100, 300) a.CanvasPosition = Vector2.new(0, 50)
		elseif q == "Canvas" then a:Destroy() a = new("ScrollingFrame", s, { Size = UDim2.fromOffset(200, 100), CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y })
		elseif q == "AutomaticSize" then a.AutomaticSize = Enum.AutomaticSize.XY
		else local l = new(q, a) if q == "UIScale" then l.Scale = 0.5 elseif q == "UISizeConstraint" then l.MaxSize = Vector2.new(50, 50) else l.SortOrder = Enum.SortOrder.LayoutOrder end end
		local first = new("Frame", a, { Size = UDim2.fromOffset(20, 20), LayoutOrder = 1 })
		local f = new("Folder", a)
		local h = new("Frame", f, { Size = UDim2.fromOffset(60, 250), LayoutOrder = 0 })
		local g = new("Frame", new("Folder", f), { Size = UDim2.fromScale(0.5, 0.5) })
		task.wait() task.wait()
		table.insert(heard, q .. " " .. S(a.AbsoluteSize) .. " " .. S(first.AbsolutePosition) .. " " .. S(h.AbsolutePosition) .. "/" .. S(h.AbsoluteSize) .. " " .. S(g.AbsolutePosition) .. "/" .. S(g.AbsoluteSize) .. (if a:IsA("ScrollingFrame") then " " .. S(a.AbsoluteCanvasSize) else ""))
		clean()
	end
	return table.concat(heard, "; ")
end)
T("folder order", function()
	local s = screenOf()
	local a = new("Frame", s, { Size = UDim2.fromOffset(200, 100) })
	local names = {}
	local function f(n, p, z) return new("TextButton", p, { Name = n, Size = UDim2.fromOffset(50, 50), ZIndex = z or 1 }) end
	f("one", a) local h = new("Folder", a) f("two", h) f("three", a) f("high", h, 2) f("four", a) f("alsohigh", a, 2) f("low", new("Folder", h), 0)
	task.wait() task.wait()
	for _, o in gui:GetGuiObjectsAtPosition(10, 10) do table.insert(names, o.Name) end
	local r = table.concat(names, " ")
	s.ZIndexBehavior = Enum.ZIndexBehavior.Global
	task.wait() task.wait()
	names = {}
	for _, o in gui:GetGuiObjectsAtPosition(10, 10) do table.insert(names, o.Name) end
	clean()
	return r, table.concat(names, " ")
end)
T("folder in the PlayerGui", function()
	local f = new("Folder", gui) table.insert(made, f)
	local s = new("ScreenGui", f) local a = new("Frame", s, { Size = UDim2.fromScale(1, 1) })
	task.wait() task.wait()
	local n = #gui:GetGuiObjectsAtPosition(500, 500)
	local r = S(a.AbsoluteSize) .. " " .. S(s.AbsoluteSize) .. " " .. n
	clean()
	return r
end)
