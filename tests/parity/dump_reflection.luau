--!strict
-- Rebuilds src/reflection.txt, the ReflectionService data the simulator embeds.
-- Run it in Studio's edit mode with CHUNK 1, 2, 3 and so on until it returns
-- nothing, and join the results. It reads the engine and changes nothing.
--
-- Lines hold tab-separated fields. Capability sets are SecurityCapability values,
-- "-" for none given. NEED lists hidden requirements: without them the class or
-- property is not listed at all.
--   C name superclass serialized permit(N or G) capabilities need deprecation
--   P name serialized type read readParallel write writeParallel need category contentType deprecation
--   M name yields type call callParallel context deprecation parameters...
--   E name listen deprecation parameters...
-- A type is engine/script/enum/instance; a parameter is name:type, then =default.
local CHUNK, SIZE = 1, 95000
local R = game:GetService("ReflectionService") :: any
local items = Enum.SecurityCapability:GetEnumItems()
local all = SecurityCapabilities.new(table.unpack(items))
local function escape(s: any): string
	return (tostring(s or ""):gsub("\\", "\\\\"):gsub("\t", "\\t"):gsub("\n", "\\n"))
end
local function caps(c: any): string
	if c == nil then
		return "-"
	end
	local list = {}
	for _, item in items do
		if c:Contains(item) then
			table.insert(list, item.Value)
		end
	end
	return table.concat(list, ",")
end
local function kind(t: any): string
	return `{t.EngineType}/{t.ScriptType or ""}/{t.EnumType or ""}/{t.InstanceType or ""}`
end
local function default(v: any): string
	local t = typeof(v)
	if t == "EnumItem" then
		return `={tostring(v)}`
	elseif t == "boolean" or t == "number" then
		return `={t}:{v}`
	elseif t == "string" then
		return `=string:{escape(v)}`
	elseif t == "table" then
		return if next(v) == nil then "=table:" else error("a default table with contents")
	elseif t == "Vector2" or t == "Vector3" or t == "CFrame" then
		return `={t}:{v}`
	end
	return `={t}:`
end
local function parameters(row: { string }, list: { any })
	for _, p in list do
		table.insert(row, `{p.Name}:{kind(p.Type)}{if p.DefaultValue == nil then "" else default(p.DefaultValue)}`)
	end
end
local classes = R:GetClasses({ Security = all })
local needClass, needProperty, own = {}, {}, {}
for _, c in classes do
	own[c.Name] = R:GetPropertiesOfClass(c.Name, { Security = all, ExcludeInherited = true })
end
for _, item in items do
	local fewer = all:Remove(item)
	local seen = {}
	for _, c in R:GetClasses({ Security = fewer, ExcludeDisplay = true }) do
		seen[c.Name] = true
	end
	for _, c in classes do
		local name = c.Name
		if not seen[name] then
			needClass[name] = (if needClass[name] then needClass[name] .. "," else "") .. item.Value
			continue
		end
		local found = {}
		for _, p in R:GetPropertiesOfClass(name, { Security = fewer, ExcludeInherited = true, ExcludeDisplay = true }) do
			found[p.Name] = true
		end
		for _, p in own[name] do
			if not found[p.Name] then
				local id = name .. "." .. p.Name
				needProperty[id] = (if needProperty[id] then needProperty[id] .. "," else "") .. item.Value
			end
		end
	end
	task.wait()
end
local lines = {}
local function add(row: { string })
	table.insert(lines, table.concat(row, "\t"))
end
for i, c in classes do
	local permit = c.Permits.New or c.Permits.GetService
	add({
		"C", c.Name, c.Superclass or "", if c.Serialized then "1" else "0",
		if c.Permits.New then "N" elseif permit then "G" else "", caps(permit),
		needClass[c.Name] or "-", escape(c.Display.DeprecationMessage),
	})
	for _, p in own[c.Name] do
		add({
			"P", p.Name, if p.Serialized then "1" else "0", kind(p.Type),
			caps(p.Permits.Read), caps(p.Permits.ReadParallel), caps(p.Permits.Write), caps(p.Permits.WriteParallel),
			needProperty[c.Name .. "." .. p.Name] or "-", escape(p.Display.Category),
			if p.ContentType then p.ContentType.Name else "", escape(p.Display.DeprecationMessage),
		})
	end
	-- Yielding methods follow every other method, inherited ones included.
	local yields = false
	for _, m in R:GetMethodsOfClass(c.Name, { Security = all }) do
		if m.Owner == c.Name then
			local row = {
				"M", m.Name, if yields then "1" else "0", kind(m.ReturnType),
				caps(m.Permits.Call), caps(m.Permits.CallParallel),
				if m.ReleaseState == "Stable" then "" else `{m.ReleaseState}:{escape(m.Context)}`,
				escape(m.Display.DeprecationMessage),
			}
			parameters(row, m.Parameters)
			add(row)
		end
		if m.Owner == "Object" and m.Name == "isA" then
			yields = true
		end
	end
	for _, e in R:GetEventsOfClass(c.Name, { Security = all, ExcludeInherited = true }) do
		local row = { "E", e.Name, caps(e.Permits.Listen), escape(e.Display.DeprecationMessage) }
		parameters(row, e.Parameters)
		add(row)
	end
	if i % 100 == 0 then
		task.wait()
	end
end
local text = table.concat(lines, "\n") .. "\n"
return text:sub((CHUNK - 1) * SIZE + 1, CHUNK * SIZE)
