-- ProximityPrompts: which ones a client shows, and pressing them, as Studio playtests on
-- 2026-12-22 showed.
return function(host, env)
	local method, headless = host.method, env.headless
	local Exclusivity, InputType = Enum.ProximityPromptExclusivity, Enum.ProximityPromptInputType
	-- Shown and held prompts, per player.
	local views = {}
	local function place(prompt)
		local source = prompt.Parent
		if source == nil then
			return nil
		elseif source:IsA("Attachment") then
			return source.WorldPosition
		elseif source:IsA("BasePart") then
			return source.Position
		elseif source:IsA("Model") and source.PrimaryPart then
			return source.PrimaryPart.Position
		end
		return nil
	end
	-- The distance from the player's character to an enabled prompt in the Workspace.
	local function distance(prompt, player)
		local world = prompt:FindFirstAncestorOfClass("DataModel")
		local at = world and place(prompt)
		if
			not at
			or not prompt.Enabled
			or not world:GetService("ProximityPromptService").Enabled
			or not prompt:IsDescendantOf(world:GetService("Workspace"))
		then
			return nil
		end
		local character = player.Character
		local root = character and (character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart)
		if root then
			return (root.Position - at).Magnitude, at
		end
		return nil
	end
	local function reachable(prompt, player)
		local d = player.Parent ~= nil and distance(prompt, player)
		return d and not (d > prompt.MaxActivationDistance)
	end
	-- Presses. The client decides: the prompt fires there, then its service, and the
	-- server hears the same a trip later without checking anything. HoldDuration is
	-- read as the hold goes on, and the hold ends before the prompt triggers.
	local function tell(hold, key, serviceKey)
		local player, prompt, copy = hold.player, hold.prompt, hold.copy
		fired = true
		if copy then
			host.onClient(player, function()
				local world = headless.clientGame(player)
				local me = host.clientCopy(player, player)
				copy[key]:fire(me)
				world:GetService("ProximityPromptService")[serviceKey]:fire(copy, me)
			end)
		end
		if prompt then
			host.onServer(function()
				host.later(function()
					prompt[key]:fire(player)
					env.game:GetService("ProximityPromptService")[serviceKey]:fire(prompt, player)
				end)
			end)
		end
	end
	local watch, fired
	local function viewOf(player)
		local view = views[player]
		if not view then
			view = { states = {}, order = {}, marks = {}, holds = {}, taken = {}, prompts = {} }
			views[player] = view
		end
		return view
	end
	local function check(hold)
		local target = hold.copy or hold.prompt
		if not hold.timed or host.clock() - hold.start < target.HoldDuration - 1e-6 or target.HoldDuration ~= target.HoldDuration then
			return
		end
		hold.timed, hold.triggered = false, true
		tell(hold, "PromptButtonHoldEnded", "PromptButtonHoldEnded")
		tell(hold, "Triggered", "PromptTriggered")
	end
	-- `target` is the client's copy, or the server's prompt for a player without one.
	local function release(player, target)
		local view = viewOf(player)
		local hold = view.holds[target]
		if not hold then
			return
		end
		view.holds[target] = nil
		if hold.timed then
			tell(hold, "PromptButtonHoldEnded", "PromptButtonHoldEnded")
		end
		if hold.triggered then
			tell(hold, "TriggerEnded", "PromptTriggerEnded")
		end
	end
	local function press(player, target, copy, prompt)
		local view = viewOf(player)
		if view.holds[target] then
			return nil
		end
		watch()
		local hold = { player = player, copy = copy, prompt = prompt, start = host.clock(), timed = target.HoldDuration ~= 0 }
		view.holds[target] = hold
		if hold.timed then
			tell(hold, "PromptButtonHoldBegan", "PromptButtonHoldBegan")
			if target.HoldDuration < 0 then
				check(hold)
			end
		else
			hold.triggered = true
			tell(hold, "Triggered", "PromptTriggered")
		end
		return hold
	end
	-- InputHoldBegin works on a prompt the client shows, and does nothing on the
	-- server.
	for key, down in { InputHoldBegin = true, InputHoldEnd = false } do
		method("ProximityPrompt", key, function(copy)
			local world = copy:FindFirstAncestorOfClass("DataModel")
			local me = world and world:GetService("Players").LocalPlayer
			local player = me and host.original(me)
			if not player then
				return
			elseif not down then
				release(player, copy)
			else
				if viewOf(player).states[copy] then
					press(player, copy, copy, host.original(copy))
				end
			end
		end)
	end
	-- Presses a prompt for a player and releases it once triggered, or with
	-- `down`, only presses (true) or releases (false) it.
	function headless.prompt(player, prompt, down)
		assert(player.Parent == env.game.Players and prompt:IsA("ProximityPrompt"), "Invalid interaction")
		host.active(player)
		local copy = host.clientCopy(player, prompt)
		local target = copy or prompt
		if down == false then
			release(player, target)
			return
		end
		assert(
			prompt.Enabled
				and env.game:GetService("ProximityPromptService").Enabled
				and prompt:IsDescendantOf(env.workspace)
				and place(prompt),
			"Invalid interaction"
		)
		assert(reachable(prompt, player), "Out of range")
		local hold = press(player, target, copy, prompt)
		if down == nil and hold then
			while viewOf(player).holds[target] == hold and not hold.triggered do
				env.task.wait()
			end
			release(player, target)
		end
	end
	-- A key press goes to the shown prompts it belongs to before context actions, and
	-- returns true when one took it.
	function host.promptKey(player, data, down)
		local view = views[player]
		if not view then
			return false
		elseif not down then
			local taken = view.taken[data.KeyCode]
			view.taken[data.KeyCode] = nil
			for _, copy in taken or {} do
				release(player, copy)
			end
			return taken ~= nil
		end
		local taken
		for _, copy in view.order do
			local kind = view.states[copy]
			local key = kind == InputType.Gamepad and copy.GamepadKeyCode or kind == InputType.Keyboard and copy.KeyboardKeyCode
			if key == data.KeyCode then
				taken = taken or {}
				table.insert(taken, copy)
			end
		end
		view.taken[data.KeyCode] = taken
		for _, copy in taken or {} do
			press(player, copy, copy, host.original(copy))
		end
		return taken ~= nil
	end
	local function kindOf(input)
		local last = input:GetLastInputType()
		if last.Name:match("^Gamepad") or (input.GamepadEnabled and not input.KeyboardEnabled) then
			return InputType.Gamepad
		elseif input.TouchEnabled and not input.KeyboardEnabled then
			return InputType.Touch
		end
		return InputType.Keyboard
	end
	-- Whether nothing opaque stands between the camera and the prompt. The player's
	-- character, what the prompt belongs to, and fully transparent parts do not count.
	local function seen(world, camera, prompt, at, character)
		local source = prompt.Parent
		while source:IsA("Attachment") and source.Parent do
			source = source.Parent
		end
		local params = env.RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = if character then { source, character } else { source }
		local origin = camera.CFrame.Position
		while true do
			local hit = world:Raycast(origin, at - origin, params)
			if not hit then
				return true
			elseif hit.Instance:IsA("Terrain") or hit.Instance.Transparency < 1 then
				return false
			end
			params:AddToFilter(hit.Instance)
		end
	end
	-- Shows or hides a prompt (with `kind`, its input type) or an indicator.
	local function change(player, prompt, what, shown, kind)
		fired = true
		host.onClient(player, function()
			local service = headless.clientGame(player):GetService("ProximityPromptService")
			local name = what .. (if shown then "Shown" else "Hidden")
			if kind then
				service[name]:fire(prompt, kind)
				prompt[name]:fire(kind)
			else
				service[name]:fire(prompt)
				prompt[name]:fire()
			end
		end)
	end
	-- A client shows the prompts within MaxActivationDistance of its character, and
	-- indicators for those farther away but within MaxIndicatorDistance. In Play they
	-- must also be on its screen, prompts in sight of the camera, and the closest to
	-- the middle of the screen come first; without Play, where the camera does not
	-- follow the character, the closest to the character. AlwaysShow prompts go first,
	-- then one OnePerButton prompt per key, then one OneGlobally prompt, up to
	-- MaxPromptsVisible, where a negative number is no limit.
	local function refresh(player, view)
		local workspace = view.workspace
		local world = workspace.Parent
		local me = host.clientCopy(player, player)
		local service = world:GetService("ProximityPromptService")
		local camera = host.playing and workspace.CurrentCamera
		local near = {}
		-- Every prompt is looked at from the same place.
		local character = me and service.Enabled and me.Character
		local from = character and (character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart)
		from = from and from.Position
		for prompt, order in view.prompts do
			local d, at
			if from and prompt.Enabled then
				at = place(prompt)
				d = if at and prompt:IsDescendantOf(workspace) then (from - at).Magnitude else nil
			end
			if not d then
				continue
			end
			local indicator = d > prompt.MaxActivationDistance
			if indicator and not (d <= prompt.MaxIndicatorDistance) then
				continue
			end
			local rank = d
			if camera then
				-- Studio measures from the corner below the top bar, but to the middle
				-- of the whole viewport.
				local screen, view = camera:WorldToScreenPoint(at), camera.ViewportSize
				if screen.Z <= 0 or screen.X < 0 or screen.Y < 0 or screen.X > view.X or screen.Y > view.Y then
					continue
				end
				rank = (Vector2.new(screen.X, screen.Y) - view / 2).Magnitude
				if not indicator and prompt.RequiresLineOfSight and not seen(workspace, camera, prompt, at, me.Character) then
					continue
				end
			end
			table.insert(near, { prompt = prompt, rank = rank, indicator = indicator, order = order })
		end
		table.sort(near, function(a, b)
			if a.rank ~= b.rank then
				return a.rank < b.rank
			end
			return a.order < b.order
		end)
		local states, order, marks, cut = {}, {}, {}, {}
		if near[1] then
			local kind = kindOf(world:GetService("UserInputService"))
			local list, buttons, global, keys = {}, {}, nil, {}
			local indicators = service.MaxIndicatorsVisible
			for _, entry in near do
				local prompt = entry.prompt
				if entry.indicator then
					if #marks < indicators then
						table.insert(marks, prompt)
					end
				elseif prompt.Exclusivity == Exclusivity.AlwaysShow then
					table.insert(list, prompt)
				elseif prompt.Exclusivity == Exclusivity.OneGlobally then
					global = global or prompt
				else
					local key = if kind == InputType.Gamepad then prompt.GamepadKeyCode else prompt.KeyboardKeyCode
					if not keys[key] then
						keys[key] = true
						table.insert(buttons, prompt)
					end
				end
			end
			table.move(buttons, 1, #buttons, #list + 1, list)
			table.insert(list, global)
			local most = service.MaxPromptsVisible
			for i, prompt in list do
				if most < 0 or i <= most then
					states[prompt] = kind
					table.insert(order, prompt)
				else
					table.insert(cut, 1, prompt)
				end
			end
		end
		local oldStates, oldOrder, oldMarks = view.states, view.order, view.marks
		view.states, view.order, view.marks = states, order, marks
		-- Those that MaxPromptsVisible leaves out go first, the last of them before others.
		table.move(oldOrder, 1, #oldOrder, #cut + 1, cut)
		for i, prompt in cut do
			if table.find(cut, prompt) == i and oldStates[prompt] and states[prompt] ~= oldStates[prompt] then
				release(player, prompt)
				change(player, prompt, "Prompt", false)
			end
		end
		for _, prompt in order do
			if states[prompt] ~= oldStates[prompt] then
				change(player, prompt, "Prompt", true, states[prompt])
			end
		end
		for _, prompt in oldMarks do
			if not table.find(marks, prompt) then
				change(player, prompt, "Indicator", false)
			end
		end
		for _, prompt in marks do
			if not table.find(oldMarks, prompt) then
				change(player, prompt, "Indicator", true)
			end
		end
	end
	-- The prompts are checked between the threads a frame resumes and its Heartbeat,
	-- once a client exists or a prompt is held, so that other tests keep jumping the
	-- virtual clock between waits.
	local started = false
	local function follow(player, workspace)
		local view = viewOf(player)
		if view.workspace == workspace then
			return view
		end
		view.workspace, view.prompts, view.states, view.order, view.marks = workspace, {}, {}, {}, {}
		local count = 0
		local function add(obj)
			if obj:IsA("ProximityPrompt") then
				count += 1
				view.prompts[obj] = count
			end
		end
		for _, obj in workspace:GetDescendants() do
			add(obj)
		end
		workspace.DescendantAdded:Connect(add)
		-- A prompt that leaves the Workspace hides at once and drops its hold.
		workspace.DescendantRemoving:Connect(function(obj, stays)
			if view.prompts[obj] and view.workspace == workspace and not stays then
				view.prompts[obj] = nil
				view.holds[obj] = nil
				local mark = table.find(view.marks, obj)
				if view.states[obj] then
					view.states[obj] = nil
					change(player, obj, "Prompt", false)
				elseif mark then
					table.remove(view.marks, mark)
					change(player, obj, "Indicator", false)
				end
			end
		end)
		return view
	end
	local function step()
		local busy = started
		fired = false
		for player, view in views do
			if player.Parent == nil then
				views[player] = nil
				continue
			end
			for target, hold in table.clone(view.holds) do
				busy = true
				if view.states[target] == nil and not reachable(target, if hold.copy then host.clientCopy(player, player) else player) then
					release(player, target)
				else
					check(hold)
				end
			end
		end
		if started then
			for _, player in env.game:GetService("Players"):GetPlayers() do
				local workspace = host.clientCopy(player, env.workspace)
				if workspace then
					local view = follow(player, workspace)
					if next(view.prompts) or view.order[1] or view.marks[1] then
						refresh(player, view)
					end
				end
			end
		end
		if not busy then
			host.phases.ahead = nil
		end
		return fired
	end
	function watch()
		host.phases.ahead = step
	end
	function host.clientStarted()
		if not started then
			started, host.anyClient = true, true
			host.watchOrientation()
			watch()
		end
	end
	for class, names in {
		ProximityPrompt = { "PromptShown", "PromptHidden", "IndicatorShown", "IndicatorHidden" },
		ProximityPromptService = {
			"PromptShown",
			"PromptHidden",
			"IndicatorShown",
			"IndicatorHidden",
			"PromptTriggerEnded",
		},
	} do
		for _, key in names do
			host.property(class, key, function(o)
				return host.event(o, key)
			end)
		end
	end
end
