-- Terrain water holding up and slowing loose bodies, fitted to a Studio 0.751
-- playtest on 2026-12-22: boxes of five sizes, a ball and a cylinder, at densities
-- from 0.1 to 7.8, sinking, rising, sliding, spinning, splashing and floating, then
-- wedges, trusses, welded parts and pushed hulls.
--
-- Water has a density of 1, so a part is lifted by the weight of the water it
-- displaces. Drag along each of the part's axes is 11.4 times the area it shows that
-- way, times the speed of its center along the axis and the share of it under water.
-- Both act at the middle of its volume under the surface, so water does not slow a
-- part's own spin, and a floating box that slides rolls over. A part that collides
-- with nothing (CanCollide off) feels neither. Massless and EnableFluidForces do not
-- matter. In Studio a loose wedge under water also turns over as it rises, from a lift
-- slightly off its middle, which is not simulated.
return function(host, env, surface)
	local V = Vector3.new
	local DRAG = 11.4

	-- A shape's triangles facing outward, with its volume and the area it shows along
	-- each axis, for a part of that size.
	local solids = {}
	local function solidOf(part)
		local triangles, size = surface(part)
		local s = solids[part]
		if s and s.triangles == triangles and s.size == size then
			return s
		end
		-- A point inside: every shape is convex.
		local inside = Vector3.zero
		for _, t in triangles do
			inside += (t[1] + t[2] + t[3]) * size / (3 * #triangles)
		end
		local list, volume, moment, x, y, z = {}, 0, Vector3.zero, 0, 0, 0
		for _, t in triangles do
			local a, b, c = t[1] * size, t[2] * size, t[3] * size
			local cross = (b - a):Cross(c - a)
			if cross:Dot(a - inside) < 0 then
				b, c, cross = c, b, -cross
			end
			volume += cross:Dot(a) / 6
			moment += (a + b + c) * (cross:Dot(a) / 24)
			x, y, z = x + math.abs(cross.X) / 4, y + math.abs(cross.Y) / 4, z + math.abs(cross.Z) / 4
			table.insert(list, { a, b, c })
		end
		-- Round parts are drawn with flat faces, and a mesh or union with its box, so
		-- the part's own volume scales them.
		local whole = host.ownMass(part) / part.CurrentPhysicalProperties.Density
		local scale = (whole / volume) ^ (2 / 3)
		if part:IsA("Part") and part.Shape == Enum.PartType.Wedge or part.ClassName == "WedgePart" then
			scale /= 2
		elseif part:IsA("Part") and part.Shape == Enum.PartType.CornerWedge or part.ClassName == "CornerWedgePart" then
			-- A wedge's drag is its share of its box's, as measured.
			scale /= 3
		end
		local flat = volume
		moment, volume, x, y, z = moment / volume, whole, x * scale, y * scale, z * scale
		s = { triangles = triangles, size = size, list = list, volume = volume, area = V(x, y, z), center = moment, flat = flat, reach = size.Magnitude / 2 }
		solids[part] = s
		return s
	end

	-- The share of a part under a level surface, and the middle of that volume.
	-- Tetrahedra from a point on the surface to each clipped face add up to the volume
	-- below, since the face the cut leaves lies in the surface itself.
	local function below(s, cf, level)
		local o = V(cf.X, level, cf.Z)
		local volume, moment = 0, Vector3.zero
		local function add(a, b, c)
			local v = a:Dot(b:Cross(c)) / 6
			volume += v
			moment += (a + b + c) * (v / 4)
		end
		for _, t in s.list do
			local points, n = {}, 0
			local last = cf * t[3] - o
			for i = 1, 3 do
				local p = cf * t[i] - o
				if (p.Y <= 0) ~= (last.Y <= 0) then
					n += 1
					points[n] = last:Lerp(p, last.Y / (last.Y - p.Y))
				end
				if p.Y <= 0 then
					n += 1
					points[n] = p
				end
				last = p
			end
			for i = 3, n do
				add(points[1], points[i - 1], points[i])
			end
		end
		if volume <= s.flat * 1e-9 then
			return 0, cf.Position
		end
		return math.min(volume / s.flat, 1), o + moment / volume
	end

	-- The share of a part in terrain water and the middle of that volume, with the part
	-- moved if asked. The surface
	-- is level across the part, at the top of the highest water it touches.
	function host.submerged(part, moved)
		if not host.hasWater then
			return 0, part.Position
		end
		local cf, s = part.CFrame, solidOf(part)
		if moved then
			cf += moved
		end
		local level = host.waterLevel(cf, s.size)
		if not level then
			return 0, cf.Position
		elseif level >= cf.Y + s.reach then
			return 1, cf * s.center
		end
		return below(s, cf, level)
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
		local gravity, live = world.Gravity, {}
		for _, body in host.dyn.list() do
			local root = body.parts[1]
			for _, p in body.parts do
				live[p] = true
			end
			if body.asleep and quiet then
				continue
			end
			local mass, v, w = host.dyn.body(root)
			-- The lift holds for the whole step, so it is the one halfway through it. Taken
			-- at the start it would feed the bobbing of light parts.
			local moved = v * (dt / 2)
			local center = root.CFrame * body.com + moved
			local lift, torque, wet, total = Vector3.zero, Vector3.zero, {}, 0
			for _, p in body.parts do
				local share, at = 0, nil
				if p.CanCollide then
					share, at = host.submerged(p, moved)
				end
				if share > 0 then
					local s = solidOf(p)
					local up = Vector3.yAxis * (s.volume * share * gravity)
					lift += up
					torque += (at - center):Cross(up)
					local rate = s.area * (DRAG * share * dt / mass)
					local most = math.max(rate.X, rate.Y, rate.Z)
					total += most
					table.insert(wet, { cf = p.CFrame, at = at - center, rate = rate, most = most })
				end
			end
			if wet[1] then
				-- The drag is what is left of the speed after the step's pull, so a light
				-- part slows to the speed where the water holds it, and never past it.
				local free = v + (lift / mass - Vector3.yAxis * gravity) * dt
				local push = Vector3.zero
				for _, d in wet do
					local u = d.cf:VectorToObjectSpace(free + w:Cross(d.cf.Position + moved - center))
					local k, others = d.rate, 1 + total - d.most
					local slow = d.cf:VectorToWorldSpace(
						V(u.X * k.X / (others + k.X), u.Y * k.Y / (others + k.Y), u.Z * k.Z / (others + k.Z))
					) * (-mass / dt)
					push += slow
					torque += d.at:Cross(slow)
				end
				host.dyn.blow(body, lift + push, torque, quiet)
			elseif body.asleep then
				-- Any force wakes a body; its weight does the rest.
				host.dyn.blow(body, Vector3.yAxis * -1e-6, Vector3.zero, false)
			end
		end
		for p in solids do
			if not live[p] then
				solids[p] = nil
			end
		end
	end)
end
