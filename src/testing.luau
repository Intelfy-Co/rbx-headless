-- TestService's tests: suites and tests registered from Luau, run one at a time by
-- RunTestsAsync, and the older Check, Warn and Require counters. Messages, limits
-- and comparisons follow Studio 0.751 on 2026-12-22, and times are virtual.
return function(host, env, phases)
	local method, event = host.method, host.event
	local derive = host.derivedProps.derive
	local MessageType = Enum.MessageType
	local MISMATCH = "Values are not equal"
	local LIMIT = 1000

	-- What each object's read-only properties hold.
	local fields = setmetatable({}, { __mode = "k" })
	local function make(class, data)
		local o = Instance.new(class)
		fields[o] = data
		return o
	end
	local function readable(class, keys)
		local entries = {}
		for _, key in keys do
			entries[key] = {
				function(o)
					return fields[o] and fields[o][key]
				end,
			}
		end
		derive(class, entries)
	end
	readable("TestSuite", { "SuiteName", "TimeoutSec" })
	readable("TestCase", { "SuiteName", "TestId", "TestName", "TimeoutSec" })
	readable("TestFailure", { "Line", "Matcher", "Message", "StackTrace" })
	readable("TestResult", {
		"Duration", "FailedChecks", "PassedChecks", "SkipReason", "Status", "SuiteName", "TestId", "TestName", "UncaughtError",
	})
	readable("TestRunResult", { "Duration", "Failed", "Passed", "Skipped", "Status", "Summary", "Total" })

	-- Each DataModel's TestService keeps its own registry and counters.
	local registries = setmetatable({}, { __mode = "k" })
	local function registryOf(service)
		local found = registries[service]
		if not found then
			found = { suites = {}, tests = {}, counts = { TestCount = 0, WarnCount = 0, ErrorCount = 0 } }
			registries[service] = found
		end
		return found
	end
	local function counter(key)
		return {
			function(service)
				return registryOf(service).counts[key]
			end,
		}
	end
	local throttled = setmetatable({}, { __mode = "k" })
	derive("TestService", {
		Enabled = {
			function()
				return false
			end,
		},
		Is30FpsThrottleEnabled = {
			function(o)
				return throttled[o] ~= false
			end,
			function(o, v)
				throttled[o] = v
				return true
			end,
		},
		TestCount = counter("TestCount"),
		WarnCount = counter("WarnCount"),
		ErrorCount = counter("ErrorCount"),
	})
	for _, name in { "TestRegistryChanged", "ServerCollectConditionalResult", "ServerCollectResult" } do
		host.property("TestService", name, function(o)
			return event(o, name)
		end)
	end
	local function log(service, kind, text)
		host.logEntry(service:FindFirstAncestorOfClass("DataModel") or game, kind, text)
	end

	---- Registering
	-- Fires once for however many changes one frame makes.
	local function changed(service, registry)
		if not registry.notified then
			registry.notified = true
			env.task.defer(function()
				registry.notified = false
				event(service, "TestRegistryChanged"):fire()
			end)
		end
	end
	local function isArray(t)
		return type(t) == "table" and (next(t) == nil or #t > 0)
	end
	local function readOptions(options)
		options = options or {}
		local tags, timeout = {}, options.TimeoutSec
		if options.Tags ~= nil then
			if not isArray(options.Tags) then
				error("TestService registration: 'Tags' must be an array of strings.", 0)
			end
			for _, tag in options.Tags do
				if type(tag) ~= "string" then
					error("TestService registration: every entry in 'Tags' must be a string.", 0)
				end
				table.insert(tags, tag)
			end
		end
		if timeout ~= nil then
			if type(timeout) ~= "number" then
				error("TestService registration: 'TimeoutSec' must be a number.", 0)
			elseif not (timeout >= 0 and timeout <= 86400) then
				error(
					"TestService registration: 'TimeoutSec' must be from 0 to 86400 seconds (0 means TestService sets no timeout; the place's script timeout still applies).",
					0
				)
			end
		end
		return tags, timeout
	end
	local function makeSuite(service, name, tags, timeout)
		return make("TestSuite", { service = service, SuiteName = name, tags = tags, TimeoutSec = timeout or 30 })
	end
	local function register(suite, name, callback, options)
		if name == "" then
			error("RegisterTest: the test name must not be empty.", 0)
		end
		local own = fields[suite]
		local registry = registryOf(own.service)
		local extra, timeout = readOptions(options)
		local id = `{own.SuiteName}/{name}`
		for _, test in registry.tests do
			if fields[test].TestId == id then
				error(`RegisterTest: duplicate TestId '{id}'`, 0)
			end
		end
		local tags = table.clone(own.tags)
		for _, tag in extra do
			if not table.find(tags, tag) then
				table.insert(tags, tag)
			end
		end
		local test = make("TestCase", {
			SuiteName = own.SuiteName,
			TestId = id,
			TestName = name,
			TimeoutSec = timeout or own.TimeoutSec,
			tags = tags,
			callback = callback,
		})
		table.insert(registry.tests, test)
		changed(own.service, registry)
		return test
	end
	local function defaultSuite(service)
		local registry = registryOf(service)
		registry.suites.Default = registry.suites.Default or makeSuite(service, "Default", {})
		return registry.suites.Default
	end
	method("TestService", "RegisterSuite", function(service, name, options)
		if name == "" then
			error("TestService:RegisterSuite: the suite name must not be empty.", 0)
		end
		local registry = registryOf(service)
		local tags, timeout = readOptions(options)
		local suite = if name == "Default" then defaultSuite(service) else registry.suites[name]
		if not suite then
			suite = makeSuite(service, name, tags, timeout)
			registry.suites[name] = suite
			changed(service, registry)
		elseif options and next(options) ~= nil then
			local old = fields[suite]
			local same = #old.tags == #tags and old.TimeoutSec == (timeout or 30)
			for _, tag in tags do
				same = same and table.find(old.tags, tag) ~= nil
			end
			if not same then
				error(`TestService:RegisterSuite('{name}') was already registered with different options.`, 0)
			end
		end
		return suite
	end)
	method("TestService", "RegisterTest", function(service, ...)
		return register(defaultSuite(service), ...)
	end)
	method("TestSuite", "RegisterTest", register)
	method("TestService", "ListTests", function(service)
		return table.clone(registryOf(service).tests)
	end)
	method("TestService", "ResetTestRegistry", function(service)
		local registry = registryOf(service)
		if registry.running then
			error("TestService:ResetTestRegistry cannot be called while a test run is in progress.", 0)
		end
		registry.suites, registry.tests = {}, {}
		changed(service, registry)
	end)
	for _, class in { "TestSuite", "TestCase", "TestResult" } do
		method(class, "GetTestTags", function(o)
			return table.clone(fields[o].tags)
		end)
	end

	---- Checking
	local function equal(a, b, seen)
		if typeof(a) ~= typeof(b) then
			return false
		elseif type(a) ~= "table" or rawequal(a, b) then
			return a == b
		elseif seen[a] == b then
			return true
		end
		seen[a] = b
		for k, v in a do
			if not equal(v, b[k], seen) then
				return false
			end
		end
		for k in b do
			if a[k] == nil then
				return false
			end
		end
		return true
	end
	-- A value as a failure reports it: a table keeps its array part, or else its keys
	-- as strings, and one that holds itself or a key of another kind is "<table>".
	local function display(v)
		local open = {}
		local function copy(x)
			if type(x) == "thread" then
				return nil
			elseif type(x) ~= "table" then
				return x
			elseif open[x] then
				error("cycle", 0)
			end
			open[x] = true
			local out = {}
			if #x > 0 then
				for i, item in ipairs(x) do
					out[i] = copy(item)
				end
			else
				for k, item in x do
					if type(k) ~= "string" and type(k) ~= "number" then
						error("key", 0)
					end
					out[tostring(k)] = copy(item)
				end
			end
			open[x] = nil
			return out
		end
		local ok, out = pcall(copy, v)
		return if ok then out else "<table>"
	end
	local function printed(v)
		local kind = typeof(v)
		if kind == "number" then
			return string.format("%.20G", v)
		elseif kind == "table" then
			return "{}"
		elseif kind == "function" or kind == "Instance" then
			return kind
		end
		return tostring(v)
	end
	-- The script and line that called the check.
	local function caller()
		for level = 3, 60 do
			local f, line, source = debug.info(level, "fls")
			if not f then
				break
			elseif not host.forwarders[f] and source ~= "faults" and source ~= "physics" and source ~= "testing" then
				if line and line > 0 then
					local ok, fenv = pcall(host.environment, f)
					local script = ok and type(fenv) == "table" and rawget(fenv, "script")
					return if typeof(script) == "Instance" then script else nil, line
				end
				break
			end
		end
		return nil, -1
	end
	-- The test each TestCase is running now. Checks outside a run are ignored.
	local active = setmetatable({}, { __mode = "k" })
	host.ownChecks = host.ownChecks or {}
	local function check(name)
		local function compare(test, actual, expected, message)
			local run = active[test]
			if not run then
				return
			elseif message ~= nil and type(message) ~= "string" and type(message) ~= "number" then
				error(`TestCase:{name}: message must be a string or nil, got {typeof(message)}.`, 0)
			elseif equal(actual, expected, {}) then
				run.PassedChecks += 1
				return
			end
			run.FailedChecks += 1
			if #run.failures < LIMIT then
				local script, line = caller()
				table.insert(run.failures, make("TestFailure", {
					Line = line,
					Matcher = "equal",
					Message = if message == nil then MISMATCH else tostring(message),
					StackTrace = "",
					actual = display(actual),
					expected = display(expected),
					script = script,
				}))
			end
			if name == "Require" then
				run.stop = `Require failed: {if message == nil then "values are not equal" else message}`
				error(run.stop, 0)
			end
		end
		host.ownChecks[compare] = true
		method("TestCase", name, compare)
	end
	check("Check")
	check("Require")
	method("TestFailure", "GetActual", function(o)
		return fields[o].actual
	end)
	method("TestFailure", "GetExpected", function(o)
		return fields[o].expected
	end)
	method("TestFailure", "GetSource", function(o)
		local script = fields[o].script
		return if script and not host.isDestroyed(script) then script else nil
	end)
	method("TestExecutionContext", "Skip", function(context, reason)
		local run = active[fields[context].test]
		if run then
			run.skipped, run.SkipReason = true, reason or ""
			run.stop = if reason and reason ~= "" then `Test skipped: {reason}` else "Test skipped"
			error(run.stop, 0)
		end
	end)

	---- Running
	local FILTERS = { Suite = "string", TestId = "string", NamePattern = "string", IncludeTags = "table" }
	local function selected(registry, filter)
		filter = filter or {}
		local function refuse(text)
			error(`TestService:RunTestsAsync: {text}`, 0)
		end
		for key, value in filter do
			local kind = FILTERS[key]
			if not kind then
				refuse(`unknown filter field '{key}'. Valid fields: Suite, TestId, NamePattern, IncludeTags.`)
			elseif kind == "table" then
				if not isArray(value) then
					refuse(`filter field '{key}' must be an array of strings.`)
				end
				for _, tag in value do
					if type(tag) ~= "string" then
						refuse(`every entry in filter '{key}' must be a string.`)
					end
				end
			elseif type(value) ~= "string" then
				refuse(`filter field '{key}' must be a string.`)
			end
			if key ~= "NamePattern" and #value == 0 then
				refuse(`filter field '{key}' must not be empty.`)
			end
		end
		local out = {}
		for _, test in registry.tests do
			local own = fields[test]
			local tagged = not filter.IncludeTags
			for _, tag in filter.IncludeTags or {} do
				tagged = tagged or table.find(own.tags, tag) ~= nil
			end
			if
				tagged
				and (not filter.TestId or filter.TestId == own.TestId)
				and (not filter.Suite or filter.Suite == own.SuiteName)
				and (not filter.NamePattern or string.find(own.TestName, filter.NamePattern, 1, true))
			then
				table.insert(out, test)
			end
		end
		return out
	end
	local function ms(seconds)
		return `{math.floor(seconds * 1000)}ms`
	end
	local Status = Enum.TestCaseStatus
	-- Runs one test and returns its result, the reason it did not pass, and whether an
	-- error or timeout is that reason rather than a check.
	local function runTest(service, test)
		local own = fields[test]
		local run = { PassedChecks = 0, FailedChecks = 0, SkipReason = "", UncaughtError = "", failures = {}, tags = own.tags }
		run.SuiteName, run.TestId, run.TestName = own.SuiteName, own.TestId, own.TestName
		active[test] = run
		local started = host.clock()
		local waiting = coroutine.running()
		local done, thread, timer = false, nil, nil
		local ok, err = true, nil
		local function finish()
			done = true
			if timer then
				env.task.cancel(timer)
			end
			if coroutine.status(waiting) == "suspended" then
				env.task.defer(waiting)
			end
		end
		thread = env.task.spawn(function()
			ok, err = env.pcall(own.callback, test, make("TestExecutionContext", { test = test }))
			if not done then
				finish()
			end
		end)
		local timedOut = false
		if not done then
			if own.TimeoutSec > 0 then
				timer = env.task.delay(own.TimeoutSec, function()
					timer, timedOut = nil, true
					env.task.cancel(thread)
					finish()
				end)
			end
			coroutine.yield()
		end
		active[test] = nil
		run.Duration = host.clock() - started
		local reason, loud
		if not ok then
			log(service, MessageType.MessageError, tostring(err))
			if err ~= run.stop then
				run.UncaughtError = if (type(err) == "string" or type(err) == "number") and err ~= ""
					then tostring(err)
					else "Test callback raised a non-string error value; no message could be extracted. Throw a string to report a failure message."
				run.skipped = false
			end
		end
		if timedOut then
			run.Status, loud = Status.TimedOut, true
			reason = `Test timed out: exceeded TimeoutSec ({own.TimeoutSec}s)`
		elseif run.UncaughtError ~= "" then
			run.Status, reason, loud = Status.Fail, run.UncaughtError, true
		elseif run.FailedChecks > 0 then
			run.Status, reason = Status.Fail, fields[run.failures[1]].Message
		else
			run.Status = if run.skipped then Status.Skipped else Status.Pass
		end
		if run.Status == Status.Skipped then
			reason, loud = run.SkipReason, run.SkipReason ~= ""
		else
			run.SkipReason = ""
		end
		return make("TestResult", run), reason, loud
	end
	local KINDS = {
		[Status.Pass] = MessageType.MessageInfo,
		[Status.Skipped] = MessageType.MessageWarning,
		[Status.Fail] = MessageType.MessageError,
		[Status.TimedOut] = MessageType.MessageError,
	}
	method("TestService", "RunTestsAsync", function(service, filter)
		local registry = registryOf(service)
		if registry.running then
			error("TestService:RunTestsAsync request dropped: a test run is already in progress.", 0)
		end
		local tests = selected(registry, filter)
		registry.running = true
		local started, results, failed = host.clock(), {}, {}
		local counts = { [Status.Pass] = 0, [Status.Fail] = 0, [Status.TimedOut] = 0, [Status.Skipped] = 0 }
		for _, test in tests do
			local result, reason, loud = runTest(service, test)
			local own = fields[result]
			table.insert(results, result)
			counts[own.Status] += 1
			local kind = KINDS[own.Status]
			log(service, kind, `TestService: [{own.TestId}] {own.Status.Name} ({ms(own.Duration)}){if loud then `: {reason}` else ""}`)
			for _, failure in own.failures do
				local f = fields[failure]
				log(service, kind, `    - equal: expected {printed(f.expected)}, got {printed(f.actual)} -- {f.Message}`)
			end
			if kind == MessageType.MessageError then
				table.insert(failed, `TestService:   - {own.TestId} [{own.Status.Name}]: {reason}`)
			end
		end
		registry.running = false
		local run = {
			Duration = host.clock() - started,
			Passed = counts[Status.Pass],
			Failed = counts[Status.Fail] + counts[Status.TimedOut],
			Skipped = counts[Status.Skipped],
			Total = #tests,
			results = results,
		}
		run.Status = if run.Total == 0
			then Enum.TestRunStatus.NoTests
			elseif run.Failed > 0 then Enum.TestRunStatus.Fail
			elseif run.Passed > 0 then Enum.TestRunStatus.Pass
			else Enum.TestRunStatus.Skipped
		run.Summary = `{run.Passed} passed, {run.Failed} failed, {run.Skipped} skipped ({run.Total} total) in {ms(run.Duration)}`
		log(service, if run.Failed > 0 then MessageType.MessageError else MessageType.MessageInfo, `TestService: {run.Summary}`)
		if run.Total == 0 then
			log(
				service,
				MessageType.MessageWarning,
				"TestService: no tests ran (0 matched). If you passed a filter, check it matches a registered TestId/Suite/tag."
			)
		elseif failed[1] then
			log(service, MessageType.MessageError, "TestService: failed tests:")
			for _, line in failed do
				log(service, MessageType.MessageError, line)
			end
		end
		return make("TestRunResult", run)
	end)
	method("TestRunResult", "GetTests", function(o)
		return table.clone(fields[o].results)
	end)
	method("TestResult", "GetFailures", function(o)
		return table.clone(fields[o].failures)
	end)

	---- The older counters
	-- Every call but Message, Checkpoint and Done counts as a test. Only failures are
	-- logged, and none stops the script.
	local function count(service, key)
		local counts = registryOf(service).counts
		counts.TestCount += 1
		if key then
			counts[key] += 1
		end
	end
	local function report(service, ok, key, kind, text)
		count(service, if ok then nil else key)
		if not ok then
			log(service, kind, `TestService: {text}`)
		end
	end
	local ERROR, WARNING = MessageType.MessageError, MessageType.MessageWarning
	method("TestService", "Message", function(service, text)
		log(service, MessageType.MessageInfo, `TestService: {text}`)
	end)
	method("TestService", "Checkpoint", function(service, text)
		log(service, MessageType.MessageInfo, `TestService: checkpoint {text}`)
	end)
	method("TestService", "Done", function() end)
	method("TestService", "Check", function(service, ok, text)
		report(service, ok, "ErrorCount", ERROR, text)
	end)
	method("TestService", "Require", function(service, ok, text)
		report(service, ok, "ErrorCount", ERROR, `fatal {text}`)
	end)
	method("TestService", "Warn", function(service, ok, text)
		report(service, ok, "WarnCount", WARNING, text)
	end)
	method("TestService", "Error", function(service, text)
		report(service, false, "ErrorCount", ERROR, text)
	end)
	method("TestService", "Fail", function(service, text)
		report(service, false, "ErrorCount", ERROR, `fatal {text}`)
	end)
	-- A FunctionalTest reports to the TestService it is under.
	for name, entry in
		{
			Pass = {},
			Passed = {},
			Warn = { "WarnCount", WARNING },
			Error = { "ErrorCount", ERROR },
			Failed = { "ErrorCount", ERROR },
		}
	do
		method("FunctionalTest", name, function(o, text)
			local service = o:FindFirstAncestorOfClass("TestService")
			if not service then
				error("Can't find TestService", 0)
			end
			report(service, entry[1] == nil, entry[1], entry[2], text or "")
		end)
	end

	---- StudioTestService
	-- Studio itself starts and ends its test sessions, so a run has no arguments.
	method("StudioTestService", "GetTestArgs", function()
		return nil
	end)
	-- EndTest takes what a script may pass on, gives it to whoever ran the playtest, here
	-- as headless.testResult, and ends the session a moment later: players leave, and the
	-- server shuts down. Scripts that still run after that are stopped in Studio.
	local function plain(v, seen)
		local kind = env.typeof(v)
		if kind == "table" then
			if not seen[v] then
				seen[v] = true
				for k, item in v do
					plain(k, seen)
					plain(item, seen)
				end
			end
		elseif kind == "function" or kind == "thread" or kind == "Instance" then
			error("EndTest: contains unsupported type", 0)
		end
	end
	method("StudioTestService", "EndTest", function(service, value)
		if value == nil then
			error("Argument 1 missing or nil", 0)
		elseif not env.headless.studio or service:FindFirstAncestorOfClass("DataModel") ~= game then
			error("EndTest: can only be called from the server DataModel of a running Studio play session", 0)
		end
		plain(value, {})
		env.headless.testResult = value
		env.task.delay(0.2, function()
			for _, player in game:GetService("Players"):GetPlayers() do
				env.headless.leave(player)
			end
			env.headless.close()
		end)
	end)
	method("StudioTestService", "AddPlayers", function()
		error("AddPlayers: can only be called from the server DataModel of a running Studio test session", 0)
	end)
	method("StudioTestService", "LeaveTest", function()
		error("CanLeaveTest/LeaveTest: can only be called from the client DataModel of a running Studio test session", 0)
	end)
	method("TestService", "isFeatureEnabled", function(_, name)
		error(`Flag {name} referenced from Lua isn't defined in C++ code`, 0)
	end)
	method("StudioTestService", "CanLeaveTest", function(service)
		if service:FindFirstAncestorOfClass("DataModel") == game then
			error("CanLeaveTest/LeaveTest: can only be called from the client DataModel of a running Studio test session", 0)
		end
		return false
	end)
end
