-- The output log and script errors. Each DataModel, the server's and each client's,
-- keeps its own log: print, warn, LogService's structured methods, Loggers and errors
-- that end a script's thread append to it, up to 512 entries, and fire
-- LogService.MessageOut there. Uncaught errors also fire ScriptContext.Error with the
-- message, the stack trace and the script.
return function(host, env)
	local headless, method, property, event = env.headless, host.method, host.property, host.event
	local MessageType = Enum.MessageType
	local LIMIT = 512
	local logs = {}
	local function logOf(dm)
		local log = logs[dm]
		if not log then
			log = { history = {}, service = dm:GetService("LogService"), firing = false }
			logs[dm] = log
		end
		return log
	end
	-- An entry reaches the history, and MessageOut of the DataModel's LogService and of the
	-- logger and its ancestors, as the next frame begins. A message logged while MessageOut
	-- handlers run, such as a print inside one, is kept without firing MessageOut again.
	local queue = {}
	local function deliver()
		local list = queue
		queue = {}
		host.phases.logged = nil
		for _, entry in list do
			local log = logOf(entry.dm)
			table.insert(
				log.history,
				{ message = entry.text, messageType = entry.kind, timestamp = entry.at, context = entry.context }
			)
			if #log.history > LIMIT then
				table.remove(log.history, 1)
			end
			if entry.quiet then
				continue
			end
			log.firing = true
			local logger = entry.logger
			while logger do
				event(logger.instance, "MessageOut"):fire(entry.text, entry.kind, entry.context)
				logger = logger.parent
			end
			event(log.service, "MessageOut"):fire(entry.text, entry.kind, entry.context)
			log.firing = false
		end
	end
	local function record(dm, kind, text, context, logger)
		table.insert(
			queue,
			{ dm = dm, kind = kind, text = text, context = context, logger = logger, at = env.tick(), quiet = logOf(dm).firing }
		)
		host.phases.logged = deliver
	end
	-- What Studio shows for a table: a list, or sorted keys with their values.
	local function key(k)
		if type(k) == "string" then
			return `["{k}"]`
		elseif type(k) == "number" then
			return `[{string.format("%.16g", k)}]`
		elseif typeof(k) == "Vector3" then
			return `[Vector3({k})]`
		end
		return `[{tostring(k)}]`
	end
	local function pictured(v, within)
		local kind = env.typeof(v)
		if type(v) == "number" then
			return if v ~= v then "NaN" else string.format("%.16g", v)
		elseif kind == "EnumItem" then
			return v.Name
		elseif kind == "RBXScriptSignal" then
			return "EventInstance"
		elseif kind == "function" then
			return "function"
		elseif kind == "thread" or kind == "userdata" then
			return `{if kind == "thread" then "Thread" else "Userdata"}({string.upper(string.match(tostring(v), "0x(%x+)") or "")})`
		elseif kind == "buffer" then
			return `buffer \{ Size = {buffer.len(v)} }`
		elseif kind ~= "table" then
			return tostring(v)
		elseif within[v] then
			return "*** cycle table reference detected ***"
		end
		within[v] = true
		local n, out, keys = rawlen(v), {}, {}
		local list = true
		for k in next, v do
			table.insert(keys, k)
			list = list and type(k) == "number" and k >= 1 and k <= n and k % 1 == 0
		end
		if list then
			for i = 1, n do
				out[i] = pictured(rawget(v, i), within)
			end
		else
			for i, k in keys do
				out[i] = `{key(k)} = {pictured(rawget(v, k), within)}`
			end
			table.sort(out)
		end
		within[v] = nil
		return `\{{table.concat(out, ", ")}}`
	end
	local function plain(v)
		if type(v) ~= "table" or env.typeof(v) ~= "table" then
			return false
		end
		local meta = getmetatable(v)
		return not (type(meta) == "table" and rawget(meta, "__tostring"))
	end
	-- The text of what is printed, and whether a table is in it.
	local function joined(...)
		local args, tables = table.pack(...), false
		for i = 1, args.n do
			if plain(args[i]) then
				args[i], tables = pictured(args[i], {}), true
			else
				args[i] = tostring(args[i])
			end
		end
		return table.concat(args, " ", 1, args.n), tables
	end
	-- print and warn for scripts in a DataModel, writing to the test log through
	-- write and writeWarn, which the DataModel's structured logs use too.
	local writers = {}
	function host.printers(dm, write, writeWarn)
		writers[dm] = { write, writeWarn }
		-- What has a table in it is information, whether it is printed or a warning.
		local function printer(out, kind)
			return function(...)
				local text, tables = joined(...)
				if tables then
					out(text)
				else
					out(...)
				end
				record(dm, if tables then MessageType.MessageInfo else kind, text)
			end
		end
		return printer(write, MessageType.MessageOutput), printer(writeWarn, MessageType.MessageWarning)
	end
	-- The lines of a stack that are a script's own, as {chunk, line, function name}.
	local function frames(trace)
		local out = {}
		for line in string.gmatch(trace, "[^\n]+") do
			-- A module and a function that another script invokes run on their own.
			if #out > 0 and string.find(line, "^server:") then
				break
			end
			local chunk, at, name = string.match(line, "^(.*):(%d+)%s*(.*)$")
			-- The simulator's own chunks have no service in their names.
			if chunk and (string.find(chunk, "[%.<]") or chunk == "") then
				table.insert(out, { chunk, at, string.match(name, "^function (.+)$") })
			end
		end
		return out
	end
	-- After an error, and after some warnings, the log gives the script's stack.
	local function recordStack(dm, trace)
		record(dm, MessageType.MessageInfo, "Stack Begin")
		for _, f in frames(trace) do
			record(dm, MessageType.MessageInfo, `Script '{f[1]}', Line {f[2]}{if f[3] then " - function " .. f[3] else ""}`)
		end
		record(dm, MessageType.MessageInfo, "Stack End")
	end
	host.logStack = recordStack
	-- An error that is no text is logged as the table it is, or as the lack of one.
	local NO_TEXT = "Error occurred, no output from Luau."
	local function errorText(err)
		if type(err) == "string" or type(err) == "number" then
			return tostring(err), false
		elseif type(err) == "table" and env.typeof(err) == "table" then
			return pictured(err, {}), true
		end
		return NO_TEXT, false
	end
	function host.recordError(dm, err, trace)
		local text, isTable = errorText(err)
		record(dm, if isTable then MessageType.MessageInfo else MessageType.MessageError, text)
		recordStack(dm, trace)
	end
	local function writerOf(dm)
		return writers[dm] or writers[game]
	end
	-- An engine message of a given type: logged as scripts see it, and printed.
	function host.logEntry(dm, kind, text)
		writerOf(dm)[if kind == MessageType.MessageWarning then 2 else 1](text)
		record(dm, kind, text)
	end
	-- An engine message, logged where the running script is.
	function host.say(text)
		local c = host.running()
		host.logEntry(if c and c.game then c.game else game, MessageType.MessageOutput, text)
	end
	-- An engine warning, logged where the running script is.
	function host.warn(text)
		local c = host.running()
		host.logEntry(if c and c.game then c.game else game, MessageType.MessageWarning, text)
	end
	-- An engine error message, such as a failed asset load: logged, not raised.
	function host.logError(dm, text, trace)
		writerOf(dm)[1](text)
		record(dm, MessageType.MessageError, text)
		if trace then
			recordStack(dm, trace)
		end
	end

	-- Context values are stored as Roblox documents: Instances as their full path,
	-- functions as "<function>", other non-primitive values through tostring, and
	-- numeric keys as strings unless the same string key is set.
	local function stored(v, seen)
		local kind = typeof(v)
		if kind == "Instance" then
			return v:GetFullName()
		elseif kind == "function" then
			return "<function>"
		elseif kind == "table" then
			if seen[v] then
				return tostring(v)
			end
			seen[v] = true
			local out = {}
			for k, x in v do
				if type(k) == "number" then
					out[tostring(k)] = stored(x, seen)
				end
			end
			for k, x in v do
				if type(k) == "string" then
					out[k] = stored(x, seen)
				end
			end
			seen[v] = nil
			return out
		elseif kind == "string" or kind == "number" or kind == "boolean" then
			return v
		end
		return tostring(v)
	end
	local function contextOf(context, n, name)
		if context == nil then
			return nil
		elseif type(context) ~= "table" then
			return nil
		end
		return stored(context, {})
	end
	local function shown(v)
		if type(v) == "table" then
			local ok, text = pcall(host.encode, v)
			return if ok then text else tostring(v)
		end
		return tostring(v)
	end
	-- {key} takes the context's value; {{ and }} are literal braces. Without a context
	-- the message is used as it is. A key the context lacks stays as written.
	local function render(message, context)
		if context == nil then
			return message
		end
		local text = message:gsub("{{", "\1"):gsub("}}", "\2"):gsub("{([^{}]*)}", function(key)
			local v = context[key]
			return if v == nil then nil else shown(v)
		end)
		return (text:gsub("\1", "{"):gsub("\2", "}"))
	end
	local function check(message, n, name)
		if type(message) ~= "string" then
			error(`invalid argument #{n} to '{name}' (string expected, got {typeof(message)})`, 4)
		end
	end
	-- Logs one structured message and writes it to the test log. Error level with
	-- throws set raises the structured error LogService:Error documents.
	local function log(dm, kind, message, context, logger, throws)
		local text = render(message, context)
		local write = writerOf(dm)
		if kind == MessageType.MessageWarning then
			write[2](text)
		else
			write[1](text)
		end
		record(dm, kind, text, context, logger)
		if throws and kind == MessageType.MessageError then
			error(
				setmetatable({ message = text, template = message, context = context, stack = debug.traceback() }, {
					__tostring = function(e)
						return e.message
					end,
				}),
				0
			)
		end
	end
	local levels = {
		Output = MessageType.MessageOutput,
		Info = MessageType.MessageInfo,
		Warn = MessageType.MessageWarning,
		Error = MessageType.MessageError,
	}
	local function kindOf(kind, name)
		if typeof(kind) == "EnumItem" and kind.EnumType == MessageType then
			return kind
		end
		local ok, item = pcall(function()
			return MessageType[kind]
		end)
		if type(kind) == "string" and ok and item then
			return item
		end
		error(`invalid argument #1 to '{name}' (MessageType expected, got {typeof(kind)})`, 3)
	end

	property("ScriptContext", "Error", function(o)
		return event(o, "Error")
	end)
	property("LogService", "MessageOut", function(o)
		return event(o, "MessageOut")
	end)
	property("Logger", "MessageOut", function(o)
		return event(o, "MessageOut")
	end)
	method("LogService", "GetLogHistory", function(o)
		local out = {}
		for _, entry in logOf(o.Parent).history do
			table.insert(out, table.clone(entry))
		end
		return out
	end)
	method("LogService", "ClearOutput", function(o)
		table.clear(logOf(o.Parent).history)
		for i = #queue, 1, -1 do
			if queue[i].dm == o.Parent then
				table.remove(queue, i)
			end
		end
	end)
	-- Only a Team Test participant's client can read the log of another, and the
	-- simulator never runs a Team Test.
	method("LogService", "GetLogHistoryAsync", function()
		error("GetLogHistoryAsync is only available from a client during a Team Test", 2)
	end)
	for name, kind in levels do
		method("LogService", name, function(o, message, context)
			check(message, 1, name)
			log(o.Parent, kind, message, contextOf(context, 2, name), nil, true)
		end)
	end
	method("LogService", "Log", function(o, kind, message, context)
		kind = kindOf(kind, "Log")
		check(message, 2, "Log")
		log(o.Parent, kind, message, contextOf(context, 3, "Log"), nil, true)
	end)

	-- Loggers: one per name under a parent, kept for the session.
	local loggers, children = {}, {}
	local function named(owner, name, path)
		if type(name) ~= "string" then
			error(`invalid argument #1 to 'GetLogger' (string expected, got {typeof(name)})`, 3)
		elseif name == "" or name:find(".", 1, true) or name:find("%c") then
			error("Logger names must not be empty or contain '.' or control characters", 3)
		end
		children[owner] = children[owner] or {}
		local found = children[owner][name]
		if not found then
			found = Instance.new("Logger")
			found.Name = name
			local parent = loggers[owner]
			loggers[found] = {
				instance = found,
				parent = parent,
				path = if path then path .. "." .. name else name,
				dm = if parent then parent.dm else owner.Parent,
			}
			children[owner][name] = found
		end
		return found
	end
	local function loggerOf(o)
		return loggers[o] or error("This Logger is no longer valid", 3)
	end
	-- The name of a Logger, with Studio's own refusals, which count the service first.
	local function loggerName(...)
		local name = ...
		if select("#", ...) == 0 then
			error("missing argument #2 to 'GetLogger' (string expected)", 0)
		elseif type(name) == "number" then
			return tostring(name)
		elseif type(name) ~= "string" then
			error(`invalid argument #2 to 'GetLogger' (string expected, got {env.typeof(name)})`, 0)
		elseif string.find(name, ".", 1, true) then
			error("Logger name cannot contain '.'", 0)
		end
		return name
	end
	host.ownArguments = host.ownArguments or {}
	host.ownArguments["LogService.GetLogger"], host.ownArguments["Logger.GetLogger"] = true, true
	-- A Logger is no Instance, and reads as its class whatever its name.
	host.wrapIndex(game, function(old)
		return function(o)
			return if loggers[o] then "Logger" else old(o)
		end
	end, "__tostring")
	method("LogService", "GetLogger", function(o, ...)
		local name = loggerName(...)
		return named(o, name)
	end)
	method("Logger", "GetLogger", function(o, ...)
		local name = loggerName(...)
		return named(o, name, loggerOf(o).path)
	end)
	host.derive("Logger", {
		FullPath = {
			function(o)
				local l = loggers[o]
				return if l then l.path else o.Name
			end,
		},
	})
	-- A Logger's Error and Log at error level log without throwing.
	for name, kind in levels do
		method("Logger", name, function(o, message, context)
			local l = loggerOf(o)
			check(message, 1, name)
			log(l.dm, kind, message, contextOf(context, 2, name), l, false)
		end)
	end
	method("Logger", "Log", function(o, kind, message, context)
		local l = loggerOf(o)
		kind = kindOf(kind, "Log")
		check(message, 2, "Log")
		log(l.dm, kind, message, contextOf(context, 3, "Log"), l, false)
	end)

	-- An error that ended a thread: logged, recorded in headless.scriptErrors as
	-- {message, stackTrace, script} and fired on ScriptContext.Error. The script is the
	-- one whose code raised it. Returns true when the run goes on, as it does in Roblox,
	-- which headless.allowScriptErrors allows for game threads; a thread the test file
	-- started, isTest(env) of its first function, always fails the test.
	headless.scriptErrors = {}
	headless.allowScriptErrors = false
	local reporting = false
	function host.scriptError(dm, err, trace, co, isTest)
		if reporting then
			return false
		end
		reporting = true
		local message = tostring(err)
		local script, testThread
		for level = 0, 200 do
			local f = debug.info(co, level, "f")
			if f == nil then
				break
			end
			local ok, fenv = pcall(host.environment, f)
			if ok and type(fenv) == "table" then
				if not script and typeof(rawget(fenv, "script")) == "Instance" then
					script = rawget(fenv, "script")
				end
				testThread = isTest(fenv)
			end
		end
		table.insert(headless.scriptErrors, { message = message, stackTrace = trace, script = script })
		local ok = pcall(function()
			-- Those that listen for errors hear before the log does.
			local lines = {}
			for i, f in frames(trace) do
				lines[i] = `{f[1]}, line {f[2]}{if f[3] then " - function " .. f[3] else ""}\n`
			end
			event(dm:GetService("ScriptContext"), "Error"):fire(
				if type(err) == "string" or type(err) == "number" then message else NO_TEXT,
				table.concat(lines),
				script
			)
			host.recordError(dm, err, trace)
		end)
		reporting = false
		local goesOn = ok and not testThread and headless.allowScriptErrors == true
		if goesOn then
			writerOf(dm)[1](message .. "\n" .. trace)
		end
		return goesOn
	end
end
