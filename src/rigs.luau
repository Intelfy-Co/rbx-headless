-- Animation graph nodes' input pins, and lookups on rig descriptions, following
-- Studio's readings on 2026-12-22 where Roblox's reference leaves them open.
return function(host, env)
	local method, event = host.method, host.event
	local function text(value, n, level)
		if value == nil then
			error(`Argument {n} missing or nil`, level + 1)
		elseif type(value) == "number" then
			return tostring(value)
		elseif type(value) ~= "string" then
			error(`Unable to cast {typeof(value)} to string`, level + 1)
		end
		return value
	end

	-- A node's pins live in its hidden InputPinData, in the form Studio saves, so
	-- places, clones and clients' copies carry them: a version, a count and each name
	-- after its length. Setting NodeType to another type resets them.
	do
		local FIXED = {
			AddNode = { "Base", "Additive" },
			CompositeNode = { "Base" },
			GraphOutput = { "Pose" },
			MaskNode = { "Pose" },
			OneShotNode = { "Base", "OneShot" },
			OverNode = { "Base", "Over" },
			SpeedNode = { "Pose" },
			SubtractNode = { "A", "B" },
		}
		local function pinsOf(node)
			local ok, blob = pcall(host.rawGet, node, "InputPinData")
			local list = {}
			if not ok or type(blob) ~= "string" or #blob < 8 then
				return list
			end
			pcall(function()
				local _, count, at = string.unpack("<I4I4", blob)
				for _ = 1, count do
					local name
					name, at = string.unpack("<s4", blob, at)
					table.insert(list, name)
				end
			end)
			return list
		end
		local function store(node, list)
			local out = { string.pack("<I4I4", 1, #list) }
			for _, name in list do
				table.insert(out, string.pack("<s4", name))
			end
			host.rawSet(node, "InputPinData", table.concat(out))
			if host.replicate then
				host.replicate(node, "InputPinData")
			end
			event(node, "InputPinsChanged"):fire()
		end
		host.property("AnimationNodeDefinition", "InputPinsChanged", function(node)
			return event(node, "InputPinsChanged")
		end)
		method("AnimationNodeDefinition", "GetOrderedInputPinNames", pinsOf)
		method("AnimationNodeDefinition", "AddInputPin", function(node, pin)
			pin = text(pin, 1, 2)
			local list = pinsOf(node)
			table.insert(list, pin)
			store(node, list)
		end)
		-- Fires InputPinsChanged even when no pin has the name, as Studio does.
		method("AnimationNodeDefinition", "RemoveInputPin", function(node, pin)
			pin = text(pin, 1, 2)
			local list = pinsOf(node)
			local at = table.find(list, pin)
			if at then
				table.remove(list, at)
			end
			store(node, list)
		end)
		-- An array holding anything but strings changes nothing, and raises nothing.
		method("AnimationNodeDefinition", "SetOrderedInputPinNames", function(node, pins)
			if pins == nil then
				error("Argument 1 missing or nil", 2)
			elseif type(pins) ~= "table" then
				error(`Unable to cast {typeof(pins)} to Array`, 2)
			end
			for _, pin in pins do
				if type(pin) ~= "string" then
					return
				end
			end
			store(node, table.move(pins, 1, #pins, 1, {}))
		end)
		local types = {}
		local previous = host.deviceWrite
		function host.deviceWrite(o, k, v)
			if k == "NodeType" and o.ClassName == "AnimationNodeDefinition" then
				types[o] = o.NodeType
			end
			return previous(o, k, v)
		end
		local after = host.afterWrite.NodeType
		host.afterWrite.NodeType = function(node, ...)
			if after then
				after(node, ...)
			end
			local old = types[node]
			types[node] = nil
			if old ~= nil and old ~= node.NodeType then
				store(node, FIXED[node.NodeType.Name] or {})
			end
		end
	end
end
