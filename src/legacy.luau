-- Deprecated members that games still call, on top of the members that replaced them.
-- What the reference leaves open follows Studio's answers on 2026-12-22.
return function(host, env, heartbeat)
	local method, property, event = host.method, host.property, host.event

	---- GUI tweens
	-- A tween of an object's Position or Size. An object has one of each at a time: a
	-- second is refused unless it overrides. TweenSizeAndPosition starts both, which end
	-- on their own but share one callback, called once: Completed when the last ends,
	-- Canceled when either is overridden. A tween goes on while its object is out of the
	-- DataModel, and then ends without its callback.
	do
		local running, connection = {}, nil
		local TweenService = game:GetService("TweenService")
		local function find(obj, key)
			for i, t in running do
				if t.obj == obj and t.key == key then
					return t, i
				end
			end
			return nil
		end
		local function report(group, status)
			if not group.reported then
				group.reported = true
				if group.callback then
					env.task.spawn(group.callback, status)
				end
			end
		end
		local function step(dt)
			for _, t in table.clone(running) do
				local at = table.find(running, t)
				if not at then
					continue
				end
				t.elapsed += dt
				local x = if t.time > 0 then math.min(1, t.elapsed / t.time) else 1
				t.obj[t.key] = if x >= 1 then t.goal else t.from:Lerp(t.goal, TweenService:GetValue(x, t.style, t.direction))
				if x >= 1 then
					table.remove(running, at)
					t.group.left -= 1
					if t.group.left == 0 and t.obj:FindFirstAncestorOfClass("DataModel") then
						report(t.group, Enum.TweenStatus.Completed)
					end
				end
			end
			if #running == 0 and connection then
				connection:Disconnect()
				connection = nil
			end
		end
		local function start(obj, goals, direction, style, time, override, callback)
			if not obj:FindFirstAncestorOfClass("DataModel") then
				error("Can only tween objects in the workspace", 0)
			end
			for _, goal in goals do
				if not override and find(obj, goal[1]) then
					return false
				end
			end
			local group = { callback = callback, left = #goals }
			for _, goal in goals do
				local old, i = find(obj, goal[1])
				if old then
					table.remove(running, i)
					report(old.group, Enum.TweenStatus.Canceled)
				end
				table.insert(running, {
					obj = obj,
					key = goal[1],
					from = obj[goal[1]],
					goal = goal[2],
					direction = direction or Enum.EasingDirection.Out,
					style = style or Enum.EasingStyle.Quad,
					time = time or 1,
					elapsed = 0,
					group = group,
				})
			end
			connection = connection or heartbeat:Connect(step)
			return true
		end
		method("GuiObject", "TweenPosition", function(obj, position, ...)
			return start(obj, { { "Position", position } }, ...)
		end)
		method("GuiObject", "TweenSize", function(obj, size, ...)
			return start(obj, { { "Size", size } }, ...)
		end)
		method("GuiObject", "TweenSizeAndPosition", function(obj, size, position, ...)
			return start(obj, { { "Size", size }, { "Position", position } }, ...)
		end)
	end

	---- Characters
	-- The Animator that loads the track is made when there is none.
	for _, class in { "Humanoid", "AnimationController" } do
		method(class, "LoadAnimation", function(o, animation)
			if animation == nil or not animation:IsA("Animation") then
				error("LoadAnimation requires an Animation object", 0)
			end
			local animator = o:FindFirstChildOfClass("Animator")
			if not animator then
				animator = Instance.new("Animator")
				animator.Parent = o
			end
			return animator:LoadAnimation(animation)
		end)
	end
	-- The unfinished status library: Studio adds none, and none of its events fires.
	for _, name in
		{ "AddStatus", "AddCustomStatus", "HasStatus", "HasCustomStatus", "RemoveStatus", "RemoveCustomStatus" }
	do
		method("Humanoid", name, function()
			return false
		end)
	end
	method("Humanoid", "GetStatuses", function()
		return {}
	end)
	for _, name in { "StatusAdded", "StatusRemoved", "CustomStatusAdded", "CustomStatusRemoved" } do
		property("Humanoid", name, function(h)
			return event(h, name)
		end)
	end

	---- Old names of methods and events that work the same
	for class, names in {
		Humanoid = {
			ApplyDescription = "ApplyDescriptionAsync",
			ApplyDescriptionReset = "ApplyDescriptionResetAsync",
			PlayEmote = "PlayEmoteAsync",
		},
		Players = {
			CreateHumanoidModelFromUserId = "CreateHumanoidModelFromUserIdAsync",
			GetHumanoidDescriptionFromOutfitId = "GetHumanoidDescriptionFromOutfitIdAsync",
			GetHumanoidDescriptionFromUserId = "GetHumanoidDescriptionFromUserIdAsync",
		},
	} do
		for old, current in names do
			method(class, old, function(o, ...)
				return o[current](o, ...)
			end)
		end
	end
end
