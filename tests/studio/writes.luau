local R = game:GetService("ReflectionService")
-- What every property of every class a script can make does with 27 values, most of them
-- of the wrong type: "=" and what it then reads, or "!" and the error, with <P> and <C>
-- for the property and its class. A property that answers as an earlier one names it.
local function show(v)
	local t = typeof(v)
	if t == "Instance" then return "<" .. v.ClassName .. ">"
	elseif t == "table" then local n = 0 for _ in v do n += 1 end return "table#" .. n
	elseif t == "number" then return string.format("%.5g", v)
	elseif t == "string" then return '"' .. v:sub(1, 40):gsub("%s+", " ") .. '"' end
	return t .. ":" .. tostring(v):sub(1, 60):gsub("%s+", " ")
end
local VALUES = {
	{ "nil", nil }, { "num", 5 }, { "numstr", "5" }, { "str", "x" }, { "empty", "" }, { "bool", true }, { "tbl", {} }, { "fn", function() end },
	{ "inst", "INST" }, { "part", "PART" }, { "v3", Vector3.new(1, 2, 3) }, { "v2", Vector2.new(1, 2) }, { "enum", Enum.Material.Plastic }, { "color", Color3.new(1, 0, 0) },
	{ "brick", BrickColor.new("Bright red") }, { "udim", UDim.new(1, 2) }, { "udim2", UDim2.new(1, 2, 3, 4) }, { "cf", CFrame.new(1, 2, 3) }, { "range", NumberRange.new(1, 2) },
	{ "nseq", NumberSequence.new(1) }, { "cseq", ColorSequence.new(Color3.new(1, 0, 0)) }, { "rect", Rect.new(1, 2, 3, 4) }, { "font", Font.fromEnum(Enum.Font.Arial) },
	{ "content", Content.fromUri("rbxassetid://1") }, { "enumtype", Enum.Material }, { "big", 1e10 }, { "negative", -3.7 },
}
local function put(class, key, v)
	local o = Instance.new(class)
	if v == "INST" then v = Instance.new("Folder") elseif v == "PART" then v = Instance.new("Part") end
	local ok, err = pcall(function() (o :: any)[key] = v end)
	if not ok then
		err = tostring(err):gsub("^[%w%.]*:%d+: ", ""):gsub("%s+", " "):sub(1, 170)
		return "!" .. err:gsub("%f[%w]" .. key .. "%f[%W]", "<P>"):gsub("%f[%w]" .. class .. "%f[%W]", "<C>")
	end
	local read, now = pcall(function() return (o :: any)[key] end)
	return if read then "=" .. show(now) else "=?"
end
local classes = {} for _, c in R:GetClasses({}) do table.insert(classes, c.Name) end table.sort(classes)
local owners, first = {}, {}
for i, class in classes do
	if class ~= "RenderingTest" and pcall(Instance.new, class) then
		local ok, all = pcall(function() return R:GetPropertiesOfClass(class) end)
		if ok then
			local names = {}
			for _, m in all do
				local at = tostring(m.Owner) .. "." .. m.Name
				if not owners[at] and m.Name ~= "Parent" then owners[at] = true table.insert(names, m.Name) end
			end
			table.sort(names)
			for _, name in names do
				local kinds, seen = {}, {}
				for _, pair in VALUES do
					local answer = put(class, name, pair[2])
					if not kinds[answer] then kinds[answer] = {} table.insert(seen, answer) end
					table.insert(kinds[answer], pair[1])
				end
				for n, answer in seen do seen[n] = (if #seen == 1 then "all" else table.concat(kinds[answer], ",")) .. " " .. answer end
				local sig, enum = table.concat(seen, " ; "), ""
				local e = sig:match("for enum (<P>)") or sig:match("for enum (%w+)")
				if e then
					sig = sig:gsub("for enum " .. e, "for enum <E>"):gsub("EnumItem of type " .. e .. " expected", "EnumItem of type <E> expected")
					sig = sig:gsub("=EnumItem:Enum%.%w+%.(%w+)", "=%1")
					enum = (if e == "<P>" then name else e) .. ": "
				end
				local title = class .. "." .. name
				-- Answers apart only in their last digits, which differ by machine, count as one.
				local key = sig:gsub("%d+%.%d+", function(n) return string.format("%.4g", tonumber(n) :: number) end)
				table.insert(out, title .. " = " .. enum .. (if first[key] then "as " .. first[key] else sig))
				first[key] = first[key] or title
			end
		end
	end
	if i % 5 == 0 then task.wait() end
end
