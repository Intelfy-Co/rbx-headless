-- ReflectionService, from the engine's own data as Studio reported it on 2026-12-22
-- (src/reflection.txt, which tests/parity/dump_reflection.luau writes and describes).
-- The reference also lists a method's CanYield, which Studio does not return.
return function(host, env)
	local method = host.method
	local classes, names
	local function load()
		if classes then
			return
		end
		classes, names = {}, {}
		local current
		for line in string.gmatch(host.reflectionData(), "[^\n]+") do
			if string.sub(line, 1, 2) == "C\t" then
				local f = string.split(line, "\t")
				current = {
					name = f[2],
					super = if f[3] ~= "" then f[3] else nil,
					serialized = f[4] == "1" or nil,
					access = if f[5] == "N" then "New" elseif f[5] == "G" then "GetService" else nil,
					permit = f[6],
					need = f[7],
					deprecation = f[8],
					subclasses = {},
					rows = { P = {}, M = {}, E = {} },
				}
				classes[current.name] = current
				table.insert(names, current.name)
			else
				table.insert(current.rows[string.sub(line, 1, 1)], line)
			end
		end
		for _, name in names do
			local super = classes[classes[name].super]
			if super then
				table.insert(super.subclasses, name)
			end
		end
	end

	-- Capability sets by their text, "-" for none given.
	local byValue, sets = {}, {}
	for _, item in Enum.SecurityCapability:GetEnumItems() do
		byValue[item.Value] = item
	end
	local function setOf(text)
		local set = sets[text]
		if not set then
			local items = {}
			for value in string.gmatch(text, "%d+") do
				table.insert(items, byValue[tonumber(value)])
			end
			set = { items = items, value = env.SecurityCapabilities.new(table.unpack(items)) }
			sets[text] = set
		end
		return set
	end
	local function allows(security, text)
		return text == "-" or security:Contains(table.unpack(setOf(text).items))
	end
	-- A permission is left out when the filter's Security does not hold it.
	local function permit(security, text)
		return if text ~= "-" and allows(security, text) then setOf(text).value else nil
	end

	local ESCAPES = { t = "\t", n = "\n", ["\\"] = "\\" }
	local function unescape(s)
		return (string.gsub(s, "\\(.)", ESCAPES))
	end
	local function optional(s)
		return if s ~= nil and s ~= "" then unescape(s) else nil
	end
	local function typeOf(text)
		local t = string.split(text, "/")
		return {
			EngineType = t[1],
			ScriptType = optional(t[2]),
			EnumType = optional(t[3]),
			InstanceType = optional(t[4]),
		}
	end
	local function numbers(text)
		local list = {}
		for n in string.gmatch(text, "[^, ]+") do
			table.insert(list, tonumber(n))
		end
		return table.unpack(list)
	end
	local function defaultOf(text)
		local enum, item = string.match(text, "^Enum%.(%w+)%.(%w+)$")
		if enum then
			return Enum[enum][item]
		end
		local kind, value = string.match(text, "^(%w+):(.*)$")
		if kind == "number" then
			return tonumber(value)
		elseif kind == "boolean" then
			return value == "true"
		elseif kind == "string" then
			return unescape(value)
		elseif kind == "table" then
			return {}
		elseif kind == "User" then
			return host.nullUser
		end
		return env[kind].new(numbers(value))
	end
	local function parameters(f, from)
		local list = {}
		for i = from, #f do
			local name, rest = string.match(f[i], "^([^:]*):(.*)$")
			local at = string.find(rest, "=", 1, true)
			table.insert(list, {
				Name = name,
				Type = typeOf(if at then string.sub(rest, 1, at - 1) else rest),
				DefaultValue = if at then defaultOf(string.sub(rest, at + 1)) else nil,
			})
		end
		return list
	end

	-- A script's filter, checked as Studio checks it. Unknown fields are ignored.
	local FIELDS = {
		ReflectionClassFilter = { Security = "SecurityCapabilities", IsA = "string", ExcludeDisplay = "boolean" },
		ReflectionMemberFilter = {
			Security = "SecurityCapabilities",
			ExcludeInherited = "boolean",
			ExcludeDisplay = "boolean",
			ExcludeEphemeral = "boolean",
		},
	}
	local function filterOf(filter, kind)
		if filter ~= nil and type(filter) ~= "table" then
			local shown = if type(filter) == "number" then "double" else typeof(filter)
			error(`Unable to cast {shown} to Dictionary`, 3)
		end
		local out = table.clone(filter or {})
		for key, want in FIELDS[kind] do
			if out[key] ~= nil and typeof(out[key]) ~= want then
				local shown = if want == "boolean" then "bool" else want
				error(`{kind}'s {key} field is expected to be type {shown}`, 3)
			end
		end
		out.Security = out.Security or env.SecurityCapabilities.fromCurrent()
		return out
	end
	local function className(name)
		if name == nil then
			error("Argument 2 missing or nil", 3)
		elseif type(name) == "number" then
			return tostring(name)
		elseif type(name) ~= "string" then
			error(`Unable to cast {typeof(name)} to string`, 3)
		end
		return name
	end
	local function derives(class, base)
		while class do
			if class.name == base then
				return true
			end
			class = classes[class.super]
		end
		return false
	end
	local function describe(class, filter)
		if not class or not allows(filter.Security, class.need) then
			return nil
		elseif filter.IsA and not derives(class, filter.IsA) then
			return nil
		end
		return {
			Name = class.name,
			Serialized = class.serialized,
			Superclass = class.super,
			Subclasses = if #class.subclasses > 0 then table.clone(class.subclasses) else nil,
			Display = if filter.ExcludeDisplay
				then nil
				else { Category = "General", DeprecationMessage = optional(class.deprecation) },
			Permits = if class.access then { [class.access] = permit(filter.Security, class.permit) } else {},
		}
	end
	method("ReflectionService", "GetClass", function(_, name, filter)
		name, filter = className(name), filterOf(filter, "ReflectionClassFilter")
		load()
		return describe(classes[name], filter)
	end)
	method("ReflectionService", "GetClasses", function(_, filter)
		filter = filterOf(filter, "ReflectionClassFilter")
		load()
		local out = {}
		for _, name in names do
			table.insert(out, describe(classes[name], filter))
		end
		return out
	end)

	-- One entry of each kind from its row, or nil when the filter leaves it out.
	local READ = {
		P = function(f, owner, filter)
			local s = filter.Security
			if not allows(s, f[9]) then
				return nil
			end
			return {
				Name = f[2],
				Owner = owner,
				Serialized = f[3] == "1",
				Type = typeOf(f[4]),
				ContentType = if f[11] ~= "" then Enum.AssetType[f[11]] else nil,
				Display = if filter.ExcludeDisplay
					then nil
					else { Category = unescape(f[10]), DeprecationMessage = optional(f[12]) },
				Permits = {
					Read = permit(s, f[5]),
					ReadParallel = permit(s, f[6]),
					Write = permit(s, f[7]),
					WriteParallel = permit(s, f[8]),
				},
			}
		end,
		M = function(f, owner, filter)
			local s = filter.Security
			local release, context = string.match(f[7], "^(%w+):(.*)$")
			if release and filter.ExcludeEphemeral then
				return nil
			end
			return {
				Name = f[2],
				Owner = owner,
				Parameters = parameters(f, 9),
				ReturnType = typeOf(f[4]),
				Display = if filter.ExcludeDisplay then nil else { DeprecationMessage = optional(f[8]) },
				Permits = { Call = permit(s, f[5]), CallParallel = permit(s, f[6]) },
				ReleaseState = release or "Stable",
				Context = optional(context),
			}
		end,
		E = function(f, owner, filter)
			return {
				Name = f[2],
				Owner = owner,
				Parameters = parameters(f, 5),
				Display = if filter.ExcludeDisplay then nil else { DeprecationMessage = optional(f[4]) },
				Permits = { Listen = permit(filter.Security, f[3]) },
			}
		end,
	}
	-- A class's own members come first, then each superclass's. Yielding methods
	-- follow all the others, inherited ones included, as Studio lists them.
	for name, kind in { GetPropertiesOfClass = "P", GetMethodsOfClass = "M", GetEventsOfClass = "E" } do
		method("ReflectionService", name, function(_, of, filter)
			of, filter = className(of), filterOf(filter, "ReflectionMemberFilter")
			load()
			local class = classes[of]
			if not class or not allows(filter.Security, class.need) then
				return nil
			end
			local out, yielding = {}, {}
			while class do
				for _, row in class.rows[kind] do
					local f = string.split(row, "\t")
					local entry = READ[kind](f, class.name, filter)
					if entry then
						table.insert(if kind == "M" and f[3] == "1" then yielding else out, entry)
					end
				end
				class = if filter.ExcludeInherited then nil else classes[class.super]
			end
			table.move(yielding, 1, #yielding, #out + 1, out)
			return out
		end)
	end
end
