-- Engine objects the simulator keeps as tables, such as animation tracks and data
-- stores, reach scripts as the instances they are in Roblox: a guise is a real
-- instance of the class whose members read and call the table behind it. Raycast
-- results are values of their own type.
return function(host, phases)
	local create = Instance.new
	local behind = setmetatable({}, { __mode = "k" })
	local known = {}
	-- `writes` maps the properties scripts may set to a function(state, value). A
	-- class's members are those of its first table.
	local function register(class, state, writes)
		local derived = {}
		for key, value in state do
			if string.sub(key, 1, 1) == "_" then
				continue
			elseif type(value) == "function" then
				host.method(class, key, function(o, ...)
					local own = behind[o]
					return own[key](own, ...)
				end)
			else
				local write = writes and writes[key]
				derived[key] = {
					function(o)
						return behind[o][key]
					end,
					write and function(o, v)
						write(behind[o], v)
					end,
				}
			end
		end
		host.derivedProps.derive(class, derived)
	end
	function host.guise(state, class, name, writes)
		if not known[class] then
			known[class] = true
			register(class, state, writes)
		end
		local o = create(class)
		behind[o] = state
		o.Name = name or "Instance"
		return o
	end
	-- The table behind a guise, or nil for any other value.
	function host.unguise(o)
		return behind[o]
	end

	local FIELDS = { Instance = true, Normal = true, Distance = true, Position = true, Material = true }
	local Result = {}
	Result.__index = function(_, key)
		if not FIELDS[key] then
			error(`{tostring(key)} is not a valid member of RaycastResult`, 0)
		end
		return nil
	end
	Result.__tostring = function(r)
		local function list(v)
			return string.format("%.9g, %.9g, %.9g", v.X, v.Y, v.Z)
		end
		return `RaycastResult\{{r.Instance.Name} @ {list(r.Position)}; normal = {list(r.Normal)}; material = {r.Material.Name}}`
	end
	Result.__metatable = nil
	phases.RaycastResult = Result
	function host.raycastResult(fields)
		return table.freeze(setmetatable(fields, Result))
	end
end
