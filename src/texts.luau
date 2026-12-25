-- Text: what TextService measures and what text objects report they would show. The
-- widths are those of Studio's own fonts, through src/fonts.rs, and the rules for
-- wrapping, scaling and cutting text were read from Studio.
return function(host, method, env)
	local derive, expect = host.derivedProps.derive, host.derivedProps.expect
	local ENTITIES = { lt = "<", gt = ">", quot = '"', apos = "'", amp = "&" }
	local BAD = "Error parsing rich text"
	-- Families that are drawn with another's glyphs, and the one whose lines are half
	-- as high again as its size.
	local SAME = { gothamssm = "montserrat", arial = "arimo", legacyarial = "arimo", legacyarimo = "arimo" }
	local LEGACY = { legacyarial = true, legacyarimo = true }
	local faces = {}
	-- The face's number in the font table, and whether its lines are higher. A family
	-- that is not among Studio's own is measured as Source Sans Pro.
	local function faceOf(face, bold, italic)
		local weight = if bold then math.max(face.Weight.Value, 700) else face.Weight.Value
		italic = italic or face.Style == Enum.FontStyle.Italic
		local key = `{face.Family}|{weight}|{italic}`
		local found = faces[key]
		if not found then
			local family = string.lower(string.match(face.Family, "^rbxasset://fonts/families/(.+)%.json$") or "")
			local legacy = LEGACY[family]
			local index = if legacy
				then host.fontFace("arimo", if weight <= 500 then 400 else 700, false)
				else host.fontFace(SAME[family] or family, weight, italic)
			found = {
				index = index or host.fontFace("sourcesanspro", weight, italic),
				high = family == "legacyarial",
				known = index ~= nil,
			}
			faces[key] = found
		end
		if not found.known then
			host.limit("estimatedText")
		end
		return found
	end
	local function run(text, face, size, flat, style)
		return { text, face.index, if face.high and not flat then size * 1.5 else size, style }
	end
	-- A color as rich text writes it, "#rrggbb" or "rgb(r, g, b)", in 255ths.
	local function colorOf(s)
		local r, g, b = string.match(s or "", "^%s*#(%x%x)(%x%x)(%x%x)%s*$")
		if r then
			return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) }
		end
		r, g, b = string.match(s or "", "^%s*rgb%s*%(%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*%)%s*$")
		return r and { tonumber(r), tonumber(g), tonumber(b) } or nil
	end
	-- Rich text as runs of {text, bold, italic, face, weight, size, caps}, or nil when
	-- its tags are not well formed. Tags Roblox does not know are left out.
	local function parse(text)
		local out, stack = {}, {}
		local style = {}
		local at = 1
		local function add(s)
			s = string.gsub(s, "&(#?%w+);", function(name)
				return ENTITIES[name]
			end)
			if s ~= "" then
				local new = table.clone(style)
				new.text = s
				table.insert(out, new)
			end
		end
		while at <= #text do
			local open = string.find(text, "<", at, true)
			if not open then
				add(string.sub(text, at))
				break
			end
			add(string.sub(text, at, open - 1))
			if string.sub(text, open, open + 3) == "<!--" then
				local _, close = string.find(text, "-->", open + 4, true)
				if not close then
					return nil
				end
				at = close + 1
				continue
			end
			local close = string.find(text, ">", open, true)
			if not close then
				return nil
			end
			local slash, name, rest = string.match(string.sub(text, open + 1, close - 1), "^(/?)(%a[%w_%-]*)(.*)$")
			if not name then
				return nil
			end
			name = string.lower(name)
			local alone = string.match(rest, "/%s*$") ~= nil
			if slash == "/" then
				local top = table.remove(stack)
				if not top or top.name ~= name or string.match(rest, "%S") then
					return nil
				end
				style = top.style
			else
				local values, left = {}, rest
				left = string.gsub(left, "/%s*$", "")
				left = string.gsub(left, `%s+([%w_%-]+)%s*=%s*(["'])(.-)%2`, function(key, _, value)
					values[string.lower(key)] = value
					return ""
				end)
				if string.match(left, "%S") then
					return nil
				end
				local new = table.clone(style)
				if name == "b" then
					new.bold = true
				elseif name == "i" then
					new.italic = true
				elseif name == "uc" or name == "uppercase" then
					new.caps = "all"
				elseif name == "sc" or name == "smallcaps" then
					new.caps = "small"
				elseif name == "br" then
					local line = table.clone(style)
					line.text = "\n"
					table.insert(out, line)
				elseif name == "u" then
					new.under = true
				elseif name == "s" then
					new.strike = true
				elseif name == "stroke" then
					new.stroke = {
						color = colorOf(values.color) or { 0, 0, 0 },
						swell = tonumber(values.thickness) or 1,
						clear = tonumber(values.transparency) or 0,
					}
				elseif name == "mark" then
					new.mark = {
						color = colorOf(values.color) or { 0, 0, 0 },
						clear = tonumber(values.transparency) or 0,
					}
				elseif name == "font" then
					new.color = colorOf(values.color) or new.color
					new.clear = tonumber(values.transparency) or new.clear
					if values.size then
						-- Only whole numbers will do.
						if not string.match(values.size, "^%s*[+-]?%d+%s*$") then
							return nil
						end
						new.size = tonumber(values.size)
					end
					if values.face then
						local ok, item = pcall(function()
							return (Enum.Font :: any)[values.face]
						end)
						if ok then
							new.face = Font.fromEnum(item)
						end
					end
					if values.family then
						new.face = Font.new(values.family)
					end
					if values.weight then
						local n = tonumber(values.weight)
						for _, item in Enum.FontWeight:GetEnumItems() do
							if item.Value == n or string.lower(item.Name) == string.lower(values.weight) then
								new.weight = item
							end
						end
					end
				end
				if not alone and name ~= "br" then
					table.insert(stack, { name = name, style = style })
					style = new
				end
			end
			at = close + 1
		end
		return if #stack == 0 then out else nil
	end
	-- The text without its markup, or as it is when the markup is not well formed.
	local function plain(text)
		local list = parse(text)
		if not list then
			return text
		end
		local parts = {}
		for _, r in list do
			table.insert(parts, r.text)
		end
		return table.concat(parts)
	end
	-- How many dots a pixel has where the text is: one on a server, two on a client.
	local dense = 2
	local function dotsFor(o)
		dense = if host.screenless(o) then 1 else 2
	end
	-- The runs of a text at a size, with rich text's own sizes times a factor and within
	-- some limits.
	local function runsOf(text, rich, face, size, factor, flat, lo, hi)
		local list = rich and parse(text)
		if not list then
			return { run(text, faceOf(face), size, flat), dense = dense }
		end
		local runs = { dense = dense }
		for _, r in list do
			local f = r.face or face
			if r.weight then
				f = Font.new(f.Family, r.weight, f.Style)
			end
			local own = if lo
				then math.clamp((r.size or size) * factor, lo, hi)
				elseif r.size then math.max(1, math.floor(r.size * factor))
				else size
			local found = faceOf(f, r.bold, r.italic)
			if r.caps == "small" then
				-- The font's own small capitals, if it has them.
				local small = run(r.text, found, own, flat, r)
				small[5] = true
				table.insert(runs, small)
			else
				table.insert(runs, run(if r.caps then string.upper(r.text) else r.text, found, own, flat, r))
			end
		end
		if lo then
			-- Its letters are drawn at the next half size.
			for _, r in ipairs(runs) do
				r[6] = math.ceil(r[3] * 2 - 1e-6) / 2
			end
		end
		return runs
	end
	local function lineOf(face, size, flat)
		return if faceOf(face).high and not flat then size * 1.5 else size
	end
	method("TextService", "GetTextSize", function(service, text, size, font, frame)
		dotsFor(service)
		size = math.max(0, math.floor(size + 0.5))
		local face = Font.fromEnum(font)
		local w, h = host.textExtentOf(
			runsOf(text, false, face, size, 1),
			if frame.X > 0 then frame.X else math.huge,
			math.max(0, frame.Y),
			1,
			0,
			lineOf(face, size)
		)
		return Vector2.new(w, h)
	end)
	-- A Width of 0 does not wrap, and rich text is measured without its tags.
	method("TextService", "GetTextBoundsAsync", function(service, params)
		dotsFor(service)
		if params == nil then
			error("Argument 1 missing or nil", 2)
		elseif typeof(params) ~= "Instance" or params.ClassName ~= "GetTextBoundsParams" then
			error(`Unable to cast {typeof(params)} to GetTextBoundsParams`, 2)
		end
		if params.RichText and not parse(params.Text) then
			error(BAD, 2)
		end
		local size = math.clamp(math.floor(params.Size), 1, 100)
		local w, h = host.textExtentOf(
			runsOf(params.Text, params.RichText, params.Font, size, 1),
			if params.Width > 0 then params.Width else math.huge,
			math.huge,
			1,
			0,
			lineOf(params.Font, size)
		)
		return Vector2.new(w, h)
	end)
	-- LocalizedText is the Text, translated on a client when AutoLocalize is on for the
	-- object and its GUI ancestors, and what is shown; ContentText is the Text itself
	-- without rich text markup, which is also what a translation is looked up for.
	-- TextBounds and TextFits are what the text comes to for objects under a PlayerGui
	-- or an interface in the Workspace or a server's StarterGui, where Studio renders them, and are zero and false
	-- elsewhere. Font follows
	-- FontFace. No text is shaped, so OpenTypeFeaturesError stays empty, as on a label
	-- Roblox has not drawn.
	local function localized(o)
		local root = o:FindFirstAncestorOfClass("DataModel")
		local gui = o:FindFirstAncestorOfClass("PlayerGui")
		-- A client also shows what stands in its Workspace.
		local player = if gui
			then gui.Parent
			else root and root ~= env.game and o:FindFirstAncestorOfClass("Workspace") and root:GetService("Players").LocalPlayer
		-- A new object's default text is not localized until something shows it.
		if root == nil and (o.Text == "Label" or o.Text == "Button") then
			return ""
		end
		if root == nil or root == env.game or not (player and player:IsA("Player")) then
			return o.Text
		end
		local at = o
		while at and at:IsA("GuiBase2d") do
			if not at.AutoLocalize then
				return o.Text
			end
			at = at.Parent
		end
		local source = if o.RichText then plain(o.Text) else o.Text
		local text = host.autoLocalize(o, player, source, root)
		return if text == source then o.Text else text
	end
	local function shown(o)
		local text = localized(o)
		return if text == "" then o.Text else text
	end
	local function content(o)
		return if o.RichText then plain(o.Text) else o.Text
	end
	-- A UITextSizeConstraint keeps the size drawn within MinTextSize and MaxTextSize,
	-- whatever a UIScale makes of it.
	local function sizeRange(o)
		local limit = o:FindFirstChildOfClass("UITextSizeConstraint")
		if not limit then
			return 1, math.huge
		end
		return math.max(1, limit.MinTextSize), limit.MaxTextSize
	end
	-- The size of a text object's text within a box, whether it fits, and its lines'
	-- size. A UIScale scales the text's size, rounded down. TextScaled picks the
	-- largest whole size up to 100 at which the text fits, without breaking a word
	-- unless it is rich text.
	local firm = false
	local instead
	-- A TextBox shows the markup of its rich text while it has the focus.
	local raw = false
	local function marked(o)
		return o.RichText and not raw and not (host.focusedOn and host.focusedOn(o))
	end
	-- Calls fn with the markup shown, as it is once the click it is for has landed.
	function host.rawText(fn, ...)
		raw = true
		local out = fn(...)
		raw = false
		return out
	end
	local function extent(o, width, height)
		dotsFor(o)
		local text, rich, face = instead or shown(o), marked(o), o.FontFace
		local factor = host.guiScale(o)
		local lo, hi = sizeRange(o)
		local spacing = o.LineHeight
		if o.TextScaled then
			if faceOf(face).high and not rich then
				lo, hi = if lo > 1 then lo * 1.5 else lo, hi * 1.5
			end
			if rich and parse(text) then
				-- Rich text grows as a whole, its own sizes with it, by any factor, and words
				-- may break.
				if width <= 0 or height <= 0 then
					return 0, 0, false
				end
				local size = math.max(1, o.TextSize)
				hi = math.max(lo, math.min(100, hi))
				local function at(by)
					local runs = runsOf(text, rich, face, size, by, true, lo, hi)
					return host.textExtentOf(runs, width, height, spacing, 0, math.clamp(size * by, lo, hi))
				end
				local least = size
				for _, r in parse(text) do
					least = math.min(least, r.size or size)
				end
				local a, b = 0, hi / math.max(least, 1)
				local w, h, fits = at(b)
				if fits and w <= width + 1 then
					return w, h, w <= math.ceil(width - 1e-3)
				end
				for _ = 1, 14 do
					local mid = (a + b) / 2
					w, h, fits = at(mid)
					if fits and h <= math.max(height, 1) + 1e-3 and w <= width + 1 then
						a = mid
					else
						b = mid
					end
				end
				w, h, fits = at(a)
				return w, h, fits and w <= math.ceil(width - 1e-3)
			end
			local function at(size)
				local w, h, fits, broken = host.textExtentOf(
					runsOf(text, false, face, size, 1, true),
					width,
					height,
					spacing,
					0,
					size
				)
				return w, h, fits, broken
			end
			local least = math.ceil(lo)
			local a, b = least, math.max(least, math.floor(math.min(100, hi)))
			while a < b do
				local mid = (a + b + 1) // 2
				local w, _, fits, broken = at(mid)
				if fits and not broken and w <= width + 1 then
					a = mid
				else
					b = mid - 1
				end
			end
			-- Roblox never settles on a size of 2.
			local w, h, fits = at(if a == 2 and least < 2 then 1 else a)
			return w, h, fits and w <= math.ceil(width - 1e-3)
		end
		local size = math.max(1, math.floor(o.TextSize * factor + 1e-4))
		size = math.max(lo, math.min(size, hi))
		local wrapped = o.TextWrapped
		local runs = runsOf(text, rich, face, size, factor)
		local cut = if o.TextTruncate == Enum.TextTruncate.AtEnd then 1
			elseif o.TextTruncate == Enum.TextTruncate.SplitWord then 2
			else 0
		if o.ClassName == "TextBox" then
			-- Its spaces wrap as those of rich text do.
			for _, r in ipairs(runs) do
				r[4] = r[4] or {}
			end
		end
		-- Rich text is cut by rules of its own.
		cut = if rich and cut > 0 then cut + 2 else cut
		local w, h, fits = host.textExtentOf(
			runs,
			if wrapped then width else math.huge,
			if wrapped then height else math.huge,
			spacing,
			cut,
			lineOf(face, size)
		)
		if (rich and not wrapped and h > height + 1e-3) or (wrapped and w > math.ceil(width - 1e-3)) then
			fits = false
		end
		if rich and wrapped and cut == 0 and not fits then
			-- The lines of rich text that are cut off still count for its height.
			w, h = host.textExtentOf(runs, width, math.huge, spacing, 0, lineOf(face, size))
		end
		if w > math.ceil(width - 1e-3) and not wrapped then
			fits = false
			if cut > 0 then
				w = host.textShortened(runs, width, cut)
				if rich then
					h = math.ceil(h * spacing - 1e-3)
				end
			elseif not firm and not rich and string.find(text, " ", 1, true) and not string.find(text, "\n", 1, true) then
				-- A line too long by no more than a space gives one up.
				local less = host.textExtentOf(
					runsOf((string.gsub(text, " ", "", 1)), rich, face, size, factor),
					math.huge,
					math.huge,
					spacing,
					0,
					lineOf(face, size)
				)
				if less <= math.ceil(width - 1e-3) then
					w, fits = less, true
				end
			end
		elseif o.AutomaticSize == Enum.AutomaticSize.X and h > height + 1e-3 then
			fits = false
		end
		return w, h, fits
	end
	local function bounds(o)
		if not o:FindFirstAncestorOfClass("PlayerGui") then
			-- A client also draws what stands in its Workspace.
			-- In Studio the server does too.
			local root = o:FindFirstAncestorOfClass("DataModel")
			if not root or not (o:FindFirstAncestorOfClass("Workspace") or root == env.game and o:FindFirstAncestorOfClass("StarterGui")) or not o:FindFirstAncestorWhichIsA("LayerCollector") then
				return Vector2.zero, false
			end
		end
		local box = host.textBox(o)
		local text = shown(o)
		local room = o.AutomaticSize ~= Enum.AutomaticSize.None and host.textRoom(o)
		if marked(o) and plain(text) == "" then
			-- Rich text that comes to nothing is as high as its size.
			if o.TextScaled and (box.X <= 0 or box.Y <= 0) then
				return Vector2.zero, false
			end
			local high = math.max(1, math.floor(o.TextSize * host.guiScale(o) + 1e-4))
			return Vector2.new(0, high), high <= (room or box).Y + 1e-3
		end
		-- An empty TextBox tells of its placeholder.
		local before = instead
		if o.ClassName == "TextBox" and text == "" and o.PlaceholderText ~= "" then
			instead = o.PlaceholderText
		end
		-- What was measured to size its parent gives up no space.
		local measured = not o.TextWrapped and not o.TextScaled and host.measuredText(o)
		firm = measured
			and (o.AutomaticSize ~= Enum.AutomaticSize.Y or o.Parent.AutomaticSize ~= Enum.AutomaticSize.Y)
			or host.linedText(o)
		local w, h, fits = extent(o, box.X, box.Y)
		instead, firm = before, false
		-- An object that sizes itself keeps what its text did in the room it was measured in.
		if room then
			local _, tall, fitted = extent(o, room.X, room.Y)
			fits = fitted and tall <= room.Y + 1e-3
			-- One right in a scaled interface breaks its lines there too.
			if host.scaledArea(o.Parent) then
				w, h = extent(o, room.X, box.Y)
			end
		elseif measured then
			-- One line fits whatever its height, but not where it was measured to size
			-- what holds it.
			fits = fits and h <= box.Y + 1e-3
		end
		return Vector2.new(w, h), fits
	end
	-- How much room the text takes, for AutomaticSize, within what it may use.
	function host.textExtent(o, width, height)
		local w, h = extent(o, width, height)
		return Vector2.new(w, h)
	end
	-- The size extent() settles on.
	local function settled(o, text, width, height)
		local size
		local real = host.textExtentOf
		host.textExtentOf = function(runs, a, b, spacing, cut, line)
			-- The first reading counts, or the last of those that find a size.
			if not size or o.TextScaled then
				size = { runs, a, b, spacing, cut, line }
			end
			return real(runs, a, b, spacing, cut, line)
		end
		instead = text
		extent(o, width, height)
		instead = nil
		host.textExtentOf = real
		return size
	end
	-- What src/fonts.rs needs to place an object's glyphs, or nil without any.
	function host.textDrawn(o, given)
		local text = given or shown(o)
		local color, clear
		if o.ClassName == "TextBox" and text == "" then
			text = o.PlaceholderText
			color = { o.PlaceholderColor3.R * 255, o.PlaceholderColor3.G * 255, o.PlaceholderColor3.B * 255 }
		end
		if text == "" and not given then
			return nil
		end
		local box = host.textBox(o)
		local use = settled(o, text, box.X, box.Y)
		return { runs = use[1], room = box.X, width = use[2], height = use[3], spacing = use[4], cut = use[5], size = use[6], color = color, clear = clear, seen = if o.MaxVisibleGraphemes >= 0 then o.MaxVisibleGraphemes else nil }
	end
	local fonts
	local function faceKey(face)
		return `{string.lower(face.Family)}|{face.Weight.Name}|{face.Style.Name}`
	end
	local function fontOf(face)
		if not fonts then
			fonts = {}
			for _, item in Enum.Font:GetEnumItems() do
				local ok, f = pcall(Font.fromEnum, item)
				if ok and not fonts[faceKey(f)] then
					fonts[faceKey(f)] = item
				end
			end
		end
		return fonts[faceKey(face)] or Enum.Font.Unknown
	end
	bounds = host.asStyled(bounds)
	local entries = {
		LocalizedText = { localized },
		ContentText = { content },
		TextBounds = {
			function(o)
				host.layoutRead()
				return (bounds(o))
			end,
		},
		TextFits = {
			function(o)
				host.layoutRead()
				return (select(2, bounds(o)))
			end,
		},
		-- Whole numbers from 1 to 100.
		TextSize = {
			function(o)
				return host.rawGet(o, "TextSize")
			end,
			function(o, v)
				local n = if type(v) == "string" then tonumber(v) or 0 else v
				expect("TextSize", "number", n)
				n = math.clamp(math.floor(n), 1, 100)
				if n ~= v and v == v then
					o.TextSize = n
					return true
				end
				return nil
			end,
		},
		Font = {
			function(o)
				return fontOf(o.FontFace)
			end,
			function(o, v)
				local item = if typeof(v) == "EnumItem" and v.EnumType == Enum.Font then v
					elseif type(v) == "string" then Enum.Font:FromName(v)
					elseif type(v) == "number" then Enum.Font:FromValue(v)
					else nil
				if not item or item == Enum.Font.Unknown then
					error(`Unable to assign property Font. Invalid value {tostring(v)} for enum Font`, 0)
				end
				o.FontFace = Font.fromEnum(item)
				return true
			end,
		},
		OpenTypeFeaturesError = {
			function()
				return ""
			end,
		},
	}
	for _, class in { "TextLabel", "TextButton", "TextBox" } do
		local own = entries
		if class == "TextBox" then
			-- A box shows its translation, but does not tell it.
			own = table.clone(entries)
			own.LocalizedText = nil
		end
		derive(class, own)
	end
	local function stored(key, default)
		return {
			function(o)
				local ok, v = pcall(host.rawGet, o, key)
				return if ok then v else default
			end,
			function(_, v)
				expect(key, "number", v)
			end,
		}
	end
	derive("TextBox", {
		CursorPosition = stored("CursorPosition", 1),
		SelectionStart = stored("SelectionStart", -1),
	})
end
