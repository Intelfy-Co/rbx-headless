-- Terrain water holding up and slowing loose bodies, by what terrain.rs says of each part.
-- A part that collides with nothing (CanCollide off) feels neither. Massless and
-- EnableFluidForces do not matter.
return function(host, env)
	local PIECES = 4
	local SHAPES = {
		[Enum.PartType.Ball] = 1,
		[Enum.PartType.Cylinder] = 2,
		[Enum.PartType.Wedge] = 3,
		[Enum.PartType.CornerWedge] = 4,
	}
	-- A mesh and a union count as their boxes, with the volume that they have.
	function host.soakShape(part)
		local class = part.ClassName
		return if class == "Part"
			then SHAPES[part.Shape] or 0
			elseif class == "WedgePart" then 3
			elseif class == "CornerWedgePart" then 4
			else 0
	end
	local volumes = setmetatable({}, { __mode = "k" })
	function host.volumeOf(part)
		local mass, last = host.ownMass(part), volumes[part]
		if not last or last.mass ~= mass then
			last = { mass = mass, volume = mass / part.CurrentPhysicalProperties.Density }
			volumes[part] = last
		end
		return last.volume
	end

	-- How a part lies in terrain water, with the part moved if asked and for a speed: the
	-- share of it under water, the middle of what lifts it, its drag along each axis, and
	-- the points where that acts.
	function host.submerged(part, moved, v)
		if not host.hasWater then
			return 0
		end
		local share, at, drag, ax, ay, az = host.ground().soak(part.CFrame, part.Size, host.soakShape(part), moved, v)
		return share or 0, at, drag, ax, ay, az
	end

	-- Edited terrain wakes what the water held up.
	local stirred = false
	function host.stirWater()
		stirred = true
		if host.dyn.wake then
			host.dyn.wake()
		end
	end
	table.insert(host.dyn.actuators, function(dt)
		local quiet = not stirred
		stirred = false
		if not host.hasWater then
			return
		end
		local world = env.workspace
		local gravity = world.Gravity
		for _, body in host.dyn.list() do
			local root = body.parts[1]
			if body.asleep and quiet then
				continue
			end
			-- It floats in the water that its owner has.
			host.look(body.view or 0)
			local mass, v, w = host.dyn.body(root)
			local center = root.CFrame * body.com
			local force, torque = Vector3.zero, Vector3.zero
			local wet, partly, pieces, lift, turn
			-- Studio takes a frame in pieces, each with the water's force at its start. A
			-- part so light that the drag would throw it back slows to what the water leaves
			-- it instead.
			local piece, moved = dt / PIECES, Vector3.zero
			for i = 1, PIECES do
				if i == 1 or partly then
					pieces, partly, lift, turn = {}, false, Vector3.zero, Vector3.zero
					for _, p in body.parts do
						if not p.CanCollide then
							continue
						end
						local share, at, drag, ax, ay, az = host.submerged(p, moved, v)
						if share > 0 then
							local cf, middle = p.CFrame, center + moved
							local up = Vector3.yAxis * (host.volumeOf(p) * share * gravity)
							lift += up
							turn += (at - middle):Cross(up)
							partly = partly or share < 1
							table.insert(pieces, {
								x = cf.XVector,
								y = cf.YVector,
								z = cf.ZVector,
								ax = ax - middle,
								ay = ay - middle,
								az = az - middle,
								spin = w:Cross(cf.Position - center),
								drag = drag,
							})
						end
					end
				end
				wet = wet or pieces[1] ~= nil
				local most = 0
				for _, d in pieces do
					most += math.max(d.drag.X, d.drag.Y, d.drag.Z)
				end
				most *= piece / mass
				local kept = if most > 0.5 then 1 / (1 + most) else 1
				local u = if most > 0.5 then v + (lift / mass - Vector3.yAxis * gravity) * piece else v
				local push = lift
				torque += turn / PIECES
				for _, d in pieces do
					local k, own = d.drag * -kept, u + d.spin
					local a, b, c = d.x * (own:Dot(d.x) * k.X), d.y * (own:Dot(d.y) * k.Y), d.z * (own:Dot(d.z) * k.Z)
					push += a + b + c
					torque += (d.ax:Cross(a) + d.ay:Cross(b) + d.az:Cross(c)) / PIECES
				end
				v += (push / mass - Vector3.yAxis * gravity) * piece
				moved += v * piece
				force += push / PIECES
			end
			if wet then
				host.dyn.blow(body, force, torque, quiet)
			elseif body.asleep then
				-- Any force wakes a body; its weight does the rest.
				host.dyn.blow(body, Vector3.yAxis * -1e-6, Vector3.zero, false)
			end
		end
	end)
end
