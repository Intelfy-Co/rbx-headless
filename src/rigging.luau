-- Selection boxes, handles and the other adornments as a camera sees them, for
-- src/scene.rs. Measured on Studio's pictures: they have their plain color whatever the
-- light, but fog and exposure change it. Those that are AlwaysOnTop are drawn on the
-- finished picture by ZIndex, from 0 on. src/adornments.luau is how the mouse meets them.
return function(host)
	local V, C = Vector3.new, CFrame.new
	local S = Enum.AdornShading
	local TURN = CFrame.fromMatrix(Vector3.zero, Vector3.zAxis, Vector3.yAxis, -Vector3.xAxis)
	local GLOWS = { 4, 4, 4 }
	local function numbers(v)
		return { v.X, v.Y, v.Z }
	end
	local function look(color, clear, more)
		local out = {
			color = { color.R * 255, color.G * 255, color.B * 255 },
			part = { 1, 1, 1 },
			clear = math.clamp(clear, 0, 1),
			flat = true,
			loose = true,
		}
		for k, v in more or {} do
			out[k] = v
		end
		return out
	end

	return function(scene, list, world, camera, scale, packed, seen)
		local eye = camera.CFrame.Position
		local function place(cf)
			return { cf.X, cf.Y, cf.Z, select(4, cf:GetComponents()) }
		end
		local function shape(kind, size, at, own)
			scene:shape(kind, numbers(size), place(at), own)
		end
		local function mesh(triangles, at, own)
			if #triangles > 0 then
				scene:mesh(packed(triangles, true), { 1, 1, 1 }, place(at), own)
			end
		end
		-- Four corners that go around the side they face.
		local function quad(out, a, b, c, d, n)
			table.insert(out, { p = { a, b, c }, n = n and { n[1], n[2], n[3] } })
			table.insert(out, { p = { a, c, d }, n = n and { n[1], n[3], n[4] } })
		end
		-- What is around the Z axis: `rings` are its radius and place on that, from +Z on.
		local function turned(rings, sides, from, whole)
			local out = {}
			local step = whole / sides
			for i = 0, sides - 1 do
				local a, b = from + i * step, from + (i + 1) * step
				local p, q = V(math.cos(a), math.sin(a), 0), V(math.cos(b), math.sin(b), 0)
				for k = 2, #rings do
					local r, s = rings[k - 1], rings[k]
					local up, down = V(0, 0, r[2]), V(0, 0, s[2])
					local lean = (r[1] - s[1]) / math.max(r[2] - s[2], 1e-6)
					local n, m = p + V(0, 0, -lean), q + V(0, 0, -lean)
					if r[2] == s[2] then
						-- Flat, toward +Z when it goes outward.
						local face = V(0, 0, if s[1] > r[1] then 1 else -1)
						quad(out, up + p * r[1], up + p * s[1], up + q * s[1], up + q * r[1], { face, face, face, face })
					elseif r[2] > s[2] then
						quad(out, up + p * r[1], down + p * s[1], down + q * s[1], up + q * r[1], { n, n, m, m })
					else
						-- The inside of a tube.
						quad(out, up + p * r[1], down + p * s[1], down + q * s[1], up + q * r[1], { -p, -p, -q, -q })
					end
				end
			end
			return out
		end
		-- A ball of radius 1, rounder than a part is.
		local function globe()
			local rings = {}
			for i = 0, 12 do
				local a = i / 12 * math.pi
				table.insert(rings, { math.sin(a), math.cos(a) })
			end
			local out = turned(rings, 24, 0, 2 * math.pi)
			for _, t in out do
				t.n = table.clone(t.p)
			end
			return out
		end
		-- A rod with flat ends.
		local function bar(r, long)
			return turned({ { 0, 0 }, { r, 0 }, { r, -long }, { 0, -long } }, 24, 0, 2 * math.pi)
		end
		-- A rod as wide on the picture all along, in pixels.
		local function rod(from, to, wide, own)
			if (to - from).Magnitude < 1e-6 then
				return
			end
			local high = 2 * math.tan(math.rad(camera.FieldOfView) / 2) / scale.high
			local ahead = camera.CFrame.LookVector
			-- Only what is in front of the camera.
			local a, b = (from - eye):Dot(ahead), (to - eye):Dot(ahead)
			if a < 0.1 and b < 0.1 then
				return
			elseif a < 0.1 then
				from = from:Lerp(to, (0.1 - a) / (b - a))
				a = 0.1
			elseif b < 0.1 then
				to = to:Lerp(from, (0.1 - b) / (a - b))
				b = 0.1
			end
			local long = (to - from).Magnitude
			local r, s = wide / 2 * high * a, wide / 2 * high * b
			mesh(turned({ { 0, 0 }, { r, 0 }, { s, -long }, { 0, -long } }, 12, 0, 2 * math.pi), CFrame.lookAlong(from, (to - from).Unit), own)
		end
		-- Bars along the edges of a box, or of one of its sides. Those too
		-- thin for how far away they are become lines, whatever the FieldOfView.
		local function edges(at, size, half, own, side)
			local thin = half < 0.00072 * (at.Position - eye).Magnitude
			for axis = 1, 3 do
				local along = numbers(size)
				local u, v = axis % 3 + 1, (axis + 1) % 3 + 1
				for _, a in { -1, 1 } do
					for _, b in { -1, 1 } do
						local mid = { 0, 0, 0 }
						mid[u], mid[v] = a * along[u] / 2, b * along[v] / 2
						local p = V(mid[1], mid[2], mid[3])
						if side and p:Dot(side) < numbers(size)[if side.X ~= 0 then 1 elseif side.Y ~= 0 then 2 else 3] / 2 - 1e-6 then
							continue
						end
						local big = { 2 * half, 2 * half, 2 * half }
						big[axis] += along[axis]
						if thin then
							local off = { 0, 0, 0 }
							off[axis] = along[axis] / 2
							local out = V(off[1], off[2], off[3])
							rod(at * (p - out), at * (p + out), 1, own)
							continue
						end
						shape("Block", V(big[1], big[2], big[3]), at * C(p), own)
					end
				end
			end
		end
		local function base(on)
			if on:IsA("Terrain") then
				return CFrame.identity, Vector3.zero
			elseif on:IsA("BasePart") then
				return on.CFrame, on.Size
			elseif on:IsA("Model") then
				return on:GetBoundingBox()
			end
			return nil
		end
		local DRAW = {}
		function DRAW.SelectionBox(o, at, size)
			if o.Transparency < 1 then
				edges(at, size, o.LineThickness, look(o.Color3, o.Transparency))
			end
			if o.SurfaceTransparency < 1 then
				shape("Block", size + Vector3.one * 0.002, at, look(o.SurfaceColor3, o.SurfaceTransparency))
			end
		end
		function DRAW.SurfaceSelection(o, at, size)
			-- Its Transparency changes nothing.
			edges(at, size, 0.2, look(o.Color3, 0), Vector3.fromNormalId(o.TargetSurface))
		end
		function DRAW.SelectionSphere(o, at, size)
			-- It glows, but for what of it faces the camera.
			local r = math.min(size.X, size.Y, size.Z) / 2 + 0.2
			local own = look(o.Color3, math.max(o.Transparency, 0.001), { part = GLOWS, bright = true, double = true, rim = 0.91 })
			scene:mesh(packed(globe(), true), { r, r, r }, place(at), own)
		end
		function DRAW.BoxHandleAdornment(o, at, _, own)
			shape("Block", o.Size, at, own)
		end
		function DRAW.SphereHandleAdornment(o, at, _, own)
			shape("Ball", Vector3.one * 2 * o.Radius, at, own)
		end
		function DRAW.CylinderHandleAdornment(o, at, _, own)
			local h, r, hole = o.Height, o.Radius, math.clamp(o.InnerRadius, 0, o.Radius)
			local whole = math.rad(math.clamp(o.Angle, 0, 360))
			if hole == 0 and whole >= 2 * math.pi then
				shape("Cylinder", V(h, 2 * r, 2 * r), at * TURN, own)
				return
			end
			-- One that isn't whole takes no notice of Shading.
			own.flat = true
			local rings = { { hole, h / 2 }, { r, h / 2 }, { r, -h / 2 }, { hole, -h / 2 } }
			if hole > 0 then
				table.insert(rings, { hole, h / 2 })
			end
			local list = turned(rings, math.max(math.ceil(whole / (2 * math.pi) * 24), 1), 0, whole)
			if whole < 2 * math.pi then
				for i, a in { 0, whole } do
					local out = V(math.cos(a), math.sin(a), 0)
					local up = V(0, 0, h / 2)
					local p, q, s, t = out * hole + up, out * hole - up, out * r - up, out * r + up
					if i == 1 then
						quad(list, p, q, s, t)
					else
						quad(list, p, t, s, q)
					end
				end
			end
			mesh(list, at, own)
		end
		function DRAW.ConeHandleAdornment(o, at, _, own)
			local rings = { { 0, 0 }, { o.Radius, 0 }, { 0, -o.Height } }
			if o.Hollow then
				table.remove(rings, 1)
				own.double = true
			end
			mesh(turned(rings, 24, 0, 2 * math.pi), at, own)
		end
		function DRAW.PyramidHandleAdornment(o, at, _, own)
			local n = math.max(o.Sides, 3)
			local inner = if n % 2 == 0 then o.Size / 2 else o.Size / (1 + 1 / math.cos(math.pi / n))
			local step = 2 * math.pi / n
			local r = inner / math.cos(math.pi / n)
			local list = turned({ { 0, 0 }, { r, 0 }, { 0, -o.Height } }, n, -math.pi / 2 - step / 2, 2 * math.pi)
			-- Each side is flat.
			for _, t in list do
				t.n = nil
			end
			mesh(list, at, own)
		end
		function DRAW.LineHandleAdornment(o, at, _, own)
			rod(at.Position, at * V(0, 0, -o.Length), 0.6 * o.Thickness * scale.dense, own)
		end
		function DRAW.WireframeHandleAdornment(o, at, _, own)
			local drawn = host.wires(o)
			local by = o.Scale
			for _, line in drawn.Lines do
				-- Studio shows none that is thicker.
				if line.Thickness == 1 and line.Transparency < 1 then
					local mine = table.clone(own)
					mine.color = numbers(V(line.Color3.R, line.Color3.G, line.Color3.B) * 255)
					mine.clear = line.Transparency
					rod(at * (line.From * by), at * (line.To * by), 1, mine)
				end
			end
		end
		function DRAW.ImageHandleAdornment(o, at, _, own)
			local picture = host.pictureOf(o.ImageContent, seen, {}, 1, true)
			if not picture then
				return
			end
			-- It is seen from where its front is.
			own.papers = { { picture = picture, faces = 63, tint = { o.Color3.R, o.Color3.G, o.Color3.B }, clear = 0, skin = true } }
			own.clear = math.max(own.clear, 0.001)
			own.double = o.DoubleSided
			local x, y = o.Size.X / 2, o.Size.Y / 2
			local a, b, c, d = V(x, y, 0), V(x, -y, 0), V(-x, -y, 0), V(-x, y, 0)
			local p, q, r, s = Vector2.new(0, 0), Vector2.new(0, 1), Vector2.new(1, 1), Vector2.new(1, 0)
			mesh({ { p = { a, b, c }, uv = { p, q, r } }, { p = { a, c, d }, uv = { p, r, s } } }, at, own)
		end
		-- Handles are see-through, and lit.
		local function handle(o, color, shows)
			return look(color or o.Color3, 1 - (shows or 0.64) * (1 - o.Transparency), { handle = true })
		end
		local function ball(o, at, color)
			local r = math.max(if color then 0.5 else 0.46, 0.0163 * (at - eye).Magnitude)
			shape("Ball", Vector3.one * 2 * r, C(at), handle(o, color))
		end
		function DRAW.Handles(o, at, size)
			for _, face in Enum.NormalId:GetEnumItems() do
				if not o.Faces[face.Name] then
					continue
				end
				local normal = Vector3.fromNormalId(face)
				local way = at:VectorToWorldSpace(normal)
				local from = at.Position + way * math.abs((normal * size / 2):Dot(normal))
				if o.Style == Enum.HandlesStyle.Movement then
					local far = (from - eye).Magnitude
					local long, own = 0.183 * far, handle(o)
					local tip = 0.045 * far
					from += way * 0.5
					local cf = CFrame.lookAlong(from, way)
					mesh(bar(0.0035 * far, long - tip), cf, own)
					mesh(turned({ { 0, tip - long }, { 0.0101 * far, tip - long }, { 0, -long } }, 24, 0, 2 * math.pi), cf, own)
				else
					ball(o, from + way * 2)
				end
			end
		end
		local ARCS = {
			{ "X", Vector3.xAxis, Vector3.zAxis, Color3.new(1, 0, 0) },
			{ "Y", Vector3.yAxis, Vector3.xAxis, Color3.new(0, 1, 0) },
			{ "Z", Vector3.zAxis, Vector3.yAxis, Color3.new(0, 0, 1) },
		}
		function DRAW.ArcHandles(o, at, size)
			local reach = size.Magnitude / 2 + 2
			for _, arc in ARCS do
				if not o.Axes[arc[1]] then
					continue
				end
				local own = handle(o, arc[4], 0.35)
				local a, b = at:VectorToWorldSpace(arc[3]) * reach, at:VectorToWorldSpace(arc[2]:Cross(arc[3])) * reach
				for i = 0, 31 do
					local p, q = i / 32 * 2 * math.pi, (i + 1) / 32 * 2 * math.pi
					local from, to = at.Position + a * math.cos(p) + b * math.sin(p), at.Position + a * math.cos(q) + b * math.sin(q)
					mesh(bar(0.0011 * (from - eye).Magnitude, (to - from).Magnitude), CFrame.lookAlong(from, to - from), own)
				end
				ball(o, at.Position + a, arc[4])
				ball(o, at.Position - a, arc[4])
			end
		end
		for _, o in list do
			local draw = DRAW[o.ClassName]
			if not draw or not o.Visible or o.Transparency >= 1 and not o:IsA("SelectionBox") then
				continue
			end
			local on = o.Adornee
			if not on or not on:IsDescendantOf(world) then
				continue
			end
			local at, size = base(on)
			if not at then
				continue
			end
			local own
			if o:IsA("HandleAdornment") then
				at = at * C(o.SizeRelativeOffset * size / 2) * o.CFrame
				own = look(o.Color3, o.Transparency)
				local ok, shading = pcall(function()
					return o.Shading
				end)
				shading = if ok then shading else S.Default
				local lit = shading == S.Shaded or shading == S.XRayShaded
				local ghost = shading == S.XRay or shading == S.XRayShaded
				if o.AlwaysOnTop and not ghost then
					if lit or o.ZIndex < 0 or not scale.shown then
						continue
					end
					own.over = o.ZIndex
				else
					own.flat = not lit
					if shading == S.AlwaysOnTop then
						own.part, own.bright = GLOWS, true
					end
				end
				own.ghost = ghost
				own.double = ok and o.DoubleSided or false
			end
			draw(o, at, size, own)
		end
	end
end
