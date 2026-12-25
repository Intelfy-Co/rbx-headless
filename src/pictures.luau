-- Pictures of what a player sees, drawn by src/painter.rs from the layout. The rules
-- come from Studio's own screenshots, compared pixel by pixel.
return function(host, env)
	local headless = env.headless
	local TEXT = { TextLabel = true, TextButton = true, TextBox = true }
	local IMAGE = { ImageLabel = true, ImageButton = true }
	-- What each style is drawn from.
	local STYLES = {
		[Enum.FrameStyle.ChatBlue] = "ui/dialog_blue",
		[Enum.FrameStyle.ChatGreen] = "ui/dialog_green",
		[Enum.FrameStyle.ChatRed] = "ui/dialog_red",
		[Enum.FrameStyle.RobloxSquare] = "blackBkg_square",
		[Enum.FrameStyle.RobloxRound] = "blackBkg_round",
		[Enum.FrameStyle.DropShadow] = "ui/newBkg_square",
		[Enum.ButtonStyle.RobloxButtonDefault] = "ui/btn_red",
		[Enum.ButtonStyle.RobloxButton] = "ui/btn_grey",
		[Enum.ButtonStyle.RobloxRoundButton] = "ui/btn_newGrey",
		[Enum.ButtonStyle.RobloxRoundDefaultButton] = "ui/btn_newBlue",
		[Enum.ButtonStyle.RobloxRoundDropdownButton] = "ui/btn_newWhite",
	}
	-- What a button of a style shows under the mouse, or held.
	local GLOWS = {
		["ui/btn_red"] = "ui/btn_redGlow",
		["ui/btn_newGrey"] = "ui/btn_newGreyGlow",
		["ui/btn_newBlue"] = "ui/btn_newBlueGlow",
		["ui/btn_newWhite"] = "ui/btn_newWhiteGlow",
	}
	-- How far in from its edges each style keeps its corners, and what a side is divided by
	-- for that when it is short.
	local EDGES = {
		["blackBkg_square"] = { 7, 2 },
		["blackBkg_round"] = { 7, 2 },
		["ui/newBkg_square"] = { 10, 4 },
		["ui/btn_red"] = { 8, 5 },
		["ui/btn_grey"] = { 8, 5 },
		["ui/btn_newGrey"] = { 6, 3.6 },
		["ui/btn_newBlue"] = { 6, 3.6 },
		["ui/btn_newWhite"] = { 6, 3.6 },
	}
	local STYLED = {
		Frame = Enum.FrameStyle.Custom,
		TextButton = Enum.ButtonStyle.Custom,
		ImageButton = Enum.ButtonStyle.Custom,
	}
	local function rgb(c)
		return { c.R * 255, c.G * 255, c.B * 255 }
	end
	-- What an object's background is filled with. AutoButtonColor takes 0.7 of a button's
	-- color under the mouse and brings it 0.3 of the way to white while it is held, as
	-- measured in Studio. Its image and border keep theirs.
	local function backing(o)
		local color = rgb(o.BackgroundColor3)
		if o:IsA("GuiButton") and o.AutoButtonColor then
			local state = o.GuiState
			local add = if state == Enum.GuiState.Press then 76.5 elseif state == Enum.GuiState.Hover then 0 else nil
			if add then
				for i, v in color do
					color[i] = v * 0.7 + add
				end
			end
		end
		return color
	end
	local function round(v)
		return math.floor(v + 0.5)
	end
	-- What an object holds of a class, those its styles give it included.
	local function held(o, class)
		local out = {}
		for _, child in o:GetChildren() do
			if child.ClassName == class then
				table.insert(out, child)
			end
		end
		for _, part in host.styledParts(o, class) do
			table.insert(out, part)
		end
		return out
	end
	local function enabled(o, class)
		for _, child in held(o, class) do
			if child.Enabled then
				return child
			end
		end
		return nil
	end
	-- A UIGradient over a rectangle, or nil.
	local function gradientOf(o, rect)
		local g = enabled(o, "UIGradient")
		if not g then
			return nil
		end
		local colors, clears = {}, {}
		for _, k in g.Color.Keypoints do
			table.insert(colors, { k.Time, k.Value.R, k.Value.G, k.Value.B })
		end
		for _, k in g.Transparency.Keypoints do
			table.insert(clears, { k.Time, k.Value })
		end
		return {
			colors = colors,
			clears = clears,
			rect = rect,
			rotation = g.Rotation,
			offset = { g.Offset.X, g.Offset.Y },
		}
	end
	local CORNERS = { "TopLeftRadius", "TopRightRadius", "BottomRightRadius", "BottomLeftRadius" }
	-- The four radii, or nil for square corners.
	local function radiusOf(o, w, h, f)
		local corner = held(o, "UICorner")[1]
		if not corner then
			return nil
		end
		local out, any = {}, false
		for i, key in CORNERS do
			local r = corner[key]
			out[i] = math.clamp(r.Scale * math.min(w, h) + r.Offset * f, 0, math.min(w, h) / 2)
			any = any or out[i] > 0
		end
		return if any then out else nil
	end
	host.cornersOf = radiusOf
	local function widened(radius, by)
		local out = {}
		for i, r in radius do
			out[i] = math.max(0, r + by)
		end
		return out
	end

	-- Turns what a frame draws by an angle about a point of it.
	local function turned(turn, degrees, x, y)
		if degrees == 0 then
			return turn
		end
		local a = math.rad(degrees)
		local c, s = math.cos(a), math.sin(a)
		-- About the point first, then as the frame is.
		local dx, dy = x - c * x + s * y, y - s * x - c * y
		return {
			turn[1] * c - turn[2] * s,
			turn[2] * c + turn[1] * s,
			turn[1] * dx - turn[2] * dy + turn[3],
			turn[2] * dx + turn[1] * dy + turn[4],
		}
	end

	-- The pixels a Content names, or nil: an EditableImage's own, those of a fixture in
	-- headless.images, a file in the assets folder, or one that Studio brings.
	local function pictureOf(content, seen, parts, dense, small)
		if content.SourceType == Enum.ContentSourceType.Object then
			local fixture = host.imageFixture(content.Object)
			return fixture and host.picture(fixture.Size.X, fixture.Size.Y, fixture.Pixels, small)
		end
		local uri = content.Uri
		if not uri or uri == "" then
			return nil
		end
		if seen[uri] == nil then
			local found
			local id = tonumber(string.match(uri, "^rbxassetid://(%d+)$") or string.match(uri, "[?&]id=(%d+)") or "")
			local all = headless.images or {}
			local fixture = all[uri] or (id and all[id])
			local own = string.match(uri, "^rbxasset://(.+)$")
			if host.takenPictures[uri] then
				found = host.takenPictures[uri]
			elseif fixture then
				local size = fixture.Size or Vector2.one
				local data = fixture.Pixels
				if not data then
					local c = fixture.Color or Color3.new(1, 1, 1)
					local one = bit32.bor(
						round(c.R * 255),
						bit32.lshift(round(c.G * 255), 8),
						bit32.lshift(round(c.B * 255), 16),
						bit32.lshift(round((1 - (fixture.Transparency or 0)) * 255), 24)
					)
					data = buffer.create(size.X * size.Y * 4)
					for i = 0, size.X * size.Y - 1 do
						buffer.writeu32(data, i * 4, one)
					end
				end
				found = host.picture(size.X, size.Y, data, small)
			elseif own then
				local part
				found, part = host.studioPicture((string.gsub(own, "\\", "/")), dense)
				parts[uri] = part
			elseif id and host.localPicture then
				found = host.localPicture(id)
			end
			if not found then
				headless.missingAssets[uri] = true
			end
			seen[uri] = found or false
		end
		return seen[uri] or nil, parts[uri]
	end

	local views = host.views(host, env)
	-- Whether edges run across pixels.
	local function slanted(look)
		return math.abs(look.turn[1] * look.turn[2]) > 1e-6
	end
	local function draw(canvas, gui, dense, offset, size)
		local paint, within
		local seen = {}
		local parts = {}
		-- Draws an image, or a part of one, with its edges kept: how much of the image
		-- each takes, left, top, right and bottom, and how much of the screen. Turned
		-- or with round corners, its nine patches are drawn on their own, as Studio does.
		local function sliced(entry, look, keep, take)
			local r = entry.rect
			-- Edges that do not fit are all made smaller alike.
			local size = math.min(
				1,
				(r[3] - r[1]) / math.max(take[1] + take[3], 1e-9),
				(r[4] - r[2]) / math.max(take[2] + take[4], 1e-9)
			)
			for i = 1, 4 do
				take[i] *= size
			end
			entry.slice = { keep[1], keep[2], keep[3], keep[4], take[1], take[2], take[3], take[4] }
			if not entry.radius and not look.spun then
				canvas:image(entry)
				return
			end
			entry.slice = nil
			local function cuts(a, b, first, last)
				return { a, a + first, b - last, b }
			end
			local q = entry.from
			local xs, ys = cuts(r[1], r[3], take[1], take[3]), cuts(r[2], r[4], take[2], take[4])
			local us = { q[1], q[1] + keep[1], q[3] - keep[3], q[3] }
			local vs = { q[2], q[2] + keep[2], q[4] - keep[4], q[4] }
			-- Each has the corners of the whole, whatever its own size is.
			entry.soft = look.spun
			for i = 1, 3 do
				for j = 1, 3 do
					local w, h = xs[i + 1] - xs[i], ys[j + 1] - ys[j]
					if w > 0 and h > 0 then
						entry.rect = { xs[i], ys[j], xs[i + 1], ys[j + 1] }
						entry.from = { us[i], vs[j], us[i + 1], vs[j + 1] }
						canvas:image(entry)
					end
				end
			end
		end
		-- An image as its ScaleType lays it out.
		local function image(o, look, f)
			local clear = o.ImageTransparency
			if clear >= 1 then
				return
			end
			local found, part
			if o:IsA("ImageButton") then
				-- What a button shows under the mouse, or held, in its image's place.
				local state = o.GuiState
				local other = if state == Enum.GuiState.Hover then o.HoverImageContent elseif state == Enum.GuiState.Press then o.PressedImageContent else nil
				if other and other.SourceType ~= Enum.ContentSourceType.None then
					found, part = pictureOf(other, seen, parts, dense)
				end
			end
			if not found then
				found, part = pictureOf(o.ImageContent, seen, parts, dense)
			end
			local rect = look.rect
			local w, h = rect[3] - rect[1], rect[4] - rect[2]
			if not found or w <= 0 or h <= 0 then
				return
			end
			part = part or 1
			local wide, high = found:size()
			local from = { 0, 0, wide, high }
			local at, size = o.ImageRectOffset * part, o.ImageRectSize * part
			local whole, cut = size.X == 0 or size.Y == 0, false
			if not whole then
				-- What lies outside the image is left out.
				local a, b = Vector2.zero, Vector2.new(wide, high)
				local here, there = at:Max(a):Min(b), (at + size):Max(a):Min(b)
				from = { here.X, here.Y, there.X, there.Y }
				wide, high = math.abs(there.X - here.X), math.abs(there.Y - here.Y)
				if there ~= at + size or here ~= at then
					-- It is not repeated then.
					cut = true
				end
			end
			local entry = {
				rect = rect,
				from = from,
				image = found,
				nearest = o.ResampleMode == Enum.ResamplerMode.Pixelated,
				radius = look.radius,
				color = rgb(o.ImageColor3),
				clear = clear,
				gradient = gradientOf(o, rect),
				turn = look.turn,
				clip = look.clip,
			}
			local mode = o.ScaleType
			if mode == Enum.ScaleType.Fit then
				local size = math.min(w / wide, h / high)
				local dx, dy = (w - wide * size) / 2, (h - high * size) / 2
				entry.rect = { rect[1] + dx, rect[2] + dy, rect[3] - dx, rect[4] - dy }
			elseif mode == Enum.ScaleType.Crop then
				local size = math.max(w / wide, h / high)
				local dx = (from[3] - from[1]) * (1 - w / size / wide) / 2
				local dy = (from[4] - from[2]) * (1 - h / size / high) / 2
				entry.from = { from[1] + dx, from[2] + dy, from[3] - dx, from[4] - dy }
			elseif mode == Enum.ScaleType.Tile and not cut then
				local tile = o.TileSize
				entry.tile = { tile.X.Scale * w + tile.X.Offset * f, tile.Y.Scale * h + tile.Y.Offset * f }
				entry.wrap = whole
				if entry.tile[1] <= 0 or entry.tile[2] <= 0 then
					return
				end
			elseif mode == Enum.ScaleType.Slice then
				local c, k = o.SliceCenter, o.SliceScale * dense
				local keep = { c.Min.X, c.Min.Y, wide / part - c.Max.X, high / part - c.Max.Y }
				local take = {}
				for i, v in keep do
					take[i] = v * k
					keep[i] = v * part
				end
				sliced(entry, look, keep, take)
				return
			end
			canvas:image(entry)
		end
		-- The looks FrameStyle and ButtonStyle name are images with their edges kept.
		local function styled(o, look, gradient)
			local style = STYLES[o.Style]
			local glow = GLOWS[style]
			if glow and (o.GuiState == Enum.GuiState.Hover or o.GuiState == Enum.GuiState.Press) then
				style = glow
			end
			local found, part = pictureOf(Content.fromUri("rbxasset://textures/" .. style .. ".png"), seen, parts, dense)
			if not found then
				return
			end
			part = part or 1
			local wide, high = found:size()
			local rect = look.rect
			local side = math.min(rect[3] - rect[1], rect[4] - rect[2]) / dense
			local edge = EDGES[STYLES[o.Style]]
			-- Those of the chat's are 7 wide. The others keep a third of the image, on a
			-- whole number of units of the screen.
			local keep = if edge then wide / 3 else 7 * part
			local take = dense * (if edge then math.min(edge[1], math.floor((side + 1) / edge[2] + 1e-4)) else math.min(7, side / 2))
			keep, take = { keep, keep, keep, keep }, { take, take, take, take }
			sliced({
				rect = look.rect,
				from = { 0, 0, wide, high },
				image = found,
				radius = look.radius,
				gradient = gradient,
				color = { 255, 255, 255 },
				clear = 0,
				turn = look.turn,
				clip = look.clip,
			}, look, keep, take)
		end
		-- The bars of a ScrollingFrame: an image for each end and one between them.
		local function bars(o, look)
			local clear, shown = o.ScrollBarImageTransparency, host.scrollBars(o)
			if clear >= 1 or shown.thick <= 0 then
				return
			end
			local rect = look.rect
			local thick = shown.thick * dense
			local function bar(across)
				local axis = if across then "X" else "Y"
				-- In whole units of the screen.
				local track = shown.window[axis]
				local long = math.max(round(track * math.min(1, track / shown.canvas[axis])), 2 * shown.thick + 1)
				local limit = shown.limit[axis]
				local at = if limit > 0 then math.floor(math.clamp(o.CanvasPosition[axis] / limit, 0, 1) * (track - long) + 1e-4) else 0
				at *= dense
				long *= dense
				local cuts = { at, at + thick, at + long - thick, at + long }
				for i, key in { "TopImageContent", "MidImageContent", "BottomImageContent" } do
					local found = pictureOf(o[key], seen, parts, dense)
					if not found or cuts[i + 1] <= cuts[i] then
						continue
					end
					local wide, high = found:size()
					local entry = {
						from = { 0, 0, wide, high },
						image = found,
						color = rgb(o.ScrollBarImageColor3),
						clear = clear,
						turn = look.turn,
						clip = look.clip,
					}
					if across then
						-- A bar along the bottom is one on the side turned to the left.
						local x, y = rect[1] + round(cuts[i]), rect[4] - round(thick)
						local w, h = round(cuts[i + 1]) - round(cuts[i]), round(thick)
						local cx, cy = x + w / 2, y + h / 2
						entry.rect = { cx - h / 2, cy - w / 2, cx + h / 2, cy + w / 2 }
						entry.turn = turned(look.turn, -90, cx, cy)
					else
						local left = o.VerticalScrollBarPosition == Enum.VerticalScrollBarPosition.Left
						local x = if left then rect[1] else rect[3] - round(thick)
						entry.rect = { x, rect[2] + round(cuts[i]), x + round(thick), rect[2] + round(cuts[i + 1]) }
					end
					canvas:image(entry)
				end
			end
			if shown.down then
				bar(false)
			end
			if shown.across then
				bar(true)
			end
		end
		-- The children of a class that are switched on, in the order they are drawn: by
		-- ZIndex, and of two alike the later one first.
		local function layered(o, class)
			local out = {}
			for i, child in held(o, class) do
				if child.Enabled then
					table.insert(out, { o = child, z = child.ZIndex, i = i })
				end
			end
			table.sort(out, function(a, b)
				return if a.z ~= b.z then a.z < b.z else a.i > b.i
			end)
			return out
		end
		local text
		-- The shadows of a rectangle, those under it or those cast into it.
		local function shadows(o, rect, look, f, inset, behind)
			for _, entry in layered(o, "UIShadow") do
				local s = entry.o
				if s.Inset ~= inset or s.Transparency >= 1 then
					continue
				end
				local w, h = rect[3] - rect[1], rect[4] - rect[2]
				local blur = s.BlurRadius
				local sigma = math.max(0, blur.Scale * math.min(w, h) + blur.Offset * f) / 2
				local x, y = s.Offset.X.Scale * w + s.Offset.X.Offset * f, s.Offset.Y.Scale * h + s.Offset.Y.Offset * f
				-- Its Spread is what both sides together grow by.
				local wide = (s.Spread.X.Scale * w + s.Spread.X.Offset * f) / 2
				local high = (s.Spread.Y.Scale * h + s.Spread.Y.Offset * f) / 2
				if s.Mode == Enum.ApplyShadowMode.Text then
					-- It lies between the background and the text, and counts in the screen's
					-- own pixels. An object without text has none.
					if behind and TEXT[o.ClassName] then
						text(o, look, f, {
							color = rgb(s.Color),
							clear = s.Transparency,
							x = x / dense,
							y = y / dense,
							sigma = sigma / dense,
						})
					end
					continue
				elseif behind then
					continue
				end
				if inset then
					wide, high = -wide, -high
				end
				canvas:shadow({
					rect = { rect[1] + x - wide, rect[2] + y - high, rect[3] + x + wide, rect[4] + y + high },
					radius = look.radius and widened(look.radius, math.min(wide, high)),
					sigma = sigma,
					within = if inset then rect else nil,
					without = if not inset and not s.ShowBehindParent then rect else nil,
					edge = look.radius,
					soft = slanted(look),
					turn = look.turn,
					clip = look.clip,
					color = rgb(s.Color),
					clear = s.Transparency,
				})
			end
		end
		local function strokes(o, rect, radius, look, f)
			for _, entry in layered(o, "UIStroke") do
				local s = entry.o
				if TEXT[o.ClassName] and s.ApplyStrokeMode == Enum.ApplyStrokeMode.Contextual then
					continue
				end
				local wide = s.Thickness * f
				if s.StrokeSizingMode == Enum.StrokeSizingMode.ScaledSize then
					wide = s.Thickness * math.min(rect[3] - rect[1], rect[4] - rect[2])
				end
				local place = s.BorderStrokePosition.Name
				local out = if place == "Outer" then wide elseif place == "Center" then wide / 2 else 0
				local into = wide - out
				local away = s.BorderOffset
				local by = away.Scale * math.min(rect[3] - rect[1], rect[4] - rect[2]) + away.Offset * f
				local join = s.LineJoinMode.Name
				-- Corners take their shape from the stroke alone, except that a round one
				-- goes along with the object's.
				local corner = if radius and join == "Round" then widened(radius, out + by) else math.max(out, 0)
				out += by
				into -= by
				local function grown(by)
					return { rect[1] - by, rect[2] - by, rect[3] + by, rect[4] + by }
				end
				canvas:fill({
					rect = grown(out),
					hole = grown(-into),
					radius = corner,
					inner = if radius then widened(radius, -into) else 0,
					join = join,
					ends = if radius then 0.2 else 0,
					turn = look.turn,
					clip = look.clip,
					color = rgb(s.Color),
					clear = s.Transparency,
					gradient = gradientOf(s, rect),
				})
			end
		end
		-- A bar behind selected text, or the text cursor.
		local function bar(o, look, entry, at, size, color)
			local x, y = round(at.X), round(at.Y)
			canvas:fill({
				rect = { x, y, round(at.X + size.X), round(at.Y + size.Y) },
				soft = slanted(look),
				turn = look.turn,
				clip = look.clip,
				color = color,
				clear = entry.clear,
				gradient = gradientOf(o, look.rect),
			})
		end
		function text(o, look, f, shade)
			local caret = o.ClassName == "TextBox" and not shade and host.caretOf(o) or nil
			local list = host.textDrawn(o, if caret then o.Text else nil)
			if not list then
				return
			end
			look = within(o, look)
			local at, room = host.textPlace(o)
			local origin = at
			if caret then
				at += caret.by
			end
			at = (at + offset) * dense
			room *= dense
			local box = { at.X, at.Y, at.X + room.X, at.Y + room.Y }
			local entry = {
				rect = box,
				dense = dense,
				across = if o.TextXAlignment == Enum.TextXAlignment.Left then 0 elseif o.TextXAlignment == Enum.TextXAlignment.Right then 1 else 0.5,
				down = if o.TextYAlignment == Enum.TextYAlignment.Top then 0 elseif o.TextYAlignment == Enum.TextYAlignment.Bottom then 1 else 0.5,
				turn = look.turn,
				clip = look.clip,
				gradient = gradientOf(o, look.rect),
			}
			for k, v in list do
				entry[k] = v
			end
			if shade then
				-- Its shadow alone, blurred on a layer of its own.
				entry.color, entry.clear, entry.plain, entry.gradient = shade.color, shade.clear, true, nil
				entry.shift = { shade.x, shade.y }
				if shade.sigma <= 0 then
					canvas:text(entry)
					return
				end
				entry.clear = 0
				canvas:push()
				canvas:text(entry)
				canvas:blur(shade.sigma)
				canvas:pop({
					rect = { -1e6, -1e6, 1e6, 1e6 },
					turn = { 1, 0, 0, 0 },
					clip = look.clip,
					color = { 255, 255, 255 },
					clear = shade.clear,
				})
				return
			end
			if o.TextStrokeTransparency < 1 then
				local under = table.clone(entry)
				under.color, under.clear, under.plain = rgb(o.TextStrokeColor3), o.TextStrokeTransparency, true
				-- The text once more a pixel away along each diagonal.
				for _, by in { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } } do
					under.shift = by
					canvas:text(under)
				end
			end
			for _, sorted in layered(o, "UIStroke") do
				local s = sorted.o
				if s.ApplyStrokeMode == Enum.ApplyStrokeMode.Contextual then
					local under = table.clone(entry)
					under.color, under.clear, under.swell = rgb(s.Color), s.Transparency, s.Thickness * f
					under.gradient, under.plain = gradientOf(s, look.rect) or entry.gradient, true
					canvas:text(under)
				end
			end
			entry.widen = f
			entry.color = entry.color or rgb(o.TextColor3)
			entry.clear = entry.clear or o.TextTransparency
			if caret then
				-- What is selected is white on blue.
				for _, m in caret.marks do
					bar(o, look, entry, (origin + m.at + offset) * dense, m.size * dense, { 107, 161, 249 })
				end
				if caret.from then
					entry.picked = { caret.from, caret.to }
				end
			end
			canvas:text(entry)
			if caret and caret.at then
				bar(o, look, entry, (origin + caret.at + offset) * dense, Vector2.new(1, caret.high) * dense, entry.color)
			end
		end
		-- An old border: what is left of the rectangle within it, and the border itself.
		local function edged(o, look, radius, gradient)
			local rect = look.rect
			local edge = o.BorderSizePixel * dense
			if edge <= 0 or radius or held(o, "UICorner")[1] then
				return rect, nil
			end
			local mode = o.BorderMode.Name
			local out = if mode == "Outline" then edge elseif mode == "Middle" then edge / 2 else 0
			local into = edge - out
			local box = { rect[1] + round(into), rect[2] + round(into), rect[3] - round(into), rect[4] - round(into) }
			return box,
				{
					rect = { rect[1] - round(out), rect[2] - round(out), rect[3] + round(out), rect[4] + round(out) },
					hole = box,
					soft = slanted(look),
					turn = look.turn,
					clip = look.clip,
					color = rgb(o.BorderColor3),
					clear = o.BackgroundTransparency,
					gradient = gradient,
				}
		end
		-- One object, without what it holds.
		local function own(o, look, f)
			local rect = look.rect
			local w, h = rect[3] - rect[1], rect[4] - rect[2]
			local radius = radiusOf(o, w, h, f)
			look.radius = radius
			local gradient = gradientOf(o, rect)
			local clear = o.BackgroundTransparency
			shadows(o, rect, look, f, false)
			if STYLED[o.ClassName] and o.Style ~= STYLED[o.ClassName] then
				if w > 0 and h > 0 then
					styled(o, look, gradient)
				end
			elseif clear < 1 and w > 0 and h > 0 and o.ClassName ~= "CanvasGroup" then
				local box, ring = edged(o, look, radius, gradient)
				canvas:fill({
					rect = box,
					radius = radius,
					soft = slanted(look) and not radius,
					turn = look.turn,
					clip = look.clip,
					color = backing(o),
					clear = clear,
					gradient = gradient,
				})
				if ring then
					canvas:fill(ring)
				end
			end
			if IMAGE[o.ClassName] then
				image(o, look, f)
			end
			shadows(o, rect, look, f, true)
			if o.ClassName == "ScrollingFrame" then
				bars(o, look)
			end
			strokes(o, rect, radius, look, f)
			if TEXT[o.ClassName] then
				shadows(o, rect, look, f, false, true)
				text(o, look, f)
			end
		end
		local function lookOf(o, look)
			local at, size = (host.guiLayout(o, false) + offset) * dense, host.guiLayout(o, true) * dense
			local rect = { round(at.X), round(at.Y), round(at.X + size.X), round(at.Y + size.Y) }
			-- A negative size reaches back from the position.
			rect = {
				math.min(rect[1], rect[3]),
				math.min(rect[2], rect[4]),
				math.max(rect[1], rect[3]),
				math.max(rect[2], rect[4]),
			}
			return {
				rect = rect,
				clip = look.clip,
				turn = turned(look.turn, o.Rotation, at.X + size.X / 2, at.Y + size.Y / 2),
				spun = look.spun or o.Rotation ~= 0,
			}
		end
		function within(o, look)
			local clip = look.clip
			if o.ClipsDescendants and not look.spun then
				local r = look.rect
				if o.ClassName == "ScrollingFrame" then
					-- Not over its bars.
					local shown = host.scrollBars(o)
					local thick = round(shown.edge * dense)
					local left = o.VerticalScrollBarPosition == Enum.VerticalScrollBarPosition.Left
					r = {
						r[1] + (if shown.down and left then thick else 0),
						r[2],
						r[3] - (if shown.down and not left then thick else 0),
						r[4] - (if shown.across then thick else 0),
					}
				end
				clip = if clip
					then {
						math.max(clip[1], r[1]),
						math.max(clip[2], r[2]),
						math.min(clip[3], r[3]),
						math.min(clip[4], r[4]),
					}
					else r
			end
			return { clip = clip, turn = look.turn, spun = look.spun, rect = look.rect }
		end
		local function ordered(parent)
			local list = {}
			for i, child in host.guiChildren(parent) do
				if child.Visible then
					table.insert(list, { o = child, z = child.ZIndex, i = i })
				end
			end
			table.sort(list, function(a, b)
				return if a.z ~= b.z then a.z < b.z else a.i < b.i
			end)
			return list
		end
		-- A CanvasGroup is drawn apart, with what `fill` adds, and laid down as one.
		local function grouped(o, look, f, clip, fill)
			local rect = look.rect
			local radius = radiusOf(o, rect[3] - rect[1], rect[4] - rect[2], f)
			canvas:push()
			local clear = o.BackgroundTransparency
			if clear < 1 then
				canvas:fill({ rect = rect, turn = look.turn, clip = look.clip, color = rgb(o.BackgroundColor3), clear = clear })
			end
			if fill then
				fill()
			end
			canvas:pop({
				rect = rect,
				radius = radius,
				turn = look.turn,
				clip = clip,
				color = rgb(o.GroupColor3),
				clear = o.GroupTransparency,
				gradient = gradientOf(o, rect),
			})
			strokes(o, rect, radius, look, f)
		end
		-- A ViewportFrame's image has its background in it.
		local function framed(o, look, f)
			local rect = look.rect
			local w, h = rect[3] - rect[1], rect[4] - rect[2]
			local radius = radiusOf(o, w, h, f)
			local fine = canvas:zoom()
			local wide, high = round(w * fine), round(h * fine)
			-- Only what is in a PlayerGui has one.
			local shown = o:FindFirstAncestorOfClass("PlayerGui") ~= nil
			local seen = shown and wide > 0 and high > 0 and wide * high < 2 ^ 25
			local picture = seen and views.frame(o, wide, high)
			shadows(o, rect, look, f, false)
			canvas:push()
			if shown and not picture and o.BackgroundTransparency < 1 then
				canvas:fill({
					rect = rect,
					turn = look.turn,
					clip = look.clip,
					color = rgb(o.BackgroundColor3),
					clear = o.BackgroundTransparency,
				})
			end
			if picture then
				canvas:image({
					image = picture,
					rect = rect,
					from = { 0, 0, picture:size() },
					turn = look.turn,
					clip = look.clip,
					color = { 255, 255, 255 },
					clear = 0,
				})
			end
			canvas:pop({
				rect = rect,
				radius = radius,
				turn = look.turn,
				clip = look.clip,
				color = rgb(o.ImageColor3),
				clear = o.ImageTransparency,
				gradient = gradientOf(o, rect),
			})
			if o.BackgroundTransparency < 1 then
				local _, ring = edged(o, look, radius)
				if ring then
					canvas:fill(ring)
				end
			end
			shadows(o, rect, look, f, true)
			strokes(o, rect, radius, look, f)
		end
		function paint(o, look)
			local f = host.guiScale(o) * dense
			look = lookOf(o, look)
			local inside = within(o, look)
			local function children()
				for _, child in ordered(o) do
					paint(child.o, inside)
				end
			end
			if o.ClassName == "CanvasGroup" then
				grouped(o, look, f, inside.clip, children)
			elseif o.ClassName == "ViewportFrame" then
				framed(o, look, f)
				children()
			else
				own(o, look, f)
				children()
			end
		end
		local look = { turn = { 1, 0, 0, 0 }, spun = false }
		if size and gui.ClipsDescendants then
			local x, y = round(offset.X * dense), round(offset.Y * dense)
			look.clip = { x, y, x + round(size.X * dense), y + round(size.Y * dense) }
		end
		if gui.ZIndexBehavior == Enum.ZIndexBehavior.Sibling then
			for _, child in ordered(gui) do
				paint(child.o, look)
			end
			return
		end
		-- With Global order every object of the GUI is sorted by its ZIndex alone. A
		-- CanvasGroup then holds only its background, and nothing clips what is in it.
		local all = {}
		local function gather(parent, around)
			for _, child in host.guiChildren(parent) do
				if child.Visible then
					local own = lookOf(child, around)
					table.insert(all, { o = child, look = own, z = child.ZIndex, i = #all })
					local inside = within(child, own)
					if child.ClassName == "CanvasGroup" then
						inside.clip = nil
					end
					gather(child, inside)
				end
			end
		end
		gather(gui, look)
		table.sort(all, function(a, b)
			return if a.z ~= b.z then a.z < b.z else a.i < b.i
		end)
		for _, entry in all do
			local o, look, f = entry.o, entry.look, host.guiScale(entry.o) * dense
			if o.ClassName == "CanvasGroup" then
				grouped(o, look, f, look.clip)
			elseif o.ClassName == "ViewportFrame" then
				framed(o, look, f)
			else
				own(o, look, f)
			end
		end
	end

	-- Draws a player's screen, `dense` pixels for each unit of the interface.
	host.pictureOf = pictureOf
	host.paintGui = draw
	local boardsOf = host.boards(host)
	local shoot = host.asStyled(function(player, dense, back, world, interface, core)
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			error("Pass the Player whose screen to draw", 3)
		end
		if type(dense) ~= "number" or not (dense > 0 and dense <= 4) then
			error("Scale is a number above 0, up to 4", 3)
		end
		local place = headless.clientGame(player)
		local me = place:GetService("Players").LocalPlayer
		local view = headless.viewport or Vector2.new(1280, 720)
		local w, h = math.max(1, round(view.X * dense)), math.max(1, round(view.Y * dense))
		local canvas = host.canvas(w, h, { round(back.R * 255), round(back.G * 255), round(back.B * 255), 255 })
		if world ~= false then
			local boards, top, eye = boardsOf(place, w, h, dense)
			views.draw(canvas, place, w, h, boards, if interface == false then nil else dense)
			for _, b in if interface == false then {} else top do
				if b.canvas then
					local corner = eye.eye:ToObjectSpace(b.at) * CFrame.new(-b.size[1] / 2, b.size[2] / 2, 0)
					local function three(v)
						return { v.X, v.Y, v.Z }
					end
					canvas:lay({
						at = three(corner.Position),
						across = three(corner.XVector * b.size[1]),
						down = three(corner.YVector * -b.size[2]),
						scale = eye.scale,
						image = host.picture(b.w, b.h, b.canvas:pixels(), false),
					})
				else
					draw(canvas, b.gui, dense, Vector2.new(b.x, b.y), b.size)
				end
			end
		end
		local offset = -host.insetArea(Enum.ScreenInsets.None).Min
		local guis = {}
		local screen = me:FindFirstChildOfClass("PlayerGui")
		for i, gui in if screen and interface ~= false then screen:GetChildren() else {} do
			if gui:IsA("ScreenGui") and gui.Enabled then
				table.insert(guis, { gui = gui, z = gui.DisplayOrder, i = i })
			end
		end
		table.sort(guis, function(a, b)
			return if a.z ~= b.z then a.z < b.z else a.i < b.i
		end)
		for _, entry in guis do
			draw(canvas, entry.gui, dense, offset)
		end
		if screen and interface ~= false and core ~= false then
			local ok, gui
			host.onCopy(me, function()
				ok, gui = pcall(host.coreInterface, player, place, view)
			end)
			if not ok then
				error(gui, 0)
			end
			draw(canvas, gui, dense, Vector2.zero)
			gui:Destroy()
		end
		return canvas, w, h
	end)
	-- What a player's screen shows, as {Size, Pixels, Path}: the pixels are a buffer of
	-- red, green, blue and opacity. With a Path it is saved in the --screenshots
	-- directory too.
	function headless.screenshot(player, options)
		options = options or {}
		local file = options.Path and host.screenshotFile(options.Path)
		local canvas, w, h = shoot(player, options.Scale or 1, options.Background or Color3.new(), options.World, options.Interface, options.Core)
		if file then
			canvas:save(file)
		end
		return { Size = Vector2.new(w, h), Pixels = canvas:pixels(), Path = file }
	end
	-- For MCP's take_screenshot.
	function host.shootTo(id, dense, file, world, interface, core)
		local players = env.game:GetService("Players")
		local player = if id then players:GetPlayerByUserId(id) else players:GetPlayers()[1]
		assert(player, "No such player")
		local canvas, w, h = shoot(player, dense, Color3.new(), world, interface, core)
		canvas:save(file)
		return w, h
	end
	-- A UICorner's CornerRadius reads as its top left one. Setting it sets all four.
	host.beforeReport.TopLeftRadius = function(o)
		host.rawSet(o, "CornerRadius", o.TopLeftRadius)
	end
	-- What CaptureService takes, kept for the images that show it, when screenshots are
	-- saved at all.
	local taken, count = {}, 0
	host.takenPictures = taken
	function host.takePicture(player, uri, shown, core)
		if not host.screenshots then
			return
		end
		count += 1
		local canvas, w, h = shoot(player, 1, Color3.new(), true, shown, core)
		canvas:save(host.screenshotFile(`capture-{count}.png`))
		local picture = host.picture(w, h, canvas:pixels())
		if uri then
			taken[uri] = picture
		end
		return picture
	end
end
