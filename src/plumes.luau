-- Beams, Trails and particles as a camera sees them, for src/scene.rs: flat pieces of four
-- corners, each with its place, its color, how much of it shows and its place on the picture.
return function(host, env)
	local headless = env.headless
	local function along(keys, t)
		return host.sparks.along(keys, t)
	end
	local seen = {}
	-- The picture of a beam or a trail, which is plain if it has none or it is missing.
	local function pictureOf(o)
		local content = o.TextureContent
		if content.SourceType == Enum.ContentSourceType.None then
			return nil
		end
		return (host.pictureOf(content, seen, {}, 1, true))
	end
	-- A strip between two sides. `at(i)` gives a place in the middle of it, which way its
	-- first side is, half its width, its color, how much of it shows and how far along the
	-- picture it is.
	local function strip(n, at)
		local out, size = table.create(n * 36), 0
		local function corner(p, c, shows, u, v)
			for _, x in { p.X, p.Y, p.Z, c.R, c.G, c.B, shows, u, v } do
				size += 1
				out[size] = x
			end
		end
		local p, side, half, c, shows, v = at(0)
		for i = 1, n do
			local p2, side2, half2, c2, shows2, v2 = at(i)
			-- It is folded from the end of this side to the start of the other.
			corner(p - side * half, c, shows, 1, v)
			corner(p2 - side2 * half2, c2, shows2, 1, v2)
			corner(p2 + side2 * half2, c2, shows2, 0, v2)
			corner(p + side * half, c, shows, 0, v)
			p, side, half, c, shows, v = p2, side2, half2, c2, shows2, v2
		end
		return out
	end
	local function look(o, picture, far, wraps)
		return {
			color = { 255, 255, 255 },
			part = { 1, 1, 1 },
			clear = 0.001,
			double = true,
			influence = o.LightInfluence,
			glow = o.Brightness,
			adds = o.LightEmission,
			far = far,
			wraps = wraps,
			papers = picture and { { picture = picture, faces = 1, tint = { 1, 1, 1 }, clear = 0, skin = true } },
		}
	end
	local function unit(v, other)
		return if v.Magnitude > 1e-6 then v.Unit else other
	end

	local function beam(scene, world, eye, back, b)
		local a0, a1 = b.Attachment0, b.Attachment1
		if not (b.Enabled and a0 and a1 and a0:IsDescendantOf(world) and a1:IsDescendantOf(world)) then
			return
		end
		local picture = pictureOf(b)
		local f0, f1 = a0.WorldCFrame, a1.WorldCFrame
		local p0, p3 = f0.Position, f1.Position
		if (p3 - p0).Magnitude < 1e-3 then
			return
		end
		local p1, p2 = p0 + f0.XVector * b.CurveSize0, p3 - f1.XVector * b.CurveSize1
		local n = math.clamp(b.Segments, 1, 1000)
		local function place(t)
			local s = 1 - t
			return p0 * s ^ 3 + p1 * (3 * s * s * t) + p2 * (3 * s * t * t) + p3 * t ^ 3
		end
		-- Its corners are as far apart from each other along it.
		local fine = math.max(n * 8, 64)
		local spots, far, long = { [0] = p0 }, { [0] = 0 }, 0
		for i = 1, fine do
			spots[i] = place(i / fine)
			long += (spots[i] - spots[i - 1]).Magnitude
			far[i] = long
		end
		local at = 1
		local function reach(t)
			local want = t * long
			while at < fine and far[at] < want do
				at += 1
			end
			local step = far[at] - far[at - 1]
			return spots[at - 1]:Lerp(spots[at], if step > 0 then math.clamp((want - far[at - 1]) / step, 0, 1) else 1)
		end
		local way = (p3 - p0).Unit
		local each = b.TextureLength
		local repeats = if b.TextureMode == Enum.TextureMode.Stretch then each / long else 1 / math.max(each, 1e-3)
		local offset = headless.textureOffset(b)
		local colors, clears = b.Color.Keypoints, b.Transparency.Keypoints
		local shows = 1 - math.clamp(b.LocalTransparencyModifier, 0, 1)
		scene:flame(
			strip(n, function(i)
				local t = i / n
				local p = reach(t)
				local side = if b.FaceCamera
					then unit((eye - p):Cross(way), Vector3.yAxis)
					else unit(f0.YVector:Lerp(f1.YVector, t), Vector3.yAxis)
				return p + back * b.ZOffset,
					side,
					(b.Width0 + (b.Width1 - b.Width0) * t) / 2,
					along(colors, t),
					(1 - along(clears, t)) * shows,
					t * long * repeats + offset
			end),
			look(b, picture, (eye - (p0 + p3) / 2).Magnitude - b.ZOffset, true)
		)
	end

	-- A trail's color, how much of it shows and its width go by how long ago each place was
	-- laid. Its picture starts at the newest place, but a Static one stays where it was laid.
	local function trail(scene, eye, t)
		local picture = pictureOf(t)
		local now, life = host.clock(), math.max(t.Lifetime, 1e-3)
		local colors, clears, widths = t.Color.Keypoints, t.Transparency.Keypoints, t.WidthScale.Keypoints
		local shows = 1 - math.clamp(t.LocalTransparencyModifier, 0, 1)
		local mode, each = t.TextureMode, t.TextureLength
		for _, list in host.trailOf(t) do
			local n, head = #list - 1, list[#list].far
			local long = head - list[1].far
			if long < 1e-6 then
				continue
			end
			local way, middle
			local out = strip(n, function(i)
				local q = list[i + 1]
				local p = (q[1] + q[2]) / 2
				local side, half = q[1] - p, (q[1] - q[2]).Magnitude / 2
				if t.FaceCamera then
					-- Its way at each place is half the way before and half the next.
					local after = list[i + 2]
					if after then
						local step = unit((after[1] + after[2]) / 2 - p, way or Vector3.xAxis)
						way = if way then unit(way + step, step) else step
					end
					side = unit((eye - p):Cross(way), Vector3.yAxis)
				else
					side = unit(side, Vector3.yAxis)
				end
				middle = middle or p
				local age = math.clamp((now - q.born) / life, 0, 1)
				local v = if mode == Enum.TextureMode.Stretch
					then (head - q.far) / long * each
					elseif mode == Enum.TextureMode.Static then -q.far / math.max(each, 1e-3)
					else (head - q.far) / math.max(each, 1e-3)
				return p,
					side,
					half * along(widths, age),
					along(colors, age),
					(1 - along(clears, age)) * shows,
					v
			end)
			local last = list[#list]
			scene:flame(out, look(t, picture, (eye - (middle + (last[1] + last[2]) / 2) / 2).Magnitude, true))
		end
	end

	local function emitter(scene, e, camera)
		local picture = pictureOf(e)
		if not picture then
			return
		end
		local corners, own = host.particlesOf(e, camera)
		if #corners > 0 then
			scene:flame(corners, look(e, picture, nil, false), own)
		end
	end

	return function(scene, world, camera)
		local eye, back = camera.CFrame.Position, camera.CFrame.ZVector
		for _, o in world:GetDescendants() do
			if o:IsA("Beam") then
				beam(scene, world, eye, back, o)
			elseif o:IsA("Trail") then
				trail(scene, eye, o)
			elseif host.embers.kinds[o.ClassName] then
				host.embers.draw(scene, o, camera.CFrame)
			elseif o:IsA("ParticleEmitter") then
				emitter(scene, o, camera.CFrame)
			end
		end
	end
end
