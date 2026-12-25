-- Translate's templates, the choice of dialect, and the order entries are kept in.
local LS = game:GetService("LocalizationService")
local function lt(list, source, parent)
	local t = Instance.new("LocalizationTable") if source then t.SourceLocaleId = source end
	if list then t:SetEntries(list) end t.Parent = parent return t
end
local function E(key, source, values, context, example) return { Key = key, Source = source, Values = values, Context = context, Example = example } end
local function try(f, ...)
	local r = table.pack(pcall(f, ...))
	return if r[1] then tostring(r[2]) else "!" .. (tostring(r[2]):gsub("^[%w%.]*:%d+: ", ""):gsub("\n", "/"))
end
local function of(names) local r = {} for _, n in names do r[n] = n end return r end
-- Source, translation, texts.
for i, c in {
	{ "Hi {1}", "Hola {1}", "Hi 5", "Hi", "Hi ", "Hi Bob", "Hi Bob Lee", "hi 5", " Hi 5", "Hi 5 ", "Hi {1}", "Hi {2}", "Hi a\nb", "Hi 5!" },
	{ "{1} and {2}", "{2} y {1}", "a and b", "a and b and c", " and ", "a and ", "aandb", "a and b c" },
	{ "{1}{2}", "{1}-{2}", "ab", "abc", "a", "", "a b" },
	{ "{who} has {n:int} coins", "{n:int} monedas de {who}", "Bob has 5 coins", "Bob has 5.5 coins", "Bob has 1,234 coins", "Bob has -5 coins", "Bob has x coins", "Bob has  coins", "Bob has 1234567 coins", "Bob has +5 coins", "Bob has 007 coins", "Bob has 1e3 coins" },
	{ "Cost: {1:fixed}", "Precio: {1:fixed}", "Cost: 5", "Cost: 5.5", "Cost: 5.50", "Cost: 5.555", "Cost: 1,234.50", "Cost: x", "Cost: -5.50", "Cost: .5", "Cost: 5." },
	{ "Cost: {1:num}", "Precio: {1:num}", "Cost: 5", "Cost: 5.50", "Cost: 1,234.50", "Cost: 1234.50", "Cost: 1,234", "Cost: 1.234,50", "Cost: 12,34.50", "Cost: -1,234.50", "Cost: 1,234,567.89" },
	{ "Cost: {1:num}", "Precio: {1:int}", "Cost: 1,234.50", "Cost: 1,235.50" }, { "Cost: {1}", "Precio: {1:num}", "Cost: 1234.5", "Cost: 1,234.50", "Cost: x" }, { "Cost: {1:int}", "Precio: {1:num} {1} {1:fixed} {1:hex}", "Cost: 1234" },
	{ "Id {1:hex}", "Nº {1:hex}", "Id ff", "Id FF", "Id 12", "Id xyz" }, { "Id {1:HEX}", "Nº {1:HEX}", "Id ff", "Id FF" },
	{ "On {1:datetime}", "El {1:datetime}", "On 2017-07-14 02:40:00", "On 2017-07-14T02:40:00Z", "On x", "On 2017-07-14" }, { "On {1:iso8601}", "El {1:datetime}", "On 2017-07-14T02:40:00Z", "On 2017-07-14 02:40:00" }, { "On {1:shortdate}", "El {1:shortdate}", "On 7/14/2017", "On 14/07/2017", "On 2017-07-14" }, { "On {1:datetime}", "El {1:shortdate}", "On 2017-07-14 12:40:00" },
	{ "Buy {1:translate}", "Compra {1:translate}", "Buy Sword", "Buy sword", "Buy Bow", "Buy Hi 5" }, { "Buy {1}", "Compra {1:translate}", "Buy Sword", "Buy Bow" }, { "Buy {1:translate}", "Compra {1}", "Buy Sword", "Buy Bow" },
	{ "{1}", "<{1}>", "x", "", "Sword", "a b" }, { "{1}", "nothing", "x" }, { "Hi {1}", "Hola {2}", "Hi 5" }, { "Hi {name}", "Hola {other}", "Hi 5" }, { "Hi {name}", "Hola {1}", "Hi 5" }, { "Hi {1}", "Hola", "Hi 5" }, { "Hi {1}", "Hola {1", "Hi 5" }, { "Hi", "Hola {1}", "Hi" }, { "Hi", "Hola {}", "Hi" }, { "Hi", "Hola {{x}}", "Hi" }, { "Hi {{x}}", "Hola {{y}}", "Hi {x}", "Hi {{x}}" }, { "a.b{1}", "c{1}", "a.b1", "axb1" }, { "{1} {1}", "{1}!", "a a", "a b" }, { "100% {1}", "{1} al 100%", "100% x" }, { "{2} {1}", "{1} {2}", "a b" }, { "Hi {}", "Hola {}", "Hi x", "Hi {}", "Hi " },
} do
	T(`{i} "{c[1]}" as "{c[2]}"`, function()
		local ok, t = pcall(lt, { E("k", c[1], { es = c[2] }), E("", "Sword", { es = "Espada" }) }) if not ok then return (tostring(t):gsub("^[%w%.]*:%d+: ", "")) end
		local tr, r = t:GetTranslator("es"), {}
		for n = 3, #c do table.insert(r, ((c[n] .. ": " .. try(tr.Translate, tr, game, c[n])):gsub("\n", "/n"))) end
		return table.concat(r, " ; ")
	end)
end
-- Which template.
for i, c in {
	{ "Hi 5", "Hi {1}", "Hi 5", "{1}", "{1} 5" }, { "a b", "{1} b", "a {1}", "{1}" }, { "a b", "a {1}", "{1} b" }, { "a b", "{1}", "a {1}" }, { "a 5", "a {1}", "a {1:int}" }, { "a 5", "a {1:int}", "a {1}" }, { "a 5", "a {1:int}", "a {1:num}", "a {1:fixed}", "a {x}" }, { "a b c", "a {1}", "a {1} c", "{1} b {2}" }, { "a b c", "{1} {2}", "{1} {2} {3}" }, { "ab", "a{1}", "a{2}" }, { "ab", "a{x}", "a{b}" },
} do
	T(`{i} templates for "{c[1]}"`, function() local r = {} for _, back in { false, true } do local l = {} for n = 2, #c do local e = E("", c[n], { es = c[n]:gsub("{", "{{"):gsub("}", "}}") .. "" }) if back then table.insert(l, 1, e) else table.insert(l, e) end end table.insert(r, lt(l):GetTranslator("es"):Translate(game, c[1])) end return r[1], r[2] end)
end
T("a template without the locale", function() local t = lt({ E("", "Hi {1}", { fr = "F {1}" }), E("", "{1} 5", { es = "E {1}" }) }) return t:GetTranslator("es"):Translate(game, "Hi 5") end)
T("a template and a context", function() local f = Instance.new("Folder") f.Name = "Title" local t = lt({ E("", "Hi {1}", { es = "far {1}" }, "Other"), E("", "Hi {1}", { es = "near {1}" }, "Title"), E("", "{1} 5", { es = "best {1}" }, "Title") }) return t:GetTranslator("es"):Translate(f, "Hi 5"), t:GetTranslator("es"):Translate(game, "Hi 5") end)
T("a template in the nearer table", function() local top = lt({ E("", "Hi 5", { es = "top" }) }) local low = lt({ E("", "Hi {1}", { es = "low {1}" }) }, nil, top) return low:GetTranslator("es"):Translate(game, "Hi 5"), top:GetTranslator("es"):Translate(game, "Hi 5") end)
T("a template in the source language", function() local t = lt({ E("", "Hi {1:num}", {}) }) return t:GetTranslator("en-us"):Translate(game, "Hi 5"), t:GetTranslator("en-gb"):Translate(game, "Hi 5"), t:GetTranslator("es"):Translate(game, "Hi 5"), t:GetTranslator("en-us"):Translate(game, "Hi {1:num}") end)
T("a template read by its table's language", function() local t = lt({ E("", "Hola {1:num}", { ["en-us"] = "Hi {1:num}" }) }, "es-es") return t:GetTranslator("en-us"):Translate(game, "Hola 1.234,50"), t:GetTranslator("en-us"):Translate(game, "Hola 1,234.50"), t:GetTranslator("en-us"):Translate(game, "Hola 5") end)
-- Dialects.
for i, c in { { "es-ar", "es-es" }, { "es", "es-mx" }, { "es", "es-ar" }, { "en-au", "en-us" }, { "en", "en-gb", "en-us" }, { "en", "en-gb" }, { "en-au", "en-gb", "en-zz" }, { "zh-cn" }, { "zh-hans" }, { "zh" }, { "zh-hk" }, { "zh-cn", "zh-hans" }, { "zh-tw", "zh-hant" }, { "zh-hk", "zh-tw" }, { "zh-hans", "zh-tw" }, { "zh-sg", "zh-mo" }, { "zh", "zh-cn", "zh-tw" }, { "zh-hans-cn", "zh-hant-tw" }, { "pt-pt" }, { "pt-ao", "pt-pt" }, { "fr-fr" }, { "fr-be", "fr-fr" }, { "de-ch" }, { "es-es-x" }, { "id" }, { "in-id" } } do
	T(`dialects {table.concat(c, " ")}`, function()
		local r, t = {}, lt({ E("k", "K", of(c)) }, "xx")
		for _, l in { "es", "es-es", "es-mx", "es-ar", "es-zz", "es-419", "en", "en-us", "en-gb", "en-au", "en-zz", "pt", "pt-br", "pt-pt", "zh", "zh-cn", "zh-tw", "zh-hans", "zh-hant", "zh-hk", "zh-sg", "zh-mo", "zh-zz", "zh-hans-cn", "zh-hant-tw", "zh-hans-hk", "zh-hant-cn", "fr", "fr-fr", "fr-ca", "de", "de-de", "id", "id-id", "in" } do
			local a = t:GetTranslator(l):Translate(game, "K") if a ~= "K" then table.insert(r, l .. ":" .. a) end
		end
		return table.concat(r, " ")
	end)
end
for i, c in { { "zh-cn", { "zh-tw", "zh-hk", "zh", "zh-hans", "zh-hans-cn" } }, { "zh-tw", { "zh-cn", "zh-hk", "zh", "zh-hant" } }, { "zh", { "zh-cn", "zh-tw" } }, { "zh-hant", { "zh-cn", "zh-hans", "zh-tw", "zh" } } } do
	T(`the source language "{c[1]}"`, function() local t, r = lt({ E("k", "K", {}) }, c[1]), {} for _, l in c[2] do local tr = t:GetTranslator(l) table.insert(r, l .. ":" .. try(tr.FormatByKey, tr, "k")) end return table.concat(r, " ") end)
end
-- The order of entries that share a source.
local function order(t) local r = {} for _, e in t:GetEntries() do table.insert(r, `{e.Key}/{e.Source}{if e.Context ~= "" then "/" .. e.Context else ""}`) end return table.concat(r, " ") end
local MIX = { E("1", "A", {}), E("2", "B", {}), E("3", "A", {}), E("4", "C", {}), E("5", "B", {}), E("", "A", {}), E("", "A", {}, "x") }
for i, c in { { "SetEntryValue", "6", "A", "", "es", "v" }, { "SetEntryValue", "6", "B", "", "es", "v" }, { "SetEntryValue", "6", "D", "", "es", "v" }, { "SetEntryValue", "", "A", "y", "es", "v" }, { "SetEntryValue", "", "B", "", "es", "v" }, { "SetEntryValue", "3", "A", "", "es", "v" }, { "SetEntrySource", "1", "A", "", "B" }, { "SetEntrySource", "3", "A", "", "D" }, { "SetEntrySource", "4", "C", "", "A" }, { "SetEntrySource", "2", "B", "", "C" }, { "SetEntrySource", "4", "C", "", "D" }, { "SetEntrySource", "", "A", "", "D" }, { "SetEntryContext", "3", "A", "", "z" }, { "SetEntryContext", "", "A", "x", "z" }, { "SetEntryKey", "3", "A", "", "33" }, { "SetEntryKey", "3", "A", "", "" }, { "SetEntryKey", "", "A", "x", "9" }, { "RemoveEntry", "1", "A", "" }, { "SetEntryExample", "3", "A", "", "e" }, { "SetEntrySource", "4", "C", "", "C" }, { "SetEntryKey", "1", "A", "", "1" }, { "SetEntryKey", "1", "A", "", "2" } } do
	T(`{i} order after {table.concat(c, ",")}`, function() local t = lt(MIX) local a = order(t) local r = try((t :: any)[c[1]], t, table.unpack(c, 2)) return r, order(t), if i == 1 then a else "" end)
end
T("SetEntryValue with odd forms", function() local r = {} for _, v in { "{1", "a}", "{}", "{1:zzz}", "{1} {a}" } do local t = lt({ E("k", "K", {}) }) table.insert(r, try(t.SetEntryValue, t, "k", "K", "", "es", v)) table.insert(r, try(t.SetEntryValue, t, "n", v, "", "es", "x")) table.insert(r, try(t.SetEntrySource, t, "k", "K", "", v)) table.insert(r, order(t)) end return table.concat(r, " ; ") end)
for _, s in { "{}", "{1} {a}", "{a} {1}", "{2}", "{0}", "{", "{1:zzz}", "{a:}" } do T(`SetEntries, the source "{s}"`, function() local t = lt() local a = try(t.SetEntries, t, { E("k", s, { es = s }) }) local tr = t:GetTranslator("en-us") return a, try(tr.FormatByKey, tr, "k", { 1, 2 }), try(tr.FormatByKey, tr, "k", { a = 1 }) end) end
T("a context with forms", function() local t = lt() return try(t.SetEntries, t, { E("k{", "K", { es = "x" }, "a{b") }), order(t) end)
-- More regions, and more values.
-- The recorder kept summer time in July and not in March: `u` is set an hour back for it.
local off = (function() local t = 1500000000 local a, b = os.date("*t", t), os.date("!*t", t) return os.time({ year = b.year, month = b.month, day = b.day, hour = b.hour, min = b.min, sec = b.sec }) - os.time({ year = a.year, month = a.month, day = a.day, hour = a.hour, min = a.min, sec = a.sec }) end)()
for _, l in { "en-nz", "en-ie", "en-in", "en-za", "en-ph", "en-001", "es-us", "es-419", "es-cl", "es-co", "es-pe", "es-ve", "es-pr", "es-gt", "fr-be", "fr-ch", "fr-lu", "de-li", "de-lu", "it-ch", "pt-ao", "ru-ua", "ru-by", "zh-hk", "zh-sg", "zh-mo", "ar-eg", "ar-ae", "ja-xx", "ko-kp", "en-gb-x", "eng" } do
	T(`written in "{l}"`, function()
		local tr = lt({ E("f", "S", { [l] = "{m:num}, {t:shorttime}, {u:shorttime}, {t:shortdatetime}, {u:shortdate}" }) }):GetTranslator(l)
		return try(tr.FormatByKey, tr, "f", { m = -1234.5, t = 1500000000 + 15 * 3600 + off, u = 1488700800 + 300 - 7 * 3600 + off })
	end)
end
T("noon and midnight", function() local tr = lt({ E("f", "S", { ["en-us"] = "{1:shorttime} {2:shorttime} {3:shorttime}", ar = "{1:shorttime} {2:shorttime} {3:shorttime}" }) }) local r = {} for _, l in { "en-us", "ar" } do table.insert(r, tr:GetTranslator(l):FormatByKey("f", { 1500000000 - 9600 + off, 1500000000 - 9600 + 43200 + off, 1500000000 - 9600 + 43199 + off })) end return r[1], r[2] end)
local VALUES = { { 1, 2 }, { a = 1 }, { { "x" } }, Color3.new(1, 0, 0.5), CFrame.new(1, 2, 3), UDim2.new(1, 2, 3, 4), "", " 5 ", "0x10", "1e3", "2020-01-02T03:04:05Z", "2020-01-02 03:04:05", "2020-13-02T03:04:05Z", "2020-01-02T03:04:05.123Z", "2020-01-02", DateTime.fromUnixTimestamp(5), 253402300799, 253402300800, -0.4, -0.5, 0.5, 1.5, 2.5, 9223372036854775807, 18446744073709551615, -9223372036854775808, 0.1, 1e21, 1e-5, 123456.7, -1 / 0, BrickColor.Red(), Vector3.new(0.1, 0, 0), Enum.Material, NumberRange.new(1) }
for i, v in VALUES do
	T(`value {i}, {typeof(v)}`, function() local r = {} for _, f in { "", ":translate", ":datetime", ":hex", ":int" } do local tr = lt({ E("f", "S", { es = `\{1{f}}` }) }):GetTranslator("es") table.insert(r, try(tr.FormatByKey, tr, "f", { v })) end return table.concat(r, " ; ") end)
end
for _, l in { "es", "es-mx", "xx", "" } do T(`GetTranslatorForLocaleAsync "{l}"`, function() local tr = LS:GetTranslatorForLocaleAsync(l) return tr.LocaleId, tr.Name, tostring(tr.Parent) end) end
