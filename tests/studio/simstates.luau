-- On a floor.
local ev = Instance.new("RemoteEvent") ev.Name = "Go" ev.Parent = game.ReplicatedStorage
local fn = Instance.new("RemoteFunction") fn.Name = "Ask" fn.Parent = game.ReplicatedStorage
local me = game.Players.PlayerAdded:Wait()
local ready = false ev.OnServerEvent:Connect(function() ready = true end)
while not ready do task.wait() end
local char = me.Character local hum, root = char.Humanoid, char.HumanoidRootPart
local S = Enum.HumanoidStateType
local function both(s) return `server {hum:GetStateEnabled(s)}, client {fn:InvokeClient(me, "enabled", s)}` end
local function jumps(who)
	local top, y0 = 0, root.Position.Y
	if who == "server" then hum.Jump = true else fn:InvokeClient(me, "jump") end
	for i = 1, 30 do task.wait() top = math.max(top, root.Position.Y - y0) end
	task.wait(0.8)
	return if top > 2 then "rises" else "stays"
end
P("jumps by the server", jumps("server")) P("jumps by the client", jumps("client"))
fn:InvokeClient(me, "set", S.Jumping, false) task.wait(0.3)
P("turned off by the client", both(S.Jumping), jumps("client"), jumps("server")) 
fn:InvokeClient(me, "set", S.Jumping, true) task.wait(0.3)
P("turned on by the client", both(S.Jumping), jumps("client"))
hum:SetStateEnabled(S.Jumping, false) task.wait(0.3)
P("turned off by the server", both(S.Jumping), jumps("client"), jumps("server"))
fn:InvokeClient(me, "set", S.Jumping, true) task.wait(0.3)
P("off by the server, on by the client", both(S.Jumping), jumps("client"))
hum:SetStateEnabled(S.Jumping, true) task.wait(0.3)
-- Climbing, seats and a server-run character.
hum:SetStateEnabled(S.Seated, false) hum.Sit = true task.wait(0.5) P("sits, off by the server", hum.Sit, hum:GetState().Name) hum.Sit = false task.wait(0.5) hum:SetStateEnabled(S.Seated, true)
fn:InvokeClient(me, "set", S.Seated, false) task.wait(0.2) hum.Sit = true task.wait(0.5) P("sits, off by the client", hum.Sit, hum:GetState().Name) hum.Sit = false task.wait(0.5) fn:InvokeClient(me, "set", S.Seated, true)
root:SetNetworkOwner(nil) task.wait(0.5)
fn:InvokeClient(me, "set", S.Jumping, false) task.wait(0.3)
P("run by the server, off by the client", both(S.Jumping), jumps("server"))
hum:SetStateEnabled(S.Jumping, false) task.wait(0.3)
P("run by the server, off by the server", both(S.Jumping), jumps("server"))
hum:SetStateEnabled(S.Jumping, true) fn:InvokeClient(me, "set", S.Jumping, true)
root:SetNetworkOwner(me) task.wait(0.5)
char.Archivable = true
fn:InvokeClient(me, "set", S.Climbing, false) hum:SetStateEnabled(S.Swimming, false)
local c = char:Clone() P("clone", c.Humanoid:GetStateEnabled(S.Swimming), c.Humanoid:GetStateEnabled(S.Climbing)) c:Destroy()
P("jump on the client", fn:InvokeClient(me, "reads"))
