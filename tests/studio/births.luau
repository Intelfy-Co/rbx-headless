-- What a humanoid does in its first frames in the Workspace, by what was set on it before,
-- and what states follow each other. Each answer lists the changes of its state and of what
-- a script reads, by frame.
local S = Enum.HumanoidStateType
local base = Instance.new("Part")
base.Anchored, base.Size, base.Position, base.Parent = true, V(1200, 1, 200), V(0, 199.5, -4000), workspace
local spot = 0
local function make(kind, y)
	spot += 1
	local m = game.Players:CreateHumanoidModelFromDescriptionAsync(Instance.new("HumanoidDescription"), Enum.HumanoidRigType[kind])
	m:PivotTo(CFrame.new(spot % 90 * 12 - 540, y or (if kind == "R6" then 203 else 203.19), -4000))
	return m, m.Humanoid, m.HumanoidRootPart
end
local function run(name, kind, frames, before, note, acts, y, after)
	T(`{kind} {name}`, function()
		local m, h, r = make(kind, y)
		local log, i, last = {}, 0, nil
		h.StateChanged:Connect(function(a, b)
			table.insert(log, `{i}:{a.Name}>{b.Name}`)
		end)
		h.Died:Connect(function()
			table.insert(log, `{i}:Died`)
		end)
		local function look()
			local s = note(h)
			if s ~= last then
				last = s
				table.insert(log, `{i}:{s}`)
			end
		end
		if before then
			before(m, h, r)
		end
		m.Parent = workspace
		look()
		if after then
			for _ = 1, 20 do
				task.wait()
			end
			look()
			after(m, h, r)
			look()
		end
		if acts and acts[0] then
			acts[0](m, h, r)
			look()
		end
		for k = 1, frames do
			i = k
			task.wait()
			look()
			if acts and acts[k] then
				table.insert(log, `{k} act`)
				acts[k](m, h, r)
				look()
			end
		end
		m:Destroy()
		return table.concat(log, " | ")
	end)
end
local function short(h)
	return `{h:GetState().Name} {h.FloorMaterial.Name}`
end
local function long(h)
	return `{short(h)} {h.Health}{if h.Jump then " jump" else ""}{if h.Sit then " sit" else ""}{if h.PlatformStand then " plat" else ""}`
end
task.wait(0.2)
for _, kind in { "R6", "R15" } do
	local function T(name, frames, before, after, y)
		run(name, kind, frames, before, short, nil, y, after)
	end
	T("new", 12)
	T("dead", 12, function(m, h) h.Health = 0 end)
	T("dead air", 12, function(m, h) h.Health = 0 end, nil, 240)
	T("jump", 12, function(m, h) h.Jump = true end)
	T("sit", 5, function(m, h) h.Sit = true end)
	T("platform", 5, function(m, h) h.PlatformStand = true end)
	T("machine off", 5, function(m, h) h.EvaluateStateMachine = false end)
	T("machine off, on", 200, function(m, h) h.EvaluateStateMachine = false end, function(m, h) h.EvaluateStateMachine = true end)
	T("machine off later", 5, nil, function(m, h) h.EvaluateStateMachine = false end)
	T("machine off anchored later", 5, function(m, h, r) r.Anchored = true h.EvaluateStateMachine = false end, function(m, h, r) h.EvaluateStateMachine = true end)
	T("nofall free", 30, function(m, h, r) r.Anchored = true h:SetStateEnabled(S.FallingDown, false) end, function(m, h, r) r.Anchored = false end)
	T("nofall enabled later", 5, function(m, h, r) r.Anchored = true h:SetStateEnabled(S.FallingDown, false) end, function(m, h, r) h:SetStateEnabled(S.FallingDown, true) end)
	T("anchored dead", 12, function(m, h, r) r.Anchored = true h.Health = 0 end)
	T("anchored sit", 5, function(m, h, r) r.Anchored = true h.Sit = true end)
	T("anchored platform nofall", 5, function(m, h, r) r.Anchored = true h.PlatformStand = true h:SetStateEnabled(S.FallingDown, false) end)
	T("Freefall twice", 14, nil, function(m, h) h:ChangeState(S.RunningNoPhysics) end, 290)
	for _, s in { "Freefall", "FallingDown", "GettingUp", "Ragdoll", "Physics", "PlatformStanding", "Seated", "Swimming", "Flying", "Climbing", "Landed", "Dead", "Jumping" } do
		for _, to in { "RunningNoPhysics", "StrafingNoPhysics", "None" } do
			T(`{s} to {to}`, 6, nil, function(_, h)
				h:ChangeState(S[s])
				task.wait()
				task.wait()
				h:ChangeState(S[to])
			end)
		end
	end
end
local function hp(x)
	return function(_, h)
		h.Health = x
	end
end
for _, kind in { "R6", "R15" } do
	local function T(name, frames, before, acts)
		run(name, kind, frames, before, long, acts)
	end
	T("dead in", 30, nil, { [0] = hp(0) })
	T("dead 1", 10, nil, { [1] = hp(0) })
	T("dead 2", 10, nil, { [2] = hp(0) })
	T("dead before, 50, 0", 20, hp(0), { [3] = hp(50), [6] = hp(0) })
	T("dead before, 0 again", 12, hp(0), { [3] = hp(0), [6] = function(m, h) h:TakeDamage(5) end })
	T("dead before, max", 12, hp(0), { [3] = function(m, h) h.MaxHealth = 50 end })
	T("dead before, long", 200, hp(0))
	T("dead before, neck", 12, hp(0), { [3] = function(m) m:BreakJoints() end })
	T("dead before, back in", 12, hp(0), { [3] = function(m) m.Parent = nil m.Parent = workspace end })
	T("dead before, state", 12, hp(0), { [3] = function(m, h) h:ChangeState(S.Freefall) end, [6] = function(m, h) h:ChangeState(S.Dead) end })
	T("negative", 6, hp(-5))
	T("dies, out and in", 20, nil, { [2] = hp(0), [6] = function(m) m.Parent = nil end, [8] = function(m) m.Parent = workspace end })
	T("dies out", 12, nil, { [2] = function(m, h) m.Parent = nil h.Health = 0 end, [4] = function(m) m.Parent = workspace end })
	T("machine off out", 12, function(m, h) h.EvaluateStateMachine = false h.Health = 0 end, { [3] = function(m, h) h.EvaluateStateMachine = true end })
	T("machine off, dies", 12, function(m, h) h.EvaluateStateMachine = false end, { [3] = hp(0), [6] = function(m, h) h.EvaluateStateMachine = true end })
	T("machine off, change", 12, nil, { [2] = function(m, h) h.EvaluateStateMachine = false end, [4] = function(m, h) h:ChangeState(S.Freefall) end, [6] = function(m, h) h:ChangeState(S.Running) end, [8] = function(m, h) h:ChangeState(S.Climbing) end, [10] = function(m, h) h.EvaluateStateMachine = true end })
	T("machine off, dead", 8, nil, { [2] = function(m, h) h.EvaluateStateMachine = false end, [4] = function(m, h) h:ChangeState(S.Dead) end })
	T("machine off, sit", 12, nil, { [2] = function(m, h) h.EvaluateStateMachine = false h.Sit = true end, [4] = function(m, h) h.Jump = true end, [6] = function(m, h) h.PlatformStand = true end, [8] = function(m, h) h.EvaluateStateMachine = true end })
	T("jump before", 8, function(m, h) h.Jump = true end, { [4] = function(m, h) h.Jump = true end })
	T("jump in", 8, nil, { [0] = function(m, h) h.Jump = true end })
	T("jump 1", 8, nil, { [1] = function(m, h) h.Jump = true end })
	T("jump 2", 8, nil, { [2] = function(m, h) h.Jump = true end })
	T("sit in", 5, nil, { [0] = function(m, h) h.Sit = true end })
	T("move in", 5, nil, { [0] = function(m, h) h:Move(V(1, 0, 0)) end })
	T("machine off falls", 60, function(m, h) h.EvaluateStateMachine = false end)
	T("dead state in", 8, nil, { [0] = function(m, h) h:ChangeState(S.Dead) end })
	T("neck out", 12, function(m) local t = m:FindFirstChild("UpperTorso") or m.Torso local j = t:FindFirstChild("Neck") or m.Head.Neck j:Destroy() end)
	T("neck in", 12, nil, { [0] = function(m) local t = m:FindFirstChild("UpperTorso") or m.Torso local j = t:FindFirstChild("Neck") or m.Head.Neck j:Destroy() end })
	T("jump sit", 9, nil, { [2] = function(m, h) h.Jump = true h.Sit = true end })
	T("jump plat", 9, nil, { [2] = function(m, h) h.Jump = true h.PlatformStand = true end })
	T("sit plat", 9, nil, { [2] = function(m, h) h.Sit = true h.PlatformStand = true end })
	T("all", 9, nil, { [2] = function(m, h) h.Sit = true h.PlatformStand = true h.Jump = true end })
	T("jump sit in", 9, nil, { [0] = function(m, h) h.Jump = true h.Sit = true end })
	T("sit plat before", 9, function(m, h) h.Sit = true h.PlatformStand = true end)
	T("sit nosit", 5, nil, { [0] = function(m, h) h:SetStateEnabled(S.Seated, false) h.Sit = true end })
	T("jump disabled in", 5, nil, { [0] = function(m, h) h:SetStateEnabled(S.Jumping, false) h.Jump = true end })
	T("change in", 8, nil, { [0] = function(m, h) h:ChangeState(S.Freefall) end })
	T("change platform in", 8, nil, { [0] = function(m, h) h:ChangeState(S.PlatformStanding) end })
	T("change running in", 4, nil, { [0] = function(m, h) h:ChangeState(S.Running) end })
	T("machine on, change off", 14, nil, { [2] = function(m, h) h:ChangeState(S.Physics) end, [5] = function(m, h) h.EvaluateStateMachine = false end, [7] = function(m, h) h:ChangeState(S.RunningNoPhysics) end, [9] = function(m, h) h:ChangeState(S.Running) end, [11] = function(m, h) h.EvaluateStateMachine = true end })
	T("machine off twice", 14, nil, { [2] = function(m, h) h.EvaluateStateMachine = false end, [5] = function(m, h) h:ChangeState(S.FallingDown) end, [6] = function(m, h) h:ChangeState(S.FallingDown) end, [7] = function(m, h) h:ChangeState(S.Jumping) h:ChangeState(S.Running) end, [8] = function(m, h) h.EvaluateStateMachine = false end, [9] = function(m, h) h:ChangeState(S.None) end, [10] = function(m) m.Parent = nil m.Parent = workspace end, [12] = function(m, h) h:ChangeState(S.Freefall) end })
	T("machine off dead on", 10, nil, { [2] = function(m, h) h.EvaluateStateMachine = false end, [4] = function(m, h) h:ChangeState(S.Dead) end, [6] = function(m, h) h.EvaluateStateMachine = true end })
	T("machine off, health", 10, nil, { [2] = function(m, h) h.EvaluateStateMachine = false end, [4] = function(m, h) h.Health = 0 end, [6] = function(m, h) h.EvaluateStateMachine = true end })
	T("machine off, neck", 10, nil, { [2] = function(m, h) h.EvaluateStateMachine = false end, [4] = function(m, h) m:BreakJoints() end, [6] = function(m, h) h.EvaluateStateMachine = true end })
	T("machine off, neck gone", 10, nil, { [2] = function(m, h) h.EvaluateStateMachine = false end, [4] = function(m, h) m.Head.Parent = nil end, [6] = function(m, h) h.EvaluateStateMachine = true end })
	T("anchored machine off change", 10, function(m, h, r) r.Anchored = true end, { [2] = function(m, h) h.EvaluateStateMachine = false end, [4] = function(m, h) h:ChangeState(S.Freefall) end, [6] = function(m, h) h.EvaluateStateMachine = true end })
end
base:Destroy()
