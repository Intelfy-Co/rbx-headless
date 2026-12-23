-- Messages and changes between the server and a client, whose part is remotes.client.luau.
local RS, RunService = game:GetService("ReplicatedStorage"), game:GetService("RunService")
local p = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait()
game.Players.CharacterAutoLoads = false
local ask = Instance.new("RemoteFunction") ask.Name = "Ask" ask.Parent = RS
ask:InvokeClient(p, "log")
local log, links = {}, {}
local function say(x) table.insert(log, x) end
local function on(signal, f) table.insert(links, signal:Connect(f)) end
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
	elseif t == "Instance" then return v.ClassName .. ":" .. (if v == p then "ME" else v.Name) .. (if v.Parent or v == game then "" else "(loose)")
	elseif t == "function" or t == "thread" or t == "userdata" then return t
	elseif t == "buffer" then return "buffer" .. buffer.tostring(v)
	elseif t == "number" then return string.format("%.17g", v) end
	return t .. "(" .. tostring(v) .. ")"
end
local function list(...) local a = table.pack(...) for i = 1, a.n do a[i] = show(a[i]) end return a.n .. ":" .. table.concat(a, " ") end
local function make(class, name, parent) local o = Instance.new(class) o.Name = name o.Parent = parent return o end
-- `client` names what the client does before the server's part, or nil for the case's name.
local function S(name, client, fn, seconds, early)
	T(name, function()
		log = {}
		local box = Instance.new("Folder") box.Name = "Box"
		make("RemoteEvent", "E", box) make("RemoteEvent", "E2", box) make("UnreliableRemoteEvent", "U", box) make("RemoteFunction", "F", box) make("IntValue", "V", box) make("Folder", "D", box)
		if type(early) == "function" then early(box) end
		box.Parent = RS
		task.wait(0.15)
		if early == true then fn(box) end
		ask:InvokeClient(p, client or name, box)
		if early ~= true and fn then
			local ok, e = pcall(fn, box)
			if not ok then say("E:" .. tostring(e)) end
		end
		task.wait(seconds or 0.25)
		for _, l in links do l:Disconnect() end links = {}
		local theirs = ask:InvokeClient(p, "log")
		box:Destroy()
		return ((table.concat(log, "; ") .. " # " .. theirs):gsub(p.Name, "ME"))
	end)
end
-- Order of messages and changes.
S("order of remotes", "hear", function(b) b.E:FireClient(p, 1) b.E2:FireClient(p, 2) b.E:FireClient(p, 3) b.E2:FireAllClients(4) b.E:FireAllClients(5) end)
S("order with unreliable", "hear", function(b) b.U:FireClient(p, 1) b.E:FireClient(p, 2) b.U:FireAllClients(3) b.E:FireClient(p, 4) end)
S("set then fire", "value", function(b) local v = b.V v.Value = 1 v:SetAttribute("A", 2) make("Folder", "K", v) v.Name = "W" b.E:FireClient(p) end)
S("fire then set", "value", function(b) local v = b.V b.E:FireClient(p) v.Value = 1 v:SetAttribute("A", 2) make("Folder", "K", v) v.Name = "W" end)
S("set fire set fire", "value", function(b) local v = b.V v.Value = 1 b.E:FireClient(p) v.Value = 2 b.E:FireClient(p) v.Value = 3 end)
S("set thrice", "value", function(b) local v = b.V v.Value = 1 v.Value = 2 v.Value = 3 end)
S("set and back", "value", function(b) local v = b.V v.Value = 1 v.Value = 0 v:SetAttribute("A", 1) v:SetAttribute("A", nil) v.Name = "W" v.Name = "V" end)
S("set over frames", "value", function(b) for i = 1, 4 do b.V.Value = i task.wait(0.1) end end)
S("order of properties", "value", function(b) local v = b.V v:SetAttribute("Z", 1) v.Name = "W" v.Value = 1 v:SetAttribute("A", 1) end)
S("order of properties rewritten", "value", function(b) local v = b.V v.Value = 1 v:SetAttribute("A", 1) v.Name = "W" v.Value = 2 end)
S("tag and attribute", "value", function(b) local v = b.V v:AddTag("T") v:SetAttribute("A", 1) v:RemoveTag("T") end)
S("new sent", "value", function(b) local f = make("Folder", "K", b.V) b.E:FireClient(p, f) end)
S("sent then parented", "value", function(b) local f = make("Folder", "K") b.E:FireClient(p, f) f.Parent = b.V end)
S("loose sent", "value", function(b) b.E:FireClient(p, make("Folder", "K")) end)
S("sent then destroyed", "value", function(b) local f = make("Folder", "K", b.V) task.wait(0.1) b.E:FireClient(p, f) f:Destroy() end)
S("destroyed then sent", "value", function(b) local f = make("Folder", "K", b.V) task.wait(0.1) f:Destroy() b.E:FireClient(p, f) end)
S("hidden sent", "value", function(b) b.E:FireClient(p, make("Folder", "K", game.ServerStorage)) game.ServerStorage.K:Destroy() end)
S("services sent", "hear", function(b) b.E:FireClient(p, game, workspace, game.ServerStorage, game.ServerScriptService, p, script, RS) end)
S("fire then destroy the remote", "hear", function(b) b.E:FireClient(p, 1) b.E:Destroy() end)
S("destroy the remote then fire", "hear", function(b) b.E.Parent = nil b.E2:FireClient(p, 2) end)
S("fire loose", "hear", function(b) local e = Instance.new("RemoteEvent") e:FireClient(p, 1) e:FireAllClients(1) local f = make("RemoteEvent", "H", game.ServerStorage) f:FireClient(p, 1) f:Destroy() end)
S("rename then fire", "hear", function(b) b.E.Name = "Q" b.Q:FireClient(p, 1) end)
S("move then fire", "hear", function(b) b.E.Parent = b.D b.D.E:FireClient(p, 1) end)
-- Trees.
S("child by child", "tree", function(b) local f = make("Folder", "A", b) make("Folder", "B", f) make("Folder", "C", f) make("Folder", "G", b) end)
S("built then parented", "tree", function(b) local f = make("Folder", "A") local g = make("Folder", "B", f) make("Folder", "C", g) make("Folder", "H", f) f.Parent = b end)
S("made and destroyed", "tree", function(b) make("Folder", "A", b):Destroy() end)
S("made, moved and fired", "tree", function(b) local f = make("Folder", "A", b) b.E:FireClient(p, 1) f.Parent = b.D b.E:FireClient(p, 2) end)
S("moved", "tree", function(b) b.V.Parent = b.D b.E:FireClient(p) end)
S("moved and back", "tree", function(b) local v = b.V v.Parent = b.D v.Parent = b end)
S("hidden and back", "tree", function(b) local v = b.V v.Parent = nil v.Parent = b end)
S("hidden and back later", "tree", function(b) local v = b.V v.Parent = game.ServerStorage task.wait(0.1) v.Parent = b end)
S("swapped", "tree", function(b) b.V.Parent = b.D b.D.V.Name = "W" make("Folder", "V", b) end)
S("destroy with children", "tree", function(b) local f = make("Folder", "A", b) make("Folder", "B", f) make("Folder", "C", f) task.wait(0.1) f:Destroy() end)
S("child then parent goes", "tree", function(b) local f = make("Folder", "A", b) local c = make("Folder", "B", f) task.wait(0.1) c.Parent = b f:Destroy() end)
S("clear", "tree", function(b) make("Folder", "A", b) task.wait(0.1) b.E.Parent = nil b.D:Destroy() b.V:Destroy() end)
S("destroyed there", "value", function(b) local v = b.V v.Value = 2 v:Destroy() end)
S("taken out there", "value", function(b) local v = b.V v.Value = 2 v.Parent = nil end)
S("renamed parented", "tree", function(b) local f = make("Folder", "A", b) f.Name = "B" f.Parent = b.D f.Name = "C" end)
S("destroyed long ago then sent", "value", function(b) local f = make("Folder", "K", b.V) task.wait(0.1) f:Destroy() task.wait(0.4) b.E:FireClient(p, f) end)
S("taken out long ago then sent", "value", function(b) local f = make("Folder", "K", b.V) task.wait(0.1) f.Parent = nil task.wait(0.4) b.E:FireClient(p, f) end)
S("taken out, sent and back", "value", function(b) local f = make("Folder", "K", b.V) task.wait(0.1) f.Parent = nil task.wait(0.2) f.Parent = b.V b.E:FireClient(p, f) end)
for _, how in { "destroyed tree", "taken out tree" } do S(how, nil, function(b) task.wait(0.2) if how == "destroyed tree" then b.A:Destroy() else b.A.Parent = nil end end, 0.4, function(b) make("Folder", "C", make("Folder", "B", make("Folder", "A", b))) end) end
-- The same instance leaving and coming back.
S("back at once", "back", function(b) local v = b.V v.Parent = nil v.Parent = b end)
S("back later", "back", function(b) local v = b.V v.Parent = nil task.wait(0.1) v.Parent = b end)
S("back changed", "back", function(b) local v = b.V v.Parent = nil task.wait(0.1) v.Value = 7 v:SetAttribute("Set", 2) make("Folder", "K", v) b.E:FireClient(p, v) task.wait(0.1) v.Value = 8 v.Parent = b end)
S("back changed at once", "back", function(b) local v = b.V v.Parent = nil v.Value = 7 make("Folder", "K", v) v.Parent = b end)
S("back in another", "back", function(b) local v = b.V local f = make("Folder", "A") v.Parent = f f.Parent = b end)
S("back in another later", "back", function(b) local v = b.V local f = make("Folder", "A") v.Parent = f task.wait(0.1) f.Parent = b end)
S("back without a child", "back", function(b) local v = b.V local k = make("Folder", "K", v) task.wait(0.1) v.Parent = nil task.wait(0.1) k.Parent = nil v.Parent = b end)
S("destroyed once out", "back", function(b) local v = b.V v.Parent = nil task.wait(0.1) v:Destroy() end)
S("changed once out", "back", function(b) local v = b.V v.Parent = nil task.wait(0.1) v.Value = 9 end)
S("new then set", "refs", function(b) local v = make("IntValue", "N", b) v.Value = 5 v:SetAttribute("A", 1) end)
S("set then new", "refs", function(b) local v = make("IntValue", "N") v.Value = 5 v:SetAttribute("A", 1) v:AddTag("ProbeTag") v.Parent = b end)
S("new then tagged", "refs", function(b) local v = make("IntValue", "N", b) v:AddTag("ProbeTag") b.V:AddTag("ProbeTag") end)
S("reference to a loose one", "refs", function(b) local f = make("Folder", "K") b.R.Value = f task.wait(0.1) f.Parent = b end, nil, function(b) make("ObjectValue", "R", b) end)
S("reference before it comes", "refs", function(b) local f = make("Folder", "K") b.R.Value = f f.Parent = b end, nil, function(b) make("ObjectValue", "R", b) end)
S("reference after it comes", "refs", function(b) b.R.Value = make("Folder", "K", b) end, nil, function(b) make("ObjectValue", "R", b) end)
S("reference to one that goes", "refs", function(b) b.R.Value = b.V task.wait(0.1) b.V:Destroy() end, nil, function(b) make("ObjectValue", "R", b) end)
S("new model", "refs", function(b)
	local m = make("Model", "M") local a, c = make("Part", "A", m), make("Part", "B", m) local w = make("Weld", "W", a) w.Part0 = a m.PrimaryPart = c a.Transparency = 0.5
	m.Parent = b
end)
S("tags on the server", "none", function(b)
	local cs = game:GetService("CollectionService")
	for _, k in { "DescendantAdded", "DescendantRemoving", "ChildAdded", "ChildRemoved" } do on((b :: any)[k], function(o) say(k .. " " .. o.Name) end) end
	on(cs:GetInstanceAddedSignal("ProbeTag"), function(o) say("tagged " .. o.Name) end) on(cs:GetInstanceRemovedSignal("ProbeTag"), function(o) say("untagged " .. o.Name) end)
	local f = make("Folder", "N") local g = make("Folder", "K", f) f:AddTag("ProbeTag") g:AddTag("ProbeTag")
	on(f.AncestryChanged, function(o) say("anc " .. o.Name) end)
	f.Parent = b say("|") f.Parent = b.D say("|") f.Parent = nil say("|") f.Parent = b say("|") f:Destroy()
end)
S("known into new", "tree", function(b) local v, f = b.V, make("Folder", "A", b) v.Parent = f end)
S("known into new outside", "tree", function(b) local v, f = b.V, make("Folder", "A") v.Parent = f f.Parent = b end)
S("order of children", "order", function(b) make("Folder", "Z", b) make("Folder", "Y", b) b.V.Parent = nil b.D.Parent = b.E end)
S("first spawn", nil, function() p:LoadCharacter() end, 0.4)
S("respawn", nil, function() make("ScreenGui", "G", game.StarterGui) p:LoadCharacter() game.StarterGui.G:Destroy() end, 0.4)
S("old character", nil, function() p:LoadCharacter() end, 1.5)
S("killed", nil, function() local c = p.Character c.Humanoid.Health = 0 task.wait(0.2) c:Destroy() end, 0.4)
S("character nil", nil, function() p:LoadCharacter() task.wait(0.4) p.Character = nil end, 0.4)
-- Values. The client's list tells what came.
local function vals(name, ...) local a = table.pack(...) S("value: " .. name, "hear", function(b) b.E:FireClient(p, table.unpack(a, 1, a.n)) end, 0.1) end
vals("nils", nil, nil) vals("holes", 1, nil, 3, nil) vals("none") vals("booleans", true, false)
vals("numbers", 0, -0, 1.5, 1e300, 0.1, 2 ^ 53, 16777217, 1 / 3) vals("odd numbers", 0 / 0, 1 / 0, -1 / 0)
vals("strings", "", "a b", "é", string.char(0, 1, 255), ("x"):rep(20))
vals("functions", print, function() end, coroutine.create(print)) vals("proxy", newproxy(true))
vals("array", { 1, 2, 3 }) vals("array with a hole", { 1, nil, 3 }) vals("array from 2", { [2] = "a", [3] = "b" }) vals("mixed", { 1, 2, a = 3 }) vals("empty", {}) vals("nested", { a = { b = { 1 } } })
vals("number keys", { [1.5] = 1, [-1] = 2, [100] = 3 }) vals("boolean keys", { [true] = 1 }) vals("vector keys", { [Vector3.one] = 1 }) vals("instance keys", { [workspace] = 1 }) vals("enum keys", { [Enum.Material.Wood] = 1 })
vals("functions in it", { a = print, b = 1 }) vals("functions in an array", { 1, print, 3 }) vals("nan in it", { 0 / 0 })
vals("metatable", setmetatable({ a = 1 }, { __index = { b = 2 } })) vals("frozen", table.freeze({ 1 }))
do local shared = { 1 } vals("the same twice", shared, shared, { shared, shared }) end
do local loop = {} loop.me = loop vals("loop", loop) end
do local b = buffer.fromstring("hey") vals("buffers", b, b, { b }) end
vals("vectors", Vector3.new(0.1, 1e10, -5), Vector2.new(0.1, 2), Vector3int16.new(1, 2, 3), Vector2int16.new(4, 5))
vals("frames", CFrame.new(0.1, 2, 3), CFrame.Angles(0.1, 0.2, 0.3), CFrame.Angles(0, math.pi / 2, 0))
vals("colors", Color3.new(0.1, 0.2, 0.3), Color3.fromRGB(1, 2, 3), Color3.new(2, -1, 0), BrickColor.new("Bright red"))
vals("dims", UDim.new(0.1, 5), UDim2.new(0.1, 2, 0.3, 4), Rect.new(1, 2, 3, 4), NumberRange.new(1, 2))
vals("sequences", NumberSequence.new(0, 1), NumberSequence.new({ NumberSequenceKeypoint.new(0, 1, 0.5), NumberSequenceKeypoint.new(1, 0) }), ColorSequence.new(Color3.new(1, 0, 0)))
vals("keypoints", NumberSequenceKeypoint.new(0, 1, 0.5), ColorSequenceKeypoint.new(0, Color3.new(1, 0, 0)), PathWaypoint.new(Vector3.one, Enum.PathWaypointAction.Jump, "x"))
vals("spaces", Ray.new(Vector3.zero, Vector3.one), Region3.new(Vector3.zero, Vector3.one), Region3int16.new(Vector3int16.new(1, 2, 3), Vector3int16.new(4, 5, 6)), Faces.new(Enum.NormalId.Top), Axes.new(Enum.Axis.X))
vals("infos", PhysicalProperties.new(1, 0.5, 0.5), DateTime.fromUnixTimestamp(5), Font.new("rbxasset://fonts/families/Arial.json")) vals("tween info", TweenInfo.new(1)) vals("random", Random.new(1)) vals("ray params", RaycastParams.new()) vals("enums", Enum.Material.Wood, Enum.Material) vals("signals", workspace.Changed) vals("all enums", Enum)
-- Messages before anyone listens.
S("listen late", nil, function(b) for i = 1, 3 do b.E:FireClient(p, i) end b.E2:FireClient(p, 4) b.U:FireClient(p, 5) end, 0.4)
S("two listeners late", nil, function(b) for i = 1, 3 do b.E:FireClient(p, i) end end, 0.4)
for _, name in { "once late and another", "another and once late", "two late", "wait late and another", "stopped late and another", "late moment", "late moment of Once", "stop inside late", "late yielding" } do
	S(name, nil, function(b) for i = 1, 3 do b.E:FireClient(p, i) end task.wait(0.4) b.E:FireClient(p, 4) end, 0.6)
end
S("once late", nil, function(b) for i = 1, 3 do b.E:FireClient(p, i) end end, 0.6)
S("wait late", nil, function(b) for i = 1, 3 do b.E:FireClient(p, i) end end, 0.4)
S("listen then stop", nil, function(b) b.E:FireClient(p, 1) task.wait(0.2) b.E:FireClient(p, 2) end, 0.4)
S("wait late then listen", nil, function(b) for i = 1, 3 do b.E:FireClient(p, i) end end, 0.6)
S("stop inside", nil, function(b) for i = 1, 3 do b.E:FireClient(p, i) end end, 0.5)
S("yielding listener", nil, function(b) for i = 1, 3 do b.E:FireClient(p, i) end end, 0.4)
S("error in listener", nil, function(b) b.E:FireClient(p, 1) b.E:FireClient(p, 2) end)
-- From the client.
local function hear(b) on(b.E.OnServerEvent, function(...) say("E " .. list(...)) end) on(b.E2.OnServerEvent, function(...) say("E2 " .. list(...)) end) on(b.U.OnServerEvent, function(...) say("U " .. list(...)) end) end
S("send all", nil, hear, nil, true)
S("send early", nil, function(b) task.wait(0.15) hear(b) end)
S("send values", nil, hear, nil, true)
S("send local instances", nil, hear, nil, true)
S("edits stay here", nil, function(b) task.wait(0.1) say(b.V.Name .. b.V.Value .. #b.V:GetChildren()) end)
S("local then server", nil, function(b) b.V.Value = 5 task.wait(0.1) b.V.Value = 6 task.wait(0.1) b.V.Value = 5 end)
S("destroyed here", nil, function(b) task.wait(0.1) b.V.Value = 3 make("Folder", "K", b.V) task.wait(0.1) b.V.Parent = b.D end)
S("moved here", nil, function(b) local v = b.V task.wait(0.1) v.Value = 3 v.Name = "W" task.wait(0.1) v.Parent = workspace task.wait(0.1) v.Parent = b.D end)
S("child of mine", nil, function(b) task.wait(0.1) b.V:Destroy() end)
S("same name", nil, function(b) task.wait(0.1) local f = make("Folder", "N", b) b.E:FireClient(p, f) end)
-- Calls.
local function invoke(...) local a = table.pack(...) return function(b) say(list(pcall(b.F.InvokeClient, b.F, p, table.unpack(a, 1, a.n)))) end end
S("invoke values", nil, invoke(1, nil, { 1, a = 2 }, print, nil)) S("invoke error", nil, invoke()) S("invoke error 0", nil, invoke()) S("invoke error table", nil, invoke()) S("invoke error nil", nil, invoke()) S("invoke late", nil, invoke(1)) S("invoke replaced", nil, invoke()) S("invoke taken away", nil, invoke()) S("invoke odd results", nil, invoke())
S("invoke yields", nil, function(b) for i = 1, 2 do task.spawn(function() say(list(b.F:InvokeClient(p, i))) end) end say("sent") end, 0.6)
S("invoke without an answer", "none", function(b) task.spawn(function() say(list(pcall(b.F.InvokeClient, b.F, p))) end) task.wait(0.2) say("still") b.F:Destroy() end, 0.4)
S("ask values", nil, function(b) b.F.OnServerInvoke = function(...) say(list(...)) return ... end end, nil, true)
S("ask error", nil, function(b) b.F.OnServerInvoke = function() error("oops") end end, nil, true)
S("ask error table", nil, function(b) b.F.OnServerInvoke = function() error({ 1 }) end end, nil, true)
S("ask yields", nil, function(b) b.F.OnServerInvoke = function() task.wait(0.1) return 1, nil end end, 0.4, true)
S("ask late", nil, function(b) task.wait(0.1) b.F.OnServerInvoke = function() return "late" end end, 0.4)
S("ask none", nil, function(b) task.wait(0.1) b.F:Destroy() end, 0.4)
S("ask twice", nil, function(b) b.F.OnServerInvoke = function(_, i) say("in" .. i) task.wait(0.1 * (4 - i)) return i end end, 0.6, true)
S("round trip", nil, function(b) b.F.OnServerInvoke = function() end end, 2.5, true)
S("ask then send", nil, function(b) hear(b) b.F.OnServerInvoke = function() say("asked") return 1 end end, nil, true)
-- When.
S("phase of a remote", nil, function(b) for i = 1, 60 do b.E:FireClient(p) b.V.Value = i make("Folder", "K", b.V) task.wait() end end, 0.2)
S("phase on the server", "none", function(b) local last, seen = "?", {} for _, k in { "PreAnimation", "PreSimulation", "PostSimulation", "Heartbeat" } do on(RunService[k], function() last = k end) end on(b.E.OnServerEvent, function() if not seen[last] then seen[last] = true say(last) end end) ask:InvokeClient(p, "send often", b) task.wait(0.6) end)
for _, n in { "bind order", "bind same name", "bind inside", "unbind inside", "bind error", "bind yields", "bind odd", "frame order" } do S(n, nil, nil, 0.3) end
