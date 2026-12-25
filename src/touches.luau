-- A part that something listens to the touches of holds a TouchTransmitter named
-- TouchInterest, on the side that listens. It goes when the last connection does, and
-- when a script destroys it first, the part hears no more touches until everything has
-- disconnected or CanTouch was off for a while.
return function(host, env)
	-- [part] = how many listen, and [part] = its transmitter, or false once destroyed.
	local counts = setmetatable({}, { __mode = "k" })
	local transmitters = setmetatable({}, { __mode = "k" })
	local function show(part)
		local t = transmitters[part]
		if counts[part] and part.CanTouch then
			if not t and not host.isDestroyed(part) then
				t = Instance.new("TouchTransmitter")
				t.Name = "TouchInterest"
				transmitters[part] = t
				t.Parent = part
			end
		else
			transmitters[part] = nil
			if t then
				t:Destroy()
			end
		end
	end
	function host.listen(part, by)
		local was = counts[part] or 0
		counts[part] = if was + by > 0 then was + by else nil
		if (was == 0) ~= (counts[part] == nil) then
			show(part)
		end
	end
	host.afterWrite.CanTouch = function(part)
		if counts[part] and part.CanTouch ~= (transmitters[part] ~= nil) then
			show(part)
		end
	end
	-- Counts the connections of a part's Touched or TouchEnded.
	function host.countListeners(part, event)
		if not rawget(event, "counted") then
			-- Held weakly, or the part would never leave memory.
			local of = setmetatable({ part }, { __mode = "v" })
			event.counted = function(by)
				if of[1] then
					host.listen(of[1], by)
				end
			end
		end
	end
	function host.listened(part)
		return counts[part] ~= nil
	end
	function host.deaf(part)
		return transmitters[part] == false
	end
	function host.transmitterGone(t, part)
		if transmitters[part] == t then
			transmitters[part] = false
		end
	end
	-- Transmitters are not cloned, but a client gets a copy of the server's.
	local clone = host.clone
	host.cloneWhole = clone
	function host.clone(o, ...)
		-- Studio does not copy players.
		if o and o.ClassName == "Player" then
			return nil
		end
		if o and (o.ClassName == "TouchTransmitter" or o.ClassName == "InputObject") then
			return nil
		end
		local copy = clone(o, ...)
		if copy and next(transmitters) then
			local t = copy:FindFirstChildWhichIsA("TouchTransmitter", true)
			while t do
				t:Destroy()
				t = copy:FindFirstChildWhichIsA("TouchTransmitter", true)
			end
		end
		return copy
	end
end
