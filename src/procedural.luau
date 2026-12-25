-- ProceduralModels. The Generator module's OnGenerate fills a GeneratedFolder with
-- parts around the origin at a scale of 1, which move to the model's pivot and scale
-- and replace what its "Generated" folder held. A model in a DataModel regenerates on
-- the next resumption point after its Size, an attribute, its Generator or the
-- module's source or sandboxing changes; ForceGeneration does so at once, in or out of
-- one. Errors, the placeholder, attributes, pivots and scales follow what Studio did
-- on 2026-12-22.
return function(host, env)
	local method, task = host.method, env.task
	local states, inside, primaries = {}, {}, {}

	local function outputOf(m)
		local folder = m:FindFirstChild("Generated")
		return if folder and folder.ClassName == "GeneratedFolder" then folder else nil
	end
	-- What a generation depends on. Scaling the model scales its Size and its contents
	-- together, so the size counts at a scale of 1.
	local function inputs(m)
		local g = m.Generator
		return {
			generator = g,
			source = g and g.Source,
			sandboxed = g and g.Sandboxed,
			capabilities = g and g.Capabilities,
			size = m.Size / host.scaleOf(m),
			attributes = m:GetAttributes(),
		}
	end
	local function same(a, b)
		if
			a.generator ~= b.generator
			or a.source ~= b.source
			or a.sandboxed ~= b.sandboxed
			or a.capabilities ~= b.capabilities
			or (a.size - b.size).Magnitude > 1e-4 * math.max(1, a.size.Magnitude)
		then
			return false
		end
		for k, v in a.attributes do
			if b.attributes[k] ~= v then
				return false
			end
		end
		for k in b.attributes do
			if a.attributes[k] == nil then
				return false
			end
		end
		return true
	end
	-- A clone, or a model a place saved, already holds what its inputs gave.
	local function stateOf(m, changed)
		local s = states[m]
		if not s then
			s = { error = "" }
			local folder = outputOf(m)
			if folder and #folder:GetChildren() > 0 and not changed then
				s.done = inputs(m)
			end
			states[m] = s
		end
		return s
	end
	local function pending(m)
		local s = stateOf(m)
		return m.Generator ~= nil and not (s.done and same(s.done, inputs(m)))
	end
	local function setError(m, message)
		local s = stateOf(m)
		if s.error ~= message then
			s.error = message
			host.propertyChanged(m, "GenerationError")
			for _, copy in host.replicas(m) do
				host.onCopy(copy, function()
					host.propertyChanged(copy, "GenerationError")
				end)
			end
		end
	end

	-- Studio's placeholder for a failed generation: a red wireframe box of the model's
	-- Size and the word OOF, a MeshPart.
	local function placeholder(m, folder)
		local size = m.Size
		local function block(class, at, extent, transparency)
			local p = Instance.new(class)
			p.Anchored, p.CanCollide = true, false
			p.Material, p.Color = Enum.Material.SmoothPlastic, Color3.new(0.898039, 0, 0)
			p.Transparency = transparency
			p.Size, p.CFrame = extent:Max(Vector3.one * 0.001), CFrame.new(at)
			p.Parent = folder
			return p
		end
		block("Part", Vector3.zero, size - Vector3.one, 0.8)
		local x, y, z = (size.X - 1) / 2, (size.Y - 1) / 2, (size.Z - 1) / 2
		for _, a in { -1, 1 } do
			for _, b in { -1, 1 } do
				block("Part", Vector3.new(a * x, 0, b * z), Vector3.new(1, size.Y, 1), 0)
				block("Part", Vector3.new(0, a * y, b * z), Vector3.new(size.X - 2, 1, 1), 0)
				block("Part", Vector3.new(a * x, b * y, 0), Vector3.new(1, 1, size.Z - 2), 0)
			end
		end
		-- The word's size, a line fitted to Studio's at three sizes.
		local least = math.min(size.X, size.Y, size.Z)
		local word = Vector3.new(0.95183, 0.06367, 0.29988) * least - Vector3.new(1.812, 0.1849, 0.5709)
		block("MeshPart", Vector3.zero, word, 0).Name = "OOF!"
	end

	-- Moves a finished folder's contents into the model, at its pivot and scale.
	local function place(m, folder, primary)
		local base, scale = m:GetPivot(), host.scaleOf(m)
		local holder = Instance.new("Model")
		for _, child in folder:GetChildren() do
			child.Parent = holder
		end
		holder.WorldPivot = CFrame.identity
		if scale ~= 1 then
			holder:ScaleTo(scale)
		end
		for _, o in holder:GetDescendants() do
			if o:IsA("BasePart") then
				o.CFrame = base * o.CFrame
			elseif o:IsA("Model") and not o.PrimaryPart then
				o.WorldPivot = base * o:GetPivot()
			end
		end
		local out = outputOf(m)
		if not out then
			out = Instance.new("GeneratedFolder")
			out.Name = "Generated"
			out.Parent = m
		end
		out:ClearAllChildren()
		for _, child in holder:GetChildren() do
			child.Parent = out
		end
		if primary and primary:IsDescendantOf(m) then
			-- The model's pivot stays where it was, whatever part is its primary.
			primary.PivotOffset = primary.CFrame:ToObjectSpace(base)
			m.PrimaryPart = primary
		elseif m.PrimaryPart and not m.PrimaryPart:IsDescendantOf(m) then
			m.PrimaryPart = nil
			m.WorldPivot = base
		end
	end

	-- The generator's definition, loaded once for each source in the context that
	-- generates, server or client.
	local loaded = {}
	local function definition(m, module)
		local context = host.contextOf(m) or "server"
		loaded[context] = loaded[context] or {}
		local entry = loaded[context][module]
		if not entry or entry.source ~= module.Source then
			local ok, value = pcall(function()
				return host.compileModule(module, m)()
			end)
			entry = { source = module.Source, ok = ok, value = value }
			loaded[context][module] = entry
		end
		if not entry.ok then
			return nil, "Error loading Generator module"
		end
		local def = entry.value
		if
			type(def) ~= "table"
			or type(def.OnGenerate) ~= "function"
			or (def.Attributes ~= nil and type(def.Attributes) ~= "table")
		then
			return nil, "Invalid Generator module setup"
		end
		return def
	end
	-- Runs a generation in the calling thread, which may yield, and returns whether it
	-- worked, or nil when the model left meanwhile.
	local function generate(m, stillHere)
		local s = stateOf(m)
		local folder = Instance.new("GeneratedFolder")
		folder.Name = "Folder"
		local def, message = definition(m, m.Generator)
		if def then
			-- The module's attributes are defaults; values of other types are left out.
			for name, value in def.Attributes or {} do
				if m:GetAttribute(name) == nil then
					pcall(m.SetAttribute, m, name, value)
				end
			end
		end
		local taken = inputs(m)
		if def then
			local parameters = { Attributes = m:GetAttributes(), Size = taken.size }
			-- The simulator has no frame budget to exceed, so Pause never waits.
			function parameters.Pause() end
			local co = coroutine.running()
			inside[co] = true
			local result = table.pack(pcall(def.OnGenerate, parameters, folder))
			inside[co] = nil
			if not result[1] then
				message = tostring(result[2])
			elseif result.n > 1 then
				message = `OnGenerate returned {result.n - 1} values, it must return none.`
			end
		end
		if not stillHere() then
			return nil
		end
		local primary = primaries[folder]
		primaries[folder] = nil
		if message then
			folder:ClearAllChildren()
			placeholder(m, folder)
			primary = nil
		end
		s.done = taken
		place(m, folder, primary)
		folder:Destroy()
		setError(m, message or "")
		return message == nil
	end

	local function finish(s, ok)
		local waiting = s.waiting or {}
		s.waiting = nil
		for _, co in waiting do
			task.defer(co, ok)
		end
	end
	local function here(m)
		return not host.isDestroyed(m) and m:FindFirstAncestorOfClass("DataModel") ~= nil
	end
	-- Generates on the next resumption point, again while inputs keep changing.
	local function schedule(m)
		local s = stateOf(m)
		if s.thread or s.scheduled or not here(m) or host.original(m) or not pending(m) then
			return
		end
		s.scheduled = true
		local function begin()
			s.scheduled = nil
			if s.thread or not here(m) or not pending(m) then
				return finish(s, here(m) and s.error == "")
			end
			s.thread = coroutine.running()
			local mine = s.thread
			local ok = generate(m, function()
				return s.thread == mine and here(m)
			end)
			if s.thread ~= mine then
				return
			end
			s.thread = nil
			if ok ~= nil and pending(m) then
				return schedule(m)
			end
			finish(s, ok == true)
		end
		if host.contextOf(m) then
			host.onCopy(m, function()
				task.defer(begin)
			end)
		else
			host.onServer(function()
				task.defer(begin)
			end)
		end
	end
	local function cancel(m)
		local s = states[m]
		if s and s.thread then
			local co = s.thread
			s.thread = nil
			if co ~= coroutine.running() and coroutine.status(co) == "suspended" then
				inside[co] = nil
				task.cancel(co)
			end
		end
	end

	host.watchChanges(function(o, key)
		if key == "Parent" then
			local list = {}
			if o:IsA("ProceduralModel") then
				table.insert(list, o)
			end
			if o:FindFirstChildWhichIsA("ProceduralModel", true) then
				for _, d in o:GetDescendants() do
					if d:IsA("ProceduralModel") then
						table.insert(list, d)
					end
				end
			end
			for _, m in list do
				if here(m) then
					schedule(m)
				elseif states[m] then
					cancel(m)
					finish(states[m], false)
				end
			end
		elseif o.ClassName == "ProceduralModel" then
			if key == "Size" or key == "Generator" or string.sub(key, 1, 1) == "@" then
				stateOf(o, true)
				schedule(o)
			end
		elseif o.ClassName == "ModuleScript" and (key == "Source" or key == "Sandboxed" or key == "Capabilities") then
			for m in states do
				if not host.isDestroyed(m) and m.Generator == o then
					schedule(m)
				end
			end
		end
	end, nil, function(class, key)
		if key == "Parent" then
			return class == "ProceduralModel" or "inside"
		end
		return class == "ProceduralModel" or class == "ModuleScript"
	end)

	method("ProceduralModel", "ForceGeneration", function(m)
		local original = host.original(m)
		if original then
			m = original
			return not pending(m) and stateOf(m).error == ""
		end
		local s = stateOf(m)
		if not pending(m) then
			return s.error == ""
		elseif inside[coroutine.running()] then
			error("ForceGeneration cannot be called inside a generator", 2)
		end
		cancel(m)
		local ok
		local current = true
		local co = task.spawn(function()
			ok = generate(m, function()
				return current
			end)
		end)
		if coroutine.status(co) ~= "dead" then
			-- A generator that yields cannot finish now, so it runs as scheduled instead.
			current = false
			inside[co] = nil
			task.cancel(co)
			schedule(m)
			return false
		end
		if s.waiting and not s.scheduled then
			finish(s, ok == true)
		end
		return ok == true and not pending(m)
	end)
	method("ProceduralModel", "WaitForGenerationAsync", function(m)
		if not here(m) then
			error("ProceduralModel outside the DataModel will not generate, can't wait for generation.", 2)
		end
		m = host.original(m) or m
		local s = stateOf(m)
		schedule(m)
		if not (s.scheduled or s.thread) then
			return s.error == ""
		end
		s.waiting = s.waiting or {}
		table.insert(s.waiting, coroutine.running())
		return coroutine.yield()
	end)
	host.derive("ProceduralModel", {
		GenerationError = {
			function(m)
				return stateOf(host.original(m) or m).error
			end,
		},
		Generator = {
			function(m)
				return host.rawGet(m, "Generator")
			end,
			function(_, v)
				if v ~= nil and (typeof(v) ~= "Instance" or not v:IsA("ModuleScript")) then
					local got = if typeof(v) == "Instance" then v.ClassName else typeof(v)
					error(`Expected ModuleScript got {got} for ProceduralModel.Generator.`, 0)
				end
			end,
		},
	})
	-- Anything but a part inside the folder leaves the model without a primary part.
	method("GeneratedFolder", "SetPrimaryPart", function(folder, part)
		if part ~= nil and typeof(part) ~= "Instance" then
			error("Unable to cast value to Object", 2)
		end
		primaries[folder] = if part and part:IsA("BasePart") and part:IsDescendantOf(folder) then part else nil
	end)
	for _, d in env.game:GetDescendants() do
		if d:IsA("ProceduralModel") then
			schedule(d)
		end
	end
end
