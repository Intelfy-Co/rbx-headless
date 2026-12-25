-- On a floor.
local ev = Instance.new("RemoteEvent") ev.Name = "Go" ev.Parent = game.ReplicatedStorage
local me = game.Players.PlayerAdded:Wait()
local ready = false ev.OnServerEvent:Connect(function() ready = true end)
while not ready do task.wait() end
local char = me.Character local hum, root = char.Humanoid, char.HumanoidRootPart
local function log(seat, h, r, secs, act)
	local out, t0, was = {}, os.clock(), nil
	local function say(s) local t = os.clock() - t0 table.insert(out, if t < 0.4 then s else string.format("%.1f:%s", t, s)) end
	local a = seat:GetPropertyChangedSignal("Occupant"):Connect(function() say(if seat.Occupant then "in" else "out") end)
	act()
	task.wait(secs) a:Disconnect()
	return `{table.concat(out, " ")} | sits {h.Sit}, {if (r.Position - seat.Position).Magnitude < 6 then "near" else "far"}`
end
local function seatAt(class, x) local s = Instance.new(class) s.Anchored = true s.Position = V(x, 1, 0) s.Parent = workspace return s end
for _, class in { "Seat", "VehicleSeat" } do
	local seat = seatAt(class, 20)
	seat:Sit(hum) task.wait(1)
	P(class .. ": up and back down on it", log(seat, hum, root, 8, function() ev:FireClient(me, { "+Space", 0.1, "-Space" }) end))
	P(class .. ": hops on it", log(seat, hum, root, 5, function() ev:FireClient(me, { "+Space", 0.1, "-Space" }) end))
	P(class .. ": takes a small step on it", log(seat, hum, root, 3, function() ev:FireClient(me, { "+D", 0.05, "-D" }) end))
	seat:Destroy() task.wait(0.5)
	seat = seatAt(class, 20) root.CFrame = CFrame.new(20, 4, 14) task.wait(0.5)
	P(class .. ": walks onto it", log(seat, hum, root, 3, function() ev:FireClient(me, { "+W", 1, "-W" }) end))
	P(class .. ": jumps out ahead", log(seat, hum, root, 2, function() ev:FireClient(me, { "+W", "+Space", 0.1, "-Space", 0.7, "-W" }) end))
	P(class .. ": walks back at once", log(seat, hum, root, 6, function() ev:FireClient(me, { "+S", 1.5, "-S" }) end))
	root.CFrame = CFrame.new(20, 4, 14) task.wait(4)
	P(class .. ": walks onto it after 4 s", log(seat, hum, root, 3, function() ev:FireClient(me, { "+W", 1, "-W" }) end))
	hum.Sit = false task.wait(0.5)
	P(class .. ": out by the server", hum.Sit)
	P(class .. ": seat turned off", log(seat, hum, root, 5, function() seat.Disabled = true task.wait(1) seat.Disabled = false end))
	seat:Destroy() root.CFrame = CFrame.new(0, 4, 0) task.wait(1)
	seat = seatAt(class, 20) root.CFrame = CFrame.new(20, 5.5, 0)
	P(class .. ": set down on it", log(seat, hum, root, 2, function() end))
	hum.Jump = true task.wait(1)
	seat:Destroy() root.CFrame = CFrame.new(0, 4, 0) task.wait(1)
	root.CFrame = CFrame.new(20, 4, 0) task.wait(0.5) seat = seatAt(class, 20)
	P(class .. ": made where it stands", log(seat, hum, root, 2, function() end))
	seat:Destroy() root.CFrame = CFrame.new(0, 4, 0) task.wait(1)
end
