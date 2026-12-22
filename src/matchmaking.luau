-- MatchmakingService server attributes. headless.serverAttributes gives the schema
-- and starting values that Roblox's matchmaking configuration would, and
-- InitializeServerAttributesForStudio replaces them in Studio. Errors are returned,
-- not raised, with the messages Studio gave on 2026-12-22. Studio does not enforce the
-- documented limit of 50 characters, so neither does this.
return function(host, env)
	local method, headless = host.method, env.headless
	local TYPES = { string = "a string", number = "a number", boolean = "boolean" }
	local held
	local function values()
		if not held then
			held = {}
			for name, v in headless.serverAttributes or {} do
				if type(name) ~= "string" or not TYPES[type(v)] then
					error(`headless.serverAttributes maps names to strings, numbers or booleans, got {tostring(name)}`, 3)
				end
				held[name] = v
			end
		end
		return held
	end
	-- Attributes belong to the server: a client finds none.
	local function find(service, name)
		if name == nil then
			error("Argument 1 missing or nil", 3)
		end
		name = tostring(name)
		local v = nil
		if service:FindFirstAncestorOfClass("DataModel") == game then
			v = values()[name]
		end
		return name, v
	end
	method("MatchmakingService", "GetServerAttribute", function(service, name)
		local key, v = find(service, name)
		if v == nil then
			return nil, `Server attribute '{key}' not found`
		end
		return v, nil
	end)
	method("MatchmakingService", "SetServerAttribute", function(service, name, value)
		local key, v = find(service, name)
		if value == nil then
			error("Argument 2 missing or nil", 2)
		elseif v == nil then
			return false, `Server attribute '{key}' not found`
		elseif type(value) ~= type(v) then
			return false, `Value for attribute '{key}' must be {TYPES[type(v)]}`
		end
		values()[key] = value
		return true, nil
	end)
	method("MatchmakingService", "InitializeServerAttributesForStudio", function(service, attributes)
		if attributes == nil then
			error("Argument 1 missing or nil", 2)
		elseif type(attributes) ~= "table" then
			error(`Unable to cast {typeof(attributes)} to Dictionary`, 2)
		elseif #attributes > 0 then
			error("Unable to cast Array to Dictionary", 2)
		elseif not game:GetService("RunService"):IsStudio() or service:FindFirstAncestorOfClass("DataModel") ~= game then
			return true, nil
		end
		local new = {}
		for name, v in attributes do
			if not TYPES[type(v)] then
				return false, `Invalid type for server attribute: '{tostring(name)}'`
			end
			new[tostring(name)] = v
		end
		held = new
		return true, nil
	end)
end
