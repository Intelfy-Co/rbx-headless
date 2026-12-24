-- When regions stream in and out.
local Players, RS = game:GetService("Players"), game:GetService("ReplicatedStorage")
Players.CharacterAutoLoads = false
local take = Instance.new("RemoteFunction") take.Name = "Take" take.Parent = RS
local ready = Instance.new("RemoteEvent") ready.Name = "Ready"
for name, z in { P = 0, Q = 4096 } do
	local f = Instance.new("Folder") f.Name = name
	for c = -16, 20 do local p = Instance.new("Part") p.Name = "c" .. c p.Anchored = true p.Size = Vector3.one p.Position = Vector3.new(c * 64 + 32, 50, z + 32) p.Parent = f end
	f.Parent = workspace
end
local focus = Instance.new("Part") focus.Name = "Focus" focus.Anchored = true focus.Position = Vector3.new(32, 50, -20000) focus.Parent = workspace
ready.Parent = RS
local player = ready.OnServerEvent:Wait()
player.ReplicationFocus = focus task.wait(3)
take:InvokeClient(player)
local n = 0
local function go(name, at, wait)
	n += 1
	local t0 = workspace:GetServerTimeNow()
	if at then focus.Position = at end
	if type(wait) == "function" then wait() else task.wait(wait) end
	local s, last = {}, nil
	for _, e in take:InvokeClient(player) do
		local key = string.format("%.1f%s", math.round((e[1] - t0) * 2) / 2, e[2])
		if last and last.key == key then table.insert(last, e[3]) else last = { key = key, e[3] } table.insert(s, last) end
	end
	for i, l in s do table.sort(l) s[i] = l.key .. "[" .. table.concat(l, " ") .. "]" end
	P(string.format("%02d %s", n, name), table.concat(s, " "))
end
local V = Vector3.new
local function X(c, z) return V(c * 64 + 32, 50, z or 32) end
for k = 2, 8 do go("home " .. k, X(0), 7) go("jump " .. k, X(k), 7) end
go("home", X(0), 7)
go("jump a", X(0, 4128), 1) go("jump b", V(32, 50, -20000), 9)
go("home", X(0), 7)
go("away 2 s", V(32, 50, -20000), 2) go("home again", X(0), 8)
go("two cells at once", X(2), 0.3) go("four", X(4), 0.3) go("six", X(6), 0.3) go("eight", X(8), 8)
go("up 4", V(8 * 64 + 32, 50 + 256, 32), 7) go("up 5", V(8 * 64 + 32, 50 + 320, 32), 7)
go("nowhere", V(32, 50, -20000), 7)
local function request(name, at, timeout, wait)
	go(name, nil, function() local t = os.clock() local ok, e = pcall(function() return player:RequestStreamAroundAsync(at, timeout) end) P(name .. " returned", ok, tostring(e), os.clock() - t < 0.5) task.wait(wait) end)
end
request("request", X(0), 5, 12)
request("request, no time limit", X(0), nil, 12)
request("request empty place", V(9000, 50, 32), 2, 1)
go("focus near request", X(6), 7)
request("request while near", X(-3), 5, 12)
go("nowhere", V(32, 50, -20000), 7)
local extra = focus:Clone() extra.Name = "Extra" extra.Position = X(0) extra.Parent = workspace
go("extra focus", nil, function() P("add", pcall(function() player:AddReplicationFocus(extra) end)) task.wait(4) end)
go("extra moves", nil, function() extra.Position = X(5) task.wait(7) end)
go("extra gone", nil, function() P("remove", pcall(function() player:RemoveReplicationFocus(extra) end)) task.wait(8) end)
go("focus nil", X(0), 7)
go("focus unset", nil, function() player.ReplicationFocus = nil task.wait(8) end)
go("focus set", nil, function() player.ReplicationFocus = focus task.wait(7) end)
go("focus destroyed", nil, function() focus:Destroy() task.wait(8) end)
