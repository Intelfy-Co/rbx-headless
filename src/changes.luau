-- What fires when the tree or a property changes, and in which order, as Studio
-- playtests showed on 2026-12-22 with immediate and with deferred signals.
return function(host, env)
	local signals, get = host.signals, host.rawGet
	local function send(o, key, ...)
		local s = signals[o]
		if s and s[key] then
			s[key]:fire(...)
		end
	end

	---- The tree
	-- An instance before its children, and a child's whole branch before the next.
	local function branch(o, out)
		table.insert(out, o)
		for _, child in get(o, "GetChildren")(o) do
			branch(child, out)
		end
		return out
	end
	-- Whether anything listened to an event of this name yet, so that trees nobody
	-- watches are not walked.
	local heard = {}
	function host.heard(key)
		heard[key] = true
	end
	local isA = get(game, "IsA")
	-- A model whose PrimaryPart leaves it has none any more, and keeps that part's pivot.
	local function unprime(model, part)
		if get(model, "PrimaryPart") == part then
			local cf = part.CFrame * part.PivotOffset
			local ok, was = pcall(get, model, "WorldPivot")
			model.WorldPivot = cf
			if ok and was == cf then
				host.propertyChanged(model, "WorldPivot")
			end
			model.PrimaryPart = nil
		end
	end
	-- The models that `o` takes the PrimaryPart from on its way to `to`.
	local function primes(o, from, to)
		local found, node = nil, from
		while node do
			if isA(node, "Model") then
				local ok, part = pcall(get, node, "PrimaryPart")
				if ok and part and (part == o or part:IsDescendantOf(o)) and not (to and (to == node or to:IsDescendantOf(node))) then
					found = found or {}
					found[node] = part
				end
			end
			node = get(node, "Parent")
		end
		return found
	end
	-- Tells the ancestors from `from` up of a branch that enters or leaves them: each
	-- instance goes past all of them, nearest first, before the next one. Those that
	-- also hold `other`, where it comes from or goes to, hear nothing, though the
	-- simulator's own modules do, with true after the instance. `tag` tells the tag
	-- signals of each right after its ancestors.
	local function toAncestors(from, key, o, other, primed, tag, first)
		local above = {}
		while other do
			above[other] = true
			other = get(other, "Parent")
		end
		local told, quiet, node = {}, {}, from
		while node do
			local s = signals[node]
			if above[node] then
				if s and s[key] then
					table.insert(quiet, s[key])
				end
			elseif s and s[key] or primed and primed[node] then
				table.insert(told, { s and s[key], node })
			end
			node = get(node, "Parent")
		end
		if not (told[1] or quiet[1] or tag or first) then
			return
		end
		local list = branch(o, {})
		local i = 1
		while list[i] do
			local item = list[i]
			for _, entry in told do
				if entry[1] then
					entry[1]:fire(item)
				end
				if primed and primed[entry[2]] == item then
					unprime(entry[2], item)
				end
			end
			if i == 1 and first then
				first()
				list = branch(o, {})
			end
			if tag then
				tag(item)
			end
			i += 1
		end
		for _, event in quiet do
			for _, item in list do
				event.quietly(item, true)
			end
		end
	end
	-- Before `o` leaves its parent for another one, or for none.
	function host.leaving(o, from, to, tag)
		local primed = primes(o, from, to)
		local first, last
		if host.quits and get(o, "ClassName") == "Player" then
			first, last = host.quits(o, from, to)
		end
		if heard.DescendantRemoving or tag or first then
			toAncestors(from, "DescendantRemoving", o, to, primed, tag, first)
		elseif primed then
			for model, part in primed do
				unprime(model, part)
			end
		end
		if last then
			last()
		end
		host.soundsMoved(o, from, to)
	end
	-- After `o` went from one parent, or none, to another, or none.
	function host.moved(o, from, to, tag)
		if host.regrouped then
			host.regrouped(o, from, to)
		end
		if host.quit and from and get(o, "ClassName") == "Player" then
			host.quit(o)
		end
		if from then
			send(from, "ChildRemoved", o)
			-- A character out of its Workspace gets up and lets go of its tools.
			if host.departing then
				host.departing(o, from, to)
			end
			if host.letGo then
				host.letGo(o, to)
			end
		end
		if to then
			if heard.DescendantAdded or tag then
				host.cameFrom = from
				toAncestors(to, "DescendantAdded", o, from, nil, tag)
				host.cameFrom = nil
			end
			host.soundsMoved(o, from, to, true)
			send(to, "ChildAdded", o)
		end
		local class = get(o, "ClassName")
		if class == "TouchTransmitter" and from and not to then
			host.transmitterGone(o, from)
		end
		if
			host.toolMoved
			and (class == "Tool" or from and get(from, "ClassName") == "Tool" or to and get(to, "ClassName") == "Tool")
		then
			host.toolMoved(o, class, from, to)
		end
		if host.accessoryMoved then
			host.accessoryMoved(o, class, from, to)
		end
		if heard.AncestryChanged then
			local function tell(node)
				for _, child in get(node, "GetChildren")(node) do
					tell(child)
				end
				send(node, "AncestryChanged", o, to)
			end
			tell(o)
		end
	end

	---- Properties
	-- Properties that change together, in the order they are reported.
	local PLACE = { "CFrame", "Position", "AssemblyCenterOfMass", "Orientation", "Rotation" }
	local GRIP, SPEED = { "Grip" }, { "PlaybackSpeed", "Pitch" }
	local SOUND = { "SoundId", "AudioContent" }
	local BACK, BORDER, COLOR = { "BackgroundColor", "BackgroundColor3" }, { "BorderColor", "BorderColor3" }, { "BrickColor", "Color" }
	local FONT, INK = { "FontFace", "Font" }, { "TextColor", "TextColor3" }
	local IMAGE = { "TextureContent", "Texture", "ColorMap", "ColorMapContent" }
	local WRITING = {
		Text = { "Text", "ContentText" },
		TextSize = { "TextSize", "FontSize" },
		Font = FONT,
		FontFace = FONT,
		TextColor3 = INK,
		TextColor = INK,
	}
	local TOGETHER = {
		BasePart = {
			CFrame = PLACE,
			Position = PLACE,
			Orientation = PLACE,
			Rotation = PLACE,
			Size = { "Size", "AssemblyMass", "Mass" },
			Color = COLOR,
			BrickColor = COLOR,
			Anchored = { "Anchored", "AssemblyMass", "AssemblyCenterOfMass" },
			Material = { "Material", "CurrentPhysicalProperties" },
			Shape = { "AssemblyMass", "AssemblyCenterOfMass", "Shape", "AssemblyMass", "AssemblyCenterOfMass" },
			CustomPhysicalProperties = { "CurrentPhysicalProperties", "CustomPhysicalProperties", "AssemblyMass", "AssemblyCenterOfMass" },
		},
		GuiObject = {
			BackgroundColor3 = BACK,
			BackgroundColor = BACK,
			BorderColor3 = BORDER,
			BorderColor = BORDER,
		},
		TextLabel = WRITING,
		TextButton = WRITING,
		TextBox = WRITING,
		Tool = { GripPos = GRIP, GripForward = GRIP, GripRight = GRIP, GripUp = GRIP },
		Sound = { PlaybackSpeed = SPEED, Pitch = SPEED, SoundId = SOUND, AudioContent = SOUND },
		Decal = { Texture = IMAGE, TextureContent = IMAGE },
		Camera = {
			CFrame = { "CFrame", "CoordinateFrame" },
			FieldOfView = { "FieldOfView", "DiagonalFieldOfView", "MaxAxisFieldOfView" },
			VRTiltAndRollEnabled = { "CFrame", "CoordinateFrame", "VRTiltAndRollEnabled" },
		},
		BaseScript = { Disabled = { "Enabled", "Disabled" } },
	}
	local byName = {}
	for class, list in TOGETHER do
		for key, names in list do
			byName[key] = byName[key] or {}
			table.insert(byName[key], { class = class, names = names })
		end
	end
	-- The rest are listed in src/reports.txt as "Class Key/OtherKey: names in order".
	-- With no names, a write reports nothing.
	for class, keys, list in string.gmatch(host.reportList, "(%w+) ([%w/]+):([^\n]*)") do
		local names = {}
		for name in string.gmatch(list, "%w+") do
			table.insert(names, name)
		end
		for key in string.gmatch(keys, "%w+") do
			byName[key] = byName[key] or {}
			table.insert(byName[key], { class = class, names = names })
		end
	end
	-- Properties whose value is kept outside the instance, which report it here.
	host.keptKeys = {}
	for class, keys in {
		AudioSearchParams = "Album Artist AudioSubType AudioSubtype MaxDuration MaxPageSize MinDuration SearchKeyword SortType Tag Title",
		BasePart = "Elasticity Friction",
		DataStoreGetOptions = "UseCache",
		Decal = "Shiny Specular",
		Motor = "CurrentAngle",
		Team = "AutoColorCharacters Score",
		TestService = "Is30FpsThrottleEnabled",
	} do
		for key in string.gmatch(keys, "%w+") do
			host.keptKeys[key] = class
		end
	end
	-- Assigns a property and reports these names, in this order, if it changed.
	local forced
	function host.assign(o, key, value, names)
		local outer = forced
		forced = { o, key, names }
		local ok, err = pcall(function()
			o[key] = value
		end)
		forced = outer
		if not ok then
			error(err, 0)
		end
	end
	-- What to do before a property reports, which may return the names to report.
	host.beforeReport = {}
	-- An attachment names only the parts of its frame that changed.
	local function attachmentNames(old, new)
		local names = {}
		local function note(changed, name)
			if changed then
				table.insert(names, name)
				table.insert(names, "World" .. name)
			end
		end
		local turned = old.Rotation ~= new.Rotation
		note(turned and not old.RightVector:FuzzyEq(new.RightVector, 1e-6), "Axis")
		note(turned and not old.UpVector:FuzzyEq(new.UpVector, 1e-6), "SecondaryAxis")
		note(turned, "Orientation")
		note(old.Position ~= new.Position, "Position")
		note(true, "CFrame")
		return names
	end
	-- Changed names the property and then its own signal fires. A value object's
	-- Changed gives the new value instead, after the signal, and only for Value.
	host.sunKeys = { TimeOfDay = true, ClockTime = true, GeographicLatitude = true }
	function host.announce(o, key, value, prior)
		local s = signals[o]
		if not s then
			return
		end
		if isA(o, "ValueBase") then
			send(o, key)
			if key == "Value" then
				send(o, "Changed", value)
			end
			return
		end
		local names
		for _, entry in byName[key] or {} do
			if isA(o, entry.class) then
				names = entry.names
			end
		end
		if key == "CFrame" and prior and isA(o, "Attachment") then
			names = attachmentNames(prior, value)
		end
		if forced and forced[1] == o and forced[2] == key then
			names = forced[3]
		end
		local first = host.beforeReport[key]
		if first then
			names = first(o, value, prior) or names
		end
		for _, name in names or { key } do
			send(o, "Changed", name)
			send(o, name)
		end
		if key == "GeographicLatitude" and host.sunMoved then
			host.sunMoved()
		end
		-- A new MaxHealth reports the health again, though it stays as it was.
		if key == "MaxHealth" and isA(o, "Humanoid") then
			send(o, "HealthChanged", o.Health)
		end
	end

	---- Clock times
	-- The time of day in whole seconds, or an error, from what a script writes.
	-- ClockTime goes to midnight outside a day, and TimeOfDay wraps around it.
	function host.dayTime(key, value)
		if key == "ClockTime" then
			local hours = tonumber(value)
			if type(value) ~= "number" and hours == nil then
				error(`Unable to assign property ClockTime. number expected, got {env.typeof(value)}`, 0)
			end
			return if hours >= 0 and hours < 24 then math.floor(hours * 3600 + 1e-6) else 0
		elseif type(value) == "number" then
			value = tostring(value)
		elseif type(value) ~= "string" then
			error(`Unable to assign property TimeOfDay. string expected, got {env.typeof(value)}`, 0)
		end
		local sign, h, m, s = string.match(value, "^%s*(%-?)(%d+):?(%d*):?(%d*)%s*$")
		if not h then
			error("bad lexical cast: source type value could not be interpreted as target", 0)
		end
		local total = tonumber(h) * 3600 + (tonumber(m) or 0) * 60 + (tonumber(s) or 0)
		return (if sign == "-" then -total else total) % 86400
	end
end
