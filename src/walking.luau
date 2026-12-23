-- How a humanoid moves, fitted to Studio playtests on 2026-12-22, which step it
-- 240 times a second. It closes 150/240 of the gap to its target velocity each
-- step. On the ground no step gains more than 196.2 times its mass times the
-- friction of floor and root, weighted, over 240, whatever the gravity; in the air
-- the most is 143 studs a second squared. It turns at 8.4 times the angle left,
-- reached with a little lag, and in the air by at most 8 radians a second.
return function(host, parts, terrainParts)
	local V, zero, flat = Vector3.new, Vector3.zero, Vector3.new(1, 0, 1)
	local WALK = { pieces = 4, gain = 150, air = 143, turn = 8.4, lag = 0.7, spin = 8, sense = 2, land = 1, throw = 0.71 }
	-- The mean and the last velocity of a frame that goes from one velocity to another.
	function WALK.toward(from, to, most, dt)
		local piece = dt / WALK.pieces
		local share, cap = math.min(1, WALK.gain * piece), most * piece
		local v, sum = from, zero
		for _ = 1, WALK.pieces do
			local change = (to - v) * share
			v += if change.Magnitude > cap then change.Unit * cap else change
			sum += v
		end
		return sum / WALK.pieces, v
	end
	function WALK.grip(r)
		local part, own = r.floorPart, r.root.CurrentPhysicalProperties
		if not (part and part.Parent) then
			return WALK.air
		end
		local floor = if part.ClassName == "Terrain" then PhysicalProperties.new(r.floor) else part.CurrentPhysicalProperties
		local weight = floor.FrictionWeight + own.FrictionWeight
		local friction = if weight > 0
			then (floor.Friction * floor.FrictionWeight + own.Friction * own.FrictionWeight) / weight
			else 0
		return 196.2 * friction * host.keptMass(r.root)
	end
	-- The horizontal velocity of a floor at a point, its turn about the vertical, and
	-- its upward velocity.
	function WALK.drift(part, at)
		local v, spin = host.surfaceOf(part)
		if spin ~= zero then
			v += spin:Cross(at - part.AssemblyCenterOfMass)
		end
		return v * flat, spin.Y, v.Y
	end
	-- The ground at most `reach` below the feet.
	function WALK.below(h, p, stand, reach)
		local list, own = host.cast(p, V(0, -stand - reach, 0), 0), host.mover(h).Parent
		for i = 1, #list, 3 do
			local part = parts[list[i]]
			if part and (part.CanCollide or terrainParts[list[i]]) and not part:IsDescendantOf(h.Parent) and not (own and part:IsDescendantOf(own)) then
				return part, terrainParts[list[i]] or part.Material
			end
		end
		return nil
	end
	-- One held by an anchored part still tells the floor from the air.
	function WALK.held(h, r, p, stand, dt)
		local S = Enum.HumanoidStateType
		local ground, material = WALK.below(h, p, stand, WALK.sense)
		r.floor = if ground then material else Enum.Material.Air
		r.lost = if ground then 0 else (r.lost or 0) + dt
		if ground then
			return if r.state == S.Freefall then S.Running else nil
		end
		return if r.lost > 0.1 - 1e-6 and (r.state == S.Running or r.state == S.RunningNoPhysics) then S.Freefall else nil
	end
	-- A frame's turn toward a heading, as the new rotation about the vertical axis.
	function WALK.face(r, root, dir, dt, airborne)
		local look = root.CFrame.LookVector
		if (look * flat).Magnitude < 1e-3 then
			return CFrame.lookAt(zero, dir * flat).Rotation
		end
		local left = math.atan2(-dir.X, -dir.Z) - math.atan2(-look.X, -look.Z)
		left = (left + math.pi) % (2 * math.pi) - math.pi
		local piece, speed, turned = dt / WALK.pieces, r.turning or 0, 0
		for _ = 1, WALK.pieces do
			speed += (WALK.turn * (left - turned) - speed) * WALK.lag
			if airborne then
				speed = math.clamp(speed, -WALK.spin, WALK.spin)
			end
			turned += speed * piece
		end
		r.turning = speed
		return CFrame.Angles(0, math.atan2(-look.X, -look.Z) + turned, 0)
	end
	host.walk = WALK
end
