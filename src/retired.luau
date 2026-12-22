-- Deprecated classes that old places still hold: CustomEvent, CustomEventReceiver
-- and FlagStand, as they behaved in Studio on 2026-12-22.
return function(host)
	local method, event = host.method, host.event
	for class, names in {
		CustomEvent = { "ReceiverConnected", "ReceiverDisconnected" },
		CustomEventReceiver = { "EventConnected", "EventDisconnected", "SourceValueChanged" },
	} do
		for _, name in names do
			host.property(class, name, function(o)
				return event(o, name)
			end)
		end
	end

	-- A CustomEvent holds a value from 0 to 1, which its receivers read and hear of.
	local values, attached = {}, {}
	local function valueOf(e)
		return values[e] or 0
	end
	local function receivers(e)
		local list, seen = {}, {}
		local function add(r)
			if not seen[r] and r.Source == e then
				seen[r] = true
				table.insert(list, r)
			end
		end
		for r in attached do
			if not host.isDestroyed(r) then
				add(r)
			end
		end
		-- Receivers a place or a clone brought with their Source set.
		local root = e:FindFirstAncestorOfClass("DataModel")
		for _, o in if root then root:QueryDescendants("CustomEventReceiver") else {} do
			add(o)
		end
		return list
	end
	method("CustomEvent", "GetAttachedReceivers", receivers)
	method("CustomEvent", "SetValue", function(e, v)
		if v == nil then
			error("Argument 1 missing or nil", 2)
		elseif type(v) ~= "number" then
			error(`Unable to cast {typeof(v)} to float`, 2)
		end
		v = math.clamp(v, 0, 1)
		if v == valueOf(e) then
			return
		end
		values[e] = v
		for _, r in receivers(e) do
			event(r, "SourceValueChanged"):fire(v)
		end
	end)
	method("CustomEventReceiver", "GetCurrentValue", function(r)
		return if r.Source then valueOf(r.Source) else 0
	end)
	-- A Source of any other class becomes nil.
	host.derive("CustomEventReceiver", {
		Source = {
			function(r)
				local source = host.refValue(r, "Source")
				return if source == nil then host.derivedNil else source
			end,
			function(r, v)
				if v ~= nil and typeof(v) ~= "Instance" then
					error(`Unable to assign property Source. Instance expected, got {typeof(v)}`, 0)
				elseif v ~= nil and v.ClassName ~= "CustomEvent" then
					r.Source = nil
					return true
				end
				attached[r] = attached[r] or { source = r.Source }
				return nil
			end,
		},
	})
	local after = host.afterWrite.Source
	host.afterWrite.Source = function(o, ...)
		if after then
			after(o, ...)
		end
		local s = attached[o]
		if not s then
			return
		end
		local old, new = s.source, o.Source
		if old == new then
			return
		end
		s.source = new
		local before = if old then valueOf(old) else 0
		if old then
			event(o, "EventDisconnected"):fire(old)
			event(old, "ReceiverDisconnected"):fire(o)
		end
		if new then
			if valueOf(new) ~= before then
				event(o, "SourceValueChanged"):fire(valueOf(new))
			end
			event(o, "EventConnected"):fire(new)
			event(new, "ReceiverConnected"):fire(o)
		end
	end

	-- FlagCaptured fires for each part of a character that starts touching the stand,
	-- while its player is on the stand's team and it holds another team's Flag. The
	-- flag stays in hand: returning it is up to the game.
	local watched = {}
	host.property("FlagStand", "FlagCaptured", function(stand)
		if not watched[stand] then
			watched[stand] = true
			stand.Touched:Connect(function(part)
				local root = stand:FindFirstAncestorOfClass("DataModel")
				local model = part:FindFirstAncestorWhichIsA("Model")
				local player = root and model and root:GetService("Players"):GetPlayerFromCharacter(model)
				if not player or player.Neutral or player.TeamColor ~= stand.TeamColor then
					return
				end
				for _, flag in model:GetChildren() do
					if flag.ClassName == "Flag" and flag.TeamColor ~= stand.TeamColor then
						event(stand, "FlagCaptured"):fire(player)
						return
					end
				end
			end)
		end
		return event(stand, "FlagCaptured")
	end)
end
