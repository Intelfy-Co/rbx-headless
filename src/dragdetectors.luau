-- 3D drag detectors. A left mouse button or touch that a client's GUI does not
-- sink, over a part whose deepest click detector is an enabled DragDetector
-- within MaxActivationDistance of the local character, starts a drag; moving the
-- mouse or finger continues it and releasing ends it. With RunLocally false the
-- server's copy fires DragStart, DragContinue and DragEnd and moves the server's
-- object, which replicates; with RunLocally true the client's copy does both.
-- Each move proposes motion by DragStyle in the reference frame, clamps it to the
-- translation and angle limits, runs the constraint functions and sets DragFrame,
-- the pivot relative to the reference frame, then moves the object by
-- ResponseStyle.
return function(host, env, heartbeat, signal)
	local method, derive, raw, rawSet = host.method, host.derive, host.rawGet, host.rawSet
	local headless = env.headless
	local V, zero = Vector3.new, Vector3.zero
	local RANGE = 1000
	-- How far a click reaches.
	local REACH = 2048

	local function shown(v)
		return if type(v) == "number" then "double" else typeof(v)
	end
	for _, name in { "DragStart", "DragContinue", "DragEnd" } do
		host.property("DragDetector", name, function(o)
			return host.event(o, name)
		end)
	end

	-- Per detector: constraint functions, the style and permission functions and the
	-- drag in progress.
	local state = {}
	local function info(d)
		local s = state[d]
		if not s then
			s = { constraints = {}, added = 0 }
			state[d] = s
		end
		return s
	end

	-- Axis is the X axis and SecondaryAxis the Y axis of Orientation's frame, as for
	-- attachments. Setting Axis turns the frame by the shortest rotation onto it, and
	-- setting SecondaryAxis keeps Axis and turns the frame about it; a zero vector, or
	-- a secondary axis along Axis, changes nothing, as in Studio. WorldAxis and
	-- WorldSecondaryAxis are them in the reference frame.
	local function frameOf(d)
		local o = d.Orientation
		return CFrame.fromOrientation(math.rad(o.X), math.rad(o.Y), math.rad(o.Z))
	end
	local function stored(d, key, default)
		local ok, v = pcall(raw, d, key)
		return if ok and v ~= nil then v else default
	end
	-- Until an axis is set it comes from Orientation, without float noise.
	local function clean(v)
		local function c(n)
			local r = math.round(n)
			return if math.abs(n - r) < 1e-6 then r + 0 else n
		end
		return V(c(v.X), c(v.Y), c(v.Z))
	end
	local function axisOf(d)
		return stored(d, "Axis", nil) or clean(frameOf(d).RightVector)
	end
	local function secondaryOf(d)
		return stored(d, "SecondaryAxis", nil) or clean(frameOf(d).UpVector)
	end
	local function say(d, key)
		host.event(d, key):fire()
		host.event(d, "Changed"):fire(key)
	end
	-- Takes the axes, reporting those that changed. The secondary axis is reported as it
	-- follows the axis, to `carried`, and again if it then goes on to y.
	local function publish(d, x, y, carried)
		local ox, oy = axisOf(d), secondaryOf(d)
		carried = carried or y
		local frame = CFrame.fromMatrix(zero, x, y)
		local rx, ry, rz = frame:ToOrientation()
		local orientation = V(math.deg(rx), math.deg(ry), math.deg(rz))
		local turned = stored(d, "Orientation", nil) ~= orientation
		rawSet(d, "Axis", x)
		rawSet(d, "SecondaryAxis", y)
		rawSet(d, "Orientation", orientation)
		local moved = not carried:FuzzyEq(oy, 1e-6)
		if moved then
			say(d, "SecondaryAxis")
			say(d, "WorldSecondaryAxis")
		end
		if not x:FuzzyEq(ox, 1e-6) then
			say(d, "Axis")
			say(d, "WorldAxis")
		end
		if not y:FuzzyEq(carried, 1e-6) then
			say(d, "SecondaryAxis")
			say(d, "WorldSecondaryAxis")
		end
		return turned
	end
	-- The secondary axis square to a new axis x, or the old axis backward when the two
	-- are parallel.
	local function carry(d, x)
		local y = secondaryOf(d)
		return host.math.square(x, if x:Cross(y).Magnitude < 1e-6 then -axisOf(d) else y)
	end
	local function setAxis(d, v)
		if v.Magnitude < 1e-9 then
			return true
		end
		local x = host.math.twice(v)
		if publish(d, x, carry(d, x)) then
			say(d, "Orientation")
		end
		return true
	end
	local function setSecondary(d, v)
		local x = axisOf(d)
		local y = v - v:Dot(x) * x
		if y.Magnitude < 1e-9 then
			return true
		end
		if publish(d, x, host.math.square(x, v)) then
			say(d, "Orientation")
		end
		return true
	end
	local reference
	local function vector(key, v)
		if typeof(v) ~= "Vector3" then
			error(`Unable to assign property {key}. Vector3 expected, got {typeof(v)}`, 0)
		end
		return v
	end
	local function number(key, lo, hi)
		return {
			function(d)
				return raw(d, key)
			end,
			function(d, v)
				if type(v) ~= "number" then
					error(`Unable to assign property {key}. number expected, got {typeof(v)}`, 0)
				end
				local n = math.clamp(v, lo, hi)
				if n ~= v and v == v then
					d[key] = n
					return true
				end
				return nil
			end,
		}
	end
	derive("DragDetector", {
		Axis = {
			axisOf,
			function(d, v)
				return setAxis(d, vector("Axis", v))
			end,
		},
		SecondaryAxis = {
			secondaryOf,
			function(d, v)
				return setSecondary(d, vector("SecondaryAxis", v))
			end,
		},
		Orientation = {
			function(d)
				return raw(d, "Orientation")
			end,
			function(d, v)
				v = vector("Orientation", v)
				local frame = host.math.stored("axes", host.math.oriented(zero, v, "YXZ"))
				v = host.math.degrees(frame, "YXZ")
				local old, x = raw(d, "Orientation"), frame.RightVector
				publish(d, x, frame.UpVector, carry(d, x))
				rawSet(d, "Orientation", v)
				if old ~= v then
					say(d, "Orientation")
				end
				return true
			end,
		},
		WorldAxis = {
			function(d)
				return reference(d):VectorToWorldSpace(axisOf(d))
			end,
			function(d, v)
				return setAxis(d, reference(d):VectorToObjectSpace(vector("WorldAxis", v)))
			end,
		},
		WorldSecondaryAxis = {
			function(d)
				return reference(d):VectorToWorldSpace(secondaryOf(d))
			end,
			function(d, v)
				return setSecondary(d, reference(d):VectorToObjectSpace(vector("WorldSecondaryAxis", v)))
			end,
		},
		MinDragAngle = number("MinDragAngle", -180, 180),
		MaxDragAngle = number("MaxDragAngle", -180, 180),
		MaxForce = number("MaxForce", 0, math.huge),
		MaxTorque = number("MaxTorque", 0, math.huge),
		TrackballRadialPullFactor = number("TrackballRadialPullFactor", 0, 1),
		TrackballRollFactor = number("TrackballRollFactor", 0, 1),
	})

	-- The reference frame: ReferenceInstance's pivot, or an Attachment's world frame;
	-- otherwise a frame with the world's axes at the pivot of the detector's parent,
	-- fixed at that point while a drag lasts.
	local function draggable(d)
		local parent = d.Parent
		return if parent and (parent:IsA("BasePart") or parent:IsA("Model")) then parent else nil
	end
	function reference(d)
		local r = d.ReferenceInstance
		if r and r:IsA("PVInstance") then
			return r:GetPivot()
		elseif r and r:IsA("Attachment") then
			return r.WorldCFrame
		end
		local s = state[d]
		if s and s.drag then
			return s.drag.frame
		end
		local parent = draggable(d)
		return if parent then CFrame.new(parent:GetPivot().Position) else CFrame.identity
	end
	method("DragDetector", "GetReferenceFrame", function(d)
		return reference(d)
	end)
	method("DragDetector", "AddConstraintFunction", function(d, priority, fn)
		if type(priority) ~= "number" then
			error(`Unable to cast {shown(priority)} to int`, 2)
		elseif type(fn) ~= "function" then
			error(`Unable to cast {shown(fn)} to Function`, 2)
		end
		local s = info(d)
		s.added += 1
		local connection = signal():Connect(fn)
		table.insert(s.constraints, { priority = math.modf(priority), order = s.added, connection = connection, fn = fn })
		return connection
	end)
	for _, name in { "SetDragStyleFunction", "SetPermissionPolicyFunction" } do
		method("DragDetector", name, function(d, fn)
			if fn ~= nil and type(fn) ~= "function" then
				error(`Unable to cast {shown(fn)} to Function`, 2)
			end
			info(d)[if name == "SetDragStyleFunction" then "style" else "permission"] = fn
		end)
	end

	-- Ray and plane, and the point on a line nearest a ray.
	local function onPlane(ray, point, normal)
		local denom = ray.Direction:Dot(normal)
		if math.abs(denom) < 1e-9 then
			return nil
		end
		local t = (point - ray.Origin):Dot(normal) / denom
		return if t >= 0 then ray.Origin + ray.Direction * t else nil
	end
	local function onLine(ray, point, axis)
		local d = ray.Direction.Unit
		local w = point - ray.Origin
		local b = axis:Dot(d)
		local denom = 1 - b * b
		if denom < 1e-9 then
			return nil
		end
		local s = (b * w:Dot(d) - w:Dot(axis)) / denom
		return point + axis * s
	end
	local function between(a, b)
		a, b = a.Unit, b.Unit
		local cross = a:Cross(b)
		if cross.Magnitude < 1e-9 then
			return CFrame.identity
		end
		return CFrame.fromAxisAngle(cross.Unit, math.atan2(cross.Magnitude, a:Dot(b)))
	end
	-- The angle of a rotation about a unit axis, in degrees.
	local function twist(rotation, axis)
		local spare = if math.abs(axis.Y) < 0.9 then Vector3.yAxis else Vector3.xAxis
		local p = (spare - spare:Dot(axis) * axis).Unit
		local q = rotation:VectorToWorldSpace(p)
		q = q - q:Dot(axis) * axis
		return math.deg(math.atan2(axis:Dot(p:Cross(q)), p:Dot(q)))
	end

	local STYLE = Enum.DragDetectorDragStyle
	-- The style a drag uses: BestForDevice is TranslatePlaneOrLine for the mouse and
	-- TranslatePlane for touch, and the two-mode styles switch with the modifier.
	local function styleOf(drag)
		local style = drag.detector.DragStyle
		if style == STYLE.BestForDevice then
			style = if drag.touch then STYLE.TranslatePlane else STYLE.TranslatePlaneOrLine
		end
		if style == STYLE.TranslatePlaneOrLine then
			return if drag.mode then STYLE.TranslateLine else STYLE.TranslatePlane
		elseif style == STYLE.TranslateLineOrPlane then
			return if drag.mode then STYLE.TranslatePlane else STYLE.TranslateLine
		end
		return style
	end
	-- The proposed DragFrame for a cursor ray, or nil to stay put.
	local function propose(drag, ray, view)
		local d = drag.detector
		local frame = reference(d)
		local localAxis = axisOf(d).Unit
		local axis = frame:VectorToWorldSpace(localAxis)
		local start, hit = drag.start, drag.hit
		local style = styleOf(drag)
		if style == STYLE.Scriptable then
			local fn = info(d).style
			local goal = fn and fn(ray)
			if typeof(goal) ~= "CFrame" then
				return nil
			end
			return frame:ToObjectSpace(goal)
		elseif style == STYLE.RotateAxis then
			local center = frame.Position
			local at = onPlane(ray, hit, axis)
			if not at then
				return nil
			end
			local a, b = hit - center, at - center
			a, b = a - a:Dot(axis) * axis, b - b:Dot(axis) * axis
			if a.Magnitude < 1e-9 or b.Magnitude < 1e-9 then
				return nil
			end
			local angle = math.deg(math.atan2(axis:Dot(a:Cross(b)), a:Dot(b)))
			local lo, hi = d.MinDragAngle, d.MaxDragAngle
			if hi > lo then
				local from = twist(start.Rotation, localAxis)
				angle = math.clamp(from + angle, lo, hi) - from
			end
			return CFrame.fromAxisAngle(localAxis, math.rad(angle)) * start
		elseif style == STYLE.RotateTrackball then
			-- A ball about the pivot through the grabbed point turns the grabbed point
			-- toward the cursor; past its edge, toward the edge by TrackballRadialPullFactor.
			local center = (frame * start).Position
			local radius = (hit - center).Magnitude
			local dir = ray.Direction.Unit
			local along = (center - ray.Origin):Dot(dir)
			local nearest = ray.Origin + dir * along
			local off = (nearest - center).Magnitude
			local target, scale
			if off <= radius then
				target = nearest - dir * math.sqrt(radius * radius - off * off)
				scale = 1
			else
				target = center + (nearest - center).Unit * radius
				scale = d.TrackballRadialPullFactor
			end
			local turn = between(hit - center, target - center)
			local axisW, angle = host.axisAngle(turn)
			turn = CFrame.fromAxisAngle(frame:VectorToObjectSpace(axisW), angle * scale)
			return CFrame.new(start.Position) * turn * start.Rotation
		end
		local at
		if style == STYLE.TranslateLine then
			at = onLine(ray, hit, axis)
		elseif style == STYLE.TranslateViewPlane then
			at = onPlane(ray, hit + drag.moved, view.LookVector)
		else
			at = onPlane(ray, hit, axis)
		end
		if not at then
			return nil
		end
		drag.moved = at - hit
		return CFrame.new(frame:VectorToObjectSpace(at - hit)) * start
	end
	-- Translation limits apply to each axis whose maximum is above its minimum, then
	-- constraint functions run from the highest priority down, in the order added.
	local function constrain(drag, proposed)
		local d = drag.detector
		local lo, hi = d.MinDragTranslation, d.MaxDragTranslation
		local p = proposed.Position
		local function clamp(v, a, b)
			return if b > a then math.clamp(v, a, b) else v
		end
		local limited = V(clamp(p.X, lo.X, hi.X), clamp(p.Y, lo.Y, hi.Y), clamp(p.Z, lo.Z, hi.Z))
		proposed = CFrame.new(limited) * proposed.Rotation
		local list = {}
		for _, c in info(d).constraints do
			if c.connection.Connected then
				table.insert(list, c)
			end
		end
		table.sort(list, function(a, b)
			return if a.priority ~= b.priority then a.priority > b.priority else a.order < b.order
		end)
		for _, c in list do
			local result = c.fn(proposed)
			if typeof(result) == "CFrame" then
				proposed = result
			end
		end
		return proposed
	end

	local RESPONSE = Enum.DragDetectorResponseStyle
	local function rootOf(object)
		if object:IsA("BasePart") then
			return object
		end
		return object.PrimaryPart or object:FindFirstChildWhichIsA("BasePart", true)
	end
	local function partsOf(object)
		local list = if object:IsA("BasePart") then { object } else {}
		for _, p in object:GetDescendants() do
			if p:IsA("BasePart") then
				table.insert(list, p)
			end
		end
		return list
	end
	-- Physical drags of unanchored objects chase their goal each frame, at the error
	-- times Responsiveness, changing velocity by at most MaxForce over the assembly's
	-- mass a second and cancelling gravity; MaxTorque zero stops the turning.
	local chasing, chaser = {}, nil
	local function chase(dt)
		for drag in chasing do
			local object, d = drag.object, drag.detector
			local root = rootOf(object)
			local space = object:FindFirstAncestorOfClass("Workspace")
			if not (root and drag.goal and space) or root.Anchored then
				continue
			end
			local pivot = object:GetPivot()
			local r = d.Responsiveness
			local want = (drag.goal.Position - pivot.Position) * r + V(0, space.Gravity * dt, 0)
			local now = root.AssemblyLinearVelocity
			local change = want - now
			local most = d.MaxForce / math.max(root.AssemblyMass, 1e-6) * dt
			if change.Magnitude > most then
				change = change.Unit * most
			end
			root.AssemblyLinearVelocity = now + change
			if d.MaxTorque > 0 then
				local axis, angle = host.axisAngle(drag.goal.Rotation * pivot.Rotation:Inverse())
				root.AssemblyAngularVelocity = axis * angle * r
			end
		end
	end
	local function respond(drag, frame, motion)
		local d, object = drag.detector, drag.object
		local style = d.ResponseStyle
		if style == RESPONSE.Custom then
			return
		end
		local goal = frame * motion
		local root = rootOf(object)
		if style == RESPONSE.Physical and root and not root.Anchored then
			drag.goal = goal
			chasing[drag] = true
			chaser = chaser or heartbeat:Connect(function(dt)
				chase(dt)
			end)
			return
		end
		object:PivotTo(goal)
	end
	local function move(drag, ray, view)
		local proposed = propose(drag, ray, view)
		if not proposed then
			return
		end
		local d = drag.detector
		local motion = constrain(drag, proposed)
		if d.DragFrame ~= motion then
			d.DragFrame = motion
		end
		respond(drag, reference(d), motion)
	end

	-- Starting and ending drags, on the side that runs them.
	local function allowed(d, player, part)
		local policy = d.PermissionPolicy
		if policy == Enum.DragDetectorPermissionPolicy.Nobody then
			return false
		elseif policy == Enum.DragDetectorPermissionPolicy.Scriptable then
			local fn = info(d).permission
			return fn ~= nil and fn(player, part) == true
		end
		return true
	end
	local function begin(drag, ray, view, hitFrame)
		local d = drag.detector
		local s = info(d)
		if s.drag or not d.Enabled or not allowed(d, drag.player, drag.part) then
			return false
		end
		local object = draggable(d)
		if not object then
			return false
		end
		local pivot = object:GetPivot()
		drag.object = object
		drag.frame = CFrame.new(pivot.Position)
		s.drag = drag
		drag.start = reference(d):ToObjectSpace(pivot)
		drag.grab = pivot:PointToObjectSpace(drag.hit)
		drag.moved = zero
		-- Geometric drags hold unanchored parts anchored until the drag ends.
		drag.anchored = {}
		if d.ResponseStyle == RESPONSE.Geometric then
			for _, p in partsOf(object) do
				if not p.Anchored then
					p.Anchored = true
					table.insert(drag.anchored, p)
				end
			end
		end
		if d.DragFrame ~= drag.start then
			d.DragFrame = drag.start
		end
		host.event(d, "DragStart"):fire(drag.player, ray, view, hitFrame, drag.part, nil, drag.mode)
		return true
	end
	-- A restarted drag grabs the same point of the object where DragFrame now puts
	-- it, in a new reference frame there when the detector has no ReferenceInstance.
	local function restart(drag)
		local d = drag.detector
		local pivot = reference(d) * d.DragFrame
		drag.hit = pivot * drag.grab
		drag.frame = CFrame.new(pivot.Position)
		drag.start = reference(d):ToObjectSpace(pivot)
		drag.moved = zero
	end
	method("DragDetector", "RestartDrag", function(d)
		local drag = state[d] and state[d].drag
		if drag then
			restart(drag)
		end
	end)
	local function finish(drag)
		local d = drag.detector
		local s = info(d)
		if s.drag ~= drag then
			return
		end
		s.drag = nil
		chasing[drag] = nil
		for _, p in drag.anchored do
			if p.Parent then
				p.Anchored = false
			end
		end
		host.event(d, "DragEnd"):fire(drag.player)
	end
	local function proceed(drag, ray, view, mode)
		local d = drag.detector
		if not (d.Enabled and d.Parent and draggable(d) == drag.object) then
			finish(drag)
			return
		end
		if mode ~= drag.mode then
			drag.mode = mode
			restart(drag)
		end
		host.event(d, "DragContinue"):fire(drag.player, ray, view, nil, mode)
		move(drag, ray, view)
	end

	-- The detectors of a part, its own first, then those of its ancestors.
	local function detectorsOf(part)
		local list, at = {}, part
		while at and not at:IsA("Workspace") do
			for _, child in at:GetChildren() do
				if child:IsA("ClickDetector") then
					table.insert(list, child)
					break
				end
			end
			at = at.Parent
		end
		return list
	end

	-- UI drag detectors, on clients. A left mouse button or touch over a GuiObject
	-- holding an enabled UIDragDetector, with no object above it in the estimated
	-- layout that sinks the input, drags that object. Motion is kept as a translation
	-- in pixels in the parent's space and a rotation in degrees, which DragUDim2 and
	-- DragRotation report in the response style's units.
	for _, name in { "DragStart", "DragContinue", "DragEnd" } do
		host.property("UIDragDetector", name, function(o)
			return host.event(o, name)
		end)
	end
	local UISTYLE, UIRESPONSE = Enum.UIDragDetectorDragStyle, Enum.UIDragDetectorResponseStyle
	local SPACE, RELATIVITY = Enum.UIDragDetectorDragSpace, Enum.UIDragDetectorDragRelativity
	local function guiParent(o)
		local parent = o and o.Parent
		return if parent and parent:IsA("GuiObject") then parent else nil
	end
	local function draggedGui(d)
		local parent = d.Parent
		return if parent and parent:IsA("GuiObject") then parent else nil
	end
	local function scaled(response)
		return response == UIRESPONSE.Scale or response == UIRESPONSE.CustomScale
	end
	local function moves(response)
		return response == UIRESPONSE.Offset or response == UIRESPONSE.Scale
	end
	method("UIDragDetector", "GetReferencePosition", function(d)
		local r = d.ReferenceUIInstance
		local object = draggedGui(d)
		local at = r or guiParent(object) or object
		return if at then at.Position else UDim2.new()
	end)
	method("UIDragDetector", "GetReferenceRotation", function(d)
		local r = d.ReferenceUIInstance
		local object = draggedGui(d)
		local at = r or guiParent(object) or object
		return if at then at.Rotation else 0
	end)
	method("UIDragDetector", "AddConstraintFunction", function(d, priority, fn)
		if type(priority) ~= "number" then
			error(`Unable to cast {shown(priority)} to int`, 2)
		elseif type(fn) ~= "function" then
			error(`Unable to cast {shown(fn)} to Function`, 2)
		end
		local s = info(d)
		s.added += 1
		local connection = signal():Connect(fn)
		table.insert(s.constraints, { priority = math.modf(priority), order = s.added, connection = connection, fn = fn })
		return connection
	end)
	method("UIDragDetector", "SetDragStyleFunction", function(d, fn)
		if fn ~= nil and type(fn) ~= "function" then
			error(`Unable to cast {shown(fn)} to Function`, 2)
		end
		info(d).style = fn
	end)
	-- Writing DragUDim2 or DragRotation while no drag lasts moves the object by the
	-- value written, in the response style's units, as in Studio; custom styles move
	-- nothing. DragAxis is kept as a unit vector and the selection speeds at least 0.
	derive("UIDragDetector", {
		DragUDim2 = {
			function(d)
				return raw(d, "DragUDim2")
			end,
			function(d, v)
				if typeof(v) ~= "UDim2" then
					error(`Unable to assign property DragUDim2. UDim2 expected, got {typeof(v)}`, 0)
				end
				local object = draggedGui(d)
				local response = d.ResponseStyle
				if object and not (state[d] and state[d].drag) and moves(response) then
					local add = if scaled(response)
						then UDim2.fromScale(v.X.Scale, v.Y.Scale)
						else UDim2.fromOffset(v.X.Offset, v.Y.Offset)
					object.Position += add
				end
				return nil
			end,
		},
		DragRotation = {
			function(d)
				return raw(d, "DragRotation")
			end,
			function(d, v)
				if type(v) ~= "number" then
					error(`Unable to assign property DragRotation. number expected, got {typeof(v)}`, 0)
				end
				local object = draggedGui(d)
				if object and not (state[d] and state[d].drag) and moves(d.ResponseStyle) then
					object.Rotation += v
				end
				return nil
			end,
		},
		DragAxis = {
			function(d)
				return raw(d, "DragAxis")
			end,
			function(d, v)
				if typeof(v) ~= "Vector2" then
					error(`Unable to assign property DragAxis. Vector2 expected, got {typeof(v)}`, 0)
				end
				if v.Magnitude > 1e-9 and math.abs(v.Magnitude - 1) > 1e-6 then
					d.DragAxis = v.Unit
					return true
				end
				return nil
			end,
		},
		SelectionModeRotateSpeed = number("SelectionModeRotateSpeed", 0, math.huge),
		SelectionModeDragSpeed = {
			function(d)
				return raw(d, "SelectionModeDragSpeed")
			end,
			function(d, v)
				if typeof(v) ~= "UDim2" then
					error(`Unable to assign property SelectionModeDragSpeed. UDim2 expected, got {typeof(v)}`, 0)
				end
				local m = math.max
				local clamped = UDim2.new(m(v.X.Scale, 0), m(v.X.Offset, 0), m(v.Y.Scale, 0), m(v.Y.Offset, 0))
				if clamped ~= v then
					d.SelectionModeDragSpeed = clamped
					return true
				end
				return nil
			end,
		},
	})

	local function rotate(v, degrees)
		local r = math.rad(degrees)
		local c, sn = math.cos(r), math.sin(r)
		return Vector2.new(v.X * c - v.Y * sn, v.X * sn + v.Y * c)
	end
	local function center(o)
		return o.AbsolutePosition + o.AbsoluteSize / 2
	end
	-- The size scale values are fractions of: the dragged object's parent GUI.
	local function basis(object)
		local parent = object.Parent
		local size = if parent and parent:IsA("GuiBase2d") then parent.AbsoluteSize else Vector2.zero
		return Vector2.new(if size.X ~= 0 then size.X else 1, if size.Y ~= 0 then size.Y else 1)
	end
	local function toUDim(drag, t)
		if scaled(drag.detector.ResponseStyle) then
			local b = basis(drag.object)
			return UDim2.fromScale(t.X / b.X, t.Y / b.Y)
		end
		return UDim2.fromOffset(t.X, t.Y)
	end
	local function fromUDim(drag, u)
		local b = basis(drag.object)
		return Vector2.new(u.X.Scale * b.X + u.X.Offset, u.Y.Scale * b.Y + u.Y.Offset)
	end
	-- A translation and rotation in a drag space, as an absolute target or a change
	-- since the drag started, and back.
	local function spaceRotation(drag, space)
		if space == SPACE.LayerCollector then
			return 0
		elseif space == SPACE.Reference and drag.detector.ReferenceUIInstance then
			return drag.detector.ReferenceUIInstance.AbsoluteRotation
		end
		return drag.parentRotation
	end
	local function toForm(drag, t, r, space, relativity)
		local screen = rotate(t, drag.parentRotation)
		local local_ = rotate(screen, -spaceRotation(drag, space))
		if relativity == RELATIVITY.Relative then
			return toUDim(drag, local_), r
		end
		if space == SPACE.Parent or (space == SPACE.Reference and not drag.detector.ReferenceUIInstance) then
			return drag.position + toUDim(drag, t), drag.rotation + r
		end
		local origin = if space == SPACE.Reference then center(drag.detector.ReferenceUIInstance) else Vector2.zero
		local at = rotate(drag.anchor + screen - origin, -spaceRotation(drag, space))
		return toUDim(drag, at), drag.absoluteRotation + r - spaceRotation(drag, space)
	end
	local function fromForm(drag, u, r, space, relativity)
		local v = fromUDim(drag, u)
		r = if type(r) == "number" then r else nil
		if relativity == RELATIVITY.Relative then
			local screen = rotate(v, spaceRotation(drag, space))
			return rotate(screen, -drag.parentRotation), r or 0
		end
		if space == SPACE.Parent or (space == SPACE.Reference and not drag.detector.ReferenceUIInstance) then
			return v - fromUDim(drag, drag.position), if r then r - drag.rotation else 0
		end
		local origin = if space == SPACE.Reference then center(drag.detector.ReferenceUIInstance) else Vector2.zero
		local screen = rotate(v, spaceRotation(drag, space)) + origin - drag.anchor
		return rotate(screen, -drag.parentRotation), if r then r + spaceRotation(drag, space) - drag.absoluteRotation else 0
	end
	-- Proposed motion for an input position: a translation in the parent's space and a
	-- rotation, or nil to stay put.
	local function uiPropose(drag, at)
		local d = drag.detector
		local style = d.DragStyle
		local delta = at - drag.start
		local reference = d.ReferenceUIInstance
		if style == UISTYLE.Scriptable then
			local fn = info(d).style
			if not fn then
				return nil
			end
			local u, r, relativity, space = fn(at)
			if typeof(u) ~= "UDim2" then
				return nil
			end
			return fromForm(drag, u, r, space or d.DragSpace, relativity or d.DragRelativity)
		elseif style == UISTYLE.Rotate then
			local c = center(reference or drag.object)
			local a, b = drag.start - c, at - c
			if a.Magnitude < 1e-9 or b.Magnitude < 1e-9 then
				return nil
			end
			return Vector2.zero, math.deg(math.atan2(a.X * b.Y - a.Y * b.X, a:Dot(b)))
		end
		local t = rotate(delta, -drag.parentRotation)
		if style == UISTYLE.TranslateLine then
			local spin = if reference then reference.AbsoluteRotation else drag.absoluteRotation
			local axis = rotate(rotate(d.DragAxis.Unit, spin), -drag.parentRotation)
			t = axis * t:Dot(axis)
		end
		return t, 0
	end
	-- Limits clamp each part of DragUDim2 whose maximum is above its minimum, and the
	-- rotation when MaxDragAngle is above MinDragAngle; constraint functions then run
	-- from the highest priority down; BoundingUI keeps the object, or the grabbed
	-- point, inside its absolute bounds.
	local function uiConstrain(drag, t, r)
		local d = drag.detector
		local u = toUDim(drag, t)
		local lo, hi = d.MinDragTranslation, d.MaxDragTranslation
		local function clamp(v, a, b)
			return if b > a then math.clamp(v, a, b) else v
		end
		u = UDim2.new(
			clamp(u.X.Scale, lo.X.Scale, hi.X.Scale),
			clamp(u.X.Offset, lo.X.Offset, hi.X.Offset),
			clamp(u.Y.Scale, lo.Y.Scale, hi.Y.Scale),
			clamp(u.Y.Offset, lo.Y.Offset, hi.Y.Offset)
		)
		t = fromUDim(drag, u)
		r = clamp(r, d.MinDragAngle, d.MaxDragAngle)
		local list = {}
		for _, c in info(d).constraints do
			if c.connection.Connected then
				table.insert(list, c)
			end
		end
		table.sort(list, function(a, b)
			return if a.priority ~= b.priority then a.priority > b.priority else a.order < b.order
		end)
		for _, c in list do
			local space, relativity = d.DragSpace, d.DragRelativity
			local fu, fr = toForm(drag, t, r, space, relativity)
			local ou, orot, rel, sp = c.fn(fu, fr)
			if typeof(ou) == "UDim2" then
				t, r = fromForm(drag, ou, orot, sp or space, rel or relativity)
			end
		end
		local bounds = d.BoundingUI
		if bounds then
			local screen = rotate(t, drag.parentRotation)
			local lo2, hi2 = bounds.AbsolutePosition, bounds.AbsolutePosition + bounds.AbsoluteSize
			local behavior = d.BoundingBehavior
			if behavior == Enum.UIDragDetectorBoundingBehavior.Automatic then
				behavior = if drag.inside then Enum.UIDragDetectorBoundingBehavior.EntireObject else Enum.UIDragDetectorBoundingBehavior.HitPoint
			end
			local a, b
			if behavior == Enum.UIDragDetectorBoundingBehavior.EntireObject then
				a, b = drag.topLeft, drag.topLeft + drag.size
			else
				a, b = drag.start, drag.start
			end
			local x = math.clamp(screen.X, lo2.X - a.X, math.max(lo2.X - a.X, hi2.X - b.X))
			local y = math.clamp(screen.Y, lo2.Y - a.Y, math.max(lo2.Y - a.Y, hi2.Y - b.Y))
			t = rotate(Vector2.new(x, y), -drag.parentRotation)
		end
		return t, r
	end
	local function uiMove(drag, at)
		local t, r = uiPropose(drag, at)
		if not t then
			return
		end
		t, r = uiConstrain(drag, t, r)
		local d, object = drag.detector, drag.object
		local u = toUDim(drag, t)
		if d.DragUDim2 ~= u then
			d.DragUDim2 = u
		end
		if d.DragRotation ~= r then
			d.DragRotation = r
		end
		if moves(d.ResponseStyle) then
			object.Position = drag.position + u
			object.Rotation = drag.rotation + r
		end
	end
	local function uiBegin(d, object, at)
		local s = info(d)
		local parent = guiParent(object)
		local drag = {
			ui = true,
			detector = d,
			object = object,
			start = at,
			position = object.Position,
			rotation = object.Rotation,
			parentRotation = if parent then parent.AbsoluteRotation else 0,
			absoluteRotation = object.AbsoluteRotation,
			topLeft = object.AbsolutePosition,
			size = object.AbsoluteSize,
			anchor = object.AbsolutePosition + object.AbsoluteSize * object.AnchorPoint,
		}
		local bounds = d.BoundingUI
		if bounds then
			local lo, hi = bounds.AbsolutePosition, bounds.AbsolutePosition + bounds.AbsoluteSize
			local a, b = drag.topLeft, drag.topLeft + drag.size
			drag.inside = a.X >= lo.X and a.Y >= lo.Y and b.X <= hi.X and b.Y <= hi.Y
		end
		s.drag = drag
		if d.DragUDim2 ~= UDim2.new() then
			d.DragUDim2 = UDim2.new()
		end
		if d.DragRotation ~= 0 then
			d.DragRotation = 0
		end
		host.event(d, "DragStart"):fire(at)
		return drag
	end
	local function uiFinish(drag, at)
		local d = drag.detector
		if info(d).drag == drag then
			info(d).drag = nil
			host.event(d, "DragEnd"):fire(at)
		end
	end
	-- The UIDragDetector the input at a point reaches, and its object.
	local function uiTarget(input, at)
		for _, obj in host.guiUnderMouse(input, at) do
			for _, child in obj:GetChildren() do
				if child.ClassName == "UIDragDetector" and child.Enabled then
					return child, obj
				end
			end
			local sink = obj.InputSink
			if obj.Active or sink == Enum.InputSink.All or sink == Enum.InputSink.Activate then
				return nil
			end
		end
		return nil
	end

	-- A client's pointer. drags[player] is the drag its mouse or finger holds.
	local drags = {}
	local function watch(p)
		local world = headless.clientGame(p)
		local input = world:GetService("UserInputService")
		local workspace = world:GetService("Workspace")
		local function cursor(io)
			local camera = workspace.CurrentCamera
			local at = io.Position
			local unit = camera:ScreenPointToRay(at.X, at.Y)
			return Ray.new(unit.Origin, unit.Direction * RANGE), camera.CFrame
		end
		local function modifier(d, touch)
			return not touch and input:IsKeyDown(d.KeyboardModeSwitchKeyCode)
		end
		-- Runs fn on the side a detector runs on.
		local function onSide(drag, fn)
			if drag.server then
				host.onServer(fn)
			else
				fn()
			end
		end
		host.onClient(p, function()
			input.InputBegan:Connect(function(io, processed)
				local touch = io.UserInputType == Enum.UserInputType.Touch
				if drags[p] or not (touch or io.UserInputType == Enum.UserInputType.MouseButton1) then
					return
				end
				local at = Vector2.new(io.Position.X, io.Position.Y)
				local uiDetector, object = uiTarget(input, at)
				if uiDetector then
					local drag = uiBegin(uiDetector, object, at)
					drag.input, drag.touch = io.UserInputType, touch
					drags[p] = drag
					return
				elseif processed then
					return
				end
				local ray, view = cursor(io)
				local result = workspace:Raycast(ray.Origin, ray.Direction)
				local detector = result and detectorsOf(result.Instance)[1]
				if not (detector and detector.ClassName == "DragDetector") then
					return
				end
				local me = world:GetService("Players").LocalPlayer
				local character = me and me.Character
				if not character or (character:GetPivot().Position - result.Position).Magnitude > detector.MaxActivationDistance then
					return
				end
				local direction = ray.Direction.Unit
				local upward = if math.abs(direction.Y) > 0.999 then Vector3.zAxis else Vector3.yAxis
				local hitFrame = CFrame.lookAt(result.Position, result.Position + direction, upward)
				local drag = {
					touch = touch,
					mode = modifier(detector, touch),
					hit = result.Position,
					input = io.UserInputType,
				}
				if detector.RunLocally then
					drag.detector, drag.player, drag.part = detector, me, result.Instance
				else
					local original = host.original(detector)
					if not original then
						return
					end
					drag.detector, drag.player, drag.part = original, p, host.original(result.Instance) or result.Instance
					drag.server = true
				end
				drags[p] = drag
				onSide(drag, function()
					if not begin(drag, ray, view, hitFrame) and drags[p] == drag then
						drags[p] = nil
					end
				end)
			end)
			input.InputChanged:Connect(function(io)
				local drag = drags[p]
				local kind = io.UserInputType
				if not drag or kind ~= (if drag.touch then Enum.UserInputType.Touch else Enum.UserInputType.MouseMovement) then
					return
				end
				if drag.ui then
					local at = Vector2.new(io.Position.X, io.Position.Y)
					local d = drag.detector
					if info(d).drag ~= drag then
						drags[p] = nil
					elseif not (d.Enabled and d.Parent == drag.object) then
						drags[p] = nil
						uiFinish(drag, at)
					else
						host.event(d, "DragContinue"):fire(at)
						uiMove(drag, at)
					end
					return
				end
				local ray, view = cursor(io)
				local mode = modifier(drag.detector, drag.touch)
				onSide(drag, function()
					if info(drag.detector).drag == drag then
						proceed(drag, ray, view, mode)
					else
						drags[p] = nil
					end
				end)
			end)
			input.InputEnded:Connect(function(io)
				local drag = drags[p]
				if not drag or io.UserInputType ~= drag.input then
					return
				end
				drags[p] = nil
				if drag.ui then
					uiFinish(drag, Vector2.new(io.Position.X, io.Position.Y))
					return
				end
				onSide(drag, function()
					finish(drag)
				end)
			end)
		end)
	end
	-- Click detectors, from a client's mouse and touch input, as Studio playtests showed
	-- on 2026-12-22. A part belongs to the nearest detector, its own or an ancestor's,
	-- within whose MaxActivationDistance the point hit is from the character's root: a
	-- ClickDetector or an enabled DragDetector, the first among siblings. A left or
	-- right button pressed and released on the same part fires MouseClick or
	-- RightMouseClick, and a tap on the world MouseClick. Input a GUI or bound action sinks clicks
	-- nothing. Each event fires on the client's copy with its LocalPlayer and on the
	-- server's detector with the server's Player.
	local CLICKS = {
		[Enum.UserInputType.MouseButton1] = "MouseClick",
		[Enum.UserInputType.MouseButton2] = "RightMouseClick",
	}
	local function watchClicks(p)
		local world = headless.clientGame(p)
		local input = world:GetService("UserInputService")
		local workspace = world:GetService("Workspace")
		local pressed, pointer = {}, nil
		-- The part under a screen point and the detector it belongs to. The pointer goes
		-- through the player's character and parts of Transparency above 0.95 that do
		-- not collide, unless they have detectors.
		local function target(at)
			local camera = workspace.CurrentCamera
			local unit = camera:ScreenPointToRay(at.X, at.Y)
			local me = world:GetService("Players").LocalPlayer
			local character = me and me.Character
			local root = character and (character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart)
			if not root then
				return nil
			end
			local params = env.RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			while true do
				local hit = workspace:Raycast(unit.Origin, unit.Direction * REACH, params)
				if not hit then
					return nil
				end
				local part = hit.Instance
				local list = detectorsOf(part)
				if list[1] then
					local d = (hit.Position - root.Position).Magnitude
					for _, detector in list do
						if d <= detector.MaxActivationDistance and (not detector:IsA("DragDetector") or detector.Enabled) then
							return part, detector
						end
					end
					return nil
				elseif part:IsA("Terrain") or (part.CanCollide or part.Transparency < 0.95) and not part:IsDescendantOf(character) then
					return nil
				end
				params:AddToFilter(part)
			end
		end
		local function fire(detector, name)
			local me = world:GetService("Players").LocalPlayer
			host.event(detector, name):fire(me)
			local original = host.original(detector)
			if original then
				host.onServer(function()
					host.event(original, name):fire(p)
				end)
			end
		end
		-- Hovering is checked every frame, also with a mouse that rests, where the last
		-- mouse input that no GUI or bound action took was. Leaving a part tells its detector and those of all its
		-- ancestors; entering tells the one detector the part belongs to, if it did not
		-- hear so since it was last left.
		local over, entered = nil, setmetatable({}, { __mode = "k" })
		local function hover()
			-- With a tool in the hand no detector hears anything, nor of having been left.
			local me = world:GetService("Players").LocalPlayer
			if me and me.Character and host.toolInHand(me.Character) then
				over = nil
				table.clear(pressed)
				return
			end
			-- What the server destroyed is no longer hovered, before the client hears of it.
			local original = over and host.original(over)
			if original and host.isDestroyed(original) then
				over = nil
				return
			end
			local part, detector
			if pointer then
				part, detector = target(pointer)
			end
			if over and part ~= over then
				-- A press ends where the mouse leaves the part.
				table.clear(pressed)
				if over.Parent then
					for _, d in detectorsOf(over) do
						entered[d] = nil
						fire(d, "MouseHoverLeave")
					end
				elseif not host.isDestroyed(over) then
					for _, child in over:GetChildren() do
						if child:IsA("ClickDetector") then
							entered[child] = nil
							fire(child, "MouseHoverLeave")
							break
						end
					end
				end
			end
			over = part
			if detector and not entered[detector] then
				entered[detector] = true
				fire(detector, "MouseHoverEnter")
			end
		end
		-- A finger that is gone hovers nowhere.
		local function away()
			pointer = nil
			if over then
				hover()
			end
		end
		local count, key = 0, {}
		local function follow()
			host.phases.late(key, if pointer and (count > 0 or over) then function()
				host.onClient(p, hover)
			end else nil, true)
		end
		host.onClient(p, function()
			local function added(obj)
				if obj:IsA("ClickDetector") then
					count += 1
					if count == 1 then
						follow()
					end
				end
			end
			for _, obj in workspace:GetDescendants() do
				added(obj)
			end
			workspace.DescendantAdded:Connect(function(obj, stays)
				if not stays then
					added(obj)
				end
			end)
			workspace.DescendantRemoving:Connect(function(obj, stays)
				if not stays and obj:IsA("ClickDetector") then
					count -= 1
				end
			end)
			input.InputBegan:Connect(function(io, processed)
				local kind = io.UserInputType
				if CLICKS[kind] then
					pressed[kind] = nil
					local at = Vector2.new(io.Position.X, io.Position.Y)
					if not processed then
						-- A button counts where the mouse was before it.
						pressed[kind] = if over and target(at) == over then over else nil
						pointer = at
						follow()
					end
				elseif kind == Enum.UserInputType.Touch and not processed then
					-- A finger hovers where it touched down until one lifts.
					pointer = Vector2.new(io.Position.X, io.Position.Y)
					if count > 0 or over then
						hover()
					end
					follow()
				end
			end)
			input.InputEnded:Connect(function(io, processed)
				local kind = io.UserInputType
				local name, down = CLICKS[kind], pressed[kind]
				pressed[kind] = nil
				if name and not processed then
					local at = Vector2.new(io.Position.X, io.Position.Y)
					if down then
						local part, detector = target(at)
						if part == down then
							fire(detector, name)
						end
					end
					pointer = at
					follow()
				elseif kind == Enum.UserInputType.Touch then
					away()
				end
			end)
			input.TouchTapInWorld:Connect(function(at, processed)
				if processed then
					return
				elseif host.useTool(world, true) then
					host.useTool(world, false)
				elseif count > 0 then
					at -= host.guiInset(input)
					local _, detector = target(at)
					if detector then
						pointer = at
						hover()
						fire(detector, "MouseClick")
						away()
					end
				end
			end)
			input.InputChanged:Connect(function(io, processed)
				if io.UserInputType == Enum.UserInputType.MouseMovement and not processed then
					pointer = Vector2.new(io.Position.X, io.Position.Y)
					if count > 0 or over then
						hover()
					end
					follow()
				end
			end)
		end)
	end

	local started = host.clientStarted
	function host.clientStarted(p, ...)
		if started then
			started(p, ...)
		end
		watch(p)
		watchClicks(p)
	end
end
