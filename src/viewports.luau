-- The view a ViewportFrame draws. It keeps one of its own, from the origin and 70 degrees
-- high at first, which follows its CurrentCamera. That view is what is saved, cloned and
-- sent to clients: the CurrentCamera is not.
return function(host)
	local WIDE = math.rad(70)
	-- The frames each camera is the CurrentCamera of.
	local frames = host.byObject()
	local any = false
	local function keep(frame, at, high)
		for key, value in { CameraCFrame = at, CameraFieldOfView = high } do
			local before = host.rawGet(frame, key)
			if before ~= value and (type(value) ~= "number" or math.abs(before - value) > 1e-6) then
				host.rawSet(frame, key, value)
				if host.replicate and not host.contextOf(frame) then
					host.replicate(frame, key)
				end
			end
		end
	end
	local function look(frame, camera)
		keep(frame, camera.CFrame, math.rad(camera.FieldOfView))
	end
	local after = host.afterWrite.CurrentCamera
	host.afterWrite.CurrentCamera = function(o, camera, ...)
		if after then
			after(o, camera, ...)
		end
		if o.ClassName ~= "ViewportFrame" then
			return
		end
		for other, list in if any then host.eachKept(frames) else {} do
			if list[o] and other ~= camera then
				list[o] = nil
				host.keep(frames, other, if next(list) then list else nil)
			end
		end
		if camera then
			any = true
			local list = frames[camera] or {}
			list[o] = true
			host.keep(frames, camera, list)
			look(o, camera)
		else
			keep(o, CFrame.identity, WIDE)
		end
	end
	host.watchChanges(function(o)
		local list = any and frames[o]
		if list then
			for frame in list do
				look(frame, o)
			end
		end
	end)
	-- A clone has no CurrentCamera, but the same view.
	local clone = host.clone
	function host.clone(...)
		local copy = clone(...)
		if any and copy then
			if copy.ClassName == "ViewportFrame" then
				host.rawSet(copy, "CurrentCamera", nil)
			end
			for _, o in copy:GetDescendants() do
				if o.ClassName == "ViewportFrame" then
					host.rawSet(o, "CurrentCamera", nil)
				end
			end
		end
		return copy
	end
	-- Gives a client's copy of a frame the view the server's has.
	function host.sameView(frame, copy)
		for _, key in { "CameraCFrame", "CameraFieldOfView" } do
			host.rawSet(copy, key, host.rawGet(frame, key))
		end
	end
	-- Where a frame is seen from, and how many degrees high.
	function host.frameView(frame)
		local camera = host.refValue(frame, "CurrentCamera")
		if camera then
			return camera.CFrame, camera.FieldOfView
		end
		return host.rawGet(frame, "CameraCFrame") or CFrame.identity, math.deg(host.rawGet(frame, "CameraFieldOfView") or WIDE)
	end
end
