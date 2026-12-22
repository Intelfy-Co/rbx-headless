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
	-- Studio's message, which names DrawImageProjected for both methods.
	local function required(t, kind, keys)
		for _, pair in keys do
			local v = t[pair[1]]
			if typeof(v) ~= pair[2] then
				error(`EditableImage::DrawImageProjected Param {kind}, is missing {pair[1]}`, 4)
			end
		end
	end
	local PROJECTION = { { "Direction", "Vector3" }, { "Position", "Vector3" }, { "Size", "Vector3" }, { "Up", "Vector3" } }
	local BRUSH = { { "Decal", "Instance" }, { "FadeAngle", "number" }, { "BlendIntensity", "number" } }
	local SAMPLE = { { "AlphaBlendType", "EnumItem" }, { "ColorBlendType", "EnumItem" }, { "FadeAngle", "number" } }
	local function projector(projection, name)
		if type(projection) ~= "table" then
			error(`Unable to cast {typeof(projection)} to ProjectionParams`, 3)
		end
		required(projection, "ProjectionParams", PROJECTION)
		local look = projection.Direction
		if look.Magnitude < 1e-9 or look:Cross(projection.Up).Magnitude < 1e-9 then
			error(`{name}'s projection needs a Direction and an Up that are not parallel`, 3)
		end
		local cf = CFrame.lookAt(projection.Position, projection.Position + look, projection.Up)
		return cf, projection.Size
	end
	local function surface(mesh, name)
		local tris
		if typeof(mesh) == "Instance" and mesh.ClassName == "WrapTextureTransfer" then
			tris = host.preparedSurface(mesh)
			if not tris then
				error(`{name} needs a prepared WrapTextureTransfer. Call PrepareProjectionMeshDataAsync first, and again after a change`, 3)
			end
			return tris
		end
		tris = host.meshSurface and typeof(mesh) == "Instance" and host.meshSurface(mesh)
		if not tris then
			error(`{name} needs an EditableMesh or a WrapTextureTransfer`, 3)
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
		required(brush, "BrushConfig", BRUSH)
		local decal = images[brush.Decal] or error("DrawImageProjected's brush needs a Decal EditableImage", 2)
		state(brush.Decal)
		local combine = enumArg(brush.ColorBlendType, C, C.AlphaBlend, 3, "DrawImageProjected")
		local alpha = enumArg(brush.AlphaBlendType, ALPHA, ALPHA.Default, 3, "DrawImageProjected")
		local angle = brush.FadeAngle
		local intensity = clamp(brush.BlendIntensity)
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
		if brush == nil then
			error("Argument 4 missing or nil", 2)
		elseif type(brush) ~= "table" then
			error(`Unable to cast {typeof(brush)} to SampleImageProjectedBrushConfig`, 2)
		end
		required(brush, "SampleImageProjectedBrushConfig", SAMPLE)
		local combine = enumArg(brush.ColorBlendType, C, C.Overwrite, 4, "SampleImageProjected")
		local alpha = enumArg(brush.AlphaBlendType, ALPHA, ALPHA.Default, 4, "SampleImageProjected")
		local angle = brush.FadeAngle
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

	-- Wrap texture transfers move a texture between a MeshPart's UV space and its
	-- WrapTarget cage's. Each output pixel inside a source triangle's UVs maps to a
	-- point on that surface, which takes the input texture at the UV of the nearest
	-- point on the other surface, bilinearly; other pixels are transparent black.
	-- The mesh and cage load like CreateEditableMeshAsync's, from a linked
	-- EditableMesh or headless.meshes, and the cage sits at CageOrigin in the mesh's
	-- space. Roblox does not document how it pairs the surfaces or sizes its
	-- output, so here the nearest point pairs them and the output has the input's
	-- size.
	;(function()
		local function triangle(t, cf)
			local a, b, c = t.p[1], t.p[2], t.p[3]
			if cf then
				a, b, c = cf * a, cf * b, cf * c
			end
			return {
				a.X, a.Y, a.Z, b.X, b.Y, b.Z, c.X, c.Y, c.Z,
				uv = t.uv,
				n = t.n,
				box = {
					math.min(a.X, b.X, c.X),
					math.min(a.Y, b.Y, c.Y),
					math.min(a.Z, b.Z, c.Z),
					math.max(a.X, b.X, c.X),
					math.max(a.Y, b.Y, c.Y),
					math.max(a.Z, b.Z, c.Z),
				},
				q = { t.uv[1].X, t.uv[1].Y, t.uv[2].X, t.uv[2].Y, t.uv[3].X, t.uv[3].Y },
				lo = Vector3.new(math.min(a.X, b.X, c.X), math.min(a.Y, b.Y, c.Y), math.min(a.Z, b.Z, c.Z)),
				hi = Vector3.new(math.max(a.X, b.X, c.X), math.max(a.Y, b.Y, c.Y), math.max(a.Z, b.Z, c.Z)),
			}
		end
		-- The squared distance from p to a triangle and the barycentric weights of
		-- its nearest point (Ericson, Real-Time Collision Detection 5.1.5).
		local function nearest(t, px, py, pz)
			local ax, ay, az, bx, by, bz, cx, cy, cz = t[1], t[2], t[3], t[4], t[5], t[6], t[7], t[8], t[9]
			local abx, aby, abz, acx, acy, acz = bx - ax, by - ay, bz - az, cx - ax, cy - ay, cz - az
			local apx, apy, apz = px - ax, py - ay, pz - az
			local d1, d2 = abx * apx + aby * apy + abz * apz, acx * apx + acy * apy + acz * apz
			local u, v, w
			if d1 <= 0 and d2 <= 0 then
				u, v, w = 1, 0, 0
			else
				local bpx, bpy, bpz = px - bx, py - by, pz - bz
				local d3, d4 = abx * bpx + aby * bpy + abz * bpz, acx * bpx + acy * bpy + acz * bpz
				local cpx, cpy, cpz = px - cx, py - cy, pz - cz
				local d5, d6 = abx * cpx + aby * cpy + abz * cpz, acx * cpx + acy * cpy + acz * cpz
				local vc, vb, va = d1 * d4 - d3 * d2, d5 * d2 - d1 * d6, d3 * d6 - d5 * d4
				if d3 >= 0 and d4 <= d3 then
					u, v, w = 0, 1, 0
				elseif d6 >= 0 and d5 <= d6 then
					u, v, w = 0, 0, 1
				elseif vc <= 0 and d1 >= 0 and d3 <= 0 then
					local s = d1 / (d1 - d3)
					u, v, w = 1 - s, s, 0
				elseif vb <= 0 and d2 >= 0 and d6 <= 0 then
					local s = d2 / (d2 - d6)
					u, v, w = 1 - s, 0, s
				elseif va <= 0 and d4 - d3 >= 0 and d5 - d6 >= 0 then
					local s = (d4 - d3) / ((d4 - d3) + (d5 - d6))
					u, v, w = 0, 1 - s, s
				else
					local sum = va + vb + vc
					v, w = vb / sum, vc / sum
					u = 1 - v - w
				end
			end
			local qx, qy, qz = u * ax + v * bx + w * cx, u * ay + v * by + w * cy, u * az + v * bz + w * cz
			return (px - qx) ^ 2 + (py - qy) ^ 2 + (pz - qz) ^ 2, u, v, w
		end
		-- The squared distance from a point to a box.
		local function boxDistance(px, py, pz, x0, y0, z0, x1, y1, z1)
			local dx = if px < x0 then x0 - px elseif px > x1 then px - x1 else 0
			local dy = if py < y0 then y0 - py elseif py > y1 then py - y1 else 0
			local dz = if pz < z0 then z0 - pz elseif pz > z1 then pz - z1 else 0
			return dx * dx + dy * dy + dz * dz
		end
		-- A uniform grid over a surface's triangles, searched outward in rings and
		-- skipping cells and triangles farther than the nearest point found.
		local function index(tris)
			local lo, hi = tris[1].lo, tris[1].hi
			for _, t in tris do
				lo, hi = lo:Min(t.lo), hi:Max(t.hi)
			end
			local size = hi - lo
			local cell = math.max(size.X, size.Y, size.Z, 1e-6) / math.max(1, math.ceil((#tris) ^ (1 / 3) * 0.75))
			local n = { math.max(1, math.ceil(size.X / cell)), math.max(1, math.ceil(size.Y / cell)), math.max(1, math.ceil(size.Z / cell)) }
			local cells = {}
			local AXIS, LO = { X = 1, Y = 2, Z = 3 }, { X = lo.X, Y = lo.Y, Z = lo.Z }
			local function cellOf(v, axis)
				return math.clamp(math.floor((v - LO[axis]) / cell), 0, n[AXIS[axis]] - 1)
			end
			for i, t in tris do
				for x = cellOf(t.lo.X, "X"), cellOf(t.hi.X, "X") do
					for y = cellOf(t.lo.Y, "Y"), cellOf(t.hi.Y, "Y") do
						for z = cellOf(t.lo.Z, "Z"), cellOf(t.hi.Z, "Z") do
							local key = (x * n[2] + y) * n[3] + z
							cells[key] = cells[key] or {}
							table.insert(cells[key], i)
						end
					end
				end
			end
			local stamp, seen = 0, {}
			local c, p, o = { 0, 0, 0 }, { 0, 0, 0 }, { lo.X, lo.Y, lo.Z }
			local last
			return function(px, py, pz)
				stamp += 1
				c[1], c[2], c[3] = cellOf(px, "X"), cellOf(py, "Y"), cellOf(pz, "Z")
				p[1], p[2], p[3] = px, py, pz
				-- Neighboring pixels map near each other: start from the last answer.
				local best, bt, bu, bv, bw = math.huge, nil, 0, 0, 0
				if last then
					best, bu, bv, bw = nearest(last, px, py, pz)
					bt = last
				end
				local r = 0
				while true do
					for x = math.max(0, c[1] - r), math.min(n[1] - 1, c[1] + r) do
						for y = math.max(0, c[2] - r), math.min(n[2] - 1, c[2] + r) do
							for z = math.max(0, c[3] - r), math.min(n[3] - 1, c[3] + r) do
								local list = cells[(x * n[2] + y) * n[3] + z]
								if
									list
									and math.max(math.abs(x - c[1]), math.abs(y - c[2]), math.abs(z - c[3])) == r
									and boxDistance(px, py, pz, o[1] + x * cell, o[2] + y * cell, o[3] + z * cell, o[1] + (x + 1) * cell, o[2] + (y + 1) * cell, o[3] + (z + 1) * cell) < best
								then
									for _, i in list do
										if seen[i] ~= stamp then
											seen[i] = stamp
											local t = tris[i]
											local b = t.box
											if boxDistance(px, py, pz, b[1], b[2], b[3], b[4], b[5], b[6]) < best then
												local d, u, v, w = nearest(t, px, py, pz)
												if d < best then
													best, bt, bu, bv, bw = d, t, u, v, w
												end
											end
										end
									end
								end
							end
						end
					end
					-- The nearest point any unsearched cell could hold.
					local bound = math.huge
					for k = 1, 3 do
						if c[k] - r > 0 then
							bound = math.min(bound, p[k] - (o[k] + (c[k] - r) * cell))
						end
						if c[k] + r < n[k] - 1 then
							bound = math.min(bound, o[k] + (c[k] + r + 1) * cell - p[k])
						end
					end
					if bound == math.huge or (bt and best <= bound * bound) then
						last = bt
						return bt, bu, bv, bw
					end
					r += 1
				end
			end
		end
		local function surface(content, id, what, cf)
			local tris, uri = host.contentSurface(content)
			if not tris and id ~= "" then
				tris, uri = host.contentSurface(id)
			end
			if not tris then
				if uri then
					host.limit("missingAsset")
					headless.missingAssets[uri] = true
				end
				error(`Failed to load the {what} mesh`, 4)
			end
			local out = {}
			for _, t in tris do
				table.insert(out, triangle(t, cf))
			end
			if #out == 0 then
				error(`The {what} mesh has no triangles`, 4)
			end
			return out
		end
		local function uvBounds(tris)
			local lo, hi = Vector2.new(math.huge, math.huge), Vector2.new(-math.huge, -math.huge)
			for _, t in tris do
				for _, uv in t.uv do
					lo, hi = lo:Min(uv), hi:Max(uv)
				end
			end
			return lo, hi
		end
		local function finite(v)
			return v.X == v.X and v.Y == v.Y and math.abs(v.X) ~= math.huge and math.abs(v.Y) ~= math.huge
		end
		local function checkBounds(lo, hi)
			if not (hi.X > lo.X and hi.Y > lo.Y) then
				error("MaxUVBounds must be greater than MinUVBounds on both axes", 4)
			end
		end
		local function wrapOf(target, name)
			local mesh = target.Parent
			if not (mesh and mesh:IsA("MeshPart")) then
				error(`{name} needs the WrapTarget to be parented to a MeshPart`, 4)
			end
			return mesh
		end
		local function input(texture, name)
			local s = typeof(texture) == "Instance" and texture.ClassName == "EditableImage" and images[texture]
			if not s or host.isDestroyed(texture) then
				error(`invalid argument #1 to '{name}' (EditableImage expected, got {typeof(texture)})`, 4)
			end
			return s
		end
		-- Fills an image of the input's size: each pixel center inside a source
		-- triangle, at UV min + (x, y) / size * (max - min), takes pick(t, weights).
		local function transfer(src, sources, lo, hi, pick)
			local w, h = src.w, src.h
			local out = buffer.create(w * h * 4)
			local span = hi - lo
			for _, t in sources do
				local a, b, c = t.uv[1], t.uv[2], t.uv[3]
				local function px(uv)
					return (uv - lo) / span * Vector2.new(w, h)
				end
				local pa, pb, pc = px(a), px(b), px(c)
				local ax, ay, bx, by, cx, cy = pa.X, pa.Y, pb.X, pb.Y, pc.X, pc.Y
				local d = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
				local x0 = math.max(0, math.floor(math.min(ax, bx, cx)))
				local x1 = math.min(w - 1, math.ceil(math.max(ax, bx, cx)))
				local y0 = math.max(0, math.floor(math.min(ay, by, cy)))
				local y1 = math.min(h - 1, math.ceil(math.max(ay, by, cy)))
				for y = if math.abs(d) < 1e-12 then y1 + 1 else y0, y1 do
					for x = x0, x1 do
						local qx, qy = x + 0.5 - cx, y + 0.5 - cy
						local u = ((by - cy) * qx + (cx - bx) * qy) / d
						local v = ((cy - ay) * qx + (ax - cx) * qy) / d
						local k = 1 - u - v
						if u >= -1e-9 and v >= -1e-9 and k >= -1e-9 then
							local r, g, bl, al = pick(t, u, v, k)
							if r then
								local i = (y * w + x) * 4
								buffer.writeu8(out, i, math.round(math.clamp(r, 0, 1) * 255))
								buffer.writeu8(out, i + 1, math.round(math.clamp(g, 0, 1) * 255))
								buffer.writeu8(out, i + 2, math.round(math.clamp(bl, 0, 1) * 255))
								buffer.writeu8(out, i + 3, math.round(math.clamp(al, 0, 1) * 255))
							end
						end
					end
				end
			end
			return new(w, h, out)
		end
		-- A point on a source triangle, by weights, finds the nearest point on the
		-- other surface and the UV there.
		local function across(near)
			return function(t, u, v, w)
				local x = u * t[1] + v * t[4] + w * t[7]
				local y = u * t[2] + v * t[5] + w * t[8]
				local z = u * t[3] + v * t[6] + w * t[9]
				local o, ou, ov, ow = near(x, y, z)
				local q = o.q
				return q[1] * ou + q[3] * ov + q[5] * ow, q[2] * ou + q[4] * ov + q[6] * ow
			end
		end
		-- Bilinear between the four nearest pixel centers, clamped at the edges.
		local function bilinear(src, x, y)
			local d, w, h = src.data, src.w, src.h
			local fx, fy = x - 0.5, y - 0.5
			local ix, iy = math.floor(fx), math.floor(fy)
			local tx, ty = fx - ix, fy - iy
			local x0, x1 = math.clamp(ix, 0, w - 1), math.clamp(ix + 1, 0, w - 1)
			local y0, y1 = math.clamp(iy, 0, h - 1), math.clamp(iy + 1, 0, h - 1)
			local i00, i10, i01, i11 = (y0 * w + x0) * 4, (y0 * w + x1) * 4, (y1 * w + x0) * 4, (y1 * w + x1) * 4
			local a, b, c, e = (1 - tx) * (1 - ty), tx * (1 - ty), (1 - tx) * ty, tx * ty
			local function ch(k)
				return (buffer.readu8(d, i00 + k) * a + buffer.readu8(d, i10 + k) * b + buffer.readu8(d, i01 + k) * c + buffer.readu8(d, i11 + k) * e) / 255
			end
			return ch(0), ch(1), ch(2), ch(3)
		end
		-- A reference cage prunes the faces whose UVs it does not share.
		local function pruned(cage, ref)
			if ref.SourceType ~= Enum.ContentSourceType.None then
				local shared, kept = {}, {}
				local function key(uv)
					return string.format("%.6f,%.6f", uv.X, uv.Y)
				end
				for _, t in surface(ref, "", "reference cage", nil) do
					local ks = { key(t.uv[1]), key(t.uv[2]), key(t.uv[3]) }
					table.sort(ks)
					shared[table.concat(ks, ";")] = true
				end
				for _, t in cage do
					local ks = { key(t.uv[1]), key(t.uv[2]), key(t.uv[3]) }
					table.sort(ks)
					if shared[table.concat(ks, ";")] then
						table.insert(kept, t)
					end
				end
				if #kept == 0 then
					error("The reference cage shares no UVs with the WrapTarget's cage", 3)
				end
				cage = kept
			end
			return cage
		end
		host.wrapSurface, host.surfaceIndex = surface, index
		method("WrapTarget", "CreateTextureInCageSpaceAsync", function(target, texture, options)
			local name = "CreateTextureInCageSpaceAsync"
			local src = input(texture, name)
			if options ~= nil and type(options) ~= "table" then
				error(`Unable to cast {typeof(options)} to Dictionary`, 2)
			end
			for key, v in options or {} do
				if key ~= "MinUVBounds" and key ~= "MaxUVBounds" then
					error(`Unrecognized option {tostring(key)}`, 2)
				elseif typeof(v) ~= "Vector2" or not finite(v) then
					error(`{key} must be a finite Vector2`, 2)
				end
			end
			local part = wrapOf(target, name)
			local mesh = surface(part.MeshContent, part.MeshId, "MeshPart's", nil)
			local cage = surface(target.CageMeshContent, target.CageMeshId, "cage", target.CageOrigin)
			env.task.wait()
			local lo, hi = uvBounds(cage)
			lo, hi = (options or {}).MinUVBounds or lo, (options or {}).MaxUVBounds or hi
			checkBounds(lo, hi)
			local to, pick = index(mesh), nil
			local uvOn = across(to)
			pick = function(t, u, v, w)
				local x, y = uvOn(t, u, v, w)
				return bilinear(src, x * src.w, y * src.h)
			end
			return transfer(src, cage, lo, hi, pick)
		end)
		method("WrapTarget", "CreateTextureInTargetSpaceAsync", function(target, texture, wtt)
			local name = "CreateTextureInTargetSpaceAsync"
			local src = input(texture, name)
			if not (typeof(wtt) == "Instance" and wtt.ClassName == "WrapTextureTransfer") then
				error(`invalid argument #2 to '{name}' (WrapTextureTransfer expected, got {typeof(wtt)})`, 2)
			end
			local part = wrapOf(target, name)
			local decal = wtt.Parent
			if not (decal and decal:IsA("Decal") and decal.Parent == part) then
				error(`{name} needs a WrapTextureTransfer under a Decal on the WrapTarget's MeshPart`, 2)
			end
			local mesh = surface(part.MeshContent, part.MeshId, "MeshPart's", nil)
			local cage = surface(target.CageMeshContent, target.CageMeshId, "cage", target.CageOrigin)
			cage = pruned(cage, wtt.ReferenceCageMeshContent)
			env.task.wait()
			local lo, hi = uvBounds(cage)
			local minB, maxB = wtt.UVMinBound, wtt.UVMaxBound
			lo, hi = if finite(minB) then minB else lo, if finite(maxB) then maxB else hi
			checkBounds(lo, hi)
			local uvOn = across(index(cage))
			local span = hi - lo
			return transfer(src, mesh, Vector2.zero, Vector2.one, function(t, u, v, w)
				local x, y = uvOn(t, u, v, w)
				x, y = (x - lo.X) / span.X, (y - lo.Y) / span.Y
				if x < 0 or x > 1 or y < 0 or y > 1 then
					return nil
				end
				return bilinear(src, x * src.w, y * src.h)
			end)
		end)

		-- PrepareProjectionMeshDataAsync keeps the MeshPart's surface, at the part's
		-- size, with UVs in the decal's texture, for the projected image methods. It
		-- lasts until one of its inputs changes.
		local prepared = {}
		local function shapeOf(content, id)
			-- An EditableMesh can change under the same content.
			local mesh = host.meshFromContent(content)
			local sum = 0
			for _, t in mesh and host.meshSurface(mesh) or {} do
				for k = 1, 3 do
					local p, uv = t.p[k], t.uv[k]
					sum = (sum * 31 + p.X * 7 + p.Y * 11 + p.Z * 13 + uv.X * 17 + uv.Y * 19) % 1e9
				end
			end
			return mesh or content, id, sum
		end
		local function inputs(wtt)
			local decal = wtt.Parent
			local part = decal and decal:IsA("Decal") and decal.Parent
			local target = part and part:IsA("MeshPart") and part:FindFirstChildOfClass("WrapTarget")
			if not target or not part:FindFirstAncestorOfClass("DataModel") then
				return nil
			end
			local list = { decal, part, target, part.Size, part.MeshSize, target.CageOrigin, wtt.UVMinBound, wtt.UVMaxBound }
			for _, m in {
				{ part.MeshContent, part.MeshId },
				{ target.CageMeshContent, target.CageMeshId },
				{ wtt.ReferenceCageMeshContent, "" },
			} do
				for _, v in { shapeOf(m[1], m[2]) } do
					table.insert(list, v)
				end
			end
			return list, part, target
		end
		local function same(a, b)
			for i, v in a do
				if b[i] ~= v then
					return false
				end
			end
			return #a == #b
		end
		function host.preparedSurface(wtt)
			local p = prepared[wtt]
			local now = p and not host.isDestroyed(wtt) and inputs(wtt)
			if not now or not same(p.inputs, now) then
				prepared[wtt] = nil
				return nil
			end
			return p.tris
		end
		method("WrapTextureTransfer", "PrepareProjectionMeshDataAsync", function(wtt)
			local name = "PrepareProjectionMeshDataAsync"
			local before, part, target = inputs(wtt)
			if
				not before
				or (part.MeshId == "" and part.MeshContent.SourceType == Enum.ContentSourceType.None)
				or (target.CageMeshId == "" and target.CageMeshContent.SourceType == Enum.ContentSourceType.None)
			then
				error(`{name}: Expected a Decal on a MeshPart with mesh content and a valid WrapTarget in a DataModel.`, 0)
			end
			prepared[wtt] = nil
			local mesh = surface(part.MeshContent, part.MeshId, "MeshPart's", nil)
			local cage = pruned(surface(target.CageMeshContent, target.CageMeshId, "cage", target.CageOrigin), wtt.ReferenceCageMeshContent)
			local lo, hi = uvBounds(cage)
			local minB, maxB = wtt.UVMinBound, wtt.UVMaxBound
			lo, hi = if finite(minB) then minB else lo, if finite(maxB) then maxB else hi
			checkBounds(lo, hi)
			local uvOn = across(index(cage))
			local size, meshSize = part.Size, part.MeshSize
			local scale = if meshSize.X > 0 and meshSize.Y > 0 and meshSize.Z > 0 then size / meshSize else Vector3.one
			local tris = {}
			for _, t in mesh do
				local out, inside = { p = {}, uv = {}, n = {} }, false
				-- Read just inside each corner, so faces that meet at a seam of the cage
				-- each take their own side's UVs, then carried back out to the corner.
				local E, seen, sum = 0.0005, {}, Vector2.zero
				for k = 1, 3 do
					local w = { E, E, E }
					w[k] = 1 - 2 * E
					seen[k] = Vector2.new(uvOn(t, w[1], w[2], w[3]))
					sum += seen[k]
				end
				for k = 1, 3 do
					local uv = (seen[k] - sum * E) / (1 - 3 * E)
					local x, y = uv.X, uv.Y
					x, y = (x - lo.X) / (hi.X - lo.X), (y - lo.Y) / (hi.Y - lo.Y)
					out.p[k] = Vector3.new(t[k * 3 - 2], t[k * 3 - 1], t[k * 3]) * scale
					out.uv[k] = Vector2.new(x, y)
					inside = inside or (x >= 0 and x <= 1 and y >= 0 and y <= 1)
				end
				local n = (out.p[2] - out.p[1]):Cross(out.p[3] - out.p[1])
				for k = 1, 3 do
					local own = t.n and t.n[k]
					out.n[k] = if own and own.Magnitude > 1e-9 then (own / scale).Unit else n
				end
				if inside and n.Magnitude > 1e-12 then
					table.insert(tris, out)
				end
			end
			if #tris == 0 then
				error(`{name}: The cage covers none of the mesh`, 0)
			end
			env.task.wait()
			local after = inputs(wtt)
			if not after or not same(before, after) then
				error(`{name}: The mesh, cage or hierarchy changed during preparation`, 0)
			end
			prepared[wtt] = { inputs = after, tris = tris }
		end)
	end)()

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
