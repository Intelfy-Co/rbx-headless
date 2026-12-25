-- LocalizationTables and their Translators.
local LS = game:GetService("LocalizationService")
local function lt(list, source, parent)
	local t = Instance.new("LocalizationTable") if source then t.SourceLocaleId = source end
	if list then t:SetEntries(list) end t.Parent = parent return t
end
local function show(t)
	local r = {}
	for _, e in t:GetEntries() do
		local vs = {} for k, x in e.Values do table.insert(vs, k .. "=" .. x) end table.sort(vs)
		table.insert(r, `[{e.Key}|{e.Source}|{e.Context}|{e.Example}|{table.concat(vs, ",")}]`)
	end
	return if #r == 0 then "empty" else table.concat(r, " ")
end
local function E(key, source, values, context, example) return { Key = key, Source = source, Values = values, Context = context, Example = example } end
local function try(f, ...)
	local r = table.pack(pcall(f, ...))
	return if r[1] then tostring(r[2]) else "!" .. (tostring(r[2]):gsub("^[%w%.]*:%d+: ", ""))
end
T("defaults", function() local t = Instance.new("LocalizationTable") return t.Name, t.SourceLocaleId, show(t), #t:GetEntries() end)
-- SetEntries.
local lists = {
	{ "nothing", {} }, { "one", { E("a", "A", { es = "Á" }) } }, { "without Key", { E(nil, "A", { es = "Á" }) } }, { "without Source", { E("a", nil, { es = "Á" }) } },
	{ "without either", { E(nil, nil, { es = "Á" }) } }, { "without Values", { { Key = "a", Source = "A" } } }, { "no values", { E("a", "A", {}) } }, { "upper locale", { E("a", "A", { ["ES-ES"] = "x", fr = "" }) } },
	{ "one key twice", { E("a", "A", { es = "1" }), E("a", "B", { es = "2" }) } }, { "one source twice", { E("", "A", { es = "1" }), E("", "A", { es = "2" }) } }, { "a source twice, one key", { E("", "A", { es = "1" }), E("k", "A", { es = "2" }) } },
	{ "a source in two contexts", { E("", "A", { es = "1" }, "x"), E("", "A", { es = "2" }, "y") } }, { "extra fields", { { Key = "a", Source = "A", Values = { es = "x" }, Other = 1 } } },
	{ "a number key", { { Key = 5, Source = "A", Values = {} } } }, { "a number source", { { Key = "a", Source = 5, Values = {} } } }, { "a number value", { { Key = "a", Source = "A", Values = { es = 5 } } } }, { "Values a string", { { Key = "a", Source = "A", Values = "x" } } }, { "an array of values", { { Key = "a", Source = "A", Values = { "x" } } } },
	{ "an entry a string", { "x" } }, { "a dictionary", { a = 1 } }, { "a hole", { [1] = E("a", "A", {}), [3] = E("c", "C", {}) } }, { "an odd locale", { E("a", "A", { ["not a locale"] = "x", ["es_mx"] = "y" }) } }, { "example", { E("a", "A", { es = "x" }, "c.d", "ex") } },
}
for _, l in lists do
	T("SetEntries, " .. l[1], function() local t = lt({ E("old", "Old", { es = "o" }) }) local r = try(t.SetEntries, t, l[2]) return r, show(t) end)
end
for i, x in { "s", 5, false } do T(`SetEntries with {typeof(x)} {i}`, function() local t = lt({ E("old", "Old", { es = "o" }) }) return try(t.SetEntries, t, x), show(t) end) end
T("SetEntries with nil", function() local t = lt({ E("old", "Old", { es = "o" }) }) return try(t.SetEntries, t, nil), show(t) end)
T("SetEntries with none", function() local t = lt({ E("old", "Old", { es = "o" }) }) return try(t.SetEntries, t), show(t) end)
-- Changing entries.
local BASE = { E("k", "Hello", { es = "Hola", fr = "Salut" }, "a.b", "ex"), E("", "Bye", { es = "Adiós" }), E("", "Bye", { es = "Chao" }, "x.y") }
local calls = {
	{ "SetEntryValue", "k", "", "", "es", "H2" }, { "SetEntryValue", "k", "Hello", "a.b", "de", "Hallo" }, { "SetEntryValue", "k", "Other", "zz", "es", "H3" }, { "SetEntryValue", "", "Bye", "", "es", "A2" }, { "SetEntryValue", "", "Bye", "x.y", "es", "A3" },
	{ "SetEntryValue", "", "Hello", "a.b", "es", "H4" }, { "SetEntryValue", "", "Hello", "", "es", "H5" }, { "SetEntryValue", "new", "New", "", "es", "N" }, { "SetEntryValue", "new", "", "", "es", "N" }, { "SetEntryValue", "", "", "", "es", "N" }, { "SetEntryValue", "k", "Hello", "a.b", "ES", "U" }, { "SetEntryValue", "k", "Hello", "a.b", "es", "" }, { "SetEntryValue", "k", "Hello", "a.b", "", "x" }, { "SetEntryValue", "k", "Hello", "a.b", "en-us", "x" },
	{ "SetEntryValue", 5, "Hello", "a.b", "es", "x" }, { "SetEntryValue", "k", "Hello", "a.b", "es" }, { "SetEntryValue", "k", "Hello", "a.b", "es", 7 }, { "SetEntryValue", nil, "Hello", "a.b", "es", "x" },
	{ "RemoveEntryValue", "k", "Hello", "a.b", "es" }, { "RemoveEntryValue", "k", "", "", "es" }, { "RemoveEntryValue", "k", "Hello", "a.b", "zz" }, { "RemoveEntryValue", "no", "", "", "es" }, { "RemoveEntryValue", "", "Bye", "", "es" },
	{ "RemoveEntry", "k", "Hello", "a.b" }, { "RemoveEntry", "k", "", "" }, { "RemoveEntry", "", "Bye", "" }, { "RemoveEntry", "", "Bye", "x.y" }, { "RemoveEntry", "no", "", "" }, { "RemoveEntry", "", "", "" },
	{ "RemoveTargetLocale", "es" }, { "RemoveTargetLocale", "ES" }, { "RemoveTargetLocale", "zz" }, { "RemoveTargetLocale", "" },
	{ "SetEntryKey", "k", "Hello", "a.b", "k2" }, { "SetEntryKey", "", "Bye", "", "k" }, { "SetEntryKey", "", "Bye", "", "bye" }, { "SetEntryKey", "k", "", "", "" }, { "SetEntryKey", "no", "", "", "z" }, { "SetEntryKey", "", "None", "", "z" },
	{ "SetEntrySource", "k", "Hello", "a.b", "Hi" }, { "SetEntrySource", "k", "", "", "" }, { "SetEntrySource", "", "Bye", "", "Bye2" }, { "SetEntrySource", "", "Bye", "", "" }, { "SetEntrySource", "no", "", "", "S" },
	{ "SetEntryContext", "k", "Hello", "a.b", "q" }, { "SetEntryContext", "", "Bye", "", "x.y" }, { "SetEntryContext", "", "Bye", "x.y", "" }, { "SetEntryContext", "no", "", "", "S" },
	{ "SetEntryExample", "k", "Hello", "a.b", "E2" }, { "SetEntryExample", "", "Bye", "x.y", "E3" }, { "SetEntryExample", "no", "", "", "S" },
	{ "SetEntry", "k", "es", "E" }, { "SetEntry", "k", "en-us", "E" }, { "SetEntry", "n", "es", "E" }, { "RemoveKey", "k" }, { "RemoveKey", "no" }, { "GetString", "es", "k" }, { "GetString", "zz", "k" }, { "GetString", "es", "no" },
}
for i, c in calls do
	local n = 0 for k in c do n = math.max(n, k) end
	local names = {} for k = 2, n do names[k - 1] = if type(c[k]) == "string" then `"{c[k]}"` else tostring(c[k]) end
	T(`{i} {c[1]}({table.concat(names, ", ")})`, function()
		local t = lt(BASE) return try((t :: any)[c[1]], t, table.unpack(c, 2, n)), show(t)
	end)
end
-- Translate.
local D = { E("hi", "Hello", { es = "Hola", ["es-mx"] = "Qué onda", fr = "Salut", ["en-us"] = "Howdy" }), E("empty", "Empty", { es = "" }), E("nosource", "", { es = "nada" }), E("onlymx", "Only", { ["es-mx"] = "Solo" }), E("only-es-es", "Onlyes", { ["es-es"] = "Soloes" }) }
for _, l in { "es", "es-mx", "es-es", "ES", "es_es", "fr", "fr-fr", "de", "en", "en-us", "en-gb", "", "xx" } do
	T(`translate to "{l}"`, function()
		local t = lt(D) local tr = t:GetTranslator(l) local r = { tr.ClassName, tr.Name, tr.LocaleId, tostring(tr.Parent) }
		for _, s in { "Hello", "Empty", "", "Only", "Onlyes", "hello", "Hello ", "None" } do table.insert(r, try(tr.Translate, tr, game, s)) end
		for _, k in { "hi", "empty", "nosource", "onlymx", "only-es-es" } do table.insert(r, k .. ":" .. try(tr.FormatByKey, tr, k)) end
		return table.concat(r, " ; ")
	end)
end
for i, x in { 5, false, {} } do T(`GetTranslator with {typeof(x)} {i}`, function() local t = lt(D) return try(t.GetTranslator, t, x) end) end
T("a table in another language", function()
	local t = lt({ E("hi", "Hola", { ["en-us"] = "Hello", es = "Hola!" }) }, "es") local r = {}
	for _, l in { "es", "en-us", "en", "fr" } do local tr = t:GetTranslator(l) table.insert(r, tr:Translate(game, "Hola") .. " " .. tr:FormatByKey("hi")) end
	return table.concat(r, " ; ")
end)
-- Contexts.
local folder = Instance.new("Folder") folder.Name = "Menu" folder.Parent = workspace
local label = Instance.new("Folder") label.Name = "Title" label.Parent = folder
local CONTEXTS = { "", "Title", "Menu.Title", "Workspace.Menu.Title", "Game.Workspace.Menu.Title", "Menu", "title", "Other.Title", "Title.Other", "itle", "Workspace", "Menu.", ".Title", "Workspace.Title" }
for i, a in CONTEXTS do
	T(`context "{a}"`, function()
		local t = lt({ E("", "S", { es = "ctx" }, a) }) local tr = t:GetTranslator("es")
		return tr:Translate(label, "S"), tr:Translate(folder, "S"), tr:Translate(workspace, "S"), tr:Translate(game, "S")
	end)
	for j = i + 1, #CONTEXTS do
		local b = CONTEXTS[j]
		T(`contexts "{a}" and "{b}"`, function()
			local list = { E("", "S", { es = "a" }, a), E("", "S", { es = "b" }, b) }
			local one, two = lt(list):GetTranslator("es"), lt({ list[2], list[1] }):GetTranslator("es")
			return one:Translate(label, "S") .. two:Translate(label, "S"), one:Translate(folder, "S") .. two:Translate(folder, "S"), one:Translate(game, "S") .. two:Translate(game, "S")
		end)
	end
end
for i, x in { "s", 5, {} } do T(`Translate with the context {typeof(x)} {i}`, function() local tr = lt(D):GetTranslator("es") return try(tr.Translate, tr, x, "Hello") end) end
T("Translate with no context", function() local tr = lt(D):GetTranslator("es") return try(tr.Translate, tr, nil, "Hello"), try(tr.Translate, tr, "Hello"), try(tr.Translate, tr, game), try(tr.Translate, tr, game, 5), try(tr.Translate, tr, Instance.new("Folder"), "Hello") end)
-- Tables in tables.
T("a table's parents", function()
	local top = lt({ E("k", "K", { es = "top" }), E("t", "T", { es = "onlytop" }) }) local mid = lt({ E("k", "K", { es = "mid" }) }, nil, top) local f = Instance.new("Folder") f.Parent = mid local low = lt({ E("z", "Z", { es = "low" }) }, nil, f)
	local r = {} for _, t in { top, mid, low } do local tr = t:GetTranslator("es") for _, s in { "K", "T", "Z" } do table.insert(r, tr:Translate(game, s)) end for _, k in { "k", "t", "z" } do table.insert(r, try(tr.FormatByKey, tr, k)) end end
	return table.concat(r, " ; ")
end)
T("a nearer table without the locale", function()
	local top = lt({ E("k", "K", { es = "top" }) }) local low = lt({ E("k", "K", { fr = "low" }) }, nil, top) local tr = low:GetTranslator("es")
	return tr:Translate(game, "K"), try(tr.FormatByKey, tr, "k")
end)
T("a changed table", function()
	local t = lt({ E("k", "K", { es = "1" }) }) local tr = t:GetTranslator("es") local a = tr:Translate(game, "K") t:SetEntryValue("k", "K", "", "es", "2") local b = tr:Translate(game, "K") t:Destroy() return a, b, tr:Translate(game, "K")
end)
-- FormatByKey's parameters.
local FORMS = { "{1}", "{1} {2}", "{2} {1}", "{name}", "{ name }", "{name:int}", "{name:fixed}", "{name:num}", "{name:hex}", "{name:HEX}", "{name:datetime}", "{name:iso8601}", "{name:translate}", "{name:zzz}", "{name:}", "{}", "{", "}", "{{name}}", "{name", "name}", "a{name}b{name}", "{Name}", "{1:int} {name}", "{my name}", "{a.b}", "{name:INT}", "{name:string}", "{0}", "{name:FIXED}" }
local ARGS = { { "none", nil }, { "empty", {} }, { "strings", { "x", "y", name = "z" } }, { "numbers", { 1234567.891, 2, name = 1234567.891 } }, { "small", { -0.5, name = -0.5 } }, { "whole", { name = 1500000000, [0] = 7, ["my name"] = "m", ["a.b"] = "ab" } }, { "other", { true, name = true } }, { "word", { "Hello", name = "Hello" } } }
for _, form in FORMS do
	T(`form "{form}"`, function()
		local tr = lt({ E("f", "S", { es = form }), E("hi", "Hello", { es = "Hola" }) }):GetTranslator("es") local r = {}
		for _, a in ARGS do table.insert(r, a[1] .. ": " .. try(tr.FormatByKey, tr, "f", a[2])) end
		return table.concat(r, " ; ")
	end)
end
for _, l in { "en-us", "es-es", "fr-fr", "de-de", "pt-br", "ru-ru", "ja-jp", "zh-cn", "ko-kr", "it-it", "tr-tr", "pl-pl", "es-mx", "en-gb", "xx", "ar-001", "th-th", "vi-vn", "id-id", "hi-in" } do
	T(`numbers and times in {l}`, function()
		local tr = lt({ E("f", "{n:int} {n:fixed} {n:num} {n:hex} {t:datetime} {t:iso8601}", {}) }):GetTranslator(l)
		return try(tr.FormatByKey, tr, "f", { n = 1234567.891, t = 1500000000 }), try(tr.FormatByKey, tr, "f", { n = -12.345, t = 0 })
	end)
end
for _, n in { 0, 1, 0.005, 0.5, 1.5, 2.5, 999.995, 1000, 1e6, 1e15, 1e20, -1000, 0 / 0, 1 / 0, -1 / 0, 255, -255, 4294967296 } do
	T(`the number {n}`, function()
		local r = {} for _, k in { "int", "fixed", "num", "hex", "HEX" } do local tr = lt({ E("f", `\{n:{k}}`, {}) }):GetTranslator("en-us") table.insert(r, try(tr.FormatByKey, tr, "f", { n = n })) end
		return table.concat(r, " ; ")
	end)
end
T("FormatByKey, a missing key", function() local tr = lt(D):GetTranslator("es") return try(tr.FormatByKey, tr, "nope"), try(tr.FormatByKey, tr, "nope", {}), try(tr.FormatByKey, tr, ""), try(tr.FormatByKey, tr), try(tr.FormatByKey, tr, 5) end)
T("FormatByKey, odd arguments", function() local tr = lt(D):GetTranslator("es") return try(tr.FormatByKey, tr, "hi", 5), try(tr.FormatByKey, tr, "hi", "s"), try(tr.FormatByKey, tr, "hi", game) end)
-- The service's tables.
T("the service", function() return LS.RobloxLocaleId, #LS:GetChildren(), try(LS.GetTranslatorForLocaleAsync, LS, 5) end)
T("the service's translator", function()
	local a, b = lt({ E("k", "K", { es = "a" }), E("only", "Only", { es = "sólo" }) }, nil, LS), lt({ E("k", "K", { es = "b" }) }, nil, LS) local c = lt({ E("k", "K", { es = "c" }), E("deep", "Deep", { es = "hondo" }) }, nil, b)
	local ok, tr = pcall(LS.GetTranslatorForLocaleAsync, LS, "es") if not ok then return tostring(tr) end
	local r = { tr.LocaleId, tr:Translate(game, "K"), tr:Translate(game, "Only"), tr:Translate(game, "Deep"), try(tr.FormatByKey, tr, "k"), try(tr.FormatByKey, tr, "deep"), try(tr.FormatByKey, tr, "no") }
	a:Destroy() b:Destroy() table.insert(r, tr:Translate(game, "K")) return table.concat(r, " ; ")
end)
