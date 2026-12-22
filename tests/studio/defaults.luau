-- Random in odd uses, and the defaults of every class a script can make.
local function f(v) return string.format("%.17g", v) end
for _, seed in { 0, 1, 5, -3, 2.7, 1e10 } do
	P("rnd new " .. seed, (function() local r = Random.new(seed) return `{r:NextInteger(1, 100)} ; {f(r:NextNumber())} ; {r:NextInteger(-5, 5)} ; {f(r:NextNumber(2, 4))} ; {r:NextUnitVector()} ; {r:NextInteger(0, 1e9)}` end)())
	for name, a in { rev = { 10, 1 }, rev2 = { 100, -100 }, same = { 7, 7 }, wide = { -2 ^ 40, 2 ^ 40 }, wide32 = { 0, 2 ^ 32 }, wide31 = { 0, 2 ^ 32 - 1 }, frac = { 1.5, 3.7 }, frac2 = { -1.5, 1.5 }, huge = { -2 ^ 53, 2 ^ 53 }, big = { 0, 1e18 }, inf = { 0, math.huge }, nan = { 0 / 0, 5 } } do
		T(`rnd int {name} {seed}`, function() local r = Random.new(seed) local s = {} for i = 1, 6 do s[i] = f(r:NextInteger(a[1], a[2])) end return table.concat(s, " ; "), f(r:NextNumber()) end)
		T(`rnd num {name} {seed}`, function() local r = Random.new(seed) local s = {} for i = 1, 3 do s[i] = f(r:NextNumber(a[1], a[2])) end return table.concat(s, " ; "), f(r:NextNumber()) end)
	end
	T(`rnd unit {seed}`, function() local r = Random.new(seed) local s = {} for i = 1, 5 do s[i] = tostring(r:NextUnitVector()) end return table.concat(s, " ; "), f(r:NextNumber()) end)
	T(`rnd shuffle {seed}`, function() local r = Random.new(seed) local t = {} for i = 1, 12 do t[i] = i end local x = r:Shuffle(t) return table.concat(t, ","), tostring(x), f(r:NextNumber()) end)
	T(`rnd one arg {seed}`, function() local r = Random.new(seed) return f(r:NextNumber(3)) end)
	T(`rnd clone {seed}`, function() local r = Random.new(seed) r:NextNumber() local c = r:Clone() return f(r:NextNumber()), f(c:NextNumber()), tostring(r == c), tostring(r) end)
	T(`rnd math {seed}`, function() math.randomseed(seed) local s = {} for i = 1, 4 do s[i] = tostring(math.random(1, 1000)) end return table.concat(s, " ; "), f(math.random()), math.random(9) end)
end
T("rnd shuffle hole", function() local t = { 1, nil, 3 } Random.new(1):Shuffle(t) return #t end)
T("rnd shuffle hole2", function() local t = { 1, 2, 3, nil, 5 } Random.new(1):Shuffle(t) return #t end)
T("rnd shuffle empty", function() Random.new(1):Shuffle({}) return "ok" end)
T("rnd shuffle frozen", function() Random.new(1):Shuffle(table.freeze({ 1, 2, 3 })) return "ok" end)
for _, s in { 0 / 0, math.huge, -math.huge, 1e300, "7", " 8 ", "0x10" } do T("rnd odd seed " .. tostring(s), function() return f(Random.new(s :: any):NextNumber()) end) end
T("rnd eq", function() return tostring(Random.new(1) == Random.new(1)), typeof(Random.new()), type(Random.new()) end)
T("rnd prefix", function() local _, e = pcall(function() return (Random.new(1) :: any):NextInteger("x", 2) end) return e:gsub("^[%w%.]*:%d+:", "POS") end)
T("v3 prefix", function() local _, e = pcall(function() return Vector3.one:Dot(5 :: any) end) local _, g = pcall(function() return Vector2.one:Dot(true :: any) end) local _, h = pcall(function() return (Vector3.one :: any).Foo end) local _, i = pcall(function() return (Vector3.one :: any) + 1 end) local _, j = pcall(function() return (Vector2.one :: any) + 1 end) local _, k = pcall(function() (Vector2.one :: any).X = 1 end) return (e:gsub("^[%w%.]*:%d+:", "POS")), (g:gsub("^[%w%.]*:%d+:", "POS")), (h:gsub("^[%w%.]*:%d+:", "POS")), (i:gsub("^[%w%.]*:%d+:", "POS")), (j:gsub("^[%w%.]*:%d+:", "POS")), (k:gsub("^[%w%.]*:%d+:", "POS")) end)
-- The defaults of every class a script can make, as properties read.
local R = game:GetService("ReflectionService")
local names = {}
for _, c in R:GetClasses({}) do table.insert(names, c.Name) end
table.sort(names)
local function show(v)
	local t = typeof(v)
	if t == "number" then return string.format("%.7g", v)
	elseif t == "Instance" then return "<" .. v.ClassName .. ">"
	elseif t == "table" then return `table {#v}`
	elseif t == "string" then return `"{v:sub(1, 60):gsub("%s+", " ")}"`
	end
	return `{t}:{tostring(v):sub(1, 150):gsub("%s+", " ")}`
end
P("classes", #names)
for i, name in names do
	local ok, o = pcall(Instance.new, name)
	if not ok then P("cls " .. name, "!" .. tostring(o):gsub("^[%w%.]*:%d+: ", "")) continue end
	local s = {}
	local ok2, props = pcall(function() return R:GetPropertiesOfClass(name) end)
	if ok2 then
		for _, p in props do
			local ok3, v = pcall(function() return (o :: any)[p.Name] end)
			table.insert(s, p.Name .. "=" .. (if ok3 then show(v) else "!" .. tostring(v):gsub("^[%w%.]*:%d+: ", ""):gsub("%s+", " ")))
		end
	end
	table.sort(s)
	P("cls " .. name, table.concat(s, " ; "))
	pcall(function() o:Destroy() end)
	if i % 20 == 0 then task.wait() end
end
