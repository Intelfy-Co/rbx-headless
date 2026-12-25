-- The Status that Studio keeps under a character's Humanoid. A model made from a
-- HumanoidDescription has one from the start. Another R15 Humanoid gets one in the
-- Workspace once it has one of the values that scale its body, and keeps it when it
-- leaves. It is not cloned, and one that a script destroys does not come back.
return function(host)
	local had = host.byObject()
	function host.newStatus(h)
		local status = Instance.new("Status")
		status.Name, status.Archivable = "Status", false
		status.Parent = h
		host.anyStatus = true
	end
	function host.keepStatus(h)
		if had[h] or h.RigType ~= Enum.HumanoidRigType.R15 then
			return
		end
		if not h:FindFirstChildOfClass("Status") then
			local scaled = false
			for _, name in host.SCALES do
				local value = h:FindFirstChild(name)
				scaled = scaled or value ~= nil and value:IsA("NumberValue")
			end
			if not scaled then
				return
			end
			host.newStatus(h)
		end
		host.keep(had, h, true)
	end
end
