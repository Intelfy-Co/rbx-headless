-- Translation: LocalizationTables, Translators and the text of localized interfaces,
-- by rules read from Studio. A table keeps its entries in Contents, the JSON form
-- Roblox saves, so places, clones and the instance model carry them.
return function(host, method, env)
	local headless = env.headless
	local EMPTY = {}

	---- Locales
	-- "ES_mx" is kept as "es-mx".
	local function tidy(locale)
		return (string.gsub(string.lower(locale), "_", "-"))
	end
	-- Chinese is two written languages: a region uses one of them.
	local SCRIPTS = { ["zh-cn"] = "zh-hans", ["zh-sg"] = "zh-hans", ["zh-tw"] = "zh-hant", ["zh-hk"] = "zh-hant" }
	-- A main dialect stands in for its language's other main dialect.
	local PAIRS = {
		["es-es"] = "es-mx",
		["en-us"] = "en-gb",
		["pt-br"] = "pt-pt",
		["fr-fr"] = "fr-ca",
	}
	for a, b in table.clone(PAIRS) do
		PAIRS[b] = a
	end
	local languages = {}
	local function language(locale)
		local found = languages[locale]
		if not found then
			found = SCRIPTS[locale] or string.match(locale, "^zh%-han[st]") or string.match(locale, "^[^-]*")
			languages[locale] = found
		end
		return found
	end
	-- The first of a language's dialects that `values` has, in alphabetical order, but
	-- the plain language and then a main dialect's partner before the others.
	local function among(values, wanted, partner)
		if values[wanted] then
			return values[wanted]
		elseif partner and values[partner] and language(partner) == wanted then
			return values[partner]
		end
		local first
		for locale in values do
			if language(locale) == wanted and (not first or locale < first) then
				first = locale
			end
		end
		return first and values[first]
	end
	local function valueIn(values, locale)
		local found = values[locale]
		if found or next(values) == nil then
			return found
		end
		found = among(values, language(locale), PAIRS[locale])
		if not found and SCRIPTS[locale] then
			if SCRIPTS[locale] == "zh-hans" then
				found = among(values, "zh-hant", "zh-tw")
			else
				found = among(values, "zh-hans", "zh-cn")
			end
		end
		return found
	end

	---- Numbers and dates, as each language writes them
	local DATES = {
		us = { "mdy", "/", false },
		en = { "dmy", "/", true },
		de = { "dmy", ".", true },
		ja = { "ymd", "/", true },
		zh = { "ymd", "/", false },
		hk = { "dmy", "/", false },
		other = { "ymd", "-", true },
	}
	-- What separates thousands and decimals, how a date is written, and the clock.
	local STYLES = {
		en = { ",", ".", DATES.us, 12 },
		["en-gb"] = { ",", ".", DATES.en, 24 },
		["en-au"] = { ",", ".", DATES.en, 12 },
		["en-nz"] = { ",", ".", DATES.en, 12 },
		["en-ca"] = { ",", ".", DATES.other, 12 },
		es = { ".", ",", DATES.en, 24 },
		["es-mx"] = { ",", ".", DATES.en, 12 },
		fr = { "\u{A0}", ",", DATES.en, 24 },
		["fr-ca"] = { "\u{A0}", ",", DATES.other, 24 },
		pt = { ".", ",", DATES.en, 24 },
		["pt-pt"] = { "\u{A0}", ",", DATES.en, 24 },
		it = { ".", ",", DATES.en, 24 },
		de = { ".", ",", DATES.de, 24 },
		ru = { "\u{A0}", ",", DATES.de, 24 },
		ja = { ",", ".", DATES.ja, 24 },
		zh = { ",", ".", DATES.zh, 24 },
		["zh-hk"] = { ",", ".", DATES.hk, 24 },
		["zh-sg"] = { ",", ".", DATES.hk, 24 },
		ar = { ",", ".", DATES.hk, 0 },
	}
	local OTHER = { ",", ".", DATES.other, 24 }
	local function styleOf(locale)
		return STYLES[locale] or STYLES[string.match(locale, "^[^-]*")] or OTHER
	end
	local function grouped(digits, by)
		local out, lead = {}, #digits % 3
		if lead > 0 then
			table.insert(out, string.sub(digits, 1, lead))
		end
		for i = lead + 1, #digits, 3 do
			table.insert(out, string.sub(digits, i, i + 2))
		end
		return table.concat(out, by)
	end
	local function numbered(s, style)
		local sign, whole, frac = string.match(s, "^(-?)(%d+)%.?(%d*)$")
		if not sign then
			return s
		end
		return sign .. grouped(whole, style[1]) .. if frac == "" then "" else style[2] .. frac
	end
	local function clock(hour, minute, style)
		if style[4] == 12 then
			return string.format("%d:%02d %s", (hour - 1) % 12 + 1, minute, if hour < 12 then "AM" else "PM")
		end
		return string.format("%02d:%02d", hour, minute) .. if style[4] == 24
			then ""
			else if hour < 12 then " AM" else " PM"
	end
	local function day(y, m, d, style)
		local date = style[3]
		local form = if date[3] then "%02d" else "%d"
		local parts = { y = string.format(if date[3] then "%04d" else "%d", y), m = string.format(form, m), d = string.format(form, d) }
		local out = {}
		for i = 1, 3 do
			out[i] = parts[string.sub(date[1], i, i)]
		end
		return table.concat(out, date[2])
	end
	local MONTHS = { 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
	local function dated(y, m, d, hour, minute, second)
		return m >= 1 and m <= 12 and d >= 1 and d <= MONTHS[m] and (hour or 0) < 24 and (minute or 0) < 60 and (second or 0) < 60
	end

	---- Forms: a text with parameters such as {1}, {name} or {name:format}
	local FORMATS = {
		int = true,
		fixed = true,
		num = true,
		hex = true,
		HEX = true,
		datetime = true,
		iso8601 = true,
		shorttime = true,
		shortdatetime = true,
		shortdate = true,
		translate = true,
	}
	-- A form's text and parameters in turn, and what is wrong after them, if anything.
	-- `quoted` tells whether the message begins with the text.
	local forms, formCount = {}, 0
	local function read(s)
		local out, buffer, i, n = {}, {}, 1, #s
		local named
		local form = { parts = out, text = s, parameters = 0 }
		local function wrong(message, bare)
			form.wrong, form.bare = message, bare
		end
		local function flush()
			local text = table.concat(buffer)
			if text ~= "" then
				table.insert(out, text)
			end
			table.clear(buffer)
		end
		while i <= n do
			local at = string.find(s, "[{}]", i)
			if not at then
				table.insert(buffer, string.sub(s, i))
				break
			end
			table.insert(buffer, string.sub(s, i, at - 1))
			local c = string.sub(s, at, at)
			if string.sub(s, at + 1, at + 1) == c then
				table.insert(buffer, c)
				i = at + 2
				continue
			elseif c == "}" then
				wrong("Unescaped '}' at end of string, not part of a parameter token.", true)
				break
			elseif at == n then
				wrong("Incomplete parameter or unescaped '{' at end of string.", true)
				break
			end
			local close = string.find(s, "}", at, true)
			if not close then
				wrong("Incomplete parameter token at end of string.")
				break
			end
			local token = string.sub(s, at + 1, close - 1)
			if token == "" then
				if n == 2 then
					break
				end
				wrong(`Empty parameter token at [{at}]`)
				break
			end
			local colon = string.find(token, ":", 1, true)
			local name, format = token, nil
			if colon then
				name, format = string.sub(token, 1, colon - 1), string.sub(token, colon + 1)
			end
			local index
			if name == "" then
				wrong(`Empty parameter name at [{at}]`)
			elseif string.find(name, "^%d") then
				index = string.match(name, "^%d+$") and tonumber(name)
				if not index then
					wrong(`Invalid parameter index "{name}".`)
				elseif index > 2147483647 then
					wrong("stoi: out of range", true)
					form.index = true
				elseif index == 0 then
					wrong(`Parameter index "{name}" out of range. Parameter indexes must be > 0.`)
				end
			elseif string.find(name, "[^%w_]") then
				wrong(
					`Invalid parameter name "{name}". Parameter names can only contain letters (A-Z, a-z), digits (0-9), and underscores (_).`
				)
			end
			if form.wrong then
				break
			elseif format == "" then
				wrong(`Empty parameter format specifier at [{close - 1}]`)
				break
			elseif format and not FORMATS[format] then
				wrong(`Unknown format specifier "{format}"`)
				break
			end
			if named == nil then
				named = index == nil
			elseif named ~= (index == nil) then
				wrong(
					if named
						then `Inconsistent parameter types. Found numeric parameter "{name}" after named parameter.`
						else `Inconsistent parameter types. Found named parameter "{name}" after numeric parameter.`
				)
				break
			end
			flush()
			form.parameters += 1
			table.insert(out, { name = index or name, format = format or "" })
			i = close + 1
		end
		flush()
		return form
	end
	local function formOf(s)
		local form = forms[s]
		if not form then
			if formCount > 4096 then
				forms, formCount = {}, 0
			end
			form = read(s)
			forms[s], formCount = form, formCount + 1
		end
		return form
	end
	local function complaint(form)
		return if form.bare then form.wrong else `"{form.text}". {form.wrong}`
	end
	local function plainOf(form)
		return table.concat(form.parts)
	end

	---- Values in a form
	local function numeric(value, format)
		if value == true then
			return 1
		elseif value == false then
			return 0
		elseif type(value) ~= "number" then
			error(`Format type {format} requires numerical parameter.\n`, 0)
		end
		return value
	end
	local function special(v)
		return if v ~= v then "nan" elseif v == math.huge then "inf" elseif v == -math.huge then "-inf" else nil
	end
	local function hex(v)
		if v ~= v then
			error("Format type hex/HEX received nan parameter\n", 0)
		elseif v > 2 ^ 64 or v < -2 ^ 63 then
			error(`Number out of range for hex/HEX format ({special(v) or string.format("%f", v)})\n`, 0)
		end
		v = if v < 0 then math.ceil(v) else math.floor(v)
		if v == 2 ^ 64 then
			return "ffffffffffffffff"
		end
		-- Negative numbers are written in two's complement, from their halves: the whole
		-- would not fit a double.
		local low = v % 2 ^ 32
		local high = (v - low) / 2 ^ 32 % 2 ^ 32
		return if high ~= 0 then string.format("%x%08x", high, low) else string.format("%x", low)
	end
	local NO_DATE = "Format string date/time parameters are encoded as numbers (seconds since Epoch) or iso8601 strings.\n"
	-- The first time that is too late: in January 2038.
	local LAST = 2147483647
	local function seconds(value)
		if type(value) == "boolean" then
			return if value then 1 else 0
		elseif type(value) == "string" then
			local y, m, d, h, min, s = string.match(value, "^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)Z$")
			if not y then
				error(`Error interpreting string as a date/time. ({value})  Must be of the form YYYY-mm-ddTHH:MM:SSZ\n`, 0)
			end
			y, m, d, h, min, s = tonumber(y), tonumber(m), tonumber(d), tonumber(h), tonumber(min), tonumber(s)
			if not dated(y, m, d, h, min, s) then
				error(`Error interpreting string as a date/time. ({value})  Date/time fields failed bound check\n`, 0)
			end
			return env.os.time({ year = y, month = m, day = d, hour = h, min = min, sec = s })
		elseif type(value) ~= "number" then
			error(NO_DATE, 0)
		elseif value ~= value then
			return 0
		end
		local n = if value < 0 then math.ceil(value - 0.5) else math.floor(value + 0.5)
		if n < 0 or n >= LAST then
			local shown = if n >= 2 ^ 63
				then "9223372036854775807"
				elseif n <= -2 ^ 63 then "-9223372036854775808"
				else string.format("%.0f", n)
			error(`Error interpreting number as a date/time ({shown}) out of range.\n`, 0)
		end
		return n + 0
	end
	local function asText(value)
		local kind = typeof(value)
		if kind == "table" then
			return "{}"
		elseif kind == "Instance" or kind == "function" then
			return kind
		elseif kind == "EnumItem" then
			return value.Name
		elseif kind == "Enum" or kind == "Enums" then
			return "nil"
		elseif kind == "DateTime" then
			return string.format("%.0f", value.UnixTimestampMillis)
		end
		return tostring(value)
	end
	local translate
	local function written(value, format, locale, search)
		if format == "" then
			if type(value) == "boolean" then
				return if value then "1" else "0"
			elseif type(value) == "number" then
				return special(value) or string.format("%.2f", value)
			end
			return asText(value)
		elseif format == "translate" then
			local s = asText(value)
			if type(value) == "number" then
				s = string.upper(special(value) or "")
				s = if s == "" then string.format("%.20g", value) else s
			end
			return translate(search, locale, env.game, s)
		elseif format == "int" then
			value = numeric(value, format)
			return special(value) or string.format("%.0f", value)
		elseif format == "fixed" then
			value = numeric(value, format)
			return special(value) or string.format("%.2f", value)
		elseif format == "num" then
			value = numeric(value, format)
			return special(value) or numbered(string.format("%.2f", value), styleOf(locale))
		elseif format == "hex" then
			return hex(numeric(value, "hex/HEX"))
		elseif format == "HEX" then
			return string.upper(hex(numeric(value, "hex/HEX")))
		end
		local at = seconds(value)
		if format == "datetime" then
			return env.os.date("!%Y-%m-%d %H:%M:%S", at)
		elseif format == "iso8601" then
			return env.os.date("!%Y-%m-%dT%H:%M:%SZ", at)
		end
		local t, style = env.os.date("*t", at), styleOf(locale)
		if format == "shorttime" then
			return clock(t.hour, t.min, style)
		elseif format == "shortdate" then
			return day(t.year, t.month, t.day, style)
		end
		return day(t.year, t.month, t.day, style) .. " " .. clock(t.hour, t.min, style)
	end
	local KEYS = { number = true, string = true }
	local function argument(args, name)
		if type(args) ~= "table" then
			error("Found parameter token, but had no parameters", 0)
		end
		local n = #args
		if n > 0 or next(args) == nil then
			local index = if type(name) == "number" then name else 0
			if n == 0 then
				error(`Parameter index "{index}" was out of range of empty array`, 0)
			elseif index < 1 or index > n then
				error(`Parameter index "{index}" was out of range [1-{n}]`, 0)
			end
			return args[index]
		end
		for key in args do
			if not KEYS[type(key)] and typeof(key) ~= "Instance" then
				error("Invalid table key type used", 0)
			end
		end
		if type(name) == "number" then
			error("Expected array table, but table contained named arguments.", 0)
		elseif args[name] == nil then
			error(`Parameter name "{name}" not found in table`, 0)
		end
		return args[name]
	end
	local function filled(s, args, locale, search)
		local form = formOf(s)
		local out = {}
		for i, part in form.parts do
			out[i] = if type(part) == "string"
				then part
				else written(argument(args, part.name), part.format, locale, search)
		end
		if form.wrong then
			error(form.wrong, 0)
		end
		return table.concat(out)
	end

	---- Templates: a source with parameters stands for every text of its form
	local function escaped(s)
		return (string.gsub(s, "%p", "%%%0"))
	end
	-- Where a whole number that starts at i ends: it has no needless zeros.
	local function wholeEnd(s, i)
		local _, to = string.find(s, "^-?[1-9]%d*", i)
		if not to then
			_, to = string.find(s, "^0", i)
		end
		return to
	end
	local function decimalEnd(s, i, style)
		local _, to = string.find(s, "^" .. escaped(style[2]) .. "%d+", i)
		return to
	end
	local function datePattern(style)
		local date, out = style[3], {}
		for i = 1, 3 do
			out[i] = if string.sub(date[1], i, i) == "y" then "(%d%d%d%d)" else "(%d%d?)"
		end
		return table.concat(out, escaped(date[2]))
	end
	local function parsedDate(style, a, b, c)
		local got = {}
		for i, v in { a, b, c } do
			got[string.sub(style[3][1], i, i)] = tonumber(v)
		end
		return if got.m >= 1 and got.m <= 12 and got.d >= 1 and got.d <= 31 then got else nil
	end
	-- An hour with AM or PM after it is one of twelve, except in Arabic.
	local function parsedClock(s, i, style)
		local _, to, hour, minute = string.find(s, "^(%d%d?):(%d%d)", i)
		if not to then
			return nil
		end
		hour, minute = tonumber(hour), tonumber(minute)
		local _, far, half = string.find(s, "^ ([AaPp])[Mm]", to + 1)
		if far then
			to = far
			if style[4] ~= 0 then
				if hour < 1 or hour > 12 then
					return nil
				end
				hour = hour % 12 + if string.lower(half) == "p" then 12 else 0
			end
		end
		if hour > 23 or minute > 59 then
			return nil
		end
		return to, hour, minute
	end
	-- For each format, where a text that starts at i ends, written as the table's own
	-- language (`from`) writes it, and what it is in another language (`to`).
	local FITS = {
		int = function(s, i)
			local to = wholeEnd(s, i)
			return to, to and string.sub(s, i, to)
		end,
		hex = function(s, i)
			local _, to = string.find(s, "^[0-9a-f]+", i)
			return to, to and string.sub(s, i, to)
		end,
		HEX = function(s, i)
			local _, to = string.find(s, "^[0-9A-F]+", i)
			return to, to and string.sub(s, i, to)
		end,
		fixed = function(s, i, from, into)
			local at = string.match(s, "^-()0", i) or wholeEnd(s, i)
			local to = at and decimalEnd(s, at + 1, from)
			return to, to and string.gsub(string.sub(s, i, to), escaped(from[2]), into[2])
		end,
		num = function(s, i, from, into)
			local at = string.match(s, "^-?()0", i)
			if not at then
				at = select(2, string.find(s, "^-?[1-9]%d?%d?", i))
				local far = at
				while far do
					at = far
					far = select(2, string.find(s, "^" .. escaped(from[1]) .. "%d%d%d", at + 1))
				end
			end
			if not at then
				return nil
			end
			local to = decimalEnd(s, at + 1, from) or at
			local bare = string.gsub(string.sub(s, i, to), escaped(from[1]), "")
			return to, numbered((string.gsub(bare, escaped(from[2]), ".")), into)
		end,
		datetime = function(s, i)
			local _, to, y, m, d, h, min, sec = string.find(s, "^(%d%d%d%d)%-(%d%d)%-(%d%d) (%d%d):(%d%d):(%d%d)", i)
			if not to or not dated(tonumber(y), tonumber(m), tonumber(d), tonumber(h), tonumber(min), tonumber(sec)) then
				return nil
			end
			return to, string.sub(s, i, to)
		end,
		iso8601 = function(s, i)
			local _, to, y, m, d, h, min, sec = string.find(s, "^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)Z", i)
			if not to or not dated(tonumber(y), tonumber(m), tonumber(d), tonumber(h), tonumber(min), tonumber(sec)) then
				return nil
			end
			return to, string.sub(s, i, to)
		end,
		shortdate = function(s, i, from, into)
			local _, to, a, b, c = string.find(s, "^" .. datePattern(from), i)
			local got = to and parsedDate(from, a, b, c)
			if not got then
				return nil
			end
			return to, day(got.y, got.m, got.d, into)
		end,
		shorttime = function(s, i, from, into)
			local to, hour, minute = parsedClock(s, i, from)
			return to, to and clock(hour, minute, into)
		end,
		shortdatetime = function(s, i, from, into)
			local _, at, a, b, c = string.find(s, "^" .. datePattern(from) .. " ", i)
			local got = at and parsedDate(from, a, b, c)
			if not got then
				return nil
			end
			local to, hour, minute = parsedClock(s, at + 1, from)
			return to, to and day(got.y, got.m, got.d, into) .. " " .. clock(hour, minute, into)
		end,
	}
	-- What a template's parameters stand for in s, as `into` writes it, or nil. Each
	-- takes the first text that fits it, and nothing is tried again.
	local function captures(form, s, from, into)
		local parts, got, i = form.parts, {}, 1
		for k, part in parts do
			local taken
			if type(part) == "string" then
				if string.sub(s, i, i + #part - 1) ~= part then
					return nil
				end
				i += #part
				continue
			elseif FITS[part.format] then
				local to, value = FITS[part.format](s, i, from, into)
				if not to then
					return nil
				end
				taken, i = value, to + 1
			elseif parts[k + 1] == nil then
				taken, i = string.sub(s, i), #s + 1
			else
				local following = parts[k + 1]
				local at = if parts[k + 2] == nil
					then #s - #following + 1
					else string.find(s, following, i, true)
				if not at or at < i then
					return nil
				end
				taken, i = string.sub(s, i, at - 1), at
			end
			-- The first of a repeated parameter's texts is the one that counts.
			if got[part.name] == nil then
				got[part.name] = taken
			end
		end
		return if i > #s then got else nil
	end

	---- Entries
	-- A table's entries are kept by source, each source where it was first added, and
	-- within one by context and then key.
	local function before(a, b)
		if a.context ~= b.context then
			return a.context < b.context
		end
		return a.key < b.key
	end
	local function place(index, e)
		local group = index.sources[e.source]
		if not group then
			group = {}
			index.sources[e.source] = group
			table.insert(index.groups, group)
		end
		local at = #group + 1
		while at > 1 and before(e, group[at - 1]) do
			at -= 1
		end
		table.insert(group, at, e)
		if e.key ~= "" then
			index.keys[e.key] = e
		end
	end
	local function drop(index, e)
		local group = index.sources[e.source]
		table.remove(group, table.find(group, e))
		if #group == 0 then
			index.sources[e.source] = nil
			table.remove(index.groups, table.find(index.groups, group))
		end
		if e.key ~= "" then
			index.keys[e.key] = nil
		end
	end
	local function find(index, key, source, context)
		if key ~= "" then
			return index.keys[key]
		end
		for _, e in index.sources[source] or EMPTY do
			if e.key == "" and e.context == context then
				return e
			end
		end
		return nil
	end
	local function indexed(list)
		local index = { groups = {}, sources = {}, keys = {} }
		for _, e in list do
			if type(e) ~= "table" then
				continue
			end
			local new = {
				key = e.key or "",
				source = e.source or "",
				context = e.context or "",
				examples = e.examples or e.example or "",
				values = {},
			}
			for locale, s in e.values or EMPTY do
				if s ~= "" then
					new.values[tidy(locale)] = s
				end
			end
			if not find(index, new.key, new.source, new.context) then
				place(index, new)
			end
		end
		return index
	end
	-- What a table's Contents say, read again only when they change.
	local known = host.byObject()
	local function entries(t)
		local contents = t.Contents
		local kept = known[t]
		if not kept or kept.contents ~= contents then
			local ok, list = pcall(host.decode, contents)
			local index = indexed(if ok and type(list) == "table" then list else EMPTY)
			kept = { contents = contents, index = index }
			host.keep(known, t, kept)
		end
		kept.index.locale = tidy(t.SourceLocaleId)
		return kept.index
	end
	local function store(t, index)
		local list = {}
		for _, group in index.groups do
			for _, e in group do
				table.insert(list, e)
			end
		end
		index.whole, index.templates = nil, nil
		local contents = if #list == 0 then "[]" else host.encode(list)
		t.Contents = contents
		host.keep(known, t, { contents = t.Contents, index = index })
	end
	local function public(e)
		return { Key = e.key, Source = e.source, Context = e.context, Example = e.examples, Values = table.clone(e.values) }
	end
	local function listed(index)
		local out = {}
		for _, group in index.groups do
			for _, e in group do
				table.insert(out, public(e))
			end
		end
		return out
	end
	local function sound(source)
		local form = formOf(source)
		if form.wrong then
			error(complaint(form), 0)
		end
	end
	method("LocalizationTable", "GetEntries", function(t)
		return listed(entries(t))
	end)
	method("LocalizationTable", "SetEntries", function(t, list)
		if type(list) ~= "table" or (next(list) ~= nil and #list == 0) then
			error("entries was not an array.", 0)
		end
		local index = { groups = {}, sources = {}, keys = {} }
		for i = 1, #list do
			local e = list[i]
			if type(e) ~= "table" then
				error(`Entry at index {i} was not a table.`, 0)
			end
			local new = { values = {} }
			for field, name in { key = "Key", source = "Source", context = "Context", examples = "Example" } do
				local v = e[name]
				if v ~= nil and type(v) ~= "string" then
					error(`Entry at index {i} had invalid Key/Source/Context: Entry at index {i} "{name}" was not a string.`, 0)
				end
				new[field] = v or ""
			end
			local values = e.Values
			if values == nil then
				error(`Entry at index {i} had was missing "Values".`, 0)
			elseif type(values) ~= "table" or #values > 0 then
				error(`Entry at index {i} ["Values"] was not a table.`, 0)
			end
			for locale, s in values do
				if type(s) ~= "string" then
					error(`Entry at index {i} "{locale}" was not a string.`, 0)
				elseif s ~= "" and locale ~= "" then
					new.values[tidy(tostring(locale))] = s
				end
			end
			local form = formOf(new.source)
			if form.wrong then
				if form.index then
					error(form.wrong, 0)
				end
				error(`Entry at index {i} had invalid Key/Source/Context: {complaint(form)}`, 0)
			elseif new.key == "" and new.source == "" then
				error(
					`Entry at index {i} had invalid Key/Source/Context: Cannot create entry with empty source text and no key.`,
					0
				)
			end
			if find(index, new.key, new.source, new.context) then
				if new.key ~= "" then
					error(
						`Entry at index {i} has the same (key) or (key,source,context) tuple as another entry. key: "{new.key}", source: "{new.source}", context: "{new.context}"`,
						0
					)
				end
			else
				place(index, new)
			end
		end
		store(t, index)
	end)
	local function change(t, key, source, context, create, fn)
		local index = entries(t)
		-- Until it is stored again, what is kept is not what Contents says.
		host.keep(known, t, nil)
		local e = find(index, key, source, context)
		if not e and create then
			if key == "" and source == "" then
				error("Cannot create entry with empty source text and no key.", 0)
			end
			e = {
				key = key,
				source = if source == "{}" then "" else source,
				context = context,
				examples = "",
				values = {},
			}
			place(index, e)
		end
		if e then
			fn(e, index)
			store(t, index)
		end
	end
	-- An entry under another key, source or context, unless one is there already.
	local function moved(t, key, source, context, field, value)
		change(t, key, source, context, true, function(e, index)
			if e[field] == value then
				return
			end
			local wanted = { key = e.key, source = e.source, context = e.context }
			wanted[field] = value
			local there = find(index, wanted.key, wanted.source, wanted.context)
			if there and there ~= e then
				error("The modified entry would conflict with an existing entry.", 0)
			end
			local group = index.sources[e.source]
			if field == "source" and #group == 1 and not index.sources[value] and (e.key ~= "" or value ~= "") then
				index.sources[e.source] = nil
				index.sources[value] = group
				e.source = value
				return
			end
			if field ~= "source" and #group == 1 and (wanted.key ~= "" or wanted.source ~= "") then
				-- Nothing to sort: its source keeps its place.
				index.keys[e.key] = nil
				e[field] = value
				if e.key ~= "" then
					index.keys[e.key] = e
				end
				return
			end
			drop(index, e)
			if wanted.key == "" and wanted.source == "" then
				store(t, index)
				error("Failed to add entry to index after modifying.", 0)
			end
			e[field] = value
			place(index, e)
		end)
	end
	method("LocalizationTable", "SetEntryValue", function(t, key, source, context, locale, value)
		local form = formOf(value)
		if form.wrong then
			error(form.wrong, 0)
		end
		sound(source)
		locale = tidy(locale)
		change(t, key, source, context, true, function(e)
			if locale ~= "" then
				e.values[locale] = if value == "" then nil else value
			end
		end)
	end)
	method("LocalizationTable", "RemoveEntryValue", function(t, key, source, context, locale)
		change(t, key, source, context, false, function(e)
			e.values[tidy(locale)] = nil
		end)
	end)
	method("LocalizationTable", "RemoveEntry", function(t, key, source, context)
		change(t, key, source, context, false, function(e, index)
			drop(index, e)
		end)
	end)
	method("LocalizationTable", "RemoveTargetLocale", function(t, locale)
		local index = entries(t)
		for _, group in index.groups do
			for _, e in group do
				e.values[locale] = nil
			end
		end
		store(t, index)
	end)
	method("LocalizationTable", "SetEntryKey", function(t, key, source, context, newKey)
		moved(t, key, source, context, "key", newKey)
	end)
	method("LocalizationTable", "SetEntrySource", function(t, key, source, context, newSource)
		sound(newSource)
		moved(t, key, source, context, "source", newSource)
	end)
	method("LocalizationTable", "SetEntryContext", function(t, key, source, context, newContext)
		moved(t, key, source, context, "context", newContext)
	end)
	method("LocalizationTable", "SetEntryExample", function(t, key, source, context, example)
		change(t, key, source, context, false, function(e)
			e.examples = example
		end)
	end)

	---- Translators
	-- The texts a table's sources stand for: whole ones, and its templates with the
	-- most text of their own first.
	local function sourcesOf(index)
		if index.whole then
			return index.whole, index.templates
		end
		local wholes, templates = {}, {}
		for source, group in index.sources do
			local form = formOf(source)
			if form.wrong then
				continue
			elseif form.parameters == 0 then
				wholes[plainOf(form)] = group
				continue
			end
			local own, apart = 0, true
			for i, part in form.parts do
				if type(part) == "string" then
					own += #part
				elseif i > 1 and type(form.parts[i - 1]) == "table" then
					apart = false
				end
			end
			if own > 0 and apart then
				table.insert(templates, { form = form, group = group, own = own })
			end
		end
		table.sort(templates, function(a, b)
			if a.own ~= b.own then
				return a.own > b.own
			end
			return a.form.text < b.form.text
		end)
		index.whole, index.templates = wholes, templates
		return wholes, templates
	end
	-- The entry whose context ends most like the object's full name.
	local function shared(a, b)
		local n = 0
		while n < #a and n < #b and string.byte(a, #a - n) == string.byte(b, #b - n) do
			n += 1
		end
		return n
	end
	local function best(group, locale, path)
		local found, score
		for _, e in group do
			local value = valueIn(e.values, locale)
			if value then
				local s = if #group == 1 then 0 else shared(e.context, path)
				if not found or s >= score then
					found, score = value, s
				end
			end
		end
		return found
	end
	function translate(search, locale, context, text)
		local path
		for _, index in search() do
			if text == "" then
				break
			end
			local wholes, templates = sourcesOf(index)
			local group, got, template = wholes[text], nil, nil
			local style, to = styleOf(index.locale), styleOf(locale)
			if not group then
				for _, candidate in templates do
					got = captures(candidate.form, text, style, to)
					if got then
						group, template = candidate.group, candidate.form
						break
					end
				end
			end
			if not group then
				continue
			end
			path = path or context:GetFullName()
			local value = best(group, locale, path)
			if not value then
				continue
			end
			local form = formOf(value)
			if not got then
				if form.wrong or form.parameters > 0 or value == "{}" then
					continue
				end
				return plainOf(form)
			elseif form.wrong then
				error(complaint(form), 0)
			end
			local kinds = {}
			for _, part in template.parts do
				if type(part) == "table" and not kinds[part.name] then
					kinds[part.name] = part.format
				end
			end
			local out = {}
			for i, part in form.parts do
				if type(part) == "string" then
					out[i] = part
					continue
				end
				local name = part.name
				if not kinds[name] then
					error(
						`Match expression missing parameter {if type(name) == "number" then name else `"{name}"`} used in replace expression.`,
						0
					)
				elseif kinds[name] ~= part.format then
					error("Parameter format types did not match!", 0)
				end
				out[i] = if part.format == "translate"
					then translate(search, locale, context, got[name])
					else got[name]
			end
			return table.concat(out)
		end
		return text
	end
	-- The tables a translator searches, in order.
	local searches = {}
	local function translator(locale, search)
		local tr = Instance.new("Translator")
		tr.Name = "Instance"
		tr.LocaleId = locale
		searches[tr] = search
		return tr
	end
	method("LocalizationTable", "GetTranslator", function(t, locale)
		return translator(tidy(locale), function()
			local lists, at = {}, t
			while at and at:IsA("LocalizationTable") do
				table.insert(lists, entries(at))
				at = at.Parent
			end
			return lists
		end)
	end)
	method("Translator", "Translate", function(tr, context, text)
		if context == nil then
			error("Context must be an Instance.", 0)
		end
		return translate(searches[tr], tr.LocaleId, context, text)
	end)
	method("Translator", "FormatByKey", function(tr, key, args)
		local locale = tr.LocaleId
		local search = searches[tr]
		for _, index in search() do
			local e = index.keys[key]
			local value = e and valueIn(e.values, locale)
			if e and not value and e.source ~= "" and e.source ~= "{}" and language(index.locale) == language(locale) then
				value = e.source
			end
			if value then
				return filled(value, args, locale, search)
			end
		end
		error(`Key {key} not found for locale {locale}`, 0)
	end)

	---- The service
	-- Its tables, then the cloud table that headless.translations stands in for: a list
	-- of entries in GetEntries form.
	headless.countryRegions = {}
	local function cloud()
		local list = {}
		for i, e in headless.translations or EMPTY do
			list[i] = { key = e.Key, source = e.Source, context = e.Context, examples = e.Example, values = e.Values }
		end
		local index = indexed(list)
		index.locale = "en-us"
		return index
	end
	local function serviceTables(service)
		local lists = {}
		for _, o in service:GetDescendants() do
			if o:IsA("LocalizationTable") then
				table.insert(lists, entries(o))
			end
		end
		if headless.translations then
			table.insert(lists, cloud())
		end
		return lists
	end
	-- The tables an interface names: the nearest RootLocalizationTable and the tables
	-- it is in.
	local function named(at, fn)
		while at do
			local root = at:IsA("GuiBase2d") and at.RootLocalizationTable
			if root then
				while root and root:IsA("LocalizationTable") do
					fn(root)
					root = root.Parent
				end
				return
			end
			at = at.Parent
		end
	end
	-- Entries in the order automatic localization searches tables: those the interface
	-- names, then each table under LocalizationService from its deepest descendants up,
	-- then the cloud table.
	method("LocalizationService", "GetTableEntries", function(service, instance)
		if instance ~= nil and typeof(instance) ~= "Instance" then
			error(`Unable to cast {typeof(instance)} to Instance`, 2)
		end
		local out = {}
		named(instance, function(t)
			table.insert(out, listed(entries(t)))
		end)
		for _, child in service:GetChildren() do
			if child:IsA("LocalizationTable") then
				local nested, depth = {}, {}
				for i, d in child:GetDescendants() do
					if d:IsA("LocalizationTable") then
						local n, p = 0, d
						while p ~= child do
							n, p = n + 1, p.Parent
						end
						depth[d] = n * 1e6 - i
						table.insert(nested, d)
					end
				end
				table.sort(nested, function(a, b)
					return depth[a] > depth[b]
				end)
				table.insert(nested, child)
				for _, t in nested do
					table.insert(out, listed(entries(t)))
				end
			end
		end
		if headless.translations then
			table.insert(out, listed(cloud()))
		end
		return out
	end)
	-- Core scripts do not run offline. headless.corescriptTables lists entry lists in
	-- GetEntries form, returned as LocalizationTables that each call shares.
	local core = setmetatable({}, { __mode = "k" })
	method("LocalizationService", "GetCorescriptLocalizations", function()
		local fixture = headless.corescriptTables or EMPTY
		local made = core[fixture]
		if not made then
			made = {}
			for i, list in fixture do
				local t = Instance.new("LocalizationTable")
				t.Name = "CoreScriptLocalization" .. i
				t:SetEntries(list)
				table.insert(made, t)
			end
			core[fixture] = made
		end
		return table.clone(made)
	end)
	-- A player's translator follows the player's LocaleId.
	local following = {}
	local afterLocale = host.afterWrite.LocaleId
	host.afterWrite.LocaleId = function(o, v, ...)
		if afterLocale then
			afterLocale(o, v, ...)
		end
		for _, tr in following[o] or EMPTY do
			tr.LocaleId = tidy(v)
		end
	end
	method("LocalizationService", "GetTranslatorForPlayerAsync", function(service, player)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			error("GetTranslatorForPlayerAsync expects a Player", 2)
		end
		env.task.wait()
		local tr = translator(tidy(player.LocaleId), function()
			return serviceTables(service)
		end)
		following[player] = following[player] or {}
		table.insert(following[player], tr)
		return tr
	end)
	method("LocalizationService", "GetTranslatorForLocaleAsync", function(service, locale)
		if #locale < 2 then
			error("Too few characters in locale id!", 0)
		end
		env.task.wait()
		return translator(tidy(locale), function()
			return serviceTables(service)
		end)
	end)
	method("LocalizationService", "GetCountryRegionForPlayerAsync", function(_, player)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			error("GetCountryRegionForPlayerAsync expects a Player", 2)
		end
		env.task.wait()
		return headless.countryRegions[player.UserId] or "US"
	end)
	-- The text a localized interface shows, in the player's language: with the tables
	-- it names, or else the service's. Studio looks it up again when its text, its
	-- AutoLocalize or the tables it names change, not when its name or the service's
	-- tables do.
	local looked = host.byObject()
	local afterText = host.afterWrite.Text
	host.afterWrite.Text = function(o, ...)
		if afterText then
			afterText(o, ...)
		end
		if looked[o] then
			host.keep(looked, o, nil)
		end
	end
	function host.autoLocalize(obj, player, source, root)
		local lists, marks = {}, { player.LocaleId, source, root }
		named(obj, function(t)
			local index = entries(t)
			table.insert(lists, index)
			table.insert(marks, index)
			table.insert(marks, t.Contents)
		end)
		local kept = looked[obj]
		if kept and #kept.marks == #marks then
			local same = true
			for i, mark in marks do
				if kept.marks[i] ~= mark then
					same = false
					break
				end
			end
			if same then
				return kept.text
			end
		end
		if #lists == 0 then
			lists = serviceTables(root:GetService("LocalizationService"))
		end
		local ok, text = pcall(translate, function()
			return lists
		end, tidy(player.LocaleId), obj, source)
		text = if ok then text else source
		host.keep(looked, obj, { marks = marks, text = text })
		return text
	end
end
