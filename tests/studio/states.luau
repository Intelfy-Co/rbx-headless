-- What a humanoid does on its own, and when a script asks it for a state, a jump, a
-- seat or its death. Each case logs the events and the changes of one rig in order.
local Players = game:GetService("Players")
local S = Enum.HumanoidStateType
local EVENTS = { "Climbing", "FallingDown", "FreeFalling", "GettingUp", "Jumping", "PlatformStanding", "Ragdoll", "Seated", "Strafing", "Swimming" }
local PROPERTIES = { "PlatformStand", "Sit", "Jump", "SeatPart", "Health", "MaxHealth" }
local floor = part({ Anchored = true, Size = V(300, 1, 300), Position = V(0, 499.5, 0) })
local spot = 0
local function rig(kind)
	spot += 1
	local model = Players:CreateHumanoidModelFromDescriptionAsync(Instance.new("HumanoidDescription"), kind)
	model:PivotTo(CFrame.new(spot % 12 * 20 - 120, 504, spot // 12 * 20 - 100))
	model.Parent = workspace
	for _, o in model:GetDescendants() do
		if o:IsA("BasePart") then
			o:SetNetworkOwner(nil)
		end
	end
	task.wait(0.4)
	return model, model:FindFirstChildOfClass("Humanoid"), model:FindFirstChild("HumanoidRootPart")
end
local function case(name, act, seconds, kind)
	T(name, function()
		local model, h, root = rig(kind or Enum.HumanoidRigType.R15)
		local seat = Instance.new("Seat")
		seat.Anchored = true
		seat.Position = root.Position + V(0, -2.6, -8)
		seat.Parent = workspace
		local log = {}
		local function say(text)
			table.insert(log, text)
		end
		h.StateChanged:Connect(function(old, new)
			say(old.Name .. ">" .. new.Name)
		end)
		h.Died:Connect(function()
			say("Died")
		end)
		h.HealthChanged:Connect(function(health)
			say("HealthChanged " .. health)
		end)
		for _, event in EVENTS do
			h[event]:Connect(function(a, b)
				say("(" .. event .. " " .. tostring(a) .. (if b then " " .. tostring(b) else "") .. ")")
			end)
		end
		for _, key in PROPERTIES do
			h:GetPropertyChangedSignal(key):Connect(function()
				say(key .. "=" .. tostring(h[key]))
			end)
		end
		act(h, model, seat, say)
		task.wait(seconds or 0.3)
		say("then " .. h:GetState().Name .. " " .. h.Health .. " " .. tostring(h.Sit) .. " " .. tostring(h.SeatPart) .. " " .. tostring(seat.Occupant))
		local kept = {}
		for _, o in model:GetDescendants() do
			if o:IsA("Constraint") or o:IsA("JointInstance") or o:IsA("NoCollisionConstraint") then
				local at = o.ClassName .. (if o.Enabled then "" else " off")
				kept[at] = (kept[at] or 0) + 1
			end
		end
		local joints = {}
		for at, n in kept do
			table.insert(joints, at .. " " .. n)
		end
		table.sort(joints)
		local solid = {}
		for _, o in model:GetChildren() do
			if o:IsA("BasePart") and o.CanCollide then
				table.insert(solid, o.Name)
			end
		end
		table.sort(solid)
		model:Destroy()
		seat:Destroy()
		return table.concat(log, " "), table.concat(joints, ", "), table.concat(solid, " ")
	end)
end
for _, s in S:GetEnumItems() do
	if s ~= S.Flying and s ~= S.Jumping then
		case("ChangeState " .. s.Name, function(h)
			h:ChangeState(s)
		end)
		case("ChangeState disabled " .. s.Name, function(h)
			if s ~= S.None then
				h:SetStateEnabled(s, false)
			end
			h:ChangeState(s)
		end)
	end
end
case("ChangeState Jumping", function(h) h:ChangeState(S.Jumping) end, 1.2)
case("ChangeState twice", function(h) h:ChangeState(S.Ragdoll) h:ChangeState(S.FallingDown) end)
case("FallingDown to the end", function(h) h:ChangeState(S.FallingDown) end, 4)
case("FallingDown without GettingUp", function(h) h:SetStateEnabled(S.GettingUp, false) h:ChangeState(S.FallingDown) end, 4)
case("Jump", function(h) h.Jump = true end, 1.2)
case("Jump again in the air", function(h) h.Jump = true task.wait(0.2) h.Jump = true end, 1.4)
case("Jump disabled", function(h) h:SetStateEnabled(S.Jumping, false) h.Jump = true end)
case("Jump enabled later", function(h) h:SetStateEnabled(S.Jumping, false) h.Jump = true task.wait(0.1) h:SetStateEnabled(S.Jumping, true) end)
case("PlatformStand", function(h) h.PlatformStand = true task.wait(0.2) h.PlatformStand = false end)
case("PlatformStand and Jump", function(h) h.PlatformStand = true task.wait(0.2) h.Jump = true end)
case("PlatformStand left by ChangeState", function(h) h.PlatformStand = true task.wait(0.2) h:ChangeState(S.Running) end)
case("PlatformStand while FallingDown", function(h) h:ChangeState(S.FallingDown) task.wait(0.2) h.PlatformStand = true task.wait(0.2) h.PlatformStand = false end)
case("PlatformStand disabled", function(h) h:SetStateEnabled(S.PlatformStanding, false) h.PlatformStand = true end)
case("Sit", function(h) h.Sit = true task.wait(0.2) h.Sit = false end)
case("Sit and Jump", function(h) h.Sit = true task.wait(0.2) h.Jump = true end)
case("Sit and PlatformStand", function(h) h.Sit = true h.PlatformStand = true task.wait(0.2) h.Sit = false task.wait(0.2) h.PlatformStand = false end)
case("Sit left by ChangeState", function(h) h.Sit = true task.wait(0.2) h:ChangeState(S.Running) end)
case("Sit disabled", function(h) h:SetStateEnabled(S.Seated, false) h.Sit = true end)
-- Health and death.
case("Health 0", function(h) h.Health = 0 end)
case("Health 0 on R6", function(h) h.Health = 0 end, 0.3, Enum.HumanoidRigType.R6)
case("Health 0 and back", function(h) h.Health = 0 h.Health = 40 end)
case("Health out of range", function(h) h:SetStateEnabled(S.Dead, false) h.Health = -20 h.Health = 500 h.MaxHealth = 50 h.Health = 70 h.MaxHealth = 0 h.Health = 10 end)
case("TakeDamage out of range", function(h) h:SetStateEnabled(S.Dead, false) h:TakeDamage(-50) h:TakeDamage(30) h:TakeDamage(0) h:TakeDamage(500) end)
case("TakeDamage kills", function(h) h:TakeDamage(500) end)
case("Dead disabled, then enabled", function(h) h:SetStateEnabled(S.Dead, false) h.Health = 0 task.wait(0.1) h:SetStateEnabled(S.Dead, true) end)
case("Healed after death", function(h) h.Health = 0 task.wait(0.1) h.Health = 50 end)
case("Jumping after death", function(h) h.Health = 0 task.wait(0.1) h:ChangeState(S.Jumping) end)
case("BreakJointsOnDeath off", function(h) h.BreakJointsOnDeath = false h.Health = 0 end)
case("EvaluateStateMachine", function(h) h.EvaluateStateMachine = false h.Jump = true h.Health = 0 task.wait(0.1) h.EvaluateStateMachine = true end)
-- The neck.
for _, kind in Enum.HumanoidRigType:GetEnumItems() do
	local function neck(name, act)
		case(name .. " on " .. kind.Name, act, 0.3, kind)
	end
	neck("neck destroyed", function(h, m) m:FindFirstChild("Neck", true):Destroy() end)
	neck("neck renamed", function(h, m) m:FindFirstChild("Neck", true).Name = "Collar" end)
	neck("neck disabled", function(h, m) m:FindFirstChild("Neck", true).Enabled = false end)
	neck("neck not needed", function(h, m) h.RequiresNeck = false m:FindFirstChild("Neck", true):Destroy() end)
	neck("neck needed later", function(h, m) h.RequiresNeck = false m:FindFirstChild("Neck", true):Destroy() task.wait(0.1) h.RequiresNeck = true end)
	neck("head renamed", function(h, m) m.Head.Name = "Helmet" end)
	neck("head in a folder", function(h, m) local folder = Instance.new("Folder") folder.Parent = m m.Head.Parent = folder end)
	neck("head destroyed", function(h, m) m.Head:Destroy() end)
	neck("torso destroyed", function(h, m) (m:FindFirstChild("UpperTorso") or m.Torso):Destroy() end)
	neck("root destroyed", function(h, m) m.HumanoidRootPart:Destroy() end)
	neck("BreakJoints", function(h, m) m:BreakJoints() end)
end
-- Seats.
local function seated(name, act, kind)
	case(name, function(h, m, seat, say)
		seat:Sit(h)
		task.wait(0.2)
		say("|")
		act(h, m, seat, say)
	end, 0.3, kind)
end
for _, kind in Enum.HumanoidRigType:GetEnumItems() do
	seated("seat on " .. kind.Name, function(h, m, seat, say) say(tostring(seat.SeatWeld.C0) .. " / " .. tostring(seat.SeatWeld.C1)) end, kind)
end
seated("seat and Jump", function(h) h.Jump = true end)
seated("seat and Jump disabled", function(h) h:SetStateEnabled(S.Jumping, false) h.Jump = true end)
seated("seat and Sit false", function(h) h.Sit = false end)
seated("seat and ChangeState", function(h) h:ChangeState(S.Running) end)
seated("seat and PlatformStand", function(h) h.PlatformStand = true end)
seated("seat and death", function(h) h.Health = 0 end)
seated("seat destroyed", function(h, m, seat) seat:Destroy() end)
seated("SeatWeld off", function(h, m, seat) seat.SeatWeld.Enabled = false end)
seated("SeatWeld destroyed, then Jump", function(h, m, seat) seat.SeatWeld:Destroy() task.wait(0.1) h.Jump = true end)
seated("SeatWeld destroyed, then Sit false", function(h, m, seat) seat.SeatWeld:Destroy() task.wait(0.1) h.Sit = false end)
seated("sat again without the weld", function(h, m, seat) seat.SeatWeld:Destroy() task.wait(0.1) seat:Sit(h) end)
case("sat on a disabled seat", function(h, m, seat) seat.Disabled = true seat:Sit(h) end)
case("sat with Seated disabled", function(h, m, seat) h:SetStateEnabled(S.Seated, false) seat:Sit(h) end)
case("sat dead", function(h, m, seat) h.Health = 0 task.wait(0.1) seat:Sit(h) end)
case("sat on a seat outside", function(h, m, seat) seat.Parent = nil seat:Sit(h) end)
case("sat on two seats", function(h, m, seat) local other = seat:Clone() other.Name = "Other" other.Position += V(5, 0, 0) other.Parent = workspace seat:Sit(h) other:Sit(h) task.wait(0.1) other:Destroy() end)
floor:Destroy()
