-- Wait for tasks started by the test itself. Background loops started by game
-- modules (such as autosave) run only while the test is alive.
return function()
	local now, frame = 0, 1 / 60
	local task, queue, cancelled = {}, {}, setmetatable({}, { __mode = "k" })
	local failure
	local owners = setmetatable({}, { __mode = "k" })
	local current, phases
	local function within(owner, fn, ...)
		local old = current
		current = owner
		local results = table.pack(pcall(fn, ...))
		current = old
		if not results[1] then
			error(results[2], 2)
		end
		return table.unpack(results, 2, results.n)
	end
	local function threadOf(fn)
		if type(fn) == "thread" then
			return fn
		end
		local co = coroutine.create(fn)
		owners[co] = current
		if phases.created then
			phases.created(co)
		end
		return co
	end

	-- A thread started by invoke reports its end only when the scheduler
	-- resumes it to completion, as Roblox returns a remote callback's values
	-- only to the engine. A plain coroutine.resume gets them instead.
	local finishers = setmetatable({}, { __mode = "k" })
	local function resume(co, ...)
		if cancelled[co] or (owners[co] and owners[co].gone) then
			return
		end
		local old = current
		current = owners[co]
		local result = table.pack(coroutine.resume(co, ...))
		current = old
		if phases.settled and coroutine.status(co) == "dead" then
			phases.settled(co, result)
		end
		local finish = finishers[co]
		if finish and coroutine.status(co) == "dead" then
			finishers[co] = nil
			finish(table.unpack(result, 1, result.n))
		elseif not result[1] then
			-- onError reports the error and returns true when the run goes on.
			local trace = debug.traceback(co)
			if phases.translate then
				result[2] = phases.translate(result[2])
			end
			local goesOn = phases.onError and phases.onError(result[2], trace, co, owners[co])
			if not goesOn and not failure then
				failure = tostring(result[2]) .. "\n" .. trace
			end
		end
	end
	local function invoke(fn, finish, ...)
		local co = threadOf(fn)
		finishers[co] = finish
		resume(co, ...)
	end

	local function schedule(co, at, args)
		local i = #queue + 1
		while i > 1 and queue[i - 1].at > at do
			i -= 1
		end
		table.insert(queue, i, { co = co, at = at, args = args })
		return co
	end

	-- Argument errors name the script that called the library function.
	local function argument(n, name, want, got, level)
		error(`invalid argument #{n} to '{name}' ({want} expected{if got then `, got {got}` else ""})`, level or 4)
	end
	local function runnable(n, name, fn)
		if type(fn) ~= "function" and type(fn) ~= "thread" then
			argument(n, name, "function or thread", nil, 5)
		end
	end
	local CHECKS = {
		spawn = function(fn)
			runnable(1, "spawn", fn)
		end,
		defer = function(fn)
			runnable(1, "defer", fn)
		end,
		delay = function(seconds, fn)
			runnable(2, "delay", fn)
			if seconds ~= nil and not tonumber(seconds) then
				argument(1, "delay", "number", typeof(seconds))
			end
		end,
		wait = function(seconds)
			if seconds ~= nil and not tonumber(seconds) then
				argument(1, "wait", "number", typeof(seconds))
			end
		end,
		cancel = function(...)
			if select("#", ...) == 0 then
				error("missing argument #1 to 'cancel' (thread expected)", 3)
			elseif type((...)) ~= "thread" then
				argument(1, "cancel", "thread", typeof((...)))
			end
		end,
	}
	function task.spawn(fn, ...)
		local co = threadOf(fn)
		resume(co, ...)
		return co
	end
	function task.defer(fn, ...)
		return schedule(threadOf(fn), now, table.pack(...))
	end
	function task.delay(seconds, fn, ...)
		return schedule(threadOf(fn), now + math.max(frame, tonumber(seconds) or 0), table.pack(...))
	end
	function task.cancel(co)
		cancelled[co] = true
		coroutine.close(co)
		if phases.settled then
			phases.settled(co)
		end
	end
	-- Parallel Luau phases. A thread marked parallel runs desynchronized until it
	-- synchronizes. Switching phase resumes the thread at the next resumption point
	-- of the same frame. Only an Actor's task library may switch; see server.luau.
	local parallel = setmetatable({}, { __mode = "k" })
	local function switch(toParallel)
		local co = coroutine.running()
		if (parallel[co] == true) == toParallel then
			return
		end
		parallel[co] = toParallel or nil
		schedule(co, now, table.pack())
		coroutine.yield()
	end
	phases = {
		-- The coroutines in a parallel phase.
		desynced = parallel,
		desynchronize = function()
			switch(true)
		end,
		synchronize = function()
			switch(false)
		end,
		inParallel = function()
			return parallel[coroutine.running()] == true
		end,
		inActor = function()
			return false
		end,
	}
	for _, name in { "desynchronize", "synchronize" } do
		task[name] = function()
			error(`task.{name} can only be called from a script that is a descendant of an Actor`, 2)
		end
	end
	local function sleep(seconds)
		local start = now
		schedule(coroutine.running(), now + seconds, table.pack())
		coroutine.yield()
		return now - start
	end

	function task.wait(seconds)
		return sleep(math.max(frame, tonumber(seconds) or 0))
	end

	-- A limit lets post hold that many events until a listener connects. Held
	-- events go to the earliest connected listener only, as in Roblox. An
	-- event posted while held ones still wait reaches every listener, after them.
	-- Signals and connections are told from other tables by these metatables.
	local Signal = {
		__tostring = function(s)
			return "Signal " .. (rawget(s, "name") or "Event")
		end,
		__index = function(s, k)
			if k == "connect" or k == "wait" then
				return s[if k == "connect" then "Connect" else "Wait"]
			elseif k == "name" then
				return nil
			end
			error(`{tostring(k)} is not a valid member of RBXScriptSignal`, 0)
		end,
	}
	local Connection = {
		__tostring = function()
			return "Connection"
		end,
		__index = function(c, k)
			if k == "disconnect" then
				return c.Disconnect
			elseif k == "connected" then
				return c.Connected
			elseif k == "owner" then
				return nil
			end
			error(`{tostring(k)} is not a valid member of RBXScriptConnection`, 0)
		end,
	}
	phases.Signal, phases.Connection = Signal, Connection
	-- Connecting something that is no function logs an error in Roblox and gives a
	-- connection that never was; the script goes on.
	local function refused()
		phases.logError("Attempt to connect failed: Passed value is not a function", current)
		return setmetatable({ Connected = false, Disconnect = function() end }, Connection)
	end
	local function signal(limit)
		local listeners = {}
		local pending, held, draining = {}, 0, false
		local event = {}
		local function live(c)
			return c.Connected and not (c.owner and c.owner.gone)
		end
		local function drain()
			while pending[1] do
				local item = pending[1]
				local args = item.args
				if item.held then
					local first
					for _, c in listeners do
						if live(c) then
							first = c
							break
						end
					end
					if not first then
						break
					end
					table.remove(pending, 1)
					held -= 1
					within(first.owner, task.spawn, first.callback, table.unpack(args, 1, args.n))
				else
					table.remove(pending, 1)
					event:fire(table.unpack(args, 1, args.n))
				end
			end
			draining = false
		end
		function event:Connect(fn)
			if type(fn) ~= "function" then
				return refused()
			end
			local c = setmetatable({ Connected = true, callback = fn, owner = current }, Connection)
			function c:Disconnect()
				self.Connected = false
				local index = table.find(listeners, self)
				if index then
					table.remove(listeners, index)
				end
			end
			table.insert(listeners, c)
			if pending[1] and not draining then
				draining = true
				task.defer(drain)
			end
			return c
		end
		-- The callback runs desynchronized, as after task.desynchronize.
		function event:ConnectParallel(fn)
			if type(fn) ~= "function" then
				return refused()
			end
			if not phases.inActor(fn) then
				error("Scripts that connect in parallel must be rooted under an Actor", 2)
			end
			return self:Connect(function(...)
				switch(true)
				fn(...)
			end)
		end
		function event:Once(fn)
			if type(fn) ~= "function" then
				return refused()
			end
			local c
			c = self:Connect(function(...)
				c:Disconnect()
				fn(...)
			end)
			return c
		end
		function event:Wait()
			local co = coroutine.running()
			self:Once(function(...)
				task.defer(co, ...)
			end)
			return coroutine.yield()
		end
		function event:fire(...)
			for _, c in table.clone(listeners) do
				if live(c) then
					within(c.owner, task.spawn, c.callback, ...)
				end
			end
		end
		-- Fires and returns the handlers' threads, for a caller that waits on them.
		function event:fireThreads(...)
			local threads = {}
			for _, c in table.clone(listeners) do
				if live(c) then
					table.insert(threads, within(c.owner, task.spawn, c.callback, ...))
				end
			end
			return threads
		end
		-- Returns false when the queue is full and the event is dropped.
		function event:post(...)
			if #listeners > 0 then
				if not pending[1] then
					self:fire(...)
				else
					table.insert(pending, { held = false, args = table.pack(...) })
					if not draining then
						draining = true
						task.defer(drain)
					end
				end
			elseif held < limit then
				held += 1
				table.insert(pending, { held = true, args = table.pack(...) })
			else
				return false
			end
			return true
		end
		function event:active()
			return #listeners > 0
		end
		return setmetatable(event, Signal)
	end

	local foreground = {}
	-- The library scripts see checks its arguments.
	local checked = table.clone(task)
	for name, check in CHECKS do
		local run = task[name]
		checked[name] = function(...)
			check(...)
			return run(...)
		end
	end
	phases.task = checked
	local testTask = table.clone(checked)
	for _, name in { "spawn", "defer", "delay" } do
		testTask[name] = function(...)
			CHECKS[name](...)
			local co = task[name](...)
			if coroutine.status(co) ~= "dead" then
				foreground[co] = true
			end
			return co
		end
	end
	local function hasWork()
		for co in foreground do
			if not cancelled[co] and not (owners[co] and owners[co].gone) and coroutine.status(co) ~= "dead" then
				return true
			end
			foreground[co] = nil
		end
		return false
	end
	local heartbeat = signal()
	-- Real seconds the latest heartbeat's work took, for Stats.HeartbeatTime.
	local beatTime = 0
	local ticks = 0
	local sample
	local function run(fn)
		testTask.spawn(fn)
		while not failure do
			local nextTask = queue[1]
			if not hasWork() and (not nextTask or nextTask.at > now) then
				break
			end
			if heartbeat:active() and (not nextTask or nextTask.at >= (ticks + 1) * frame) then
				ticks += 1
				if sample then sample(ticks * frame) end
				now = ticks * frame
				local started = os.clock()
				heartbeat:fire(frame)
				beatTime = os.clock() - started
			elseif nextTask then
				table.remove(queue, 1)
				if sample and nextTask.at > now then sample(nextTask.at) end
				now = nextTask.at
				ticks = math.max(ticks, math.floor(now / frame))
				resume(nextTask.co, table.unpack(nextTask.args, 1, nextTask.args.n))
			else
				error("Test stalled with no runnable tasks", 0)
			end
		end
		if failure then
			error(failure, 0)
		end
	end
	return task, signal, heartbeat, run, function()
		return now
	end, testTask, sleep, within, function(callback)
		sample = callback
	end, invoke, phases, function()
		return beatTime
	end
end
