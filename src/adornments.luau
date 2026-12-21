-- Handle adornment input, on clients. A visible HandleAdornment in the player's
-- PlayerGui whose Adornee is in the client's Workspace fires MouseEnter and
-- MouseLeave as the mouse moves onto and off it, MouseButton1Down when the left
-- button or a touch goes down over it and MouseButton1Up when it comes up over it,
-- on the client's copy, as Roblox documents. Input a GUI or bound action sinks
-- reaches none. The adornment sits at its Adornee's frame (a Model's bounding box,
-- or the world's origin for Terrain), moved by SizeRelativeOffset times half the
-- Adornee's size, then by its CFrame. Shapes are hit as drawn: a box of Size, a
-- sphere of Radius, a cylinder of Height along Z with Radius, InnerRadius and
-- Angle, a cone from its base at the origin to its tip Height along the look
-- direction, an image of Size in the XY plane, and a line of Length along the look
-- direction within half its Thickness in pixels. Roblox does not document where a
-- cylinder's Angle sector starts; here it turns counterclockwise from the X axis.
-- Adornments drawn on top (AlwaysOnTop with Default shading, or XRay, XRayShaded
-- or AlwaysOnTop shading) take the mouse first, by ZIndex and then distance; the
-- others only when nothing in the world is nearer.
return function(host, env)
	local headless = env.headless
	local V = Vector3.new
	local EVENTS = { "MouseButton1Down", "MouseButton1Up", "MouseEnter", "MouseLeave" }
	for _, name in EVENTS do
		host.property("HandleAdornment", name, function(o)
			return host.event(o, name)
		end)
	end
	local RANGE = 10000
	local S = Enum.AdornShading

	-- Where a ray first enters a shape, as a distance along it, from the intervals
	-- between the surfaces it crosses: the first one whose middle is inside.
	local function enter(origin, dir, cuts, inside)
		table.insert(cuts, 0)
		table.sort(cuts)
		for i, t in cuts do
			if t >= 0 then
				local after = cuts[i + 1] or (t + 1)
				local mid = (t + after) / 2
				if inside(origin + dir * mid) then
					return t
				end
			end
		end
		return nil
	end
	local function plane(cuts, o, d, axis, at)
		local od, dd = o[axis], d[axis]
		if math.abs(dd) > 1e-12 then
			table.insert(cuts, (at - od) / dd)
		end
	end
	-- Crossings of x^2 + y^2 = (r + k z)^2.
	local function round(cuts, o, d, r, k)
		local a = d.X * d.X + d.Y * d.Y - k * k * d.Z * d.Z
		local b = 2 * (o.X * d.X + o.Y * d.Y - k * d.Z * (r + k * o.Z))
		local c = o.X * o.X + o.Y * o.Y - (r + k * o.Z) ^ 2
		if math.abs(a) < 1e-12 then
			if math.abs(b) > 1e-12 then
				table.insert(cuts, -c / b)
			end
			return
		end
		local disc = b * b - 4 * a * c
		if disc >= 0 then
			local s = math.sqrt(disc)
			table.insert(cuts, (-b - s) / (2 * a))
			table.insert(cuts, (-b + s) / (2 * a))
		end
	end
	local HIT = {}
	function HIT.BoxHandleAdornment(a, o, d)
		local h = a.Size / 2
		local cuts = {}
		for _, axis in { "X", "Y", "Z" } do
			plane(cuts, o, d, axis, h[axis])
			plane(cuts, o, d, axis, -h[axis])
		end
		return enter(o, d, cuts, function(p)
			return math.abs(p.X) <= h.X and math.abs(p.Y) <= h.Y and math.abs(p.Z) <= h.Z
		end)
	end
	function HIT.SphereHandleAdornment(a, o, d)
		local r = a.Radius
		local cuts = {}
		local b, c = 2 * o:Dot(d), o:Dot(o) - r * r
		local disc = b * b - 4 * d:Dot(d) * c
		if disc >= 0 then
			local s = math.sqrt(disc)
			table.insert(cuts, (-b - s) / (2 * d:Dot(d)))
			table.insert(cuts, (-b + s) / (2 * d:Dot(d)))
		end
		return enter(o, d, cuts, function(p)
			return p.Magnitude <= r
		end)
	end
	function HIT.CylinderHandleAdornment(a, o, d)
		local h, r, inner = a.Height / 2, a.Radius, math.max(a.InnerRadius, 0)
		local sector = math.rad(math.clamp(a.Angle, 0, 360))
		local cuts = {}
		plane(cuts, o, d, "Z", h)
		plane(cuts, o, d, "Z", -h)
		round(cuts, o, d, r, 0)
		if inner > 0 then
			round(cuts, o, d, inner, 0)
		end
		if sector < 2 * math.pi then
			-- The sector's edges are half-planes through the Z axis.
			for _, angle in { 0, sector } do
				local n = V(-math.sin(angle), math.cos(angle), 0)
				local dn = d:Dot(n)
				if math.abs(dn) > 1e-12 then
					table.insert(cuts, -o:Dot(n) / dn)
				end
			end
		end
		return enter(o, d, cuts, function(p)
			local radial = p.X * p.X + p.Y * p.Y
			if math.abs(p.Z) > h or radial > r * r or radial < inner * inner then
				return false
			end
			return sector >= 2 * math.pi or math.atan2(p.Y, p.X) % (2 * math.pi) <= sector
		end)
	end
	function HIT.ConeHandleAdornment(a, o, d)
		local height, r = a.Height, a.Radius
		if height <= 0 then
			return nil
		end
		local cuts = {}
		plane(cuts, o, d, "Z", 0)
		plane(cuts, o, d, "Z", -height)
		round(cuts, o, d, r, r / height)
		return enter(o, d, cuts, function(p)
			if p.Z > 0 or p.Z < -height then
				return false
			end
			local at = r * (1 + p.Z / height)
			return p.X * p.X + p.Y * p.Y <= at * at
		end)
	end
	function HIT.ImageHandleAdornment(a, o, d)
		if math.abs(d.Z) < 1e-12 then
			return nil
		end
		local t = -o.Z / d.Z
		local p = o + d * t
		local h = a.Size / 2
		return if t >= 0 and math.abs(p.X) <= h.X and math.abs(p.Y) <= h.Y then t else nil
	end
	-- A line hits within half its thickness in pixels, at its distance from the camera.
	function HIT.LineHandleAdornment(a, o, d, camera)
		local length = a.Length
		local e = V(0, 0, -1)
		-- Closest points of the ray (o + d s) and the segment (e u, 0 <= u <= length).
		local b, dd = d:Dot(e), d:Dot(d)
		local dw, ew = d:Dot(o), e:Dot(o)
		local denom = dd - b * b
		local u = if denom < 1e-12 then ew else (dd * ew - b * dw) / denom
		u = math.clamp(u, 0, length)
		local s = math.max((e * u - o):Dot(d) / dd, 0)
		local gap = ((o + d * s) - e * u).Magnitude
		local view = camera.ViewportSize.Y
		local pixel = 2 * s * math.tan(math.rad(camera.FieldOfView) / 2) / math.max(view, 1)
		return if gap <= math.max(a.Thickness, 1) / 2 * pixel then s else nil
	end

	local function frameOf(a)
		local adornee = a.Adornee
		if not adornee then
			return nil
		end
		local base, size
		if adornee:IsA("Terrain") then
			base, size = CFrame.identity, Vector3.zero
		elseif adornee:IsA("BasePart") then
			base, size = adornee.CFrame, adornee.Size
		elseif adornee:IsA("Model") then
			base, size = adornee:GetBoundingBox()
		else
			return nil
		end
		return base * CFrame.new(a.SizeRelativeOffset * size / 2) * a.CFrame
	end
	local function onTop(a)
		local shading = if a:IsA("BoxHandleAdornment")
				or a:IsA("SphereHandleAdornment")
				or a:IsA("CylinderHandleAdornment")
				or a:IsA("ConeHandleAdornment")
			then a.Shading
			else S.Default
		if shading == S.Default then
			return a.AlwaysOnTop
		end
		return shading == S.XRay or shading == S.XRayShaded or shading == S.AlwaysOnTop
	end

	local function watchAdornments(p)
		local world = headless.clientGame(p)
		local input = world:GetService("UserInputService")
		local workspace = world:GetService("Workspace")
		local hovered = nil
		-- The adornment under a screen point, or nil.
		local function target(at)
			local me = world:GetService("Players").LocalPlayer
			local gui = me and me:FindFirstChildOfClass("PlayerGui")
			local camera = workspace.CurrentCamera
			if not (gui and camera) then
				return nil
			end
			local ray = camera:ScreenPointToRay(at.X, at.Y)
			local blocked = nil
			local best, bestTop, bestZ, bestT = nil, false, 0, math.huge
			for _, a in gui:GetDescendants() do
				local hit = HIT[a.ClassName]
				if not (hit and a.Visible and a.Adornee and a.Adornee:IsDescendantOf(workspace)) then
					continue
				end
				local frame = frameOf(a)
				if not frame then
					continue
				end
				local o = frame:PointToObjectSpace(ray.Origin)
				local d = frame:VectorToObjectSpace(ray.Direction)
				local t = hit(a, o, d, camera)
				if not t or t > RANGE then
					continue
				end
				local top = onTop(a)
				if not top then
					if blocked == nil then
						local result = workspace:Raycast(ray.Origin, ray.Direction * RANGE)
						blocked = if result then result.Distance else math.huge
					end
					if t > blocked then
						continue
					end
				end
				local z = if top then a.ZIndex else 0
				local better
				if top ~= bestTop then
					better = top
				elseif top and z ~= bestZ then
					better = z > bestZ
				else
					better = t < bestT
				end
				if not best or better then
					best, bestTop, bestZ, bestT = a, top, z, t
				end
			end
			return best
		end
		local function hover(a)
			if a ~= hovered then
				local old = hovered
				hovered = a
				if old and old.Parent then
					host.event(old, "MouseLeave"):fire()
				end
				if a then
					host.event(a, "MouseEnter"):fire()
				end
			end
		end
		local BUTTON = { [Enum.UserInputType.MouseButton1] = true, [Enum.UserInputType.Touch] = true }
		host.onClient(p, function()
			input.InputBegan:Connect(function(io, processed)
				if BUTTON[io.UserInputType] and not processed then
					local a = target(Vector2.new(io.Position.X, io.Position.Y))
					if a then
						host.event(a, "MouseButton1Down"):fire()
					end
				end
			end)
			input.InputEnded:Connect(function(io, processed)
				if BUTTON[io.UserInputType] and not processed then
					local a = target(Vector2.new(io.Position.X, io.Position.Y))
					if a then
						host.event(a, "MouseButton1Up"):fire()
					end
				end
			end)
			input.InputChanged:Connect(function(io, processed)
				if io.UserInputType == Enum.UserInputType.MouseMovement then
					hover(if processed then nil else target(Vector2.new(io.Position.X, io.Position.Y)))
				end
			end)
		end)
	end

	local started = host.clientStarted
	function host.clientStarted(p, ...)
		if started then
			started(p, ...)
		end
		watchAdornments(p)
	end
end
