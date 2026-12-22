-- IntConstrainedValue and DoubleConstrainedValue keep Value within MinValue and
-- MaxValue when it is set; moving the bounds leaves it, as Studio does. Like other
-- value objects they fire Changed with the new value. ConstrainedValue is the same
-- number, and `value` is where places save it.
return function(host)
	for _, class in { "IntConstrainedValue", "DoubleConstrainedValue" } do
		local function read(o)
			return host.rawGet(o, "value") or 0
		end
		local function write(o, v)
			if type(v) ~= "number" then
				error(`Unable to assign property Value. number expected, got {typeof(v)}`, 0)
			end
			if class == "IntConstrainedValue" then
				v = math.round(v)
			end
			v = math.min(math.max(v, o.MinValue), o.MaxValue)
			if v ~= read(o) then
				host.rawSet(o, "value", v)
				if host.replicate then
					host.replicate(o, "value")
				end
				for _, key in { "Value", "ConstrainedValue" } do
					host.event(o, key):fire()
				end
				host.event(o, "Changed"):fire(v)
			end
			return true
		end
		host.derive(class, { Value = { read, write }, ConstrainedValue = { read, write } })
	end
end
