-- GenerationService mesh and model generation and TextGenerator, from fixtures.
-- Nothing reaches Roblox's models. Each request is appended to
-- headless.generations with its kind and inputs.
return function(host, env)
	local method, headless, task = host.method, env.headless, env.task
	headless.generations = {}
	local function shown(v)
		return if type(v) == "number" then "double" else typeof(v)
	end
	local count = 0
	local function newId(prefix)
		count += 1
		return string.format("%s-%08x-%04x", prefix, host.seed, count)
	end
	local function isServer(svc)
		local players = svc.Parent and svc.Parent:FindFirstChildOfClass("Players")
		return not (players and players.LocalPlayer)
	end
	-- headless.generationError, a string or a function of the request's kind and
	-- inputs, fails a request with that message, such as "Moderation failed".
	local function failure(kind, inputs)
		local e = headless.generationError
		if type(e) == "function" then
			e = e(kind, inputs)
		end
		return if type(e) == "string" then e else nil
	end
	-- Requests take headless.generationTime seconds, one frame by default.
	local function wait()
		local t = headless.generationTime
		task.wait(if type(t) == "number" then t else nil)
	end
	-- A placeholder MeshPart of the given size, at the origin.
	local function part(name, size)
		local p = Instance.new("MeshPart")
		p.Name, p.Size = name, size
		return p
	end

	-- GenerateMeshAsync runs on the server. The mesh is headless.generatedMeshes[prompt]
	-- (a MeshPart or a Model, or a function of the prompt, player and options),
	-- cloned, or else a placeholder MeshPart of the SuggestedSize, 4 studs a side by
	-- default. With a callback, a HighQualityMesh intermediate result comes first.
	local meshes = {}
	method("GenerationService", "GenerateMeshAsync", function(svc, inputs, player, options, onIntermediate)
		if not isServer(svc) then
			error("GenerateMeshAsync can only be called from the server", 2)
		elseif type(inputs) ~= "table" or type(inputs.Prompt) ~= "string" then
			error("GenerateMeshAsync needs inputs with a Prompt string", 2)
		elseif not (typeof(player) == "Instance" and player:IsA("Player")) then
			error(`Unable to cast {shown(player)} to Player`, 2)
		elseif options ~= nil and type(options) ~= "table" then
			error(`Unable to cast {shown(options)} to Dictionary`, 2)
		elseif onIntermediate ~= nil and type(onIntermediate) ~= "function" then
			error(`Unable to cast {shown(onIntermediate)} to function`, 2)
		end
		local size = options and options.SuggestedSize
		if size ~= nil and (typeof(size) ~= "Vector3" or size.X <= 0 or size.Y <= 0 or size.Z <= 0) then
			error("Size dimensions must all be greater than 0", 2)
		end
		local entry = { kind = "mesh", player = player, prompt = inputs.Prompt, options = options or {} }
		table.insert(headless.generations, entry)
		wait()
		local e = failure("mesh", inputs)
		if e then
			entry.error = e
			error(e, 2)
		end
		local fixture = (headless.generatedMeshes or {})[inputs.Prompt]
		if type(fixture) == "function" then
			fixture = fixture(inputs.Prompt, player, options or {})
		end
		local id = newId("gen")
		entry.generationId = id
		if typeof(fixture) == "Instance" then
			meshes[id] = { source = fixture }
		else
			meshes[id] = { size = size or Vector3.one * 4 }
		end
		if onIntermediate then
			local early = newId("gen")
			meshes[early] = meshes[id]
			onIntermediate(Enum.IntermediateMeshGenerationResult.HighQualityMesh, early, "")
		end
		return id, ""
	end)
	-- On a client, a generation loads once, as a Model holding the MeshPart (a
	-- fixture's Model as it is). It is not replicated.
	method("GenerationService", "LoadGeneratedMeshAsync", function(svc, id)
		if isServer(svc) then
			error("LoadGeneratedMeshAsync can only be called from a client", 2)
		elseif type(id) ~= "string" then
			error(`Unable to cast {shown(id)} to string`, 2)
		end
		task.wait()
		local m = meshes[id]
		if not m then
			error(`LoadGeneratedMeshAsync: unknown generation {id}`, 2)
		elseif m.loaded then
			error(`LoadGeneratedMeshAsync: generation {id} has already been loaded`, 2)
		end
		m.loaded = true
		local model
		if m.source and m.source:IsA("Model") then
			model = m.source:Clone()
		else
			model = Instance.new("Model")
			local mesh = if m.source then m.source:Clone() else part("GeneratedMesh", m.size)
			mesh.Parent = model
			model.PrimaryPart = mesh
		end
		model.Name = "GeneratedMesh"
		return model
	end)

	-- GenerateModelAsync takes a TextPrompt, an Image or both, and a schema of either
	-- PredefinedSchema (Car5 or Body1) or SchemaDefinition.Groups. The model is
	-- headless.generatedModels[TextPrompt] (a Model, or a function of the inputs and
	-- schema), cloned, or else one child Model per group holding a placeholder
	-- MeshPart of the group's name: the body Size big (4 studs a side by default)
	-- and the other groups 1 stud. Car5's groups are body and the front left, front
	-- right, rear left and rear right wheels; Body1's is body.
	local SCHEMAS = {
		Car5 = { "body", "front left wheel", "front right wheel", "rear left wheel", "rear right wheel" },
		Body1 = { "body" },
	}
	local function groupsOf(schema)
		if type(schema) ~= "table" then
			error(`Unable to cast {shown(schema)} to GenerateModelSchema`, 3)
		end
		local predefined, custom = schema.PredefinedSchema, schema.SchemaDefinition
		if (predefined == nil) == (custom == nil) then
			error("The schema needs exactly one of PredefinedSchema and SchemaDefinition", 3)
		elseif predefined ~= nil then
			local groups = SCHEMAS[predefined]
			if not groups then
				error(`Unknown PredefinedSchema {tostring(predefined)}`, 3)
			end
			return groups
		end
		local groups = type(custom) == "table" and custom.Groups
		if type(groups) ~= "table" or #groups == 0 then
			error("SchemaDefinition needs a Groups array of part names", 3)
		end
		for _, name in groups do
			if type(name) ~= "string" then
				error("SchemaDefinition Groups must be strings", 3)
			end
		end
		return groups
	end
	local function modelOf(groups, size)
		local model = Instance.new("Model")
		for _, name in groups do
			local group = Instance.new("Model")
			group.Name = name
			local mesh = part(name, if name == "body" then size else Vector3.one)
			mesh.Parent = group
			group.PrimaryPart = mesh
			group.Parent = model
		end
		return model
	end
	local function checkInputs(inputs)
		if type(inputs) ~= "table" then
			error(`Unable to cast {shown(inputs)} to GenerateModelInputs`, 3)
		elseif inputs.TextPrompt == nil and inputs.Image == nil then
			error("GenerateModelAsync needs a TextPrompt or an Image", 3)
		elseif inputs.TextPrompt ~= nil and type(inputs.TextPrompt) ~= "string" then
			error("TextPrompt must be a string", 3)
		elseif inputs.Image ~= nil and typeof(inputs.Image) ~= "Content" then
			error("Image must be a Content", 3)
		elseif inputs.Size ~= nil and typeof(inputs.Size) ~= "Vector3" then
			error("Size must be a Vector3", 3)
		end
	end
	method("GenerationService", "GenerateModelAsync", function(_, inputs, schema, _options)
		checkInputs(inputs)
		local groups = groupsOf(schema)
		local entry = { kind = "model", inputs = inputs, schema = schema }
		table.insert(headless.generations, entry)
		wait()
		local e = failure("model", inputs)
		if e then
			entry.error = e
			error(e, 2)
		end
		local fixture = inputs.TextPrompt and (headless.generatedModels or {})[inputs.TextPrompt]
		if type(fixture) == "function" then
			fixture = fixture(inputs, schema)
		end
		local model = if typeof(fixture) == "Instance" then fixture:Clone() else modelOf(groups, inputs.Size or Vector3.one * 4)
		local uuid = newId("model")
		entry.uuid = uuid
		return model, { UUID = uuid }
	end)

	-- TextGenerator answers from headless.textGeneration: a function of the request,
	-- or a table of replies by UserPrompt. The function gets SystemPrompt,
	-- UserPrompt, MaxTokens, JsonSchema, Temperature and TopP clamped to Roblox's
	-- ranges, Seed and History, the earlier turns of the conversation its
	-- ContextToken carries, and returns the text. Each reply gets a new
	-- ContextToken. Requests are limited to 100 a minute per server.
	local conversations, recent = {}, {}
	method("TextGenerator", "GenerateTextAsync", function(gen, request)
		if type(request) ~= "table" then
			error(`Unable to cast {shown(request)} to Dictionary`, 2)
		end
		local prompt, token, maxTokens = request.UserPrompt, request.ContextToken, request.MaxTokens
		if prompt ~= nil and type(prompt) ~= "string" then
			error("UserPrompt must be a string", 2)
		elseif token ~= nil and type(token) ~= "string" then
			error("ContextToken must be a string", 2)
		elseif maxTokens ~= nil and (type(maxTokens) ~= "number" or math.floor(maxTokens + 0.5) < 1) then
			error("MaxTokens must be an integer of at least 1", 2)
		elseif request.JsonSchema ~= nil and type(request.JsonSchema) ~= "string" then
			error("JsonSchema must be a string", 2)
		end
		local now = host.clock()
		while recent[1] and recent[1] <= now - 60 do
			table.remove(recent, 1)
		end
		if #recent >= 100 then
			error("GenerateTextAsync: rate limit exceeded", 2)
		end
		table.insert(recent, now)
		local history = table.clone(token and conversations[token] or {})
		local info = {
			SystemPrompt = gen.SystemPrompt,
			UserPrompt = prompt or "",
			MaxTokens = if maxTokens then math.floor(maxTokens + 0.5) else nil,
			JsonSchema = request.JsonSchema,
			Temperature = math.clamp(gen.Temperature, 0.4, 1),
			TopP = math.clamp(gen.TopP, 0.5, 1),
			Seed = math.modf(gen.Seed),
			History = history,
		}
		table.insert(headless.generations, { kind = "text", generator = gen, request = info })
		task.wait()
		local fixture = headless.textGeneration
		local text
		if type(fixture) == "function" then
			text = fixture(info)
		elseif type(fixture) == "table" then
			text = fixture[info.UserPrompt]
		end
		if type(text) ~= "string" then
			host.limit("missingTextGeneration")
			error(`GenerateTextAsync: no text generation fixture for "{info.UserPrompt}"`, 2)
		end
		table.insert(history, { UserPrompt = info.UserPrompt, GeneratedText = text })
		local next = newId("ctx")
		conversations[next] = history
		return { GeneratedText = text, ContextToken = next, Model = "rbx-headless-fixture" }
	end)
end
