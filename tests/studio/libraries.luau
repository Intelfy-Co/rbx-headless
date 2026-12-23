-- What a script's environment holds, and Luau's libraries and the constructors of
-- datatypes called with every kind of argument. Answers that are the same
-- are listed together: "=" and what came back, or "!" and the error, with
-- "got it" for the type of the argument given. Left out are what
-- depends on the time or on chance.
local function show(v)
	local t = typeof(v)
	if t == "number" then return if v ~= v then "nan" else string.format("%.7g", v)
	elseif t == "table" then local n = 0 for _ in v do n += 1 end return "table#" .. n
	elseif t == "Instance" then return "<" .. v.ClassName .. ">"
	elseif t == "function" or t == "buffer" or t == "thread" then return t end
	return t .. ":" .. tostring(v)
end
local ARGS = {
	{ "none" }, { "nil", nil }, { "str", "x" }, { "digit", "2" }, { "num", 1.5 }, { "neg", -1 }, { "tbl", {} }, { "bool", true }, { "fn", print }, { "inst", workspace },
	{ "v3", Vector3.new(1, 2, 3) }, { "v2", Vector2.new(3, 4) }, { "cf", CFrame.new(1, 2, 3) }, { "enum", Enum.Material.Wood }, { "inf", math.huge }, { "nan", 0 / 0 },
	{ "num,str", 5, "x" }, { "num,num,str", 5, 2, "x" }, { "digit,num,num", "7", 2, 1 }, { "num*4", 1, 2, 3, 4 }, { "v3,v3", Vector3.one, Vector3.yAxis }, { "v3,str", Vector3.one, "x" },
	{ "v3,v3,str", Vector3.one, Vector3.zero, "x" }, { "num,nil,num", 1, nil, 2 }, { "num,tbl", 5, {} }, { "str,tbl", "x", {} }, { "tbl,str", {}, "x" }, { "enum,num", Enum.Material.Wood, 5 }, { "v2,num", Vector2.one, 0.5 }, { "cf,num", CFrame.identity, 0.05 },
}
local COUNT = { none = 1, ["nil"] = 2, ["num,str"] = 3, ["num,num,str"] = 4, ["digit,num,num"] = 4, ["num*4"] = 5, ["v3,v3"] = 3, ["v3,str"] = 3, ["v3,v3,str"] = 4, ["num,nil,num"] = 4, ["num,tbl"] = 3, ["str,tbl"] = 3, ["tbl,str"] = 3, ["enum,num"] = 3, ["v2,num"] = 3, ["cf,num"] = 3 }
local function sweep(title, ask)
	local kinds, order = {}, {}
	for _, args in ARGS do
		local r = table.pack(pcall(ask, table.unpack(args, 2, COUNT[args[1]] or 2)))
		local s = {}
		for i = 2, r.n do s[i - 1] = show(r[i]) end
		local answer = if r[1] then "=" .. table.concat(s, ",") else "!" .. string.gsub(tostring(r[2]), "^[%w%.]*:%d+: ", "")
		answer = string.gsub(string.gsub(answer, "[^\32-\126]", "?"), " ; ", " ;")
		local at, given = string.match(answer, "argument #(%d+) .*got (%w+)%)$")
		if at and tonumber(at) < (COUNT[args[1]] or 2) and typeof(args[tonumber(at) + 1]) == given then answer = string.gsub(answer, "%w+%)$", "it)") end
		if not kinds[answer] then kinds[answer] = {} table.insert(order, answer) end
		table.insert(kinds[answer], args[1])
	end
	for i, answer in order do order[i] = (if #order == 1 then "all" else table.concat(kinds[answer], " ")) .. " " .. answer end
	table.insert(out, title .. " = " .. table.concat(order, " ; "))
end
local function sorted(t) local list = {} for k in t do table.insert(list, k) end table.sort(list) return list end
local SKIP = {}
for name in string.gmatch("coroutine.yield coroutine.running coroutine.wrap coroutine.create os.clock os.time os.date math.random math.randomseed string.rep buffer.create table.create task.wait task.spawn task.defer task.delay task.cancel task.synchronize task.desynchronize debug.traceback debug.info debug.dumpcodesize BrickColor.random BrickColor.Random DateTime.now DateTime.fromLocalTime Random.new SecurityCapabilities.fromCurrent User.fromId", "%S+") do SKIP[name] = true end

-- What a script's environment holds.
local env = getfenv()
for _, name in string.split("version Version stats Stats printidentity ypcall PluginManager DebuggerManager settings UserSettings Wait Delay Spawn ElapsedTime elapsedTime wait delay spawn tick time gcinfo collectgarbage newproxy loadstring plugin dofile load loadfile Settings Tick AdReward CellId Secret", " ") do P("global " .. name, typeof(env[name])) end
P("_VERSION", _VERSION) P("version", string.match(version(), "^0%.%d+%.%d+%.%d+$") ~= nil, Version() == version()) P("stats", stats() == game:GetService("Stats"), Stats() == stats())
for _, name in { "ypcall", "collectgarbage", "PluginManager", "DebuggerManager", "settings" } do
	sweep(name, function(...) local r = env[name](...) return typeof(r) end)
end
local LIBRARIES = string.split("bit32 buffer coroutine debug math os string table task utf8 vector", " ")
local DATATYPES = string.split("Axes BrickColor CFrame CatalogSearchParams CellId Color3 ColorSequence ColorSequenceKeypoint Content DateTime DockWidgetPluginGuiInfo Faces FloatCurveKey Font Instance NumberRange NumberSequence NumberSequenceKeypoint OverlapParams Path2DControlPoint PathWaypoint PhysicalProperties Random Ray RaycastParams Rect Region3 Region3int16 RotationCurveKey SecurityCapabilities SharedTable TweenInfo UDim UDim2 User ValueCurveKey Vector2 Vector2int16 Vector3 Vector3int16", " ")
for _, list in { LIBRARIES, DATATYPES } do
	for _, name in list do
		local library = env[name]
		P(name .. " members", table.concat(sorted(library), " "))
		P(name .. " frozen", table.isfrozen(library), getmetatable(library))
		for _, f in sorted(library) do
			if type(library[f]) == "function" and not SKIP[name .. "." .. f] then sweep(name .. "." .. f, library[f]) end
		end
	end
end
