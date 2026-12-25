-- What a seat, its occupant and the player's client see of sitting and leaving.
local Players = game:GetService("Players")
local ask = Instance.new("RemoteFunction")
ask.Name = "Ask"
ask.Parent = game.ReplicatedStorage
local lines = Instance.new("RemoteEvent")
lines.Name, lines.Parent = "Lines", game.ReplicatedStorage
local O = Vector3.new(0, 500, 0)
local floor = Instance.new("Part")
floor.Name, floor.Anchored, floor.Size, floor.Position = "Ground", true, Vector3.new(400, 1, 400), O - Vector3.yAxis / 2
floor.Parent = workspace
local p = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
local heard = {}
lines.OnServerEvent:Connect(function(_, line)
	table.insert(heard, line)
end)
local function load()
	local model = Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15)
	model.Name = "StarterCharacter"
	local old = game.StarterPlayer:FindFirstChild("StarterCharacter")
	if old then
		old:Destroy()
	end
	model.Parent = game.StarterPlayer
	p:LoadCharacter()
	p.Character:PivotTo(CFrame.new(O + Vector3.new(0, 3, 0)))
	task.wait(1)
	return p.Character
end
ask.OnServerInvoke = function()
	ask.Name = "Ready"
end
repeat
	task.wait(0.1)
until ask.Name == "Ready"
local said = {}
local function say(...)
	table.insert(said, string.format(...))
end
local character, hum
local function listen(h)
	h.Seated:Connect(function(on, seat)
		say("Seated %s %s", tostring(on), seat and seat.Name or "nil")
	end)
	h.StateChanged:Connect(function(a, b)
		if a.Name == "Seated" or b.Name == "Seated" or b.Name == "Dead" then
			say("%s>%s", a.Name, b.Name)
		end
	end)
	h.Died:Connect(function()
		say("Died")
	end)
	for _, key in { "Sit", "SeatPart" } do
		h:GetPropertyChangedSignal(key):Connect(function()
			say("%s %s", key, tostring(h[key]))
		end)
	end
end
local function fresh()
	character = load()
	hum = character.Humanoid
	listen(hum)
end
fresh()
local function make(class, name, at)
	local seat = Instance.new(class or "Seat")
	seat.Name, seat.Anchored, seat.Size, seat.CFrame = name or "Seat", true, Vector3.new(4, 1, 4), CFrame.new(O + (at or Vector3.new(30, 3, 0)))
	seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		say("Occupant %s", seat.Occupant and "set" or "nil")
	end)
	seat.ChildAdded:Connect(function(c)
		say("%s added", c.Name)
	end)
	seat.ChildRemoved:Connect(function(c)
		say("%s removed", c.Name)
	end)
	seat.Parent = workspace
	return seat
end
local seat
local function flush(name, wait)
	task.wait(wait or 0.7)
	local root = character.HumanoidRootPart
	local on = seat and (root.Position - seat.Position).Magnitude < 4
	say("| %s %s %s, occupant %s, welds %d, on it %s", hum:GetState().Name, tostring(hum.Sit), hum.SeatPart and hum.SeatPart.Name or "nil", seat and seat.Occupant and "set" or "nil", seat and #seat:GetChildren() or 0, tostring(on))
	table.insert(out, `{name} = {table.concat(said, ", ")}`)
	table.insert(out, `{name}, client = {table.concat(heard, ", ")}`)
	table.clear(said)
	table.clear(heard)
end
local function sat(name, class)
	seat = make(class)
	task.wait(0.1)
	seat:Sit(hum)
	flush(name .. ", sat")
end
local function clear(name)
	if seat then
		seat:Destroy()
	end
	seat = nil
	if hum.Health <= 0 then
		fresh()
	else
		hum.Sit = false
		character:PivotTo(CFrame.new(O + Vector3.new(0, 3, 0)))
		task.wait(0.5)
	end
	table.clear(said)
	table.clear(heard)
end
local function case(name, fn, class)
	sat(name, class)
	fn()
	flush(name)
	clear()
end
task.wait(3)
case("Sit off", function() hum.Sit = false end)
case("a jump", function() hum.Jump = true end)
case("ChangeState Jumping", function() hum:ChangeState(Enum.HumanoidStateType.Jumping) end)
case("ChangeState Running", function() hum:ChangeState(Enum.HumanoidStateType.Running) end)
case("the weld destroyed", function() seat.SeatWeld:Destroy() end)
case("the weld out of the seat", function() seat.SeatWeld.Parent = workspace end)
case("the weld off", function() seat.SeatWeld.Enabled = false end)
case("the weld's Part1 gone", function() seat.SeatWeld.Part1 = nil end)
case("the seat destroyed", function() seat:Destroy() end)
case("the seat unparented", function() seat.Parent = nil end)
case("the seat stored", function() seat.Parent = game.ServerStorage end)
case("the seat disabled", function() seat.Disabled = true end)
case("the vehicle seat destroyed", function() seat:Destroy() end, "VehicleSeat")
case("another seat", function()
	local other = make("Seat", "Other", Vector3.new(40, 3, 0))
	other:Sit(hum)
	task.wait(0.5)
	say("then")
	other:Destroy()
end)
case("the character moved", function() character:PivotTo(CFrame.new(O + Vector3.new(0, 3, 20))) end)
case("the seat moved", function() seat.CFrame += Vector3.new(0, 0, 20) end)
case("PlatformStand", function() hum.PlatformStand = true task.wait(0.3) hum.PlatformStand = false end)
case("the character stored", function() character.Parent = game.ServerStorage task.wait(0.3) character.Parent = workspace end)
case("the root anchored", function() character.HumanoidRootPart.Anchored = true task.wait(0.2) character.HumanoidRootPart.Anchored = false end)
case("Health 0", function() hum.Health = 0 end)
case("the seat let go", function() seat.Anchored = false end)
-- Seats that refuse.
seat = make()
seat.Disabled = true
seat:Sit(hum)
flush("Sit on a disabled seat")
clear()
seat = make()
seat.CanTouch = false
seat:Sit(hum)
flush("Sit on one that cannot touch")
clear()
hum:SetStateEnabled(Enum.HumanoidStateType.Seated, false)
seat = make()
seat:Sit(hum)
flush("Sit without the Seated state")
hum:SetStateEnabled(Enum.HumanoidStateType.Seated, true)
flush("and with it again")
clear()
hum.Sit = true
flush("Sit without a seat")
hum.Sit = false
flush("and off")
