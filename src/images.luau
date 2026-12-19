-- EditableImage: RGBA pixels in a buffer, four bytes a pixel from the top left,
-- with Roblox's drawing, blending and pixel buffer methods. Nothing is shown.
return function(host, env)
	local headless, method = env.headless, host.method
	local images = {}
	local C = Enum.ImageCombineType
	local ALPHA = Enum.ImageAlphaType
	local function state(img, level)
		if host.isDestroyed(img) then
			error("EditableImage has been destroyed", level or 3)
		end
		return images[img] or error("Expected ':' not '.' calling member function", level or 3)
	end
	host.derive("EditableImage", {
		Size = {
			function(img)
				local s = images[img]
				return if s and not host.isDestroyed(img) then Vector2.new(s.w, s.h) else Vector2.zero
			end,
		},
	})
	local function new(w, h, data)
		local img = Instance.new("EditableImage")
		images[img] = { w = w, h = h, data = data or buffer.create(w * h * 4) }
		return img
	end
	local function dimension(size, what)
		if typeof(size) ~= "Vector2" then
			error(`{what} must be a Vector2`, 4)
		end
		local w, h = size.X, size.Y
		if w % 1 ~= 0 or h % 1 ~= 0 or w < 1 or h < 1 or w > 1024 or h > 1024 then
			error(`{what} must be whole numbers from 1 to 1024`, 4)
		end
		return w, h
	end

	-- Blending works on channels from 0 to 1. f(s, d) gives the blended channel;
	-- the source alpha sets how much of it replaces the destination.
	local function softLight(s, d)
		if s <= 0.5 then
			return d - (1 - 2 * s) * d * (1 - d)
		end
		local g = if d <= 0.25 then ((16 * d - 12) * d + 4) * d else math.sqrt(d)
		return d + (2 * s - 1) * (g - d)
	end
	local SEPARABLE = {
		[C.Darken] = math.min,
		[C.Lighten] = math.max,
		[C.Screen] = function(s, d)
			return 1 - (1 - s) * (1 - d)
		end,
		[C.Overlay] = function(s, d)
			return if d < 0.5 then 2 * s * d else 1 - 2 * (1 - s) * (1 - d)
		end,
		[C.HardLight] = function(s, d)
			return if s < 0.5 then 2 * s * d else 1 - 2 * (1 - s) * (1 - d)
		end,
		[C.SoftLight] = softLight,
		[C.Difference] = function(s, d)
			return math.abs(s - d)
		end,
	}
	local function clamp(v)
		return if v < 0 then 0 elseif v > 1 then 1 else v
	end
	local function blend(combine, sr, sg, sb, sa, dr, dg, db, da)
		local r, g, b, a
		if combine == C.Overwrite then
			r, g, b, a = sr, sg, sb, sa
		elseif combine == C.BlendSourceOver then
			a = sa + da * (1 - sa)
			if a > 0 then
				r = (sr * sa + dr * da * (1 - sa)) / a
				g = (sg * sa + dg * da * (1 - sa)) / a
				b = (sb * sa + db * da * (1 - sa)) / a
			else
				r, g, b = 0, 0, 0
			end
		elseif combine == C.AlphaBlend or combine == C.NormalMapBlend then
			r, g, b = sr * sa + dr * (1 - sa), sg * sa + dg * (1 - sa), sb * sa + db * (1 - sa)
			a = sa + da * (1 - sa)
			if combine == C.NormalMapBlend then
				local n = Vector3.new(r * 2 - 1, g * 2 - 1, b * 2 - 1)
				if n.Magnitude > 1e-6 then
					n = n.Unit
				end
				r, g, b = (n.X + 1) / 2, (n.Y + 1) / 2, (n.Z + 1) / 2
			end
		elseif combine == C.Add then
			r, g, b, a = dr + sr * sa, dg + sg * sa, db + sb * sa, da + sa
		elseif combine == C.Subtract then
			r, g, b, a = dr - sr * sa, dg - sg * sa, db - sb * sa, da - sa
		elseif combine == C.Multiply then
			r, g, b, a = sr * dr, sg * dg, sb * db, sa * da
		else
			local f = SEPARABLE[combine]
			r = dr + (f(sr, dr) - dr) * sa
			g = dg + (f(sg, dg) - dg) * sa
			b = db + (f(sb, db) - db) * sa
			a = da + (f(sa, da) - da) * sa
		end
		return clamp(r), clamp(g), clamp(b), clamp(a)
	end
	-- Draws one source pixel at (x, y) with coverage 0 to 1.
	local function plot(s, x, y, sr, sg, sb, sa, combine, alpha)
		if x < 0 or y < 0 or x >= s.w or y >= s.h then
			return
		end
		local i = (y * s.w + x) * 4
		local data = s.data
		local dr, dg, db, da =
			buffer.readu8(data, i) / 255,
			buffer.readu8(data, i + 1) / 255,
			buffer.readu8(data, i + 2) / 255,
			buffer.readu8(data, i + 3) / 255
		local r, g, b, a = blend(combine, sr, sg, sb, sa, dr, dg, db, da)
		if alpha == ALPHA.LockCanvasAlpha then
			a = da
		elseif alpha == ALPHA.LockCanvasColor then
			r, g, b = dr, dg, db
		end
		buffer.writeu8(data, i, math.round(r * 255))
		buffer.writeu8(data, i + 1, math.round(g * 255))
		buffer.writeu8(data, i + 2, math.round(b * 255))
		buffer.writeu8(data, i + 3, math.round(a * 255))
	end
	local function enumArg(v, kind, default, n, name)
		if v == nil then
			return default
		elseif typeof(v) ~= "EnumItem" or v.EnumType ~= kind then
			error(`invalid argument #{n} to '{name}' ({tostring(kind)} expected, got {typeof(v)})`, 3)
		end
		return v
	end
	local function arg(v, kind, n, name)
		if typeof(v) ~= kind then
			error(`invalid argument #{n} to '{name}' ({kind} expected, got {typeof(v)})`, 3)
		end
		return v
	end
	local function paint(color, transparency, n, name)
		arg(color, "Color3", n, name)
		transparency = transparency or 0
		if type(transparency) ~= "number" then
			error(`invalid argument #{n + 1} to '{name}' (number expected, got {typeof(transparency)})`, 3)
		end
		return color.R, color.G, color.B, 1 - clamp(transparency)
	end

	method("EditableImage", "DrawRectangle", function(img, position, size, color, transparency, combine, alpha)
		local s = state(img)
		arg(position, "Vector2", 1, "DrawRectangle")
		arg(size, "Vector2", 2, "DrawRectangle")
		local r, g, b, a = paint(color, transparency, 3, "DrawRectangle")
		combine = enumArg(combine, C, C.Overwrite, 5, "DrawRectangle")
		alpha = enumArg(alpha, ALPHA, ALPHA.Default, 6, "DrawRectangle")
		local x0, y0 = math.floor(position.X), math.floor(position.Y)
		if x0 < 0 or y0 < 0 or x0 >= s.w or y0 >= s.h then
			error("DrawRectangle's position must be inside the image", 2)
		end
		for y = y0, math.min(s.h, y0 + math.floor(size.Y)) - 1 do
			for x = x0, math.min(s.w, x0 + math.floor(size.X)) - 1 do
				plot(s, x, y, r, g, b, a, combine, alpha)
			end
		end
	end)
	-- A pixel's coverage comes from its center's distance to the edge.
	method("EditableImage", "DrawCircle", function(img, center, radius, color, transparency, combine, aa, alpha)
		local s = state(img)
		arg(center, "Vector2", 1, "DrawCircle")
		if type(radius) ~= "number" then
			error(`invalid argument #2 to 'DrawCircle' (number expected, got {typeof(radius)})`, 2)
		end
		local r, g, b, a = paint(color, transparency, 3, "DrawCircle")
		combine = enumArg(combine, C, C.Overwrite, 5, "DrawCircle")
		local smooth = enumArg(aa, Enum.AntiAliasing, Enum.AntiAliasing.Enabled, 6, "DrawCircle") == Enum.AntiAliasing.Enabled
		alpha = enumArg(alpha, ALPHA, ALPHA.Default, 7, "DrawCircle")
		radius = math.floor(radius)
		for y = math.max(0, math.floor(center.Y - radius - 1)), math.min(s.h - 1, math.ceil(center.Y + radius + 1)) do
			for x = math.max(0, math.floor(center.X - radius - 1)), math.min(s.w - 1, math.ceil(center.X + radius + 1)) do
				local d = math.sqrt((x - center.X) ^ 2 + (y - center.Y) ^ 2)
				local cover = if smooth then clamp(radius + 0.5 - d) elseif d <= radius then 1 else 0
				if cover > 0 then
					plot(s, x, y, r, g, b, a * cover, combine, alpha)
				end
			end
		end
	end)
	-- Bresenham's line, or Xiaolin Wu's with anti-aliasing.
	method("EditableImage", "DrawLine", function(img, p1, p2, color, transparency, combine, aa, alpha)
		local s = state(img)
		arg(p1, "Vector2", 1, "DrawLine")
		arg(p2, "Vector2", 2, "DrawLine")
		local r, g, b, a = paint(color, transparency, 3, "DrawLine")
		combine = enumArg(combine, C, C.Overwrite, 5, "DrawLine")
		local smooth = enumArg(aa, Enum.AntiAliasing, Enum.AntiAliasing.Enabled, 6, "DrawLine") == Enum.AntiAliasing.Enabled
		alpha = enumArg(alpha, ALPHA, ALPHA.Default, 7, "DrawLine")
		local x0, y0, x1, y1 = p1.X, p1.Y, p2.X, p2.Y
		local steep = math.abs(y1 - y0) > math.abs(x1 - x0)
		if steep then
			x0, y0, x1, y1 = y0, x0, y1, x1
		end
		if x0 > x1 then
			x0, x1, y0, y1 = x1, x0, y1, y0
		end
		local function put(x, y, cover)
			if steep then
				x, y = y, x
			end
			if cover > 0 then
				plot(s, x, y, r, g, b, a * cover, combine, alpha)
			end
		end
		local dx, dy = x1 - x0, y1 - y0
		local gradient = if dx == 0 then 0 else dy / dx
		for x = math.round(x0), math.round(x1) do
			local y = y0 + gradient * (x - x0)
			if smooth then
				local base = math.floor(y)
				put(x, base, 1 - (y - base))
				put(x, base + 1, y - base)
			else
				put(x, math.round(y), 1)
			end
		end
	end)
	local function sample(src, x, y, nearest)
		local function at(px, py)
			px, py = math.clamp(px, 0, src.w - 1), math.clamp(py, 0, src.h - 1)
			local i = (py * src.w + px) * 4
			local d = src.data
			return buffer.readu8(d, i) / 255,
				buffer.readu8(d, i + 1) / 255,
				buffer.readu8(d, i + 2) / 255,
				buffer.readu8(d, i + 3) / 255
		end
		if nearest then
			return at(math.floor(x), math.floor(y))
		end
		-- Bilinear between the four nearest pixel centers.
		local fx, fy = x - 0.5, y - 0.5
		local ix, iy = math.floor(fx), math.floor(fy)
		local tx, ty = fx - ix, fy - iy
		local out = { 0, 0, 0, 0 }
		for _, corner in { { 0, 0, (1 - tx) * (1 - ty) }, { 1, 0, tx * (1 - ty) }, { 0, 1, (1 - tx) * ty }, { 1, 1, tx * ty } } do
			local c = { at(ix + corner[1], iy + corner[2]) }
			for k = 1, 4 do
				out[k] += c[k] * corner[3]
			end
		end
		return out[1], out[2], out[3], out[4]
	end
	method("EditableImage", "DrawImage", function(img, position, source, combine, alpha)
		local s = state(img)
		arg(position, "Vector2", 1, "DrawImage")
		local src = images[source] or error("invalid argument #2 to 'DrawImage' (EditableImage expected)", 2)
		state(source)
		combine = enumArg(combine, C, C.AlphaBlend, 3, "DrawImage")
		alpha = enumArg(alpha, ALPHA, ALPHA.Default, 4, "DrawImage")
		local ox, oy = math.floor(position.X), math.floor(position.Y)
		local copy = buffer.create(buffer.len(src.data))
		buffer.copy(copy, 0, src.data)
		for y = math.max(0, oy), math.min(s.h, oy + src.h) - 1 do
			for x = math.max(0, ox), math.min(s.w, ox + src.w) - 1 do
				local i = ((y - oy) * src.w + (x - ox)) * 4
				plot(
					s,
					x,
					y,
					buffer.readu8(copy, i) / 255,
					buffer.readu8(copy, i + 1) / 255,
					buffer.readu8(copy, i + 2) / 255,
					buffer.readu8(copy, i + 3) / 255,
					combine,
					alpha
				)
			end
		end
	end)
	-- Each destination pixel center maps back through the rotation and scale about
	-- the source's pivot.
	method("EditableImage", "DrawImageTransformed", function(img, position, scale, rotation, source, options)
		local s = state(img)
		arg(position, "Vector2", 1, "DrawImageTransformed")
		arg(scale, "Vector2", 2, "DrawImageTransformed")
		if type(rotation) ~= "number" then
			error(`invalid argument #3 to 'DrawImageTransformed' (number expected, got {typeof(rotation)})`, 2)
		end
		local src = images[source] or error("invalid argument #4 to 'DrawImageTransformed' (EditableImage expected)", 2)
		state(source)
		options = options or {}
		local combine = enumArg(options.CombineType, C, C.AlphaBlend, 5, "DrawImageTransformed")
		local alpha = enumArg(options.AlphaBlendType, ALPHA, ALPHA.Default, 5, "DrawImageTransformed")
		local nearest = enumArg(options.SamplingMode, Enum.ResamplerMode, Enum.ResamplerMode.Default, 5, "DrawImageTransformed")
			== Enum.ResamplerMode.Pixelated
		local pivot = options.PivotPoint or Vector2.new(src.w, src.h) / 2
		if scale.X == 0 or scale.Y == 0 then
			return
		end
		local snapshot = { w = src.w, h = src.h, data = buffer.create(buffer.len(src.data)) }
		buffer.copy(snapshot.data, 0, src.data)
		local angle = math.rad(rotation)
		local cos, sin = math.cos(angle), math.sin(angle)
		-- The destination box of the transformed source.
		local lo, hi = Vector2.new(math.huge, math.huge), Vector2.new(-math.huge, -math.huge)
		for _, corner in { Vector2.zero, Vector2.new(src.w, 0), Vector2.new(0, src.h), Vector2.new(src.w, src.h) } do
			local v = (corner - pivot) * scale
			local p = position + Vector2.new(v.X * cos - v.Y * sin, v.X * sin + v.Y * cos)
			lo, hi = lo:Min(p), hi:Max(p)
		end
		for y = math.max(0, math.floor(lo.Y)), math.min(s.h - 1, math.ceil(hi.Y)) do
			for x = math.max(0, math.floor(lo.X)), math.min(s.w - 1, math.ceil(hi.X)) do
				local d = Vector2.new(x + 0.5, y + 0.5) - position
				local u = Vector2.new(d.X * cos + d.Y * sin, -d.X * sin + d.Y * cos) / scale + pivot
				if u.X >= 0 and u.Y >= 0 and u.X < src.w and u.Y < src.h then
					local r, g, b, a = sample(snapshot, u.X, u.Y, nearest)
					plot(s, x, y, r, g, b, a, combine, alpha)
				end
			end
		end
	end)
	-- Regions for the pixel buffers must lie inside the image.
	local function region(s, position, size, name)
		arg(position, "Vector2", 1, name)
		arg(size, "Vector2", 2, name)
		local x, y, w, h = position.X, position.Y, size.X, size.Y
		if x % 1 ~= 0 or y % 1 ~= 0 or w % 1 ~= 0 or h % 1 ~= 0 or x < 0 or y < 0 or w < 1 or h < 1 then
			error(`{name} needs a whole-pixel region`, 3)
		elseif x + w > s.w or y + h > s.h then
			error(`{name}'s region must lie inside the image`, 3)
		end
		return x, y, w, h
	end
	method("EditableImage", "ReadPixelsBuffer", function(img, position, size)
		local s = state(img)
		local x, y, w, h = region(s, position, size, "ReadPixelsBuffer")
		local out = buffer.create(w * h * 4)
		for row = 0, h - 1 do
			buffer.copy(out, row * w * 4, s.data, ((y + row) * s.w + x) * 4, w * 4)
		end
		return out
	end)
	method("EditableImage", "WritePixelsBuffer", function(img, position, size, data)
		local s = state(img)
		local x, y, w, h = region(s, position, size, "WritePixelsBuffer")
		if type(data) ~= "buffer" then
			error(`invalid argument #3 to 'WritePixelsBuffer' (buffer expected, got {typeof(data)})`, 2)
		elseif buffer.len(data) ~= w * h * 4 then
			error("WritePixelsBuffer's buffer must hold Size.X * Size.Y * 4 bytes", 2)
		end
		for row = 0, h - 1 do
			buffer.copy(s.data, ((y + row) * s.w + x) * 4, data, row * w * 4, w * 4)
		end
	end)

	-- Projection. The projector sits at Position looking along Direction with Up
	-- as its up; Size.X and Size.Y span its rectangle and Size.Z its depth. Texture
	-- pixels map to UVs from the top left, (0, 0) to (1, 1). A surface takes the
	-- projection only where it is the closest to the projector and faces it; past
	-- FadeAngle the projection fades out until 90 degrees.
	local function projector(projection, name)
		if type(projection) ~= "table" then
			error(`Unable to cast {typeof(projection)} to ProjectionParams`, 3)
		end
		for _, key in { "Direction", "Position", "Size", "Up" } do
			if typeof(projection[key]) ~= "Vector3" then
				error(`{name}'s projection needs {key} as a Vector3`, 3)
			end
		end
		local look = projection.Direction
		if look.Magnitude < 1e-9 or look:Cross(projection.Up).Magnitude < 1e-9 then
			error(`{name}'s projection needs a Direction and an Up that are not parallel`, 3)
		end
		local cf = CFrame.lookAt(projection.Position, projection.Position + look, projection.Up)
		return cf, projection.Size
	end
	local function surface(mesh, name)
		local tris = host.meshSurface and typeof(mesh) == "Instance" and host.meshSurface(mesh)
		if not tris then
			error(`{name} needs an EditableMesh; WrapTextureTransfer is not simulated`, 3)
		end
		return tris
	end
	-- How much of the projection a surface keeps for its normal.
	local function fade(normal, cf, angle)
		local n = if normal.Magnitude > 1e-9 then normal.Unit else normal
		local facing = n:Dot(-cf.LookVector)
		if facing <= 0 then
			return 0
		end
		local theta = math.deg(math.acos(math.min(1, facing)))
		if angle >= 90 or theta <= angle then
			return 1
		end
		return math.clamp((90 - theta) / (90 - angle), 0, 1)
	end
	local function triNormal(t)
		return (t.p[2] - t.p[1]):Cross(t.p[3] - t.p[1])
	end
	-- Projector space: x right, y up, depth forward.
	local function toProjector(cf, p)
		local l = cf:PointToObjectSpace(p)
		return l.X, l.Y, -l.Z
	end
	local function inside(size, x, y, depth)
		return math.abs(x) <= size.X / 2 and math.abs(y) <= size.Y / 2 and depth >= 0 and depth <= size.Z
	end
	local function bary2(px, py, a, b, c)
		local d = (b.Y - c.Y) * (a.X - c.X) + (c.X - b.X) * (a.Y - c.Y)
		if math.abs(d) < 1e-12 then
			return nil
		end
		local w1 = ((b.Y - c.Y) * (px - c.X) + (c.X - b.X) * (py - c.Y)) / d
		local w2 = ((c.Y - a.Y) * (px - c.X) + (a.X - c.X) * (py - c.Y)) / d
		local w3 = 1 - w1 - w2
		if w1 < -1e-9 or w2 < -1e-9 or w3 < -1e-9 then
			return nil
		end
		return w1, w2, w3
	end
	-- The nearest surface depth at each cell of a grid over the projector's
	-- rectangle, so hidden surfaces take nothing.
	local function depthGrid(tris, cf, size, gw, gh)
		local grid = {}
		local function cell(x, y)
			return math.floor((x / size.X + 0.5) * gw), math.floor((0.5 - y / size.Y) * gh)
		end
		for _, t in tris do
			local q = {}
			for k = 1, 3 do
				local x, y, d = toProjector(cf, t.p[k])
				q[k] = Vector3.new(x, y, d)
			end
			local lo, hi = q[1]:Min(q[2]):Min(q[3]), q[1]:Max(q[2]):Max(q[3])
			local x0, y1 = cell(lo.X, lo.Y)
			local x1, y0 = cell(hi.X, hi.Y)
			for gy = math.max(0, y0), math.min(gh - 1, y1) do
				for gx = math.max(0, x0), math.min(gw - 1, x1) do
					local x = ((gx + 0.5) / gw - 0.5) * size.X
					local y = (0.5 - (gy + 0.5) / gh) * size.Y
					local w1, w2, w3 = bary2(x, y, q[1], q[2], q[3])
					if w1 then
						local d = q[1].Z * w1 + q[2].Z * w2 + q[3].Z * w3
						local i = gy * gw + gx
						if d >= 0 and d <= size.Z and d < (grid[i] or math.huge) then
							grid[i] = d
						end
					end
				end
			end
		end
		return grid
	end
	method("EditableImage", "DrawImageProjected", function(img, mesh, projection, brush)
		local s = state(img)
		local tris = surface(mesh, "DrawImageProjected")
		local cf, size = projector(projection, "DrawImageProjected")
		if type(brush) ~= "table" then
			error(`Unable to cast {typeof(brush)} to BrushConfig`, 2)
		end
		local decal = images[brush.Decal] or error("DrawImageProjected's brush needs a Decal EditableImage", 2)
		state(brush.Decal)
		local combine = enumArg(brush.ColorBlendType, C, C.AlphaBlend, 3, "DrawImageProjected")
		local alpha = enumArg(brush.AlphaBlendType, ALPHA, ALPHA.Default, 3, "DrawImageProjected")
		local angle = brush.FadeAngle or 90
		local intensity = clamp(brush.BlendIntensity or 1)
		local grid = depthGrid(tris, cf, size, decal.w, decal.h)
		for _, t in tris do
			local uv = { t.uv[1] * Vector2.new(s.w, s.h), t.uv[2] * Vector2.new(s.w, s.h), t.uv[3] * Vector2.new(s.w, s.h) }
			local lo, hi = uv[1]:Min(uv[2]):Min(uv[3]), uv[1]:Max(uv[2]):Max(uv[3])
			local flat = triNormal(t)
			for y = math.max(0, math.floor(lo.Y)), math.min(s.h - 1, math.ceil(hi.Y)) do
				for x = math.max(0, math.floor(lo.X)), math.min(s.w - 1, math.ceil(hi.X)) do
					local w1, w2, w3 = bary2(x + 0.5, y + 0.5, uv[1], uv[2], uv[3])
					if w1 then
						local p = t.p[1] * w1 + t.p[2] * w2 + t.p[3] * w3
						local px, py, depth = toProjector(cf, p)
						if inside(size, px, py, depth) then
							local du, dv = px / size.X + 0.5, 0.5 - py / size.Y
							local gx, gy = math.min(decal.w - 1, math.floor(du * decal.w)), math.min(decal.h - 1, math.floor(dv * decal.h))
							local nearest = grid[gy * decal.w + gx]
							local n = t.n[1] * w1 + t.n[2] * w2 + t.n[3] * w3
							local keep = fade(if n.Magnitude > 1e-9 then n else flat, cf, angle)
							if keep > 0 and flat:Dot(-cf.LookVector) > 0 and (not nearest or depth <= nearest + 1e-4) then
								local r, g, b, a = sample(decal, du * decal.w, dv * decal.h, false)
								plot(s, x, y, r, g, b, a * keep * intensity, combine, alpha)
							end
						end
					end
				end
			end
		end
	end)
	-- Each pixel looks along the projector into the mesh, takes the closest
	-- surface facing it and samples the texture at that surface's UV.
	method("EditableImage", "SampleImageProjected", function(img, mesh, source, projection, brush)
		local s = state(img)
		local tris = surface(mesh, "SampleImageProjected")
		local src = images[source] or error("invalid argument #2 to 'SampleImageProjected' (EditableImage expected)", 2)
		state(source)
		local cf, size = projector(projection, "SampleImageProjected")
		brush = brush or {}
		if type(brush) ~= "table" then
			error(`Unable to cast {typeof(brush)} to SampleImageProjectedBrushConfig`, 2)
		end
		local combine = enumArg(brush.ColorBlendType, C, C.Overwrite, 4, "SampleImageProjected")
		local alpha = enumArg(brush.AlphaBlendType, ALPHA, ALPHA.Default, 4, "SampleImageProjected")
		local angle = brush.FadeAngle or 180
		local proj = {}
		for i, t in tris do
			local q = {}
			for k = 1, 3 do
				local x, y, d = toProjector(cf, t.p[k])
				q[k] = Vector3.new(x, y, d)
			end
			proj[i] = q
		end
		local snapshot = { w = src.w, h = src.h, data = buffer.create(buffer.len(src.data)) }
		buffer.copy(snapshot.data, 0, src.data)
		for y = 0, s.h - 1 do
			for x = 0, s.w - 1 do
				local px, py = ((x + 0.5) / s.w - 0.5) * size.X, (0.5 - (y + 0.5) / s.h) * size.Y
				local best, bw1, bw2, bw3, bt
				for i, q in proj do
					local w1, w2, w3 = bary2(px, py, q[1], q[2], q[3])
					if w1 then
						local d = q[1].Z * w1 + q[2].Z * w2 + q[3].Z * w3
						if d >= 0 and d <= size.Z and (not best or d < best) then
							best, bw1, bw2, bw3, bt = d, w1, w2, w3, tris[i]
						end
					end
				end
				if bt and triNormal(bt):Dot(-cf.LookVector) > 0 then
					local n = bt.n[1] * bw1 + bt.n[2] * bw2 + bt.n[3] * bw3
					local keep = fade(if n.Magnitude > 1e-9 then n else triNormal(bt), cf, angle)
					if keep > 0 then
						local uv = bt.uv[1] * bw1 + bt.uv[2] * bw2 + bt.uv[3] * bw3
						local r, g, b, a = sample(snapshot, uv.X * src.w, uv.Y * src.h, false)
						plot(s, x, y, r, g, b, a * keep, combine, alpha)
					end
				end
			end
		end
	end)

	-- Composing yields a frame, clears the decal's four maps and records the
	-- layers in headless.composedDecals[decal]. A map in headless.missingImages
	-- fails to load.
	local MAPS = { "ColorMap", "RoughnessMap", "MetalnessMap", "NormalMap" }
	local composing = {}
	headless.composedDecals = {}
	method("AssetService", "ComposeDecalAsync", function(_, decal, layers)
		if typeof(decal) ~= "Instance" or not decal:IsA("Decal") then
			error(`Unable to cast {typeof(decal)} to Decal`, 2)
		elseif type(layers) ~= "table" then
			error(`Unable to cast {typeof(layers)} to Array`, 2)
		elseif #layers < 1 or #layers > 8 then
			error("ComposeDecalAsync takes 1 to 8 layers", 2)
		elseif composing[decal] then
			error("ComposeDecalAsync is already composing this Decal", 2)
		end
		local copied = {}
		for i, layer in layers do
			if type(layer) ~= "table" then
				error(`ComposeDecalAsync's layer {i} must be a dictionary`, 2)
			end
			local entry = {}
			for _, key in MAPS do
				local map = layer[key]
				if map ~= nil and typeof(map) ~= "Content" then
					error(`ComposeDecalAsync's layer {i} {key} must be Content, got {typeof(map)}`, 2)
				end
				if map and map.SourceType ~= Enum.ContentSourceType.None then
					entry[key] = map
				end
			end
			if not entry.ColorMap then
				error(`ComposeDecalAsync's layer {i} needs a ColorMap`, 2)
			end
			copied[i] = entry
		end
		composing[decal] = true
		env.task.wait()
		composing[decal] = nil
		for i, entry in copied do
			for key, map in entry do
				local uri = map.Uri
				if uri and (headless.missingImages or {})[uri] then
					host.limit("missingAsset")
					headless.missingAssets[uri] = true
					error(`ComposeDecalAsync could not load layer {i} {key} {uri}`, 2)
				end
			end
		end
		for _, key in MAPS do
			decal[key .. "Content"] = Content.none
		end
		headless.composedDecals[decal] = copied
	end)

	-- An image fixture holding a copy of an image's pixels, for uploads.
	function host.imageFixture(img)
		local s = typeof(img) == "Instance" and not host.isDestroyed(img) and images[img]
		if not s then
			return nil
		end
		local copy = buffer.create(buffer.len(s.data))
		buffer.copy(copy, 0, s.data)
		return { Size = Vector2.new(s.w, s.h), Pixels = copy }
	end
	function host.copyImage(img)
		local fixture = host.imageFixture(img)
		return fixture and new(fixture.Size.X, fixture.Size.Y, fixture.Pixels)
	end

	-- A new image is 512 × 512 unless options.Size says otherwise, and starts
	-- transparent black. No memory budget applies.
	method("AssetService", "CreateEditableImage", function(_, options)
		if options ~= nil and type(options) ~= "table" then
			error(`Unable to cast {typeof(options)} to Dictionary`, 2)
		end
		local size = (options or {}).Size or Vector2.new(512, 512)
		local w, h = dimension(size, "Size")
		return new(w, h)
	end)
	-- Images come from headless.images[id] = {Size, Color, Transparency} or {Size,
	-- Pixels}, keyed by the content ID or its asset number; Content from an
	-- EditableImage copies it.
	method("AssetService", "CreateEditableImageAsync", function(_, content)
		if typeof(content) ~= "Content" then
			error(`Unable to cast {typeof(content)} to Content`, 2)
		end
		env.task.wait()
		if content.SourceType == Enum.ContentSourceType.Object then
			local src = images[content.Object]
			if not src or host.isDestroyed(content.Object) then
				error("CreateEditableImageAsync needs an EditableImage", 2)
			end
			local copy = buffer.create(buffer.len(src.data))
			buffer.copy(copy, 0, src.data)
			return new(src.w, src.h, copy)
		elseif content.SourceType ~= Enum.ContentSourceType.Uri then
			error("CreateEditableImageAsync needs Content", 2)
		end
		local uri = content.Uri
		local all = headless.images or {}
		local fixture = all[uri] or all[tonumber(string.match(uri, "(%d+)$") or "")]
		if not fixture then
			host.limit("missingAsset")
			headless.missingAssets[uri] = true
			error("Failed to load image " .. uri, 2)
		end
		local w, h = dimension(fixture.Size or Vector2.new(1, 1), "The image fixture's Size")
		local img = new(w, h)
		local s = images[img]
		if fixture.Pixels then
			if buffer.len(fixture.Pixels) ~= w * h * 4 then
				error("The image fixture's Pixels must hold Size.X * Size.Y * 4 bytes", 2)
			end
			buffer.copy(s.data, 0, fixture.Pixels)
		else
			local color = fixture.Color or Color3.new(1, 1, 1)
			local a = math.round((1 - (fixture.Transparency or 0)) * 255)
			for i = 0, w * h - 1 do
				buffer.writeu8(s.data, i * 4, math.round(color.R * 255))
				buffer.writeu8(s.data, i * 4 + 1, math.round(color.G * 255))
				buffer.writeu8(s.data, i * 4 + 2, math.round(color.B * 255))
				buffer.writeu8(s.data, i * 4 + 3, a)
			end
		end
		return img
	end)
end
