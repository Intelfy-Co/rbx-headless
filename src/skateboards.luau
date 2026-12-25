-- SkateboardPlatforms, their riders and their controllers, as measured in Studio on
-- 2026-12-25. A humanoid that stands on one is joined to it by a PlatformMotor6D and
-- goes into PlatformStanding. On the rider's own client the board gets a
-- SkateboardController, which hears W, A, S and D. It drives nothing itself: a script
-- copies its axes to the board's Throttle and Steer, as skateboard gear always did.
return function(host, env)
	local up, task = Vector3.yAxis, env.task
	local dyn = host.dyn
	-- Forwards a board is pushed until it goes TOP studs a second. Backwards only brakes
	-- one that goes forwards.
	local PUSH, BRAKE, TOP = 2000, 3000, 40
	-- It turns at up to TURN radians a second, which it reaches this much faster each
	-- second, and slower with nobody on it. The torque is so much for each radian a
	-- second it is off, up to one, and none once that is lost.
	local TURN, RIDDEN, EMPTY = 2.5, 1.2, 0.3
	local GRIP, LOST = 25000, 2.7
	-- What rights a ridden board, for each radian it leans.
	local RIGHT = 8800
	local EVENTS = { "Equipped", "Unequipped", "MoveStateChanged", "equipped", "unequipped" }
	for _, name in EVENTS do
		host.property("SkateboardPlatform", name, function(o)
			return host.event(o, name)
		end)
	end
	host.property("SkateboardController", "AxisChanged", function(o)
		return host.event(o, "AxisChanged")
	end)

	-- What each board is doing: its rider, their joint, and the turn it is after.
	local boards = host.byObject()
	local function stateOf(board)
		local s = boards[board]
		if not s then
			s = { turn = 0, move = Enum.MoveState.Stopped }
			host.keep(boards, board, s)
		end
		return s
	end
	-- A script hears of neither of these through Changed.
	local controlled = host.byObject()
	host.derive("SkateboardPlatform", {
		ControllingHumanoid = {
			function(o)
				local board = host.original and host.original(o) or o
				local s = boards[board]
				local rider = s and s.rider
				if rider and board ~= o then
					local c = host.contextOf(o)
					rider = if c.gone then nil else c.forward[rider]
				end
				return rider
			end,
		},
		Controller = {
			function(o)
				return controlled[o] or nil
			end,
		},
	})
	-- Boards that a script or a rider drives.
	local moving = {}
	local function drives(board)
		moving[board] = true
		if dyn.wake then
			dyn.wake()
		end
	end
	-- The board as whoever simulates it has it, whose Throttle and Steer count.
	local function driver(board)
		return host.ownerMover(board, board)
	end

	---- Riding
	-- On its rider's client a board has a controller, one for as long as the client plays.
	local controllers = host.byObject()
	local function mine(board, h)
		local player = host.playerOf(h.Parent)
		local copy = player and host.clientCopy and host.clientCopy(player, board)
		return copy ~= board and copy or nil, player
	end
	local function equip(board, h)
		local copy, player = mine(board, h)
		-- Studio's console says that both have to be children of a Model, and the Workspace
		-- does not count as one.
		if not copy or board.Parent.ClassName ~= "Model" or h.Parent.ClassName ~= "Model" then
			return
		end
		host.onCopy(copy, function()
			local service = copy:FindFirstAncestorOfClass("DataModel"):GetService("ControllerService")
			local controller = controllers[service]
			if not controller then
				controller = Instance.new("SkateboardController")
				host.keep(controllers, service, controller)
			end
			controller.Parent = service
			-- The joint is there when the events fire, and gone when they fire again.
			while boards[board].rider == h and not copy:FindFirstChild("PlatformMotor6D") do
				task.wait()
			end
			if boards[board].rider ~= h then
				return
			end
			host.keep(controlled, copy, controller)
			local rider = host.clientCopy(player, h)
			for _, name in { "equipped", "Equipped" } do
				host.event(copy, name):fire(rider, controller)
			end
		end)
	end
	local function unequip(board, h)
		local copy, player = mine(board, h)
		if copy and controlled[copy] then
			host.onCopy(copy, function()
				controlled[copy].Parent = nil
				host.keep(controlled, copy, nil)
				while copy:FindFirstChild("PlatformMotor6D") do
					task.wait()
				end
				local rider = host.clientCopy(player, h)
				for _, name in { "unequipped", "Unequipped" } do
					host.event(copy, name):fire(rider)
				end
				copy.Throttle, copy.Steer = 0, 0
			end)
		end
	end
	-- Lets the rider go. For three seconds nobody gets on that board, and those who are on
	-- it by then have to step on it again.
	local function leave(h, r)
		local board = r.board
		r.board = nil
		local s = stateOf(board)
		local joint = s.joint
		s.rider, s.joint = nil, nil
		if not host.isDestroyed(board) then
			unequip(board, h)
		end
		if joint and joint.Parent then
			joint:Destroy()
		end
		s.left = env.time()
	end
	local function told(board, s, now)
		local before = s.move
		if now ~= before then
			s.move = now
			host.event(board, "MoveStateChanged"):fire(now, before)
			for _, copy in host.replicas(board) do
				host.onCopy(copy, function()
					host.event(copy, "MoveStateChanged"):fire(now, before)
				end)
			end
		end
	end
	local PLATFORM = Enum.HumanoidStateType.PlatformStanding
	local boarding = {}
	-- Each frame of a humanoid that rides.
	function boarding.ride(h, r)
		local board = r.board
		local s = stateOf(board)
		local joint = s.joint
		if
			host.isDestroyed(h)
			or not h.Parent
			or r.state ~= PLATFORM and not s.fresh
			or joint.Parent ~= board
			or not (joint.Part1 and joint.Part1.Parent)
			or not board:FindFirstAncestorOfClass("Workspace")
		then
			return leave(h, r)
		end
		s.fresh = nil
		if host.isGrounded(board) then
			return
		end
		local own = driver(board)
		local v = board.AssemblyLinearVelocity
		told(
			board,
			s,
			if own.Throttle > 0
				then Enum.MoveState.Pushing
				elseif own.Throttle < 0 then Enum.MoveState.Stopping
				elseif math.abs(v:Dot(board.CFrame.LookVector)) > 0.999 then Enum.MoveState.Coasting
				else Enum.MoveState.Stopped
		)
	end
	boarding.leave = leave
	-- A humanoid whose floor is a board without a rider gets on it.
	function boarding.touch(h, r)
		local board = r.floorPart
		local before = r.lastFloor
		r.lastFloor = board
		if board == before or not board or board.ClassName ~= "SkateboardPlatform" or r.board or h.PlatformStand or not board.CanCollide then
			return
		end
		local s = stateOf(board)
		local model = h.Parent
		local torso = model:FindFirstChild("UpperTorso") or model:FindFirstChild("Torso")
		if s.rider or not torso or board:IsDescendantOf(model) or (s.left and env.time() - s.left < 3) then
			return
		end
		s.rider, s.fresh, r.board = h, true, board
		drives(board)
		equip(board, h)
		local joint = Instance.new("Motor6D")
		joint.Name = "PlatformMotor6D"
		joint.C0 = CFrame.new(0, board.Size.Y / 2, 0, 1, 0, -0, 0, 0, 1, 0, -1, -0)
		joint.C1 = CFrame.new(0, -3, 0, 1, 0, -0, 0, 0, 1, 0, -1, -0)
		joint.Part0, joint.Part1 = board, torso
		s.joint = joint
		joint.Parent = board
		h.PlatformStand = true
	end
	host.boards = boarding

	---- Axes
	local K = Enum.KeyCode
	local AXES = { [K.W] = { "Throttle", 1 }, [K.S] = { "Throttle", -1 }, [K.D] = { "Steer", 1 }, [K.A] = { "Steer", -1 } }
	local held = host.byObject()
	function host.controllerKey(world, key, down)
		local axis = AXES[key]
		local controller = axis and controllers[world:GetService("ControllerService")]
		if not controller or not controller.Parent then
			return
		end
		local keys = held[controller] or {}
		host.keep(held, controller, keys)
		keys[key] = down or nil
		local value = 0
		for each, spec in AXES do
			if spec[1] == axis[1] and keys[each] then
				value += spec[2]
			end
		end
		local was = controller[axis[1]]
		if was ~= value then
			host.rawSet(controller, axis[1], value)
			host.announce(controller, axis[1], value, was)
			host.event(controller, "AxisChanged"):fire(axis[1])
		end
	end

	---- Forces
	-- The assembly's moment of inertia about an axis through its center of mass, with
	-- every part as a box.
	local function about(board, axis)
		local center, sum = board.AssemblyCenterOfMass, 0
		for _, p in host.assemblyParts(board) do
			local mass = p.Mass
			local arm = (p.CenterOfMass and p.CFrame * p.CenterOfMass or p.Position) - center
			local l, size = p.CFrame:VectorToObjectSpace(axis), p.Size
			local x, y, z = size.X * size.X, size.Y * size.Y, size.Z * size.Z
			sum += mass * (axis:Cross(arm).Magnitude ^ 2 + (l.X * l.X * (y + z) + l.Y * l.Y * (x + z) + l.Z * l.Z * (x + y)) / 12)
		end
		return math.max(sum, 1e-3)
	end
	host.watchChanges(function(o)
		if not host.isDestroyed(o) then
			drives(host.original and host.original(o) or o)
		end
	end, { Throttle = true, Steer = true }, function(class)
		return class == "SkateboardPlatform"
	end)
	table.insert(dyn.actuators, function(dt)
		for board in moving do
			if host.isDestroyed(board) then
				moving[board] = nil
				continue
			end
			local body, v, w = dyn.body(board)
			if not body then
				continue
			end
			local s, own = stateOf(board), driver(board)
			local cf = board.CFrame
			local ahead = cf.LookVector
			local speed = v:Dot(ahead)
			if own.Throttle > 0 and speed < TOP then
				dyn.push(board, ahead * PUSH)
			elseif own.Throttle < 0 and speed > 0.1 then
				dyn.push(board, ahead * -BRAKE)
			end
			-- The turn it is after changes little by little, and the torque follows it.
			local goal = -TURN * math.clamp(own.Steer, -1, 1)
			local rate = (if s.rider then RIDDEN else EMPTY) * dt
			-- A turn the other way starts from none.
			if goal * s.turn < 0 then
				s.turn = 0
			end
			s.turn += math.clamp(goal - s.turn, -rate, rate)
			local top = cf.UpVector
			local off = s.turn - w:Dot(top)
			local torque = Vector3.zero
			if s.turn ~= 0 and math.abs(off) < LOST and math.abs(off) > 1e-5 then
				-- Never past it in one step: a light board only shakes in Studio.
				local gain = math.min(1, GRIP * dt / about(board, top))
				dyn.drive(board, v, w + top * (math.clamp(off, -1, 1) * gain))
			end
			if s.rider then
				local lean = top:Cross(up)
				local size = lean.Magnitude
				if size > 1e-4 then
					torque += lean * (RIGHT * math.atan2(size, top:Dot(up)) / size)
				end
			end
			if torque ~= Vector3.zero then
				dyn.turn(board, torque)
			end
		end
	end)
end
