-- Where GUI objects go: sizes and positions, UILayouts, constraints, padding, scale,
-- automatic sizes and scrolling canvases. Roblox documents little of it; this follows
-- the places Studio gave thousands of objects in random trees on 2026-12-22.
return function(host, env, heartbeat)
	local method, property = host.method, host.property
	local headless = env.headless
	local layout
	local area, arrange, arrangeIn, canvasOf, sizeIn, holds, roomOf, flexes
	local measuring, extending = {}, {}
	-- One reading of the layout keeps what it works out, since the tree does not
	-- change during it.
	local memo = { depth = 0, ctx = 0, cache = {} }
	local function memoized(kind, fn)
		return function(obj, a, b, c)
			local slot = memo.cache[memo.ctx]
			if not slot then
				slot = {}
				memo.cache[memo.ctx] = slot
			end
			local key = kind .. tostring(a)
			local byKind = slot[key]
			if not byKind then
				byKind = {}
				slot[key] = byKind
			end
			local hit = byKind[obj]
			if hit and hit.b == b and hit.c == c then
				return table.unpack(hit.r, 1, hit.r.n)
			end
			local r = table.pack(fn(obj, a, b, c))
			byKind[obj] = { b = b, c = c, r = r }
			return table.unpack(r, 1, r.n)
		end
	end
	-- Outermost calls start with an empty memo, since the tree may have changed.
	local function reading(fn)
		return function(...)
			if memo.depth > 0 then
				return fn(...)
			end
			memo.depth = 1
			table.clear(memo.cache)
			local r = table.pack(pcall(fn, ...))
			memo.depth = 0
			table.clear(memo.cache)
			if not r[1] then
				error(r[2], 0)
			end
			return table.unpack(r, 2, r.n)
		end
	end
	-- A UIScale scales its parent GuiObject and what it holds, or what a
	-- LayerCollector holds, about the object's AnchorPoint. An area's factor is the
	-- product of the scales of its object and the GUI objects above it; offsets in
	-- the area scale by it.
	local function uiScale(obj)
		local s = obj:FindFirstChildOfClass("UIScale")
		return if s then math.max(s.Scale, 0) else 1
	end
	local function factorOf(obj)
		local f = 1
		while obj and obj:IsA("GuiBase2d") do
			f *= uiScale(obj)
			obj = obj.Parent
		end
		return f
	end
	local function scaled(value, box, f)
		return Vector2.new(box.X * value.X.Scale + f * value.X.Offset, box.Y * value.Y.Scale + f * value.Y.Offset)
	end
	-- An object's Size in a box, both of whose scales follow one axis with SizeConstraint.
	local function sized(obj, box, f)
		local by = obj.SizeConstraint
		if by == Enum.SizeConstraint.RelativeXX then
			box = Vector2.new(box.X, box.X)
		elseif by == Enum.SizeConstraint.RelativeYY then
			box = Vector2.new(box.Y, box.Y)
		end
		return scaled(obj:GetStyled("Size"), box, f)
	end
	-- A UIPadding's top-left and bottom-right insets, relative to the padded size.
	local function padding(obj, size, f)
		local p = obj:FindFirstChildOfClass("UIPadding")
		if not p then
			return Vector2.zero, Vector2.zero
		end
		local function px(u, along)
			return along * u.Scale + f * u.Offset
		end
		return Vector2.new(px(p.PaddingLeft, size.X), px(p.PaddingTop, size.Y)),
			Vector2.new(px(p.PaddingRight, size.X), px(p.PaddingBottom, size.Y))
	end
	-- What an object's border and UIPadding leave of its box. An Inset border lies in
	-- the box and a Middle one half in it. Insets wider than the box leave the box they
	-- cover past the other side.
	local function inner(obj, origin, size, f)
		local edge = if obj:IsA("GuiObject") and obj.BorderMode ~= Enum.BorderMode.Outline
			then f * obj.BorderSizePixel * (if obj.BorderMode == Enum.BorderMode.Middle then 0.5 else 1)
			else 0
		if edge > 0 then
			origin += Vector2.one * edge
			size -= Vector2.one * edge * 2
		end
		local tl, br = padding(obj, size, f)
		size -= tl + br
		return origin + tl + size:Min(Vector2.zero), size:Abs()
	end
	host.guiScale = factorOf
	-- The box an object's text has, inside its border and padding.
	function host.textBox(obj)
		local _, room = inner(obj, Vector2.zero, obj.AbsoluteSize, factorOf(obj))
		return room
	end
	-- UISizeConstraint's limits, in unscaled pixels.
	local function limited(obj, d)
		local limit = obj:FindFirstChildOfClass("UISizeConstraint")
		return if limit then d:Max(limit.MinSize):Min(limit.MaxSize) else d
	end
	-- The size an aspect ratio makes of a size. FitWithinMaxSize takes the largest size
	-- of the ratio within it. ScaleWithParentSize keeps the DominantAxis and sets the
	-- other axis by the ratio, fitting within the parent when that would pass it.
	local function proportioned(obj, d, parent)
		local ratio = obj:FindFirstChildOfClass("UIAspectRatioConstraint")
		if ratio and ratio.AspectRatio > 0 then
			local r = ratio.AspectRatio
			local function fit(within)
				return if math.abs(within.X / r) <= math.abs(within.Y) then Vector2.new(within.X, within.X / r) else Vector2.new(within.Y * r, within.Y)
			end
			if ratio.AspectType == Enum.AspectType.ScaleWithParentSize then
				d = if ratio.DominantAxis == Enum.DominantAxis.Height
					then Vector2.new(d.Y * r, d.Y)
					else Vector2.new(d.X, d.X / r)
				if math.abs(d.X) > parent.X + 1e-6 or math.abs(d.Y) > parent.Y + 1e-6 then
					d = fit(parent)
				end
			else
				d = fit(d)
			end
		end
		return d
	end
	-- The size limits come before the ratio.
	local function constrain(obj, d, parent)
		return proportioned(obj, limited(obj, d), parent)
	end
	-- The length an object has to grow in from its AnchorPoint, placed in an area. A
	-- layout's members count their own Position too.
	local function beside(obj, room, f)
		local at, anchor = scaled(obj:GetStyled("Position"), room, f), obj:GetStyled("AnchorPoint")
		return at * anchor + (room - at) * (Vector2.one - anchor)
	end
	local TEXT = { TextLabel = true, TextButton = true, TextBox = true }
	local function holding(obj)
		return obj:FindFirstChildWhichIsA("GuiObject") ~= nil or obj:FindFirstChildWhichIsA("UIGridStyleLayout") ~= nil
	end
	-- Whether an object has anything to measure: text, a child or a layout.
	local function filled(obj)
		return TEXT[obj.ClassName] or holding(obj)
	end
	-- What an object with nothing in it measures: its Size, negative offsets and all.
	local function bare(obj, box, f)
		return constrain(obj, sized(obj, box, f) / f, box / f) * f * uiScale(obj)
	end
	-- How far an object's layout or children reach in a box, with its padding.
	local function extentIn(obj, box, f, avail)
		local tl, br = padding(obj, box, f)
		local room = box - tl - br
		local extent = Vector2.zero
		local l = obj:FindFirstChildWhichIsA("UIGridStyleLayout")
		if l then
			extent = arrangeIn(l, Vector2.zero, room, f, nil, avail and avail - tl - br).content
		else
			for _, child in obj:GetChildren() do
				if child:IsA("GuiObject") and child.Visible then
					local offset = scaled(child:GetStyled("Position"), room, f)
					local s = sizeIn(child, room, f, nil, if avail then avail - tl - br else room)
					extent = extent:Max(offset - child:GetStyled("AnchorPoint") * s + s)
				end
			end
		end
		return extent + tl + br
	end
	-- What an object holds when it is measured to size it or something above it, given
	-- its size, the length it may take up on each axis and its padding's fixed part.
	-- A layout's members take their scales from that length, and other children from the
	-- size it has now. Children count from where their offsets place them, and with
	-- what they hold in turn, but a layout counts that only across its line.
	local function measured(obj, d, avail, f, wide)
		local tl, br = padding(obj, d, f)
		local insets = tl + br
		local room = avail - insets
		local extent = Vector2.zero
		local l = obj:FindFirstChildWhichIsA("UIGridStyleLayout")
		if l then
			extent = arrangeIn(l, Vector2.zero, room, f, d - insets).content
		else
			for _, child in obj:GetChildren() do
				if child:IsA("GuiObject") and child.Visible then
					local offset = child:GetStyled("Position")
					local at = f * Vector2.new(offset.X.Offset, offset.Y.Offset)
					-- One that sizes itself counts before it grows the second time.
					local s, laid
					if filled(child) then
						s, laid = sizeIn(child, d - insets, f, nil, room)
						s = (laid or s):Max(holds(child, room - at, f))
					else
						s = bare(child, d - insets, f)
					end
					extent = extent:Max(at - child:GetStyled("AnchorPoint") * s + s)
				end
			end
		end
		if TEXT[obj.ClassName] and host.textExtent then
			local auto = obj.AutomaticSize
			-- Text that wraps does so at the room there is, even when it makes its own.
			local bound = auto == Enum.AutomaticSize.Y or obj.TextWrapped or obj.TextScaled
			local space = if wide then wide - insets else room
			-- No room across measures no text at all.
			extent = extent:Max(
				if bound and space.X < 0 then Vector2.zero else host.textExtent(
					obj,
					if bound then math.max(0, space.X) else math.huge,
					if auto == Enum.AutomaticSize.X then math.max(0, space.Y) else math.huge
				)
			)
		end
		local p = obj:FindFirstChildOfClass("UIPadding")
		if p then
			extent += f
				* Vector2.new(
					p.PaddingLeft.Offset + p.PaddingRight.Offset,
					p.PaddingTop.Offset + p.PaddingBottom.Offset
				)
		end
		return extent
	end
	-- What a child being measured holds, however large it is itself.
	function holds(child, room, f)
		if child:IsA("ScrollingFrame") or not child:FindFirstChildWhichIsA("GuiObject") then
			return Vector2.zero
		end
		-- One that does not size itself takes its scales twice over.
		local size = sizeIn(child, room, f)
		if child.AutomaticSize == Enum.AutomaticSize.None then
			size = sizeIn(child, size, f)
		end
		return measured(child, size, size, f * uiScale(child))
	end
	-- AutomaticSize grows an object on its axes to hold its content, with Size as the
	-- least size. It is measured with its parent's area past its Position to fill,
	-- within its constraints. Its children are laid out in the size that gives, and it
	-- then grows once more to hold them.
	local function automatic(obj, d, f, avail, measure, given, parent, least)
		local auto = obj.AutomaticSize
		local grown = measuring[obj]
		if grown then
			return grown, grown, avail
		end
		local function along(grew, kept)
			return Vector2.new(
				if auto ~= Enum.AutomaticSize.Y then grew.X else kept.X,
				if auto ~= Enum.AutomaticSize.X then grew.Y else kept.Y
			)
		end
		measuring[obj] = d
		local ok, result = pcall(function()
			local most = along(constrain(obj, avail, parent), d)
			-- Text takes the length the axes that do not size themselves would have in all
			-- the area.
			local wide = if TEXT[obj.ClassName] then along(avail / uiScale(obj), if given then d else measure) else nil
			if wide then
				wide = limited(obj, wide)
				if auto ~= Enum.AutomaticSize.XY then
					wide = proportioned(obj, wide, parent)
				end
			end
			local content = if filled(obj)
				then measured(obj, measure * f, most * f, f, wide and wide * f) / f
				else measure
			if least then
				content = content:Max(least)
			end
			local fitted = obj:FindFirstChildOfClass("UIAspectRatioConstraint")
			if auto == Enum.AutomaticSize.XY and fitted and fitted.AspectRatio > 0 and fitted.AspectType == Enum.AspectType.FitWithinMaxSize then
				content = Vector2.zero
			end
			local box = constrain(obj, d:Max(content), parent)
			-- An axis that does not size itself still follows an aspect ratio down, and
			-- either way when ScaleWithParentSize sets it from the other.
			local ratio = obj:FindFirstChildOfClass("UIAspectRatioConstraint")
			local kept = d:Min(box)
			if ratio and ratio.AspectType == Enum.AspectType.ScaleWithParentSize then
				kept = if ratio.DominantAxis == Enum.DominantAxis.Height
					then Vector2.new(box.X, kept.Y)
					else Vector2.new(kept.X, box.Y)
			end
			box = along(box, if ratio then kept else d)
			measuring[obj] = box
			-- In a grid's cell only the cell and what it holds then count.
			return { along((if given then constrain(obj, d, parent) else box):Max(extentIn(obj, box * f, f, most * f) / f), box), box, most, wide }
		end)
		measuring[obj] = nil
		if not ok then
			error(result, 0)
		end
		return result[1], result[2], result[3], result[4]
	end
	-- An object's size in an area of the given size and factor: its Size, or a
	-- layout's, constrained and grown in unscaled pixels, then scaled by the area's
	-- factor and its own UIScale.
	function sizeIn(obj, box, f, given, avail, shared)
		if f <= 0 then
			return Vector2.zero
		end
		local own = uiScale(obj)
		local auto = obj.AutomaticSize
		if auto == Enum.AutomaticSize.None then
			return constrain(obj, (given or sized(obj, box, f)) / f, box / f) * f * own
		end
		avail = avail or box
		local function based(area)
			local d = given or sized(obj, area, f)
			if given then
				return limited(obj, d / f)
			end
			-- A negative offset does not shrink an axis that sizes itself.
			local offset = obj:GetStyled("Size")
			d -= f
				* Vector2.new(
					if auto ~= Enum.AutomaticSize.Y then math.min(offset.X.Offset, 0) else 0,
					if auto ~= Enum.AutomaticSize.X then math.min(offset.Y.Offset, 0) else 0
				)
			return limited(obj, d / f)
		end
		-- With nothing in it, an object measures as its Size does in all the area.
		local free = if given then avail else beside(obj, avail, f)
		local size, room, most, wide = automatic(obj, based(box), f * own, free / f, if filled(obj)
				then based(free)
				elseif shared and not given then limited(obj, sized(obj, avail, f) / f)
				else based(box), given, box / f, if shared and not given and TEXT[obj.ClassName]
				then limited(obj, sized(obj, avail, f) / f)
				else nil)
		return size * f * own, room * f * own, most * f * own, wide and wide * f * own
	end
	-- A visible GuiObject beside a UIListLayout or UIGridLayout is placed by it.
	local function placer(obj)
		if not obj.Visible then
			return nil
		end
		local l = obj.Parent:FindFirstChildWhichIsA("UIGridStyleLayout")
		if l then
			return l
		end
		-- A table's cells are the children of its rows.
		local row = obj.Parent
		if row:IsA("GuiObject") and row.Visible and row.Parent then
			local t = row.Parent:FindFirstChildWhichIsA("UITableLayout")
			if t then
				return t
			end
		end
		return nil
	end
	-- The size of the face a SurfaceGui draws on, in pixels.
	local function surface(gui)
		local part = gui.Adornee or gui.Parent
		if gui.SizingMode ~= Enum.SurfaceGuiSizingMode.PixelsPerStud or not (part and part:IsA("BasePart")) then
			return gui.CanvasSize
		end
		local s, face = part.Size, gui.Face
		local side = face == Enum.NormalId.Left or face == Enum.NormalId.Right
		local flat = face == Enum.NormalId.Top or face == Enum.NormalId.Bottom
		return Vector2.new(if side or flat then s.Z else s.X, if flat then s.X else s.Y) * gui.PixelsPerStud
	end
	-- A BillboardGui's Size counts studs as seen from its distance plus pixels, to
	-- the half pixel, and is nothing behind the camera or past MaxDistance.
	local function billboard(gui)
		local at = gui.Adornee or gui.Parent
		if at and at:IsA("Model") then
			at = at:GetPivot().Position
		elseif at and at:IsA("Attachment") then
			at = at.WorldPosition
		elseif at and at:IsA("BasePart") then
			at = at.Position
		else
			return Vector2.zero
		end
		local owner = host.contextOf(gui)
		local camera = (if owner then owner.game else game):GetService("Workspace").CurrentCamera
		if not camera then
			return Vector2.zero
		end
		local depth = -camera.CFrame:PointToObjectSpace(at + gui.StudsOffsetWorldSpace).Z - gui.StudsOffset.Z
		if depth <= 0 or (camera.CFrame.Position - at).Magnitude > gui.MaxDistance then
			return Vector2.zero
		end
		local stud = camera.ViewportSize.Y / (2 * math.tan(math.rad(camera.FieldOfView) / 2) * depth)
		local s = gui.Size
		local function half(v)
			return math.max(0, math.floor(v * 2 + 0.5) / 2)
		end
		return Vector2.new(half(s.X.Scale * stud + s.X.Offset), half(s.Y.Scale * stud + s.Y.Offset))
	end
	local shown = {}
	function layout(obj, size)
		if obj:IsA("SurfaceGui") then
			return if size then surface(obj) else Vector2.zero
		end
		-- A server has no screen: its ScreenGuis are 800 by 600 and its BillboardGuis
		-- empty, unless a test sets headless.viewport.
		if obj:IsA("LayerCollector") and not headless.viewport and not host.contextOf(obj) then
			return if size and obj:IsA("ScreenGui") then Vector2.new(800, 600) else Vector2.zero
		end
		if obj:IsA("ScreenGui") then
			-- One that has never had a parent is 800 by 600.
			if obj.Parent then
				shown[obj] = true
			elseif not shown[obj] then
				return if size then Vector2.new(800, 600) else Vector2.zero
			end
			local a = host.insetArea(obj.ScreenInsets)
			return if size then a.Max - a.Min else a.Min
		end
		if obj:IsA("BillboardGui") then
			return if size then billboard(obj) else Vector2.zero
		end
		if obj:IsA("LayerCollector") then
			return if size then headless.viewport or Vector2.new(1280, 720) else Vector2.zero
		end
		if not obj:IsA("GuiObject") then
			return Vector2.zero
		end
		local l = obj.Parent and placer(obj)
		local placed = l and arrange(l).items[obj]
		if placed then
			return if size then placed.size else placed.pos
		end
		-- Outside a GUI only offsets count.
		local origin, box, f, avail = Vector2.zero, Vector2.zero, 1, nil
		if obj.Parent then
			origin, box, f, avail = area(obj.Parent)
		end
		-- Styled values, and explicitly set ones, place the object.
		-- What a layout hides keeps its cell's size, or a table's all.
		local by = if obj.Visible or not obj.Parent then nil else obj.Parent:FindFirstChildWhichIsA("UIGridStyleLayout")
		if by and by:IsA("UIListLayout") and flexes(by) then
			return if size then Vector2.zero else origin
		end
		local s = sizeIn(
			obj,
			box,
			f,
			if by and by:IsA("UIGridLayout")
				then scaled(by.CellSize, box, f)
				elseif by and by:IsA("UITableLayout") then box
				else nil,
			if obj.Visible then avail else nil
		)
		if size then
			return s
		end
		local rows = obj.Parent and obj.Parent.Parent
		if by or (rows and obj.Parent:IsA("GuiObject") and rows:FindFirstChildWhichIsA("UITableLayout")) then
			-- A layout keeps the objects it hides at the start of its area.
			return origin
		end
		return origin + scaled(obj:GetStyled("Position"), box, f) - obj:GetStyled("AnchorPoint") * s
	end
	-- Where an object's children go: a ScrollingFrame's canvas starts CanvasPosition
	-- above and left of the frame.
	-- An automatically sized object's children keep the size it had before it grew to
	-- hold them, and what they hold is measured with the length it was.
	function roomOf(obj)
		local size = layout(obj, true)
		if obj:IsA("GuiObject") and obj.AutomaticSize ~= Enum.AutomaticSize.None then
			local slot = memo.cache[memo.ctx]
			for _, hit in slot and slot.sizes and slot.sizes[obj] or {} do
				if hit.r == size and hit.room then
					return hit.room, hit.most, hit.wide
				end
			end
		end
		return size
	end
	-- The room the text of an object that sizes itself was measured in.
	host.textRoom = reading(function(obj)
		local _, _, wide = roomOf(obj)
		if not wide then
			return nil
		end
		local _, room = inner(obj, Vector2.zero, wide, factorOf(obj))
		return room
	end)
	function area(obj)
		if obj:IsA("ScrollingFrame") then
			local canvas, f = canvasOf(obj), factorOf(obj)
			local origin, box = inner(obj, layout(obj, false) - obj.CanvasPosition:Min(canvas.limit), canvas.box, f)
			return origin, box, f
		elseif obj:IsA("LayerCollector") then
			return layout(obj, false), layout(obj, true) * uiScale(obj), factorOf(obj)
		elseif obj:IsA("GuiBase2d") then
			local f, origin = factorOf(obj), layout(obj, false)
			local size, most = roomOf(obj)
			if most then
				local _
				_, most = inner(obj, origin, most, f)
			end
			-- An object of negative size holds its children in the box it covers.
			origin, size = inner(obj, origin + size:Min(Vector2.zero), size:Abs(), f)
			return origin, size, f, most
		end
		return Vector2.zero, Vector2.zero, 1
	end
	local function align(item, free)
		local name = item.Name
		if name == "Center" then
			return free / 2
		end
		return if name == "Right" or name == "Bottom" then free else 0
	end
	-- The visible GuiObject siblings of a layout in its SortOrder: LayoutOrder, then
	-- the order they were added, or Name.
	local function members(l)
		local list = {}
		if not l.Parent then
			return list
		end
		for i, child in l.Parent:GetChildren() do
			if child:IsA("GuiObject") and child.Visible then
				table.insert(list, { obj = child, i = i })
			end
		end
		local byName = l.SortOrder == Enum.SortOrder.Name
		table.sort(list, function(a, b)
			if byName then
				if a.obj.Name ~= b.obj.Name then
					return a.obj.Name < b.obj.Name
				end
			elseif a.obj.LayoutOrder ~= b.obj.LayoutOrder then
				return a.obj.LayoutOrder < b.obj.LayoutOrder
			end
			return a.i < b.i
		end)
		return list
	end
	local function vector(main, a, b)
		return if main == "X" then Vector2.new(a, b) else Vector2.new(b, a)
	end
	-- A list lays its members along FillDirection with Padding between them, aligned
	-- in the parent; with Wraps, a member that would pass the parent's edge starts a
	-- new line. Members on a line align across it by ItemLineAlignment, or their
	-- UIFlexItem's, where Stretch fills the line. Flex along the line: the main
	-- axis's flex Fill, or a member's UIFlexItem (Grow, Shrink, Fill or Custom
	-- ratios), shares the line's free space by grow ratio and, without Wraps, its
	-- overflow by shrink ratio weighted by size, as CSS flexbox does; SpaceAround,
	-- SpaceBetween and SpaceEvenly spread the free space around the members. The
	-- cross axis's flex Fill stretches members across the parent, or across their
	-- line with Wraps. Size constraints apply after flexing.
	local function flexOf(e, mainFlex)
		local item = e.obj:FindFirstChildOfClass("UIFlexItem")
		if item then
			local mode = item.FlexMode.Name
			if mode == "Grow" then
				return 1, 0, item
			elseif mode == "Shrink" then
				return 0, 1, item
			elseif mode == "Fill" then
				return 1, 1, item
			elseif mode == "Custom" then
				return math.max(item.GrowRatio, 0), math.max(item.ShrinkRatio, 0), item
			end
			return 0, 0, item
		end
		if mainFlex == Enum.UIFlexAlignment.Fill then
			return 1, 1, nil
		end
		return 0, 0, nil
	end
	-- Sizes along an axis after sharing its free length out by grow weights, or its
	-- overflow by shrink weights and size. hold gives the length an entry's limits
	-- leave it; those they stop keep that, and the rest share again.
	local function flexed(entries, length, hold)
		local free = length
		for _, e in entries do
			free -= e.base
		end
		local grows, open = free > 0, {}
		for _, e in entries do
			e.weight = if grows then e.grow else e.shrink * (e.base - (e.floor or 0))
			e.length = e.base
			if e.weight > 0 then
				table.insert(open, e)
			end
		end
		while #open > 0 and math.abs(free) > 1e-6 do
			local weights, over = 0, 0
			for _, e in open do
				weights += e.weight
			end
			for _, e in open do
				local wanted = math.max(e.base + free * e.weight / weights, 0)
				e.length = if hold then hold(e, wanted) else wanted
				e.over = e.length - wanted
				over += e.over
			end
			local rest = {}
			for _, e in open do
				if math.abs(over) < 1e-4 or e.over * math.sign(over) > 1e-4 then
					free -= e.length - e.base
				else
					table.insert(rest, e)
				end
			end
			if #rest == #open then
				break
			end
			open = if math.abs(over) < 1e-4 then {} else rest
		end
	end
	-- Where the first of some lengths starts in a box, and the gap between them. The
	-- space flexes leave at least the padding between; past the box, SpaceAround and
	-- SpaceEvenly centre, and SpaceBetween and Fill keep to the start.
	local function spread(flex, item, box, sum, count, pad)
		local gap, free = pad, box - sum
		if flex == Enum.UIFlexAlignment.SpaceBetween then
			if count > 1 then
				gap = math.max(pad, free / (count - 1))
			end
			return 0, gap
		elseif flex == Enum.UIFlexAlignment.SpaceAround or flex == Enum.UIFlexAlignment.SpaceEvenly then
			gap = math.max(pad, free / (if flex == Enum.UIFlexAlignment.SpaceAround then count else count + 1))
			return (free - gap * (count - 1)) / 2, gap
		end
		if flex == Enum.UIFlexAlignment.Fill and free < gap * (count - 1) then
			return 0, gap
		end
		return align(item, free - gap * (count - 1)), gap
	end
	function flexes(l)
		return l.Wraps
			or l.HorizontalFlex ~= Enum.UIFlexAlignment.None
			or l.VerticalFlex ~= Enum.UIFlexAlignment.None
			or l.ItemLineAlignment ~= Enum.ItemLineAlignment.Automatic
	end
	local function arrangeList(l, origin, box, list, f, now, avail)
		local vertical = l.FillDirection == Enum.FillDirection.Vertical
		local main, cross = if vertical then "Y" else "X", if vertical then "X" else "Y"
		local mainAlign = if vertical then l.VerticalAlignment else l.HorizontalAlignment
		local crossAlign = if vertical then l.HorizontalAlignment else l.VerticalAlignment
		local mainFlex = if vertical then l.VerticalFlex else l.HorizontalFlex
		local crossFlex = if vertical then l.HorizontalFlex else l.VerticalFlex
		local function padding(axis)
			return (now or box)[axis] * l.Padding.Scale + f * l.Padding.Offset
		end
		local pad, between = padding(main), padding(cross)
		local lines, line = {}, nil
		-- Measuring finds how far members reach across the line first, and their lengths
		-- along it with that.
		local room = box
		if now then
			local reach = now[cross]
			for _, e in list do
				-- A member with nothing in it reaches as far as its share of all the
				-- length there is, and others as far as what they hold.
				-- Text alone counts as nothing in it.
				local size, laid
				if not holding(e.obj) then
					size, laid = sizeIn(e.obj, box, f, nil, box, true)
				elseif e.obj.AutomaticSize ~= Enum.AutomaticSize.None then
					size, laid = sizeIn(e.obj, now, f, nil, box, true)
				else
					size = sizeIn(e.obj, vector(main, box[main], now[cross]), f)
				end
				e.reach = math.max((laid or size)[cross], holds(e.obj, box, f)[cross])
				reach = math.max(reach, e.reach)
			end
			room = vector(main, box[main], math.min(reach, box[cross]))
		end
		-- With any flexing in it, a list scales its members only along the line, and one
		-- with a ratio that stretches takes its size from the parent's across it.
		local flexing = flexes(l)
		for _, e in list do
			e.grow, e.shrink, e.item = flexOf(e, mainFlex)
			flexing = flexing or e.item ~= nil
		end
		local function lineOf(e)
			local within = l.ItemLineAlignment.Name
			if e.item and e.item.ItemLineAlignment ~= Enum.ItemLineAlignment.Automatic then
				within = e.item.ItemLineAlignment.Name
			end
			return if within == "Automatic" and crossFlex == Enum.UIFlexAlignment.Fill then "Stretch" else within
		end
		for _, e in list do
			local size, laid
			if now and not filled(e.obj) then
				size = bare(e.obj, room, f)
			else
				size, laid = sizeIn(e.obj, room, f, nil, avail or box, true)
			end
			local own = uiScale(e.obj)
			if flexing and not now and own > 0 then
				local ratio = e.obj:FindFirstChildOfClass("UIAspectRatioConstraint")
				if ratio and ratio.AspectRatio > 0 then
					e.ratio = if vertical then 1 / ratio.AspectRatio else ratio.AspectRatio
					local stretches = lineOf(e) == "Stretch"
					if ratio.AspectType == Enum.AspectType.ScaleWithParentSize then
						local most = math.min(box[main], box[cross] * e.ratio)
						-- Stretching replaces the length along the line, not one across it.
						e.fixed = (ratio.DominantAxis == Enum.DominantAxis.Height) ~= vertical
						stretches = stretches and (ratio.DominantAxis == Enum.DominantAxis.Height) == vertical
						local length = math.max(if stretches then most else math.min(size[main], most), 0)
						e.bound = most
						size = vector(main, length, length / e.ratio)
					else
						local most = math.max(limited(e.obj, sized(e.obj, box, f) / f)[cross] * f, size[cross] / own)
						e.across = most * math.min(own, 1)
						e.along = math.max(limited(e.obj, sized(e.obj, box, f) / f)[main] * f * own, size[main])
						if size[cross] > most then
							size = vector(main, if stretches then size[main] else most * e.ratio, most)
						end
					end
				elseif e.obj.AutomaticSize == Enum.AutomaticSize.None then
					local d = limited(e.obj, sized(e.obj, box, f) / f)
					size = limited(e.obj, vector(main, d[main] * own, d[cross])) * f
				else
					size = vector(main, size[main], size[cross] / own)
				end
				size = vector(main, math.max(size[main], 0), size[cross])
			end
			e.size = if now then vector(main, (laid or size)[main], e.reach) else size
			if not line or (l.Wraps and line.main + pad + e.size[main] > box[main] + 1e-6) then
				line = { members = {}, main = -pad, base = 0, grow = 1, shrink = 1 }
				table.insert(lines, line)
			end
			line.main += pad + e.size[main]
			line.base = math.max(line.base, e.size[cross])
			table.insert(line.members, e)
		end
		-- A member's size with a length set by flexing, within its limits and ratio. They
		-- do not count its UIScale.
		local function hold(e, length, across)
			return proportioned(e.obj, limited(e.obj, vector(main, math.min(length, e.along or length), across) / f), box / f) * f
		end
		-- A line shrinks no further than the members on it that do not stretch, or the
		-- limits of those that do.
		if not now then
			for _, ln in lines do
				ln.floor = 0
				for _, e in ln.members do
					local least = if lineOf(e) ~= "Stretch"
						then e.size[cross]
						else limited(e.obj, Vector2.zero)[cross] * f
					ln.floor = math.max(ln.floor, least)
				end
			end
		end
		local longest = if lines[1] then -math.huge else 0
		for _, ln in lines do
			if not now then
				for _, e in ln.members do
					-- Filling the line across sets a stretching ratio's length first.
					if e.ratio and #lines == 1 and crossFlex == Enum.UIFlexAlignment.Fill and lineOf(e) == "Stretch" then
						local long = math.max(math.min(box[cross] * e.ratio, box[main]), e.size[main])
						if e.fixed then
							e.shrink = 0
						end
						e.along, e.across, e.filled = nil, nil, true
						e.size = vector(main, long, math.min(long / e.ratio, box[cross]))
					end
					e.base = e.size[main]
				end
				flexed(ln.members, box[main] - pad * (#ln.members - 1), function(e, length)
					return hold(e, length, e.across or e.size[cross])[main]
				end)
				ln.main, ln.base = -pad, 0
				for _, e in ln.members do
					if e.grow > 0 or e.shrink > 0 then
						if math.abs(e.length - e.base) > 1e-6 then
							e.size = hold(e, e.length, e.across or e.size[cross])
						end
					end
					ln.main += pad + e.size[main]
					ln.base = math.max(ln.base, e.size[cross])
				end
			end
		end
		if crossFlex == Enum.UIFlexAlignment.Fill and not now then
			flexed(lines, box[cross] - between * (#lines - 1), function(ln, wanted)
				return math.max(wanted, ln.floor)
			end)
		end
		-- Members with a ratio that stretch to their line grow or shrink along it too.
		for _, ln in lines do
			local length = ln.length or ln.base
			if not now then
				for _, e in ln.members do
					if e.ratio and not e.filled and lineOf(e) == "Stretch" and math.abs(e.size[cross] - length) > 1e-3 then
						local long = math.min(length * e.ratio, math.max(e.bound or box[main], 0))
						ln.main += long - e.size[main]
						e.size = vector(main, long, long / e.ratio)
					end
				end
				local lead, gap = spread(mainFlex, mainAlign, box[main], ln.main - pad * (#ln.members - 1), #ln.members, pad)
				for _, e in ln.members do
					e.at = lead
					lead += e.size[main] + gap
				end
			end
			longest = math.max(longest, ln.main)
		end
		local total = 0
		for _, ln in lines do
			ln.length = ln.length or ln.base
			total += ln.length
		end
		local content = vector(main, longest, total + between * math.max(#lines - 1, 0))
		if now or not lines[1] then
			return { items = {}, content = content }
		end
		local items = {}
		local offset, gap = spread(crossFlex, crossAlign, box[cross], total, #lines, between)
		for _, ln in lines do
			for _, e in ln.members do
				local within = lineOf(e)
				if within == "Stretch" and not e.obj:FindFirstChildOfClass("UIAspectRatioConstraint") then
					e.size = vector(main, e.size[main], limited(e.obj, vector(main, 0, ln.length) / f)[cross] * f)
				end
				local free = ln.length - e.size[cross]
				local c = offset
					+ (
						if within == "Start" or within == "Stretch" then 0
						elseif within == "Center" then free / 2
						elseif within == "End" then free
						else align(crossAlign, free)
					)
				items[e.obj] = { pos = origin + vector(main, e.at, c), size = e.size }
			end
			offset += ln.length + gap
		end
		return { items = items, content = content }
	end
	-- A grid gives each member CellSize, filling FillDirection up to the parent's edge
	-- or FillDirectionMaxCells, from StartCorner, and aligns the block in the parent.
	-- Constraints override a member's size: one larger than a cell takes as many cells
	-- as hold it, on the next line if this one has too few left, and it sits in the
	-- middle of them. Members go on from the last one, so cells it skipped stay empty.
	local function arrangeGrid(l, origin, box, list, f, avail)
		local cell, gap = scaled(l.CellSize, box, f):Max(Vector2.one * f), scaled(l.CellPadding, box, f)
		local horizontal = l.FillDirection == Enum.FillDirection.Horizontal
		local main, cross = if horizontal then "X" else "Y", if horizontal then "Y" else "X"
		local step = cell + gap
		local per = if step[main] > 0 then math.max(1, math.floor((box[main] + gap[main]) / step[main] + 1e-6)) else 1
		if l.FillDirectionMaxCells > 0 then
			per = math.min(per, l.FillDirectionMaxCells)
		end
		local function span(size, axis)
			return if step[axis] > 0 then math.max(1, math.ceil((size[axis] + gap[axis]) / step[axis] - 1e-4)) else 1
		end
		local taken = {}
		local function free(m, c, along, across)
			for i = c, c + across - 1 do
				for j = m, m + along - 1 do
					if taken[i] and taken[i][j] then
						return false
					end
				end
			end
			return true
		end
		local longest, lines, m, c = 0, 0, 0, 0
		for _, e in list do
			e.size = sizeIn(e.obj, box, f, cell, if avail then scaled(l.CellSize, avail, f):Max(Vector2.one * f) else cell)
			local own = uiScale(e.obj)
			local bare = constrain(e.obj, cell / f, box / f) * f
			local limit = e.obj:FindFirstChildOfClass("UISizeConstraint")
			if limit then
				-- With size limits only MinSize takes more cells, and without a ratio a
				-- member it makes larger than the cell on one axis is that size on both.
				bare = proportioned(e.obj, limit.MinSize, box / f) * f
				if
					not e.obj:FindFirstChildOfClass("UIAspectRatioConstraint")
					and (bare.X > cell.X + 1e-6 or bare.Y > cell.Y + 1e-6)
					and e.obj.AutomaticSize == Enum.AutomaticSize.None
				then
					e.size = bare * own
				end
			end
			e.along, e.across = span(bare, main), span(bare, cross)
			while true do
				if m >= per or (m + e.along > per and e.along <= per) then
					m, c = 0, c + 1
				elseif free(m, c, e.along, e.across) then
					break
				else
					m += 1
				end
			end
			for i = c, c + e.across - 1 do
				taken[i] = taken[i] or {}
				for j = m, m + e.along - 1 do
					taken[i][j] = true
				end
			end
			e.m, e.c = m, c
			m += e.along
			longest, lines = math.max(longest, m), math.max(lines, c + e.across)
		end
		local count = if horizontal then Vector2.new(longest, lines) else Vector2.new(lines, longest)
		local content = (count * step - gap):Max(Vector2.zero)
		local start = origin
			+ Vector2.new(align(l.HorizontalAlignment, box.X - content.X), align(l.VerticalAlignment, box.Y - content.Y))
		local corner = l.StartCorner.Name
		local items = {}
		for _, e in list do
			local col, row = if horizontal then e.m else e.c, if horizontal then e.c else e.m
			-- From the other corners a member still reaches right and down from its first cell.
			if corner == "TopRight" or corner == "BottomRight" then
				col = count.X - 1 - col
			end
			if corner == "BottomLeft" or corner == "BottomRight" then
				row = count.Y - 1 - row
			end
			local cells = if horizontal then Vector2.new(e.along, e.across) else Vector2.new(e.across, e.along)
			local pos = start + Vector2.new(col, row) * step + (cells * step - gap - e.size) / 2
			items[e.obj] = { pos = pos, size = e.size }
		end
		return { items = items, content = content, cellSize = cell, cellCount = count }
	end
	-- Shares what is left of a length among tracks: each takes in proportion to its
	-- size, or to the room its limits leave if that is less. Fixed tracks keep theirs.
	local function share(tracks, length)
		local sum, left, count = 0, length, 0
		for _, t in tracks do
			left -= t.size
			if not t.fixed then
				sum += t.size
				count += 1
			end
		end
		local weights = 0
		for _, t in tracks do
			if t.fixed then
				t.weight = 0
			elseif sum <= 0 then
				-- With nothing in any, all start even.
				t.weight = math.max(math.min(left / count, t.max), t.min)
			else
				local part = left * t.size / sum
				t.weight = math.abs(math.clamp(part, math.min(t.min - t.size, 0), math.max(t.max - t.size, 0)))
			end
			weights += t.weight
		end
		if weights ~= 0 then
			for _, t in tracks do
				t.size += left * t.weight / weights
			end
		end
	end
	-- A table lays its visible GuiObject siblings out as rows, or as columns when just
	-- one of FillDirection Horizontal and MajorAxis ColumnMajor turns it, and their
	-- visible GuiObject children as cells, always by LayoutOrder. A column is as wide as its
	-- widest cell, within its cells' size limits, and a row as tall as its tallest,
	-- within its cells' limits and its own. FillEmptySpaceColumns and FillEmptySpaceRows
	-- fit them to the parent. A cell's aspect ratio sets its row from its column, or its
	-- column from its row with DominantAxis Height. Constraints apply to a cell again in
	-- its place, at whose top left it stays, and UIScale does last.
	local function arrangeTable(l, origin, box, list, f)
		local function before(a, b)
			if a.obj.LayoutOrder ~= b.obj.LayoutOrder then
				return a.obj.LayoutOrder < b.obj.LayoutOrder
			end
			return a.i < b.i
		end
		local turned = (l.FillDirection == Enum.FillDirection.Horizontal) ~= (l.MajorAxis == Enum.TableMajorAxis.ColumnMajor)
		-- major: the axis rows stack along; minor: the axis cells run along.
		local major, minor = if turned then "X" else "Y", if turned then "Y" else "X"
		local function track()
			return { size = 0, min = -math.huge, max = math.huge, fixed = false }
		end
		-- The size limits of an object, in screen pixels.
		local function limits(t, obj, axis)
			local c = obj:FindFirstChildOfClass("UISizeConstraint")
			if c then
				t.min, t.max = math.max(t.min, c.MinSize[axis] * f), math.min(t.max, c.MaxSize[axis] * f)
			end
		end
		local rows, columns, cells, ratios, byHeight = {}, {}, {}, {}, false
		if f <= 0 then
			f = 1e-9
		end
		for r, e in list do
			local row = {}
			-- A row with a layout of its own has no cells of the table's.
			for i, child in if e.obj:FindFirstChildWhichIsA("UIGridStyleLayout") then {} else e.obj:GetChildren() do
				if child:IsA("GuiObject") and child.Visible then
					table.insert(row, { obj = child, i = i })
				end
			end
			table.sort(row, before)
			cells[r], rows[r] = row, track()
			limits(rows[r], e.obj, major)
			-- Cells measure against the table's area, or the row's own size if longer.
			local reach = sized(e.obj, box, f)
			local within = limited(e.obj, vector(major, math.max(box[major], reach[major]), box[minor]) / f) * f
			for j, cell in row do
				columns[j] = columns[j] or track()
				local own = sized(cell.obj, within, f)
				if cell.obj.AutomaticSize ~= Enum.AutomaticSize.None then
					own = automatic(cell.obj, own / f, f, within / f, own / f) * f
				end
				columns[j].size = math.max(columns[j].size, own[minor])
				rows[r].size = math.max(rows[r].size, own[major])
				limits(columns[j], cell.obj, minor)
				limits(rows[r], cell.obj, major)
				local ratio = cell.obj:FindFirstChildOfClass("UIAspectRatioConstraint")
				if ratio and ratio.AspectRatio > 0 then
					local tall = ratio.DominantAxis == Enum.DominantAxis.Height
					byHeight = byHeight or tall
					table.insert(ratios, { row = r, column = j, tall = tall, ratio = ratio.AspectRatio })
				end
			end
		end
		local pad = scaled(l.Padding, box, f)
		local total = Vector2.zero
		local function settle(tracks, axis)
			for _, ratio in ratios do
				if ratio.tall == (axis == "X") then
					local column = if turned then rows[ratio.row] else columns[ratio.column]
					local row = if turned then columns[ratio.column] else rows[ratio.row]
					if axis == "X" and not column.fixed then
						column.size, column.fixed = row.size * ratio.ratio, true
					elseif axis == "Y" and not row.fixed then
						row.size, row.fixed = column.size / ratio.ratio, true
					end
				end
			end
			local length, held = if tracks[1] then -pad[axis] else 0, 0
			for _, t in tracks do
				held += t.size
			end
			for _, t in tracks do
				if held > 0 then
					t.size = math.max(math.min(t.size, t.max), t.min)
				end
				length += math.max(math.min(t.size, t.max), t.min) + pad[axis]
			end
			local fill = if axis == minor then l.FillEmptySpaceColumns else l.FillEmptySpaceRows
			if fill then
				share(tracks, box[axis] - math.max(#tracks - 1, 0) * pad[axis])
				length = box[axis]
			else
				for _, t in tracks do
					t.size = math.max(math.min(t.size, t.max), t.min)
				end
			end
			total = if axis == "X" then Vector2.new(length, total.Y) else Vector2.new(total.X, length)
		end
		for _, axis in if byHeight then { "Y", "X" } else { "X", "Y" } do
			settle(if axis == minor then columns else rows, axis)
		end
		local start = origin
			+ Vector2.new(align(l.HorizontalAlignment, box.X - total.X), align(l.VerticalAlignment, box.Y - total.Y))
		local items = {}
		local along = 0
		for r, e in list do
			local pos = start + vector(major, along, 0)
			local size = sizeIn(e.obj, box, f, vector(major, rows[r].size, total[minor]))
			items[e.obj] = { pos = pos, size = size }
			local k = uiScale(e.obj)
			local corner = inner(e.obj, pos + size:Min(Vector2.zero), size:Abs(), f * k)
			local across = 0
			for j, cell in cells[r] do
				local slot = vector(major, rows[r].size, columns[j].size)
				items[cell.obj] = {
					pos = corner + vector(major, 0, across) * k,
					size = sizeIn(cell.obj, box, f * k, slot * k),
				}
				across += columns[j].size + pad[minor]
			end
			along += rows[r].size + pad[major]
		end
		return { items = items, content = total }
	end
	-- A page layout lays its members along FillDirection with Padding between them and
	-- scrolls so the current page sits where the alignment puts it in the parent.
	-- Navigation moves the scroll over TweenTime with the easing style while Animated,
	-- or at once. With Circular the pages repeat around a ring and a transition takes
	-- the shorter way. PageEnter and PageLeave fire as pages start and stop crossing
	-- the parent's box, and Stopped when an animated transition comes to rest.
	-- User input does not turn pages here.
	local pageStates = {}
	local function pageState(l)
		local st = pageStates[l]
		if not st then
			st = {}
			pageStates[l] = st
		end
		return st
	end
	local function pageRun(l, box, list, f)
		f = f or 1
		local main = if l.FillDirection == Enum.FillDirection.Vertical then "Y" else "X"
		local pad = box[main] * l.Padding.Scale + f * l.Padding.Offset
		local at = 0
		for _, e in list do
			e.size = sizeIn(e.obj, box, f)
			e.at = at
			at += e.size[main] + pad
		end
		return main, at, pad
	end
	local function currentOf(l, list)
		local st = pageState(l)
		for _, e in list do
			if e.obj == st.page then
				return e
			end
		end
		return list[1]
	end
	local function pageScroll(l, list)
		local st = pageState(l)
		local a = st.anim
		if a then
			local alpha = math.clamp((env.time() - a.t0) / a.time, 0, 1)
			local eased = game:GetService("TweenService"):GetValue(alpha, a.style, a.direction)
			return a.from + (a.to - a.from) * eased
		end
		local e = currentOf(l, list)
		return if e then e.at else 0
	end
	local function arrangePages(l, origin, box, list, f)
		local main, ring, pad = pageRun(l, box, list, f)
		local cross = if main == "X" then "Y" else "X"
		local mainAlign = if main == "Y" then l.VerticalAlignment else l.HorizontalAlignment
		local crossAlign = if main == "Y" then l.HorizontalAlignment else l.VerticalAlignment
		local current = currentOf(l, list)
		local scroll = pageScroll(l, list)
		local base = if current then align(mainAlign, box[main] - current.size[main]) else 0
		local items, longest = {}, 0
		for _, e in list do
			local rel = e.at - scroll
			if l.Circular and ring > 0 then
				rel = (rel + ring / 2) % ring - ring / 2
			end
			local c = align(crossAlign, box[cross] - e.size[cross])
			items[e.obj] = { pos = origin + vector(main, base + rel, c), size = e.size, rel = base + rel }
			longest = math.max(longest, e.size[cross])
		end
		return {
			items = items,
			content = vector(main, if #list > 0 then ring - pad else 0, longest),
			main = main,
			box = box,
		}
	end
	function arrange(l)
		local parent = l.Parent
		if not parent or not parent:IsA("GuiBase2d") then
			return { items = {}, content = Vector2.zero, cellSize = Vector2.zero, cellCount = Vector2.zero }
		end
		local origin, box, f, avail = area(parent)
		return arrangeIn(l, origin, box, f, nil, avail)
	end
	-- A layout's members placed in an area. When they are measured to size their
	-- parent, the area is what they may take up and now is the parent's own. avail is
	-- what an automatically sized parent's members may take up.
	function arrangeIn(l, origin, box, f, now, avail)
		local list = members(l)
		if l:IsA("UIGridLayout") then
			return arrangeGrid(l, origin, box, list, f, avail)
		elseif l:IsA("UIPageLayout") then
			return arrangePages(l, origin, box, list, f)
		elseif l:IsA("UITableLayout") then
			return arrangeTable(l, origin, box, list, f)
		end
		return arrangeList(l, origin, box, list, f, now, avail)
	end
	-- The pages crossing the parent's box.
	local function shownPages(l)
		local r = arrange(l)
		local shown = {}
		for obj, item in r.items do
			if r.main and item.rel + item.size[r.main] > 1e-6 and item.rel < r.box[r.main] - 1e-6 then
				shown[obj] = true
			end
		end
		return shown
	end
	local function announce(l)
		local st = pageState(l)
		local now = shownPages(l)
		local was = st.shown or {}
		for _, e in members(l) do
			if was[e.obj] and not now[e.obj] then
				host.event(l, "PageLeave"):fire(e.obj)
			end
		end
		for _, e in members(l) do
			if now[e.obj] and not was[e.obj] then
				host.event(l, "PageEnter"):fire(e.obj)
			end
		end
		st.shown = now
	end
	local animating, ticking = {}, nil
	local function tick()
		for l in animating do
			local st = pageState(l)
			local a = st.anim
			if not a or not l.Parent then
				animating[l] = nil
				continue
			end
			local done = env.time() - a.t0 >= a.time
			if done then
				st.anim = nil
				animating[l] = nil
			end
			announce(l)
			if done then
				host.event(l, "Stopped"):fire(st.page)
			end
		end
		if not next(animating) and ticking then
			ticking:Disconnect()
			ticking = nil
		end
	end
	local function turnTo(l, target)
		local list = members(l)
		local st = pageState(l)
		if st.shown == nil then
			st.shown = shownPages(l)
		end
		local parent = l.Parent
		local box, f = Vector2.zero, 1
		if parent and parent:IsA("GuiBase2d") then
			_, box, f = area(parent)
		end
		local _, ring = pageRun(l, box, list, f)
		for _, e in list do
			if e.obj == target.obj then
				target = e
			end
		end
		local from = pageScroll(l, list)
		local before = currentOf(l, list)
		st.page = target.obj
		if not before or before.obj ~= target.obj then
			host.event(l, "CurrentPage"):fire()
			host.event(l, "Changed"):fire("CurrentPage")
		end
		if l.Animated then
			local to = target.at
			if l.Circular and ring > 0 then
				to += math.round((from - to) / ring) * ring
			end
			st.anim = {
				from = from,
				to = to,
				t0 = env.time(),
				time = math.max(0.01, l.TweenTime),
				style = l.EasingStyle,
				direction = l.EasingDirection,
			}
			animating[l] = true
			if not ticking then
				ticking = heartbeat:Connect(tick)
			end
		else
			st.anim = nil
			animating[l] = nil
			announce(l)
		end
	end
	host.derive("UIPageLayout", {
		CurrentPage = {
			function(l)
				local e = currentOf(l, members(l))
				return if e then e.obj else nil
			end,
		},
	})
	method("UIPageLayout", "JumpTo", function(l, page)
		if not l.Parent then
			return
		elseif page == nil then
			error("nil Instance passed to PageLayout JumpTo", 2)
		elseif not page:IsA("GuiObject") then
			error(`{page.Name} passed to PageLayout JumpTo is not a GuiObject`, 2)
		elseif page.Parent ~= l.Parent or not page.Parent then
			error(`{page.Name} passed to PageLayout JumpTo is not part of the layout`, 2)
		end
		for _, e in members(l) do
			if e.obj == page then
				return turnTo(l, e)
			end
		end
	end)
	method("UIPageLayout", "JumpToIndex", function(l, index)
		if type(index) ~= "number" then
			error(`Unable to cast {typeof(index)} to int`, 2)
		end
		local list = members(l)
		if #list > 0 then
			turnTo(l, list[math.floor(index) % #list + 1])
		end
	end)
	local function step(l, by)
		local list = members(l)
		local current = currentOf(l, list)
		if not current then
			return
		end
		local at = table.find(list, current) + by
		if at < 1 or at > #list then
			if not l.Circular then
				return
			end
			at = (at - 1) % #list + 1
		end
		turnTo(l, list[at])
	end
	method("UIPageLayout", "Next", function(l)
		step(l, 1)
	end)
	method("UIPageLayout", "Previous", function(l)
		step(l, -1)
	end)
	for _, name in { "PageEnter", "PageLeave", "Stopped" } do
		property("UIPageLayout", name, function(o)
			return host.event(o, name)
		end)
	end
	-- A ScrollingFrame's canvas is its CanvasSize in its parent's area, and at least the
	-- window. A bar shows while the canvas passes what the frame has for it, in a
	-- direction it scrolls. The window leaves out the bars that show, each with the
	-- border's width. The canvas leaves them out by their insets: ScrollBar while the bar
	-- shows and Always at all times. AutomaticCanvasSize grows it on those axes to hold
	-- the children, laid out in the frame without the bars they may bring, which are
	-- added again. Returns the canvas, the window, the most CanvasPosition can be and
	-- the box the children are laid out in. CanvasSize's offsets are whole pixels after
	-- scaling, cut off towards zero.
	local function canvasIn(size, box, f)
		local function whole(n)
			return if n < 0 then math.ceil(n * f) else math.floor(n * f)
		end
		return Vector2.new(
			size.X.Scale * box.X + whole(size.X.Offset),
			size.Y.Scale * box.Y + whole(size.Y.Offset)
		)
	end
	function canvasOf(sf)
		local frame, f = layout(sf, true):Abs(), factorOf(sf)
		local own, parent = uiScale(sf), sf.Parent
		local place, canvas = Vector2.zero, nil
		if parent and parent:IsA("GuiBase2d") then
			local _, padded = area(parent)
			place = layout(parent, true):Abs()
			canvas = canvasIn(sf.CanvasSize, padded * own, f)
			if parent:IsA("ScrollingFrame") or parent:IsA("LayerCollector") then
				place = padded
			end
		else
			canvas = canvasIn(sf.CanvasSize, place, f)
		end
		local kids = canvasIn(sf.CanvasSize, place * own, f)
		local edge = f * (sf.ScrollBarThickness + sf.BorderSizePixel)
		local dir, auto = sf.ScrollingDirection.Name, sf.AutomaticCanvasSize.Name
		local Inset = Enum.ScrollBarInset
		local down, across = sf.VerticalScrollBarInset, sf.HorizontalScrollBarInset
		local grows = Vector2.new(if auto:find("X") then 1 else 0, if auto:find("Y") then 1 else 0)
		local v, h = false, false
		local room, full, box
		for _ = 1, 3 do
			room = frame
				- Vector2.new(
					if down == Inset.Always or (down == Inset.ScrollBar and v) then edge else 0,
					if across == Inset.Always or (across == Inset.ScrollBar and h) then edge else 0
				)
			full, box = canvas:Max(room), kids:Max(room)
			if grows ~= Vector2.zero then
				box = box * (Vector2.one - grows) + frame * grows
				if not extending[sf] then
					local bars = Vector2.new(
						if down == Inset.Always or (down == Inset.ScrollBar and grows.Y > 0) then edge else 0,
						if across == Inset.Always or (across == Inset.ScrollBar and grows.X > 0) then edge else 0
					) * grows
					extending[sf] = true
					local ok, extent = pcall(extentIn, sf, box - bars, f)
					extending[sf] = nil
					if not ok then
						error(extent, 0)
					end
					full = full:Max((extent + bars) * grows)
				end
			end
			local showV = dir ~= "X" and full.Y > room.Y + 1e-3
			local showH = dir ~= "Y" and full.X > room.X + 1e-3
			if (showV or v) == v and (showH or h) == h then
				break
			end
			v, h = v or showV, h or showH
		end
		local window = frame - Vector2.new(if v then edge else 0, if h then edge else 0)
		return {
			canvas = full,
			window = window:Abs(),
			box = box,
			limit = Vector2.new(
				if full.X > room.X + 1e-3 then math.max(full.X - window.X, 0) else 0,
				if full.Y > room.Y + 1e-3 then math.max(full.Y - window.Y, 0) else 0
			),
		}
	end
	do
		local rawLayout, rawArea, rawArrange, rawCanvas, rawSize = layout, area, arrange, canvasOf, sizeIn
		layout = reading(memoized("layout", rawLayout))
		area = reading(memoized("area", rawArea))
		arrange = reading(memoized("arrange", rawArrange))
		canvasOf = reading(memoized("canvas", rawCanvas))
		sizeIn = function(obj, box, f, given, avail, shared)
			if memo.depth == 0 then
				return rawSize(obj, box, f, given, avail, shared)
			end
			local slot = memo.cache[memo.ctx]
			if not slot then
				slot = {}
				memo.cache[memo.ctx] = slot
			end
			local sizes = slot.sizes
			if not sizes then
				sizes = {}
				slot.sizes = sizes
			end
			local known = sizes[obj]
			if not known then
				known = {}
				sizes[obj] = known
			end
			for _, hit in known do
				if hit.box == box and hit.f == f and hit.given == given and hit.avail == avail and hit.shared == shared then
					return hit.r, hit.room, hit.most, hit.wide
				end
			end
			local r, room, most, wide = rawSize(obj, box, f, given, avail, shared)
			table.insert(known, { shared = shared, box = box, f = f, given = given, avail = avail, r = r, room = room, most = most, wide = wide })
			return r, room, most, wide
		end
	end
	host.derive("UIGridStyleLayout", {
		AbsoluteContentSize = {
			function(l)
				host.limit("approximateLayout")
				return arrange(l).content
			end,
		},
	})
	host.derive("UIGridLayout", {
		AbsoluteCellSize = {
			function(l)
				host.limit("approximateLayout")
				local parent = l.Parent
				if not (parent and parent:IsA("GuiBase2d")) then
					return Vector2.new(l.CellSize.X.Offset, l.CellSize.Y.Offset)
				end
				return arrange(l).cellSize / select(3, area(parent))
			end,
		},
		AbsoluteCellCount = {
			function(l)
				host.limit("approximateLayout")
				return arrange(l).cellCount
			end,
		},
	})
	host.derive("ScrollingFrame", {
		AbsoluteCanvasSize = {
			function(sf)
				host.limit("approximateLayout")
				return canvasOf(sf).canvas
			end,
		},
		AbsoluteWindowSize = {
			function(sf)
				host.limit("approximateLayout")
				return canvasOf(sf).window
			end,
		},
	})
	-- The most a ScrollingFrame's CanvasPosition can be.
	function host.canvasLimit(sf)
		return canvasOf(sf).limit
	end
	-- Layouts are laid out every frame, as on each render step, so they apply at once.
	method("UIGridStyleLayout", "ApplyLayout", function() end)
	-- On clients, which render, AbsoluteContentSize fires its changed signals on the
	-- frame after the layout's content changes. Heartbeat is connected only while a
	-- client holds a layout, so other runs keep skipping idle frames.
	do
		local watched, conn = {}, nil
		local function step()
			for l, last in watched do
				if host.isDestroyed(l) or not l:FindFirstAncestorOfClass("DataModel") then
					watched[l] = nil
				elseif l.Parent and l.Parent:IsA("GuiBase2d") then
					local now = arrange(l).content
					if now ~= last then
						host.event(l, "AbsoluteContentSize"):fire()
						host.event(l, "Changed"):fire("AbsoluteContentSize")
					end
					watched[l] = now
				end
			end
			if not next(watched) and conn then
				conn:Disconnect()
				conn = nil
			end
		end
		-- Before its first layout a layout's content is empty.
		local function watch(l)
			local root = l:FindFirstAncestorOfClass("DataModel")
			if root and root ~= game and watched[l] == nil then
				watched[l] = Vector2.zero
				conn = conn or heartbeat:Connect(step)
			end
		end
		host.watchChanges(function(o, key)
			if key ~= "Parent" then
				return
			end
			if o:IsA("UIGridStyleLayout") then
				watch(o)
			elseif o:IsA("GuiBase2d") or o:IsA("BasePlayerGui") then
				for _, d in o:GetDescendants() do
					if d:IsA("UIGridStyleLayout") then
						watch(d)
					end
				end
			end
		end)
	end
	return layout
end
