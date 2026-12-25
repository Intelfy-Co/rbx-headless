-- UI styles. A StyleLink applies its StyleSheet to the tree under the link's parent. A
-- sheet's StyleRules, nested rules and derived sheets give each matching instance styled
-- property values, and tokens ("$Name") resolve through the rule's attributes and its
-- sheet's. As in Studio, styles are worked out once a frame, before its physics: until
-- then GetStyled answers as before the change. Styled values never change a property
-- itself: GetStyled, the GUI layout and pictures read them, the change signals report
-- them, and transitions move them on the virtual clock. StyleQuery conditions turn @
-- selectors on and off. Returns the hook physics.luau calls on changes.
return function(host, env, isDestroyed)
	local task = env.task
	local method, property, event = host.method, host.property, host.event
	local touch

	-- Selectors: classes, .tags, #names, :states, @queries, the > and >> combinators,
	-- comma lists and a trailing ::Component. Whitespace is nothing by itself. The
	-- messages are Studio's.
	local STATES = { idle = "Idle", hover = "Hover", press = "Press", noninteractable = "NonInteractable" }
	local NOTHING = "Expected a selector part, but found nothing."
	local BARE = "Selector was invalid, but no error message was generated."
	local KINDS = { ["."] = "tag", ["#"] = "name", ["@"] = "query" }
	-- What a component may hold in turn.
	local WITHIN = { UIStroke = { UIGradient = true } }
	-- The components an object can have several of, by name.
	local NAMED = { UIStroke = true, UIShadow = true, StyleQuery = true }
	local components = { StyleQuery = true, UIBase = false, UIComponent = false, UIConstraint = false, UIDragDetector = false, UIGridStyleLayout = false, UILayout = false }
	local function component(class)
		if components[class] == nil then
			local ok, one = pcall(Instance.new, class)
			components[class] = ok and one:IsA("UIBase")
		end
		return components[class]
	end
	local function parse(text)
		local list, wrong, weak, pos = {}, nil, nil, 1
		local function skip()
			pos = string.match(text, "^%s*()", pos)
		end
		local function at(what)
			return string.sub(text, pos, pos + #what - 1) == what
		end
		local function word()
			local found, after = string.match(text, "^([%w_%-]+)()", pos)
			pos = after or pos
			return found
		end
		-- An error that leaves what was read before it in force.
		local function complain(message)
			wrong = wrong or message
		end
		-- What an instance has only one of is what was named first. A class there is none
		-- of is left out. Returns the parts and whether anything stood there.
		local function compound()
			local simples, had, class = {}, {}, nil
			while true do
				skip()
				local mark = string.sub(text, pos, pos)
				if at("::") then
					break
				elseif KINDS[mark] then
					pos += 1
					local name = word()
					if not name then
						error(`Expected ident to follow \`{mark}\``, 0)
					end
					if mark == "#" and had.name then
						complain("Matching more than one name on the same element is impossible")
					else
						had[KINDS[mark]] = true
						table.insert(simples, { kind = KINDS[mark], name = name })
					end
				elseif mark == ":" then
					pos += 1
					local name = word()
					if name then
						local state = STATES[string.lower(name)]
						if not state then
							error(`Unknown state \`{name}\``, 0)
						end
						had.state = true
						table.insert(simples, { kind = "state", name = state })
					else
						weak = weak or "Expected a state like `hover` after `:`"
					end
				elseif mark == "[" then
					-- Properties are read, and hold for all.
					pos += 1
					skip()
					if not word() then
						error("Expected ident to follow '['", 0)
					end
					skip()
					local after = string.match(text, "^[~^$*!<>|]?=[^%]]*%]()", pos)
					if not after then
						error("Unrecognized property comparator", 0)
					end
					pos, had.property = after, true
				else
					local name = word()
					if not name then
						break
					end
					had.class = true
					if class then
						complain("Matching more than one class on the same element is impossible")
					elseif not host.classInfo(name) then
						complain(`No class named \`{name}\` exists`)
					else
						class = name
						table.insert(simples, { kind = "class", name = name })
					end
				end
			end
			return simples, next(had) ~= nil
		end
		local function phantom()
			local out
			while at("::") do
				pos += 2
				skip()
				local class = word()
				local name
				if class and at("#") then
					pos += 1
					name = word()
					if not NAMED[class] then
						error(`Class \`{class}\` does not support named pseudo-elements`, 0)
					end
				end
				if not class then
					error(NOTHING, 0)
				elseif not host.classInfo(class) then
					error(`No class named \`{class}\` exists`, 0)
				elseif not component(class) then
					error(`Class {class} is not allowed as a pseudo-selector`, 0)
				elseif out and not (WITHIN[out.class] or {})[class] then
					error(`Pseudo-element \`::{class}\` is not a valid child of \`::{out.class}\`.`, 0)
				end
				local key = class .. if name then "#" .. name else ""
				out = { class = class, outer = out, within = out and out.key, key = if out then out.key .. "::" .. key else key }
				skip()
			end
			if out then
				while word() do
					complain("Matching more than one class on the same element is impossible")
					skip()
				end
				if string.match(text, "^[%.#:@%[]", pos) then
					error("Expected class to follow `::`", 0)
				end
			end
			return out
		end
		local function complex()
			local parts, leading = {}, nil
			skip()
			while true do
				local combinator = if at(">>") then ">>" elseif at(">") then ">" else nil
				if combinator then
					pos += #combinator
				elseif #parts > 0 then
					break
				end
				local simples, any = compound()
				if not any and not (#parts == 0 and not combinator and at("::")) then
					error(NOTHING, 0)
				end
				if #parts == 0 then
					leading = combinator
				elseif #simples == 0 then
					-- What comes before one there is none of stands alone.
					continue
				end
				table.insert(parts, { combinator = combinator or ">>", compound = simples })
				if at("::") then
					break
				end
			end
			local found = phantom()
			if found and at(">") then
				error(`Pseudo-element \`::{found.class}\` cannot contain children (>).`, 0)
			end
			return { leading = leading, parts = parts, phantom = found }
		end
		local ok, message = pcall(function()
			skip()
			if pos > #text then
				error(BARE, 0)
			elseif at(",") then
				error("Selector groups must start with a selector and be separated by ','", 0)
			end
			while true do
				local one = complex()
				one.bare = #one.parts == 1 and #one.parts[1].compound == 0
				table.insert(list, one)
				if not at(",") then
					break
				end
				pos += 1
				skip()
				if pos > #text or at(",") then
					error("Selector groups cannot include empty selectors", 0)
				end
			end
			if pos <= #text then
				error(NOTHING, 0)
			end
		end)
		if not ok then
			return {}, message, true
		end
		local bare = true
		for _, one in list do
			bare = bare and one.bare and not one.phantom
		end
		-- By itself it finds nothing, though below another rule it goes on from that.
		return list, wrong or weak or if bare then BARE else "", false, bare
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
	-- What rules and queries were given. A client's copy has what the server's has until
	-- the client sets something, and a clone what it was cloned from.
	local NONE = table.freeze({})
	local conditions, props, transitions = host.byObject(), host.byObject(), host.byObject()
	-- When each rule was last given its selector.
	local chosen = host.byObject()
	local cloned = setmetatable({}, { __mode = "k" })
	local function given(map, o)
		local own = map[o]
		if not own or cloned[own] then
			local from = host.original and host.original(o)
			own = from and map[from] or own
		end
		return own or NONE
	end
	local function owned(map, o)
		local own = map[o]
		if not own or cloned[own] then
			own = table.clone(given(map, o))
			host.keep(map, o, own)
		end
		return own
	end
	function host.carryStyles(o, copy)
		for _, map in { conditions, props, transitions } do
			local own = given(map, o)
			if next(own) ~= nil then
				own = table.clone(own)
				cloned[own] = true
				host.keep(map, copy, own)
			end
		end
	end
	-- A StyleQuery is active while every condition holds.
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
	-- Unknown names and mismatched types are kept, and count for nothing.
	local function counts(name, value)
		local kind = CONDITIONS[name]
		return if type(kind) == "string"
			then typeof(value) == kind
			else kind ~= nil and typeof(value) == "EnumItem" and value.EnumType == kind
	end
	local function active(q)
		for name, want in given(conditions, q) do
			if counts(name, want) and not holds(q, name, want) then
				return false
			end
		end
		return true
	end
	local function setCondition(q, name, value)
		owned(conditions, q)[name] = value
	end
	method("StyleQuery", "SetCondition", function(q, name, value)
		setCondition(q, name, value)
		touch()
	end)
	method("StyleQuery", "SetConditions", function(q, list)
		if type(list) ~= "table" then
			error(`Unable to cast {typeof(list)} to Dictionary`, 2)
		elseif #list > 0 then
			error("Unable to cast Array to Dictionary", 2)
		end
		host.keep(conditions, q, {})
		for name, value in list do
			setCondition(q, name, value)
		end
		touch()
	end)
	method("StyleQuery", "GetCondition", function(q, name)
		return (given(conditions, q))[name]
	end)
	method("StyleQuery", "GetConditions", function(q)
		return table.clone(given(conditions, q))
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
		local held = query(node, s.name)
		host.asksStyle(node, s.name, held)
		return held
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
		return compound(node, parts[#parts].compound) and left(node, parts, #parts, c.leading, root)
	end

	local parsed = {}
	local function selectors(rule)
		local text = rule.Selector
		local cached = parsed[rule]
		if not cached or cached.text ~= text then
			local list, err, _, bare = parse(text)
			cached = { text = text, list = list, err = err, bare = bare or #list == 0 }
			parsed[rule] = cached
		end
		return cached
	end
	local function classOf(simples)
		for i, s in simples do
			if s.kind == "class" then
				return s.name, i
			end
		end
		return nil
	end
	-- A nested rule's selectors go on from its parent's: one that starts with a
	-- combinator is written after it, any other joins its last instance. A class or name
	-- then takes the place of the one before, of which an instance has only one.
	local SINGLE = { class = true, name = true }
	local function join(outer, inner)
		local out, wrong = {}, nil
		for _, a in outer do
			for _, b in inner do
				if a.phantom then
					continue
				end
				local parts = table.clone(a.parts)
				local first, last = b.parts[1], parts[#parts]
				if b.leading then
					table.insert(parts, first)
				else
					local both, given = {}, {}
					for _, s in first.compound do
						given[s.kind] = SINGLE[s.kind]
					end
					for _, s in last.compound do
						if not given[s.kind] then
							table.insert(both, s)
							continue
						end
						for _, own in first.compound do
							if own.kind == s.kind and own.name ~= s.name then
								wrong = wrong or `Merging two incompatible {s.kind} filters`
							end
						end
					end
					table.move(first.compound, 1, #first.compound, #both + 1, both)
					parts[#parts] = { combinator = last.combinator, compound = both }
				end
				table.move(b.parts, 2, #b.parts, #parts + 1, parts)
				table.insert(out, { leading = a.leading, parts = parts, phantom = b.phantom })
			end
		end
		return out, wrong
	end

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
	-- A sheet need not be in a DataModel to be listed, only to style.
	local function derivesOf(sheet, all)
		local list = {}
		for i, child in sheet:GetChildren() do
			if child:IsA("StyleDerive") then
				local target = child.StyleSheet
				if target and target ~= sheet and (all or inModel(target)) then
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
	-- then the sheet itself. One reached in several ways counts each time.
	local function layers(sheet, out, seen)
		if seen[sheet] then
			return out
		end
		seen[sheet] = true
		for _, d in derivesOf(sheet) do
			layers(d.sheet, out, seen)
		end
		seen[sheet] = nil
		table.insert(out, sheet)
		return out
	end
	-- A token is an attribute of the rule, of the rules around it, of their sheet or of
	-- those it derives from.
	local function token(rule, value, depth)
		if type(value) ~= "string" or string.sub(value, 1, 1) ~= "$" then
			return value
		elseif depth > 16 then
			return nil
		end
		local name = string.sub(value, 2)
		if not string.match(name, "^[%w_]+$") then
			return nil
		end
		local base = rule
		while base and base:IsA("StyleRule") do
			local found = base:GetAttribute(name)
			if found ~= nil then
				return token(rule, found, depth + 1)
			end
			base = base.Parent
		end
		if base and base:IsA("StyleSheet") then
			local list = layers(base, {}, {})
			for i = #list, 1, -1 do
				local found = list[i]:GetAttribute(name)
				if found ~= nil then
					return token(rule, found, depth + 1)
				end
			end
		end
		return nil
	end
	-- Rules in order with their whole selectors, each followed by those nested in it.
	-- What is wrong with each rule's selector, since a frame last looked at it.
	local errors = setmetatable({}, { __mode = "k" })
	local function flatten(base, around, out)
		for _, rule in rulesIn(base) do
			local read = selectors(rule)
			local list, wrong = {}, nil
			if around == false then
				wrong = "Ancestor StyleRule has invalid selector."
			elseif around then
				list, wrong = join(around, read.list)
			else
				for _, one in read.list do
					if not one.bare then
						table.insert(list, one)
					end
				end
			end
			errors[rule] = if around == false then wrong elseif read.err ~= "" then read.err else wrong or ""
			local values = {}
			for name, v in given(props, rule) do
				values[name] = token(rule, v, 0)
			end
			table.insert(out, { rule = rule, list = list, values = values, cast = {} })
			flatten(rule, if around == false or #list == 0 then false else list, out)
		end
		return out
	end
	-- Without a StyleLink anywhere nothing is styled and no change matters.
	local linking, known = nil, {}
	local function links()
		if linking == nil then
			linking = false
			for _, link in game:QueryDescendants("StyleLink") do
				known[link] = true
				linking = true
			end
		end
		return linking
	end
	host.stylesAnything = links
	-- What the latest frame made of the links and sheets: the rules that style each
	-- linked tree, by its root.
	local linked, sheeted = {}, {}
	local function compile()
		local sheets = {}
		sheeted = {}
		linked = {}
		for link in known do
			local parent, sheet = link.Parent, link.StyleSheet
			if isDestroyed(link) then
				known[link] = nil
			elseif parent and not linked[parent] and inModel(parent) then
				-- The first of several links that holds a sheet counts.
				for _, child in parent:GetChildren() do
					sheet = child:IsA("StyleLink") and child.StyleSheet
					if sheet and inModel(sheet) then
						if not sheets[sheet] then
							local rules = {}
							for _, layer in layers(sheet, {}, {}) do
								sheeted[layer] = true
								flatten(layer, nil, rules)
							end
							sheets[sheet] = { sheet = sheet, rules = rules, byClass = {} }
						end
						linked[parent] = sheets[sheet]
						break
					end
				end
			end
		end
	end
	local function linkOf(obj)
		local node = obj
		while node do
			if linked[node] then
				return linked[node], node
			end
			node = node.Parent
		end
		return nil
	end
	-- The numbers at the start of a string, at least so many of them.
	local function numbersIn(text, least)
		local out = {}
		for _, piece in string.split(text, ",") do
			local n = tonumber(string.match(piece, "^%s*([%+%-]?%d*%.?%d*[eE]?[%+%-]?%d*)"))
			if not n then
				break
			end
			table.insert(out, n)
		end
		return if #out >= least then out else nil
	end
	-- A colour written as #rrggbb or r, g, b. Its channels are not divided by 255.
	local function colorIn(text)
		local hex = string.match(text, "^#(%x%x%x%x%x%x)$")
		if hex then
			local n = tonumber(hex, 16)
			return Color3.new(n // 65536, n // 256 % 256, n % 256)
		end
		local list = numbersIn(text, 3)
		return list and Color3.new(list[1], list[2], list[3])
	end
	local function written(v)
		if type(v) == "number" then
			if v ~= v then
				return "NAN"
			elseif math.abs(v) == math.huge then
				return if v > 0 then "INF" else "-INF"
			end
			return string.format("%.20g", v)
		elseif typeof(v) == "EnumItem" then
			return v.Name
		elseif typeof(v) == "Content" then
			return v.Uri or ""
		end
		return tostring(v)
	end
	-- What a property keeps of a value: numbers in its range.
	local keepers = {}
	local function kept(class, name, v)
		keepers[class] = keepers[class] or Instance.new(class)
		local ok, now = pcall(function()
			keepers[class][name] = v
			return keepers[class][name]
		end)
		return if ok then now else v
	end
	-- A styled value as its property takes it, or nil when it can't.
	local function cast(class, name, v)
		local kind, ty = host.member(class, name)
		if kind ~= "P" then
			return nil
		end
		local part = string.split(ty, "/")
		local engine, is = part[1], typeof(v)
		if engine == "int" or engine == "int64" or engine == "float" or engine == "double" then
			local whole = engine == "int" or engine == "int64"
			local n
			if is == "boolean" then
				n = if v then 1 else 0
			elseif is == "string" then
				if whole then
					n = tonumber(string.match(v, "^%s*[%+%-]?%d+%s*$"))
				else
					local list = numbersIn(v, 1)
					n = list and list[1]
				end
			elseif is == "number" then
				n = v
			end
			if n and whole then
				n = if n ~= n then 0 else math.clamp(math.round(n), -2147483648, 2147483647)
			end
			-- A text's size alone may be anything.
			return if n and name ~= "TextSize" then kept(class, name, n) else n
		elseif engine == "bool" then
			if is == "number" then
				return v ~= 0
			elseif v == "true" or v == "false" then
				return v == "true"
			end
			return if is == "boolean" then v else nil
		elseif engine == "string" then
			return if is == "Instance" then nil else written(v)
		elseif engine == "Enum" then
			if part[3] == "Font" and is == "Font" then
				for _, item in Enum.Font:GetEnumItems() do
					if item ~= Enum.Font.Unknown and Font.fromEnum(item) == v then
						return item
					end
				end
				return Enum.Font.Unknown
			end
			return if is == "EnumItem" and tostring(v.EnumType) == part[3] then v else nil
		elseif part[2] == "Color3" or part[2] == "BrickColor" then
			local color = if is == "string" then colorIn(v) elseif is == "BrickColor" then v.Color elseif is == "Color3" then v else nil
			if not color then
				return nil
			elseif part[2] == "BrickColor" then
				return if is == "BrickColor" then v else BrickColor.new(color)
			end
			return if is == "string"
				then Color3.new(math.clamp(color.R, 0, 1), math.clamp(color.G, 0, 1), math.clamp(color.B, 0, 1))
				else color
		elseif part[2] == "Vector2" and (is == "string" or is == "Vector2") then
			local list = if is == "string" then numbersIn(v, 2) else { v.X, v.Y }
			return if list then kept(class, name, Vector2.new(list[1], list[2])) else nil
		elseif part[2] == "Content" and is == "string" then
			return if v == "" then nil else Content.fromUri(v)
		end
		return if is == part[2] then v else nil
	end
	-- Older spellings write the property they stand for.
	local ALIAS = { Image = "ImageContent", Font = "FontFace", BackgroundColor = "BackgroundColor3", BorderColor = "BorderColor3", TextColor = "TextColor3" }
	local function valuesFor(entry, class)
		local known = entry.cast[class]
		if not known then
			known = {}
			for name, v in entry.values do
				local value = cast(class, name, v)
				if value ~= nil then
					known[name] = value
					local real = ALIAS[name]
					if real and host.member(class, real) then
						known[real] = if name == "Image" then Content.fromUri(value) elseif name == "Font" then (if value == Enum.Font.Unknown then entry.values.Font else Font.fromEnum(value)) else value.Color
					end
				end
			end
			entry.cast[class] = known
		end
		return known
	end
	-- The rules that could style a class, by the class their last instance names.
	local function rulesFor(program, obj)
		local class = obj.ClassName
		local list = program.byClass[class]
		if not list then
			list = {}
			for _, entry in program.rules do
				for _, c in entry.list do
					local own = classOf(c.parts[#c.parts].compound)
					if not own or obj:IsA(own) then
						table.insert(list, { entry = entry, c = c })
					end
				end
			end
			program.byClass[class] = list
		end
		return list
	end
	-- Whether a selector finds a component of a class that a rule made for an instance.
	local function names(c, class, holder, root)
		local parts = c.parts
		local own = parts[#parts].compound
		if #own ~= 1 or own[1].kind ~= "class" or not component(class) then
			return false
		end
		keepers[class] = keepers[class] or Instance.new(class)
		if not keepers[class]:IsA(own[1].name) then
			return false
		elseif #parts == 1 then
			return c.leading ~= ">" or holder == root
		end
		local target, at = parts[#parts - 1].compound, holder
		while at do
			if compound(at, target) and left(at, parts, #parts - 1, c.leading, root) then
				return true
			end
			at = if parts[#parts].combinator == ">" or at == root then nil else at.Parent
		end
		return false
	end
	-- An instance's styled values, the rules that gave them, and the same for each of
	-- the components rules make for it.
	local function styled(obj)
		-- Only what an interface is made of takes styles, not the ScreenGui that holds it.
		if not (obj:IsA("GuiObject") or obj:IsA("UIBase")) then
			return nil
		end
		local program, root = linkOf(obj)
		if not program then
			return nil
		end
		local out = { sheet = program.sheet, values = {}, sources = {}, matched = {}, parts = {} }
		for _, one in rulesFor(program, obj) do
			local entry, c = one.entry, one.c
			if matches(obj, c, root) then
				local into, class = out, obj.ClassName
				if c.phantom then
					local at = c.phantom
					class, into = at.class, nil
					while at do
						local made = out.parts[at.key]
						if not made then
							made = { class = at.class, within = at.within, values = {}, sources = {} }
							out.parts[at.key] = made
						end
						into, at = into or made, at.outer
					end
				end
				out.matched[entry.rule] = true
				for name, v in valuesFor(entry, class) do
					into.values[name] = v
					into.sources[name] = entry.rule
				end
			end
		end
		-- Rules that name a component's class style those that rules make too.
		if next(out.parts) then
			local order = {}
			for i, entry in program.rules do
				order[entry.rule] = i
			end
			for _, part in out.parts do
				if part.within then
					continue
				end
				for i, entry in program.rules do
					for _, c in entry.list do
						if not c.phantom and names(c, part.class, obj, root) then
							out.matched[entry.rule] = true
							for name, v in valuesFor(entry, part.class) do
								local from = part.sources[name]
								if not from or order[from] <= i then
									part.values[name], part.sources[name] = v, entry.rule
								end
							end
						end
					end
				end
			end
		end
		return out
	end

	-- StyleRule properties and transitions.
	local function setProperty(rule, name, value)
		if type(name) ~= "string" and type(name) ~= "number" then
			error(`Unable to cast {typeof(name)} to string`, 3)
		end
		local kind = typeof(value)
		-- What no attribute could hold counts as nothing.
		if kind == "function" or kind == "table" or kind == "Instance" or kind == "thread" then
			value = nil
		end
		owned(props, rule)[tostring(name)] = value
		touch(rule)
	end
	method("StyleRule", "SetProperty", function(rule, name, value)
		setProperty(rule, name, value)
	end)
	method("StyleRule", "SetProperties", function(rule, list)
		if type(list) ~= "table" then
			error(`Unable to cast {typeof(list)} to Dictionary`, 2)
		elseif #list > 0 then
			error("Unable to cast Array to Dictionary", 2)
		end
		host.keep(props, rule, {})
		touch(rule)
		for name, value in list do
			setProperty(rule, name, value)
		end
	end)
	method("StyleRule", "GetProperty", function(rule, name)
		return given(props, rule)[tostring(name)]
	end)
	method("StyleRule", "GetProperties", function(rule)
		return table.clone(given(props, rule))
	end)
	local function transition(rule, name, params)
		if type(name) ~= "string" then
			error(`Unable to cast {typeof(name)} to string`, 3)
		elseif typeof(params) ~= "TweenInfo" and not (type(params) == "string" and string.sub(params, 1, 1) == "$") then
			-- Anything else counts as no transition.
			params = nil
		end
		owned(transitions, rule)[name] = params
	end
	method("StyleRule", "SetPropertyTransition", function(rule, name, params)
		transition(rule, name, params)
	end)
	method("StyleRule", "SetPropertyTransitions", function(rule, list)
		if type(list) ~= "table" then
			error(`Unable to cast {typeof(list)} to Dictionary`, 2)
		end
		host.keep(transitions, rule, {})
		for name, params in list do
			transition(rule, name, params)
		end
	end)
	method("StyleRule", "GetPropertyTransitions", function(rule)
		return table.clone(given(transitions, rule))
	end)
	method("StyleRule", "SetDefaultPropertyTransition", function(rule, params)
		transition(rule, "*", params)
	end)
	method("StyleRule", "GetDefaultPropertyTransition", function(rule)
		return given(transitions, rule)["*"]
	end)
	local previous = host.default
	host.defaultsFor({ "SelectorError" })
	function host.default(obj, k)
		if k == "SelectorError" and obj.ClassName == "StyleRule" then
			-- A sheet's rules are read with the next frame, and a rule in none never is.
			local top = obj:FindFirstAncestorOfClass("StyleSheet")
			return errors[obj] or if not top or obj.Selector == "" or sheeted[top] or chosen[obj] == host.clock() then "" else selectors(obj).err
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
		end
		for _, rule in rulesIn(base) do
			if not table.find(list, rule) then
				rule.Parent = nil
			end
		end
		for i, rule in list do
			insert(base, rule, i - 1)
		end
	end)
	method("StyleSheet", "GetDerives", function(sheet)
		local out = {}
		for _, d in derivesOf(sheet, true) do
			table.insert(out, d.sheet)
		end
		return out
	end)
	local function leadsTo(sheet, target)
		if sheet == target then
			return true
		end
		for _, d in derivesOf(sheet, true) do
			if leadsTo(d.sheet, target) then
				return true
			end
		end
		return false
	end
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
			elseif leadsTo(item, sheet) then
				error("Call to SetDerives creates a circular derive loop. Ignoring", 0)
			end
		end
		for _, child in sheet:GetChildren() do
			if child:IsA("StyleDerive") then
				child:Destroy()
			end
		end
		for i, item in list do
			local d = Instance.new("StyleDerive")
			d.Name = "Derive from " .. item.Name
			d.StyleSheet = item
			d.Priority = i - 1
			d.Parent = sheet
		end
	end)

	-- What the latest frame worked out for each instance of a linked tree. `shown` is
	-- what its properties count as: styled values, but for those it sets itself, moved
	-- by their transitions.
	local worked = host.byObject()
	local moving = {}
	local function modified(obj, name)
		local ok, own = pcall(obj.IsPropertyModified, obj, name)
		return ok and own
	end
	local function show(obj, st, name)
		local v = st.values[name]
		if v ~= nil and modified(obj, name) then
			v = nil
		end
		st.shown[name] = v
	end
	-- An instance's components as rules make them: real ones, held by nothing.
	local holders = setmetatable({}, { __mode = "k" })
	function host.styledHolder(object)
		return holders[object]
	end
	local function partsOf(obj, st)
		for key, part in st.parts do
			if not part.object then
				part.object = Instance.new(part.class)
				holders[part.object] = obj
				for name, v in part.values do
					pcall(function()
						part.object[name] = v
					end)
				end
			end
		end
		for _, part in st.parts do
			local around = part.within and st.parts[part.within]
			if around then
				part.object.Parent = around.object
			end
		end
	end
	local reading = host.styling
	reading.of = worked
	function host.styledParts(obj, class)
		local st = reading.on and worked[obj]
		local out = {}
		if st and next(st.parts) then
			partsOf(obj, st)
			for _, part in st.parts do
				if not part.within and part.object:IsA(class) then
					table.insert(out, part.object)
				end
			end
		end
		return out
	end

	local templates = {}
	method("Instance", "GetStyled", function(obj, name, selector)
		if type(name) == "number" then
			name = tostring(name)
		elseif type(name) ~= "string" then
			error(`Unable to cast {typeof(name)} to string`, 2)
		end
		local st = worked[obj]
		if selector ~= nil then
			local text = tostring(selector)
			if string.match(text, "^%s*$") or not (obj:IsA("GuiObject") or obj:IsA("UIBase")) then
				if not host.isProperty(obj.ClassName, name) then
					error(`GetStyled(): No such property named \`{name}\``, 0)
				end
				error(`GetStyled(): Selectors are not supported on class {obj.ClassName}`, 0)
			end
			if string.match(text, "^%s*>") then
				error(`GetStyled: Invalid selector: {NOTHING}`, 0)
			elseif not string.match(text, "^%s*::") then
				error("GetStyled: Selector must only contain pseudo-instances (e.g. '::UIStroke')", 0)
			end
			for segment in string.gmatch(text, "::%s*([%w_]+)") do
				if not host.classInfo(segment) then
					error(`GetStyled: Unknown pseudo-instance class '{segment}'`, 0)
				elseif not component(segment) then
					error(`GetStyled: Unsupported pseudo-instance class '{segment}'`, 0)
				end
			end
			local list, wrong = parse(text)
			if wrong ~= "" then
				error(`GetStyled: Invalid selector: {wrong}`, 0)
			elseif #list > 1 then
				error("GetStyled: Invalid selector: Trailing characters after parsed selector", 0)
			end
			local phantom = list[1].phantom
			local class, within = phantom.class, st and st.parts
			local missing, at = nil, phantom
			while at do
				if not (within and within[at.key]) then
					missing = at
				end
				at = at.outer
			end
			if missing then
				local segment = string.match(missing.key, "[^:]*$")
				error(`GetStyled: Selector segment '{segment}' not found (pseudo-instance does not exist)`, 0)
			elseif not host.isProperty(class, name) then
				error(`GetStyled: Property '{name}' not found on class '{class}'`, 0)
			elseif name == "Name" or name == "Parent" then
				error(`GetStyled(): Property {name} does not support styling`, 0)
			end
			local v = within[phantom.key].values[name]
			if v ~= nil then
				return v
			end
			templates[class] = templates[class] or Instance.new(class)
			return templates[class][name]
		end
		if not host.isProperty(obj.ClassName, name) then
			error(`GetStyled(): No such property named \`{name}\``, 0)
		elseif name == "Parent" then
			return nil
		end
		local v = st and st.shown[name]
		return if v ~= nil then v else obj[name]
	end)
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
	local function transitionFor(rule, name)
		local list = rule and given(transitions, rule)
		local params = list and (list[name] or list["*"])
		if params then
			params = token(rule, params, 0)
		end
		return if typeof(params) == "TweenInfo" and params.Time > 0 then params else nil
	end
	local function report(obj, names)
		if next(names) == nil then
			return
		end
		host.restyled(obj)
		event(obj, "StyledPropertiesChanged"):fire()
		local list = {}
		for name in names do
			table.insert(list, name)
		end
		table.sort(list)
		for _, name in list do
			event(obj, "Styled " .. name):fire()
		end
	end
	property("Instance", "StyledPropertiesChanged", function(obj)
		return event(obj, "StyledPropertiesChanged")
	end)
	method("Instance", "GetStyledPropertyChangedSignal", function(obj, name)
		if type(name) ~= "string" then
			error(`Unable to cast {typeof(name)} to string`, 2)
		end
		if not host.isProperty(obj.ClassName, name) then
			error(`{name} is not a valid property name.`, 0)
		end
		return event(obj, "Styled " .. name)
	end)

	-- What changed since the latest frame: the sheets, links or everything, rules whose
	-- properties were set, and single instances with what they hold.
	local all, poked, dirty = true, {}, {}
	local asked = {}
	local function work(obj)
		local old = worked[obj]
		if isDestroyed(obj) then
			host.keep(worked, obj, nil)
			return
		end
		local st = styled(obj)
		if not st and not old then
			return
		end
		local before, was = if old then old.shown else {}, if old then old.sources else {}
		st = st or { values = {}, sources = {}, matched = {}, parts = {} }
		st.shown = {}
		-- A style's first application, or a new sheet's, does not animate.
		local animate = old and st.sheet and old.sheet == st.sheet
		local changed, any = {}, false
		for name in st.values do
			show(obj, st, name)
		end
		st.moves = {}
		local names = table.clone(before)
		for name, v in st.shown do
			names[name] = v
		end
		for name in names do
			local from, to = before[name], st.shown[name]
			if from == nil then
				from = obj[name]
			end
			if to == nil then
				to = obj[name]
			end
			local m = old and old.moves[name]
			if m and m.to == to and m.rule == st.sources[name] then
				st.moves[name] = m
				st.shown[name] = from
			elseif from ~= to then
				changed[name], any = true, true
				local info = animate
					and (transitionFor(st.sources[name], name) or was[name] and was[name].Parent and transitionFor(was[name], name))
				if info then
					st.moves[name] = { from = from, to = to, start = env.time() - 1 / 60, info = info, rule = st.sources[name] }
					st.shown[name] = from
				end
			end
		end
		if next(st.moves) then
			moving[obj] = true
		end
		host.keep(worked, obj, if st.sheet or next(st.moves) then st else nil)
		for rule in st.matched do
			any = any or poked[rule] ~= nil
		end
		-- Setting a rule's property counts as a change even to the value it had.
		if any and next(changed) == nil then
			event(obj, "StyledPropertiesChanged"):fire()
		end
		if next(st.parts) or (old and next(old.parts)) then
			host.restyled(obj)
		end
		report(obj, changed)
	end
	local function under(obj)
		work(obj)
		for _, child in obj:GetChildren() do
			under(child)
		end
	end
	local function move()
		local tweens = game:GetService("TweenService")
		for obj in moving do
			local st = worked[obj]
			local changed = {}
			for name, m in if st then st.moves else {} do
				local info = m.info
				local elapsed = env.time() - m.start - info.DelayTime
				local v = m.to
				if elapsed < info.Time then
					v = if elapsed <= 0 then m.from else lerp(m.from, m.to, tweens:GetValue(elapsed / info.Time, info.EasingStyle, info.EasingDirection))
				else
					st.moves[name] = nil
				end
				if st.shown[name] ~= v then
					st.shown[name] = v
					changed[name] = true
				end
			end
			if not st or next(st.moves) == nil then
				moving[obj] = nil
			end
			report(obj, changed)
		end
	end
	-- Whether the next frame has something to do.
	function host.phases.styling()
		return linking and (all or next(dirty) or next(moving)) ~= nil
	end
	-- Once a frame, or before the next thread resumes when no frame comes first.
	function host.phases.restyle()
		if not links() then
			return
		end
		for obj, names in asked do
			for name, held in names do
				if isDestroyed(obj) then
					asked[obj] = nil
					break
				elseif query(obj, name) ~= held then
					dirty[obj] = true
				end
			end
		end
		if all or next(dirty) then
			local whole, some = all, dirty
			all, dirty = false, {}
			if whole then
				asked = {}
				compile()
				for root in linked do
					if not (root.Parent and linkOf(root.Parent)) then
						under(root)
					end
				end
				for obj, st in host.eachKept(worked) do
					if not linkOf(obj) or isDestroyed(obj) then
						work(obj)
					end
				end
			else
				local order = {}
				for obj in some do
					if not isDestroyed(obj) then
						table.insert(order, obj)
					end
				end
				for _, obj in order do
					under(obj)
				end
			end
			poked = {}
		end
		move()
	end
	function touch(rule)
		all = true
		if rule then
			poked[rule] = true
		end
	end
	function host.asksStyle(node, name, held)
		asked[node] = asked[node] or {}
		asked[node][name] = held
	end

	local SHEETS = { StyleRule = true, StyleSheet = true, StyleDerive = true, StyleLink = true }
	return function(obj, key)
		if key == "Parent" and host.classOf(obj) == "StyleRule" then
			local before = ruleParents[obj]
			ruleParents[obj] = obj.Parent
			if before ~= obj.Parent then
				rulesChanged(before)
				rulesChanged(obj.Parent)
			end
			touch()
		elseif key == "Parent" then
			local class = host.classOf(obj)
			if class == "StyleLink" or host.holdsAny(obj) and obj:FindFirstChildWhichIsA("StyleLink", true) then
				for _, link in obj:QueryDescendants("StyleLink") do
					known[link] = true
				end
				if obj:IsA("StyleLink") then
					known[obj] = true
				end
				linking = true
				touch()
			elseif class == "StyleDerive" or host.classIs(class, "StyleBase") then
				touch()
			elseif linking then
				dirty[obj] = true
			end
		elseif SHEETS[host.classOf(obj)] then
			if key == "Selector" then
				chosen[obj] = host.clock()
				selectors(obj)
			elseif key == "Priority" and obj:IsA("StyleRule") then
				rulesChanged(obj.Parent)
			end
			touch()
		elseif linking then
			local st = worked[obj]
			if key == "Name" or key == "GuiState" or string.match(key, "^#") then
				dirty[obj] = true
			elseif st and st.values[key] ~= nil then
				st.moves[key] = nil
				show(obj, st, key)
				host.restyled(obj)
			end
		end
	end
end
