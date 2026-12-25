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
		if was == 0 and by > 0 and host.heardFirst then
			host.heardFirst(part)
		end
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
	-- What a part must not meet, by part, from the joints that keep two apart: ball
	-- sockets, hinges and universal joints, and NoCollisionConstraints. Read again when
	-- one of them comes, goes or joins something else.
	local barred, from = nil, nil
	local PINS = { BallSocketConstraint = true, HingeConstraint = true, UniversalConstraint = true }
	host.watchChanges(function(o, key)
		if barred and (key ~= "Parent" or o.ClassName == "Attachment") then
			barred = nil
		end
	end, { Parent = true, Part0 = true, Part1 = true, Attachment0 = true, Attachment1 = true })
	-- Whether a pin holds two parts together, or with `any` a NoCollisionConstraint too.
	function host.keptApart(a, b, any)
		local list = host.joinList()
		if not barred or from ~= list then
			barred, from = {}, list
			for _, j in list do
				local class = j.ClassName
				local x, y
				if PINS[class] then
					x, y = host.attachmentPart(j.Attachment0), host.attachmentPart(j.Attachment1)
				elseif class == "NoCollisionConstraint" or host.hinges.kinds[class] then
					x, y = j.Part0, j.Part1
				end
				if x and y then
					for one, other in { [x] = y, [y] = x } do
						barred[one] = barred[one] or {}
						table.insert(barred[one], { j = j, other = other })
					end
				end
			end
		end
		a, b = host.original(a) or a, host.original(b) or b
		for _, e in barred[a] or {} do
			if e.other == b and e.j.Enabled and (any or e.j.ClassName ~= "NoCollisionConstraint") then
				return true
			end
		end
		return false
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
