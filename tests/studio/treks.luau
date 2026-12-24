-- Which terrain a client holds, along one axis, with other streaming radii.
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
for k = -18, 18 do for _, a in { V(1, 0, 0), V(0, 1, 0), V(0, 0, 1) } do if k ~= 0 or a.X > 0 then cell(a, k) end end end
ask.Parent = RS ready.Parent = RS
local player = ready.OnServerEvent:Wait()
local function call(...) return ask:InvokeClient(player, ...) end
local focus = Instance.new("Part") focus.Anchored = true focus.Name = "Focus" focus.Size = V(1, 1, 1) focus.Position = C focus.Parent = workspace
player.ReplicationFocus = focus task.wait(2)
P("start", call("all"))
local function go(axis, k, name) focus.Position = C + axis * 64 * k task.wait(0.4) task.wait(0.6) P(`{name} {k}`, call("all")) end
for _, k in { 1, 2, 3, 4, 5, 4, 3, 2, 1, 0, -1 } do go(V(1, 0, 0), k, "x") end
player:RequestStreamAroundAsync(C - V(64 * 11, 0, 0)) task.wait(1) P("asked -11", call("all")) player:RequestStreamAroundAsync(C - V(64 * 8, 0, 0)) task.wait(1) P("asked -8", call("all"))
