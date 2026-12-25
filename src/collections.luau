-- CollectionService:CreateCollection: live groups of the descendants of a root
-- that match a selector. Membership is checked again at the next resumption
-- point after a change a query can see, and every frame for queries that
-- compare properties or use :in-radius, since the simulator moves parts and
-- sets some properties itself. Returns the hook physics.luau calls on changes.
return function(host, env, heartbeat, isDestroyed)
	local task = env.task

	-- Selector grammar: the QueryDescendants grammar, plus >, <, >= and <= in
	-- property and attribute filters and :in-radius(studs, selector).
	local function lex(text)
		local tokens, i, depth = {}, 1, 0
		while i <= #text do
			local c = string.sub(text, i, i)
			if string.match(c, "%s") then
				i += 1
			elseif c == '"' then
				local close = string.find(text, '"', i + 1, true)
				if not close then
					error("Expected '\"' to complete a quoted value", 0)
				end
				table.insert(tokens, { kind = "value", value = string.sub(text, i + 1, close - 1) })
				i = close + 1
			elseif (c == ">" or c == "<") and depth > 0 then
				local op = if string.sub(text, i + 1, i + 1) == "=" then c .. "=" else c
				table.insert(tokens, { kind = op })
				i += #op
			elseif c == ">" then
				local op = if string.sub(text, i + 1, i + 1) == ">" then ">>" else ">"
				table.insert(tokens, { kind = op })
				i += #op
			elseif string.match(c, "[%w_%-]") then
				local word = string.match(text, "^[%w_%-]+", i)
				i += #word
				-- A property's value keeps its points, as in Enum.Material.Wood.
				if depth > 0 then
					local rest = string.match(text, "^[%w_%-%.]*", i)
					word ..= rest
					i += #rest
				end
				table.insert(tokens, { kind = "ident", value = word })
			else
				if c == "[" then
					depth += 1
				elseif c == "]" then
					depth = math.max(depth - 1, 0)
				end
				table.insert(tokens, { kind = c })
				i += 1
			end
		end
		return tokens
	end

	local COMPARE = { ["="] = true, [">"] = true, ["<"] = true, [">="] = true, ["<="] = true }
	local SIMPLE = { ident = true, ["."] = true, ["#"] = true, ["["] = true, [":"] = true }
	local usesProperty, usesRadius
	local function parse(text)
		local tokens, pos = lex(text), 1
		local function peek()
			local t = tokens[pos]
			return t and t.kind
		end
		local function eat(kind)
			if peek() == kind then
				pos += 1
				return true
			end
			return false
		end
		local function ident(what)
			local t = tokens[pos]
			if not t or t.kind ~= "ident" then
				error(`Expected identifier for {what}`, 0)
			end
			pos += 1
			return t.value
		end
		local function value()
			local t = tokens[pos]
			if not t or (t.kind ~= "ident" and t.kind ~= "value") then
				error("Expected a property value", 0)
			end
			pos += 1
			return t.value
		end
		local function combinator()
			if eat(">") then
				return ">"
			elseif eat(">>") then
				return ">>"
			end
			return nil
		end
		local list
		local function bracket()
			local attribute = eat("$")
			local name = ident(if attribute then "an attribute name" else "a property name")
			if attribute and eat("]") then
				return { kind = "hasAttribute", name = name }
			end
			local op = peek()
			if not COMPARE[op] then
				error("comparison operator expected after property name", 0)
			end
			pos += 1
			local v = value()
			if not eat("]") then
				error("Expected ']' to complete a property filter", 0)
			end
			if not attribute then
				usesProperty[name] = true
			end
			return { kind = if attribute then "attribute" else "property", name = name, op = op, value = v }
		end
		local function pseudo()
			if peek() == ":" then
				error("Pseudo-instance selectors are not allowed", 0)
			end
			local kind = ident("a pseudo-class name")
			if kind ~= "not" and kind ~= "has" and kind ~= "in-radius" then
				error(`Pseudo-class '{kind}' filter is not supported`, 0)
			elseif not eat("(") then
				error(`'(' expected after '{kind}'`, 0)
			end
			local node
			if kind == "not" or kind == "has" then
				node = { kind = kind, list = list() }
			else
				local radius = tonumber(value())
				if not radius or not eat(",") then
					error("Expected ':in-radius(studs, selector)'", 0)
				end
				usesRadius = true
				node = { kind = "radius", radius = radius, list = list() }
			end
			if not eat(")") then
				error(`Expected ')' to complete a '{kind}' filter`, 0)
			end
			return node
		end
		local function compound()
			local simples = {}
			while SIMPLE[peek()] do
				local t = tokens[pos]
				pos += 1
				if t.kind == "ident" then
					table.insert(simples, { kind = "class", name = t.value })
				elseif t.kind == "." then
					table.insert(simples, { kind = "tag", name = ident("a tag name") })
				elseif t.kind == "#" then
					table.insert(simples, { kind = "name", name = ident("a name") })
				elseif t.kind == "[" then
					table.insert(simples, bracket())
				else
					table.insert(simples, pseudo())
				end
			end
			if peek() == "@" then
				error("StyleQuery filters are not allowed", 0)
			elseif #simples == 0 then
				error("Expected at least one filter", 0)
			end
			return simples
		end
		local function complex()
			if pos > #tokens then
				error("Expected at least one combinator or a filter", 0)
			end
			local leading = combinator() or ">>"
			local parts = { { compound = compound() } }
			while true do
				local c = combinator()
				if not c then
					break
				end
				table.insert(parts, { combinator = c, compound = compound() })
			end
			return { leading = leading, parts = parts }
		end
		function list()
			local out = { complex() }
			while eat(",") do
				table.insert(out, complex())
			end
			return out
		end
		if #tokens == 0 then
			return {}
		end
		local result = list()
		if pos <= #tokens then
			error(`Unexpected trailing character: '{tokens[pos].kind}'`, 0)
		end
		return result
	end

	local function isSignal(v)
		return typeof(v) == "RBXScriptSignal" or (type(v) == "table" and type(v.Connect) == "function")
	end
	-- A property's value, or nil when the instance has no such property.
	local function property(node, name)
		local ok, v = pcall(function()
			return node[name]
		end)
		if not ok or type(v) == "function" or isSignal(v) then
			return nil
		end
		return v
	end
	-- Values compare as their own type: numbers numerically, booleans as true or
	-- false, strings exactly and enum items by name.
	local function compare(stored, op, literal, what, name)
		local kind = typeof(stored)
		if kind == "number" then
			local n = tonumber(literal)
			if n == nil then
				return false
			elseif op == "=" then
				return stored == n
			elseif op == ">" then
				return stored > n
			elseif op == "<" then
				return stored < n
			elseif op == ">=" then
				return stored >= n
			end
			return stored <= n
		elseif op ~= "=" then
			return false
		elseif kind == "boolean" then
			return (literal == "true" and stored) or (literal == "false" and not stored)
		elseif kind == "string" then
			return stored == literal
		elseif kind == "EnumItem" then
			return stored.Name == literal
		end
		error(`{what} {name} of type {kind} is not supported for comparison`, 0)
	end
	local function position(node)
		if node:IsA("BasePart") then
			return node.Position
		elseif node:IsA("Model") then
			return node:GetPivot().Position
		elseif node:IsA("Attachment") then
			return node.WorldPosition
		end
		return nil
	end

	-- Matching runs right to left from the candidate, as in QueryDescendants. The
	-- targets of an :in-radius are found once per pass.
	local targets = {}
	local matchList
	local function simple(node, s, scope)
		local kind = s.kind
		if kind == "class" then
			return node:IsA(s.name)
		elseif kind == "tag" then
			return node:HasTag(s.name)
		elseif kind == "name" then
			return node.Name == s.name
		elseif kind == "property" then
			local v = property(node, s.name)
			return v ~= nil and compare(v, s.op, s.value, "Property", s.name)
		elseif kind == "hasAttribute" then
			return node:GetAttribute(s.name) ~= nil
		elseif kind == "attribute" then
			local v = node:GetAttribute(s.name)
			return v ~= nil and compare(v, s.op, s.value, "Attribute", s.name)
		elseif kind == "not" then
			return not matchList(node, s.list, scope)
		elseif kind == "has" then
			for _, d in node:GetDescendants() do
				if matchList(d, s.list, node) then
					return true
				end
			end
			return false
		end
		if not node:IsA("BasePart") then
			return false
		end
		local found = targets[s] and targets[s][scope]
		if not found then
			found = {}
			for _, d in scope:GetDescendants() do
				if matchList(d, s.list, scope) then
					table.insert(found, d)
				end
			end
			targets[s] = targets[s] or {}
			targets[s][scope] = found
		end
		local here = node.Position
		for _, target in found do
			local there = target ~= node and position(target)
			if there and (there - here).Magnitude <= s.radius then
				return true
			end
		end
		return false
	end
	local function compound(node, simples, scope)
		for _, s in simples do
			if not simple(node, s, scope) then
				return false
			end
		end
		return true
	end
	local function left(node, parts, i, leading, scope)
		if i == 1 then
			return leading ~= ">" or node.Parent == scope
		end
		local target = parts[i - 1].compound
		if parts[i].combinator == ">" then
			local parent = node.Parent
			return parent ~= nil
				and parent ~= scope
				and compound(parent, target, scope)
				and left(parent, parts, i - 1, leading, scope)
		end
		local ancestor = node.Parent
		while ancestor and ancestor ~= scope do
			if compound(ancestor, target, scope) and left(ancestor, parts, i - 1, leading, scope) then
				return true
			end
			ancestor = ancestor.Parent
		end
		return false
	end
	function matchList(node, list, scope)
		for _, c in list do
			local parts = c.parts
			if compound(node, parts[#parts].compound, scope) and left(node, parts, #parts, c.leading, scope) then
				return true
			end
		end
		return false
	end

	-- What QueryDescendants finds, for what the library's own parser does not take.
	function host.selected(root, text)
		usesProperty, usesRadius = {}, false
		local list, found = parse(text), {}
		targets = {}
		for _, d in root:GetDescendants() do
			if matchList(d, list, root) then
				table.insert(found, d)
			end
		end
		targets = {}
		return found
	end

	-- Collections. Each state keeps its members in the order they joined.
	local active = {}
	local watched = {}
	local everyFrame, follow = 0, nil
	local STEPS = {
		OnHeartbeat = "Heartbeat",
		OnPreRender = "PreRender",
		OnPreAnimation = "PreAnimation",
		OnPreSimulation = "PreSimulation",
		OnPostSimulation = "PostSimulation",
	}
	local function matches(s, node)
		targets = {}
		local ok = node:IsDescendantOf(s.root) and matchList(node, s.list, s.root)
		targets = {}
		return ok
	end
	-- Callbacks run only on members that still match.
	local function guard(s, node, fn, ...)
		if s.index[node] and matches(s, node) then
			fn(node, ...)
		end
	end
	local function link(s, node, handler)
		local kind, name, sig = handler.kind, handler.name, nil
		if kind == "event" then
			local ok, v = pcall(function()
				return node[name]
			end)
			if ok and isSignal(v) then
				sig = v
			end
		elseif kind == "property" then
			if property(node, name) ~= nil then
				sig = node:GetPropertyChangedSignal(name)
			end
		else
			sig = node:GetAttributeChangedSignal(name)
		end
		if sig then
			table.insert(
				s.links[node],
				sig:Connect(function(...)
					guard(s, node, handler.fn, ...)
				end)
			)
		end
	end
	local function join(s, node)
		local added = s.callbacks.OnAdded
		if added then
			task.spawn(added, node)
		end
		if s.destroyed or not s.enabled or s.index[node] then
			return
		end
		table.insert(s.members, node)
		s.index[node] = true
		s.links[node] = {}
		for _, handler in s.handlers do
			link(s, node, handler)
		end
	end
	local function leave(s, node)
		if not s.index[node] then
			return
		end
		s.index[node] = nil
		table.remove(s.members, table.find(s.members, node))
		for _, c in s.links[node] do
			c:Disconnect()
		end
		s.links[node] = nil
		local removed = s.callbacks.OnRemoved
		if removed then
			task.spawn(removed, node)
		end
	end
	local function stop(s)
		local at = table.find(active, s)
		if at then
			table.remove(active, at)
			for name in s.props do
				watched[name] -= 1
				if watched[name] == 0 then
					watched[name] = nil
				end
			end
			if s.live then
				everyFrame -= 1
				follow()
			end
		end
	end
	local function scan(s)
		targets = {}
		local found = {}
		for _, node in s.root:GetDescendants() do
			if matchList(node, s.list, s.root) then
				table.insert(found, node)
			end
		end
		targets = {}
		return found
	end
	local function refresh(s)
		if s.destroyed or not s.enabled then
			return
		end
		if isDestroyed(s.root) then
			for _, node in table.clone(s.members) do
				leave(s, node)
			end
			s.destroyed = true
			stop(s)
			return
		end
		local found = scan(s)
		local now = {}
		for _, node in found do
			now[node] = true
		end
		for _, node in table.clone(s.members) do
			if not now[node] then
				leave(s, node)
			end
		end
		for _, node in found do
			if not s.index[node] and s.enabled and not s.destroyed then
				join(s, node)
			end
		end
	end
	local pending = false
	local function refreshAll()
		pending = false
		for _, s in table.clone(active) do
			refresh(s)
		end
	end
	local function touch()
		if not pending then
			pending = true
			task.defer(refreshAll)
		end
	end
	-- Only while a collection needs it, so an idle test can still stall.
	local frame
	function follow()
		if everyFrame > 0 and not frame then
			frame = heartbeat:Connect(function()
				for _, s in table.clone(active) do
					if s.live then
						refresh(s)
					end
				end
			end)
		elseif everyFrame == 0 and frame then
			frame:Disconnect()
			frame = nil
		end
	end

	-- RunService callbacks and ForEach cannot yield.
	local function once(fn, ...)
		local co = coroutine.create(fn)
		local ok, err = coroutine.resume(co, ...)
		if coroutine.status(co) ~= "dead" then
			task.cancel(co)
			error("attempt to yield across metamethod/C-call boundary", 0)
		elseif not ok then
			error(err, 0)
		end
	end
	local function readOnly(key)
		error(`{key} member of Collection is read-only and cannot be assigned to`, 0)
	end
	local function invalid(key)
		error(`{key} is not a valid member of Collection`, 0)
	end
	local function claim(s, key, fn)
		if type(fn) ~= "function" then
			error(`{key} must be assigned a function, got {typeof(fn)}`, 0)
		elseif s.assigned[key] then
			error(`{key} can only be assigned once`, 0)
		end
		s.assigned[key] = true
	end
	local function handle(s, handler)
		table.insert(s.handlers, handler)
		for _, node in s.members do
			link(s, node, handler)
		end
	end
	local function registry(s, kind)
		local names = {}
		return setmetatable({}, {
			__index = function(_, name)
				return names[name]
			end,
			__newindex = function(_, name, fn)
				local key = (if kind == "property" then "OnPropertyChanged." else "OnAttributeChanged.") .. tostring(name)
				if type(name) ~= "string" then
					error(`{key} is not a valid callback`, 2)
				end
				if kind == "property" and not (host.isProperty(nil, name) or host.memberNames[name]) then
					error(`{key}: no class has a property named {name}`, 2)
				end
				claim(s, key, fn)
				names[name] = fn
				handle(s, { kind = kind, name = name, fn = fn })
			end,
		})
	end

	local methods = {}
	local function state(value)
		return host.collectionState(value) or error("Expected ':' not '.' calling member function", 3)
	end
	function methods.Destroy(value)
		local s = state(value)
		if s.destroyed then
			return
		end
		for _, node in table.clone(s.members) do
			leave(s, node)
		end
		s.destroyed = true
		for _, c in s.steps do
			c:Disconnect()
		end
		stop(s)
	end
	function methods.ForEach(value, fn)
		local s = state(value)
		if s.destroyed then
			error("Cannot call ForEach on a destroyed Collection", 2)
		elseif type(fn) ~= "function" then
			error(`invalid argument #1 to 'ForEach' (function expected, got {typeof(fn)})`, 2)
		end
		for _, node in table.clone(s.members) do
			if s.index[node] then
				once(fn, node)
			end
		end
	end
	function methods.GetCount(value)
		return #state(value).members
	end

	local make, getState = host.datatype("CollectionHandle", {
		index = function(s, key)
			if key == "Query" then
				return s.query
			elseif key == "Root" then
				return s.root
			elseif key == "Enabled" then
				return s.enabled
			elseif key == "OnPropertyChanged" then
				return s.changes
			elseif key == "OnAttributeChanged" then
				return s.attributes
			elseif methods[key] then
				return methods[key]
			elseif type(key) == "string" and string.sub(key, 1, 2) == "On" and #key > 2 then
				return s.callbacks[key]
			end
			return invalid(key)
		end,
		eq = rawequal,
		tostring = function()
			return "Collection"
		end,
	})
	host.collectionState = getState
	local function setEnabled(s, v)
		if type(v) ~= "boolean" then
			error(`Unable to assign property Enabled. bool expected, got {typeof(v)}`, 0)
		elseif v == s.enabled or s.destroyed then
			s.enabled = v
			return
		end
		if v then
			s.enabled = true
			refresh(s)
		else
			for _, node in table.clone(s.members) do
				leave(s, node)
			end
			s.enabled = false
		end
	end
	local function assign(s, key, fn)
		if key == "Enabled" then
			return setEnabled(s, fn)
		elseif key == "Query" or key == "Root" or key == "OnPropertyChanged" or key == "OnAttributeChanged" then
			return readOnly(key)
		elseif methods[key] or type(key) ~= "string" or string.sub(key, 1, 2) ~= "On" or #key == 2 then
			return invalid(key)
		end
		local name = string.sub(key, 3)
		local step = STEPS[key]
		if key ~= "OnAdded" and key ~= "OnRemoved" and not step and not host.memberNames[name] then
			error(`{key}: no class has an event named {name}`, 0)
		end
		claim(s, key, fn)
		s.callbacks[key] = fn
		if key == "OnAdded" then
			for _, node in table.clone(s.members) do
				task.spawn(fn, node)
			end
		elseif step then
			local service = s.service.Parent:GetService("RunService")
			table.insert(
				s.steps,
				service[step]:Connect(function(dt)
					for _, node in table.clone(s.members) do
						if s.index[node] and matches(s, node) then
							local ok, err = pcall(once, fn, node, dt)
							if not ok then
								task.spawn(function()
									error(err, 0)
								end)
							end
						end
					end
				end)
			)
		elseif key ~= "OnRemoved" then
			handle(s, { kind = "event", name = name, fn = fn })
		end
	end
	host.wrapIndex(
		make({}),
		function()
			return function(value, key, v)
				assign(getState(value), key, v)
			end
		end,
		"__newindex"
	)

	host.method("CollectionService", "CreateCollection", function(cs, query, root)
		if type(query) ~= "string" then
			error(`invalid argument #1 to 'CreateCollection' (string expected, got {typeof(query)})`, 2)
		end
		if root == nil then
			root = cs.Parent:GetService("Workspace")
		elseif typeof(root) ~= "Instance" then
			error(`invalid argument #2 to 'CreateCollection' (Instance expected, got {typeof(root)})`, 2)
		end
		usesProperty, usesRadius = {}, false
		if not string.find(query, "[^{}%s]") then
			error("Expected at least one filter", 0)
		end
		local ok, list = pcall(parse, query)
		if not ok then
			error(list, 2)
		end
		local s = {
			query = query,
			root = root,
			service = cs,
			list = list,
			enabled = true,
			destroyed = false,
			members = {},
			index = {},
			links = {},
			callbacks = {},
			assigned = {},
			handlers = {},
			steps = {},
			props = usesProperty,
			live = usesRadius or next(usesProperty) ~= nil,
		}
		s.changes = registry(s, "property")
		s.attributes = registry(s, "attribute")
		local value = make(s)
		s.value = value
		local found = scan(s)
		for _, node in found do
			join(s, node)
		end
		table.insert(active, s)
		for name in s.props do
			watched[name] = (watched[name] or 0) + 1
		end
		if s.live then
			everyFrame += 1
			follow()
		end
		return value
	end)
	host.method("CollectionService", "GetCollections", function(_, instance)
		if typeof(instance) ~= "Instance" then
			return {}
		end
		local list = {}
		for _, s in active do
			if s.index[instance] then
				table.insert(list, s.value)
			end
		end
		return list
	end)

	-- Called on every property, attribute, tag and parent change.
	return function(_, key)
		if #active > 0 then
			local first = string.byte(key)
			if key == "Parent" or key == "Name" or first == 64 or first == 35 or watched[key] then
				touch()
			end
		end
	end
end
