-- The client's side of remotes.luau: what it does for each case, and what it saw.
local RS, RunService = game:GetService("ReplicatedStorage"), game:GetService("RunService")
local ask = RS:WaitForChild("Ask")
local log, links, made = {}, {}, {}
local quiet = false
local function say(x) if not quiet then table.insert(log, x) end end
local function on(signal, f) local c = signal:Connect(f) table.insert(links, c) return c end
local show
function show(v, seen)
	seen = seen or {}
	local t = typeof(v)
	if t == "table" then
		if seen[v] then return "again" end
		seen[v] = true
		local keys = {}
		for k in v do table.insert(keys, k) end
		table.sort(keys, function(a, b) return type(a) .. tostring(a) < type(b) .. tostring(b) end)
		for i, k in keys do keys[i] = (if type(k) == "string" then k elseif type(k) == "number" then `[{k}]` else `<{typeof(k)}>`) .. "=" .. show(v[k], seen) end
		return (if getmetatable(v) then "meta" else "") .. "{" .. table.concat(keys, ",") .. "}"
	elseif t == "string" then return '"' .. v:gsub("[^ -~]", function(c) return "\\" .. c:byte() end) .. '"'
	elseif t == "Instance" then return v.ClassName .. ":" .. v.Name .. (if v.Parent then "" else "(loose)")
	elseif t == "function" or t == "thread" or t == "userdata" then return t
	elseif t == "buffer" then return "buffer" .. buffer.tostring(v)
	elseif t == "number" then return string.format("%.17g", v) end
	return t .. "(" .. tostring(v) .. ")"
end
local function list(...) local a = table.pack(...) for i = 1, a.n do a[i] = show(a[i]) end return a.n .. ":" .. table.concat(a, " ") end
local function names(o) local t = {} for _, c in o:GetChildren() do table.insert(t, c.Name) end return table.concat(t, ",") end
local C = {}
-- Listens to a remote and tells what comes.
function C.hear(box) on(box.E.OnClientEvent, function(...) say("E " .. list(...)) end) on(box.E2.OnClientEvent, function(...) say("E2 " .. list(...)) end) on(box.U.OnClientEvent, function(...) say("U " .. list(...)) end) end
function C.none() end
function C.value(box) local v = box.V on(box.E.OnClientEvent, function(o) say(`E {v.Value} {v:GetAttribute("A")} {v.Name} {names(v)} {show(o)}`) end) on(v.Changed, function(x) say("=" .. tostring(x)) end) on(v.AttributeChanged, function(k) say("@" .. k .. tostring(v:GetAttribute(k))) end) on(v.ChildAdded, function(c) say("+" .. c.Name .. "[" .. names(c) .. "]") end) on(v.ChildRemoved, function(c) say("-" .. c.Name) end) on(v:GetPropertyChangedSignal("Name"), function() say("Name=" .. v.Name) end) on(v.AncestryChanged, function(o, to) say(o.Name .. ">" .. tostring(to and to.Name)) end) on(v.Destroying, function() say("destroying") end) end
function C.tree(box) on(box.DescendantAdded, function(o) say("+" .. o.Name .. " in " .. o.Parent.Name .. "[" .. names(o) .. "]") end) on(box.DescendantRemoving, function(o) say("-" .. o.Name) end) on(box.E.OnClientEvent, function(...) say("E " .. list(...)) end) end
C["listen late"] = function(box) task.wait(0.2) C.hear(box) end
C["two listeners late"] = function(box) task.wait(0.2) on(box.E.OnClientEvent, function(...) say("a " .. list(...)) end) on(box.E.OnClientEvent, function(...) say("b " .. list(...)) end) end
C["once late"] = function(box) task.wait(0.2) box.E.OnClientEvent:Once(function(...) say("once " .. list(...)) end) task.wait(0.1) C.hear(box) end
C["once late and another"] = function(box) task.wait(0.2) box.E.OnClientEvent:Once(function(...) say("once " .. list(...)) end) C.hear(box) end
C["another and once late"] = function(box) task.wait(0.2) C.hear(box) box.E.OnClientEvent:Once(function(...) say("once " .. list(...)) end) end
C["two late"] = function(box) task.wait(0.2) box.E.OnClientEvent:Connect(function(...) say("a " .. list(...)) end) C.hear(box) end
C["wait late and another"] = function(box) task.wait(0.2) task.spawn(function() say("got " .. list(box.E.OnClientEvent:Wait())) end) C.hear(box) end
C["stopped late and another"] = function(box) task.wait(0.2) local c = box.E.OnClientEvent:Connect(function(...) say("a " .. list(...)) end) c:Disconnect() C.hear(box) end
C["late moment"] = function(box) task.wait(0.2) task.defer(say, "deferred before") local c = box.E.OnClientEvent:Connect(function(...) say("a " .. list(...)) end) say("connected") task.defer(say, "deferred") task.wait() say("waited") end
C["late moment of Once"] = function(box) task.wait(0.2) box.E.OnClientEvent:Once(function(...) say("a " .. list(...)) end) say("connected") task.defer(say, "deferred") end
C["stop inside late"] = function(box) task.wait(0.2) local c c = box.E.OnClientEvent:Connect(function(...) say("a " .. list(...)) if c then c:Disconnect() end end) C.hear(box) end
C["late yielding"] = function(box) task.wait(0.2) box.E.OnClientEvent:Connect(function(n) say("in " .. n) task.wait() say("out " .. n) end) say("connected") end
C["wait late"] = function(box) task.wait(0.2) say("got " .. list(box.E.OnClientEvent:Wait())) say("got " .. list(box.E.OnClientEvent:Wait())) end
C["listen then stop"] = function(box) local c = box.E.OnClientEvent:Connect(function(...) say("a " .. list(...)) end) task.wait(0.15) c:Disconnect() task.wait(0.15) C.hear(box) end
C["stop inside"] = function(box) local c c = box.E.OnClientEvent:Connect(function(...) say("a " .. list(...)) c:Disconnect() end) task.wait(0.3) C.hear(box) end
C["yielding listener"] = function(box) on(box.E.OnClientEvent, function(n) say("in " .. n) task.wait(0.1) say("out " .. n) end) end
C["error in listener"] = function(box) on(box.E.OnClientEvent, function(n) say("a") error("x") end) on(box.E.OnClientEvent, function(n) say("b") end) end
C["send all"] = function(box) box.E:FireServer(1) box.E2:FireServer(2) box.U:FireServer(3) box.E:FireServer() box.E:FireServer(nil, nil) box.E:FireServer(nil, 5, nil) end
C["send early"] = C["send all"]
C["send values"] = function(box, vals) box.E:FireServer(function() end, { 1, nil, 3 }, workspace.CurrentCamera, Vector3.new(1, 2, 3), buffer.fromstring("ab")) end
C["send local instances"] = function(box) local f = Instance.new("Folder") f.Name = "Mine" f.Parent = box box.E:FireServer(f, { f, k = f }, box.V, { box.V }) f:Destroy() end
C["edits stay here"] = function(box) box.V.Value = 5 box.V.Name = "X" local f = Instance.new("Folder") f.Name = "Mine" f.Parent = box.X end
C["local then server"] = function(box) local v = box.V v.Value = 5 C.value(box) end
C["destroyed here"] = function(box) C.tree(box) box.V:Destroy() end
C["moved here"] = function(box) C.tree(box) box.V.Parent = box.D end
C["child of mine"] = function(box) local f = Instance.new("Folder") f.Name = "Mine" f.Parent = box.V on(f.AncestryChanged, function(o, to) say(o.Name .. ">" .. tostring(to and to.Name)) end) on(f.Destroying, function() say("mine destroying") end) C.tree(box) end
C["same name"] = function(box) local f = Instance.new("Folder") f.Name = "N" f.Parent = box C.tree(box) end
C["wait late then listen"] = function(box) task.wait(0.2) say("got " .. list(box.E.OnClientEvent:Wait())) task.wait(0.1) C.hear(box) end
-- Copies of what the server destroys.
C["destroyed tree"] = function(box)
	local a = box:WaitForChild("A") local b = a:WaitForChild("B")
	for _, o in { a, b } do on(o.Destroying, function() say(o.Name .. " destroying") end) on(o.AncestryChanged, function(c, to) say(o.Name .. ":" .. c.Name .. ">" .. tostring(to and to.Name)) end) on(o.ChildRemoved, function(c) say(o.Name .. "-" .. c.Name) end) end
	task.wait(0.4)
	say(tostring(a.Parent) .. tostring(b.Parent) .. names(a) .. tostring((pcall(function() a.Parent = box end))) .. tostring((pcall(function() b.Parent = box end))))
	a.Name = "Z" say("renamed")
end
C["taken out tree"] = C["destroyed tree"]
-- Whether what comes back is the copy that left.
C["back"] = function(box)
	local v = box.V v:SetAttribute("Mine", 1) v:SetAttribute("Set", 1) local mine = Instance.new("Folder") mine.Name = "Mine" mine.Parent = v
	on(v.AncestryChanged, function(_, to) say("V>" .. tostring(to and to.Name)) end) on(v.Changed, function(x) say("V=" .. tostring(x)) end) on(v.Destroying, function() say("V destroying") end)
	on(box.DescendantAdded, function(o) say(`+{o.Name} {o == v} {o.Parent.Name} {tostring((o :: any).ClassName == "IntValue" and (o :: any).Value)} [{names(o)}] {tostring(o:GetAttribute("Mine"))} {tostring(o:GetAttribute("Set"))}`) end)
	on(box.DescendantRemoving, function(o) say("-" .. o.Name) end)
	on(box.E.OnClientEvent, function(o) say("E " .. tostring(o == v) .. tostring(o and o.Value)) end)
end
-- A character after another took its place.
C["old character"] = function() local c = game.Players.LocalPlayer.Character on(c.Destroying, function() say("destroying") end) on(c.AncestryChanged, function(o, to) if o == c then say(">" .. tostring(to and to.Name)) end end) on(c.HumanoidRootPart.Destroying, function() say("root destroying") end) end
-- References and properties of what arrives.
function C.refs(box)
	local r = box:FindFirstChild("R")
	if r then on(r.Changed, function(x) say("R=" .. tostring(x)) end) end
	on(box.DescendantAdded, function(o)
		local t = { "+" .. o.Name }
		for _, k in { "Value", "PrimaryPart", "Part0", "Part1", "Transparency" } do pcall(function() table.insert(t, k .. ":" .. tostring((o :: any)[k])) end) end
		for k, v in o:GetAttributes() do table.insert(t, "@" .. k .. tostring(v)) end
		say(table.concat(t, " "))
		on(o.Changed, function(x) say(o.Name .. "." .. tostring(x)) end)
		on(o.AttributeChanged, function(k) say(o.Name .. "@" .. k) end)
	end)
	on(game:GetService("CollectionService"):GetInstanceAddedSignal("ProbeTag"), function(o) say("tagged " .. o.Name) end)
end
function C.order(box) C.tree(box) task.wait(0.2) say(names(box)) end
-- The player's character, as the client sees it change.
C["respawn"] = function()
	local me = game.Players.LocalPlayer
	local function who(c) return if c == nil then "nil" elseif c == me.Character then "mine" elseif c:IsA("Model") then "other" else c.Name end
	local function look(c) return `{who(c)} in {tostring(c.Parent)} root {c:FindFirstChild("HumanoidRootPart") ~= nil} humanoid {c:FindFirstChildOfClass("Humanoid") ~= nil} head {c:FindFirstChild("Head") ~= nil}` end
	on(me.CharacterRemoving, function(c) say("removing " .. look(c)) end)
	on(me.CharacterAdded, function(c) say("added " .. look(c)) end)
	on(me.CharacterAppearanceLoaded, function(c) say("looks " .. look(c)) end)
	on(me:GetPropertyChangedSignal("Character"), function() say("Character=" .. (if me.Character then look(me.Character) else "nil")) end)
	on(me.ChildAdded, function(c) say("p+" .. c.Name) end) on(me.ChildRemoved, function(c) say("p-" .. c.Name) end)
	on(workspace.ChildAdded, function(c) if c:IsA("Model") then say("ws+" .. look(c)) end end)
	on(workspace.ChildRemoved, function(c) if c:IsA("Model") then say("ws-" .. who(c)) end end)
	on(me.PlayerGui.ChildAdded, function(c) if c.Name == "G" then say("gui+" .. c.Name) end end)
	on(me.PlayerGui.ChildRemoved, function(c) if c.Name == "G" then say("gui-" .. c.Name) end end)
end
C["first spawn"] = C["respawn"]
C["character nil"] = C["respawn"]
C["killed"] = C["respawn"]
-- Frames a round trip takes.
C["round trip"] = function(box) local n, best = 0, 99 on(RunService.Heartbeat, function() n += 1 end) for _ = 1, 20 do local from = n box.F:InvokeServer() best = math.min(best, n - from) task.wait() end say(best <= 3 and "up to 3" or "more") end
local function answer(fn) return function(box) box.F.OnClientInvoke = fn end end
C["invoke values"] = answer(function(...) say(list(...)) return ... end)
C["invoke error"] = answer(function() error("oops") end)
C["invoke error 0"] = answer(function() error("oops", 0) end)
C["invoke error table"] = answer(function() error({ code = 5 }) end)
C["invoke error nil"] = answer(function() error() end)
C["invoke yields"] = answer(function(n) say("in " .. n) task.wait(0.1 * (3 - n)) say("out " .. n) return n end)
C["invoke late"] = function(box) task.wait(0.2) box.F.OnClientInvoke = function(...) say("late " .. list(...)) return "late" end end
C["invoke replaced"] = function(box) box.F.OnClientInvoke = function() task.wait(0.1) return "first" end task.wait(0.05) box.F.OnClientInvoke = function() return "second" end end
C["invoke taken away"] = function(box) box.F.OnClientInvoke = function() return "first" end box.F.OnClientInvoke = nil task.wait(0.3) box.F.OnClientInvoke = function() return "second" end end
C["invoke odd results"] = answer(function() return function() end, { [Vector3.zero] = 1, a = function() end }, Instance.new("Folder"), workspace.CurrentCamera, nil, nil end)
local function call(...) return function(box) say(list(pcall(box.F.InvokeServer, box.F, "x"))) end end
for _, n in { "ask values", "ask error", "ask error table", "ask yields", "ask late", "ask none" } do C[n] = call() end
C["ask twice"] = function(box) for i = 1, 3 do task.spawn(function() say(i .. " " .. list(pcall(box.F.InvokeServer, box.F, i))) end) end say("sent") end
C["ask then send"] = function(box) task.spawn(function() say(list(box.F:InvokeServer("x"))) end) box.E:FireServer("e") box.V.Value = 5 end
C["send often"] = function(box) for _ = 1, 30 do box.E:FireServer() task.wait() end end
-- What a frame has done by the time something arrives.
C["phase of a remote"] = function(box)
	local last, n = "?", 0
	for _, k in { "PreRender", "PreAnimation", "PreSimulation", "PostSimulation", "Heartbeat" } do on(RunService[k], function() last = k end) end
	local seen = {}
	on(box.E.OnClientEvent, function() if not seen["E" .. last] then seen["E" .. last] = true say("E after " .. last) end end)
	on(box.V.Changed, function() if not seen["V" .. last] then seen["V" .. last] = true say("V after " .. last) end end)
	on(box.V.ChildAdded, function() if not seen["C" .. last] then seen["C" .. last] = true say("C after " .. last) end end)
end
-- Bindings of the render step.
local function bind(name, priority, f) RunService:BindToRenderStep(name, priority, f or function() say(name) end) table.insert(made, name) end
local function frame(n) for _ = 1, n or 1 do RunService.Heartbeat:Wait() say("|") end end
C["bind order"] = function() RunService.Heartbeat:Wait() on(RunService.RenderStepped, function() say("RenderStepped") end) on(RunService.PreRender, function() say("PreRender") end) bind("a", 200) bind("b", 100) bind("c", 200) bind("d", 0) bind("e", 2000) bind("f", 200) on(RunService.PreAnimation, function() say("PreAnimation") end) frame(2) end
C["bind same name"] = function() RunService.Heartbeat:Wait() bind("a", 200) bind("a", 100, function() say("a2") end) bind("b", 150) frame() RunService:UnbindFromRenderStep("a") frame() say(list(pcall(RunService.UnbindFromRenderStep, RunService, "a"))) frame() end
C["bind inside"] = function() RunService.Heartbeat:Wait() local once bind("a", 200, function() say("a") if not once then once = true bind("before", 100) bind("same", 200) bind("after", 300) end end) frame(2) end
C["unbind inside"] = function() RunService.Heartbeat:Wait() bind("a", 200, function() say("a") RunService:UnbindFromRenderStep("a") pcall(RunService.UnbindFromRenderStep, RunService, "b") end) bind("b", 300) bind("c", 400) frame(2) end
C["bind error"] = function() RunService.Heartbeat:Wait() bind("a", 200, function() say("a") error("x") end) bind("b", 300) frame(2) end
C["bind yields"] = function() RunService.Heartbeat:Wait() local n = 0 bind("a", 200, function() n += 1 local m = n if m > 2 then return end say("in" .. m) task.wait() say("out" .. m) end) bind("b", 300) frame(2) end
C["bind odd"] = function() for _, a in { { "a" }, { "a", 1 }, { 5, 1, print }, { "a", "1", print }, { "a", "x", print }, { "a", 1.7, print }, { "a", 1, 5 }, { nil, 1, print }, { "", -5, print }, { "z", 1e10, print } } do say(list(pcall(RunService.BindToRenderStep, RunService, unpack(a, 1, 3)))) end for _, n in { "a", "5", "", "z" } do pcall(RunService.UnbindFromRenderStep, RunService, n) end say(list(pcall(RunService.UnbindFromRenderStep, RunService))) end
C["frame order"] = function() RunService.Heartbeat:Wait() for _, k in { "PreRender", "PreAnimation", "PreSimulation", "PostSimulation", "Heartbeat", "RenderStepped", "Stepped" } do on(RunService[k], function() say(k) end) end bind("bound", 200) task.delay(0, function() say("delay") end) task.spawn(function() task.wait() say("task.wait") end) spawn(function() say("spawn") end) task.defer(function() say("defer") end) RunService.Heartbeat:Wait() RunService.Heartbeat:Wait() say("|") end
function ask.OnClientInvoke(what, box, ...)
	if what == "log" then
		for _, c in links do c:Disconnect() end
		for _, n in made do pcall(RunService.UnbindFromRenderStep, RunService, n) end
		local answer = table.concat(log, "; ")
		log, links, made, quiet = {}, {}, {}, false
		return answer
	end
	task.spawn(function(...)
		C[what](box, ...)
		quiet = quiet or what:find("bind") ~= nil or what == "frame order"
	end, ...)
	return true
end
