-- Wait for tasks started by the test itself. Background loops started by game
-- modules (such as autosave) run only while the test is alive.
return function(tidy, tidied)
	local now, frame = 0, 1 / 60
	local task, queue, cancelled = {}, {}, setmetatable({}, { __mode = "k" })
	-- What the task library holds a thread for: "deferred", "delayed" or "waiting".
	local held = setmetatable({}, { __mode = "k" })
	-- What waits for the next resumption point: threads from task.defer and, with
	-- deferred signals, events. Each knows how many such steps led to it.
	local deferred, first, last, depth = {}, 1, 0, 0
	local LIMIT = 80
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
		tidied()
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
		held[co] = nil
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

	-- Threads due in the same frame resume by the time they asked for, then in order.
	-- Sums of frames round to either side of a frame's own time, so a time that close
	-- to one is that one.
	local SLACK = 1e-7
	-- Whether one entry goes before another.
	local function sooner(a, b)
		if a.at ~= b.at then
			return a.at < b.at
		elseif a.early ~= b.early then
			return a.early
		elseif a.asked ~= b.asked then
			return a.asked < b.asked
		end
		return a.turn < b.turn
	end
	-- The queue is a heap: the entry at i goes before those at 2i and 2i + 1, so the first
	-- is the next, and thousands of waiting threads cost little more than a few.
	local turn = 0
	local function put(entry)
		local i = #queue + 1
		while i > 1 do
			local above = queue[i // 2]
			if sooner(above, entry) then
				break
			end
			queue[i] = above
			i //= 2
		end
		queue[i] = entry
	end
	local function take()
		local entry, n = queue[1], #queue
		local moved = queue[n]
		queue[n] = nil
		n -= 1
		if n > 0 then
			local i = 1
			while true do
				local k = 2 * i
				if k > n then
					break
				end
				local below = queue[k]
				if k < n and sooner(queue[k + 1], below) then
					k += 1
					below = queue[k]
				end
				if sooner(moved, below) then
					break
				end
				queue[i] = below
				i = k
			end
			queue[i] = moved
		end
		return entry
	end
	local function schedule(co, at, args, asked, early)
		early = early or false
		asked = asked or at
		local nearest = math.round(at / frame) * frame
		if math.abs(at - nearest) < SLACK then
			at = nearest
		end
		turn += 1
		put({ co = co, at = at, asked = asked, args = args, early = early, turn = turn })
		return co
	end
	-- A thread that waits before the frame's threads resume goes on in the same frame.
	local stepping = false
	local function shortest()
		return if stepping then 0 else frame
	end
	local function later(entry)
		entry.depth = depth + 1
		last += 1
		deferred[last] = entry
	end
	-- A resumption point runs all that is waiting, and what that adds in turn.
	local function flush()
		while first <= last and not failure do
			local entry = deferred[first]
			deferred[first] = nil
			first += 1
			depth = entry.depth
			if entry.deliver then
				entry.deliver(entry)
			else
				resume(entry.co, table.unpack(entry.args, 1, entry.args.n))
			end
			depth = 0
		end
		first, last = 1, 0
	end

	-- Argument errors name the script that called the library function.
	local function argument(n, name, want, got, level)
		error(`invalid argument #{n} to '{name}' ({want} expected{if got then `, got {got}` else ""})`, level or 4)
	end
	local function runnable(n, name, fn, given)
		if type(fn) ~= "function" and type(fn) ~= "thread" then
			argument(n, name, "function or thread", nil, 5)
		elseif type(fn) == "thread" then
			if held[fn] then
				error(`Cannot call task.{name} on a thread that is already '{held[fn]}' in the task library`, 0)
			elseif given > 0 then
				local status = coroutine.status(fn)
				if status == "running" or status == "normal" then
					error(`cannot {name} non-suspended coroutine with arguments`, 0)
				end
			end
		end
	end
	local CHECKS = {
		spawn = function(fn, ...)
			runnable(1, "spawn", fn, if type(fn) == "thread" and coroutine.status(fn) ~= "suspended" then 1 else 0)
		end,
		defer = function(fn, ...)
			runnable(1, "defer", fn, select("#", ...))
		end,
		delay = function(seconds, fn, ...)
			runnable(2, "delay", fn, select("#", ...))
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
		if depth >= LIMIT then
			error(`Maximum re-entrancy depth ({LIMIT}) exceeded calling task.defer`, 0)
		end
		local co = threadOf(fn)
		held[co] = "deferred"
		later({ co = co, args = table.pack(...) })
		return co
	end
	function task.delay(seconds, fn, ...)
		seconds = tonumber(seconds) or 0
		local co = threadOf(fn)
		held[co] = "delayed"
		return schedule(co, now + math.max(shortest(), seconds), table.pack(...), now + math.max(0, seconds))
	end
	function task.cancel(co)
		local status = coroutine.status(co)
		if status == "running" or status == "normal" then
			error("cannot cancel thread", 0)
		end
		cancelled[co], held[co] = true, nil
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
		phases.guarded = true
		later({ co = co, args = table.pack() })
		coroutine.yield()
	end
	-- Tweens step after Heartbeat's handlers, oldest first.
	local late, order = {}, 0
	phases = {
		flush = flush,
		-- The client whose script is running, or nil on the server.
		running = function()
			return current
		end,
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
		-- late(key, fn) runs fn(dt) after each Heartbeat until late(key), or with
		-- drawn, for a client's own, after each PreRender.
		late = function(key, fn, drawn)
			order += 1
			late[key] = if fn then { fn = fn, order = order, drawn = drawn or false } else nil
		end,
		steps = function(drawn)
			local list, out = {}, {}
			for _, entry in late do
				if entry.drawn == drawn then
					table.insert(list, entry)
				end
			end
			table.sort(list, function(a, b)
				return a.order < b.order
			end)
			for i, entry in list do
				out[i] = entry.fn
			end
			return out
		end,
	}
	for _, name in { "desynchronize", "synchronize" } do
		task[name] = function()
			error(`task.{name}() may only be called from a script that is a descendant of an Actor`, 2)
		end
	end
	local function sleep(seconds, minimum)
		local start, co = now, coroutine.running()
		if minimum then
			held[co] = "waiting"
		end
		schedule(co, now + math.max(minimum or 0, seconds), table.pack(), now + math.max(0, seconds))
		coroutine.yield()
		-- Sums of frames round, and no wait is shorter than what was asked for.
		return if not minimum then now - start elseif now > start then math.max(now - start, seconds) else frame / 4
	end

	function task.wait(seconds)
		return sleep(tonumber(seconds) or 0, shortest())
	end

	-- The older wait, spawn and delay resume at the start of a frame, before its other
	-- threads and at least two frames on, with the time that passed and the time it is.
	-- Studio measured on 2026-12-22.
	local function legacy(co, seconds, args)
		seconds = tonumber(seconds) or 0
		seconds = if seconds > 0 then seconds else 0
		local at = math.ceil((now + math.max(seconds, 2 * frame) - SLACK) / frame) * frame
		return schedule(co, at, args, now + seconds, true)
	end
	local old = {}
	function old.wait(seconds)
		local start = now
		legacy(coroutine.running(), seconds, table.pack())
		coroutine.yield()
		-- Never less than what was asked, which rounding could make it.
		return math.max(now - start, tonumber(seconds) or 0), now
	end
	local function start(fn, seconds)
		local from = now
		-- Not a thread, which cannot be called.
		local co = threadOf(function()
			fn(now - from, now)
		end)
		legacy(co, seconds, table.pack())
		return co
	end
	function old.spawn(...)
		if select("#", ...) == 0 then
			error("Spawn function requires 1 argument", 0)
		end
		return start((...), 0)
	end
	function old.delay(...)
		if select("#", ...) < 2 then
			error("delay function requires 2 arguments", 0)
		end
		return start((select(2, ...)), (...))
	end

	local function member(k)
		if type(k) ~= "string" and type(k) ~= "number" then
			error(`invalid argument #2 (string expected, got {(phases.typeName or typeof)(k)})`, 3)
		end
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
			member(k)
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
			member(k)
			error(`{tostring(k)} is not a valid member of RBXScriptConnection`, 0)
		end,
	}
	phases.Signal, phases.Connection = Signal, Connection
	-- A method taken off its value needs to be given one.
	local function own(meta, kind, name, v)
		if type(v) ~= "table" or getmetatable(v) ~= meta then
			error(
				if v == nil
					then `missing argument #1 to '{name}' ({kind} expected)`
					else `invalid argument #1 to '{name}' ({kind} expected, got {(phases.typeName or typeof)(v)})`,
				3
			)
		end
	end
	-- Tables that stand for Roblox's own values refuse what those refuse, by their type.
	local VERBS = { mul = "multiply", div = "divide", idiv = "floor divide" }
	function phases.length()
		return frame
	end
	function phases.opaque(meta, kind)
		for _, order in { "__lt", "__le" } do
			meta[order] = function()
				error(`attempt to compare {kind} {if order == "__lt" then "<" else "<="} {kind}`, 2)
			end
		end
		local function named(v)
			return if type(v) == "table" and getmetatable(v) == meta then kind else (phases.typeName or typeof)(v)
		end
		for _, op in { "add", "sub", "mul", "div", "idiv", "mod", "pow" } do
			meta["__" .. op] = function(x, y)
				x, y = named(x), named(y)
				-- A Vector2 or CFrame on the right answers for the pair.
				if y == "Vector2" and VERBS[op] then
					error(`attempt to {VERBS[op]} a Vector2 with an incompatible value type or nil`, 0)
				elseif y == "Vector2" and (op == "add" or op == "sub") or y == "CFrame" and (op == "add" or op == "sub" or op == "mul") then
					error(`invalid argument #1 ({y} expected, got {x})`, 2)
				end
				error(`attempt to perform arithmetic ({op}) on {x}{if x == y then "" else ` and {y}`}`, 2)
			end
		end
		function meta.__unm()
			error(`attempt to perform arithmetic (unm) on {kind}`, 2)
		end
		function meta.__concat(x, y)
			error(`attempt to concatenate {named(x)} with {named(y)}`, 2)
		end
		function meta.__len()
			error(`attempt to get length of a {kind} value`, 2)
		end
		function meta.__call()
			error(`attempt to call a {kind} value`, 2)
		end
		function meta.__iter()
			error(`attempt to iterate over a {kind} value`, 2)
		end
	end
	phases.opaque(Signal, "RBXScriptSignal")
	phases.opaque(Connection, "RBXScriptConnection")
	-- Connecting something that is no function logs an error in Roblox and gives a
	-- connection that never was; the script goes on.
	local function refused()
		phases.logError("Attempt to connect failed: Passed value is not a function", current)
		return setmetatable({ Connected = false, Disconnect = function() end }, Connection)
	end
	-- The simulator's own scripts are named by one plain word, unlike any game script.
	local function isHost(level)
		return string.match(debug.info(level + 1, "s"), "^%l+$") ~= nil
	end
	for meta, kind in { [Signal] = "RBXScriptSignal", [Connection] = "RBXScriptConnection" } do
		meta.__newindex = function(v, k, to)
			if not isHost(2) then
				member(k)
				error(`{tostring(k)} is not a valid member of {kind}`, 0)
			end
			rawset(v, k, to)
		end
	end
	local function tooDeep(event, fn)
		local source, line, name = "", 0, ""
		if type(fn) == "function" then
			source, line, name = debug.info(fn, "sln")
		end
		phases.logError(
			`Maximum event re-entrancy depth exceeded for {rawget(event, "class") or "Instance"}.{rawget(event, "name") or "Event"} when calling {if name ~= "" then `function {name}` else "anonymous function"} on line {line} in {source}`,
			current
		)
	end
	local NESTED = 6
	local function signal(limit)
		-- Game code's connections, which run newest first, as in Roblox, and the
		-- simulator's own, which run before them, at once and oldest first.
		local listeners, hooks = {}, {}
		local pending, nested = {}, 0
		local event = {}
		-- Each handler of an event with a `copy` rule gets tables of its own.
		local function give(...)
			local copy = rawget(event, "copy")
			if copy then
				return copy(...)
			end
			return ...
		end
		local function live(c)
			return c.Connected and not (c.owner and c.owner.gone)
		end
		local function call(c, ...)
			if c.once then
				c:Disconnect()
			end
			return within(c.owner, task.spawn, c.callback, ...)
		end
		-- An event that was waiting when its instance was destroyed still arrives, but
		-- not at a connection the script itself disconnected.
		local function deliver(entry)
			local args = entry.args
			for i = #entry.to, 1, -1 do
				local c = entry.to[i]
				if live(c) or c.closed and not (c.owner and c.owner.gone) then
					if entry.depth > LIMIT then
						tooDeep(event, c.callback)
					else
						call(c, give(table.unpack(args, 1, args.n)))
					end
				end
			end
		end
		-- The first connection takes all that waited: before Connect returns, or, with
		-- deferred signals, at the next resumption point. One that goes meanwhile loses
		-- the rest.
		local function takeAll(c)
			local queue = pending
			pending = {}
			for _, args in queue do
				if not phases.deferred then
					if live(c) then
						call(c, table.unpack(args, 1, args.n))
					end
				else
					later({
						deliver = function()
							if live(c) then
								call(c, table.unpack(args, 1, args.n))
							end
						end,
					})
				end
			end
		end
		local function connect(fn, once, host)
			local list = if host then hooks else listeners
			local c = setmetatable({ Connected = true, callback = fn, owner = current, once = once, closed = false }, Connection)
			function c:Disconnect()
				own(Connection, "RBXScriptConnection", "Disconnect", self)
				self.Connected, self.closed = false, false
				local index = table.find(list, self)
				if index then
					table.remove(list, index)
					local counted = not host and rawget(event, "counted")
					if counted then
						counted(-1)
					end
				end
			end
			table.insert(list, c)
			local counted = not host and rawget(event, "counted")
			if counted then
				counted(1)
			end
			if pending[1] then
				takeAll(c)
			end
			return c
		end
		-- What an event tells a listener as it connects, as Tool.Equipped does of a tool
		-- in the hand.
		local function told(c)
			local already = rawget(event, "already")
			if already then
				call(c, already())
			end
			return c
		end
		-- An event that a script cannot listen to refuses it, by what the script tried.
		local function open(verb)
			local shut = rawget(event, "shut")
			if shut then
				error(shut(verb), 0)
			end
		end
		function event:Connect(fn)
			own(Signal, "RBXScriptSignal", "Connect", self)
			if type(fn) ~= "function" then
				return refused()
			end
			open("connect")
			return told(connect(fn, false, isHost(2)))
		end
		-- The callback runs desynchronized, as after task.desynchronize.
		function event:ConnectParallel(fn)
			own(Signal, "RBXScriptSignal", "ConnectParallel", self)
			if type(fn) ~= "function" then
				return refused()
			end
			if not phases.inActor(fn) then
				error("Event.ConnectParallel: The calling script must be rooted under an Actor.", 2)
			end
			open("connect")
			return connect(function(...)
				switch(true)
				fn(...)
			end, false, isHost(2))
		end
		function event:Once(fn)
			own(Signal, "RBXScriptSignal", "Once", self)
			if type(fn) ~= "function" then
				return refused()
			end
			open("connect")
			return told(connect(fn, true, isHost(2)))
		end
		function event:Wait()
			own(Signal, "RBXScriptSignal", "Wait", self)
			open("wait")
			-- Wait takes the first of what waited and leaves the rest.
			if pending[1] then
				local args = table.remove(pending, 1)
				return table.unpack(args, 1, args.n)
			end
			local co = coroutine.running()
			if isHost(2) then
				connect(function(...)
					task.defer(co, ...)
				end, true, true)
			else
				connect(co, true, false)
			end
			return coroutine.yield()
		end
		local between
		local function each(fn, ...)
			for _, c in table.clone(hooks) do
				if live(c) then
					fn(call(c, ...))
				end
			end
			if between then
				local run = between
				between = nil
				run()
			end
			if #listeners == 0 then
				return
			elseif phases.deferred then
				return later({ deliver = deliver, to = table.clone(listeners), args = table.pack(...) })
			end
			nested += 1
			-- What each handler gets, when that is read as it is called.
			local latest = rawget(event, "latest")
			local to = table.clone(listeners)
			for i = #to, 1, -1 do
				local c = to[i]
				if live(c) then
					if nested > NESTED then
						tooDeep(event, c.callback)
					elseif latest then
						fn(call(c, latest()))
					else
						fn(call(c, give(...)))
					end
				end
			end
			nested -= 1
		end
		local function ignore() end
		-- The input actions hear of an input after a place's own listeners.
		local function after(...)
			local fn = rawget(event, "after")
			if fn then
				fn(...)
			end
		end
		function event:fire(...)
			each(ignore, give(...))
			after(...)
		end
		-- Fires with `fn` run between the simulator's own modules and scripts.
		function event.staged(fn, ...)
			between = fn
			each(ignore, give(...))
			after(...)
		end
		-- Fires for the simulator's own modules alone.
		function event.quietly(...)
			for _, c in table.clone(hooks) do
				if live(c) then
					call(c, ...)
				end
			end
		end
		-- Fires and returns the handlers' threads, for a caller that waits on them.
		function event:fireThreads(...)
			local threads, wait = {}, phases.deferred
			phases.deferred = false
			each(function(co)
				table.insert(threads, co)
			end, ...)
			phases.deferred = wait
			return threads
		end
		-- Returns false when the queue is full and the event is dropped.
		function event:post(...)
			if event:active() then
				self:fire(...)
			elseif #pending < limit then
				table.insert(pending, table.pack(...))
			else
				return false
			end
			return true
		end
		function event:active()
			return #listeners > 0 or #hooks > 0
		end
		-- Disconnects everything, when the instance is destroyed.
		function event:close()
			for _, list in { hooks, listeners } do
				for _, c in list do
					c.Connected, c.closed = false, true
				end
				table.clear(list)
			end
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
	phases.wait = old.wait
	function phases.spawn(...)
		old.spawn(...)
	end
	function phases.delay(...)
		old.delay(...)
	end
	-- The same for a test, which lasts until what it started has ended.
	phases.test = {}
	for _, name in { "spawn", "delay" } do
		phases.test[name] = function(...)
			foreground[old[name](...)] = true
		end
	end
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
	-- The simulator's own work for a frame, and RunService.Heartbeat, which fires
	-- once the threads due in the frame have resumed. The other RunService events
	-- register in phases.stages, by name.
	phases.signal = signal
	local heartbeat, beat = signal(), signal()
	beat.name, beat.class = "Heartbeat", "RunService"
	phases.beat, phases.stages = beat, {}
	-- The stages of a frame, up to and after the simulation's step. Each inner list
	-- ends in a resumption point.
	local BEFORE = { { "RenderStepped", "PreRender" }, { "PreAnimation" }, { "Stepped", "PreSimulation" } }
	local AFTER = { { "PostSimulation" } }
	-- Animation tracks play and pose between PreAnimation and PreSimulation, through
	-- phases.animate while any track needs a frame.
	local function early()
		local ran = false
		while not failure and queue[1] and queue[1].early and queue[1].at <= now do
			local entry = take()
			resume(entry.co, table.unpack(entry.args, 1, entry.args.n))
			ran = true
		end
		if ran then
			flush()
		end
	end
	local function stage(lists)
		if lists == BEFORE and phases.wake then
			phases.wake()
		end
		if lists == BEFORE and (phases.input or phases.settle) then
			if phases.input then
				phases.input()
			end
			if phases.settle then
				phases.settle()
			end
			flush()
		end
		for _, names in lists do
			for _, name in names do
				for _, fire in phases.stages[name] or {} do
					fire(frame)
				end
			end
			flush()
			if names[1] == "RenderStepped" then
				for _, step in phases.steps(true) do
					step(frame)
				end
				flush()
				early()
				if phases.scroll then
					phases.scroll(frame)
					flush()
				end
				if phases.restyle then
					phases.restyle()
					flush()
				end
				if phases.layout then
					phases.layout()
					flush()
				end
				-- Each side takes what the other sent.
				if phases.mail then
					phases.receive()
					flush()
				end
			end
			if names[1] == "PreAnimation" and phases.humanoids and phases.humanoids() then
				flush()
			end
			if names[1] == "PreAnimation" and phases.animate then
				phases.animate(frame)
				flush()
			end
		end
	end
	-- Real seconds the latest heartbeat's work took, for Stats.HeartbeatTime.
	local beatTime = 0
	local ticks, due = 0, false
	local sample
	local function run(fn)
		testTask.spawn(fn)
		flush()
		while not failure do
			tidy()
			local nextTask = queue[1]
			local ready = nextTask ~= nil and nextTask.at <= now
			if not hasWork() and not ready then
				break
			end
			if ready and nextTask.early then
				stepping = true
				early()
				stepping = false
			elseif ready then
				take()
				resume(nextTask.co, table.unpack(nextTask.args, 1, nextTask.args.n))
				-- With immediate signals, threads deferred here run after Heartbeat.
				if not (queue[1] and queue[1].at <= now) then
					if phases.deferred then
						flush()
					elseif not (due and (beat:active() or next(late) or phases.ahead or phases.sweep)) then
						due = false
						flush()
					end
				end
			elseif due then
				due = false
				-- What the engine does between resuming threads and Heartbeat.
				if phases.sweep then
					phases.sweep()
					flush()
				end
				if phases.ahead and phases.ahead() then
					flush()
				end
				beat:fire(frame)
				for _, step in phases.steps(false) do
					step(frame)
				end
				flush()
			elseif
				(phases.mail or phases.logged or phases.ground or (phases.styling and phases.styling()) or next(phases.stages) or next(late) or phases.animate or phases.ahead or phases.sweep or heartbeat:active() or beat:active())
				and (not nextTask or nextTask.at >= (ticks + 1) * frame)
			then
				ticks += 1
				if sample then sample(ticks * frame) end
				if phases.hear then phases.hear(ticks * frame) end
				now = ticks * frame
				if phases.logged then
					phases.logged()
					flush()
				end
				due = true
				local started = os.clock()
				stepping = true
				stage(BEFORE)
				-- Terrain's surface takes in the edits so far, and again after
				-- PostSimulation.
				if phases.ground then
					phases.ground()
				end
				heartbeat:fire(frame)
				stage(AFTER)
				if phases.ground then
					phases.ground()
				end
				stepping = false
				beatTime = os.clock() - started
			elseif nextTask then
				if sample then sample(nextTask.at) end
				if phases.hear then phases.hear(nextTask.at) end
				now = nextTask.at
				if phases.restyle then
					phases.restyle()
					flush()
				end
				ticks = math.max(ticks, math.floor((now + SLACK) / frame))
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
