-- Which dialect a Translator takes, how each language writes numbers and dates, and the order of entries.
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
-- Several dialects.
for i, c in {
	{ "es-mx", "es-ar", "es-419" }, { "es-mx", "es-es" }, { "es-es", "es-mx", "es" }, { "es-ar", "es-cl", "es-us" }, { "pt-br", "pt-pt" }, { "zh-cn", "zh-tw" }, { "zh-hans", "zh-hant" }, { "zh-tw" }, { "zh-hant" }, { "fr-ca", "fr-fr" }, { "en-gb", "en-au" }, { "en-gb" }, { "en" }, { "eng" }, { "e" }, { "es-419" }, { "sr-latn", "sr-cyrl" }, { "de-at", "de-ch", "de-de" },
} do
	T(`dialects {table.concat(c, " ")}`, function()
		local r = {}
		for _, s in { "en-us", "es-es" } do
			local t = lt({ E("k", "K", of(c)) }, s)
			for _, l in { "es", "es-es", "es-mx", "es-ar", "es-zz", "pt", "pt-br", "pt-pt", "zh", "zh-cn", "zh-tw", "zh-hans", "zh-hant", "zh-hk", "zh-hans-cn", "fr", "fr-ca", "en", "en-us", "en-gb", "eng", "sr", "de", "de-de" } do
				local tr = t:GetTranslator(l) local a, b = tr:Translate(game, "K"), try(tr.FormatByKey, tr, "k")
				if a ~= "K" or b:sub(1, 1) ~= "!" then table.insert(r, `{l}:{a}{if a == b then "" elseif b:sub(1, 1) == "!" then "!" else "/" .. b}`) end
			end
			table.insert(r, "|")
		end
		return table.concat(r, " ")
	end)
end
for i, s in { "es", "es-mx", "en", "en-gb", "", "xx", "ES-MX", "es_mx" } do
	T(`source locale "{s}"`, function()
		local t = lt({ E("k", "K", { fr = "F" }) }) t.SourceLocaleId = s local r = { t.SourceLocaleId }
		for _, l in { "es", "es-es", "es-mx", "en", "en-us", "fr", "", "xx", "xx-yy" } do local tr = t:GetTranslator(l) table.insert(r, l .. ":" .. try(tr.FormatByKey, tr, "k")) end
		return table.concat(r, " ")
	end)
end
for _, l in { "e", "es-", "-es", "es-es-es", "ES-Es", "es es", "español", "123", "es--mx", "es-MX_x" } do T(`a locale "{l}"`, function() local t = lt({ E("k", "K", { es = "1" }) }) t:SetEntryValue("k", "K", "", l, "set") local n = {} for k in t:GetEntries()[1].Values do table.insert(n, k) end table.sort(n) local tr = t:GetTranslator(l) return tr.LocaleId, tr:Translate(game, "K"), table.concat(n, " ") end) end
-- Which entry is taken.
T("the nearer context lacks the locale", function() local f = Instance.new("Folder") f.Name = "Title" local t = lt({ E("", "S", { fr = "near" }, "Title"), E("", "S", { es = "far" }, "Other") }) return t:GetTranslator("es"):Translate(f, "S") end)
T("the nearer context has a dialect", function() local f = Instance.new("Folder") f.Name = "Title" local t = lt({ E("", "S", { ["es-mx"] = "near" }, "Title"), E("", "S", { es = "far" }, "Other") }) return t:GetTranslator("es"):Translate(f, "S") end)
T("a dialect in the nearer table", function() local top = lt({ E("k", "K", { es = "top" }) }) local low = lt({ E("k", "K", { ["es-mx"] = "low" }) }, nil, top) local tr = low:GetTranslator("es") return tr:Translate(game, "K"), tr:FormatByKey("k") end)
T("a nearer context in a farther table", function() local f = Instance.new("Folder") f.Name = "Title" local top = lt({ E("", "S", { es = "top" }, "Title") }) local low = lt({ E("", "S", { es = "low" }, "x") }, nil, top) return low:GetTranslator("es"):Translate(f, "S") end)
for i, c in { { "a", "b" }, { "b", "a" }, { "", "a" }, { "a", "" }, { "Z", "a" }, { "ab", "b" } } do T(`one source under the keys "{c[1]}" and "{c[2]}"`, function() local t = lt({ E(c[1], "S", { es = "1" }), E(c[2], "S", { es = "2" }) }) return t:GetTranslator("es"):Translate(game, "S") end) end
T("one source under many keys", function() local l = {} for i = 1, 9 do l[i] = E("k" .. (i * 7) % 10, "S", { es = "k" .. (i * 7) % 10 }) end return lt(l):GetTranslator("es"):Translate(game, "S") end)
T("the source language in two tables", function() local top = lt({ E("k", "K", { ["en-us"] = "top" }) }) local low = lt({ E("k", "K", {}) }, nil, top) local tr = low:GetTranslator("en-us") return tr:Translate(game, "K"), tr:FormatByKey("k") end)
T("a source of a key in two tables", function() local top = lt({ E("k", "Top", { es = "top" }) }) local low = lt({ E("k", "Low", {}) }, nil, top) local a, b = low:GetTranslator("en-us"), low:GetTranslator("es") return try(a.FormatByKey, a, "k"), try(b.FormatByKey, b, "k") end)
for _, n in { "Menu", "Workspace", "Game", "game", "e", "x" } do T(`the game's name against "{n}"`, function() local t = lt({ E("", "S", { es = "name" }, n), E("", "S", { es = "zz" }, "zz") }) return t:GetTranslator("es"):Translate(game, "S"), t:GetTranslator("es"):Translate(workspace, "S") end) end
T("a Translate's braces", function() local tr = lt({ E("k", "Hi {1}", { es = "Hola {1}" }) }):GetTranslator("es") return tr:Translate(game, "Hi {1}"), tr:Translate(game, "Hi 5"), try(tr.FormatByKey, tr, "k", { 5 }) end)
-- The order of entries.
local function order(t) local r = {} for _, e in t:GetEntries() do table.insert(r, if e.Key ~= "" then e.Key else e.Source) end return table.concat(r, " ") end
for i, s in { "d a c b f e h g", "S9 S1 S5 S3", "z S1 y S2 x S3", "k1 k2 k3 k4 k5 k6 k7 k8 k9 k10 k11 k12 k13 k14 k15 k16 k17 k18" } do
	T(`the order of {s}`, function()
		local l = {} for n in s:gmatch("%S+") do table.insert(l, if n:sub(1, 1) == "S" then E("", n, { es = n }) else E(n, "T" .. n, { es = n })) end
		local t = lt(l) local r = { order(t) }
		for _, n in { "m", "aa", "zz", "0" } do t:SetEntryValue(n, "T" .. n, "", "es", n) table.insert(r, order(t)) end
		for _, n in { "Sm", "Sa" } do t:SetEntryValue("", n, "", "es", n) table.insert(r, order(t)) end
		return table.concat(r, " ; ")
	end)
end
T("the order of added ones", function() local t = lt() local r = {} for _, n in { "d", "a", "c", "b", "f", "e" } do t:SetEntryValue(n, "T" .. n, "", "es", n) table.insert(r, order(t)) end return table.concat(r, " ; ") end)
T("the order of changed ones", function()
	local l = {} for _, n in { "d", "a", "c", "b", "f", "e" } do table.insert(l, E(n, "T" .. n, { es = n })) end local t = lt(l) local r = {}
	t:SetEntryKey("c", "Tc", "", "cc") table.insert(r, order(t)) t:SetEntrySource("b", "Tb", "", "Zb") table.insert(r, order(t)) t:SetEntryContext("a", "Ta", "", "Zb") table.insert(r, order(t)) t:RemoveEntry("d", "Td", "") table.insert(r, order(t)) t:SetEntryExample("f", "Tf", "", "x") table.insert(r, order(t)) t:SetEntryValue("e", "Te", "", "fr", "x") table.insert(r, order(t))
	return table.concat(r, " ; ")
end)
-- Numbers and dates; the time of day is told in the machine's own time zone, so ask for one that reads as UTC's.
-- The recorder kept summer time in July and not in March: `u` is set an hour back for it.
local off = (function() local t = 1500000000 local a, b = os.date("*t", t), os.date("!*t", t) return os.time({ year = b.year, month = b.month, day = b.day, hour = b.hour, min = b.min, sec = b.sec }) - os.time({ year = a.year, month = a.month, day = a.day, hour = a.hour, min = a.min, sec = a.sec }) end)()
for _, l in { "en-us", "en", "en-gb", "en-au", "en-ca", "en-zz", "es-es", "es", "es-mx", "es-ar", "fr-fr", "fr", "fr-ca", "de-de", "de", "de-ch", "de-at", "pt-br", "pt", "pt-pt", "ru-ru", "ru", "ja-jp", "ja", "zh-cn", "zh-tw", "zh", "zh-hans", "zh-hant", "ko-kr", "ko", "it-it", "it", "tr-tr", "tr", "pl-pl", "pl", "xx", "ar-001", "ar", "ar-sa", "th-th", "th", "vi-vn", "vi", "id-id", "id", "hi-in", "hi", "nl-nl", "nl", "sv-se", "sv", "da-dk", "nb-no", "no", "fi-fi", "cs-cz", "hu-hu", "ro-ro", "uk-ua", "el-gr", "he-il", "bn-bd", "ms-my", "fil-ph", "km-kh", "my-mm", "si-lk", "ka-ge", "kk-kz", "bg-bg", "hr-hr", "sk-sk", "sl-sl", "sr-rs", "lt-lt", "lv-lv", "et-ee", "sq-al", "bs-ba", "" } do
	T(`written in "{l}"`, function()
		local tr = lt({ E("f", "{n:num} {m:num} {n:fixed} {n} {n:int}, {t:shorttime}, {u:shorttime}, {t:shortdatetime}, {t:shortdate}, {u:shortdate}", { [l] = "{n:num} {m:num} {n:fixed} {n} {n:int}, {t:shorttime}, {u:shorttime}, {t:shortdatetime}, {t:shortdate}, {u:shortdate}" }) }):GetTranslator(l)
		return try(tr.FormatByKey, tr, "f", { n = 1234567.891, m = -1234.5, t = 1500000000 + 15 * 3600 + off, u = 1488700800 + 300 - 7 * 3600 + off })
	end)
end
-- Each format with each kind of value.
local VALUES = { { "number", 12.5 }, { "digits", "12.5" }, { "word", "x" }, { "true", true }, { "false", false }, { "table", {} }, { "Vector3", Vector3.new(1, 2, 3) }, { "Instance", workspace }, { "Enum", Enum.Material.Wood }, { "function", print }, { "long", 123456789.123456 }, { "tiny", 1e-7 }, { "big", 1e19 }, { "nearly", 9.2e18 }, { "negative big", -9.3e18 }, { "nan", 0 / 0 }, { "inf", 1 / 0 } }
for _, f in { "", ":int", ":fixed", ":num", ":hex", ":HEX", ":datetime", ":iso8601", ":translate" } do
	T(`values as "{f}"`, function()
		local r = {} for _, v in VALUES do local tr = lt({ E("f", `\{1{f}}`, { es = `\{1{f}}` }) }):GetTranslator("en-us") table.insert(r, v[1] .. ": " .. try(tr.FormatByKey, tr, "f", { v[2] })) end
		return table.concat(r, " ; ")
	end)
end
T("dates out of range", function() local r = {} for _, f in { "datetime", "iso8601", "shortdate" } do for _, n in { 1e12, 1e15, -1e12, 1.9, -1.9, 0 / 0, 1 / 0 } do local tr = lt({ E("f", `\{1:{f}}`, {}) }):GetTranslator("en-us") if f ~= "shortdate" or math.abs(n) > 2 then table.insert(r, try(tr.FormatByKey, tr, "f", { n })) end end end return table.concat(r, " ; ") end)
-- How forms are read.
for _, form in { "{{", "}}", "{{}}", "{{{1}}}", "a}b", "a{b", "{{1}", "{1}}", "{1", "{1:", "{1:int", "{:int}", "{:}", "{1:int:int}", "{ 1 }", "{1 }", "{1: int}", "{01}", "{1a}", "{a1}", "{_}", "{-1}", "{1.5}", "{é}", "{10}", "{}{}", "{1}{}", "x{1:fixed}y{2:int}z", "%d {1} %s", "\n{1}\t", "{{{1:int}", "}{1}", "{99999999999}" } do
	T(`read "{(form:gsub("\n", "/n"):gsub("\t", "/t"))}"`, function()
		local tr = lt({ E("f", form, {}) }):GetTranslator("en-us")
		return (try(tr.FormatByKey, tr, "f", { 7, 8 }):gsub("\t", "/t")), (try(tr.FormatByKey, tr, "f", { a1 = 3, _ = 4, ["1a"] = 5 }):gsub("\t", "/t"))
	end)
end
for i, a in { { nil, 2 }, { [2] = 2 }, { [1] = 1, [3] = 3 }, { [1.5] = 1 }, { a = 1, [1] = 2 }, { [workspace] = 1 }, { [true] = 1 } } do
	T(`arguments {i}`, function() local r = {} for _, f in { "{1}", "{2}", "{3}", "{a}" } do local tr = lt({ E("f", f, {}) }):GetTranslator("en-us") table.insert(r, try(tr.FormatByKey, tr, "f", a)) end return table.concat(r, " ; ") end)
end
T("translate in a form", function() local t = lt({ E("f", "S", { es = "{1:translate}, {2:translate}" }), E("hi", "Hello", { es = "Hola" }), E("n", "5", { es = "cinco" }) }) local tr = t:GetTranslator("es") return try(tr.FormatByKey, tr, "f", { "Hello", 5 }), try(tr.FormatByKey, tr, "f", { "hi", "None" }) end)
-- The service's translators.
T("contents", function() local t = lt({ E("k", "K", { es = "1", ["es-mx"] = "2" }, "c", "e"), E("", "S", {}) }) return t:GetContents() end)
