-- Which terrain a client holds while its focus moves.
-- One part and one block of terrain in every region of three lines.
local Players, RS = game:GetService("Players"), game:GetService("ReplicatedStorage")
Players.CharacterAutoLoads = false
local ask = Instance.new("RemoteFunction") ask.Name = "Ask"
local ready = Instance.new("RemoteEvent") ready.Name = "Ready"
local T, M = workspace.Terrain, Enum.Material
local C = V(32, 32, 32)
local function cell(axis, k)
	local at = C + axis * 64 * k
	T:FillBlock(CFrame.new(at), V(8, 8, 8), M.Rock)
	local p = Instance.new("Part") p.Anchored = true p.Size = V(1, 1, 1) p.Position = at + V(12, 12, 12) p.Name = `{if axis.X > 0 then "x" elseif axis.Y > 0 then "y" else "z"}{k}` p.Parent = workspace
end
for k = -14, 14 do for _, a in { V(1, 0, 0), V(0, 1, 0), V(0, 0, 1) } do if k ~= 0 or a.X > 0 then cell(a, k) end end end
ask.Parent = RS ready.Parent = RS
local player = ready.OnServerEvent:Wait()
local function call(...) return ask:InvokeClient(player, ...) end
local focus = Instance.new("Part") focus.Anchored = true focus.Name = "Focus" focus.Size = V(1, 1, 1) focus.Position = C focus.Parent = workspace
player.ReplicationFocus = focus task.wait(2)
P("start", call("all"))
local function go(axis, k, name) focus.Position = C + axis * 64 * k task.wait(0.4) P(`{name} {k} soon`, call("all")) task.wait(1.1) P(`{name} {k}`, call("all")) end
for k = 1, 8 do go(V(1, 0, 0), k, "x") end
for k = 7, -8, -1 do go(V(1, 0, 0), k, "x back") end
go(V(1, 0, 0), 0, "x home") task.wait(6)
for _, k in { 1, 2, 3, 4, 3, 2, 1, 0, -1, -2, -3 } do go(V(0, 0, 1), k, "z") end
go(V(0, 0, 1), 0, "z home") task.wait(6) P("rest", call("all"))
P("edit held", call("edit", C + V(64, 8, 0), "Ice"), call("look", C + V(64, 0, 0))) P("edit missing", call("edit", C + V(64 * 9, 8, 0), "Ice"), call("look", C + V(64 * 9, 0, 0)))
P("clear held", call("edit", C - V(64, 0, 0), "Air"), call("look", C - V(64, 0, 0)))
T:FillBlock(CFrame.new(C + V(64 * 9 + 16, 0, 0)), V(8, 8, 8), M.Sand)
focus.Position = C + V(64 * 9, 0, 0) task.wait(7) P("there", call("look", C + V(64 * 9, 0, 0)), call("look", C + V(64, 0, 0)), call("look", C - V(64, 0, 0)))
focus.Position = C task.wait(7) P("back", call("look", C + V(64 * 9, 0, 0)), call("look", C + V(64, 0, 0)), call("look", C - V(64, 0, 0)))
P("write partly", call("edit", C + V(64 * 4, 0, 0), "Mud"), call("look", C + V(64 * 4, 0, 0)))
local p = Instance.new("Part") p.Anchored = true p.Name = "sent" p.Position = C p.Parent = workspace
T:FillBlock(CFrame.new(C + V(16, 0, 0)), V(8, 8, 8), M.Brick) p.Parent = nil task.wait(1) P("sees", call("look", C))
player.ReplicationFocus = nil task.wait(2) P("no focus", call("all"))
focus.Position = C + V(256, 0, 0) player.ReplicationFocus = focus task.wait(2) P("focus again", call("all"))
