-- What scripts draw into WireframeHandleAdornments, and ad units.
-- src/rigging.luau shows the lines.
return function(host, env)
	local method, headless = host.method, env.headless
	local function shown(v)
		return if type(v) == "number" then "double" else typeof(v)
	end
	local function given(v, n, want, name)
		if v == nil then
			error(`Argument {n} missing or nil`, 3)
		elseif typeof(v) ~= want then
			error(`Unable to cast {shown(v)} to {name or want}`, 3)
		end
		return v
	end
	-- A line keeps the look the adornment had when it was drawn.
	local drawn = {}
	local function sheet(o)
		drawn[o] = drawn[o] or { Lines = {}, Texts = {} }
		return drawn[o]
	end
	local function line(o, from, to)
		table.insert(sheet(o).Lines, {
			From = from,
			To = to,
			Color3 = o.Color3,
			Thickness = o.Thickness,
			Transparency = o.Transparency,
		})
	end
	local function points(list)
		given(list, 1, "table", "Array")
		for _, p in list do
			if typeof(p) ~= "Vector3" then
				error("Variant cast failed", 3)
			end
		end
		return list
	end
	local CLASS = "WireframeHandleAdornment"
	method(CLASS, "AddLine", function(o, from, to)
		line(o, given(from, 1, "Vector3"), given(to, 2, "Vector3"))
	end)
	-- A point left over from the pairs draws nothing.
	method(CLASS, "AddLines", function(o, list)
		points(list)
		for i = 2, #list, 2 do
			line(o, list[i - 1], list[i])
		end
	end)
	method(CLASS, "AddPath", function(o, list, loop)
		points(list)
		given(loop, 2, "boolean", "bool")
		for i = 2, #list do
			line(o, list[i - 1], list[i])
		end
		if loop and #list > 2 then
			line(o, list[#list], list[1])
		end
	end)
	method(CLASS, "AddText", function(o, point, text, size)
		given(point, 1, "Vector3")
		text = given(if type(text) == "number" then tostring(text) else text, 2, "string")
		size = math.floor(given(if size == nil then 12 else size, 3, "number", "int"))
		table.insert(sheet(o).Texts, { Point = point, Text = text, Size = size, Color3 = o.Color3, Transparency = o.Transparency })
	end)
	method(CLASS, "Clear", function(o)
		drawn[o] = nil
	end)
	function host.wires(o)
		return drawn[o] or { Lines = {}, Texts = {} }
	end
	-- The Lines and Texts an adornment holds, in the order drawn.
	function headless.wireframe(o)
		assert(typeof(o) == "Instance" and o.ClassName == CLASS, "Expected a WireframeHandleAdornment")
		local s = drawn[o] or { Lines = {}, Texts = {} }
		return { Lines = table.clone(s.Lines), Texts = table.clone(s.Texts) }
	end

	-- No ad is ever served here, so ad units stay Inactive.
	for _, class in { "AdGui", "AdPortal" } do
		host.derive(class, {
			Status = {
				function()
					return Enum.AdUnitStatus.Inactive
				end,
			},
		})
	end
	local previous = host.deviceWrite
	host.deviceKeys.Parent = true
	function host.deviceWrite(o, k, v)
		if k == "Parent" and v ~= nil and o.ClassName == "AdPortal" and not (typeof(v) == "Instance" and v:IsA("Part")) then
			error("AdPortal must be parented to a Part.", 3)
		end
		return previous(o, k, v)
	end
end
