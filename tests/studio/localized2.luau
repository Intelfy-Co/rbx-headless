-- More of what a localized interface shows, and rarer translations.
local LS, me = game:GetService("LocalizationService"), game:GetService("Players").LocalPlayer
local pg = me:WaitForChild("PlayerGui")
local function E(source, english, context, key) return { Key = key or "", Source = source, Values = { ["en-us"] = english }, Context = context or "" } end
local function lt(list, parent, source) local t = Instance.new("LocalizationTable") t.SourceLocaleId = source or "es-es" t:SetEntries(list) t.Parent = parent return t end
local function gui(props) local g = Instance.new("ScreenGui") g.ResetOnSpawn = false for k, v in props or {} do g[k] = v end return g end
local function label(parent, text, props, class) local l = Instance.new(class or "TextLabel") l.Size = UDim2.fromOffset(300, 50) l.Text = text for k, v in props or {} do (l :: any)[k] = v end l.Parent = parent return l end
local service = lt({ E("Hola", "service"), E("Adiós", "bye service"), E("Uno", "one", "Mine") }, LS)
task.wait(2)
local function C(name, fn) T(name, function() local g = gui() local r = fn(g) g:Destroy() return r end) end
C("the service's table alone", function(g) g.Parent = pg local a = label(g, "Hola") task.wait(0.2) return a.LocalizedText end)
C("the service's table under a named one", function(g) g.RootLocalizationTable = lt({ E("Hola", "named") }, g) g.Parent = pg local a, b = label(g, "Hola"), label(g, "Adiós") task.wait(0.2) return a.LocalizedText .. " " .. b.LocalizedText end)
C("a named table in the service", function(g) g.RootLocalizationTable = service g.Parent = pg local a = label(g, "Hola") task.wait(0.2) return a.LocalizedText end)
C("the service's table changes", function(g) g.Parent = pg local a = label(g, "Hola") task.wait(0.2) local r = a.LocalizedText service:SetEntryValue("", "Hola", "", "en-us", "new") task.wait(2) r ..= " " .. a.LocalizedText local b = label(g, "Hola") task.wait(0.2) r ..= " " .. b.LocalizedText a.Text = "x" a.Text = "Hola" task.wait(0.2) return r .. " " .. a.LocalizedText end)
C("moved to another gui", function(g) g.Parent = pg local a = label(g, "Uno") task.wait(0.2) local r = a.LocalizedText a.Name = "Mine" task.wait(0.2) r ..= " " .. a.LocalizedText local f = Instance.new("Frame") f.Parent = g a.Parent = f task.wait(0.2) return r .. " " .. a.LocalizedText end)
C("rich text without a translation", function(g) g.Parent = pg local r = {} for _, s in { "<b>Nada</b>", "a &lt; b", "<b>Hola", "<b>Hola</b> x" } do for _, rich in { true, false } do local l = label(g, s, { RichText = rich }) task.wait(0.1) table.insert(r, l.LocalizedText .. "~" .. l.ContentText) end end return table.concat(r, " ; ") end)
C("rich translations", function(g) g.RootLocalizationTable = lt({ E("Hola", "<i>Hi</i>"), E("<b>x</b>", "y"), E("a < b", "less"), E("a &lt; b", "escaped") }, g) g.Parent = pg local r = {} for _, s in { "Hola", "<b>Hola</b>", "<b>x</b>", "a &lt; b", "a < b" } do for _, rich in { true, false } do local l = label(g, s, { RichText = rich, TextSize = 40 }) task.wait(0.1) table.insert(r, l.LocalizedText .. "~" .. math.round(l.TextBounds.X)) end end return table.concat(r, " ; ") end)
service:Destroy()
local function try(f, ...) local r = table.pack(pcall(f, ...)) return if r[1] then tostring(r[2]) else "!" .. (tostring(r[2]):gsub("^[%w%.]*:%d+: ", ""):gsub("\n", "/")) end
local function S(source, spanish, french) return { Key = "", Source = source, Values = { es = spanish, fr = french }, Context = "" } end
local function tr(list, parent) return lt(list, parent, "en-us"):GetTranslator("es") end
T("a whole source without the locale", function() return tr({ S("Hi 5", nil, "F"), S("Hi {1}", "Hola {1}") }):Translate(game, "Hi 5"), tr({ S("Hi 5", "Hola {1}"), S("Hi {1}", "Hola {1}") }):Translate(game, "Hi 5") end)
T("a whole source without the locale, above another", function() local top = lt({ S("Hi {1}", "Hola {1}") }, nil, "en-us") return tr({ S("Hi 5", nil, "F") }, top):Translate(game, "Hi 5"), tr({ S("Hi 5", "x {1}") }, top):Translate(game, "Hi 5"), tr({ S("Hi {1}", nil, "F") }, top):Translate(game, "Hi 5") end)
for _, n in { 2147483647, 2147483648, 4294967295, 4294967296, 32503680000, 32535215999, 32535244799, 32535244800, 32536799999, 67767976233, 100000000000, 250000000000, 253402214400, 253402214399, 253370764800, 253402300798 } do T(`the time {n}`, function() local t = lt({ { Key = "f", Source = "{1:iso8601}", Values = {} } }, nil, "en-us"):GetTranslator("en-us") return try(t.FormatByKey, t, "f", { n }) end) end
for i, c in {
	{ "{1:fixed}!", "007.5!", "0.5!", "-0.5!", "-0!", "1,000.5!", "12.!" }, { "{1:num}!", "-5!", "0,123!", "00!", "012!", "0!", "123,456!", "1234!", ",123!", "1.5.5!" }, { "{1:int}!", "0!", "-0!", "-!", "00!", "99999999999999999999!" }, { "{1:hex}!", "0x1!", "-1!", "00ff!", "!" },
	{ "{1:shorttime}!", "5:40 PM!", "17:40!", "05:40 PM!", "12:00 AM!", "13:00 PM!", "5:40 pm!" }, { "{1:shortdatetime}!", "7/14/2017 5:40 PM!", "07/14/2017 5:40 PM!" }, { "{1:shortdate}!", "13/1/2017!", "2/29/2017!", "2/30/2017!", "07/04/2017!", "7/4/17!" }, { "{1:datetime}!", "2017-13-14 02:40:00!", "2017-07-14 2:40:00!" },
	{ "a{1:int}b{2}", "a1b2", "a1bb2", "axb1b2" }, { "{1}-{2:int}", "a-b-5", "a-5-6", "a-5x" }, { "{1:int} {2:num}", "5 1,234.5", "5 5 5" }, { "{1}{2:int}!", "a5!" }, { "{1:int}{2}!", "5a!" }, { "a{1}", "a", "aa", "ab" }, { "{1}a{2}a", "aa", "aaa", "xaya" }, { "{1:translate} and {2:translate}", "Sword and Sword" },
} do T(`{i} the template "{c[1]}"`, function() local r, t = {}, tr({ S(c[1], "<" .. c[1] .. ">"), S("Sword", "Espada") }) for k = 2, #c do table.insert(r, c[k] .. ": " .. try(t.Translate, t, game, c[k])) end return table.concat(r, " ; ") end) end
