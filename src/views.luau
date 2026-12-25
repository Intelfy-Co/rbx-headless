-- Collects what a client's camera sees for src/scene.rs to draw.
return function(host, env)
	local views = {}
	local function parts(cf)
		return { cf:GetComponents() }
	end
	local function rgb(c)
		return { c.R * 255, c.G * 255, c.B * 255 }
	end
	local function parts3(v)
		return { v.X, v.Y, v.Z }
	end
	local SHAPES = { WedgePart = "Wedge", CornerWedgePart = "CornerWedge" }

	-- The sun's color through the day, and the moon's outside 5 to 19, by hour.
	local SUN = {
		{ 0, 0.2, 0.2, 0.2 },
		{ 5, 0.1, 0.1, 0.1 },
		{ 6, 0, 0, 0 },
		{ 6.125, 0.6, 0.6, 0 },
		{ 6.5, 0.75, 0.75, 0.75 },
		{ 17.5, 0.75, 0.75, 0.75 },
		{ 17.75, 0.1, 0.1, 0.075 },
		{ 18, 0.1, 0.05, 0.05 },
		{ 18.5, 0.1, 0.1, 0.1 },
		{ 24, 0.2, 0.2, 0.2 },
	}
	-- What the sky's colors are multiplied with, at the horizon and below, and overhead.
	local LOW = {
		{ 0, 0, 0, 0 },
		{ 3, 0, 0, 0 },
		{ 4, 0.207, 0.209, 0.276 },
		{ 5.5, 0.4, 0.3, 0.3 },
		{ 6, 0.3, 0.2, 0.3 },
		{ 6.5, 1, 1, 1 },
		{ 17.5, 1, 1, 1 },
		{ 18, 0.4, 0.3, 0.2 },
		{ 18 + 1 / 3, 0.3, 0.2, 0.3 },
		{ 20, 0.3, 0.2, 0.3 },
		{ 21, 0, 0, 0 },
		{ 24, 0, 0, 0 },
	}
	local HIGH = {
		{ 0, 0, 0, 0 },
		{ 4, 0, 0, 0 },
		{ 5, 0.07, 0.07, 0.1 },
		{ 5.5, 0.2, 0.15, 0.01 },
		{ 6, 0.2, 0.15, 0.01 },
		{ 6.5, 1, 1, 1 },
		{ 17.5, 1, 1, 1 },
		{ 18, 0.4, 0.2, 0.05 },
		{ 18 + 1 / 3, 0, 0, 0 },
		{ 24, 0, 0, 0 },
	}
	-- How bright the stars are and what part of them shows, from what hour on.
	local STARS = {
		{ 0, 1, 1 },
		{ 5.25, 0.37, 1 },
		{ 6.25, 0.37, 0.66 },
		{ 7.25, 0, 0 },
		{ 16.75, 0.37, 0.66 },
		{ 17.75, 0.37, 1 },
		{ 18.75, 1, 1 },
	}
	-- How bright the moon is.
	local PALE = {
		{ 0, 1 },
		{ 5, 1 },
		{ 5.5, 0.96 },
		{ 6, 0.96 },
		{ 6.2, 0.52 },
		{ 6.5, 0.1 },
		{ 17.5, 0.1 },
		{ 18, 0.91 },
		{ 18 + 1 / 3, 1 },
		{ 24, 1 },
	}
	local MOON = "rbxasset://sky/moon.jpg"
	-- The sky glows a little outside the day, by EnvironmentDiffuseScale: what its colors
	-- are multiplied with for that, at the horizon and below, and overhead.
	local GLOW_LOW = {
		{ 0, 0.1, 0.1, 0.1 },
		{ 2, 0.156, 0.165, 0.165 },
		{ 3.5, 0.179, 0.186, 0.208 },
		{ 4.5, 0.119, 0.111, 0.115 },
		{ 5, 0.133, 0.106, 0.107 },
		{ 5.5, 0.122, 0.103, 0.134 },
		{ 6, 0.096, 0.079, 0.134 },
		{ 6.2, 0.095, 0.095, 0.108 },
		{ 6.5, 0, 0, 0 },
		{ 17.5, 0, 0, 0 },
		{ 17.8, 0.105, 0.102, 0.098 },
		{ 18, 0.103, 0.095, 0.095 },
		{ 18.2, 0.107, 0.097, 0.117 },
		{ 18.5, 0.141, 0.105, 0.137 },
		{ 20, 0.148, 0.116, 0.147 },
		{ 22, 0.165, 0.175, 0.175 },
		{ 24, 0.1, 0.1, 0.1 },
	}
	local GLOW_HIGH = {
		{ 0, 0.195, 0.195, 0.198 },
		{ 2, 0.15, 0.15, 0.15 },
		{ 3.5, 0.115, 0.113, 0.114 },
		{ 4.5, 0.134, 0.137, 0.149 },
		{ 5, 0.155, 0.16, 0.179 },
		{ 5.5, 0.228, 0.202, 0.119 },
		{ 6, 0.23, 0.201, 0.119 },
		{ 6.2, 0.255, 0.249, 0.23 },
		{ 6.5, 0, 0, 0 },
		{ 17.5, 0, 0, 0 },
		{ 17.8, 0.287, 0.257, 0.237 },
		{ 18, 0.302, 0.225, 0.145 },
		{ 18.2, 0.213, 0.165, 0.126 },
		{ 18.5, 0.106, 0.11, 0.115 },
		{ 20, 0.137, 0.134, 0.142 },
		{ 22, 0.16, 0.16, 0.16 },
		{ 24, 0.195, 0.195, 0.198 },
	}
	-- The least light there is from the sun or the moon, as a color, by the same scale.
	local LEAST = 0.35
	-- A list of triangles as src/scene.rs takes them, centered and one across unless
	-- it's drawn at the size it was made.
	local function packed(list, own, stay)
		local lo, hi = Vector3.one * math.huge, Vector3.one * -math.huge
		if own then
			lo, hi = -Vector3.one / 2, Vector3.one / 2
		else
			for _, t in list do
				for _, p in t.p do
					lo, hi = lo:Min(p), hi:Max(p)
				end
			end
		end
		local size = (hi - lo):Max(Vector3.one * 1e-6)
		-- A mesh made while running keeps its middle, wherever its corners are.
		local middle = if stay then Vector3.zero else (lo + hi) / 2
		local data = buffer.create(#list * 96)
		for i, t in list do
			local flat = (t.p[2] - t.p[1]):Cross(t.p[3] - t.p[1])
			for k = 1, 3 do
				local p, n = (t.p[k] - middle) / size, (t.n and t.n[k] or flat) * size
				local at = (i - 1) * 96 + (k - 1) * 12
				buffer.writef32(data, at, p.X)
				buffer.writef32(data, at + 4, p.Y)
				buffer.writef32(data, at + 8, p.Z)
				buffer.writef32(data, at + 36, n.X)
				buffer.writef32(data, at + 40, n.Y)
				buffer.writef32(data, at + 44, n.Z)
				local uv = t.uv and t.uv[k] or Vector2.zero
				at = (i - 1) * 96 + 72 + (k - 1) * 8
				buffer.writef32(data, at, uv.X)
				buffer.writef32(data, at + 4, uv.Y)
			end
		end
		return data
	end
	-- A mesh that comes with Studio, or false when it isn't installed.
	local studio = {}
	local function studioMesh(name)
		if studio[name] == nil then
			studio[name] = host.studioMesh(name) or false
		end
		return studio[name]
	end
	-- Whether a mesh bulges out all over, and so casts no shade on itself.
	local bulges = {}
	local function bulging(data)
		if bulges[data] == nil then
			bulges[data] = host.bulges(data)
		end
		return bulges[data]
	end
	-- What a mesh ID or Content names, or nil when the simulator hasn't got it.
	-- What was found is kept for the rest of a picture.
	local found = {}
	local function contents(content, own)
		local uri = if typeof(content) == "Content" then content.Uri else content
		if type(uri) ~= "string" then
			uri = nil
		end
		local key = uri and `{own}:{uri}`
		if key and found[key] ~= nil then
			return found[key] or nil
		end
		local name = uri and string.match(uri, "^rbxasset://(.+)$")
		local data = name and studioMesh(name)
		if data and own then
			return data
		elseif data then
			local list = {}
			for at = 0, buffer.len(data) - 96, 96 do
				local t = { p = {}, n = {}, uv = {} }
				for k = 0, 2 do
					local function read(from)
						return buffer.readf32(data, at + from)
					end
					t.p[k + 1] = Vector3.new(read(k * 12), read(k * 12 + 4), read(k * 12 + 8))
					t.n[k + 1] = Vector3.new(read(k * 12 + 36), read(k * 12 + 40), read(k * 12 + 44))
					t.uv[k + 1] = Vector2.new(read(k * 8 + 72), read(k * 8 + 76))
				end
				table.insert(list, t)
			end
			data = packed(list, false)
			found[key] = data
			return data
		end
		local list = host.contentSurface(content)
		data = if list and #list > 0 then packed(list, own, uri == nil) else nil
		if key then
			found[key] = data or false
		end
		return data
	end
	-- The bodies of characters with six parts have rounded edges, once they have a
	-- Humanoid. What wears nothing has them only when it's of plain plastic.
	local LIMBS = {
		Torso = { "torso", Vector3.new(2, 2, 1) },
		["Left Arm"] = { "leftarm", Vector3.new(1, 2, 1) },
		["Right Arm"] = { "rightarm", Vector3.new(1, 2, 1) },
		["Left Leg"] = { "leftleg", Vector3.new(1, 2, 1) },
		["Right Leg"] = { "rightleg", Vector3.new(1, 2, 1) },
	}
	-- A truss along X: cells two studs long, each a frame of bars a quarter of a stud
	-- thick, with a bar across some of its sides. Read off Studio's pictures.
	local trusses = {}
	local TURNED = {
		CFrame.identity,
		CFrame.fromMatrix(Vector3.zero, Vector3.yAxis, Vector3.zAxis, Vector3.xAxis),
		CFrame.fromMatrix(Vector3.zero, Vector3.zAxis, Vector3.xAxis, Vector3.yAxis),
	}
	-- What the bumps on one that is long that way go by.
	local ALONG = {
		CFrame.fromMatrix(Vector3.zero, -Vector3.yAxis, Vector3.xAxis, Vector3.zAxis),
		CFrame.identity,
		CFrame.fromMatrix(Vector3.zero, Vector3.xAxis, Vector3.zAxis, -Vector3.yAxis),
	}
	local function truss(long, axis, style)
		local key = `{long}:{axis}:{style}`
		if trusses[key] then
			return trusses[key]
		end
		local list = {}
		local function bar(at, x, y, z)
			local size = Vector3.new(x, y, z) / 2
			for side = 0, 5 do
				local a = side // 2
				local sign = side % 2 * 2 - 1
				local function corner(u, v)
					local p = { 0, 0, 0 }
					p[a + 1], p[(a + 1) % 3 + 1], p[(a + 2) % 3 + 1] = sign, u, v * sign
					return at * (Vector3.new(p[1], p[2], p[3]) * size)
				end
				local p, q, r, s = corner(-1, -1), corner(1, -1), corner(1, 1), corner(-1, 1)
				table.insert(list, { p = { p, q, r } })
				table.insert(list, { p = { p, r, s } })
			end
		end
		local cells = math.max(math.floor(long / 2 + 0.01), 1)
		local cell = if long < 2 then long else 2
		local whole = cell * cells
		for turn = 0, 3 do
			local frame = CFrame.Angles(turn * math.pi / 2, 0, 0)
			bar(frame * CFrame.new(0, 0.875, 0.875), whole, 0.25, 0.25)
			for i = 0, cells do
				local thick = if i == 0 or i == cells then 0.25 else 0.5
				local x = math.clamp(i * cell - whole / 2, 0.125 - whole / 2, whole / 2 - 0.125)
				bar(frame * CFrame.new(x, 0.875, 0), thick, 0.25, 1.5)
			end
			for i = 0, cells - 1 do
				-- Which way a bar rises on the side facing Z, or none.
				local rise = 0
				if cells == 1 or style == "NoSupports" then
					break
				elseif style == "AlternatingSupports" then
					rise = if i % 2 == 0 then 1 else -1
				elseif turn % 2 == (if axis == 3 then 1 else 0) then
					rise = if (i < cells // 2) == (axis == 1) then 1 else -1
					if turn == 2 or turn == 3 then
						rise = -rise
					end
				end
				if rise ~= 0 then
					local wide = cell - 0.5
					local at = CFrame.new((i + 0.5) * cell - whole / 2, 0, 0.875) * CFrame.Angles(0, 0, rise * math.atan2(1.5, wide))
					bar(frame * at, math.sqrt(wide * wide + 1.5 * 1.5), 0.25, 0.125)
				end
			end
		end
		-- Any length left over is at the far end.
		for _, t in list do
			for k = 1, 3 do
				t.p[k] += Vector3.new((whole - long) / 2, 0, 0)
			end
		end
		trusses[key] = packed(list, true)
		return trusses[key]
	end
	local LOOKS = host.looks
	-- Where Highlights and adornments may be apart from the Workspace.
	local ELSEWHERE = { "Players", "CoreGui", "Lighting", "ReplicatedStorage", "ReplicatedFirst" }
	-- Whether the place shows the materials of 2022. Its file says so under another name.
	local function renewed()
		local ok, on = pcall(host.rawGet, env.game:GetService("MaterialService"), "Use2022MaterialsXml")
		return ok and on == true
	end
	-- What shows of a color with a material on it.
	local function under(color, high, low)
		return {
			(low[1] + (high[1] - low[1]) * color.R) * 255,
			(low[2] + (high[2] - low[2]) * color.G) * 255,
			(low[3] + (high[3] - low[3]) * color.B) * 255,
		}
	end
	-- What the clear places of a ColorMap do.
	local COATS = { Overlay = 0, Transparency = 1, TintMask = 2 }
	local surfaces = {}
	local clothes = host.clothes(host)
	local function build(scene, o, look, seen, kept)
		local at, size = o.CFrame, o.Size
		local function shape(kind, big, cf)
			scene:shape(kind, parts3(big), parts(cf), look)
		end
		local function round(big, cf)
			local across = math.min(big.Y, big.Z)
			shape("Cylinder", Vector3.new(big.X, across, across), cf)
		end
		local upright = CFrame.Angles(0, 0, math.pi / 2)
		-- What it's made of doesn't show under a texture or clothes, nor on heads and
		-- meshes, which still mirror.
		local function plain(mirror)
			local smooth = LOOKS.parts.SmoothPlastic
			look.color = rgb(o.Color)
			look.rough, look.bumps, look.metal, look.shine = smooth[3], 0, 0, 1
			look.bright, look.mirror, look.grain, look.tiles = false, mirror or 0, nil, nil
		end
		-- A texture goes by a mesh's own places on it, in place of its color and of any
		-- pictures on its sides.
		local function wear(content)
			local skin = host.pictureOf(content, seen, {}, 1, true)
			local covers = look.papers
			look.papers = if skin
				then { { picture = skin, faces = 63, tint = { 1, 1, 1 }, clear = 0, skin = true } }
				else nil
			if skin then
				plain()
				look.rough = 0.26
			end
			return skin, covers
		end
		-- A SurfaceAppearance takes the place of what a mesh is made of and its texture.
		local function coat()
			-- The last one counts.
			local s
			for _, child in o:GetChildren() do
				s = if child:IsA("SurfaceAppearance") then child else s
			end
			if not s then
				return
			end
			local function picture(key)
				return host.pictureOf((s :: any)[key .. "MapContent"], seen, {}, 1, true) or nil
			end
			local out = {
				color = picture("Color"),
				bumps = picture("Normal"),
				rough = picture("Roughness"),
				metal = picture("Metalness"),
				glow = host.pictureOf(s.EmissiveMaskContent, seen, {}, 1, true) or nil,
				mode = COATS[s.AlphaMode.Name] or 0,
				tint = { s.Color.R, s.Color.G, s.Color.B },
			}
			local much = s.EmissiveStrength
			out.glows = { s.EmissiveTint.R * much, s.EmissiveTint.G * much, s.EmissiveTint.B * much }
			plain()
			local skin = look.papers and look.papers[1]
			if out.color then
				skin = nil
			elseif skin and skin.skin then
				-- Without a ColorMap a texture stays, in the part's color and without holes.
				out.color, out.mode, out.tint = skin.picture, 3, { o.Color.R, o.Color.G, o.Color.B }
			elseif out.mode ~= 0 then
				-- A missing ColorMap is a white one, and in Overlay a clear one.
				look.color = rgb(s.Color)
			end
			-- What a roughness of half looks like.
			look.rough, look.bumps = 0.5, 0
			look.coat, look.papers = out, nil
		end
		-- Pictures on the sides of a mesh are as on a box around it.
		local function boxed(covers, data, big)
			if covers then
				local over = table.clone(look)
				over.papers, over.clear, over.shadow, over.boxed, over.coat = covers, 1, false, true, nil
				scene:mesh(data, parts3(big), parts(at), over)
			end
		end
		-- The clothes of a character go over the colors of its parts, and under pictures.
		local function dress(rounded)
			local worn = clothes(o, seen, kept, rounded)
			if worn then
				for _, paper in look.papers or {} do
					if not paper.skin then
						table.insert(worn, paper)
					end
				end
				look.papers = worn
				plain()
			end
			return worn
		end
		local mesh = o:FindFirstChildWhichIsA("DataModelMesh")
		if mesh then
			at *= CFrame.new(mesh.Offset)
			local big = size * mesh.Scale
			local kind = if mesh:IsA("SpecialMesh") then mesh.MeshType.Name elseif mesh:IsA("CylinderMesh") then "Upright" else "Brick"
			if not mesh:IsA("SpecialMesh") then
				look.tiles = nil
			end
			if kind == "Brick" or kind == "Torso" then
				shape("Block", big, at)
			elseif kind == "Upright" then
				round(Vector3.new(big.Y, big.X, big.Z), at * upright)
			elseif kind == "Cylinder" then
				round(big, at)
			elseif kind == "Sphere" then
				shape("Ball", big, at)
			elseif kind == "Wedge" or kind == "CornerWedge" then
				shape(kind, big, at)
			elseif kind == "Head" then
				local across = math.min(big.X, big.Z)
				local data = studioMesh("avatar/heads/head.mesh")
				plain(math.clamp(o.Reflectance, 0, 1))
				if data then
					look.whole = bulging(data)
					scene:mesh(data, { across / 1.25, big.Y / 1.25, across / 1.25 }, parts(at), look)
				else
					round(Vector3.new(big.Y, across, across), at * upright)
				end
			elseif kind == "FileMesh" then
				local data = contents(mesh.MeshId, true)
				if data then
					look.whole = bulging(data)
					local skin, covers = wear(mesh.TextureContent)
					if not skin then
						plain(math.clamp(o.Reflectance, 0, 1))
						look.papers = covers
					end
					scene:mesh(data, parts3(mesh.Scale), parts(at), look)
				end
			end
			return
		end
		local solid = host.solidOf(o)
		if solid then
			surfaces[solid] = surfaces[solid] or host.solidSurface(solid)
			local own = host.solidInfo(solid)
			look.whole = false
			local colors = o:IsA("PartOperation") and not o.UsePartColor
			for _, group in surfaces[solid] do
				local painted = look
				if colors and group.paint ~= 0 then
					local c = group.paint % 0x1000000
					painted = table.clone(look)
					painted.color = { c // 65536, c // 256 % 256, c % 256 }
				end
				scene:mesh(group.corners, parts3(size / own), parts(at), painted, true)
			end
			return
		end
		if o:IsA("MeshPart") then
			local data = contents(o.MeshContent)
			if data then
				look.whole = bulging(data)
				look.double = look.force or o.DoubleSided
				-- Studio shows no shadow of a mesh that was made while running.
				if o.MeshContent.SourceType == Enum.ContentSourceType.Object then
					look.shadow, look.dims = false, false
				end
				local _, covers = wear(o.TextureContent)
				dress(true)
				coat()
				if look.clear < 1 then
					scene:mesh(data, parts3(size), parts(at), look)
				end
				boxed(covers, data, size)
				return
			end
		end
		if o:IsA("TrussPart") then
			local long = math.max(size.X, size.Y, size.Z)
			local axis = if size.X == long then 1 elseif size.Y == long then 2 else 3
			look.whole = false
			look.papers = nil
			local grain = look.grain
			if grain then
				-- They go along it, upside down.
				look.grain = { grain[1], grain[2], -1 }
				look.own = parts(at * ALONG[axis])
			end
			scene:mesh(truss(long, axis, o.Style.Name), { 1, 1, 1 }, parts(at * TURNED[axis]), look)
			return
		end
		local limb = LIMBS[o.Name]
		if limb and o.ClassName == "Part" and o.Parent and o.Parent:FindFirstChildOfClass("Humanoid") then
			local data = studioMesh(`avatar/meshes/{limb[1]}.mesh`)
			local covers = look.papers
			look.papers = nil
			local made = o.Material.Name
			if data and (dress(true) or (string.find(made, "Plastic") and o.Reflectance <= 0)) then
				look.whole = bulging(data)
				scene:mesh(data, parts3(size / limb[2]), parts(at), look)
				boxed(covers, data, size / limb[2])
				return
			end
			look.papers = covers
		end
		dress(false)
		local kind = SHAPES[o.ClassName] or (o:IsA("Part") and o.Shape.Name) or "Block"
		if kind == "Ball" then
			shape(kind, Vector3.one * math.min(size.X, size.Y, size.Z), at)
		elseif kind == "Cylinder" then
			round(size, at)
		else
			local covers = look.papers
			if kind == "Wedge" and covers then
				-- A picture on top of a wedge has light of its own.
				local top, rest = {}, {}
				for _, paper in covers do
					table.insert(if paper.faces == 2 then top else rest, paper)
				end
				look.papers = if rest[1] then rest else nil
				if look.clear < 1 or rest[1] then
					shape(kind, size, at)
				end
				if top[1] then
					look = table.clone(look)
					look.papers, look.clear, look.shadow = top, 1, false
					shape("Slope", size, at)
				end
				return
			end
			shape(kind, size, at)
		end
	end

	local function hourly(list, hour)
		local i = 2
		while i < #list and list[i][1] < hour do
			i += 1
		end
		local a, b = list[i - 1], list[i]
		local t = math.clamp((hour - a[1]) / (b[1] - a[1]), 0, 1)
		local out = {}
		for k = 1, #a - 1 do
			out[k] = a[k + 1] + (b[k + 1] - a[k + 1]) * t
		end
		return out
	end

	-- How much of the sky a haze covers, by Haze, at the heights in src/scene.rs. Below
	-- the horizon the least of it covers all.
	local HAZE = {
		{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
		{ 1e-6, 1, 0.294, 0.203, 0.137, 0.112, 0.082, 0.067, 0.053, 0.038, 0.029, 0.026, 0.021, 0.018, 0.016, 0.015 },
		{ 0.1, 1, 0.355, 0.241, 0.16, 0.124, 0.091, 0.074, 0.061, 0.042, 0.033, 0.027, 0.021, 0.018, 0.016, 0.015 },
		{ 0.25, 1, 0.457, 0.312, 0.203, 0.155, 0.11, 0.088, 0.068, 0.049, 0.035, 0.027, 0.021, 0.018, 0.016, 0.015 },
		{ 0.5, 1, 0.661, 0.458, 0.29, 0.217, 0.147, 0.112, 0.085, 0.057, 0.039, 0.029, 0.022, 0.018, 0.017, 0.015 },
		{ 1, 1, 0.964, 0.8, 0.541, 0.397, 0.252, 0.182, 0.128, 0.079, 0.049, 0.035, 0.023, 0.021, 0.017, 0.015 },
		{ 1.5, 1, 1, 1, 0.82, 0.641, 0.41, 0.287, 0.189, 0.106, 0.06, 0.039, 0.024, 0.021, 0.017, 0.015 },
		{ 1.75, 1, 1, 1, 0.921, 0.764, 0.51, 0.353, 0.231, 0.124, 0.066, 0.041, 0.025, 0.021, 0.017, 0.015 },
		{ 2, 1, 1, 1, 1, 0.872, 0.613, 0.434, 0.276, 0.144, 0.073, 0.044, 0.027, 0.021, 0.017, 0.015 },
		{ 2.05, 1, 1, 1, 1, 1, 1, 0.879, 0.696, 0.43, 0.239, 0.151, 0.093, 0.073, 0.062, 0.057 },
		{ 2.1, 1, 1, 1, 1, 1, 1, 1, 0.883, 0.628, 0.38, 0.245, 0.152, 0.125, 0.105, 0.095 },
		{ 2.2, 1, 1, 1, 1, 1, 1, 1, 1, 0.857, 0.598, 0.41, 0.266, 0.215, 0.184, 0.165 },
		{ 2.35, 1, 1, 1, 1, 1, 1, 1, 1, 0.963, 0.798, 0.597, 0.405, 0.332, 0.286, 0.256 },
		{ 2.5, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.896, 0.723, 0.518, 0.432, 0.376, 0.338 },
		{ 2.75, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.954, 0.852, 0.661, 0.563, 0.496, 0.451 },
		{ 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.972, 0.906, 0.741, 0.65, 0.582, 0.527 },
		{ 3.25, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.914, 0.758, 0.656, 0.582, 0.527 },
		{ 3.5, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.918, 0.767, 0.665, 0.583, 0.527 },
		{ 6, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.949, 0.837, 0.718, 0.607, 0.527 },
	}
	-- How much of the sky itself is gone then. Up to 2 it's as much as there is haze.
	local HIDDEN = {
		{ 2, 1, 1, 1, 1, 0.872, 0.613, 0.434, 0.276, 0.144, 0.073, 0.044, 0.027, 0.021, 0.017, 0.015 },
		{ 2.05, 1, 1, 1, 1, 1, 0.972, 0.881, 0.695, 0.432, 0.246, 0.16, 0.102, 0.086, 0.075, 0.069 },
		{ 2.1, 1, 1, 1, 1, 1, 1, 0.98, 0.882, 0.633, 0.391, 0.26, 0.171, 0.141, 0.127, 0.103 },
		{ 2.2, 1, 1, 1, 1, 1, 1, 1, 0.987, 0.858, 0.613, 0.432, 0.293, 0.246, 0.218, 0.198 },
		{ 2.35, 1, 1, 1, 1, 1, 1, 1, 1, 0.974, 0.818, 0.63, 0.449, 0.378, 0.34, 0.302 },
		{ 2.5, 1, 1, 1, 1, 1, 1, 1, 1, 0.997, 0.923, 0.766, 0.575, 0.493, 0.442, 0.404 },
		{ 2.75, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.986, 0.902, 0.73, 0.641, 0.582, 0.536 },
		{ 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.961, 0.828, 0.743, 0.683, 0.635 },
		{ 3.5, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.976, 0.847, 0.755, 0.688, 0.635 },
		{ 6, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.929, 0.814, 0.716, 0.638 },
		{ 10, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.99, 0.898, 0.763, 0.632 },
	}
	-- The color of the sun's rays by the hour, the same before noon as after.
	local RAYS = {
		{ 0, 0, 0, 0 },
		{ 6, 0, 0, 0 },
		{ 6.1, 0.258, 0.098, 0 },
		{ 6.25, 0.651, 0.249, 0 },
		{ 6.4, 1, 0.383, 0 },
		{ 6.75, 1, 0.383, 0 },
		{ 7, 0.979, 0.394, 0.002 },
		{ 7.5, 0.618, 0.608, 0.745 },
		{ 8, 0.568, 0.643, 1 },
		{ 9, 0.568, 0.643, 1 },
	}
	-- And how much of the sun's glare there is in it, from a Haze of 2.5 on. Up to 2 it's
	-- the square of what covers the sky.
	local GLARE = {
		{ 2.5, 1, 1, 1, 1, 1, 1, 1, 1, 0.95, 0.855, 0.603, 0.325, 0.241, 0.19, 0.158 },
		{ 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.996, 0.927, 0.68, 0.55, 0.474, 0.413 },
		{ 3.5, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.953, 0.716, 0.571, 0.47, 0.408 },
		{ 6, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0.999, 0.857, 0.663, 0.528, 0.44 },
	}
	local function glaring(haze, much)
		if haze >= 2.5 then
			return hourly(GLARE, haze)
		end
		local out, power = {}, 2 - 0.6 * math.max(haze - 2, 0)
		for i, c in much do
			out[i] = c ^ power
		end
		return out
	end
	-- What a lamp in the world shines with, for src/scene.rs.
	local FACES = {
		[Enum.NormalId.Right] = { Vector3.xAxis, Vector3.zAxis, Vector3.yAxis },
		[Enum.NormalId.Top] = { Vector3.yAxis, Vector3.xAxis, Vector3.zAxis },
		[Enum.NormalId.Back] = { Vector3.zAxis, Vector3.xAxis, Vector3.yAxis },
		[Enum.NormalId.Left] = { -Vector3.xAxis, Vector3.zAxis, Vector3.yAxis },
		[Enum.NormalId.Bottom] = { -Vector3.yAxis, Vector3.xAxis, Vector3.zAxis },
		[Enum.NormalId.Front] = { -Vector3.zAxis, Vector3.xAxis, Vector3.yAxis },
	}
	local function lamp(scene, o, looks)
		local holder = o.Parent
		local cf, size, part
		if holder and holder:IsA("Attachment") then
			cf, size, part = holder.WorldCFrame, Vector3.zero, holder.Parent
		elseif holder and holder:IsA("BasePart") then
			cf, size, part = holder.CFrame, holder.Size, holder
		else
			return
		end
		local c = o.Color
		local out = {
			at = parts3(cf.Position),
			range = o.Range,
			color = { c.R ^ 2 * o.Brightness, c.G ^ 2 * o.Brightness, c.B ^ 2 * o.Brightness },
			shadows = o.Shadows,
			own = looks[part],
		}
		if not o:IsA("PointLight") then
			local face = FACES[o.Face]
			out.way = parts3(cf:VectorToWorldSpace(face[1]))
			out.angle = o.Angle
			if o:IsA("SurfaceLight") and size ~= Vector3.zero then
				out.at = parts3(cf * (face[1] * size / 2))
				out.right = parts3(cf:VectorToWorldSpace(face[2] * size / 2))
				out.up = parts3(cf:VectorToWorldSpace(face[3] * size / 2))
			end
		end
		scene:lamp(out)
	end

	-- The effects under a Lighting and a camera, for src/lens.rs: color corrections add
	-- up.
	local function effects(set, lighting, camera)
		local grade, tint = { 0, 0, 0 }, Color3.new(1, 1, 1)
		local graded = false
		set.blur = 0
		for _, place in { lighting, camera } do
			for _, o in place:GetChildren() do
				if not o:IsA("PostEffect") or not o.Enabled then
					continue
				end
				if o:IsA("ColorCorrectionEffect") then
					graded = true
					grade[1] += o.Brightness
					grade[2] += o.Contrast
					grade[3] += o.Saturation
					local c = o.TintColor
					tint = Color3.new(tint.R * c.R, tint.G * c.G, tint.B * c.B)
				elseif o:IsA("BlurEffect") then
					set.blur = math.max(set.blur, o.Size)
				elseif o:IsA("SunRaysEffect") then
					local r = set.rays or { 0, 0 }
					set.rays = { r[1] + o.Intensity, math.max(r[2], o.Spread) }
					local hour = lighting.ClockTime
					set.raysColor = hourly(RAYS, math.min(hour, 24 - hour))
				elseif o:IsA("DepthOfFieldEffect") then
					local f = set.focus or { 0, 0, 0, 0 }
					set.focus = {
						math.min(f[1] + o.FarIntensity, 1),
						math.max(f[2], o.FocusDistance),
						math.max(f[3], o.InFocusRadius),
						math.min(f[4] + o.NearIntensity, 1),
					}
				elseif o:IsA("BloomEffect") then
					local b = set.bloom or { 0, 0, math.huge }
					set.bloom = { b[1] + o.Intensity, math.max(b[2], o.Size), math.min(b[3], o.Threshold) }
				end
			end
		end
		if graded then
			set.grade, set.gradeTint = grade, { tint.R, tint.G, tint.B }
		end
	end

	-- How a color of terrain changes for a material's color: its hue turns as far, and it is
	-- up to twice as strong and as bright.
	local function dyed(c, from, to)
		local h0, s0, v0 = from:ToHSV()
		local h1, s1, v1 = to:ToHSV()
		local turn, much = (h1 - h0) * 2 * math.pi, if s0 > 0 then math.min(2, s1 / s0) else 0
		local bright = if v0 > 0 then math.min(2, v1 / v0) else 0
		local y = 0.25 * c[1] + 0.5 * c[2] + 0.25 * c[3]
		local o, g = 0.5 * (c[1] - c[3]), 0.5 * c[2] - 0.25 * (c[1] + c[3])
		o, g = (o * math.cos(turn) - g * math.sin(turn)) * much, (o * math.sin(turn) + g * math.cos(turn)) * much
		local out = { y + o - g, y + g, y - o - g }
		for k, v in out do
			out[k] = math.max(0, v * bright) ^ 2
		end
		return out
	end
	-- How far the waves of a Terrain's water have moved: WaterWaveSpeed studs a second, by
	-- the speeds it has had.
	local drifts = {}
	local function drift(voxels, speed)
		local now = host.clock()
		local d = drifts[voxels]
		if not d then
			-- Until something changes it, it has had the one it has now.
			d = { at = now, speed = speed, far = now * speed }
			drifts[voxels] = d
		end
		d.far += (now - d.at) * d.speed
		d.at, d.speed = now, speed
		return d.far
	end
	-- How far the wind has moved a Workspace's Clouds, the same way: three times GlobalWind.
	local blown = host.byObject()
	local function blow(world)
		local now, wind = host.clock(), world.GlobalWind * 3
		local d = blown[world]
		if not d then
			d = { at = now, wind = wind, far = wind * now }
			host.keep(blown, world, d)
		end
		d.far += d.wind * (now - d.at)
		d.at, d.wind = now, wind
		return d.far
	end
	host.watchChanges(function(o, key)
		if key == "WaterWaveSpeed" and o.Parent then
			drift(host.voxelsOf(o.Parent), o.WaterWaveSpeed)
		elseif key == "GlobalWind" then
			blow(o)
		end
	end, { WaterWaveSpeed = true, GlobalWind = true })
	-- The Clouds that show, for src/clouds.rs.
	local function clouded(world)
		local terrain = world:FindFirstChildOfClass("Terrain")
		local clouds = terrain and terrain:FindFirstChildOfClass("Clouds")
		if not clouds or not clouds.Enabled then
			return nil
		end
		local far = blow(world)
		return {
			cover = math.clamp(clouds.Cover, 0, 1),
			density = math.clamp(clouds.Density, 0, 1),
			color = { clouds.Color.R, clouds.Color.G, clouds.Color.B },
			moved = { far.X, far.Z },
		}
	end
	local function swell(terrain)
		return drift(host.voxelsOf(terrain.Parent), terrain.WaterWaveSpeed)
	end
	local function ground(scene, terrain)
		local T = host.voxelsOf(terrain.Parent)
		local surfaces, some, wet = T.pictures()
		if not some then
			return
		end
		local first, new = Instance.new("Terrain"), renewed()
		local SOILS = if new then LOOKS.terrain2022 else LOOKS.terrain
		local soils, grown = {}, {}
		for i = 0, 63 do
			local slot = if i > 1 then host.slotOf(terrain, i) else nil
			local name = if slot then slot.base.Name else nil
			local soil = SOILS[name]
			if name == "Grass" then
				table.insert(grown, i)
			end
			if slot == false or slot and slot.variant ~= "" and host.variantOf(terrain, slot.base, slot.variant) then
				-- A variant shows its color, here without the textures it may have, and a slot
				-- that was reset shows magenta.
				local color = if slot then slot.color else Color3.fromRGB(255, 0, 254)
				local c = { (color.R * 0.863) ^ 2, (color.G * 0.852) ^ 2, (color.B * 0.834) ^ 2 }
				for _ = 1, 3 do
					table.move(c, 1, 3, #soils + 1, soils)
				end
				for _, v in { 0, 0, 0, 0.82, 0 } do
					table.insert(soils, v)
				end
			elseif soil and new then
				for face = 1, 3 do
					for _, v in under(slot.color, soil[face][1], soil[face][2]) do
						table.insert(soils, (v / 255) ^ 2)
					end
				end
				for _, v in { 0, 0, 0, soil[4], soil[5] or 0 } do
					table.insert(soils, v)
				end
			elseif soil then
				local from, to = first:GetMaterialColor(slot.base), slot.color
				-- Three quarters of what lava shows under the light it was measured in is its own.
				local lava = name == "CrackedLava"
				for i = 1, 3 do
					for _, v in dyed(soil[i], from, to) do
						table.insert(soils, if lava then v / 4 else v)
					end
				end
				for _, v in dyed(soil[2], from, to) do
					table.insert(soils, if lava then v * 0.19 else 0)
				end
				table.insert(soils, soil[4])
				table.insert(soils, soil[5] or 0)
			else
				for _ = 1, 14 do
					table.insert(soils, 0)
				end
			end
		end
		local wind = terrain.Parent.GlobalWind
		local grass = if host.rawGet(terrain, "Decoration") and grown[1]
			then {
				length = host.rawGet(terrain, "GrassLength") or 0.1,
				wind = { wind.X, wind.Z },
				clock = host.clock(),
				on = grown,
			}
			else nil
		local look = { color = { 0, 0, 0 }, part = { 1, 1, 1 }, shadow = terrain.CastShadow, dims = terrain.CastShadow }
		scene:terrain(soils, surfaces, look, grass)
		if wet then
			local c, moved = terrain.WaterColor, swell(terrain)
			scene:water(surfaces, {
				color = { c.R * 255, c.G * 255, c.B * 255 },
				part = { 1, 1, 1 },
				clear = 0.5,
				double = true,
				through = terrain.WaterTransparency,
				mirrors = terrain.WaterReflectance,
			}, host.ripples(moved // 1 % 25), terrain.WaterWaveSize, moved)
		end
	end

	-- The sun and the moon as a Sky shows them, or as they are without one.
	local function bodies(lighting, sky)
		local out = {}
		if sky and not sky.CelestialBodiesShown then
			return out
		end
		local seen = {}
		local function add(at, size, content, own)
			local uri = if content then content.Uri else own
			local picture = host.pictureOf(content or Content.fromUri(own), seen, {}, 1, true)
			-- One that can't be loaded is not shown, but without Studio its own look much the
			-- same.
			if picture or uri == own then
				table.insert(out, { at = parts3(at), size = size, picture = picture, bright = if own == MOON then hourly(PALE, lighting.ClockTime)[1] else 0.8 * math.clamp(1 + 10 * at.Y, 0, 1), moon = own == MOON })
			end
		end
		-- The sun fades as it goes down.
		add(lighting:GetSunDirection(), if sky then sky.SunAngularSize else 21, sky and sky.SunTextureContent, "rbxasset://sky/sun.jpg")
		add(lighting:GetMoonDirection(), if sky then sky.MoonAngularSize else 11, sky and sky.MoonTextureContent, MOON)
		return out
	end
	-- The sky as a Sky paints it, or Studio's own where one of its pictures can't be loaded.
	local painted = {}
	local SIDES = { "SkyboxFrontContent", "SkyboxBackContent", "SkyboxLeftContent", "SkyboxRightContent", "SkyboxUpContent", "SkyboxDownContent" }
	local function heavens(sky)
		if not sky then
			return host.studioSky(false)
		end
		local uris, own = {}, true
		for i, key in SIDES do
			uris[i] = sky[key].Uri or ""
			own = own and string.match(uris[i], "^rbxasset://textures/sky/sky512_%w%w%.tex$") ~= nil
		end
		local out
		if not own then
			local seen, list, parts = {}, {}, {}
			for i, key in SIDES do
				local picture = if uris[i] ~= "" then host.pictureOf(sky[key], seen, {}, 1, true) else nil
				if not picture then
					break
				end
				list[i], parts[i] = picture, picture:key()
			end
			if #parts == 6 then
				local key = table.concat(parts, " ")
				out = painted[key] or host.paintedSky(list)
				-- One at a time is enough, and most places have just one.
				painted = { [key] = out }
			end
		end
		out = out or host.studioSky(false)
		local turn = sky.SkyboxOrientation
		if turn ~= Vector3.zero then
			out = host.turnedSky(out, parts(CFrame.fromEulerAngles(math.rad(turn.X), math.rad(turn.Y), math.rad(turn.Z), Enum.RotationOrder.ZXY)))
		end
		return out
	end

	local function scaled(list, by)
		for k, v in list do
			list[k] = v * by
		end
		return list
	end

	-- What makes light of the settings of a Lighting.
	local function lit(lighting)
		local inside, outside = lighting.Ambient, lighting.OutdoorAmbient
		local hour = lighting.ClockTime
		local sky = lighting:FindFirstChildOfClass("Sky")
		local stars = STARS[1]
		for _, step in STARS do
			stars = if hour >= step[1] then step else stars
		end
		local sun = lighting:GetSunDirection()
		if hour < 5 or hour > 19 then
			sun = lighting:GetMoonDirection()
		end
		local color = hourly(SUN, hour)
		for k = 1, 3 do
			color[k] = 0.907 * math.max(color[k], LEAST * lighting.EnvironmentDiffuseScale) ^ 2
		end
		-- A shift of gray changes nothing; any other keeps the mean of the three.
		local shift = lighting.ColorShift_Top
		local more = { math.exp(1.625 * shift.R ^ 2), math.exp(1.625 * shift.G ^ 2), math.exp(1.625 * shift.B ^ 2) }
		for k = 1, 3 do
			color[k] *= more[k] * 3 / (more[1] + more[2] + more[3])
		end
		-- An Atmosphere needs a Sky, and takes the place of fog.
		local air = sky and lighting:FindFirstChildOfClass("Atmosphere")
		return {
			ambient = {
				math.max(inside.R, outside.R) * 255,
				math.max(inside.G, outside.G) * 255,
				math.max(inside.B, outside.B) * 255,
			},
			-- Only this much is left where the sky can't reach.
			indoor = lighting.GlobalShadows and rgb(inside) or nil,
			sun = { sun.X, sun.Y, sun.Z },
			brightness = lighting.Brightness,
			color = color,
			shadows = lighting.GlobalShadows,
			soft = math.sqrt(0.0123 + 0.292 * math.clamp(lighting.ShadowSoftness, 0, 1)),
			exposure = 2 ^ lighting.ExposureCompensation,
			diffuse = lighting.EnvironmentDiffuseScale,
			specular = lighting.EnvironmentSpecularScale,
			low = hourly(LOW, hour),
			high = hourly(HIGH, hour),
			glowLow = scaled(hourly(GLOW_LOW, hour), lighting.EnvironmentDiffuseScale),
			glowHigh = scaled(hourly(GLOW_HIGH, hour), lighting.EnvironmentDiffuseScale),
			bodies = bodies(lighting, sky),
			sunAt = parts3(lighting:GetSunDirection()),
			-- Without a Sky they are as a new one's.
			stars = if not sky then 3000 elseif sky.CelestialBodiesShown then sky.StarCount else 0,
			night = stars[2],
			share = stars[3],
			clock = host.clock(),
			airy = lighting.LightingStyle == Enum.LightingStyle.Soft,
			fog = not air and { lighting.FogStart, lighting.FogEnd } or nil,
			fogColor = rgb(lighting.FogColor),
			air = air and {
				density = air.Density,
				offset = air.Offset,
				color = { air.Color.R, air.Color.G, air.Color.B },
				-- Without any haze there is nothing for the sun to shine on.
				glare = if air.Haze > 0 then air.Glare else 0,
				decay = { air.Decay.R, air.Decay.G, air.Decay.B },
				much = hourly(HAZE, air.Haze),
				hides = hourly(if air.Haze > 2 then HIDDEN else HAZE, air.Haze),
				shine = glaring(air.Haze, hourly(HAZE, air.Haze)),
			} or nil,
		}
	end

	-- Adds the parts among some objects to a scene. It gives the lights among them, and
	-- the looks each part has there.
	-- The Highlights that show, wherever they are, by the part or Model they are on. The
	-- last one wins.
	local function marked(game, scene, list)
		local out
		local function add(all)
			for _, o in all do
				if o.ClassName ~= "Highlight" or not o.Enabled then
					continue
				end
				local on = o.Adornee or o.Parent
				if on and (on:IsA("BasePart") or on:IsA("Model")) and not on:IsA("Terrain") then
					out = out or {}
					out[on] = scene:mark({
						fill = parts3(Vector3.new(o.FillColor.R, o.FillColor.G, o.FillColor.B)),
						fillPart = 1 - o.FillTransparency,
						edge = parts3(Vector3.new(o.OutlineColor.R, o.OutlineColor.G, o.OutlineColor.B)),
						edgePart = 1 - o.OutlineTransparency,
						over = o.DepthMode == Enum.HighlightDepthMode.AlwaysOnTop,
					})
				end
			end
		end
		add(list)
		for _, name in ELSEWHERE do
			local from = game:FindService(name)
			if from then
				add(from:GetDescendants())
			end
		end
		return out
	end
	-- Where on the bumps of plastic a part's faces start: one of 25 places for each part, kept
	-- for as long as it's there. Studio draws lots.
	local starts, begun = host.byObject(), 0
	local function start(o)
		local at = starts[o]
		if not at then
			begun += 1
			at = { begun * 2 % 5 / 5, begun * 7 // 5 % 5 / 5, 1 }
			host.keep(starts, o, at)
		end
		return at
	end
	-- What a part's sides are covered with, or nil when they are all smooth.
	local COVERS = { Studs = 1, Weld = 2, Glue = 2, Inlet = 3, Universal = 4 }
	-- The axles of hinges and motors stick out of the middle of a side, half a stud either way.
	local AXLES = { Hinge = 1, Motor = 2, SteppingMotor = 2 }
	local SIDES = {
		Right = Vector3.xAxis,
		Top = Vector3.yAxis,
		Back = Vector3.zAxis,
		Left = -Vector3.xAxis,
		Bottom = -Vector3.yAxis,
		Front = -Vector3.zAxis,
	}
	local function axles(scene, o, mark)
		for side, way in SIDES do
			local kind = AXLES[(o :: any)[side .. "Surface"].Name]
			if kind then
				local at = o.CFrame * CFrame.new(o.Size / 2 * way)
				local across = if way.X ~= 0 then Vector3.yAxis else Vector3.xAxis
				local turned = parts(at * CFrame.fromMatrix(Vector3.zero, way, across))
				local look = { part = { 1, 1, 1 }, axle = true, loose = true, mark = mark }
				look.color = { 255, 255, 0 }
				scene:shape("Cylinder", { 1, 0.4, 0.4 }, turned, look)
				if kind == 2 then
					look.color = { 128, 128, 128 }
					scene:shape("Cylinder", { 0.2, 0.8, 0.8 }, turned, look)
				end
			end
		end
	end
	local function tiles(o)
		local out, any = {}, false
		for i, side in { "Right", "Top", "Back", "Left", "Bottom", "Front" } do
			out[i] = COVERS[(o :: any)[side .. "Surface"].Name] or 0
			any = any or out[i] > 0
		end
		return if any then out else nil
	end
	local function put(scene, list, marks)
		local PARTS = if renewed() then LOOKS.parts2022 else LOOKS.parts
		table.clear(found)
		local seen, kept, lamps, looks = {}, {}, {}, {}
		-- The Decals and Textures of a part, the last on top.
		local function papers(o)
			local out
			for _, d in o:GetChildren() do
				if not d:IsA("Decal") then
					continue
				end
				local clear = 1 - (1 - d.Transparency) * (1 - math.clamp(d.LocalTransparencyModifier, 0, 1))
				local picture = clear < 1 and host.pictureOf(d.TextureContent, seen, {}, 1, true)
				if picture then
					out = out or {}
					local paper = {
						picture = picture,
						faces = bit32.lshift(1, d.Face.Value),
						tint = { d.Color3.R, d.Color3.G, d.Color3.B },
						clear = clear,
						z = d.ZIndex,
						i = #out,
					}
					if d:IsA("Texture") then
						paper.every = { math.max(d.StudsPerTileU, 1e-3), math.max(d.StudsPerTileV, 1e-3) }
						paper.off = { d.OffsetStudsU, d.OffsetStudsV }
					end
					table.insert(out, paper)
				end
			end
			if out then
				table.sort(out, function(a, b)
					return if a.z ~= b.z then a.z < b.z else a.i < b.i
				end)
			end
			return out
		end
		for _, o in list do
			if o:IsA("Light") then
				if o.Enabled and o.Brightness > 0 and o.Range > 0 then
					table.insert(lamps, o)
				end
				continue
			end
			if not o:IsA("BasePart") or o:IsA("Terrain") then
				continue
			end
			local clear = 1 - (1 - o.Transparency) * (1 - math.clamp(o.LocalTransparencyModifier, 0, 1))
			local covers = papers(o)
			if clear >= 1 and not covers then
				continue
			end
			local material = o.Material.Name
			local surface = PARTS[material] or PARTS.Plastic
			local mark, at = nil, marks and o
			while at and not mark do
				mark, at = marks[at], at.Parent
			end
			local look = {
				grain = if material == "Plastic" then start(o) else nil,
				tiles = if material == "Plastic" then tiles(o) else nil,
				color = if material == "Neon" or material == "ForceField" then rgb(o.Color) else under(o.Color, surface[1], surface[2]),
				part = { 1, 1, 1 },
				rough = surface[3],
				bumps = surface[4],
				metal = surface[5],
				shine = surface[6],
				clear = math.clamp(clear, 0, 1),
				papers = covers,
				bright = material == "Neon",
				force = material == "ForceField",
				glass = material == "Glass",
				double = material == "ForceField",
				shadow = o.CastShadow and clear <= 0.75,
				dims = o.CastShadow,
				whole = true,
				mark = mark,
				mirror = if material == "Glass" or string.find(material, "Plastic") then math.clamp(o.Reflectance, 0, 1) else 0,
			}
			local first = scene:next()
			build(scene, o, look, seen, kept)
			if clear < 1 then
				axles(scene, o, mark)
			end
			looks[o] = { first, scene:next() }
		end
		return lamps, looks
	end

	local plumes = host.plumes(host, env)
	local rigging = host.rigging(host)
	-- The adornments of the Workspace and of what else may hold them.
	local HOLDERS = { "Players", "CoreGui" }
	local function rigs(game, list)
		local out = {}
		local function add(from)
			for _, o in from do
				if o:IsA("GuiBase3d") then
					table.insert(out, o)
				end
			end
		end
		add(list)
		for _, name in HOLDERS do
			add(game:GetService(name):GetDescendants())
		end
		return out
	end
	function views.draw(canvas, game, w, h, boards, dense)
		local world = game:GetService("Workspace")
		local camera = world.CurrentCamera
		if not camera then
			return
		end
		local lighting = game:GetService("Lighting")
		local set = lit(lighting)
		effects(set, lighting, camera)
		set.w, set.h, set.fov, set.camera = w, h, camera.FieldOfView, parts(camera.CFrame)
		set.sky, set.room = heavens(lighting:FindFirstChildOfClass("Sky")), host.studioSky(true)
		set.clouds = clouded(world)
		local scene = host.scene(set)
		local list = world:GetDescendants()
		local lamps, looks = put(scene, list, marked(game, scene, list))
		for _, o in lamps do
			lamp(scene, o, looks)
		end
		local terrain = world:FindFirstChildOfClass("Terrain")
		if terrain then
			ground(scene, terrain)
		end
		plumes(scene, world, camera)
		rigging(scene, rigs(game, list), world, camera, { high = h, dense = h / host.wholeView(camera).Y, shown = dense ~= nil }, packed, {})
		for _, b in boards do
			local own = looks[b.on]
			scene:board(b.size, parts(b.at), {
				color = { 255, 255, 255 },
				part = { 1, 1, 1 },
				-- Drawn with what is seen through.
				clear = 0.001,
				influence = b.gui.LightInfluence,
				glow = b.gui.Brightness,
				on = own and own[1],
				far = b.depth or b.far - b.gui.ZOffset,
				papers = {
					{
						picture = host.picture(b.w, b.h, b.canvas:pixels(), false),
						faces = 1,
						tint = { 1, 1, 1 },
						clear = 0,
						skin = true,
					},
				},
			})
		end
		scene:draw(canvas)
	end

	-- What a ViewportFrame's own camera sees, over its background. Its light is its own,
	-- and casts no shadows.
	function views.frame(frame, w, h)
		local at, high = host.frameView(frame)
		local inside, light, toward = rgb(frame.Ambient), frame.LightColor, frame.LightDirection
		toward = if toward.Magnitude > 0 then -toward.Unit else Vector3.zero
		local sky = frame:FindFirstChildOfClass("Sky")
		local scene = host.scene({
			bare = true,
			w = w,
			h = h,
			fov = high,
			camera = parts(at),
			ambient = inside,
			sun = parts3(toward),
			brightness = 1,
			color = { light.R ^ 2, light.G ^ 2, light.B ^ 2 },
			shadows = false,
			soft = 0,
			exposure = 1,
			diffuse = if sky then 1 else 0,
			specular = if sky then 1 else 0,
			low = if sky then hourly(LOW, 12) else { 1, 1, 1 },
			high = if sky then hourly(HIGH, 12) else { 1, 1, 1 },
			glowLow = { 0, 0, 0 },
			glowHigh = { 0, 0, 0 },
			bodies = {},
			stars = 0,
			night = 0,
			share = 0,
			clock = 0,
			airy = false,
			blur = 0,
			sky = if sky then heavens(sky) else host.flatSky(),
			room = host.studioSky(true),
		})
		put(scene, frame:GetDescendants())
		return scene:picture(rgb(frame.BackgroundColor3), 1 - frame.BackgroundTransparency)
	end
	return views
end
