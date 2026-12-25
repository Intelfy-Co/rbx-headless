-- Where GUI objects go: sizes and positions, UILayouts, constraints, padding, scale,
-- automatic sizes and scrolling canvases. Roblox documents little of it; this follows
-- the places Studio gave thousands of objects in random trees and small interfaces.
return function(host, env, heartbeat)
	local method, property = host.method, host.property
	local headless = env.headless
	local layout
	local area, arrange, arrangeIn, canvasOf, sizeIn, holds, roomOf, flexes
	local measuring, extending = {}, {}
	-- One reading of the layout keeps what it works out, since the tree does not
	-- change during it.
	-- `world` has the GUIs that parts or the camera place, and `timed` what the time moves.
	local memo = { depth = 0, ctx = 0, cache = {}, changes = 0, world = {}, timed = {} }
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
	-- An object's properties are read once and kept until it changes.
	local props = setmetatable({}, { __mode = "k" })
	local function prop(obj, name)
		local known = props[obj]
		if not known then
			known = {}
			props[obj] = known
		end
		local v = known[name]
		if v == nil or memo.depth == 0 then
			v = obj[name]
			known[name] = v
		end
		return v
	end
	-- What was worked out holds until something changes: an object, the screen, or for
	-- what follows the camera or turns pages the time. A change only clears what it can
	-- reach, just before the next reading.
	local seen, dirty, homes = {}, {}, setmetatable({}, { __mode = "k" })
	local left = {} -- what lost something it held
	-- Objects whose readings were cleared, for those that listen, and whether all were.
	local due, allDue = {}, true
	-- What a layout found in an object goes by that object if it leaves.
	local function counted(child, parent)
		homes[child] = parent
	end
	local function forget()
		memo.changes += 1
		allDue = true
		table.clear(dirty)
		table.clear(left)
		if memo.depth == 0 and next(memo.cache) then
			table.clear(memo.cache)
			table.clear(memo.world)
			table.clear(memo.timed)
		end
	end
	local function soil(o)
		memo.changes += 1
		dirty[o] = true
	end
	-- Parts, cameras and what is on them only count for GUIs in the world.
	local worldly = {}
	local function apart(o)
		local class = host.classOf(o)
		local yes = worldly[class]
		if yes == nil then
			yes = host.classIs(class, "PVInstance") or host.classIs(class, "Camera") or host.classIs(class, "Attachment") or host.classIs(class, "Humanoid")
			worldly[class] = yes
		end
		return yes
	end
	-- What games write over and over with nothing new.
	for name in
		string.gmatch(
			"Size Position AnchorPoint Rotation Visible Text TextSize TextScaled TextWrapped FontFace LayoutOrder"
				.. " CanvasPosition CanvasSize Enabled Scale StudsOffset StudsOffsetWorldSpace Adornee",
			"%a+"
		)
	do
		host.placing[name] = true
	end
	local laid = {}
	function host.laidOut(o)
		local class = host.classOf(o)
		local yes = laid[class]
		if yes == nil then
			yes = host.classIs(class, "GuiBase2d") or host.classIs(class, "UIBase")
			laid[class] = yes
		end
		return yes
	end
	-- What a layout sees: 1 for what is in one, 2 for what says where interfaces go, and 3
	-- for the rest.
	local kinds = {}
	local function kindOf(o)
		local class = host.classOf(o)
		local kind = kinds[class]
		if not kind then
			kind = if o:IsA("GuiBase2d") or o:IsA("UIBase") or class == "Folder"
				then 1
				elseif
					o:IsA("BasePlayerGui")
					or o:IsA("Player")
					or class == "GuiService"
					or class == "UserInputService"
				then 2
				else 3
			kinds[class] = kind
		end
		return kind
	end
	-- A change to a part, a model's part, or what holds them, moves the GUIs on it, and one
	-- to a camera any BillboardGui.
	local function unsettle(o)
		local all = o:IsA("Camera") or o:IsA("Humanoid")
		for gui in memo.world do
			local at = gui.Adornee or gui.Parent
			if all and gui.ClassName == "BillboardGui" or at and (at == o or at:IsDescendantOf(o) or at:IsA("Model") and o:IsDescendantOf(at)) then
				soil(gui)
			end
		end
	end
	local function noted(o, key, same)
		if same and host.placing[key] then
			return
		end
		props[o] = nil
		if key == "Parent" then
			local old = homes[o]
			homes[o] = nil
			if old and o:IsA("UIBase") then
				soil(old)
			elseif old then
				memo.changes += 1
				left[old] = true
			end
			if kindOf(o) == 1 then
				soil(o)
			elseif host.holdsAny(o) and o:FindFirstChildWhichIsA("GuiBase2d", true) then
				forget()
			end
			if apart(o) or host.holdsAny(o) then
				unsettle(o)
			end
		elseif kindOf(o) == 1 then
			soil(o)
		elseif apart(o) then
			unsettle(o)
		elseif kindOf(o) == 2 then
			forget()
		end
	end
	-- What only changes how an object looks moves nothing.
	local LOOKS = {}
	for key in
		string.gmatch(
			"SliceScale SliceCenter ScaleType TileSize ResampleMode Image ImageColor3 ImageTransparency ImageRectOffset ImageRectSize BackgroundColor3 BackgroundTransparency BorderColor3 TextColor3 TextTransparency TextStrokeColor3 TextStrokeTransparency TextXAlignment TextYAlignment Color Transparency GroupColor3 GroupTransparency HoverImage PressedImage ScrollBarImageColor3 ScrollBarImageTransparency ZIndex AutoButtonColor Active Interactable Selectable",
			"%a+%d?"
		)
	do
		LOOKS[key] = true
	end
	for class in string.gmatch("UICorner UIStroke UIGradient Script LocalScript ModuleScript Sound StringValue IntValue NumberValue BoolValue ObjectValue CFrameValue Vector3Value Color3Value", "%w+") do
		LOOKS[class] = true
	end
	local function moves(class, key)
		return not (LOOKS[class] or LOOKS[key] or string.byte(key) == 64)
	end
	-- An object's styled values changed.
	function host.restyled(obj)
		props[obj] = nil
		forget()
	end
	-- What a change moves besides `top`, going up from what holds it: what sizes itself by
	-- what it holds passes the change on.
	local function above(top, at)
		while at do
			if at:IsA("GuiBase2d") then
				local thing = at:IsA("GuiObject")
				if at:FindFirstChildWhichIsA("UITableLayout") or (thing and at.AutomaticSize ~= Enum.AutomaticSize.None) then
					top = thing and at.Parent or at
				elseif at.ClassName == "ScrollingFrame" and at.AutomaticCanvasSize ~= Enum.AutomaticSize.None then
					-- Only what it holds moves.
					top = at
				end
			elseif at.ClassName ~= "Folder" then
				break
			end
			at = at.Parent
		end
		return top
	end
	local function arranges(o)
		return o ~= nil and o:FindFirstChildWhichIsA("UIGridStyleLayout") ~= nil
	end
	-- Everything a change to an object can move: what is in it, and the rest of what a
	-- layout places it with.
	local function reached(o)
		if o:IsA("UIBase") then
			o = o.Parent
			if not o then
				return nil
			end
		end
		local at = o.Parent
		return above(if arranges(at) and not o:IsA("LayerCollector") then at else o, at)
	end
	local function clear(o)
		for _, by in memo.cache do
			for _, kept in if by == memo.cache[0] then by else { by } do
				kept[o] = nil
			end
		end
		if memo.watched and memo.watched[o] then
			due[o] = true
		end
	end
	-- Clears what the changes since the last reading reach.
	local function clean()
		if not next(dirty) and not next(left) then
			return
		elseif host.stylesAnything() then
			forget()
			return
		end
		local tops = {}
		for o in dirty do
			local top = reached(o)
			if top then
				tops[top] = true
			end
			if o.Parent then
				clear(o.Parent)
			end
		end
		for o in left do
			local top = above(if arranges(o) then o else nil, o)
			if top then
				tops[top] = true
			end
			clear(o)
		end
		table.clear(dirty)
		table.clear(left)
		for top in tops do
			local at = top.Parent
			while at and not tops[at] do
				at = at.Parent
			end
			if not at then
				clear(top)
				for _, o in top:GetDescendants() do
					clear(o)
				end
			end
		end
	end
	local function refresh()
		local insets, now = headless.guiInsets, seen
		local view, time = headless.viewport, env.time()
		local a, b, c = insets and insets.Topbar, insets and insets.Controls, insets and insets.Device
		if now[1] ~= view or now[2] ~= a or now[3] ~= b or now[4] ~= c then
			forget()
			seen = { view, a, b, c, time }
		elseif now[5] ~= time then
			now[5] = time
			for o in memo.timed do
				soil(o)
			end
			table.clear(memo.timed)
		end
		clean()
	end
	local function reading(fn)
		return function(...)
			if memo.depth > 0 then
				return fn(...)
			end
			refresh()
			memo.depth = 1
			local styling = host.styling
			local plain = not styling.on and host.stylesAnything()
			if plain then
				styling.on = true
			end
			local r = table.pack(pcall(fn, ...))
			memo.depth = 0
			if plain then
				styling.on = false
			end
			if not r[1] then
				forget()
				error(r[2], 0)
			end
			return table.unpack(r, 2, r.n)
		end
	end
	-- What a GUI object goes in, past Folders. Anything else between it and a GUI keeps it
	-- out: it then has no size, at the corner of the screen.
	local function around(obj)
		local at = obj.Parent
		while at and at.ClassName == "Folder" do
			at = at.Parent
		end
		return at
	end
	local adrift = memoized("adrift", function(obj)
		local at = around(obj)
		if at == nil or at:IsA("LayerCollector") then
			return false
		elseif at:IsA("GuiObject") then
			return host.guiAdrift(at)
		end
		return at:FindFirstAncestorWhichIsA("GuiBase2d") ~= nil
	end)
	function host.guiAdrift(obj)
		return adrift(obj)
	end
	-- What a layout lays out: its parent, or what its style gave it to.
	local function holder(l)
		return l.Parent or host.styledHolder(l)
	end
	-- The first child of a class, looked for once among many.
	local function firstOf(obj, class)
		local firsts = memo.cache[class]
		if not firsts then
			firsts = {}
			memo.cache[class] = firsts
		end
		local first = firsts[obj]
		if first == nil then
			first = host.holdsAny(obj) and obj:FindFirstChildWhichIsA(class) or (host.styling.on and host.styledParts(obj, class)[1]) or false
			firsts[obj] = first
			if first then
				counted(first, obj)
			end
		end
		return first or nil
	end
	-- A UIScale scales its parent GuiObject and what it holds, or what a
	-- LayerCollector holds, about the object's AnchorPoint. An area's factor is the
	-- product of the scales of its object and the GUI objects above it; offsets in
	-- the area scale by it.
	local function uiScale(obj)
		local s = firstOf(obj, "UIScale")
		return if s then math.max(s.Scale, if obj:IsA("LayerCollector") then 1e-7 else 0) else 1
	end
	local function factorOf(obj)
		local f = 1
		while obj do
			if obj:IsA("GuiBase2d") then
				f *= uiScale(obj)
				obj = obj.Parent
			else
				obj = obj:FindFirstAncestorWhichIsA("GuiBase2d")
			end
		end
		return f
	end
	local function scaled(value, box, f)
		return Vector2.new(box.X * value.X.Scale + f * value.X.Offset, box.Y * value.Y.Scale + f * value.Y.Offset)
	end
	-- An object's Size in a box, both of whose scales follow one axis with SizeConstraint.
	local function sized(obj, box, f)
		local by = prop(obj, "SizeConstraint")
		if by == Enum.SizeConstraint.RelativeXX then
			box = Vector2.new(box.X, box.X)
		elseif by == Enum.SizeConstraint.RelativeYY then
			box = Vector2.new(box.Y, box.Y)
		end
		return scaled(prop(obj, "Size"), box, f)
	end
	-- A UIPadding's top-left and bottom-right insets, relative to the padded size.
	local function padding(obj, size, f)
		local p = firstOf(obj, "UIPadding")
		if not p then
			return Vector2.zero, Vector2.zero
		end
		local function px(u, along)
			return along * u.Scale + f * u.Offset
		end
		return Vector2.new(px(p.PaddingLeft, size.X), px(p.PaddingTop, size.Y)),
			Vector2.new(px(p.PaddingRight, size.X), px(p.PaddingBottom, size.Y))
	end
	-- How far in a frame or button drawn in one of the older styles holds what is in it.
	-- One too small for that scales it down with its shorter side.
	local STYLES = {
		ChatBlue = { 17, 60 },
		ChatGreen = { 17, 60 },
		ChatRed = { 17, 60 },
		RobloxSquare = { 8, 21 },
		RobloxRound = { 8, 21 },
		DropShadow = { 8, 21 },
		RobloxButton = { 12, 36 },
		RobloxButtonDefault = { 12, 36 },
		RobloxRoundButton = { 12, 26 },
		RobloxRoundDefaultButton = { 12, 26 },
		RobloxRoundDropdownButton = { 12, 26 },
	}
	local function styleInset(obj, size, f)
		local class = prop(obj, "ClassName")
		local style = (class == "Frame" or class == "TextButton" or class == "ImageButton") and STYLES[obj.Style.Name]
		if not style then
			return 0
		end
		return style[1] * math.min(f, math.min(math.abs(size.X), math.abs(size.Y)) / style[2])
	end
	-- What an object's border and UIPadding leave of its box. An Inset border lies in
	-- the box and a Middle one half in it. Insets wider than the box leave the box they
	-- cover past the other side.
	local function inner(obj, origin, size, f, base)
		local edge = if obj:IsA("GuiObject") and obj.BorderMode ~= Enum.BorderMode.Outline
			then f * obj.BorderSizePixel * (if obj.BorderMode == Enum.BorderMode.Middle then 0.5 else 1)
			else 0
		edge += styleInset(obj, size, f)
		if edge > 0 then
			origin += Vector2.one * edge
			size -= Vector2.one * edge * 2
		end
		local tl, br = padding(obj, base or size, f)
		size -= tl + br
		return origin + tl + size:Min(Vector2.zero), size:Abs()
	end
	host.guiScale = factorOf
	-- The GUI objects right in an instance, or in Folders in it.
	function host.guiChildren(parent, out)
		out = out or {}
		for _, child in parent:GetChildren() do
			if child:IsA("GuiObject") then
				counted(child, parent)
				table.insert(out, child)
			elseif child.ClassName == "Folder" then
				counted(child, parent)
				host.guiChildren(child, out)
			end
		end
		return out
	end
	-- The ScreenGuis right in an instance, or in Folders in it.
	function host.screensIn(container, out)
		out = out or {}
		for _, child in container:GetChildren() do
			if child:IsA("ScreenGui") then
				table.insert(out, child)
			elseif child.ClassName == "Folder" then
				host.screensIn(child, out)
			end
		end
		return out
	end
	-- The box an object's text has, inside its border and padding.
	function host.textPlace(obj)
		return inner(obj, host.guiLayout(obj, false), host.guiLayout(obj, true), factorOf(obj))
	end
	function host.textBox(obj)
		local _, room = inner(obj, Vector2.zero, host.guiLayout(obj, true), factorOf(obj))
		return room
	end
	-- UISizeConstraint's limits, in unscaled pixels.
	local function limited(obj, d)
		local limit = firstOf(obj, "UISizeConstraint")
		return if limit then d:Max(limit.MinSize):Min(limit.MaxSize) else d
	end
	-- The size an aspect ratio makes of a size. FitWithinMaxSize takes the largest size
	-- of the ratio within it. ScaleWithParentSize keeps the DominantAxis and sets the
	-- other axis by the ratio, fitting within the parent when that would pass it.
	local function proportioned(obj, d, parent)
		local ratio = firstOf(obj, "UIAspectRatioConstraint")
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
		local at, anchor = scaled(prop(obj, "Position"), room, f), prop(obj, "AnchorPoint")
		return at * anchor + (room - at) * (Vector2.one - anchor)
	end
	local TEXT = { TextLabel = true, TextButton = true, TextBox = true }
	local function holding(obj)
		return firstOf(obj, "GuiObject") ~= nil or firstOf(obj, "UIGridStyleLayout") ~= nil
	end
	-- Whether an object has anything to measure: text, a child or a layout.
	local function filled(obj)
		return TEXT[prop(obj, "ClassName")] or holding(obj)
	end
	-- How much room an object's text takes in a width and height, worked out once.
	local function textIn(obj, width, height)
		local extents = memo.cache.texts
		if not extents then
			extents = {}
			memo.cache.texts = extents
		end
		local known = extents[obj]
		if not known then
			known = {}
			extents[obj] = known
		end
		local key = vector.create(width, height, 0)
		local found = known[key]
		if not found then
			found = host.textExtent(obj, width, height)
			known[key] = found
		end
		return found
	end
	-- What an object with nothing in it measures: its Size, negative offsets and all.
	local function bare(obj, box, f)
		return constrain(obj, sized(obj, box, f) / f, box / f) * f * uiScale(obj)
	end
	-- How far an object's layout or children reach in a box, with its padding.
	local function extentIn(obj, box, f, avail, base)
		local tl, br = padding(obj, box, f)
		local room = box - tl - br
		if avail then
			local a, b = padding(obj, base, f)
			avail -= a + b
		end
		local extent = Vector2.zero
		local l = firstOf(obj, "UIGridStyleLayout")
		if l then
			return arrangeIn(l, Vector2.zero, room, f, nil, avail).content
		else
			for _, child in host.guiChildren(obj) do
				if child:IsA("GuiObject") and prop(child, "Visible") then
					local offset = scaled(prop(child, "Position"), room, f)
					local s = sizeIn(child, room, f, nil, avail or room)
					extent = extent:Max(offset - prop(child, "AnchorPoint") * s + s)
				end
			end
		end
		return extent
	end
	-- How far a child's own text counts when what holds it is measured: as far as it goes
	-- in the size its object has in all the room, times the scale once more. Text that
	-- wraps in a set size counts only its height, and only where it fits on a line.
	local function written(child, room, f, flexed, d)
		local auto = prop(child, "AutomaticSize")
		local own = uiScale(child)
		if
			f * own ~= 1
			and auto == Enum.AutomaticSize.None
			and TEXT[prop(child, "ClassName")]
			and not prop(child, "TextScaled")
			and not holding(child)
		then
			-- Under a UIScale it counts no further than its padding leaves it room, and one
			-- that wraps counts the height of its line, or nothing when it breaks.
			local most = sized(child, room, f):Max(Vector2.zero) * own
			local tl, br = padding(child, most, f * own)
			local text = textIn(child, math.huge, math.huge)
			if prop(child, "TextWrapped") then
				text = if text.X <= most.X then Vector2.new(0, text.Y) else Vector2.zero
			end
			return if text == Vector2.zero then text else text:Min(most - tl - br) * f * own + tl + br
		end
		if
			auto == Enum.AutomaticSize.None
			and TEXT[prop(child, "ClassName")]
			and (prop(child, "TextWrapped") or prop(child, "TextScaled"))
			and not holding(child)
		then
			-- In the size it has now, but at least a line, or a pixel when it scales.
			local now = sized(child, d, f):Max(Vector2.zero) * own
			return textIn(child, now.X, now.Y):Min(sized(child, room, f):Max(Vector2.zero) * own)
		end
		if
			not TEXT[prop(child, "ClassName")]
			or prop(child, "TextScaled")
			or holding(child)
			or auto == Enum.AutomaticSize.XY
		then
			return Vector2.zero
		end
		local most = sized(child, room, f):Max(Vector2.zero) * own
		if flexed and most.X == 0 and auto == Enum.AutomaticSize.Y then
			most = Vector2.new(room.X, most.Y)
		end
		-- Text on one line gives up no space here.
		local wraps = auto == Enum.AutomaticSize.Y or (auto == Enum.AutomaticSize.None and prop(child, "TextWrapped"))
		local text = textIn(child, if wraps then most.X else math.huge, math.huge):Min(most) * f * own
		if auto == Enum.AutomaticSize.Y then
			return Vector2.new(text.X, 0)
		elseif auto == Enum.AutomaticSize.X then
			return Vector2.new(0, text.Y)
		end
		return text
	end
	-- Text on one line with a UIPadding is measured no smaller than that and its least size around it.
	local function cushioned(obj, size, f)
		if
			not TEXT[prop(obj, "ClassName")]
			or prop(obj, "AutomaticSize") == Enum.AutomaticSize.XY
			or prop(obj, "TextWrapped")
			or prop(obj, "TextScaled")
			or obj.Text == ""
		then
			return size
		end
		local tl, br = padding(obj, size, f)
		if tl + br == Vector2.zero then
			return size
		end
		local limit = firstOf(obj, "UISizeConstraint")
		return size:Max(tl + br + (if limit then limit.MinSize * f else Vector2.zero))
	end
	-- The room an object with a UIPadding has for one with nothing in it that sizes
	-- itself: all its size along an axis it has no share of its own parent on, and
	-- what the padding leaves otherwise.
	local function within(obj, size, inside)
		local its = prop(obj, "Size")
		return Vector2.new(if its.X.Scale == 0 then size.X else inside.X, if its.Y.Scale == 0 then size.Y else inside.Y)
	end
	-- What an object holds when it is measured to size it or something above it, given
	-- its size, the length it may take up on each axis and its padding's fixed part.
	-- `wide` is the room its own text has, `flexed` the FillDirection of the flexing list
	-- it is in, and `plain` leaves out what its children's text adds.
	-- A layout's members take their scales from that length, and other children from the
	-- size it has now. Children count from where their offsets place them, and with
	-- what they hold in turn, but a layout counts that only across its line.
	-- An automatic canvas, `canvas` large by its own size, is measured alike, but places
	-- children in that size, and takes those with nothing in them at the frame's.
	local function unending(obj)
		local auto = prop(obj, "AutomaticSize")
		local l = (auto == Enum.AutomaticSize.Y or auto == Enum.AutomaticSize.XY) and obj.Parent and firstOf(obj.Parent, "UIListLayout")
		return l and (l.Wraps or (flexes(l) and l.FillDirection == Enum.FillDirection.Vertical)) or false
	end
	local single -- the wrapping list being measured on one line
	local placing = {} -- the canvas of a self-sizing ScrollingFrame being measured
	local function measured(obj, d, avail, f, wide, canvas, flexed, plain, share)
		local tl, br = padding(obj, d, f)
		local insets = tl + br
		share = share or (if canvas then d - insets else within(obj, d, d - insets))
		local room = avail - insets
		local extent = Vector2.zero
		local l = firstOf(obj, "UIGridStyleLayout")
		if l then
			-- A flexing list measures a member that wraps, and sizes itself, on one line.
			single = if flexed and l:IsA("UIListLayout") and l.Wraps and flexed == l.FillDirection then l else nil
			extent = arrangeIn(l, Vector2.zero, room, f, if canvas then Vector2.zero else d - insets, nil, not canvas and share).content
		else
			-- On the canvas of a frame with a share of its parent, not all of it, a share is of
			-- what is left past its Position.
			local past = Vector2.zero
			if canvas then
				local size = prop(obj, "Size")
				local function partly(u)
					return if u.Scale ~= 0 and u ~= UDim.new(1, 0) then 1 else 0
				end
				past = Vector2.new(partly(size.X), partly(size.Y))
			end
			for _, child in host.guiChildren(obj) do
				if child:IsA("GuiObject") and prop(child, "Visible") then
					local offset = prop(child, "Position")
					local at = if canvas or placing[obj]
						then scaled(offset, canvas or placing[obj], f)
						else f * Vector2.new(offset.X.Offset, offset.Y.Offset)
					-- One that sizes itself counts before it grows the second time.
					local s, laid
					if filled(child) then
						s, laid = sizeIn(
							child,
							if canvas then Vector2.zero elseif holding(child) then d - insets else share,
							f,
							nil,
							room,
							nil,
							false
						)
						s = (laid or s):Max(
							holds(
								child,
								if canvas then room - at else room,
								f,
								if canvas then nil else sizeIn(child, d - insets, f)
							)
						)
						if canvas and prop(child, "AutomaticSize") == Enum.AutomaticSize.None and not holding(child) then
							s = s:Max(bare(child, share - at * past, f))
						end
					else
						s = bare(child, if canvas then share - at * past else share, f)
					end
					if not canvas then
						if not plain then
							local text = written(child, room, f, flexed, d - insets)
							if text ~= Vector2.zero then
								-- With the fixed part of its padding.
								local p = firstOf(child, "UIPadding")
								local around = if p
									then f * Vector2.new(
										p.PaddingLeft.Offset + p.PaddingRight.Offset,
										p.PaddingTop.Offset + p.PaddingBottom.Offset
									)
									else Vector2.zero
								s = s:Max((text + around):Min(sized(child, room, f):Max(text) * uiScale(child)))
							end
						end
						if prop(child, "AutomaticSize") ~= Enum.AutomaticSize.Y then
							s = cushioned(child, s, f)
						end
					end
					extent = extent:Max(at - prop(child, "AnchorPoint") * s + s)
				end
			end
		end
		if TEXT[prop(obj, "ClassName")] and host.textExtent then
			local auto = prop(obj, "AutomaticSize")
			-- Text that wraps does so at the room there is, even when it makes its own.
			local bound = auto == Enum.AutomaticSize.Y or prop(obj, "TextWrapped") or prop(obj, "TextScaled")
			local space = if wide then wide - insets else room
			-- Text that makes both its lengths with no room across measures nothing, except
			-- in a layout, where it breaks at every letter.
			local none = bound
				and space.X < 0
				and auto ~= Enum.AutomaticSize.Y
				and not (auto == Enum.AutomaticSize.XY and obj.Parent and firstOf(obj.Parent, "UIGridStyleLayout"))
			if not none then
				-- Lines past the height there is do not count. Text on one line may give up a
				-- space to fit the room, or is cut short in it.
				local width = if bound
					then math.max(0, space.X)
					else math.max(0, (wide or avail).X)
				-- All of them do in a list that wraps, or flexes downwards.
				local height = if (auto == Enum.AutomaticSize.X or prop(obj, "TextWrapped"))
						and not unending(obj)
					then math.max(0, space.Y)
					else math.huge
				extent = extent:Max(textIn(obj, width, height))
			end
		end
		local p = firstOf(obj, "UIPadding")
		if p then
			-- Padding goes around the least size a constraint asks for.
			local limit = not canvas and firstOf(obj, "UISizeConstraint")
			if limit then
				extent = extent:Max(limit.MinSize * f)
			end
			extent += f
				* Vector2.new(
					p.PaddingLeft.Offset + p.PaddingRight.Offset,
					p.PaddingTop.Offset + p.PaddingBottom.Offset
				)
		end
		return extent
	end
	-- What a child being measured holds, however large it is itself.
	function holds(child, room, f, now)
		if child:IsA("ScrollingFrame") or not firstOf(child, "GuiObject") then
			return Vector2.zero
		end
		-- An axis that does not size itself takes its scale twice over, without a layout.
		-- Text in it has the room its scale gives once, and what holds others the size
		-- it has now.
		local once, auto = sizeIn(child, room, f), prop(child, "AutomaticSize")
		local size = once
		if auto ~= Enum.AutomaticSize.XY and not firstOf(child, "UIGridStyleLayout") then
			local again = sizeIn(child, size / math.max(uiScale(child), 1e-6), f)
			size = Vector2.new(
				if auto == Enum.AutomaticSize.X then size.X else again.X,
				if auto == Enum.AutomaticSize.Y then size.Y else again.Y
			)
		end
		-- A negative offset counts here.
		if auto ~= Enum.AutomaticSize.None then
			local offset = prop(child, "Size")
			size += f
				* Vector2.new(
					if auto ~= Enum.AutomaticSize.Y then math.min(offset.X.Offset, 0) else 0,
					if auto ~= Enum.AutomaticSize.X then math.min(offset.Y.Offset, 0) else 0
				)
		end
		if auto ~= Enum.AutomaticSize.None then
			once, now = size, nil
		end
		local held = measured(child, now or size, once, f * uiScale(child), nil, nil, nil, true, size)
		-- With a ratio what fits in that counts, and nothing with one of its parent's size.
		local ratio = firstOf(child, "UIAspectRatioConstraint")
		if ratio and ratio.AspectRatio > 0 and auto == Enum.AutomaticSize.None then
			local wide = math.max(0, math.min(held.X, held.Y * ratio.AspectRatio))
			return if ratio.AspectType == Enum.AspectType.FitWithinMaxSize
				then Vector2.new(wide, wide / ratio.AspectRatio)
				else Vector2.zero
		end
		return held
	end
	-- A CanvasSize in a box.
	local function canvasIn(size, box, f)
		local function whole(n)
			return if n < 0 then math.ceil(n * f) else math.floor(n * f)
		end
		return Vector2.new(
			size.X.Scale * box.X + whole(size.X.Offset),
			size.Y.Scale * box.Y + whole(size.Y.Offset)
		)
	end
	-- What places and sizes in a self-sizing ScrollingFrame without a layout are shares
	-- of: its own size, padding and all, on the axes it or its canvas makes. On the
	-- others places are of its canvas, and sizes too unless the canvas makes an axis.
	local function ground(sf, size, canvas)
		local own, grown = prop(sf, "AutomaticSize").Name, sf.AutomaticCanvasSize.Name
		local by = if grown == "None" then own else grown
		local places = Vector2.new(if by:find("X") then size.X else canvas.X, if by:find("Y") then size.Y else canvas.Y)
		return places, if grown == "None" then places else size
	end
	-- How far those in one reach, without its padding.
	local function spread(obj, size, canvas, f)
		local places, sizes = ground(obj, size, canvas)
		local extent = Vector2.zero
		for _, child in host.guiChildren(obj) do
			if child:IsA("GuiObject") and prop(child, "Visible") then
				local s = sizeIn(child, sizes, f, nil, sizes)
				extent = extent:Max(scaled(prop(child, "Position"), places, f) - prop(child, "AnchorPoint") * s + s)
			end
		end
		return extent
	end
	-- AutomaticSize grows an object on its axes to hold its content, with Size as the
	-- least size. It is measured with its parent's area past its Position to fill,
	-- within its constraints. Its children are laid out in the size that gives, and it
	-- then grows once more to hold them, without its padding. `given` is a size its
	-- layout sets, `least` one it is at least measured at, and `reach` its Size in all
	-- the area.
	local function automatic(obj, d, f, avail, measure, given, parent, least, flexed, shared, reach, share)
		local auto = prop(obj, "AutomaticSize")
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
			-- An axis that does not size itself takes no more than it would of all the area.
			local most = along(constrain(obj, avail, parent), if given or shared or not reach then d else d:Min(reach))
			-- Text takes the length the axes that do not size themselves would have in all
			-- the area.
			local wide = if TEXT[prop(obj, "ClassName")] then along(avail / uiScale(obj), if given then d elseif shared or not reach then measure else reach) else nil
			if wide then
				if auto == Enum.AutomaticSize.Y and avail.X < 0 then
					wide = Vector2.new(0, wide.Y)
				end
				wide = limited(obj, wide)
				if auto ~= Enum.AutomaticSize.XY then
					wide = proportioned(obj, wide, parent)
				end
			end
			local free = obj:IsA("ScrollingFrame") and holding(obj) and not firstOf(obj, "UIGridStyleLayout")
			local canvas = free and canvasIn(obj.CanvasSize, parent * f, f)
			placing[obj] = canvas or nil
			local content = if filled(obj)
				then measured(obj, measure * f, most * f, f, wide and wide * f, nil, flexed, nil, share and share * f) / f
				else measure
			if least then
				content = content:Max(least)
			end
			local fitted = firstOf(obj, "UIAspectRatioConstraint")
			if auto == Enum.AutomaticSize.XY and fitted and fitted.AspectRatio > 0 and fitted.AspectType == Enum.AspectType.FitWithinMaxSize then
				content = Vector2.zero
			end
			local box = constrain(obj, d:Max(content), parent)
			-- An axis that does not size itself still follows an aspect ratio down, and
			-- either way when ScaleWithParentSize sets it from the other.
			local ratio = firstOf(obj, "UIAspectRatioConstraint")
			local kept = d:Min(box)
			if ratio and ratio.AspectType == Enum.AspectType.ScaleWithParentSize then
				kept = if ratio.DominantAxis == Enum.DominantAxis.Height
					then Vector2.new(box.X, kept.Y)
					else Vector2.new(kept.X, box.Y)
			end
			box = along(box, if ratio then kept else d)
			local limit, shown = firstOf(obj, "UISizeConstraint"), box
			if limit and not given and firstOf(obj, "UIGridStyleLayout") then
				local tl, br = padding(obj, d * f, f)
				local insets = (tl + br) / f
				if insets ~= Vector2.zero then
					box = along((content - insets):Min(limit.MaxSize):Max(box - insets) + insets, box)
				end
			end
			-- In a grid's cell what it holds is laid out in the cell, or its Size in that.
			if given and obj.Parent and firstOf(obj.Parent, "UIGridLayout") then
				box = constrain(obj, along(d:Max(sized(obj, d * f, f) / f), d), parent)
			end
			measuring[obj] = box
			-- In a grid's cell only the cell and what it holds then count.
			local reached = if free
				then spread(obj, box * f, canvas, f)
				else extentIn(obj, box * f, f, most * f, d * f)
			return {
				along((if given then constrain(obj, d, parent) else shown):Max(reached / f), shown),
				box,
				most,
				-- Whether its text fits counts the length its Size has wherever it is.
				if wide and reach and not given then along(wide, reach / uiScale(obj)) else wide,
			}
		end)
		measuring[obj], placing[obj] = nil, nil
		if not ok then
			error(result, 0)
		end
		return result[1], result[2], result[3], result[4]
	end
	-- A self-sizing object within another, or a ScrollingFrame within another, may settle
	-- elsewhere in Studio: of the random trees recorded there, 36 of the 128 with one do,
	-- and 22 of the other 932.
	local function uncertain(obj, nests)
		local at = obj.Parent
		while at and at:IsA("GuiObject") do
			if nests(at) then
				host.limit("approximateLayout")
				return
			end
			at = at.Parent
		end
	end
	local function grows(obj)
		return prop(obj, "AutomaticSize") ~= Enum.AutomaticSize.None
	end
	local function scrolls(obj)
		return prop(obj, "ClassName") == "ScrollingFrame"
	end
	-- An object's size in an area of the given size and factor: its Size, or a
	-- layout's, constrained and grown in unscaled pixels, then scaled by the area's
	-- factor and its own UIScale.
	function sizeIn(obj, box, f, given, avail, shared, whole)
		if f <= 0 then
			return Vector2.zero
		end
		local own = uiScale(obj)
		local auto = prop(obj, "AutomaticSize")
		if auto == Enum.AutomaticSize.None then
			return constrain(obj, (given or sized(obj, box, f)) / f, box / f) * f * own
		end
		uncertain(obj, grows)
		avail = avail or box
		local around = obj.Parent
		local above = if around and around:IsA("GuiObject") then prop(around, "AutomaticSize") else Enum.AutomaticSize.None
		local nestsX = above == Enum.AutomaticSize.X or above == Enum.AutomaticSize.XY
		local nestsY = above == Enum.AutomaticSize.Y or above == Enum.AutomaticSize.XY
		if whole == false and not shared and above == Enum.AutomaticSize.None and TEXT[prop(obj, "ClassName")] and not holding(obj) then
			-- Text in something of a set size counts it too when that is measured.
			nestsX, nestsY = true, true
		end
		local offset = prop(obj, "Size")
		local less = Vector2.new(math.min(offset.X.Offset, 0), math.min(offset.Y.Offset, 0))
		-- Nor with nothing in it in a list that wraps.
		local lines = shared and not holding(obj) and firstOf(around, "UIListLayout")
		local wraps = lines and lines.Wraps
		local function based(area, all)
			local d = given or sized(obj, area, f)
			if given then
				return limited(obj, d / f)
			end
			-- A negative offset does not shrink an axis that sizes itself, unless its
			-- parent sizes itself there too, when that is measured.
			local counts = all or whole == false
			d -= f
				* Vector2.new(
					if auto ~= Enum.AutomaticSize.Y and not (nestsX and counts) and not wraps then less.X else 0,
					if auto ~= Enum.AutomaticSize.X and not (nestsY and counts) and not wraps then less.Y else 0
				)
			return limited(obj, d / f)
		end
		-- With nothing in it, an object measures as its Size does in all the area.
		local flexed = shared ~= nil and shared ~= true and not given and holding(obj) and shared
		-- Its Position takes only from the axes it sizes itself on.
		local free = if given then avail else beside(obj, avail, f)
		free = Vector2.new(
			if auto ~= Enum.AutomaticSize.Y then free.X else avail.X,
			if auto ~= Enum.AutomaticSize.X then free.Y else avail.Y
		)
		local function widened(area)
			return if flexed then limited(obj, sized(obj, area, f) / f) else based(area, true)
		end
		local d = based(box)
		-- One that sizes itself shares out what its Size gives in the area its padding
		-- leaves to those in it with nothing in them.
		local share
		if firstOf(obj, "UIPadding") and not given then
			local unit = f * own
			local tl, br = padding(obj, d * unit, unit)
			local first = limited(obj, sized(obj, free - (tl + br) / own, f) / f)
			local size = d * unit
			local inside = within(obj, size, size - tl - br) / unit
			share = Vector2.new(
				if auto ~= Enum.AutomaticSize.Y then first.X else inside.X,
				if auto ~= Enum.AutomaticSize.X then first.Y else inside.Y
			)
		end
		-- A flexing list drops the scales of the axes a member sizes itself on.
		if flexed then
			local offset = prop(obj, "Size")
			d = limited(
				obj,
				Vector2.new(
					if auto ~= Enum.AutomaticSize.Y then math.max(offset.X.Offset, 0) else d.X,
					if auto ~= Enum.AutomaticSize.X then math.max(offset.Y.Offset, 0) else d.Y
				)
			)
		end
		local size, room, most, wide = automatic(obj, d, f * own, free / f, if flexed
				then widened(free)
				elseif filled(obj)
				then widened(free)
				elseif shared and not given then limited(obj, sized(obj, avail, f) / f)
				else based(box), given, box / f, if shared and not given and TEXT[prop(obj, "ClassName")]
				then limited(obj, sized(obj, avail, f) / f)
				-- With nothing in it, it is at least its share of its parent, padding and all.
				elseif whole and not given and not holding(obj) then limited(obj, sized(obj, whole, f) / f)
				else nil, flexed, flexed, limited(obj, sized(obj, avail, f) / f), share)
		-- Text and pictures right in a gui with a UIScale count that in their least size.
		if not shared and not given and host.scaledArea(around) then
			local class = prop(obj, "ClassName")
			if TEXT[class] or class == "ImageLabel" or class == "ImageButton" then
				local least = limited(obj, sized(obj, avail, f) / f)
				size = Vector2.new(
					if auto ~= Enum.AutomaticSize.Y then math.max(size.X, least.X) else size.X,
					if auto ~= Enum.AutomaticSize.X then math.max(size.Y, least.Y) else size.Y
				)
			end
		end
		return size * f * own, room * f * own, most * f * own, wide and wide * f * own, d * f * own, share and share * f * own
	end
	-- A visible GuiObject beside a UIListLayout or UIGridLayout is placed by it.
	local function placer(obj)
		if not prop(obj, "Visible") then
			return nil
		end
		local l = firstOf(obj.Parent, "UIGridStyleLayout")
		if l then
			return l
		end
		-- A table's cells are the children of its rows.
		local row = obj.Parent
		if row:IsA("GuiObject") and prop(row, "Visible") and row.Parent then
			local t = firstOf(row.Parent, "UITableLayout")
			if t then
				return t
			end
		end
		return nil
	end
	-- The size of the face a SurfaceGui draws on, in pixels.
	local function surface(gui)
		memo.world[gui] = true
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
	local function billboard(gui, high)
		memo.timed[gui], memo.world[gui] = true, true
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
		if depth <= 0 or depth + gui.StudsOffset.Z > gui.MaxDistance then
			return Vector2.zero
		end
		local stud = (high or host.wholeView(camera).Y) / (2 * math.tan(math.rad(camera.FieldOfView) / 2) * depth)
		local s = gui.Size
		local function half(v)
			return math.max(0, math.floor(v * 2 + 0.5) / 2)
		end
		return Vector2.new(half(s.X.Scale * stud + s.X.Offset), half(s.Y.Scale * stud + s.Y.Offset))
	end
	-- It is empty outside the world, StarterGui and a PlayerGui, and until it is enabled
	-- there. One that is turned off keeps the size it had.
	local turnedOff, asked = host.byObject(), host.byObject()
	local function inWorld(gui)
		return gui:FindFirstAncestorOfClass("Workspace") or gui:FindFirstAncestorWhichIsA("BasePlayerGui")
	end
	local afterEnabled = host.afterWrite.Enabled
	function host.afterWrite.Enabled(o, v, ...)
		if afterEnabled then
			afterEnabled(o, v, ...)
		end
		if v == false and o.ClassName == "BillboardGui" then
			host.keep(turnedOff, o, if host.contextOf(o) and inWorld(o) then billboard(o) else nil)
		end
	end
	-- The interface that holds what is right in an instance, or in Folders in it.
	local function collector(at)
		while at and not at:IsA("GuiBase2d") do
			at = at.Parent
		end
		return at ~= nil and at:IsA("LayerCollector")
	end
	function host.screenless(obj)
		return not host.contextOf(obj) and (not headless.viewport or host.anyClient == true and obj:IsDescendantOf(game))
	end
	-- Whether it is one whose UIScale leaves its children's scales alone.
	function host.scaledArea(at)
		while at and not at:IsA("GuiBase2d") do
			at = at.Parent
		end
		return at ~= nil and at:IsA("LayerCollector") and uiScale(at) ~= 1 and not firstOf(at, "UIGridStyleLayout")
	end
	local shown = {}
	function layout(obj, size)
		if obj:IsA("SurfaceGui") then
			return if size then surface(obj) else Vector2.zero
		end
		-- A server has no screen: its ScreenGuis are 800 by 600. Its BillboardGuis are laid
		-- out as on a screen of one pixel, from the frame after they are first asked for,
		-- unless a test without clients sets headless.viewport.
		if obj:IsA("LayerCollector") and host.screenless(obj) then
			if not size then
				return Vector2.zero
			elseif obj:IsA("ScreenGui") then
				return Vector2.new(800, 600)
			elseif host.playing and obj.ClassName == "BillboardGui" and inWorld(obj) and obj.Enabled then
				memo.timed[obj] = true
				if not asked[obj] then
					host.keep(asked, obj, env.time())
				elseif env.time() > asked[obj] then
					return billboard(obj, 1)
				end
			end
			return Vector2.zero
		end
		if obj:IsA("ScreenGui") then
			-- One that has never had a parent is 800 by 600, like one that came from the server
			-- and is not in a PlayerGui.
			if obj.Parent and (shown[obj] or not host.original or not host.original(obj) or obj:FindFirstAncestorOfClass("PlayerGui")) then
				shown[obj] = true
			elseif not shown[obj] then
				return if size then Vector2.new(800, 600) else Vector2.zero
			end
			if host.undrawn(obj) then
				return if size then Vector2.new(800, 600) else Vector2.zero - host.guiInset(obj)
			end
			local a = host.insetArea(obj.ScreenInsets)
			return if size then a.Max - a.Min else a.Min
		end
		if obj:IsA("BillboardGui") then
			if not size or not inWorld(obj) then
				return Vector2.zero
			elseif not obj.Enabled then
				return turnedOff[obj] or Vector2.zero
			end
			return billboard(obj)
		end
		if obj:IsA("LayerCollector") then
			return if size then headless.viewport or Vector2.new(1280, 720) else Vector2.zero
		end
		if not obj:IsA("GuiObject") then
			return Vector2.zero
		elseif adrift(obj) then
			return if size then Vector2.zero else Vector2.zero - host.guiInset(obj)
		end
		local l = obj.Parent and placer(obj)
		local placed = l and arrange(l).items[obj]
		if placed then
			return if size then placed.size else placed.pos
		end
		-- Outside a GUI only offsets count.
		local origin, box, f, avail, whole, twice = Vector2.zero, Vector2.zero, 1, nil, nil, nil
		if obj.Parent then
			origin, box, f, avail, whole, twice = area(obj.Parent)
		end
		-- Styled values, and explicitly set ones, place the object.
		-- What a layout hides keeps its cell's size, or a table's all.
		local by = if prop(obj, "Visible") or not obj.Parent then nil else firstOf(obj.Parent, "UIGridStyleLayout")
		local given
		if avail and whole and obj.Parent and collector(obj.Parent) then
			-- A SizeConstraint and an aspect ratio go by the scaled area.
			local auto = prop(obj, "AutomaticSize") ~= Enum.AutomaticSize.None
			local free = prop(obj, "SizeConstraint") == Enum.SizeConstraint.RelativeXY
			given = if auto then nil else sized(obj, if free then whole else avail, f)
			whole = if auto and free then whole else avail
		end
		if by and by:IsA("UIListLayout") and flexes(by) then
			return if size then Vector2.zero else origin
		end
		local padded = twice
		local around = obj.Parent
		if
			not twice
			and around
			and prop(obj, "AutomaticSize") ~= Enum.AutomaticSize.None
			and around:IsA("GuiObject")
			and not around:IsA("ScrollingFrame")
			and firstOf(around, "UIPadding")
		then
			local size, _, _, base, share = roomOf(around)
			padded = share or within(around, base or size, whole or box)
		end
		local s = sizeIn(
			obj,
			whole or box,
			f,
			if by and by:IsA("UIGridLayout")
				then scaled(by.CellSize, box, f)
				elseif by and by:IsA("UITableLayout") then box
				else given,
			if prop(obj, "Visible") then avail else nil,
			nil,
			padded
		)
		if size then
			return s
		end
		local rows = obj.Parent and obj.Parent.Parent
		if by or (rows and obj.Parent:IsA("GuiObject") and firstOf(rows, "UITableLayout")) then
			-- A layout keeps the objects it hides at the start of its area.
			return origin
		end
		return origin + scaled(prop(obj, "Position"), box, f) - prop(obj, "AnchorPoint") * s
	end
	-- Where an object's children go: a ScrollingFrame's canvas starts CanvasPosition
	-- above and left of the frame.
	-- An automatically sized object's children keep the size it had before it grew to
	-- hold them, and what they hold is measured with the length it was.
	function roomOf(obj)
		local size = layout(obj, true)
		if obj:IsA("GuiObject") and prop(obj, "AutomaticSize") ~= Enum.AutomaticSize.None then
			local slot = memo.cache[memo.ctx]
			for _, hit in slot and slot.sizes and slot.sizes[obj] or {} do
				if hit.r == size and hit.room and hit.shared ~= nil and hit.shared ~= true and holding(obj) then
					-- Along a flexing list its length is settled before its children's.
					local l = firstOf(obj.Parent, "UIListLayout")
					return if l and l.FillDirection == Enum.FillDirection.Vertical then Vector2.new(hit.room.X, size.Y) else Vector2.new(size.X, hit.room.Y), if l and l.FillDirection == Enum.FillDirection.Vertical
						then Vector2.new(hit.most.X, size.Y)
						else Vector2.new(size.X, hit.most.Y)
				elseif hit.r == size and hit.room then
					return hit.room, hit.most, hit.wide, hit.base, hit.share
				end
			end
		end
		return size
	end
	-- Whether an object is measured to size what holds it, other than by a layout.
	function host.measuredText(obj)
		local at = obj.Parent
		return at ~= nil and at:IsA("GuiObject") and grows(at) and not firstOf(at, "UIGridStyleLayout")
	end
	-- And whether a list in one that sizes itself both ways holds text only as high as it needs.
	function host.linedText(obj)
		local at = obj.Parent
		return at ~= nil
			and at:IsA("GuiObject")
			and prop(at, "AutomaticSize") == Enum.AutomaticSize.XY
			and prop(obj, "AutomaticSize") == Enum.AutomaticSize.Y
			and not obj.TextWrapped
			and firstOf(at, "UIListLayout") ~= nil
	end
	-- The room the text of an object that sizes itself was measured in.
	host.textRoom = reading(function(obj)
		local _, _, wide = roomOf(obj)
		if not wide then
			return nil
		end
		-- Down a list that wraps or flexes there is no end to it.
		if unending(obj) then
			wide = Vector2.new(wide.X, math.huge)
		end
		local _, room = inner(obj, Vector2.zero, wide, factorOf(obj))
		return room
	end)
	-- The room and the shares an object of a set size passes on in one that sizes
	-- itself: its Size in all the room there is, and that once more.
	local function passed(obj, origin, f)
		local parent = obj.Parent
		if not (obj:IsA("GuiObject") and parent and parent:IsA("GuiObject")) or parent:IsA("ScrollingFrame") or placer(obj) then
			return nil
		end
		local _, _, unit, avail = area(parent)
		if not avail or not prop(obj, "Visible") then
			return nil
		end
		local once = sizeIn(obj, avail, unit)
		local again = sizeIn(obj, once / math.max(uiScale(obj), 1e-6), unit)
		local _, first = inner(obj, origin, once:Max(Vector2.zero), f)
		local _, second = inner(obj, origin, again:Max(Vector2.zero), f)
		return first, second
	end
	local scrolled = setmetatable({}, { __mode = "k" })
	function area(obj)
		if obj:IsA("ScrollingFrame") then
			local canvas, f = canvasOf(obj), factorOf(obj)
			local at = if host.pulled[obj] then obj.CanvasPosition else obj.CanvasPosition:Min(canvas.limit)
			-- A hidden one keeps them where they were, from the start unscrolled.
			if prop(obj, "Visible") then
				scrolled[obj] = at
			else
				at = scrolled[obj] or Vector2.zero
			end
			local origin, box = inner(obj, layout(obj, false) - at, canvas.box, f)
			if prop(obj, "AutomaticSize") ~= Enum.AutomaticSize.None and not firstOf(obj, "UIGridStyleLayout") then
				local size, most = roomOf(obj)
				local places, sizes = ground(obj, size, box)
				if most then
					local auto = prop(obj, "AutomaticSize")
					local tl, br = padding(obj, size, f)
					most -= tl + br
					most = Vector2.new(if auto ~= Enum.AutomaticSize.Y then most.X else sizes.X, if auto ~= Enum.AutomaticSize.X then most.Y else sizes.Y)
				end
				return origin, places, f, most, sizes
			end
			-- Along an axis its canvas grows on, scales count the whole frame. Without a
			-- layout sizes count that on both axes.
			local whole = canvas.whole
			if not whole then
				return origin, box, f
			end
			box = Vector2.new(
				if canvas.grows.X > 0 then whole.X else box.X,
				if canvas.grows.Y > 0 then whole.Y else box.Y
			)
			local tl, br = padding(obj, whole, f)
			return origin,
				box,
				f,
				if canvas.keeps == Vector2.zero then nil else whole - canvas.keeps - tl - br,
				if firstOf(obj, "UIGridStyleLayout") then nil else whole
		elseif obj:IsA("LayerCollector") then
			-- Its UIScale scales the area a layout, a canvas or wrapping text has. Else sizes
			-- count its own size less its padding, and places that less the padding unscaled.
			local size, f = layout(obj, true), factorOf(obj)
			local wide = size * f
			local origin, box = inner(obj, layout(obj, false), wide, f)
			if firstOf(obj, "UIGridStyleLayout") or f == 1 then
				return origin, box, f
			end
			local tl, br = padding(obj, wide, f)
			return origin, size - (tl + br) / f, f, box, size - tl - br
		elseif obj:IsA("GuiBase2d") then
			local f, origin = factorOf(obj), layout(obj, false)
			local size, most, _, base = roomOf(obj)
			if most then
				-- Its padding is a share of the size it had, not of all the room.
				local _, held = inner(obj, origin, most, f, base)
				local tl, br = padding(obj, base or most, f)
				local signed = most - tl - br
				most = Vector2.new(if signed.X < 0 then signed.X else held.X, if signed.Y < 0 then signed.Y else held.Y)
			end
			local twice
			if not most then
				most, twice = passed(obj, origin, f)
			end
			-- An object of negative size holds its children in the box it covers.
			origin, size = inner(obj, origin + size:Min(Vector2.zero), size:Abs(), f)
			return origin, size, f, most, nil, twice
		end
		-- A Folder or the like is not there for what it holds.
		local around = obj:FindFirstAncestorWhichIsA("GuiBase2d")
		if around then
			return area(around)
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
	-- The visible GuiObject siblings of a layout in its SortOrder, LayoutOrder or Name.
	-- Those with the same one keep the order they were in before, at first the order they
	-- were added.
	local turns = setmetatable({}, { __mode = "k" })
	local function members(l)
		local list = {}
		if not holder(l) then
			return list
		end
		local last = turns[l]
		local byName, sorted, before = l.SortOrder == Enum.SortOrder.Name, true, nil
		for i, child in holder(l):GetChildren() do
			if child:IsA("GuiObject") then
				local e = {
					obj = child,
					i = last and last[child] or 1e6 + i,
					key = if byName then child.Name else prop(child, "LayoutOrder"),
				}
				sorted = sorted and (not before or before.key < e.key or (before.key == e.key and before.i < e.i))
				before = e
				table.insert(list, e)
			end
		end
		if not sorted then
			table.sort(list, function(a, b)
				if a.key ~= b.key then
					return a.key < b.key
				end
				return a.i < b.i
			end)
		end
		-- As long as it is the order they were added there is nothing to keep.
		last = if last or not sorted then setmetatable({}, { __mode = "k" }) else nil
		local shown = {}
		for i, e in list do
			if last then
				last[e.obj] = i
			end
			if prop(e.obj, "Visible") then
				counted(e.obj, e.obj.Parent)
				table.insert(shown, e)
			end
		end
		turns[l] = last
		return shown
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
		local item = firstOf(e.obj, "UIFlexItem")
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
	local function arrangeList(l, origin, box, list, f, now, avail, whole)
		local vertical = l.FillDirection == Enum.FillDirection.Vertical
		local main, cross = if vertical then "Y" else "X", if vertical then "X" else "Y"
		local mainAlign = if vertical then l.VerticalAlignment else l.HorizontalAlignment
		local crossAlign = if vertical then l.HorizontalAlignment else l.VerticalAlignment
		local mainFlex = if vertical then l.VerticalFlex else l.HorizontalFlex
		local crossFlex = if vertical then l.HorizontalFlex else l.VerticalFlex
		local function padding(axis)
			local of = (whole or now or box)[axis]
			-- A list with lines or stretching takes it of all the room while its parent has no
			-- size yet.
			if of == 0 and now and flexes(l) then
				of = box[axis]
			end
			return of * l.Padding.Scale + f * l.Padding.Offset
		end
		local pad, between = padding(main), padding(cross)
		local lines, line = {}, nil
		local wraps = l.Wraps
		if single == l and now then
			local auto = prop(holder(l), "AutomaticSize")
			wraps = auto ~= Enum.AutomaticSize.XY and auto ~= Enum.AutomaticSize[main]
			single = nil
		end
		-- Measuring finds how far members reach across the line first, and their lengths
		-- along it with that.
		local room = box
		local flexing, bends = flexes(l), false
		for _, e in list do
			e.grow, e.shrink, e.item = flexOf(e, mainFlex)
			flexing = flexing or e.item ~= nil
			bends = bends or e.grow > 0 or e.shrink > 0
		end
		local shares = if flexing then l.FillDirection else true
		-- One with a ratio is measured in the size the parent has, where nothing flexes and
		-- it holds others or has a share of its parent's size.
		local function rated(e)
			local ratio = firstOf(e.obj, "UIAspectRatioConstraint")
			return not flexing
				and ratio ~= nil
				and prop(e.obj, "AutomaticSize") == Enum.AutomaticSize.None
				and (ratio.AspectType == Enum.AspectType.ScaleWithParentSize or holding(e.obj))
		end
		if now then
			local reach = 0
			for _, e in list do
				-- A member with nothing in it reaches as far as its share of all the
				-- length there is, and others as far as what they hold.
				-- Text alone counts as nothing in it.
				local size, laid
				if
					rated(e)
					and (
						holding(e.obj)
						or (prop(holder(l), "AutomaticSize") ~= Enum.AutomaticSize.XY and prop(holder(l), "AutomaticSize") ~= Enum.AutomaticSize[cross])
					)
				then
					e.reach = bare(e.obj, now, f)[cross]
					reach = math.max(reach, e.reach)
					continue
				elseif not holding(e.obj) then
					size, laid = sizeIn(e.obj, box, f, nil, box, shares, false)
				elseif prop(e.obj, "AutomaticSize") ~= Enum.AutomaticSize.None then
					size, laid = sizeIn(e.obj, now, f, nil, box, shares, false)
				else
					size = sizeIn(e.obj, vector(main, box[main], now[cross]), f)
				end
				if prop(e.obj, "AutomaticSize") == Enum.AutomaticSize.None then
					size = cushioned(e.obj, size, f)
				end
				-- What members hold past their own size counts only where nothing flexes.
				e.reach = (laid or size)[cross]
				if not flexing then
					e.reach = math.max(e.reach, holds(e.obj, box, f)[cross])
				end
				reach = math.max(reach, e.reach)
			end
			room = vector(main, box[main], reach)
		end
		-- With any flexing in it, a list scales its members only along the line, and one
		-- with a ratio that stretches takes its size from the parent's across it.
		local function lineOf(e)
			local within = l.ItemLineAlignment.Name
			if e.item and e.item.ItemLineAlignment ~= Enum.ItemLineAlignment.Automatic then
				within = e.item.ItemLineAlignment.Name
			end
			return if within == "Automatic" and crossFlex == Enum.UIFlexAlignment.Fill then "Stretch" else within
		end
		for _, e in list do
			local size, laid
			if now and rated(e) then
				size = bare(e.obj, now, f)
			elseif now and not filled(e.obj) then
				size = bare(e.obj, room, f)
			else
				size, laid = sizeIn(e.obj, room, f, nil, avail or box, shares, if now then false else nil)
			end
			local own = uiScale(e.obj)
			if flexing and not now and own > 0 then
				local ratio = firstOf(e.obj, "UIAspectRatioConstraint")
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
				elseif prop(e.obj, "AutomaticSize") == Enum.AutomaticSize.None then
					local d = limited(e.obj, sized(e.obj, box, f) / f)
					size = limited(e.obj, vector(main, d[main] * own, d[cross])) * f
				else
					size = vector(main, size[main], size[cross] / own)
				end
				size = vector(main, math.max(size[main], 0), size[cross])
			end
			e.size = if now then vector(main, (laid or size)[main], e.reach) else size
			if not line or (wraps and line.main + pad + e.size[main] > box[main] + 1e-6) then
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
		local function regrows(obj)
			local auto = prop(obj, "AutomaticSize")
			return (auto == Enum.AutomaticSize.XY or auto == Enum.AutomaticSize[cross]) and uiScale(obj) > 0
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
							-- One that sizes itself across the line does so again for its new length.
							if not e.ratio and regrows(e.obj) then
								local own = uiScale(e.obj)
								local fresh, first = sizeIn(
									e.obj,
									box,
									f,
									vector(
										main,
										e.size[main],
										math.max(
											sized(e.obj, box, f)[cross],
											if holding(e.obj) then 0 else sized(e.obj, avail or box, f)[cross]
										)
									),
									vector(main, e.size[main], (avail or box)[cross]),
									true
								)
								e.size = vector(main, e.size[main], math.max(fresh[cross], first[cross]) / own)
							end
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
		if now and lines[1] and not lines[2] and longest > box[main] then
			-- Members that shrink do so to what room there is.
			local shrinks = false
			for _, e in list do
				shrinks = shrinks or e.shrink > 0
			end
			if shrinks then
				content = vector(main, math.max(box[main], 0), content[cross])
			end
		end
		if now and flexing and lines[1] then
			-- Flexing decides how far members reach across the line.
			local auto = prop(holder(l), "AutomaticSize")
			local length = if l.Wraps and not wraps
				then math.max(longest, now[main])
				elseif auto == Enum.AutomaticSize.XY or auto == Enum.AutomaticSize[main] then box[main]
				else now[main]
			local flexed = arrangeIn(l, origin, vector(main, length, if crossFlex == Enum.UIFlexAlignment.Fill then math.max(now[cross], content[cross]) else box[cross]), f, nil, box).content
			content = vector(main, content[main], flexed[cross])
		end
		if now or not lines[1] then
			return { items = {}, content = content }
		end
		local items = {}
		local offset, gap = spread(crossFlex, crossAlign, box[cross], total, #lines, between)
		for _, ln in lines do
			for _, e in ln.members do
				local within = lineOf(e)
				if within == "Stretch" and not firstOf(e.obj, "UIAspectRatioConstraint") then
					e.size = vector(main, e.size[main], limited(e.obj, vector(main, 0, ln.length) / f)[cross] * f)
				end
				local free = ln.length - e.size[cross]
				local c = offset
					+ (
						if within == "Start" or (within == "Stretch" and free <= 0) then 0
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
		-- Constraints in the layout itself hold for its cells.
		local function cellIn(room)
			return constrain(l, scaled(l.CellSize, room, f):Max(Vector2.one * f) / f, room / f) * f
		end
		local cell, gap = cellIn(box), scaled(l.CellPadding, box, f)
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
			e.size = sizeIn(e.obj, box, f, cell, if avail then cellIn(avail) else cell)
			local own = uiScale(e.obj)
			local bare = constrain(e.obj, cell / f, box / f) * f
			local limit = firstOf(e.obj, "UISizeConstraint")
			if limit then
				-- With size limits only MinSize takes more cells, and without a ratio a
				-- member it makes larger than the cell on one axis is that size on both.
				bare = proportioned(e.obj, limit.MinSize, box / f) * f
				if
					not firstOf(e.obj, "UIAspectRatioConstraint")
					and (bare.X > cell.X + 1e-6 or bare.Y > cell.Y + 1e-6)
				then
					local auto = prop(e.obj, "AutomaticSize")
					local grown = e.size
					e.size = bare * own
					if auto ~= Enum.AutomaticSize.None then
						e.size = Vector2.new(
							if auto ~= Enum.AutomaticSize.Y then math.max(grown.X, e.size.X) else e.size.X,
							if auto ~= Enum.AutomaticSize.X then math.max(grown.Y, e.size.Y) else e.size.Y
						)
					end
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
				if sum <= 0 and left < 0 then
					continue
				end
				t.size += left * t.weight / weights
			end
		end
	end
	-- A table lays its visible GuiObject siblings out as rows, or as columns when just
	-- one of FillDirection Horizontal and MajorAxis ColumnMajor turns it, and their
	-- visible GuiObject children as cells, always by LayoutOrder. A column is as wide as its
	-- widest cell, within its cells' size limits, and a row as tall as its tallest or what
	-- that holds, within its cells' limits and its own. FillEmptySpaceColumns and FillEmptySpaceRows
	-- fit them to the parent. A cell's aspect ratio sets its row from its column, or its
	-- column from its row with DominantAxis Height. Constraints apply to a cell again in
	-- its place, at whose top left it stays, and UIScale does last.
	local function arrangeTable(l, origin, box, list, f, now)
		local function before(a, b)
			if prop(a.obj, "LayoutOrder") ~= prop(b.obj, "LayoutOrder") then
				return prop(a.obj, "LayoutOrder") < prop(b.obj, "LayoutOrder")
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
			local c = firstOf(obj, "UISizeConstraint")
			if c then
				t.min, t.max = math.max(t.min, c.MinSize[axis] * f), math.min(t.max, c.MaxSize[axis] * f)
			end
		end
		local rows, columns, cells, ratios = {}, {}, {}, {}
		local pad = scaled(l.Padding, box, f)
		local stacked = -pad[minor]
		if f <= 0 then
			f = 1e-9
		end
		for r, e in list do
			local row = {}
			-- A row with a layout of its own has no cells of the table's.
			for i, child in if firstOf(e.obj, "UIGridStyleLayout") then {} else e.obj:GetChildren() do
				if child:IsA("GuiObject") and prop(child, "Visible") then
					table.insert(row, { obj = child, i = i })
				end
			end
			table.sort(row, before)
			cells[r], rows[r] = row, track()
			limits(rows[r], e.obj, major)
			-- Cells measure against the table's area, or the row's own size if longer.
			local reach = sized(e.obj, box, f)
			local within = constrain(e.obj, vector(major, math.max(box[major], reach[major]), box[minor]) / f, box / f) * f
			local tl, br = padding(e.obj, within, f)
			within = vector(major, math.max(within[major], reach[major]), within[minor]) - tl - br
			local own = prop(e.obj, "Size")[major].Offset * f
			within = vector(major, math.max(within[major], own), within[minor])
			for j, cell in row do
				columns[j] = columns[j] or track()
				local own = constrain(cell.obj, sized(cell.obj, within, f) / f, within / f) * f
				if prop(cell.obj, "AutomaticSize") ~= Enum.AutomaticSize.None then
					own = automatic(cell.obj, own / f, f, within / f, own / f) * f
				end
				columns[j].size = math.max(columns[j].size, own[minor])
				stacked += own[minor] + pad[minor]
				rows[r].size = math.max(rows[r].size, own[major], holds(cell.obj, within, f)[major])
				limits(columns[j], cell.obj, minor)
				limits(rows[r], cell.obj, major)
				local ratio = firstOf(cell.obj, "UIAspectRatioConstraint")
				if ratio and ratio.AspectRatio > 0 then
					local tall = ratio.DominantAxis == Enum.DominantAxis.Height
					table.insert(ratios, { row = r, column = j, tall = tall, ratio = ratio.AspectRatio })
				end
			end
		end
		-- Each axis is first settled with nothing fixed. A ratio then fixes a column at its
		-- row's first length times the ratio, or a row at its column's first length over it.
		local function settle(tracks, axis, fill)
			local length, held = if tracks[1] then -pad[axis] else 0, 0
			for _, t in tracks do
				held += t.size
			end
			for _, t in tracks do
				-- A ratio's track passes its upper limit, but not its lower. Tracks to fill
				-- with nothing in any share the length by their limits alone.
				if held > 0 or not fill then
					t.size = math.max(if t.fixed then t.size else math.min(t.size, t.max), t.min)
				end
				length += t.size + pad[axis]
			end
			if fill then
				share(tracks, box[axis] - math.max(#tracks - 1, 0) * pad[axis])
				return box[axis]
			end
			return length
		end
		-- A parent sizing itself measures the table without filling anything.
		local wide, tall = l.FillEmptySpaceColumns and not now, l.FillEmptySpaceRows and not now
		local first = { rows = {}, columns = {} }
		for i, t in rows do
			first.rows[i] = table.clone(t)
		end
		for i, t in columns do
			first.columns[i] = table.clone(t)
		end
		settle(first.rows, major, tall)
		settle(first.columns, minor, wide)
		for _, ratio in ratios do
			local t, size = columns[ratio.column], first.rows[ratio.row].size * ratio.ratio
			if ratio.tall == turned then
				t, size = rows[ratio.row], first.columns[ratio.column].size / ratio.ratio
			end
			t.size, t.fixed = if t.fixed then math.max(t.size, size) else size, true
		end
		local total = vector(major, settle(rows, major, tall), settle(columns, minor, wide))
		-- With MajorAxis ColumnMajor the rows run across FillDirection, yet a parent sizing
		-- itself counts them end to end along it too.
		if now and l.MajorAxis == Enum.TableMajorAxis.ColumnMajor then
			return { items = {}, content = vector(major, total[major], math.max(total[minor], stacked)) }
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
			local corner, area = inner(e.obj, pos + size:Min(Vector2.zero), size:Abs(), f * k)
			area = area:Abs()
			-- A row that sizes itself reads as nothing, though its cells keep their places.
			if prop(e.obj, "AutomaticSize") ~= Enum.AutomaticSize.None then
				items[e.obj].size = Vector2.zero
			end
			local across = 0
			for j, cell in cells[r] do
				local slot = vector(major, rows[r].size, columns[j].size) * k
				items[cell.obj] = {
					pos = corner + vector(major, 0, across) * k,
					size = sizeIn(cell.obj, area, f * k, slot),
				}
				across += columns[j].size + pad[minor]
			end
			along += rows[r].size + pad[major]
		end
		return { items = items, content = total }
	end
	-- A page layout gives each member a slot as large as the parent along FillDirection,
	-- with Padding between them, and aligns it there. It scrolls by whole slots:
	-- navigation moves the scroll over TweenTime with the easing style while Animated,
	-- or at once. With Circular the pages follow on after the last one and a transition
	-- takes the shorter way; at rest they stand in their order again if Animated, and
	-- otherwise the scroll goes on past them. Stopped fires when an animated transition
	-- comes to rest, and once for the first page. PageEnter and PageLeave never fired in
	-- Studio. User input does not turn pages here.
	local pageStates = setmetatable({}, { __mode = "k" })
	local animating, tick = {}, nil
	local ticking
	local function tend()
		if not ticking then
			ticking = heartbeat:Connect(tick)
		end
	end
	-- The page shown and the scroll, in slots, kept as pages come, go and move: one at
	-- or before the scroll takes it along.
	local function pageState(l, list)
		local st = pageStates[l]
		if not st then
			st = { s = 0 }
			pageStates[l] = st
		end
		if #list == 0 and not st.page then
			return st
		end
		if not st.page or st.page.Parent ~= holder(l) then
			if not st.page then
				st.fresh = true
				animating[l] = true
				tend()
			end
			st.page, st.s, st.anim = list[1] and list[1].obj, 0, nil
			st.list = {}
			for i, e in list do
				st.list[i] = e.obj
			end
			return st
		end
		local was, same = st.list, #st.list == #list
		for i, e in list do
			same = same and was[i] == e.obj
		end
		if same then
			return st
		end
		if st.anim then
			st.s, st.anim = st.anim.to % math.max(#was, 1), nil
		end
		local at, now = {}, {}
		for i, e in list do
			at[e.obj], now[i] = i, e.obj
		end
		-- The page shown is taken for the one that moved if that explains the order.
		local stays, last = {}, 0
		for _, o in was do
			if at[o] and o ~= st.page then
				if at[o] > last then
					stays[o], last = true, at[o]
				end
			end
		end
		local i, before, after = at[st.page], 0, #list + 1
		if i then
			for _, o in was do
				if o == st.page then
					break
				elseif stays[o] then
					before = at[o]
				end
			end
			for k = #was, 1, -1 do
				if was[k] == st.page then
					break
				elseif stays[was[k]] then
					after = at[was[k]]
				end
			end
			if i > before and i < after then
				stays[st.page] = true
			end
		end
		local gone = 0
		for k, o in was do
			if not stays[o] then
				if k - 1 - gone <= st.s then
					st.s -= 1
				end
				gone += 1
			end
		end
		for k, o in now do
			if not stays[o] and k - 1 < st.s then
				st.s += 1
			end
		end
		st.list = now
		return st
	end
	local function pageScroll(l, st, n)
		local a = st.anim
		if a then
			memo.timed[l] = true
			local alpha = math.clamp((env.time() - a.t0) / a.time, 0, 1)
			local eased = game:GetService("TweenService"):GetValue(alpha, a.style, a.direction)
			local s = a.from + (a.to - a.from) * eased
			return if a.ring then s % n else s
		end
		return st.s
	end
	local function arrangePages(l, origin, box, list, f)
		f = f or 1
		local main = if l.FillDirection == Enum.FillDirection.Vertical then "Y" else "X"
		local cross = if main == "X" then "Y" else "X"
		local pad = box[main] * l.Padding.Scale + f * l.Padding.Offset
		local mainAlign = if main == "Y" then l.VerticalAlignment else l.HorizontalAlignment
		local crossAlign = if main == "Y" then l.HorizontalAlignment else l.VerticalAlignment
		local scroll = pageScroll(l, pageState(l, list), math.max(#list, 1))
		local items = {}
		for i, e in list do
			local size = sizeIn(e.obj, box, f)
			local along = (i - 1 - scroll) * (box[main] + pad) + align(mainAlign, box[main] - size[main])
			items[e.obj] = { pos = origin + vector(main, along, align(crossAlign, box[cross] - size[cross])), size = size }
		end
		return {
			items = items,
			content = vector(main, if #list > 0 then #list * (box[main] + pad) - pad else 0, box[cross]),
		}
	end
	function arrange(l)
		local parent = holder(l)
		if not parent or not parent:IsA("GuiBase2d") then
			return { items = {}, content = Vector2.zero, cellSize = Vector2.zero, cellCount = Vector2.zero }
		end
		local origin, box, f, avail = area(parent)
		return arrangeIn(l, origin, box, f, nil, avail)
	end
	-- A layout's members placed in an area. When they are measured to size their
	-- parent, the area is what they may take up and now is the parent's own. avail is
	-- what an automatically sized parent's members may take up.
	function arrangeIn(l, origin, box, f, now, avail, whole)
		local list = members(l)
		if l:IsA("UIGridLayout") then
			return arrangeGrid(l, origin, box, list, f, avail)
		elseif l:IsA("UIPageLayout") then
			return arrangePages(l, origin, box, list, f)
		elseif l:IsA("UITableLayout") then
			return arrangeTable(l, origin, box, list, f, now)
		end
		return arrangeList(l, origin, box, list, f, now, avail, whole)
	end
	function tick()
		for l in animating do
			local st = pageStates[l]
			local a = st and st.anim
			if st and st.fresh then
				st.fresh = nil
				host.event(l, "Stopped"):fire(st.page)
			end
			if not a or not holder(l) then
				animating[l] = nil
			elseif env.time() - a.t0 >= a.time then
				st.s = if a.ring then a.to % math.max(#st.list, 1) else a.to
				st.anim = nil
				animating[l] = nil
				forget()
				host.event(l, "Stopped"):fire(st.page)
			end
		end
		if not next(animating) and ticking then
			ticking:Disconnect()
			ticking = nil
		end
	end
	-- Turns to a place in the list, counted from 0. Past its ends the pages follow on.
	local function turnTo(l, list, st, to)
		local n, ring = #list, l.Circular
		local at = 0
		for i, e in list do
			if e.obj == st.page then
				at = i - 1
			end
		end
		local from = pageScroll(l, st, n)
		if from < 0 then
			from += n
		end
		local page = list[to % n + 1].obj
		if ring and to >= 0 and to < n then
			to += if to - at > n / 2 then -n elseif at - to > n / 2 then n else 0
		end
		if ring then
			to += from // n * n
		end
		local before = st.page
		st.page = page
		if before ~= page then
			host.event(l, "CurrentPage"):fire()
			host.event(l, "Changed"):fire("CurrentPage")
		end
		if l.Animated then
			if to < 0 then
				from, to = from + n, to + n
			end
			st.anim = {
				from = from,
				to = to,
				ring = ring,
				t0 = env.time(),
				time = math.max(0.01, l.TweenTime),
				style = l.EasingStyle,
				direction = l.EasingDirection,
			}
			animating[l] = true
			tend()
		else
			st.s, st.anim = to, nil
		end
		forget()
	end
	host.derive("UIPageLayout", {
		CurrentPage = {
			function(l)
				return pageState(l, members(l)).page
			end,
		},
	})
	method("UIPageLayout", "JumpTo", function(l, page)
		if not holder(l) then
			return
		elseif page == nil then
			error("nil Instance passed to PageLayout JumpTo", 2)
		elseif not page:IsA("GuiObject") then
			error(`{page.Name} passed to PageLayout JumpTo is not a GuiObject`, 2)
		elseif page.Parent ~= holder(l) or not page.Parent then
			error(`{page.Name} passed to PageLayout JumpTo is not part of the layout`, 2)
		end
		local list = members(l)
		for i, e in list do
			if e.obj == page then
				return turnTo(l, list, pageState(l, list), i - 1)
			end
		end
	end)
	method("UIPageLayout", "JumpToIndex", function(l, index)
		if type(index) ~= "number" then
			error(`Unable to cast {typeof(index)} to int`, 2)
		end
		local list = members(l)
		if #list > 0 then
			local to = math.floor(index)
			turnTo(l, list, pageState(l, list), if l.Circular then to else to % #list)
		end
	end)
	local function step(l, by)
		local list = members(l)
		local st = pageState(l, list)
		for i, e in list do
			if e.obj == st.page then
				local to = i - 1 + by
				if l.Circular or to >= 0 and to < #list then
					turnTo(l, list, st, to)
				end
				return
			end
		end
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
	function canvasOf(sf)
		uncertain(sf, scrolls)
		local frame, f = layout(sf, true):Abs(), factorOf(sf)
		local own, parent = uiScale(sf), sf.Parent
		local place, canvas = Vector2.zero, nil
		if parent and parent:IsA("GuiBase2d") then
			local _, padded = area(parent)
			if parent:IsA("LayerCollector") then
				padded = layout(parent, true) * uiScale(parent)
			end
			place = layout(parent, true):Abs()
			canvas = canvasIn(sf.CanvasSize, padded * own, f)
			if parent:IsA("LayerCollector")
				or (parent:IsA("ScrollingFrame") and firstOf(parent, "UIGridStyleLayout"))
			then
				place = padded
			end
		else
			canvas = canvasIn(sf.CanvasSize, place, f)
		end
		local kids = canvasIn(sf.CanvasSize, place * own, f)
		-- A shown bar takes its thickness and the border off the window. An inset keeps
		-- the same off the canvas's least size, and an automatic canvas adds the
		-- thickness alone to what it holds.
		local thick = f * sf.ScrollBarThickness
		local edge = thick + f * sf.BorderSizePixel
		local dir, auto = sf.ScrollingDirection.Name, sf.AutomaticCanvasSize.Name
		local Inset = Enum.ScrollBarInset
		local down, across = sf.VerticalScrollBarInset, sf.HorizontalScrollBarInset
		local grows = Vector2.new(if auto:find("X") then 1 else 0, if auto:find("Y") then 1 else 0)
		local offset = Vector2.new(sf.CanvasSize.X.Offset, sf.CanvasSize.Y.Offset)
		local function kept(inset, other)
			return inset == Inset.Always
				or (inset == Inset.ScrollBar and (grows[other] > 0 or offset[other] > 0))
		end
		local bars = grows * Vector2.new(if kept(down, "Y") then thick else 0, if kept(across, "X") then thick else 0)
		local showV, showH, v, h = false, false, false, false
		local room, full, box
		local ratio = firstOf(sf, "UIAspectRatioConstraint")
		local celled = parent ~= nil and firstOf(parent, "UIGridLayout") ~= nil
		for _ = 1, 3 do
			room = frame
				- Vector2.new(
					if down == Inset.Always or (down == Inset.ScrollBar and showV) then edge else 0,
					if across == Inset.Always or (across == Inset.ScrollBar and showH) then edge else 0
				)
			full, box = canvas, kids:Max(room):Abs()
			if grows ~= Vector2.zero then
				if not extending[sf] then
					extending[sf] = true
					local ok, extent = pcall(measured, sf, frame - bars, frame - bars, f, nil, canvas)
					extending[sf] = nil
					if not ok then
						error(extent, 0)
					end
					extent = extent:Max(Vector2.zero)
					if ratio and not celled then
						-- With a ratio of its own a canvas grows to what fits in the ratio, before
						-- the fixed part of its padding, or not at all where the ratio scales.
						if ratio.AspectType == Enum.AspectType.FitWithinMaxSize then
							local p, r = firstOf(sf, "UIPadding"), math.max(ratio.AspectRatio, 1e-6)
							local around = if p
								then f * Vector2.new(
									p.PaddingLeft.Offset + p.PaddingRight.Offset,
									p.PaddingTop.Offset + p.PaddingBottom.Offset
								)
								else Vector2.zero
							local content = (extent - around):Max(Vector2.zero)
							extent = content:Min(Vector2.new(content.Y * r, content.X / r)) + around + bars
						else
							extent = bars
						end
					else
						extent += bars
					end
					full = Vector2.new(
						if grows.X > 0 then math.max(full.X, extent.X) else full.X,
						if grows.Y > 0 then math.max(full.Y, extent.Y) else full.Y
					)
				end
			end
			-- A bar is needed for a canvas past the frame, or past what the other bar
			-- leaves of it, whether or not the frame scrolls that way.
			v, h = full.Y > frame.Y + 1e-3, full.X > frame.X + 1e-3
			if v
				and not h
				and grows.X > 0
				and not (ratio and not celled)
				and sf.Size.X.Scale ~= 0
				and sf.Size.X ~= UDim.new(1, 0)
				and canvas.X <= frame.X - edge + 1e-3
				and full.X > frame.X - edge + 1e-3
				and not firstOf(sf, "UIGridStyleLayout")
			then
				-- In a frame with a share of its parent's width, not all of it, the shares of
				-- those with nothing in them are of what the bar leaves.
				local all = frame - bars
				h = measured(sf, all, all, f, nil, canvas, nil, nil, all - Vector2.new(edge, 0)).X + bars.X
					> frame.X - edge + 1e-3
			else
				h = h or (v and full.X > frame.X - edge + 1e-3)
			end
			v = v or (h and full.Y > frame.Y - edge + 1e-3)
			local wasV, wasH = showV, showH
			showV, showH = v and dir ~= "X", h and dir ~= "Y"
			if showV == wasV and showH == wasH then
				break
			end
		end
		room = frame
			- Vector2.new(
				if down == Inset.Always or (down == Inset.ScrollBar and showV) then edge else 0,
				if across == Inset.Always or (across == Inset.ScrollBar and showH) then edge else 0
			)
		local window = frame - Vector2.new(if showV then edge else 0, if showH then edge else 0)
		local least = full:Max(room)
		if dir == "Y" then
			h = least.X > frame.X + 1e-3
		elseif dir == "X" then
			v = least.Y > frame.Y + 1e-3
		end
		return {
			canvas = least:Abs(),
			window = window:Abs(),
			down = showV,
			across = showH,
			thick = thick,
			edge = edge,
			box = box,
			grows = grows,
			keeps = Vector2.new(if kept(down, "Y") then thick else 0, if kept(across, "X") then thick else 0),
			whole = if grows ~= Vector2.zero then frame else nil,
			limit = Vector2.new(
				if h then math.max(least.X - window.X, 0) else 0,
				if v then math.max(least.Y - window.Y, 0) else 0
			),
		}
	end
	do
		local rawLayout, rawArea, rawArrange, rawCanvas, rawSize = layout, area, arrange, canvasOf, sizeIn
		layout = reading(memoized("layout", rawLayout))
		area = reading(memoized("area", rawArea))
		arrange = reading(memoized("arrange", rawArrange))
		canvasOf = reading(memoized("canvas", rawCanvas))
		sizeIn = function(obj, box, f, given, avail, shared, whole)
			if memo.depth == 0 then
				return rawSize(obj, box, f, given, avail, shared, whole)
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
				if hit.box == box and hit.f == f and hit.given == given and hit.avail == avail and hit.shared == shared and hit.whole == whole then
					return hit.r, hit.room, hit.most, hit.wide, hit.base, hit.share
				end
			end
			local r, room, most, wide, base, share = rawSize(obj, box, f, given, avail, shared, whole)
			table.insert(known, {
				shared = shared,
				whole = whole,
				box = box,
				f = f,
				given = given,
				avail = avail,
				r = r,
				room = room,
				most = most,
				wide = wide,
				base = base,
				share = share,
			})
			return r, room, most, wide, base, share
		end
	end
	host.derive("UIGridStyleLayout", {
		AbsoluteContentSize = {
			function(l)
				host.layoutRead()
				return arrange(l).content
			end,
		},
	})
	host.derive("UIGridLayout", {
		AbsoluteCellSize = {
			function(l)
				host.layoutRead()
				local parent = holder(l)
				if not (parent and parent:IsA("GuiBase2d")) then
					return Vector2.new(l.CellSize.X.Offset, l.CellSize.Y.Offset)
				end
				return arrange(l).cellSize / select(3, area(parent))
			end,
		},
		AbsoluteCellCount = {
			function(l)
				host.layoutRead()
				return arrange(l).cellCount
			end,
		},
	})
	host.derive("ScrollingFrame", {
		AbsoluteCanvasSize = {
			function(sf)
				host.layoutRead()
				return canvasOf(sf).canvas
			end,
		},
		AbsoluteWindowSize = {
			function(sf)
				host.layoutRead()
				return canvasOf(sf).window
			end,
		},
	})
	-- An object's AbsolutePosition: the corner of its box before its own turn, around where
	-- the turns of what holds it bring its middle.
	host.guiCorner = reading(function(obj)
		local at, size = layout(obj, false), nil
		local mid
		local holds = around(obj)
		while holds and holds:IsA("GuiObject") do
			local turn = prop(holds, "Rotation")
			if turn ~= 0 then
				size = size or layout(obj, true)
				mid = mid or at + size / 2
				local pivot = layout(holds, false) + layout(holds, true) / 2
				local d, c, s = mid - pivot, math.cos(math.rad(turn)), math.sin(math.rad(turn))
				mid = pivot + Vector2.new(d.X * c - d.Y * s, d.X * s + d.Y * c)
			end
			holds = around(holds)
		end
		return if mid then mid - size / 2 else at
	end)
	-- Where an object's box is before any turn, or its size.
	host.guiLayout = layout
	-- Which bars a ScrollingFrame shows, their thickness and what it scrolls over.
	host.scrollBars = canvasOf
	-- The most a ScrollingFrame's CanvasPosition can be.
	function host.canvasLimit(sf)
		return canvasOf(sf).limit
	end
	-- Layouts are laid out every frame, as on each render step, so they apply at once.
	method("UIGridStyleLayout", "ApplyLayout", function() end)
	-- On clients, which render, what the layout works out fires its changed signals after
	-- the next PreRender, or at once when anything reads what a layout worked out, for
	-- objects something listens to. Heartbeat is connected only while there are any, so
	-- other runs keep skipping idle frames.
	do
		local LIVE = {
			AbsoluteSize = "GuiBase2d",
			AbsolutePosition = "GuiBase2d",
			AbsoluteRotation = "GuiBase2d",
			AbsoluteContentSize = "UIGridStyleLayout",
			AbsoluteCellCount = "UIGridLayout",
			AbsoluteCellSize = "UIGridLayout",
			AbsoluteCanvasSize = "ScrollingFrame",
			AbsoluteWindowSize = "ScrollingFrame",
			TextBounds = "TextLabel TextButton TextBox",
			TextFits = "TextLabel TextButton TextBox",
			OpenTypeFeaturesError = "TextLabel TextButton TextBox",
		}
		-- As they fire. Text that sizes its object is measured before it.
		local ORDER = {
			"AbsolutePosition",
			"AbsoluteSize",
			"AbsoluteRotation",
			"AbsoluteContentSize",
			"AbsoluteCellSize",
			"AbsoluteCellCount",
			"AbsoluteCanvasSize",
			"CanvasPosition",
			"AbsoluteWindowSize",
			"TextBounds",
			"TextFits",
			"OpenTypeFeaturesError",
		}
		local TEXT_FIRST = table.clone(ORDER)
		table.insert(TEXT_FIRST, 1, table.remove(TEXT_FIRST, 10))
		-- What each object counted as at the latest frame, by property, and since when
		-- each has been where it is.
		local watched, conn, placed = host.byObject(), nil, setmetatable({}, { __mode = "k" })
		memo.watched = watched
		local last
		local function nothing(o, name)
			if name == "TextFits" or name == "OpenTypeFeaturesError" then
				return false
			elseif name == "AbsoluteRotation" or name == "AbsoluteCellCount" then
				return 0
			end
			return if name == "AbsolutePosition" then Vector2.zero - host.guiInset(o) else Vector2.zero
		end
		-- Puts news in the order of the tree, a layout before what else its parent holds.
		local function inTree(news)
			local under, tops = {}, {}
			for _, one in news do
				local o = one.o
				under[o] = under[o] or {}
				under[o].news = one
				while o.Parent and not (under[o] and under[o].linked) do
					under[o] = under[o] or {}
					under[o].linked = true
					under[o.Parent] = under[o.Parent] or {}
					under[o.Parent].holds = true
					o = o.Parent
				end
				if not o.Parent and not table.find(tops, o) then
					table.insert(tops, o)
				end
			end
			local out = {}
			local function walk(o)
				local entry = under[o]
				if entry.news then
					table.insert(out, entry.news)
				end
				if entry.holds then
					local children = o:GetChildren()
					for pass = 1, 2 do
						for _, child in children do
							if under[child] and (pass == 1) == child:IsA("UIGridStyleLayout") then
								walk(child)
							end
						end
					end
				end
			end
			for _, top in tops do
				walk(top)
			end
			return out
		end
		local busy = false
		local function step()
			refresh()
			if last == memo.changes and next(watched) then
				return
			end
			busy, last = true, memo.changes
			placed = setmetatable({}, { __mode = "k" })
			local news = {}
			local list
			if allDue then
				list = host.eachKept(watched)
			else
				list = {}
				for o in due do
					list[o] = rawget(watched, o)
				end
			end
			due, allDue = {}, false
			for o, was in list do
				local screen = o:FindFirstAncestorWhichIsA("LayerCollector")
				if host.isDestroyed(o) or not o:FindFirstAncestorOfClass("DataModel") then
					host.keep(watched, o, nil)
				elseif screen and not screen.Enabled then
					due[o] = true
					continue
				elseif o:IsA("GuiBase2d") or (o.Parent and o.Parent:IsA("GuiBase2d")) then
					local one
					for _, name in if was.TextBounds ~= nil and o.AutomaticSize ~= Enum.AutomaticSize.None then TEXT_FIRST else ORDER do
						if name == "CanvasPosition" and was[name] then
							-- A canvas that shrank takes its position along.
							if not host.pulled[o] and o.CanvasPosition ~= o.CanvasPosition:Min(host.canvasLimit(o)) then
								if not one then
									one = { o = o }
									table.insert(news, one)
								end
								table.insert(one, name)
							end
						elseif was[name] ~= nil then
							local now = o[name]
							if now ~= was[name] then
								was[name] = now
								if not one then
									one = { o = o }
									table.insert(news, one)
								end
								table.insert(one, name)
							end
						end
					end
				end
			end
			busy = false
			for _, one in if news[2] then inTree(news) else news do
				for _, name in one do
					if name == "CanvasPosition" then
						one.o.CanvasPosition = one.o.CanvasPosition:Min(host.canvasLimit(one.o))
					elseif name ~= one.o then
						host.event(one.o, "Changed"):fire(name)
						host.event(one.o, name):fire()
					end
				end
			end
			if not next(watched) and conn then
				conn:Disconnect()
				conn, host.phases.layout = nil, nil
			end
		end
		-- The screen is another one now. A client's top bar moves what is there without
		-- telling of it.
		function host.sized(c)
			forget()
			if c then
				busy = true
				for o, was in watched do
					if was.AbsolutePosition ~= nil and host.contextOf(o) == c then
						was.AbsolutePosition = o.AbsolutePosition
					end
				end
				busy = false
			end
		end
		-- Before a script hears what a layout worked out.
		function host.layoutRead()
			if busy or memo.depth > 0 then
				return
			elseif conn then
				step()
			elseif next(placed) then
				placed = setmetatable({}, { __mode = "k" })
			end
		end
		local function watch(o, name)
			local st = watched[o]
			if st and st[name] ~= nil then
				return
			end
			if not st then
				st = {}
				host.keep(watched, o, st)
				last = nil
			end
			-- Before its first layout it is empty.
			busy = true
			if name == "CanvasPosition" then
				st[name] = true
			elseif placed[o] == env.time() then
				st[name] = nothing(o, name)
				due[o] = true
			else
				st[name] = o[name]
			end
			busy = false
			if not conn then
				conn, host.phases.layout = heartbeat:Connect(function() end), step
			end
		end
		local afterCanvas = host.afterWrite.CanvasPosition
		host.afterWrite.CanvasPosition = function(o, v, ...)
			if afterCanvas then
				afterCanvas(o, v, ...)
			end
			if v ~= Vector2.zero and host.contextOf(o) then
				watch(o, "CanvasPosition")
			end
		end
		local function live(o, name)
			for class in string.gmatch(LIVE[name] or "", "%a+") do
				if o:IsA(class) then
					return true
				end
			end
			return false
		end
		local function onClient(o)
			local root = o:FindFirstAncestorOfClass("DataModel")
			return root ~= nil and root ~= game
		end
		-- Those heard before they are anywhere.
		local early = setmetatable({}, { __mode = "k" })
		local function hear(o, key)
			for _, name in if key == "Changed" then ORDER else { key } do
				if live(o, name) then
					watch(o, name)
				end
			end
		end
		function host.heardLive(o, key)
			if not (LIVE[key] or key == "Changed") or not (o:IsA("GuiBase2d") or o:IsA("UIGridStyleLayout")) then
				return
			elseif onClient(o) then
				hear(o, key)
			else
				early[o] = early[o] or {}
				early[o][key] = true
			end
		end
		host.watchChanges(function(o, key, same)
			noted(o, key, same)
		end, nil, moves)
		host.watchChanges(function(o)
			if o:IsA("GuiBase2d") or o:IsA("BasePlayerGui") or o:IsA("UIGridStyleLayout") then
				if not onClient(o) then
					return
				end
				local function came(d)
					if d:IsA("GuiBase2d") or d:IsA("UIGridStyleLayout") then
						placed[d] = env.time()
						for name in early[d] or {} do
							hear(d, name)
						end
					end
				end
				came(o)
				for _, d in o:GetDescendants() do
					came(d)
				end
			end
		end, { Parent = true }, function(class)
			return host.classIs(class, "GuiBase2d") or host.classIs(class, "BasePlayerGui") or host.classIs(class, "UIGridStyleLayout")
		end)
	end
	return layout
end
