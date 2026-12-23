-- UI styles. A StyleLink applies its StyleSheet to the tree under the link's
-- parent. A sheet's StyleRules, nested rules and derived sheets give each matching
-- instance styled property values, and tokens ("$Name") resolve through the sheet's
-- attributes and its derived sheets. Styled values never change a property itself:
-- GetStyled and the estimated GUI layout read them, the change signals report them
-- at the next resumption point after a change, and transitions move them on the
-- virtual clock. StyleQuery conditions turn @ selectors on and off. Returns the hook
-- physics.luau calls on changes.
return function(host, env, isDestroyed)
	local task = env.task
	local method, property, event = host.method, host.property, host.event
	local touch

	-- Selectors: classes, .tags, #names, :states, @queries, the > and >>
	-- combinators, comma lists and a trailing ::Component phantom.
	local STATES = { Idle = true, Hover = true, Press = true, NonInteractable = true }
	local function lex(text)
		local tokens, i = {}, 1
		while i <= #text do
			local c = string.sub(text, i, i)
			if string.match(c, "%s") then
				i += 1
			elseif string.match(c, "[%w_%-]") then
				local word = string.match(text, "^[%w_%-]+", i)
				table.insert(tokens, { kind = "ident", value = word })
				i += #word
			elseif string.sub(text, i, i + 1) == "::" or string.sub(text, i, i + 1) == ">>" then
				table.insert(tokens, { kind = string.sub(text, i, i + 1) })
				i += 2
			elseif string.match(c, "[%.#:@>,]") then
				table.insert(tokens, { kind = c })
				i += 1
			else
				return nil, `Unexpected character '{c}' in selector`
			end
		end
		return tokens
	end
	local function parse(text)
		local tokens, err = lex(text)
		if not tokens then
			return nil, err
		end
		local pos = 1
		local function peek()
			return tokens[pos] and tokens[pos].kind
		end
		local function ident(after)
			local t = tokens[pos]
			if not t or t.kind ~= "ident" then
				error(`Expected a name after '{after}'`, 0)
			end
			pos += 1
			return t.value
		end
		local function compound()
			local simples = {}
			while true do
				local kind = peek()
				if kind == "ident" then
					local name = ident("")
					if not host.classInfo(name) then
						error(`Unknown class '{name}'`, 0)
					end
					table.insert(simples, { kind = "class", name = name })
				elseif kind == "." or kind == "#" or kind == ":" or kind == "@" then
					pos += 1
					local name = ident(kind)
					if kind == ":" and not STATES[name] then
						error(`Unknown state ':{name}'`, 0)
					end
					local KIND = { ["."] = "tag", ["#"] = "name", [":"] = "state", ["@"] = "query" }
					table.insert(simples, { kind = KIND[kind], name = name })
				else
					break
				end
			end
			return simples
		end
		local function complex()
			local leading = ">>"
			if peek() == ">" or peek() == ">>" then
				leading = peek()
				pos += 1
			end
			local parts = {}
			local first = compound()
			if #first > 0 then
				table.insert(parts, { compound = first })
			end
			while peek() == ">" or peek() == ">>" do
				local combinator = peek()
				pos += 1
				local nextPart = compound()
				if #nextPart == 0 then
					error(`Expected a selector after '{combinator}'`, 0)
				end
				table.insert(parts, { combinator = combinator, compound = nextPart })
			end
			local phantom
			if peek() == "::" then
				pos += 1
				phantom = { class = ident("::") }
				if not host.classInfo(phantom.class) then
					error(`Unknown class '{phantom.class}'`, 0)
				end
				if peek() == "#" then
					pos += 1
					phantom.name = ident("#")
				end
				phantom.key = phantom.class .. (if phantom.name then "#" .. phantom.name else "")
			end
			if #parts == 0 and not phantom then
				error("Expected a selector", 0)
			end
			return { leading = leading, parts = parts, phantom = phantom }
		end
		local ok, result = pcall(function()
			local list = {}
			if #tokens == 0 then
				return list
			end
			table.insert(list, complex())
			while peek() == "," do
				pos += 1
				table.insert(list, complex())
			end
			if pos <= #tokens then
				error("Unexpected trailing characters in selector", 0)
			end
			return list
		end)
		if not ok then
			return nil, result
		end
		return result
	end

	-- Built-in queries read the device settings of the instance's DataModel.
	local QUERIES = {
		ReducedMotionEnabledTrue = { "GuiService", "ReducedMotionEnabled", true },
		ReducedMotionEnabledFalse = { "GuiService", "ReducedMotionEnabled", false },
		PreferredInputGamepad = { "UserInputService", "PreferredInput", "Gamepad" },
		PreferredInputKeyboardAndMouse = { "UserInputService", "PreferredInput", "KeyboardAndMouse" },
		PreferredInputTouch = { "UserInputService", "PreferredInput", "Touch" },
		PreferredTextSizeMedium = { "GuiService", "PreferredTextSize", "Medium" },
		PreferredTextSizeLarge = { "GuiService", "PreferredTextSize", "Large" },
		PreferredTextSizeLarger = { "GuiService", "PreferredTextSize", "Larger" },
		PreferredTextSizeLargest = { "GuiService", "PreferredTextSize", "Largest" },
		ViewportDisplaySizeSmall = { "GuiService", "ViewportDisplaySize", "Small" },
		ViewportDisplaySizeMedium = { "GuiService", "ViewportDisplaySize", "Medium" },
		ViewportDisplaySizeLarge = { "GuiService", "ViewportDisplaySize", "Large" },
	}
	-- A StyleQuery's conditions, as set; it is active while every one holds.
	local conditions = {}
	local CONDITIONS = {
		AspectRatioRange = "NumberRange",
		MaxSize = "Vector2",
		MinSize = "Vector2",
		PreferredInput = Enum.PreferredInput,
		PreferredTextSize = Enum.PreferredTextSize,
		ReducedMotionEnabled = "boolean",
		ViewportDisplaySize = Enum.DisplaySize,
	}
	local function holds(q, name, want)
		local parent = q.Parent
		local root = q:FindFirstAncestorOfClass("DataModel") or game
		if name == "AspectRatioRange" or name == "MaxSize" or name == "MinSize" then
			if not (parent and parent:IsA("GuiBase2d")) then
				return false
			end
			local size = parent.AbsoluteSize
			if name == "AspectRatioRange" then
				local ratio = if size.Y > 0 then size.X / size.Y else math.huge
				return ratio >= want.Min and ratio < want.Max
			elseif name == "MaxSize" then
				return size.X < want.X and size.Y < want.Y
			end
			return size.X >= want.X and size.Y >= want.Y
		elseif name == "PreferredInput" then
			return root:GetService("UserInputService").PreferredInput == want
		end
		return root:GetService("GuiService")[name] == want
	end
	local function active(q)
		for name, want in conditions[q] or {} do
			if not holds(q, name, want) then
				return false
			end
		end
		return true
	end
	local function setCondition(q, name, value)
		local kind = CONDITIONS[name]
		local ok = if type(kind) == "string"
			then typeof(value) == kind
			else kind ~= nil and typeof(value) == "EnumItem" and value.EnumType == kind
		-- Unknown names and mismatched types fail silently, as Roblox documents.
		if ok then
			conditions[q] = conditions[q] or {}
			conditions[q][name] = value
		end
	end
	method("StyleQuery", "SetCondition", function(q, name, value)
		setCondition(q, name, value)
		touch()
	end)
	method("StyleQuery", "SetConditions", function(q, list)
		if type(list) ~= "table" then
			error(`Unable to cast {typeof(list)} to Dictionary`, 2)
		end
		for name, value in list do
			setCondition(q, name, value)
		end
		touch()
	end)
	method("StyleQuery", "GetCondition", function(q, name)
		return (conditions[q] or {})[name]
	end)
	method("StyleQuery", "GetConditions", function(q)
		return table.clone(conditions[q] or {})
	end)
	host.derivedProps.derive("StyleQuery", {
		IsActive = {
			function(q)
				return q.Parent ~= nil and active(q)
			end,
		},
	})
	-- @Name matches an instance with an active StyleQuery child of that name, or else
	-- a built-in query that holds.
	local function query(node, name)
		local own = node:FindFirstChild(name)
		if own and own:IsA("StyleQuery") then
			return active(own)
		end
		local q = QUERIES[name]
		if not q then
			return false
		end
		local root = node:FindFirstAncestorOfClass("DataModel") or game
		local v = root:GetService(q[1])[q[2]]
		return if typeof(v) == "EnumItem" then v.Name == q[3] else v == q[3]
	end
	local function simple(node, s)
		local kind = s.kind
		if kind == "class" then
			return node:IsA(s.name)
		elseif kind == "tag" then
			return node:HasTag(s.name)
		elseif kind == "name" then
			return node.Name == s.name
		elseif kind == "state" then
			local ok, state = pcall(function()
				return node.GuiState
			end)
			return ok and typeof(state) == "EnumItem" and state.Name == s.name
		end
		return query(node, s.name)
	end
	local function compound(node, simples)
		for _, s in simples do
			if not simple(node, s) then
				return false
			end
		end
		return true
	end
	-- Right to left, as in QueryDescendants, within the linked tree: its root can
	-- match, and nothing above it.
	local function left(node, parts, i, leading, root)
		if i == 1 then
			return leading ~= ">" or node.Parent == root
		end
		local target = parts[i - 1].compound
		if parts[i].combinator == ">" then
			local parent = node ~= root and node.Parent
			return parent and compound(parent, target) and left(parent, parts, i - 1, leading, root) or false
		end
		local ancestor = node ~= root and node.Parent
		while ancestor do
			if compound(ancestor, target) and left(ancestor, parts, i - 1, leading, root) then
				return true
			end
			ancestor = ancestor ~= root and ancestor.Parent
		end
		return false
	end
	local function matches(node, c, root)
		local parts = c.parts
		if #parts == 0 then
			return true
		end
		return compound(node, parts[#parts].compound) and left(node, parts, #parts, c.leading, root)
	end

	-- A nested rule's selectors merge with its parent's: a state or phantom joins
	-- the same instance, a leading combinator joins as written, and anything else
	-- is a descendant.
	local function merge(outer, inner)
		local out = {}
		for a in string.gmatch(outer, "[^,]+") do
			for b in string.gmatch(inner, "[^,]+") do
				b = string.match(b, "^%s*(.-)%s*$")
				local join = if string.sub(b, 1, 1) == ":" then "" elseif string.sub(b, 1, 1) == ">" then " " else " >> "
				table.insert(out, string.match(a, "^%s*(.-)%s*$") .. join .. b)
			end
		end
		return table.concat(out, ", ")
	end
	local function selectorOf(rule)
		local text = rule.Selector
		local parent = rule.Parent
		if parent and parent:IsA("StyleRule") and text ~= "" then
			return merge(selectorOf(parent), text)
		end
		return text
	end

	local props, transitions = {}, {}
	local function rulesIn(base)
		local list = {}
		for i, child in base:GetChildren() do
			if child:IsA("StyleRule") then
				table.insert(list, { rule = child, i = i, priority = child.Priority })
			end
		end
		table.sort(list, function(a, b)
			if a.priority ~= b.priority then
				return a.priority < b.priority
			end
			return a.i < b.i
		end)
		local out = {}
		for _, item in list do
			table.insert(out, item.rule)
		end
		return out
	end
	local function inModel(o)
		return o ~= nil and o:FindFirstAncestorOfClass("DataModel") ~= nil
	end
	local function derivesOf(sheet)
		local list = {}
		for i, child in sheet:GetChildren() do
			if child:IsA("StyleDerive") then
				local target = child.StyleSheet
				if target and target ~= sheet and inModel(target) then
					table.insert(list, { sheet = target, i = i, priority = child.Priority })
				end
			end
		end
		table.sort(list, function(a, b)
			if a.priority ~= b.priority then
				return a.priority < b.priority
			end
			return a.i < b.i
		end)
		return list
	end
	-- Sheets from least to most precedence: derived sheets by derive priority,
	-- then the sheet itself.
	local function layers(sheet, out, seen)
		if seen[sheet] then
			return out
		end
		seen[sheet] = true
		for _, d in derivesOf(sheet) do
			layers(d.sheet, out, seen)
		end
		table.insert(out, sheet)
		return out
	end
	local function flatten(base, out)
		for _, rule in rulesIn(base) do
			table.insert(out, rule)
			flatten(rule, out)
		end
		return out
	end
	local function token(sheet, value, depth)
		if type(value) ~= "string" or string.sub(value, 1, 1) ~= "$" then
			return value
		elseif depth > 16 then
			return nil
		end
		local list = layers(sheet, {}, {})
		for i = #list, 1, -1 do
			local found = list[i]:GetAttribute(string.sub(value, 2))
			if found ~= nil then
				return token(sheet, found, depth + 1)
			end
		end
		return nil
	end
	-- Without a StyleLink anywhere nothing is styled and no change matters.
	local linking = nil
	local function links()
		if linking == nil then
			linking = game:FindFirstChildWhichIsA("StyleLink", true) ~= nil
		end
		return linking
	end
	host.stylesAnything = links
	local function linkOf(obj)
		if not links() then
			return nil
		end
		local node = obj
		while node do
			for _, child in node:GetChildren() do
				if child:IsA("StyleLink") then
					local sheet = child.StyleSheet
					if sheet and inModel(sheet) then
						return sheet, node
					end
				end
			end
			node = node.Parent
		end
		return nil
	end
	local parsed = {}
	local function selectors(rule)
		local text = selectorOf(rule)
		local cached = parsed[rule]
		if not cached or cached.text ~= text then
			local list, err = parse(text)
			cached = { text = text, list = list or {}, err = err or "" }
			parsed[rule] = cached
		end
		return cached
	end
	-- The styled values of an instance, or of one of its phantom components.
	local function styled(obj, phantom)
		local sheet, root = linkOf(obj)
		local values, sources = {}, {}
		if not sheet then
			return values, sources, nil
		end
		local class = if phantom then string.match(phantom, "^[^#]+") else obj.ClassName
		for _, layer in layers(sheet, {}, {}) do
			for _, rule in flatten(layer, {}) do
				for _, c in selectors(rule).list do
					if (c.phantom and c.phantom.key) == phantom and matches(obj, c, root) then
						for name, v in props[rule] or {} do
							local resolved = token(sheet, v, 0)
							if resolved ~= nil and host.isProperty(class, name) then
								values[name] = resolved
								sources[name] = rule
							end
						end
						break
					end
				end
			end
		end
		return values, sources, sheet
	end

	-- StyleRule properties and transitions.
	local function knownProperty(name)
		return host.isProperty(nil, name) or host.memberNames[name] == true
	end
	local function setProperty(rule, name, value)
		if type(name) ~= "string" then
			error(`Unable to cast {typeof(name)} to string`, 3)
		end
		-- Roblox drops names no class has without an error.
		if knownProperty(name) then
			props[rule] = props[rule] or {}
			props[rule][name] = value
			touch()
		end
	end
	method("StyleRule", "SetProperty", function(rule, name, value)
		setProperty(rule, name, value)
	end)
	method("StyleRule", "SetProperties", function(rule, list)
		if type(list) ~= "table" then
			error(`Unable to cast {typeof(list)} to Dictionary`, 2)
		end
		for name, value in list do
			setProperty(rule, name, value)
		end
	end)
	method("StyleRule", "GetProperty", function(rule, name)
		return (props[rule] or {})[name]
	end)
	method("StyleRule", "GetProperties", function(rule)
		return table.clone(props[rule] or {})
	end)
	local function transition(rule, name, params)
		if type(name) ~= "string" then
			error(`Unable to cast {typeof(name)} to string`, 3)
		elseif typeof(params) ~= "TweenInfo" and type(params) ~= "string" then
			-- Anything else counts as no transition.
			params = nil
		end
		transitions[rule] = transitions[rule] or {}
		transitions[rule][name] = params
	end
	method("StyleRule", "SetPropertyTransition", function(rule, name, params)
		transition(rule, name, params)
	end)
	method("StyleRule", "SetPropertyTransitions", function(rule, list)
		if type(list) ~= "table" then
			error(`Unable to cast {typeof(list)} to Dictionary`, 2)
		end
		transitions[rule] = {}
		for name, params in list do
			transition(rule, name, params)
		end
	end)
	method("StyleRule", "GetPropertyTransitions", function(rule)
		return table.clone(transitions[rule] or {})
	end)
	method("StyleRule", "SetDefaultPropertyTransition", function(rule, params)
		transition(rule, "*", params)
	end)
	method("StyleRule", "GetDefaultPropertyTransition", function(rule)
		return (transitions[rule] or {})["*"]
	end)
	local previous = host.default
	function host.default(obj, k)
		if k == "SelectorError" and obj.ClassName == "StyleRule" then
			return selectors(obj).err
		end
		return previous(obj, k)
	end

	-- Rule lists. StyleRulesChanged fires when a rule is inserted, or when one is
	-- added to or taken from a sheet or rule.
	local ruleParents = {}
	local function rulesChanged(base)
		if base and base:IsA("StyleBase") then
			event(base, "StyleRulesChanged"):fire()
		end
	end
	property("StyleBase", "StyleRulesChanged", function(base)
		return event(base, "StyleRulesChanged")
	end)
	method("StyleBase", "GetStyleRules", function(base)
		return rulesIn(base)
	end)
	local function insert(base, rule, priority)
		if typeof(rule) ~= "Instance" or not rule:IsA("StyleRule") then
			error("InsertStyleRule(): Expected StyleRule, got nil", 0)
		elseif rule == base or base:IsDescendantOf(rule) then
			error("A StyleRule cannot contain itself", 3)
		end
		if priority == nil then
			priority = 0
			local list = rulesIn(base)
			if #list > 0 then
				priority = list[#list].Priority + 1
			end
		elseif type(priority) ~= "number" or priority % 1 ~= 0 then
			error(`Unable to cast {typeof(priority)} to int`, 3)
		end
		rule.Priority = priority
		if rule.Parent == base then
			rulesChanged(base)
		end
		rule.Parent = base
	end
	method("StyleBase", "InsertStyleRule", function(base, rule, priority)
		insert(base, rule, priority)
	end)
	method("StyleBase", "SetStyleRules", function(base, list)
		if type(list) ~= "table" then
			error(`Unable to cast {typeof(list)} to Instances`, 2)
		end
		for i, rule in list do
			if typeof(rule) ~= "Instance" then
				error("Unable to cast value to Object", 0)
			elseif not rule:IsA("StyleRule") then
				error(`Expected StyleRule at index {i - 1}, got {rule.ClassName}`, 0)
			end
			insert(base, rule)
		end
	end)
	method("StyleSheet", "GetDerives", function(sheet)
		local out = {}
		for _, d in derivesOf(sheet) do
			table.insert(out, d.sheet)
		end
		return out
	end)
	-- Later sheets in the list take precedence over earlier ones.
	method("StyleSheet", "SetDerives", function(sheet, list)
		if type(list) ~= "table" then
			error(`Unable to cast {typeof(list)} to Instances`, 2)
		end
		for i, item in list do
			if typeof(item) ~= "Instance" then
				error("Unable to cast value to Object", 0)
			elseif not item:IsA("StyleSheet") then
				error(`Expected StyleSheet at index {i - 1}, got {item.ClassName}`, 0)
			end
		end
		for _, child in sheet:GetChildren() do
			if child:IsA("StyleDerive") then
				child:Destroy()
			end
		end
		for i, item in list do
			local d = Instance.new("StyleDerive")
			d.StyleSheet = item
			d.Priority = i
			d.Parent = sheet
		end
	end)

	-- Explicit and modified values win over styled ones.
	local templates = {}
	method("Instance", "GetStyled", function(obj, name, selector)
		if type(name) ~= "string" then
			error(`Unable to cast {typeof(name)} to string`, 2)
		end
		if not host.isProperty(obj.ClassName, name) and type(selector) ~= "string" then
			error(`GetStyled(): No such property named \`{name}\``, 0)
		end
		if selector ~= nil then
			if not string.find(tostring(selector), "::", 1, true) and not host.isProperty(obj.ClassName, name) then
				error(`GetStyled(): No such property named \`{name}\``, 0)
			end
			local list, err = parse(if type(selector) == "string" then selector else "")
			local c = list and #list == 1 and #list[1].parts == 0 and list[1].phantom
			if not c then
				error(err or `Expected a component selector such as '::UICorner', got '{tostring(selector)}'`, 2)
			end
			local v = styled(obj, c.key)[name]
			if v ~= nil then
				return v
			elseif not host.isProperty(c.class, name) then
				error(`{name} is not a valid property of {c.class}`, 2)
			end
			templates[c.class] = templates[c.class] or Instance.new(c.class)
			return templates[c.class][name]
		end
		if not host.isProperty(obj.ClassName, name) then
			error(`GetStyled(): No such property named \`{name}\``, 0)
		end
		local current = obj[name]
		local ok, modified = pcall(obj.IsPropertyModified, obj, name)
		if ok and modified then
			return current
		end
		host.watchStyled(obj)
		local v = styled(obj, nil)[name]
		return host.easeStyled(obj, name, if v ~= nil then v else current)
	end)
	-- Objects whose styled values are watched, with the values and the rules that
	-- set them, so a change can start the new rule's transition.
	local watched = host.byObject()
	local function watch(obj)
		if not watched[obj] then
			local values, sources, sheet = styled(obj, nil)
			host.keep(watched, obj, { values = values, sources = sources, sheet = sheet, moving = {} })
		end
	end
	host.watchStyled = watch
	-- A property's transition comes from the rule that now sets it, or else from the
	-- rule that set it before: its TweenInfo for the property, or its default. A
	-- styled value then moves from where it was to its new value on the virtual clock,
	-- after the TweenInfo's DelayTime, eased by its style and direction.
	local function lerp(a, b, t)
		if type(a) == "number" and type(b) == "number" then
			return a + (b - a) * t
		end
		local kind = typeof(a)
		if kind ~= typeof(b) then
			return if t >= 1 then b else a
		elseif kind == "UDim" then
			return UDim.new(a.Scale + (b.Scale - a.Scale) * t, a.Offset + (b.Offset - a.Offset) * t)
		elseif kind == "UDim2" or kind == "Vector2" or kind == "Vector3" or kind == "Color3" or kind == "CFrame" then
			return a:Lerp(b, t)
		end
		return if t >= 1 then b else a
	end
	function host.easeStyled(obj, name, v)
		local st = watched[obj]
		local m = st and st.moving[name]
		if not m then
			return v
		end
		host.relayout(true)
		local info = m.info
		local elapsed = env.time() - m.start - info.DelayTime
		if elapsed >= info.Time then
			st.moving[name] = nil
			return v
		elseif elapsed <= 0 then
			return m.from
		end
		local tweens = game:GetService("TweenService")
		return lerp(m.from, m.to, tweens:GetValue(elapsed / info.Time, info.EasingStyle, info.EasingDirection))
	end
	local function transitionFor(rule, name, sheet)
		local list = rule and transitions[rule]
		local params = list and (list[name] or list["*"])
		if type(params) == "string" and sheet then
			params = token(sheet, params, 0)
		end
		return if typeof(params) == "TweenInfo" and params.Time > 0 then params else nil
	end
	local function startTransition(obj, name, before, after, oldRule, newRule, sheet)
		local info = transitionFor(newRule, name, sheet) or transitionFor(oldRule, name, sheet)
		if not info then
			return
		end
		local ok, base = pcall(function()
			return obj[name]
		end)
		local from = host.easeStyled(obj, name, if before ~= nil then before elseif ok then base else nil)
		local to = if after ~= nil then after elseif ok then base else nil
		if from == nil or to == nil then
			return
		end
		watched[obj].moving[name] = { from = from, to = to, start = env.time(), info = info }
		host.relayout()
	end
	property("Instance", "StyledPropertiesChanged", function(obj)
		watch(obj)
		return event(obj, "StyledPropertiesChanged")
	end)
	method("Instance", "GetStyledPropertyChangedSignal", function(obj, name)
		if type(name) ~= "string" then
			error(`Unable to cast {typeof(name)} to string`, 2)
		end
		if not host.isProperty(obj.ClassName, name) then
			error(`{name} is not a valid property name.`, 0)
		end
		watch(obj)
		return event(obj, "Styled " .. name)
	end)
	local pending = false
	local function refresh()
		pending = false
		for obj, st in host.eachKept(watched) do
			if isDestroyed(obj) then
				host.keep(watched, obj, nil)
				continue
			end
			local after, from, sheet = styled(obj, nil)
			local before, was = st.values, st.sources
			-- A style's first application, or a new sheet's, does not animate.
			local animate = sheet ~= nil and st.sheet == sheet
			st.values, st.sources, st.sheet = after, from, sheet
			local any = false
			for name, v in after do
				if before[name] ~= v then
					any = true
					if animate then
						startTransition(obj, name, before[name], v, was[name], from[name], sheet)
					end
					event(obj, "Styled " .. name):fire()
				end
			end
			for name in before do
				if after[name] == nil then
					any = true
					if animate then
						startTransition(obj, name, before[name], nil, was[name], nil, sheet)
					end
					event(obj, "Styled " .. name):fire()
				end
			end
			if any then
				event(obj, "StyledPropertiesChanged"):fire()
			end
		end
	end
	function touch()
		if not pending and links() then
			pending = true
			task.defer(refresh)
		end
	end

	return function(obj, key)
		if key == "Parent" and obj:IsA("StyleRule") then
			local before = ruleParents[obj]
			ruleParents[obj] = obj.Parent
			if before ~= obj.Parent then
				rulesChanged(before)
				rulesChanged(obj.Parent)
			end
		elseif key == "Parent" then
			if not links() and (obj:IsA("StyleLink") or obj:FindFirstChildWhichIsA("StyleLink", true)) then
				linking = true
			end
		elseif host.apart(obj) and not string.match(key, "^#") and key ~= "Name" then
			return
		end
		touch()
	end
end
