-- When queries meet an edit of terrain, and which voxels each kind of edit sends to clients.
local Players, RS = game:GetService("Players"), game:GetService("ReplicatedStorage")
Players.CharacterAutoLoads = false
local ask = Instance.new("RemoteFunction") ask.Name = "Ask"
local ready = Instance.new("RemoteEvent") ready.Name = "Ready"
local T, M = workspace.Terrain, Enum.Material
local function top(x, z, from) local r = workspace:Raycast(V(x, from or 60, z), V(0, -100, 0)) return if r then string.format("%.1f%s", r.Position.Y, string.sub(r.Material.Name, 1, 1)) else "-" end
local function now(tag, x0)
	local s = {}
	for i = 1, 6 do
		local x = x0 + i * 40
		T:FillBlock(CFrame.new(x, 4, 0), V(16, 8, 16), M.Rock)
		local a = top(x, 0) local o = #workspace:GetPartBoundsInBox(CFrame.new(x, 4, 0), V(2, 2, 2)) task.wait()
		local b = top(x, 0) T:FillBlock(CFrame.new(x, 12, 0), V(16, 8, 16), M.Sand) local c = top(x, 0) task.wait() local d = top(x, 0)
		T:FillBlock(CFrame.new(x, 12, 0), V(16, 8, 16), M.Air) local e = top(x, 0) task.wait() local f = top(x, 0)
		s[i] = `{a} {o} {b} {c} {d} {e} {f}`
	end
	P(tag, table.concat(s, ", "))
end
T:FillBlock(CFrame.new(4000, 4, 0), V(16, 8, 16), M.Rock) P("first of all", top(4000, 0))
now("server before the client", 0) now("server far", 5000)
T:FillBlock(CFrame.new(0, 4, 600), V(32, 8, 32), M.Grass)
do local s = {} for k = 1, 12 do T:FillBlock(CFrame.new(0, 12, 600), V(16, 8, 16), if k % 2 == 1 then M.Sand else M.Air) s[k] = top(0, 600) end task.wait() table.insert(s, top(0, 600)) P("over and over", table.concat(s, " ")) end
do T:FillBlock(CFrame.new(0, 4, 900), V(32, 8, 32), M.Grass) local s = { top(0, 900) } for k = 1, 3 do table.insert(s, top(0, 900)) end P("busy waiting", table.concat(s, " ")) task.wait() P("then", top(0, 900)) end
for _, n in { "Stepped", "Heartbeat", "PreSimulation", "PostSimulation" } do
	game:GetService("RunService")[n]:Wait()
	local z = 1200 + #n * 100
	T:FillBlock(CFrame.new(0, 4, z), V(32, 8, 32), M.Grass)
	local s = { top(0, z) }
	for _, m in { "PreSimulation", "PostSimulation", "Heartbeat", "PreSimulation" } do game:GetService("RunService")[m]:Wait() table.insert(s, m .. " " .. top(0, z)) end
	P("filled in " .. n, table.concat(s, ", "))
end
local b = Instance.new("Part") b.Size = V(2, 2, 2) b.Position = V(0, 9.2, 3000) T:FillBlock(CFrame.new(0, 4, 3000), V(32, 8, 32), M.Grass) b.Parent = workspace b:SetNetworkOwner(nil) task.wait(1) P("part on new ground", string.format("%.0f", b.Position.Y))
ask.Parent = RS ready.Parent = RS
local player = ready.OnServerEvent:Wait()
local function call(...) return ask:InvokeClient(player, ...) end
now("server after the client", 1000)
P("client", call("now", 2000)) P("client far", call("now", 7000))
-- Which voxels a server's edit takes along.
local function reset() for _, x in { 0, 200, 400, 640 } do T:FillBlock(CFrame.new(x, 4, 2000), V(64, 8, 64), M.Grass) end task.wait(0.5) for _, x in { 0, 200, 400, 640 } do call("fill", V(x, 4, 2000), V(64, 8, 64), "Rock") end end
local function read(x, z) return call("grid", x, z) end
reset()
do local r = Region3.new(V(-32, 0, 1968), V(32, 8, 2032)) local m, o = T:ReadVoxels(r, 4) m[1][1][1] = M.Ice T:WriteVoxels(r, 4, m, o) task.wait(0.4) P("one voxel over four chunks", read(0, 2000)) end
T:FillBall(V(200, 4, 2000), 12, M.Snow) task.wait(0.4) P("ball", read(200, 2000))
T:FillBlock(CFrame.new(400, 4, 2000) * CFrame.Angles(0, math.rad(45), 0), V(24, 8, 4), M.Snow) task.wait(0.4) P("turned", read(400, 2000))
T:FillBlock(CFrame.new(640 - 16, 4, 2000), V(8, 8, 8), M.Snow) T:FillBlock(CFrame.new(640 + 16, 4, 2000), V(8, 8, 8), M.Snow) task.wait(0.4) P("two", read(640, 2000))
reset()
T:FillBlock(CFrame.new(0, 4, 2000), V(24, 8, 24), M.Grass) task.wait(0.4) P("same", read(0, 2000))
T:ReplaceMaterial(Region3.new(V(168, 0, 1968), V(232, 8, 2032)), 4, M.Snow, M.Sand) task.wait(0.4) P("nothing to replace", read(200, 2000))
T:WriteVoxels(Region3.new(V(384, 0, 1984), V(388, 4, 1988)), 4, { { { M.Ice } } }, { { { 1 } } }) task.wait(0.4) P("one written", read(400, 2000))
local e = Instance.new("Explosion") e.Position = V(640, 4, 2000) e.BlastRadius = 6 e.Parent = workspace task.wait(0.4) P("crater", read(640, 2000))

