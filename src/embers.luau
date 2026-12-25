-- Fire, Smoke, Sparkles and Explosion as Studio shows them, for src/plumes.luau: how often
-- their particles start, how they move and what they look like. Measured on pictures Studio
-- took of lone particles. Their pictures are Studio's own, read where it is installed.
return function(host, env, heartbeat)
	local raw, headless = host.rawGet, env.headless
	local rng = env.Random.new(host.seed + 5853)
	local embers = {}
	local up = Vector3.yAxis
	local function call(o, name, ...)
		return raw(o, name)(o, ...)
	end
	-- From -1 to 1.
	local function any()
		return rng:NextNumber() * 2 - 1
	end
	local function within(r)
		local v
		repeat
			v = Vector3.new(any(), any(), any())
		until v.Magnitude <= 1
		return v * r
	end
	-- A value that goes straight from each place to the next.
	local function along(list, t)
		for i = 3, #list, 2 do
			if t <= list[i] then
				return list[i - 1] + (list[i + 1] - list[i - 1]) * math.max((t - list[i - 2]) / (list[i] - list[i - 2]), 0)
			end
		end
		return list[#list]
	end
	-- A flame's particles speed up the way Heat says, wherever its part's top points.
	local function flame(o, at)
		local size, heat = o.Size, o.Heat
		return {
			p = at * within(0.045 * size),
			v = at:VectorToWorldSpace(up * (0.095 * heat)) + within(0.12),
			pull = at:VectorToWorldSpace(up * (0.28 * heat + 0.01 * size * size)),
			size = size,
			spin = 75 * any(),
		}
	end
	local flaring = { 0, 0, 0.274, 1 }
	local LAYERS = {
		Fire = {
			{
				picture = "fire_main",
				rate = 60,
				life = 1.385,
				start = flame,
				half = function(p, t)
					return p.size * (0.316 - 0.228 * t)
				end,
				color = function(o)
					return o.Color
				end,
				bright = 4,
				adds = 0.6,
				shows = function(_, t)
					return along(flaring, t)
				end,
			},
			{
				picture = "fire_sparks_main",
				rate = 45,
				life = 2.2,
				start = flame,
				half = function(p, t)
					return p.size * (0.104 - 0.038 * t)
				end,
				color = function(o)
					return o.SecondaryColor
				end,
				bright = 40,
				adds = 0.6,
				shows = function(_, t)
					return along({ 0, 0, 0.274, 1, 1.6, 1, 2.1, 0 }, t)
				end,
			},
		},
		Smoke = {
			{
				picture = "smoke_main",
				rate = 6,
				life = 5,
				start = function(o, at)
					local rise = o.RiseVelocity
					-- It leaves up to 40 degrees off its way and turns as it goes.
					local a, b = math.rad(40) * rng:NextNumber(), 2 * math.pi * rng:NextNumber()
					local way = Vector3.new(math.sin(a) * math.cos(b), math.cos(a), math.sin(a) * math.sin(b))
					local axis = within(1)
					return {
						p = at * within(1.4),
						v = at:VectorToWorldSpace(way * rise),
						axis = if axis.Magnitude > 1e-3 then axis.Unit else up,
						bend = math.rad(15) * any(),
						size = o.Size,
						spin = 20 * any(),
					}
				end,
				half = function(p, t)
					return 0.92 * p.size + 1.9 * t
				end,
				color = function(o)
					return o.Color
				end,
				bright = 1,
				adds = 0,
				lit = true,
				shows = function(o, t)
					return o.Opacity * along({ 0, 0, 0.42, 0.84, 0.83, 1, 3.33, 1, 3.75, 0.77, 4.17, 0.5, 5, 0 }, t)
				end,
			},
		},
		Sparkles = {
			{
				picture = "sparkles_main",
				rate = 30,
				life = 1.4,
				start = function(_, at)
					local way = within(1)
					return {
						p = at.Position,
						v = (if way.Magnitude > 1e-3 then way.Unit else up) * 4.3,
						pull = up,
						size = 1,
						spin = 45 * any(),
					}
				end,
				half = function(_, t)
					return 0.385 + 0.505 * t
				end,
				color = function(o)
					return o.SparkleColor
				end,
				bright = 1,
				-- Its color is brighter at first.
				early = { 0, 1.65, 0.33, 1.65, 0.5, 1 },
				adds = 0.4,
				star = true,
				shows = function(_, t)
					return along({ 0, 0, 0.08, 1, 0.9, 1, 1.07, 0.77, 1.33, 0.12, 1.4, 0 }, t)
				end,
			},
		},
	}
	local kinds = { Explosion = true }
	for class in LAYERS do
		kinds[class] = true
	end
	embers.kinds = kinds

	local live, moving, tick = {}, {}, nil
	local function pose(o)
		local parent, at = raw(o, "Parent"), CFrame.identity
		while parent and raw(parent, "ClassName") == "Attachment" do
			at = raw(parent, "CFrame") * at
			parent = raw(parent, "Parent")
		end
		return if parent and call(parent, "IsA", "BasePart") then raw(parent, "CFrame") * at else at
	end
	local function read(o, state)
		state.scale = math.clamp(o.TimeScale, 0, 1)
		state.inWorld = call(o, "FindFirstAncestorOfClass", "Workspace") ~= nil
		state.on = state.inWorld and state.class ~= "Explosion" and o.Enabled
	end
	-- Moves what burns to now, with the settings it had.
	local function advance(o, state)
		local now = host.clock()
		local step = (now - state.at) * state.scale
		local c0, c1 = state.clock, state.clock + step
		state.at, state.clock = now, c1
		if host.isDestroyed(o) then
			live[o], moving[o] = nil, nil
			state.inWorld = false
			return
		end
		if state.class == "Explosion" then
			read(o, state)
			return
		end
		local at = if state.inWorld then pose(o) else nil
		for i, layer in LAYERS[state.class] do
			local list, kept = state.lists[i], {}
			for _, p in list do
				if c1 - p.born < layer.life then
					table.insert(kept, p)
				end
			end
			if state.on and step > 0 then
				local amount = state.carry[i] + layer.rate * step
				local n = math.floor(amount)
				for j = math.max(1, math.ceil(state.carry[i] + layer.rate * (c1 - layer.life - c0))), n do
					local born = c0 + (j - state.carry[i]) / layer.rate
					local there = if state.pose and state.pose ~= at then state.pose:Lerp(at, (born - c0) / step) else at
					local p = layer.start(o, there)
					p.born, p.turn = born, 360 * rng:NextNumber()
					table.insert(kept, p)
				end
				state.carry[i] = amount - n
			end
			state.lists[i] = kept
		end
		state.pose = at
		read(o, state)
		if not state.inWorld then
			state.lists, state.pose = { {}, {} }, nil
		end
		moving[o] = if state.on then state else nil
	end
	-- One that was there when its DataModel started has burned since then.
	function embers.see(o, new)
		if live[o] or not kinds[raw(o, "ClassName")] or not host.contextOf or host.contextOf(o) == nil then
			return
		end
		local dm = call(o, "FindFirstAncestorOfClass", "DataModel")
		local state = {
			class = raw(o, "ClassName"),
			clock = 0,
			at = if new then host.clock() else (host.connectedAt and dm and host.connectedAt[dm]) or 0,
			lists = { {}, {} },
			carry = { 0, 0 },
		}
		live[o] = state
		read(o, state)
		if state.on then
			moving[o], state.pose = state, pose(o)
			tick = tick
				or heartbeat:Connect(function()
					for o, state in moving do
						if host.isDestroyed(o) then
							live[o], moving[o] = nil, nil
						elseif state.pose and pose(o) ~= state.pose then
							advance(o, state)
						end
					end
				end)
		end
	end
	local WATCHED = { Enabled = true, TimeScale = true, Parent = true }
	host.watchChanges(function(o, key)
		local state = live[o]
		if state and WATCHED[key] then
			advance(o, state)
		end
		if key ~= "Parent" or not host.contextOf or host.contextOf(o) == nil then
			return
		end
		embers.see(o, true)
		if call(o, "FindFirstChildWhichIsA", "Instance") then
			for class in kinds do
				if call(o, "FindFirstChildWhichIsA", class, true) then
					for _, d in call(o, "GetDescendants") do
						if live[d] and not host.isDestroyed(d) then
							advance(d, live[d])
						end
						embers.see(d, true)
					end
					return
				end
			end
		end
	end, WATCHED, function(class, key)
		return kinds[class] or key == "Parent" and "inside"
	end)

	local function reach(p, t)
		if p.axis then
			-- Its way turns around an axis.
			local v, k, w = p.v, p.axis, p.bend
			if math.abs(w) < 1e-4 then
				return p.p + v * t
			end
			local straight = k * k:Dot(v)
			return p.p
				+ straight * t
				+ (v - straight) * (math.sin(w * t) / w)
				+ k:Cross(v) * ((1 - math.cos(w * t)) / w)
		end
		return p.p + p.v * t + p.pull * (t * t / 2)
	end
	local pictures = {}
	local function picture(name)
		if pictures[name] == nil then
			pictures[name] = host.studioPicture(`textures/particles/{name}.dds`, 1) or false
		end
		return pictures[name]
	end
	local function look(layer, image)
		return {
			color = { 255, 255, 255 },
			part = { 1, 1, 1 },
			clear = 0.001,
			double = true,
			influence = if layer.lit then 1 else 0,
			-- What is seen is the root of the light.
			glow = layer.bright * layer.bright / 0.97,
			adds = layer.adds,
			star = layer.star,
			wraps = false,
			far = layer.far,
			papers = image and { { picture = image, faces = 1, tint = { 1, 1, 1 }, clear = 0, skin = true } },
		}
	end

	-- An explosion lights up all around, then its middle burns out and lights up again until
	-- it ends. The colors of its middle by its age, from the middle out, as Studio drew them:
	-- 99 is as bright as white paint in full light.
	local OUT = { 0, 1, 2, 3, 3.5, 4, 4.5, 5, 6, 7, 8 }
	local HIDES = { 1, 1, 1, 1, 1, 1, 1, 1, 0.9, 0.5, 0 }
	local MIDDLE = {
		{ .035, "171 171 152 171 171 148 171 168 115 168 117 66 152 85 56 133 83 70 142 129 124 170 169 169 171 171 171 171 171 171 164 171 171" },
		{ .117, "171 171 140 171 171 134 171 164 105 171 135 79 167 117 71 159 109 79 161 133 115 169 163 159 171 171 171 171 171 171 166 171 171" },
		{ .135, "171 167 110 171 168 118 171 161 96 171 148 86 171 134 79 169 119 78 158 125 101 157 153 143 166 171 170 152 170 166 113 155 134" },
		{ .167, "136 113 60 139 119 63 152 114 61 167 120 65 169 113 63 160 105 64 156 116 83 162 140 117 155 165 157 138 168 159 87 139 115" },
		{ .201, "105 66 35 109 78 42 120 79 41 136 80 43 148 85 46 156 99 56 163 121 78 165 142 107 141 138 112 88 129 103 61 112 80" },
		{ .233, "92 59 30 97 69 37 107 72 38 129 75 40 140 75 41 156 87 52 164 116 77 165 138 106 130 138 118 97 138 116 68 118 89" },
		{ .3, "71 45 24 74 46 24 82 50 26 97 53 28 107 54 30 119 65 39 134 88 58 151 120 86 155 140 110 111 125 97 72 114 83" },
		{ .366, "56 34 18 58 36 19 68 39 20 81 40 21 90 44 24 102 56 33 117 79 51 131 102 71 150 132 102 133 126 94 79 109 81" },
		{ .451, "42 23 12 44 26 14 51 29 15 63 28 14 67 30 16 74 38 25 89 59 43 105 80 62 124 108 78 112 108 78 81 98 70" },
		{ .617, "37 22 11 40 25 14 45 28 14 52 23 12 49 22 13 48 28 21 54 45 40 64 67 62 76 99 85 73 104 85 61 95 71" },
		{ .8, "50 39 22 55 45 25 64 46 23 77 32 17 67 30 20 61 43 38 71 74 71 86 104 102 99 131 120 84 123 107 62 104 81" },
		{ .999, "77 62 34 78 72 39 82 58 29 85 34 19 70 31 21 62 43 37 70 74 72 86 108 106 96 132 120 80 122 104 61 105 81" },
		{ 1.1, "97 87 47 110 99 54 118 86 44 115 50 27 94 42 30 78 59 52 87 99 96 107 133 129 112 145 137 81 126 107 59 104 79" },
		{ 1.199, "171 167 121 171 171 133 171 166 110 171 125 70 158 94 65 133 111 98 141 155 152 160 170 170 157 171 169 111 157 142 68 123 92" },
		{ 1.5, "171 171 121 171 171 134 171 162 97 166 105 60 145 83 60 129 103 90 138 151 148 163 171 170 163 171 171 130 166 156 78 133 106" },
		{ 2.001, "171 171 155 171 171 143 171 166 109 170 115 66 156 95 67 135 115 101 140 157 152 160 171 169 149 170 166 102 150 131 64 117 86" },
	}
	for _, q in MIDDLE do
		local list = {}
		for v in string.gmatch(q[2], "%d+") do
			table.insert(list, tonumber(v) / 99)
		end
		q[2] = list
	end
	local LASTS = 2.05
	local GLOW = { 0, 0.88, 0.1, 0.83, 0.2, 0.68, 0.3, 0.467, 0.4, 0.263, 0.5, 0.118, 0.6, 0.039, 0.7, 0.012, 0.8, 0 }
	local WAVE = { 0, 0, 0.2, 0.01, 0.3, 0.13, 0.4, 0.25, 0.5, 0.23, 0.6, 0.07, 0.7, 0.02, 0.8, 0 }
	-- A round piece that faces the camera, by its radii and what `of` says each has.
	local function round(camera, at, radii, of, n, out)
		out = out or {}
		local x, y = camera.XVector, camera.YVector
		local function corner(r, a, c)
			local p = at + x * (r * math.cos(a)) + y * (r * math.sin(a))
			for _, v in { p.X, p.Y, p.Z, c[1], c[2], c[3], c[4], 0, 0 } do
				table.insert(out, v)
			end
		end
		for i = 2, #radii do
			local r0, r1 = radii[i - 1], radii[i]
			local c0, c1 = of(i - 1), of(i)
			for j = 1, n do
				local a, b = 2 * math.pi * (j - 1) / n, 2 * math.pi * j / n
				corner(r0, a, c0)
				corner(r1, a, c1)
				corner(r1, b, c1)
				corner(r0, b, c0)
			end
		end
		return out
	end
	local function explosion(scene, camera, o, state)
		local t = state.clock
		if t >= LASTS or not o.Visible then
			return
		end
		local at = o.Position
		local far = (at - camera.Position).Magnitude
		if not state.sparks then
			state.sparks, state.puffs = {}, {}
			for i = 1, 45 do
				local way = within(1)
				state.sparks[i] = (if way.Magnitude > 1e-3 then way.Unit else up) * (30 + 30 * rng:NextNumber())
			end
			for i = 1, 9 do
				state.puffs[i] = {
					p = within(5) + up * 2,
					v = Vector3.new(4 * any(), 8 + 5 * rng:NextNumber(), 4 * any()),
					born = 0.35 + 0.35 * rng:NextNumber(),
					turn = 360 * rng:NextNumber(),
				}
			end
		end
		local function layer(corners, nearer, adds, own)
			scene:flame(corners, look({ bright = 1, adds = adds, far = far - nearer }), own)
		end
		local function ring(shape, half, bright)
			local radii = {}
			for i = 0, 16 do
				radii[i + 1] = half * i / 20
			end
			layer(
				round(camera, at, radii, function(i)
					return { 0.75, 0.92, 1, bright * along(shape, (i - 1) / 20) }
				end, 48),
				0,
				1
			)
		end
		ring(GLOW, along({ 0, 20.5, 0.3, 20.5, 0.5, 19 }, t), 4)
		local wave = along({ 0, 2, 0.13, 1.2, 0.167, 0.9, 0.2, 0.7, 0.233, 0.35, 0.3, 0.1, 0.4, 0 }, t)
		if wave > 0 and t > 0.03 then
			ring(WAVE, 177 * (t - 0.025), wave)
		end
		local before, after = MIDDLE[1], MIDDLE[#MIDDLE]
		for _, q in MIDDLE do
			if q[1] <= t then
				before = q
			end
		end
		for i = #MIDDLE, 1, -1 do
			if MIDDLE[i][1] > t then
				after = MIDDLE[i]
			end
		end
		local k = if after[1] > before[1] then math.clamp((t - before[1]) / (after[1] - before[1]), 0, 1) else 0
		layer(
			round(camera, at, OUT, function(i)
				local a, b = before[2], after[2]
				local function mix(j)
					local n = i * 3 - 3 + j
					return a[n] + (b[n] - a[n]) * k
				end
				return { mix(1), mix(2), mix(3), HIDES[i] }
			end, 32),
			1e-3,
			0
		)
		if t > 0.05 and t < 0.75 then
			local out, half = {}, along({ 0.05, 0.45, 0.2, 0.4, 0.75, 0.06 }, t)
			for _, v in state.sparks do
				round(camera, at + v * t, { 0, half }, function(i)
					return { 0.9, 0.75, 0.3, if i == 1 then 0.8 else 0.2 }
				end, 8, out)
			end
			layer(out, 2e-3, 0.3)
		end
		local image = picture("explosion01_smoke_main")
		if image and t > 0.35 then
			local out = {}
			for _, p in state.puffs do
				local age = t - p.born
				if age > 0 and age < 0.9 then
					embers.quad(out, camera, at + p.p + p.v * age, 4 + 3 * age, math.rad(p.turn), Color3.new(1, 1, 1), 1, along({ 0, 0, 0.2, 0.6, 0.4, 0.6, 0.9, 0 }, age))
				end
			end
			if #out > 0 then
				scene:flame(out, look({ bright = 1, adds = 0, far = far - 3e-3 }, image))
			end
		end
	end

	function embers.quad(out, camera, spot, half, turn, color, bright, shows)
		local right, top = camera.XVector, camera.YVector
		local c, s = math.cos(turn) * half, math.sin(turn) * half
		local across, down = right * c + top * s, right * s - top * c
		for _, q in { { -across - down, 0, 0 }, { across - down, 1, 0 }, { across + down, 1, 1 }, { down - across, 0, 1 } } do
			local corner = spot + q[1]
			for _, v in { corner.X, corner.Y, corner.Z, color.R * bright, color.G * bright, color.B * bright, shows, q[2], q[3] } do
				table.insert(out, v)
			end
		end
	end
	-- Draws one as a camera sees it. All of a kind are drawn one after another by the middle
	-- of the box around them, as an emitter's are, each particle before the nearer ones.
	function embers.draw(scene, o, camera)
		embers.see(o)
		local state = live[o]
		if not state then
			return
		end
		advance(o, state)
		if not state.inWorld then
			return
		elseif state.class == "Explosion" then
			explosion(scene, camera, o, state)
			return
		end
		local eye, back = camera.Position, camera.ZVector
		local hidden = o.LocalTransparencyModifier
		local seen = 1 - math.clamp(hidden or 0, 0, 1)
		for i, layer in LAYERS[state.class] do
			local image = picture(layer.picture)
			if not image then
				continue
			end
			local color, all = layer.color(o), {}
			local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
			for n, p in state.lists[i] do
				local t = state.clock - p.born
				local spot, half = reach(p, t), layer.half(p, t)
				local shows, depth = layer.shows(o, t) * seen, (eye - spot):Dot(back)
				if half > 0 and shows > 0 and depth > 0 then
					table.insert(all, { depth = depth, n = n, spot = spot, half = half, shows = shows, turn = math.rad(p.turn + p.spin * t), bright = if layer.early then along(layer.early, t) else 1 })
					low, high = low:Min(spot), high:Max(spot)
				end
			end
			table.sort(all, function(a, b)
				return if a.depth ~= b.depth then a.depth > b.depth else a.n < b.n
			end)
			if #all > 0 then
				local out, own = {}, {}
				local far = (eye - (low + high) / 2).Magnitude - 1e-3 * i
				for _, q in all do
					embers.quad(out, camera, q.spot, q.half, q.turn, color, q.bright, q.shows)
					for _, v in { far, q.half * 2, 0, 0, 0 } do
						table.insert(own, v)
					end
				end
				scene:flame(out, look(layer, image), own)
			end
		end
	end
	-- How many particles one has alive.
	function headless.embers(o)
		assert(typeof(o) == "Instance" and LAYERS[o.ClassName], "Expected a Fire, a Smoke or Sparkles")
		embers.see(o)
		local state = live[o]
		if not state then
			return 0
		end
		advance(o, state)
		return #state.lists[1] + #state.lists[2]
	end
	return embers
end
