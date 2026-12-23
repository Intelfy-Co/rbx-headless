local R = game:GetService("ReflectionService")
-- Every method a script can call on a fresh instance or a service without side effects,
-- with each of twelve kinds of arguments. Answers that are the same are listed together:
-- "=" and what it returned, or "!" and its error. Left out are methods whose answers
-- depend on the session or the time.
local SKIP = { WaitForChild = true, Destroy = true, Remove = true, clone = true, GetDebugId = true, ClearAllChildren = true, Wait = true, wait = true }
local STATE = {}
for name in ("Workspace:GetServerTimeNow CollectionService:GetAllTags CollectionService:GetTags GuiService:GetEmotesMenuOpen HttpService:GenerateGUID InsertService:GetFreeDecals InsertService:GetFreeModels InsertService:loadAsset KeyframeSequenceProvider:RegisterKeyframeSequence Lighting:GetMinutesAfterMidnight Lighting:GetMoonDirection Lighting:GetSunDirection LocalizationService:GetTableEntries LogService:GetLogHistory MemoryStoreService:GetHashMap MemoryStoreService:GetQueue MemoryStoreService:GetSortedMap Players:players SoundService:GetMixerTime StarterGui:GetCore StarterGui:GetCoreGuiEnabled TestService:ListTests TestService:RegisterSuite TestService:ResetTestRegistry Workspace:GetRealPhysicsFPS"):gmatch("%S+") do
	STATE[name] = true
end
local SAFE = { "TweenService", "CollectionService", "Debris", "PhysicsService", "PathfindingService", "Lighting", "SoundService", "Workspace", "Players", "Teams", "TextService", "ContextActionService", "LocalizationService", "StarterGui", "GuiService", "ProximityPromptService", "MaterialService", "InsertService", "ReplicatedStorage", "Chat", "KeyframeSequenceProvider", "VRService", "HttpService", "StarterPlayer", "LogService", "TextChatService" }
local BAD = { "Async", "Prompt", "Teleport", "Publish", "Save", "Load", "Http", "Report", "Kick", "Ban", "Record", "Capture", "Purchase", "Request", "Post", "Get.*FromUser", "Url", "Fetch", "Preload", "Break", "Play", "Chat" }
local function bad(name) for _, b in BAD do if name:find(b) then return true end end return SKIP[name] end
local function show(v)
	local t = typeof(v)
	if t == "Instance" then return "<" .. v.ClassName .. ">"
	elseif t == "table" then local n = 0 for _ in v do n += 1 end return "table#" .. n
	elseif t == "number" then return string.format("%.5g", v)
	elseif t == "string" then return '"' .. v:sub(1, 40):gsub("%s+", " ") .. '"' end
	return t .. ":" .. tostring(v):sub(1, 60):gsub("%s+", " ")
end
local ARGS = { none = {}, ["nil"] = { nil, n = 1 }, num = { 5 }, str = { "x" }, tbl = { {} }, inst = { "INST" }, v3 = { Vector3.one }, bool = { true }, numnum = { 5, 5 }, strstr = { "x", "x" }, strnum = { "x", 5 }, instnum = { "INST", 5 } }
local ORDER = { "none", "nil", "num", "str", "tbl", "inst", "v3", "bool", "numnum", "strstr", "strnum", "instnum" }
local function call(make, name, args)
	local ok, o = pcall(make)
	if not ok or not o then return "NOOBJ" end
	local a, n = table.clone(args), args.n or #args
	for i = 1, n do if a[i] == "INST" then a[i] = Instance.new("Folder") end end
	local r, done
	local t = task.spawn(function() r = table.pack(pcall(function() return (o :: any)[name](o, table.unpack(a, 1, n)) end)) done = true end)
	if not done then pcall(task.cancel, t) return "YIELDS" end
	if r[1] then local s = {} for i = 2, r.n do s[i - 1] = show(r[i]) end return "=" .. table.concat(s, ",") end
	return "!" .. tostring(r[2]):gsub("^[%w%.]*:%d+: ", ""):gsub("%s+", " "):sub(1, 170)
end
local function answers(title, make, name)
	if STATE[title] then return end
	local kinds, order = {}, {}
	for _, k in ORDER do
		local answer = call(make, name, ARGS[k])
		if not kinds[answer] then kinds[answer] = {} table.insert(order, answer) end
		table.insert(kinds[answer], k)
	end
	for i, answer in order do
		order[i] = (if #order == 1 then "all" else table.concat(kinds[answer], ",")) .. " " .. answer
	end
	table.insert(out, title .. " = " .. table.concat(order, " ; "))
end
local function sweep(class, make, own)
	local ok, list = pcall(function() return R:GetMethodsOfClass(class, { ExcludeInherited = own }) end)
	if not ok then table.insert(out, class .. " = " .. tostring(list)) return end
	local names = {} for _, m in list do table.insert(names, m.Name) end table.sort(names)
	for _, name in names do
		if not bad(name) then
			answers(class .. ":" .. name, make, name)
		end
	end
end
sweep("Folder", function() return Instance.new("Folder") end, false)
local classes = {} for _, c in R:GetClasses({}) do table.insert(classes, c.Name) end table.sort(classes)
local owners = {}
for i, class in classes do
	if class ~= "Folder" and pcall(Instance.new, class) then
		-- A class, and the abstract ones above it once.
		local at = class
		local ok, all = pcall(function() return R:GetMethodsOfClass(class) end)
		if ok then
			local names = {}
			for _, m in all do local owner = tostring(m.Owner) if owner ~= "Instance" and owner ~= "Object" and not owners[owner .. m.Name] and not bad(m.Name) then owners[owner .. m.Name] = true table.insert(names, m.Name) end end
			table.sort(names)
			for _, name in names do
				answers(class .. ":" .. name, function() return Instance.new(class) end, name)
			end
		end
	end
	if i % 10 == 0 then task.wait() end
end
for _, class in SAFE do sweep(class, function() return game:GetService(class) end, true) task.wait() end
