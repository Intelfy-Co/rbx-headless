-- BindToRenderStep and the RunService signals of a LocalScript.
local RS = game:GetService("RunService")
local log = {}
local function note(s)
	table.insert(log, s)
end
-- Runs for some frames, then joins what each frame logged.
local function frames(n, fn)
	table.clear(log)
	RS.Heartbeat:Wait()
	table.clear(log)
	fn()
	for _ = 1, n do
		RS.Heartbeat:Wait()
		note("/")
	end
	return table.concat(log, " ")
end
local function bind(name, priority, fn)
	RS:BindToRenderStep(name, priority, fn or function() note(name) end)
end
local function unbind(...)
	for _, name in { ... } do
		pcall(RS.UnbindFromRenderStep, RS, name)
	end
end
task.wait(2)
T("order of priorities", function()
	local s = frames(2, function()
		bind("c", 300) bind("a", 100) bind("b", 200) bind("z", 0) bind("n", -5) bind("top", 2001)
	end)
	unbind("a", "b", "c", "z", "n", "top")
	return s
end)
for _, p in { -5, 0, 2000, 2001, 100000 } do
	T("priority " .. p, function()
		local s = frames(2, function() bind("a", p) bind("b", 500) end)
		unbind("a", "b")
		return s
	end)
end
T("equal priorities", function()
	local s = frames(2, function()
		for _, n in { "d", "b", "a", "c" } do bind(n, 500) end
	end)
	unbind("a", "b", "c", "d")
	return s
end)
T("the same name twice", function()
	local s = frames(2, function()
		bind("a", 100, function() note("first") end)
		bind("a", 50, function() note("second") end)
	end)
	RS:UnbindFromRenderStep("a")
	local t = frames(2, function() end)
	local ok, err = pcall(RS.UnbindFromRenderStep, RS, "a")
	local u = frames(1, function() end)
	unbind("a")
	return s, "after one", t, ok, err, u
end)
T("unbinding what is not bound", function()
	return pcall(RS.UnbindFromRenderStep, RS, "never")
end)
T("arguments", function()
	local got
	bind("a", 100, function(...) got = table.pack(...) end)
	task.wait(0.1)
	unbind("a")
	return got.n, typeof(got[1]), got[1] > 0 and got[1] < 0.2
end)
T("unbinds itself", function()
	local s = frames(3, function()
		bind("a", 100, function() note("a") RS:UnbindFromRenderStep("a") end)
		bind("b", 200)
	end)
	unbind("b")
	return s
end)
T("unbinds a later one", function()
	local s = frames(2, function()
		bind("a", 100, function() note("a") unbind("b") end)
		bind("b", 200)
		bind("c", 300)
	end)
	unbind("a", "c")
	return s
end)
T("unbinds an earlier one", function()
	local s = frames(2, function()
		bind("a", 100)
		bind("b", 200, function() note("b") unbind("a") end)
	end)
	unbind("b")
	return s
end)
T("binds while running", function()
	local once = false
	local s = frames(3, function()
		bind("b", 200, function()
			note("b")
			if not once then
				once = true
				bind("a", 100)
				bind("c", 300)
				bind("b2", 200)
			end
		end)
	end)
	unbind("a", "b", "c", "b2")
	return s
end)
T("one that errors", function()
	local s = frames(3, function()
		bind("a", 100, function() note("a") error("oops") end)
		bind("b", 200)
	end)
	unbind("a", "b")
	return s
end)
T("one that yields", function()
	local n = 0
	local s = frames(5, function()
		bind("a", 100, function()
			n += 1
			local k = n
			note("in" .. k)
			task.wait()
			note("out" .. k)
		end)
	end)
	unbind("a")
	task.wait(0.1)
	return s
end)
T("one that yields on the signal", function()
	local n = 0
	local s = frames(4, function()
		bind("a", 100, function()
			n += 1
			local k = n
			note("in" .. k)
			RS.RenderStepped:Wait()
			note("out" .. k)
		end)
	end)
	unbind("a")
	task.wait(0.1)
	return s
end)
T("around the signals", function()
	local cs = {}
	local s = frames(2, function()
		for _, n in { "PreRender", "RenderStepped", "PreAnimation", "Stepped", "PreSimulation", "PostSimulation" } do
			table.insert(cs, (RS :: any)[n]:Connect(function() note(n) end))
		end
		bind("first", Enum.RenderPriority.First.Value)
		bind("last", Enum.RenderPriority.Last.Value)
	end)
	for _, c in cs do c:Disconnect() end
	unbind("first", "last")
	return s
end)
T("around the signals, bound first", function()
	local cs = {}
	local s = frames(2, function()
		bind("first", Enum.RenderPriority.First.Value)
		bind("last", Enum.RenderPriority.Last.Value)
		for _, n in { "RenderStepped", "PreRender" } do
			table.insert(cs, (RS :: any)[n]:Connect(function() note(n) end))
		end
	end)
	for _, c in cs do c:Disconnect() end
	unbind("first", "last")
	return s
end)
T("threads in a frame", function()
	local s = frames(1, function()
		bind("a", 100, function()
			note("a")
			unbind("a")
			task.spawn(note, "spawn")
			task.defer(note, "defer")
			task.delay(0, note, "delay")
			note("end")
		end)
		bind("b", 200)
	end)
	unbind("b")
	return s
end)
T("a property changed in one", function()
	local p = Instance.new("Part")
	local c = p:GetPropertyChangedSignal("Transparency"):Connect(function() note("changed") end)
	local s = frames(1, function()
		bind("a", 100, function() unbind("a") p.Transparency = 0.5 note("a") end)
		bind("b", 200)
	end)
	unbind("b") c:Disconnect()
	return s
end)
T("priorities of the enum", function()
	local list = {}
	for _, e in Enum.RenderPriority:GetEnumItems() do table.insert(list, e.Name .. " " .. e.Value) end
	return table.concat(list, ", ")
end)
for name, args in {
	["1 no function"] = { "a", 100 },
	["2 a string for the priority"] = { "a", "100", print },
	["3 a word for the priority"] = { "a", "x", print },
	["4 an enum for the priority"] = { "a", Enum.RenderPriority.Camera, print },
	["5 a fraction"] = { "a", 100.7, print },
	["6 a number for the name"] = { 5, 100, print },
	["7 nil for the name"] = { nil, 100, print },
	["8 a table for the function"] = { "a", 100, {} },
	["9 an empty name"] = { "", 100, function() end },
	["10 infinity"] = { "a", math.huge, function() end },
	["11 not a number"] = { "a", 0 / 0, function() end },
} do
	T("bind with " .. name, function()
		local ok, err = pcall(RS.BindToRenderStep, RS, args[1], args[2], args[3])
		unbind("a", "", "5")
		return ok, (tostring(err):gsub("^[%w%.]*:%d+: ", ""))
	end)
end
T("a fraction's place", function()
	local s = frames(1, function()
		bind("b", 100.7) bind("a", 100.2) bind("c", 101)
	end)
	unbind("a", "b", "c")
	return s
end)
for _, n in { "IsClient", "IsServer", "IsStudio", "IsRunning", "IsRunMode", "IsEdit" } do
	T(n, function() return (RS :: any)[n](RS) end)
end
for _, n in { "Run", "Pause", "Stop", "Reset", "SetRobloxGuiFocused" } do
	T(n, function() return (RS :: any)[n](RS) end)
end
T("Stepped's arguments", function()
	local t, dt = RS.Stepped:Wait()
	local h = table.pack(RS.Heartbeat:Wait())
	local r = table.pack(RS.RenderStepped:Wait())
	local a = table.pack(RS.PreSimulation:Wait())
	local b = table.pack(RS.PostSimulation:Wait())
	local c = table.pack(RS.PreAnimation:Wait())
	local d = table.pack(RS.PreRender:Wait())
	return type(t), type(dt), h.n, r.n, a.n, b.n, c.n, d.n
end)
