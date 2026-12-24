-- One dispatcher per long-lived worker. Local files are intentionally unavailable.
return function(host, headless, compile, run, sleep, clock)
	local players = game:GetService("Players")
	local function find(root, path)
		local obj = root
		for part in string.gmatch(path, "[^./]+") do
			if obj == root and part == "game" then
				continue
			end
			obj = assert(obj:FindFirstChild(part), "Missing instance: " .. part)
		end
		return obj
	end
	local function view(v, depth)
		if typeof(v) == "Instance" then
			return { path = v:GetFullName(), class = v.ClassName }
		end
		if type(v) == "table" then
			assert(depth < 12, "Result is cyclic or too deeply nested")
			local converted = {}
			for k, item in v do
				converted[k] = view(item, depth + 1)
			end
			return converted
		end
		if type(v) == "number" or type(v) == "string" or type(v) == "boolean" or v == nil then
			return v
		end
		return tostring(v)
	end
	local function dispatch(op, a)
		if op == "start_server" and not a.play then
			return { seed = host.seed }
		end
		if op == "play_session" or op == "start_server" then
			headless.play(a.players or 1, a.serverOnly)
			sleep(a.seconds or 10)
			return headless.status()
		end
		if op == "start_scripts" then
			return headless.boot()
		end
		if op == "simulation_status" then
			return headless.status()
		end
		if op == "spawn_player" then
			return headless.join(a.userId, a.name)
		end
		local player
		if a.userId then
			player = assert(players:GetPlayerByUserId(a.userId), "No such player")
		end
		if op == "disconnect_player" then
			headless.leave(player)
			return true
		end
		if op == "execute_luau" then
			if player then
				return headless.client(player, a.code)
			end
			return compile(a.code, "agent")()
		end
		if op == "inspect_instance" then
			local root = if player then headless.clientGame(player) else game
			local obj = find(root, a.path)
			local children = {}
			for i, child in obj:GetChildren() do
				children[i] = child.Name
			end
			local props = {}
			for _, name in a.properties or {} do
				props[name] = obj[name]
			end
			return { instance = obj, attributes = obj:GetAttributes(), children = children, properties = props }
		end
		if op == "simulate_action" then
			local remote = find(headless.clientGame(player), a.path)
			local args = a.args or {}
			if remote:IsA("RemoteFunction") then
				return remote:InvokeServer(table.unpack(args))
			end
			assert(remote:IsA("RemoteEvent"), "Expected a RemoteEvent or RemoteFunction")
			remote:FireServer(table.unpack(args))
			return true
		end
		if op == "configure_datastore" then
			headless.datastore.configure(a)
			return true
		end
		if op == "record_sound" then
			local who = assert(player or players:GetPlayers()[1], "No player to hear it")
			local recorder = host.record(who, a.file)
			sleep(a.seconds)
			local heard = recorder.Stop()
			local function loudness(from, to)
				local left, right = heard:Level(from, to)
				local power = (left * left + right * right) / 2
				return if power < 1e-12 then -120 else math.round(100 * math.log10(power)) / 10
			end
			local each = {}
			for i = 1, math.ceil(heard.Length - 1e-6) do
				each[i] = loudness(i - 1, math.min(i, heard.Length))
			end
			return { seconds = heard.Length, loudness = loudness(0, heard.Length), perSecond = each }
		end
		if op == "advance_time" then
			sleep(a.seconds)
			return true
		end
		error("Unknown action " .. op)
	end
	return function(line)
		local request = host.decode(line)
		local result
		run(function()
			result = dispatch(request.tool, request.args)
			headless.sync()
			host.checks()
		end)
		return host.encode({
			log = host.takeLog(),
			value = view(result, 0),
			time = clock(),
			players = #players:GetPlayers(),
			datastore = headless.datastore.stats(),
			messages = #headless.messages,
		})
	end
end
