-- A HumanoidDescription keeps its body parts and accessories as children, and its
-- older properties are views of them, as Studio showed on 2026-12-25: Head and
-- HeadColor are the first BodyPartDescription of that BodyPart, and HatAccessory the
-- AssetIds of the rigid Hat AccessoryDescriptions, last child first. Writing one makes,
-- edits or removes children.
return function(host)
	local get, signals = host.rawGet, host.signals
	local BODY, WORN = "BodyPartDescription", "AccessoryDescription"
	local BLACK = Color3.new(0, 0, 0)
	-- By descending AccessoryType, the order in which SetAccessories goes through them.
	local PROPS = {
		{ "WaistAccessory", Enum.AccessoryType.Waist },
		{ "BackAccessory", Enum.AccessoryType.Back },
		{ "FrontAccessory", Enum.AccessoryType.Front },
		{ "ShouldersAccessory", Enum.AccessoryType.Shoulder },
		{ "NeckAccessory", Enum.AccessoryType.Neck },
		{ "FaceAccessory", Enum.AccessoryType.Face },
		{ "HairAccessory", Enum.AccessoryType.Hair },
		{ "HatAccessory", Enum.AccessoryType.Hat },
	}
	local propOf = {}
	for _, item in PROPS do
		propOf[item[2]] = item[1]
	end
	local function children(desc, class)
		local out = {}
		for _, child in get(desc, "GetChildren")(desc) do
			if get(child, "ClassName") == class then
				table.insert(out, child)
			end
		end
		return out
	end

	---- Body parts
	local function bodyOf(desc, part)
		for _, child in children(desc, BODY) do
			if child.BodyPart == part then
				return child
			end
		end
		return nil
	end
	local function setBody(desc, part, key, value)
		local child = bodyOf(desc, part)
		if child then
			child[key] = value
			return
		end
		child = Instance.new(BODY)
		child.BodyPart, child[key] = part, value
		child.Parent = desc
	end
	local views = {}
	for _, name in { "Head", "Torso", "LeftArm", "RightArm", "LeftLeg", "RightLeg" } do
		local part = Enum.BodyPart[name]
		for prop, item in { [name] = { "AssetId", 0 }, [`{name}Color`] = { "Color", BLACK } } do
			local key, default = item[1], item[2]
			views[prop] = {
				function(desc)
					local child = bodyOf(desc, part)
					return if child then child[key] else default
				end,
				function(desc, value)
					setBody(desc, part, key, value)
					return true
				end,
			}
		end
	end

	---- Accessories
	-- The number that starts each item between commas counts, unless it is 0 or less.
	local MOST = "9223372036854775807"
	local function parse(text)
		local ids, has = {}, {}
		for _, item in string.split(text, ",") do
			local digits = string.match(item, "^%s*%+?0*(%d+)")
			local id = digits and tonumber(digits)
			if id and id > 0 and not has[id] then
				has[id] = true
				table.insert(ids, id)
			end
		end
		return ids, has
	end
	local function shown(id)
		return if id >= 2 ^ 63 then MOST else string.format("%.0f", id)
	end
	local function wear(desc, kind, id)
		local child = Instance.new(WORN)
		child.AccessoryType, child.AssetId = kind, id
		child.Parent = desc
		return child
	end
	-- The new IDs come last, from the end of the list, and then those no longer in it
	-- go, except children that bring their own Instance.
	local function setWorn(desc, kind, text)
		local ids, has = parse(text)
		local there, old = {}, {}
		for _, child in children(desc, WORN) do
			if child.AccessoryType == kind then
				there[child.AssetId] = true
				table.insert(old, child)
			end
		end
		for i = #ids, 1, -1 do
			if not there[ids[i]] then
				wear(desc, kind, ids[i])
			end
		end
		for _, child in old do
			if not has[child.AssetId] and not child.Instance then
				child:Destroy()
			end
		end
	end
	for _, item in PROPS do
		local kind = item[2]
		views[item[1]] = {
			function(desc)
				local ids, all = {}, children(desc, WORN)
				for i = #all, 1, -1 do
					local child = all[i]
					if child.AccessoryType == kind and not child.IsLayered then
						table.insert(ids, shown(child.AssetId))
					end
				end
				return table.concat(ids, ",")
			end,
			function(desc, text)
				setWorn(desc, kind, text)
				return true
			end,
		}
	end
	host.derive("HumanoidDescription", views)

	host.method("HumanoidDescription", "GetAccessories", function(desc, includeRigid)
		local out = {}
		for _, child in children(desc, WORN) do
			local layered = child.IsLayered
			if layered or includeRigid then
				table.insert(out, {
					AccessoryType = child.AccessoryType,
					AssetId = child.AssetId,
					IsLayered = layered,
					Order = if layered then child.Order else nil,
					Puffiness = if layered then child.Puffiness else nil,
					Position = child.Position,
					Rotation = child.Rotation,
					Scale = child.Scale,
				})
			end
		end
		return out
	end)
	local FIELDS = { Position = "Vector3", Rotation = "Vector3", Scale = "Vector3", Puffiness = "number" }
	-- An entry with an Order is layered, one without is rigid, and an IsLayered that
	-- says otherwise, a rigid type that has no property or a wrong AssetId or
	-- AccessoryType makes it count for nothing.
	local function entryOf(item)
		if type(item) ~= "table" then
			return nil
		end
		local kind, id = item.AccessoryType, item.AssetId
		if typeof(kind) ~= "EnumItem" or kind.EnumType ~= Enum.AccessoryType or kind == Enum.AccessoryType.Unknown then
			return nil
		elseif type(id) ~= "number" or id ~= id then
			return nil
		end
		id = math.round(id)
		local order = if type(item.Order) == "number" then math.round(item.Order) else nil
		if id <= 0 or item.IsLayered == (order == nil) or not (order or propOf[kind]) then
			return nil
		end
		return kind, id, order
	end
	-- Each asset has one child, which takes what its last entry says and keeps the rest.
	-- Every rigid entry then has a child of its type as well. What no entry names goes,
	-- rigid children only with includeRigidAccessories.
	host.method("HumanoidDescription", "SetAccessories", function(desc, list, includeRigid)
		if type(list) ~= "table" then
			error("Argument 1 missing or nil", 2)
		elseif rawlen(list) == 0 and next(list) ~= nil then
			error("Unable to cast Dictionary to Array", 2)
		end
		local old, byId = children(desc, WORN), {}
		for _, child in old do
			local id = child.AssetId
			byId[id] = byId[id] or child
		end
		local named, rigid = {}, {}
		for _, item in ipairs(list) do
			local kind, id, order = entryOf(item)
			if not kind or not (order or includeRigid) then
				continue
			end
			local child = byId[id]
			local new = child == nil
			if new then
				child = Instance.new(WORN)
				child.AssetId, byId[id] = id, child
			end
			child.AccessoryType, child.IsLayered = kind, order ~= nil
			if order then
				child.Order = order
			else
				rigid[kind] = rigid[kind] or {}
				table.insert(rigid[kind], id)
			end
			for key, class in FIELDS do
				if typeof(item[key]) == class then
					child[key] = item[key]
				end
			end
			if new then
				child.Parent = desc
			end
			named[child] = true
		end
		local lost = {}
		for _, layered in { true, false } do
			for _, child in old do
				if not named[child] and child.IsLayered == layered and (layered or includeRigid) then
					if not layered then
						lost[child.AccessoryType] = true
					end
					child:Destroy()
				end
			end
		end
		for _, item in PROPS do
			local prop, kind = item[1], item[2]
			for _, id in rigid[kind] or {} do
				local found = false
				for _, child in children(desc, WORN) do
					found = found or child.AccessoryType == kind and child.AssetId == id
				end
				if not found then
					wear(desc, kind, id)
				end
			end
			if lost[kind] then
				host.propertyChanged(desc, prop)
			end
		end
	end)

	---- Reports
	-- A description reports its properties when its children come, change or go. All of
	-- it starts with the first listener to a description, as only listeners can tell.
	local function listening(desc)
		return desc and signals[desc] and get(desc, "ClassName") == "HumanoidDescription"
	end
	local function parentOf(child, class)
		local desc = if get(child, "ClassName") == class then get(child, "Parent") else nil
		return if listening(desc) then desc else nil
	end
	local function reportWorn(child, desc)
		local prop = propOf[child.AccessoryType]
		if prop then
			host.propertyChanged(desc, prop)
		end
	end
	local function reportBody(child, desc, id, color)
		local name = child.BodyPart.Name
		if id then
			host.propertyChanged(desc, name)
		end
		if color then
			host.propertyChanged(desc, `{name}Color`)
		end
	end
	local function after(key, fn)
		local before = host.afterWrite[key]
		host.compared[key] = true
		host.afterWrite[key] = function(o, value, parent, same)
			if before then
				before(o, value, parent, same)
			end
			if not same then
				fn(o)
			end
		end
	end
	local started = false
	local function start()
		started = true
		local moved = host.moved
		-- A child that goes is out before the description says so, and one that comes
		-- is in it before ChildAdded.
		function host.moved(o, from, to, ...)
			local class = get(o, "ClassName")
			local ours = class == BODY or class == WORN
			if ours and listening(to) then
				if class == WORN then
					reportWorn(o, to)
				else
					reportBody(o, to, o.AssetId ~= 0, o.Color ~= BLACK)
				end
			end
			moved(o, from, to, ...)
			if ours and listening(from) then
				if class == WORN then
					reportWorn(o, from)
				else
					reportBody(o, from, true, true)
				end
			end
		end
		local function worn(o)
			local desc = parentOf(o, WORN)
			if desc then
				reportWorn(o, desc)
			end
		end
		for _, key in { "Name", "Archivable", "AccessoryType", "Instance", "IsLayered", "Order", "Position", "Puffiness", "Rotation", "Scale" } do
			after(key, worn)
		end
		after("AssetId", function(o)
			worn(o)
			local desc = parentOf(o, BODY)
			if desc then
				reportBody(o, desc, true, false)
			end
		end)
		after("Color", function(o)
			local desc = parentOf(o, BODY)
			if desc then
				reportBody(o, desc, false, true)
			end
		end)
		after("BodyPart", function(o)
			local desc = parentOf(o, BODY)
			if desc then
				reportBody(o, desc, true, true)
			end
		end)
		host.watchChanges(
			worn,
			setmetatable({}, {
				__index = function(_, key)
					return string.match(key, "^[@#]") and true
				end,
			}),
			function(class)
				return class == WORN
			end
		)
	end
	local event = host.heardLive
	function host.heardLive(o, key)
		if not started and get(o, "ClassName") == "HumanoidDescription" then
			start()
		end
		if event then
			event(o, key)
		end
	end
end
