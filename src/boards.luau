-- The SurfaceGuis and BillboardGuis a client sees: each is painted apart, and then
-- stands in the world as a flat picture, or lies over it when it's AlwaysOnTop.
return function(host)
	local N = Enum.NormalId
	-- Which way a face's canvas runs, across and down, as seen from outside.
	local FACES = {
		[N.Front] = { -Vector3.xAxis, -Vector3.yAxis },
		[N.Back] = { Vector3.xAxis, -Vector3.yAxis },
		[N.Left] = { Vector3.zAxis, -Vector3.yAxis },
		[N.Right] = { -Vector3.zAxis, -Vector3.yAxis },
		[N.Top] = { -Vector3.zAxis, Vector3.xAxis },
		[N.Bottom] = { -Vector3.zAxis, -Vector3.xAxis },
	}
	-- The most pixels painted for one.
	local MOST = 2 ^ 23
	-- The corners of all that a GUI shows, which may reach past its own size.
	local function reach(gui, size)
		if gui.ClipsDescendants then
			return 0, 0, size.X, size.Y
		end
		local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
		local function add(at, big)
			x0, y0 = math.min(x0, at.X), math.min(y0, at.Y)
			x1, y1 = math.max(x1, at.X + big.X), math.max(y1, at.Y + big.Y)
		end
		local function walk(parent)
			for _, o in parent:GetChildren() do
				if not o:IsA("GuiObject") or not o.Visible then
					continue
				end
				local at, big = o.AbsolutePosition, o.AbsoluteSize
				local wide = 0
				-- Borders, strokes and shadows go past it.
				local more = o.BorderSizePixel
				for _, c in o:GetChildren() do
					if c:IsA("UIStroke") then
						more = math.max(more, c.Thickness * 2)
					elseif c:IsA("UIShadow") then
						more = math.max(more, 100)
					end
				end
				if o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox") then
					-- So does text that has no room.
					local lines = #string.split(o.Text, "\n")
					more += math.max(lines * o.TextSize * o.LineHeight * 1.5 - big.Y, 0) + o.TextSize / 2
					if not o.TextWrapped and not o.TextScaled then
						wide = math.max(#o.Text * o.TextSize - big.X, 0)
					end
				end
				if o.AbsoluteRotation ~= 0 then
					more += big.Magnitude / 2
				end
				local pad = Vector2.new(math.min(more + wide, 2000), math.min(more, 1000))
				add(at - pad, big + pad * 2)
				if not o.ClipsDescendants or o.AbsoluteRotation ~= 0 then
					walk(o)
				end
			end
		end
		walk(gui)
		-- Whole units, so that what is drawn keeps its place.
		return math.floor(x0), math.floor(y0), math.ceil(x1), math.ceil(y1)
	end
	local function boxOf(o)
		if o:IsA("BasePart") then
			return o.CFrame, o.Size
		elseif o:IsA("Attachment") then
			return o.WorldCFrame, Vector3.zero
		elseif o:IsA("Model") then
			return o:GetBoundingBox()
		end
		return nil
	end

	-- Paints a canvas `zoom` times as large, from one corner of a GUI to another.
	local function paint(gui, dense, zoom, x0, y0, x1, y1, more)
		local w, h = math.ceil((x1 - x0) * dense * zoom + more.X), math.ceil((y1 - y0) * dense * zoom + more.Y)
		if not (w > 0 and h > 0 and w * h < 2 ^ 26) then
			return nil
		end
		local canvas = host.canvas(w, h, { 0, 0, 0, 0 }, zoom, more.X, more.Y)
		host.paintGui(canvas, gui, dense, Vector2.new(-x0, -y0))
		return canvas, w, h
	end
	local function surface(gui, on, view)
		local at, size = boxOf(on)
		local whole = gui.AbsoluteSize
		if not on:IsA("BasePart") or whole.X < 1 or whole.Y < 1 then
			return nil
		end
		if gui.MaxDistance > 0 and (at.Position - view.eye.Position).Magnitude > gui.MaxDistance then
			return nil
		end
		local across, down = unpack(FACES[gui.Face])
		local out = down:Cross(across)
		local wide, high = math.abs(across:Dot(size)), math.abs(down:Dot(size))
		-- Studs for each unit.
		local ux, uy = wide / whole.X, high / whole.Y
		local x0, y0, x1, y1 = reach(gui, whole)
		if not (x1 > x0 and y1 > y0) then
			return nil
		end
		local face = at * CFrame.fromMatrix(out * (math.abs(out:Dot(size)) / 2), across, -down, out)
		if (view.eye.Position - face.Position):Dot(face.LookVector) >= 0 then
			return nil
		end
		-- As many pixels as the nearest of it takes on the picture.
		local near = math.huge
		for i = 0, 4 do
			for j = 0, 4 do
				local x, y = x0 + (x1 - x0) * i / 4, y0 + (y1 - y0) * j / 4
				local p = face * Vector3.new((x - whole.X / 2) * ux, (whole.Y / 2 - y) * uy, 0)
				local z = -view.eye:PointToObjectSpace(p).Z
				if z > 0 then
					near = math.min(near, math.max(z, 0.5))
				end
			end
		end
		if near == math.huge then
			return nil
		end
		local zoom = math.min(view.scale / near * math.max(ux, uy), math.sqrt(MOST / ((x1 - x0) * (y1 - y0))))
		local canvas, w, h = paint(gui, view.dense, zoom / view.dense, x0, y0, x1, y1, Vector2.zero)
		if not canvas then
			return nil
		end
		-- The canvas ends on whole pixels.
		x1, y1 = x0 + w / zoom, y0 + h / zoom
		return {
			canvas = canvas,
			w = w,
			h = h,
			at = face * CFrame.new(((x0 + x1) - whole.X) / 2 * ux, (whole.Y - (y0 + y1)) / 2 * uy, 0),
			size = { (x1 - x0) * ux, (y1 - y0) * uy },
		}
	end
	local function billboard(gui, on, view)
		local at, size = boxOf(on)
		local whole = gui.AbsoluteSize
		if not at or whole.X <= 0 or whole.Y <= 0 then
			return nil
		end
		local half = size / 2
		local p = at.Position + gui.StudsOffsetWorldSpace + at:VectorToWorldSpace(gui.ExtentsOffsetWorldSpace * half)
		p = view.eye:PointToObjectSpace(p) + gui.StudsOffset
		-- The part's own box, as wide and high as the camera sees it.
		local turn = view.eye:ToObjectSpace(at)
		local function along(axis)
			return math.abs(turn.XVector:Dot(axis)) * half.X
				+ math.abs(turn.YVector:Dot(axis)) * half.Y
				+ math.abs(turn.ZVector:Dot(axis)) * half.Z
		end
		p += gui.ExtentsOffset * Vector3.new(along(Vector3.xAxis), along(Vector3.yAxis), along(Vector3.zAxis))
		local far = -p.Z
		if far <= 0.05 then
			return nil
		end
		local dense = view.dense
		-- Its corner on the picture. One that is on top starts on a whole pixel.
		local x = view.w / 2 + p.X / far * view.scale + (gui.SizeOffset.X - 0.5) * whole.X * dense
		local y = view.h / 2 - p.Y / far * view.scale - (gui.SizeOffset.Y + 0.5) * whole.Y * dense
		if gui.AlwaysOnTop then
			return { x = math.round(x) / dense, y = math.round(y) / dense, far = far, size = whole }
		end
		local x0, y0, x1, y1 = reach(gui, whole)
		if not (x1 > x0 and y1 > y0) then
			return nil
		end
		local left, top = x + x0 * dense, y + y0 * dense
		if left > view.w or top > view.h or x + x1 * dense < 0 or y + y1 * dense < 0 then
			return nil
		end
		local more = Vector2.new(left - math.floor(left), top - math.floor(top))
		local canvas, w, h = paint(gui, dense, 1, x0, y0, x1, y1, more)
		if not canvas then
			return nil
		end
		left, top = math.floor(left), math.floor(top)
		local stud = far / view.scale
		return {
			canvas = canvas,
			w = w,
			h = h,
			depth = far,
			at = view.eye * CFrame.new((left + w / 2 - view.w / 2) * stud, (view.h / 2 - top - h / 2) * stud, -far),
			size = { w * stud, h * stud },
		}
	end

	-- What a client's camera may see of them, those in the world and those on top, the
	-- nearest last.
	return function(game, w, h, dense)
		local world = game:GetService("Workspace")
		local camera = world.CurrentCamera
		local inside, top = {}, {}
		if not camera then
			return inside, top
		end
		local view = {
			w = w,
			h = h,
			dense = dense,
			eye = camera.CFrame,
			scale = h / 2 / math.tan(math.rad(camera.FieldOfView) / 2),
		}
		local me = game:GetService("Players").LocalPlayer
		local screen = me and me:FindFirstChildOfClass("PlayerGui")
		for _, from in { world, screen or nil } do
			for _, gui in from:GetDescendants() do
				local flat = gui:IsA("SurfaceGui")
				if not (flat or gui:IsA("BillboardGui")) or not gui.Enabled then
					continue
				end
				local on = gui.Adornee or gui.Parent
				if not on or not on:IsA("PVInstance") and not on:IsA("Attachment") or not on:IsDescendantOf(world) then
					continue
				end
				local board = (if flat then surface else billboard)(gui, on, view)
				if board then
					board.gui, board.on = gui, on
					board.far = board.far or (board.at.Position - view.eye.Position).Magnitude
					table.insert(if gui.AlwaysOnTop then top else inside, board)
				end
			end
		end
		table.sort(top, function(a, b)
			return a.far > b.far
		end)
		return inside, top, view
	end
end
