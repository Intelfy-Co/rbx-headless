-- How the log shows tables, errors that are no text and stacks, and when it hears of them.
local rows
local function say(...) local a = { ... } for i = 1, select("#", ...) do a[i] = tostring(a[i]) end table.insert(rows, table.concat(a, " ")) end
local function err(f, ...) local r = table.pack(pcall(f, ...)) for i = 1, r.n do r[i] = tostring(r[i]):gsub("^[%w%.]*:%d+: ", "S: ") end return table.concat(r, " ") end
local function C(name, fn, wait_)
	rows = {}
	local mine = rows
	local done = false
	task.spawn(function()
		local ok, e = pcall(fn)
		if not ok then table.insert(mine, "error " .. tostring(e):gsub("^[%w%.]*:%d+: ", "S: ")) end
		done = true
	end)
	local t = time()
	while not done and time() - t < 12 do task.wait() end
	if not done then table.insert(mine, "NEVER") end
	task.wait(wait_ or 0.1)
	P(name, (table.concat(mine, " / "):gsub("\n", "~")))
end
local Log, Mods = game:GetService("LogService"), game.ReplicatedFirst.Mods
local CAS = game:GetService("ContextActionService")
local function hear(fn) local c = Log.MessageOut:Connect(function(m, t) if not m:find("^@") and not m:find("^Stack ") and not m:find("^Script '") then say("[" .. t.Name .. "]", (m:gsub(":%d+", ":N"):gsub("0x%x+", "0x"))) end end) fn() task.wait(0.1) c:Disconnect() end

local function shown(list) hear(function() for _, v in list do print(v) end task.wait(0.1) end) end
C("arrays", function() shown({ { 1, 2, 3 }, { "a", "b" }, { true, false }, { 1.5, -0, 1e20, 0/0, 1/0 }, { { 1 }, { 2, { 3 } } }, { {} }, { nil, 2 } :: any, { 1, nil, 3 } :: any, table.create(5, 0), { [2] = "x" }, { [0] = 0, 1 }, { [1.5] = 1 }, { [-1] = 1 } }) end)
C("dictionaries", function() shown({ { a = 1, b = 2, c = 3 }, { z = 1, a = 2, m = 3 }, { x = { y = { z = { w = { v = 1 } } } } }, { ["a b"] = 1, ["1"] = 2, [""] = 3 }, { 1, 2, a = 3 }, { [true] = 1 }, { a = "text" }, { a = 'q"uote' }, { a = "new\nline" }, { b = "back\\slash" }, { b = "tab\t" }, { ["end"] = 1 } }) end)
C("values in tables", function() local f = Instance.new("Folder") f.Name = "F" shown({ { Vector3.one }, { CFrame.new() }, { Color3.new() }, { Enum.Material.Wood }, { print }, { function() end }, { buffer.create(1) }, { UDim2.new() }, { Vector2.new(1, 2) }, { TweenInfo.new() }, { NumberRange.new(1) }, { BrickColor.new("Red") }, { workspace.Changed }, { Enum.Material }, { Enum }, { os }, { [Vector3.one] = 1 } }) end)
C("other tables", function() local c = { 1 } :: any c[2] = c local d = { 1 } shown({ c, { d, d }, setmetatable({ 1 }, {}), setmetatable({ 1 }, { __tostring = function() return "mine" end }), { setmetatable({}, { __tostring = function() return "in" end }) }, table.freeze({ 1 }), setmetatable({}, { __metatable = "x" }), setmetatable({}, { __iter = function() return next, { 5 } end }), setmetatable({}, { __index = { a = 1 } }) }) end)
C("long tables", function() local a, b = {}, {} for i = 1, 30 do a[i] = i b["k" .. i] = i end hear(function() print(a) print(b) print({ string.rep("x", 60) }) print({ string.rep("x", 60), string.rep("y", 60) }) print({ { 1, 2 }, { a = 1 }, "s" }) print("a", {}, "b", { 1 }) warn({ 1 }) warn("a", { b = 1 }) task.wait(0.1) end) end)
C("errors that are no text", function() local SC = game:GetService("ScriptContext") local c = SC.Error:Connect(function(m, s, o) say("SC", typeof(m), (tostring(m):gsub(":%d+", ":N"):gsub("0x%x+", "0x")), (s:gsub("%d+", "N"):gsub("\n", "~")), o) end) hear(function() for _, v in { nil :: any, true, {}, { 1, a = 2 }, 5, Vector3.one, workspace, print, "s", "", setmetatable({}, { __tostring = function() return "mine" end }) } do end for i = 1, 10 do task.spawn(function() local list = { [2] = true, [3] = {}, [4] = { 1, a = 2 }, [5] = 5, [6] = Vector3.one, [7] = Enum.Material.Wood, [8] = print, [9] = "", [10] = setmetatable({}, { __tostring = function() return "mine" end }) } :: any error(list[i]) end) end local function named() error("in a function") end task.spawn(function() named() end) task.spawn(function() pcall(function() end) error("after a pcall", 0) end) task.wait(0.1) end) c:Disconnect() end)
C("stack lines", function() local function hear2(fn) local c = Log.MessageOut:Connect(function(m, t) if not m:find("^@") then say("[" .. t.Name .. "]", (m:gsub("%d+", "N"))) end end) fn() task.wait(0.1) c:Disconnect() end hear2(function() local function one() error("x") end local function two() one() end task.spawn(two) local t = {} function t.three() two() end function t:four() t.three() end task.spawn(function() t:four() end) task.spawn(string.rep :: any) local b = Instance.new("BindableEvent") b.Event:Connect(two) b:Fire() local bf = Instance.new("BindableFunction") bf.OnInvoke = two task.spawn(function() bf:Invoke() end) local p = Instance.new("Part") task.spawn(function() (p :: any).Foo = 1 end) task.spawn(function() Instance.new("Nope") end) task.spawn(function() coroutine.wrap(function() one() end)() end) task.wait(0.1) end) end)
C("traces", function() local function one() return debug.traceback() end local function two() return one() .. "" end say((two():gsub("\n", "~"))) say((debug.traceback("m", 2):gsub("\n", "~"))) say((debug.traceback("m", 1):gsub("\n", "~"))) local co = coroutine.create(function() local function deep() coroutine.yield() end deep() end) coroutine.resume(co) say((debug.traceback(co):gsub("\n", "~"))) say((debug.traceback(co, "m"):gsub("\n", "~"))) say(select(2, xpcall(function() local x = nil :: any x.y() end, function(e) return (debug.traceback(e):gsub("\n", "~")) end))) task.spawn(function() say((debug.traceback():gsub("\n", "~"))) end) end)
C("function errors", function() hear(function() local f = Instance.new("BindableFunction") f.OnInvoke = function(x) if x == 1 then error("text") elseif x == 2 then error("none", 0) elseif x == 3 then error({ 1 }) elseif x == 4 then error() elseif x == 5 then error(5) elseif x == 6 then task.wait() error("later") end return x end for i = 1, 7 do say(i, err(f.Invoke, f, i)) end end) end)
C("numbers in tables", function() shown({ { 100000, 1000000, 123456789, 1e10, 1e15, 1e16, 1e17, 1e21 }, { 0.1, 0.0001, 1e-5, 0.1 + 0.2, 1 / 3, 1234.5678, 100000.5, -2.5e-8 }, { [100000] = 1, [1e10] = 1 }, { 2^53, 2^31, -1e6, 1e100 } }) end)
C("when the log hears", function() local n = 0 local c = Log.MessageOut:Connect(function(m) if m:find("^zz") then n += 1 say("heard", m) if m == "zz1" then print("zz in") end end end) print("zz1") say(n) task.spawn(function() error("zz2", 0) end) say(n) warn("zz3") say(n) task.defer(function() say("deferred", n) end) task.spawn(function() task.wait() say("a frame", n) end) task.wait(0.1) say(n) local h = Log:GetLogHistory() print("zz4") say(#Log:GetLogHistory() - #h) c:Disconnect() end)
C("many lines at once", function() local n = 0 local c = Log.MessageOut:Connect(function(m) if m == "yy" then n += 1 end end) for _ = 1, 20 do print("yy") end say(n) task.wait() say(n) task.wait(0.1) say(n) c:Disconnect() end)
C("inlined", function() local function one(l) error("lvl", l) end local function two(l) one(l) end for l = 1, 3 do say((err(two, l))) say(select(2, pcall(function() two(l) end)):gsub("^.-:(%d+):", "%1")) end local function here() return debug.info(1, "n"), debug.info(2, "n") end local function above() return here() end say(above()) local function me() return (debug.info(1, "l")) end say(me() == debug.info(1, "l")) end)
