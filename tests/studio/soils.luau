-- Terrain that a client changed for itself, what the server writes over it, and how far a Clear reaches.
local Players, RS = game:GetService("Players"), game:GetService("ReplicatedStorage")
Players.CharacterAutoLoads = false
local ask = Instance.new("RemoteFunction") ask.Name = "Ask"
local ready = Instance.new("RemoteEvent") ready.Name = "Ready"
local say = Instance.new("RemoteEvent") say.Name = "Say" say.Parent = RS
local T, M = workspace.Terrain, Enum.Material
local function low(y) return if y < -20 then "falls" else string.format("%.0f", y) end
local function fill(x, y, z, size, m) T:FillBlock(CFrame.new(x, y, z), size, m) end
local function top(x, z, from) local r = workspace:Raycast(V(x, from or 60, z), V(0, -100, 0)) return if r then string.format("%.2f %s", r.Position.Y, r.Material.Name) else "none" end
local function line(x) local m = T:ReadVoxels(Region3.new(V(x - 16, 0, 0), V(x + 16, 4, 4)), 4) local s = {} for i = 1, 8 do s[i] = string.sub(m[i][1][1].Name, 1, 1) end return table.concat(s) end
fill(0, 4, 0, V(32, 8, 32), M.Grass) fill(100, 4, 0, V(32, 8, 32), M.Grass) fill(200, 4, 0, V(32, 8, 32), M.Grass) fill(300, 4, 0, V(32, 8, 32), M.Grass) fill(500, 4, 0, V(32, 8, 32), M.Grass)
ask.Parent = RS ready.Parent = RS
local player = ready.OnServerEvent:Wait()
local function call(...) return ask:InvokeClient(player, ...) end
P("same frame on the client", call("sameframe"))
fill(-100, 4, 0, V(8, 8, 8), M.Rock) P("same frame on the server", top(-100, 0)) task.wait() P("next frame", top(-100, 0))
for _, x in { 0, 100, 200, 300, 500 } do call("fill", x, 4, 0, V(16, 8, 16), "Rock") end
P("client changed", line(0), call("line", 0))
fill(0, 4, 0, V(32, 8, 32), M.Grass) task.wait(0.3) P("server fills alike", line(0), call("line", 0))
fill(100, 4, 0, V(32, 8, 32), M.Sand) task.wait(0.3) P("server fills otherwise", line(100), call("line", 100))
do local m, o = T:ReadVoxels(Region3.new(V(184, 0, -16), V(216, 8, 16)), 4) m[1][1][5] = M.Ice T:WriteVoxels(Region3.new(V(184, 0, -16), V(216, 8, 16)), 4, m, o) task.wait(0.3) P("server writes back with one changed", line(200), call("line", 200)) end
T:ReplaceMaterial(Region3.new(V(284, 0, -16), V(316, 8, 16)), 4, M.Grass, M.Snow) task.wait(0.3) P("server replaces", line(300), call("line", 300))
fill(500, 4, 0, V(32, 8, 32), M.Sand) fill(500, 4, 0, V(32, 8, 32), M.Grass) task.wait(0.3) P("server there and back", line(500), call("line", 500))
fill(-200, 4, 0, V(32, 8, 32), M.Mud) say:FireClient(player, "event after", -200) local p = Instance.new("Part") p.Anchored = true p.Name = "after" p.Position = V(0, 900, 0) p.Parent = workspace
task.wait(0.5) P("order", call("log"))
say:FireClient(player, "event before", -300) local q = Instance.new("Part") q.Anchored = true q.Name = "before" q.Position = V(0, 900, 0) q.Parent = workspace fill(-300, 4, 0, V(32, 8, 32), M.Mud) task.wait(0.5) P("order 2", call("log"))
-- Parts a client owns, on ground only one side has.
call("fill", 700, 4, 0, V(32, 8, 32), "Rock") call("fill", 500, 4, 0, V(48, 24, 48), "Air")
local function loose(x, owner) local b = Instance.new("Part") b.Size = V(2, 2, 2) b.Position = V(x, 12, 0) b.Parent = workspace b:SetNetworkOwner(owner) return b end
local a, b, c, d = loose(700, player), loose(704, nil), loose(500, player), loose(504, nil)
task.wait(1) P("parts", string.format("own on theirs %s, server's on theirs %s, own over a hole %s, server's over their hole %s", low(a.Position.Y), low(b.Position.Y), low(c.Position.Y), low(d.Position.Y)))
-- How far a Clear reaches.
T:Clear() task.wait(0.3) call("clear")
fill(1026, 1026, 1026, V(4, 4, 4), M.Rock) task.wait(0.3)
call("singles", V(1026, 1026, 1026)) P("singles", call("left", V(1026, 1026, 1026)))
T:Clear() task.wait(0.5) P("left", call("left", V(1026, 1026, 1026)))
call("clear") fill(1026, 1026, 1026, V(4, 4, 4), M.Rock) fill(1026 + 256, 1026, 1026, V(4, 4, 4), M.Rock) task.wait(0.3) fill(1026, 1026, 1026, V(4, 4, 4), M.Air) task.wait(0.3)
call("singles", V(1026, 1026, 1026)) T:Clear() task.wait(0.5) P("left where one was emptied", call("left", V(1026, 1026, 1026)))
call("singles", V(1026, 1026, 1026)) T:Clear() task.wait(0.5) P("left after an empty clear", call("left", V(1026, 1026, 1026)))
