return function(host, env)
	local headless, method, event = env.headless, host.method, host.event
	local function fire(o, key, ...)
		event(o, key):fire(...)
	end
	-- Web streams, in Studio only. headless.webStream(kind, request) answers a new
	-- client one frame later with {StatusCode, Headers, Messages, Close}: a status
	-- outside 200-299 fires Error, otherwise Opened fires with the raw Headers and the
	-- Messages arrive one a frame, then the server closes when Close is set; raising
	-- fires Error with status 0. headless.streamMessage(client, text),
	-- headless.closeStream(client) and headless.failStream(client, code, message) act
	-- as the server later. Clients are appended to headless.webStreams as
	-- {kind, url, method, headers, body, sent, state}, and WebSocket Sends to sent.
	do
		headless.webStreams = {}
		local streams = {}
		local State = Enum.WebStreamClientState
		host.derive("WebStreamClient", {
			ConnectionState = {
				function(o)
					local r = streams[o]
					return if r then State[r.state] else State.Closed
				end,
			},
		})
		for _, key in { "Opened", "MessageReceived", "Error", "Closed" } do
			host.property("WebStreamClient", key, function(o)
				return event(o, key)
			end)
		end
		local function setState(client, r, state)
			r.state = state
			r.record.state = state
			event(client, "ConnectionState"):fire()
			event(client, "Changed"):fire("ConnectionState")
		end
		local function live(r)
			return r.state == "Connecting" or r.state == "Open"
		end
		local function close(client, r)
			if live(r) then
				setState(client, r, "Closed")
				fire(client, "Closed")
			end
		end
		local function fail(client, r, code, message)
			if live(r) then
				setState(client, r, "Error")
				fire(client, "Error", code, message)
			end
		end
		local function pump(client, r)
			if r.pumping then
				return
			end
			r.pumping = true
			env.task.spawn(function()
				while r.state == "Open" and (r.queue[1] or r.closeAfter) do
					env.task.wait()
					if r.state ~= "Open" then
						break
					end
					local m = table.remove(r.queue, 1)
					if m then
						fire(client, "MessageReceived", m)
					elseif r.closeAfter then
						close(client, r)
					end
				end
				r.pumping = false
			end)
		end
		local function stream(client)
			local r = typeof(client) == "Instance" and streams[client]
			return r or error("Expected a WebStreamClient", 3)
		end
		function headless.streamMessage(client, text)
			local r = stream(client)
			table.insert(r.queue, tostring(text))
			pump(client, r)
		end
		function headless.closeStream(client)
			close(client, stream(client))
		end
		function headless.failStream(client, code, message)
			fail(client, stream(client), code or 0, message or "")
		end
		method("HttpService", "CreateWebStreamClient", function(service, kind, o)
			if headless.studio ~= true then
				error("CreateWebStreamClient is only available in Studio", 2)
			elseif service.Parent ~= game then
				error("Http requests can only be executed by game server", 2)
			elseif typeof(kind) ~= "EnumItem" or kind.EnumType ~= Enum.WebStreamClientType then
				error(`Unable to cast {typeof(kind)} to WebStreamClientType`, 2)
			end
			local verb = host.checkRequest(o)
			if not headless.webStream then
				host.limit("missingHttpFixture")
				error("No headless.webStream fixture for " .. host.reveal(o.Url), 2)
			end
			local open = 0
			for _, r in streams do
				if live(r) then
					open += 1
				end
			end
			if open >= 4 then
				error("At most four web stream clients can be open at once", 2)
			end
			local headers = {}
			for k, v in o.Headers or {} do
				headers[k] = host.reveal(v)
			end
			local record = {
				kind = kind.Name,
				url = host.reveal(o.Url),
				method = verb,
				headers = headers,
				body = o.Body,
				sent = {},
				state = "Connecting",
			}
			table.insert(headless.webStreams, record)
			local client = Instance.new("WebStreamClient")
			local r = { state = "Connecting", record = record, queue = {}, kind = kind }
			streams[client] = r
			env.task.delay(0, function()
				if r.state ~= "Connecting" then
					return
				end
				local request = { Url = record.url, Method = verb, Headers = table.clone(headers), Body = o.Body }
				local ok, reply = pcall(headless.webStream, kind.Name, request)
				if not ok then
					return fail(client, r, 0, tostring(reply))
				end
				reply = reply or {}
				local code = reply.StatusCode or 200
				if code < 200 or code > 299 then
					return fail(client, r, code, reply.Error or host.httpReasons[code] or "")
				end
				setState(client, r, "Open")
				fire(client, "Opened", code, reply.Headers or "")
				for _, m in reply.Messages or {} do
					table.insert(r.queue, tostring(m))
				end
				r.closeAfter = reply.Close == true
				pump(client, r)
			end)
			return client
		end)
		method("WebStreamClient", "Close", function(client)
			close(client, stream(client))
		end)
		-- Only a WebSocket sends; other clients ignore the data.
		method("WebStreamClient", "Send", function(client, data)
			if type(data) ~= "string" then
				error(`Unable to cast {typeof(data)} to string`, 2)
			end
			local r = stream(client)
			if r.kind == Enum.WebStreamClientType.WebSocket and live(r) then
				table.insert(r.record.sent, data)
			end
		end)
	end
end
