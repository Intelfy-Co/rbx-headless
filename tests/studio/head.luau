local out = {}
local function fmt(v)
	if type(v) == "number" then
		return string.format("%.4g", v)
	elseif type(v) == "table" then
		return game:GetService("HttpService"):JSONEncode(v)
	end
	return tostring(v)
end
local function P(name, ...)
	local a = table.pack(...)
	local s = {}
	for i = 1, a.n do s[i] = fmt(a[i]) end
	table.insert(out, name .. " = " .. table.concat(s, " | "))
end
local probeValue = Instance.new("StringValue") probeValue.Name = "Probe" probeValue.Parent = game:GetService("ReplicatedStorage")
local function T(name, fn)
	local r
	local me = coroutine.running()
	local waiting = false
	local t = task.spawn(function()
		r = table.pack(pcall(fn))
		if waiting then task.defer(me) end
	end)
	if not r then
		waiting = true
		local limit = task.delay(12, function() waiting = false task.defer(me) end)
		coroutine.yield()
		if r then task.cancel(limit) end
	end
	if not r then task.cancel(t) P(name, "NEVER RETURNED")
	elseif r[1] then
		if r.n > 1 then P(name, table.unpack(r, 2, r.n)) else P(name, "(nothing)") end
	else
		P(name .. " ERR", (tostring(r[2]):gsub("^[%w%.]*:%d+: ", "S: ")))
	end
	probeValue.Value = table.concat(out, "\n")
end
local V = Vector3.new
local function part(props)
	local p = Instance.new("Part")
	p.Anchored = false
	p.Size = V(4, 4, 4)
	for k, v in props do (p :: any)[k] = v end
	p.Parent = workspace
	return p
end
