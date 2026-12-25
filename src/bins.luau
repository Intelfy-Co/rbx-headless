-- HopperBins, the tools from before Tool, as measured in Studio on 2026-12-25: each
-- takes a slot in the default backpack, whose number key turns it on and off. Only one
-- of the Script type tells scripts: Selected fires on the client and on the server,
-- each with a Mouse of its own, and Deselected on the client alone. Active changes on
-- the client alone. A script that sets Active, or EquipTool, selects nothing, and the
-- types that once moved, copied and deleted parts do nothing any more.
return function(host)
	for _, name in { "Selected", "Deselected" } do
		host.property("HopperBin", name, function(o)
			return host.event(o, name)
		end)
	end
	-- What a client's backpack has on, and the mouse it gave.
	local bins = {}
	function bins.off(c)
		local on = c.bin
		if not on then
			return
		end
		c.bin = nil
		if on.mouse then
			host.event(on.bin, "Deselected"):fire()
			host.dropToolMouse(on.mouse)
		end
		on.bin.Active = false
	end
	function bins.on(c, bin)
		bins.off(c)
		local on = { bin = bin }
		c.bin = on
		bin.Active = true
		if bin.BinType ~= Enum.BinType.Script then
			return
		end
		local original = host.original(bin)
		on.mouse = host.toolMouse(c.game:GetService("Players").LocalPlayer)
		host.event(bin, "Selected"):fire(on.mouse)
		if original and original ~= bin then
			host.event(original, "Selected"):fire(host.serverMouse())
		end
	end
	-- One that left the backpack is no longer on.
	function bins.forget(c, owned)
		local on = c.bin
		if on and not owned(on.bin.Parent) then
			c.bin = nil
			if on.mouse then
				host.dropToolMouse(on.mouse)
			end
		end
	end
	host.bins = bins
end
