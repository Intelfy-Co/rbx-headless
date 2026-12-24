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
	-- The rest of the light a white face gets from the sky outside the day, in
	-- thousandths: one facing up, and one facing sideways.
	local FAINT = {
		{ 0, 6.5, 16.5, 28.2, 6.5, 13.5, 19.6 },
		{ 2, 3.7, 10.1, 16.5, 6.5, 13.5, 19.6 },
		{ 4, 1.2, 3.6, 3.8, 0, 0.5, 1.5 },
		{ 5, 2.5, 6.5, 17.2, 0, 1.9, 5.1 },
		{ 5.5, 4.4, 15.1, 5.8, 0, 4.7, 0 },
		{ 6, 7.3, 16.7, 5.8, 3.4, 9.1, 0 },
		{ 6.5, 0, 0, 0, 0, 0, 0 },
		{ 17.5, 0, 0, 0, 0, 0, 0 },
		{ 18, 17.3, 18.1, 12.8, 8.4, 9.1, 5.9 },
		{ 18.5, 1.2, 3.6, 4.4, 0, 0.9, 0 },
		{ 19, 2.6, 5.2, 5.8, 0, 1.8, 0.8 },
		{ 20, 2.6, 7.1, 8.2, 0, 3.8, 3.2 },
		{ 22, 5.3, 11, 18.6, 6.8, 14.5, 22.5 },
		{ 24, 6.5, 16.5, 28.2, 6.5, 13.5, 19.6 },
	}
	-- A list of triangles as src/scene.rs takes them, centered and one across unless
	-- it's drawn at the size it was made.
	local function packed(list, own)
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
		local data = buffer.create(#list * 72)
		for i, t in list do
			local flat = (t.p[2] - t.p[1]):Cross(t.p[3] - t.p[1])
			for k = 1, 3 do
				local p, n = (t.p[k] - (lo + hi) / 2) / size, (t.n and t.n[k] or flat) * size
				local at = (i - 1) * 72 + (k - 1) * 12
				buffer.writef32(data, at, p.X)
				buffer.writef32(data, at + 4, p.Y)
				buffer.writef32(data, at + 8, p.Z)
				buffer.writef32(data, at + 36, n.X)
				buffer.writef32(data, at + 40, n.Y)
				buffer.writef32(data, at + 44, n.Z)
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
		if data then
			return data
		end
		local list = host.contentSurface(content)
		data = if list and #list > 0 then packed(list, own) else nil
		if key then
			found[key] = data or false
		end
		return data
	end
	-- The bodies of characters with six parts have rounded edges, once they have a
	-- Humanoid.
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
	local surfaces = {}
	local function build(scene, o, look)
		local at, size = o.CFrame, o.Size
		local function shape(kind, big, cf)
			scene:shape(kind, parts3(big), parts(cf), look)
		end
		local function round(big, cf)
			local across = math.min(big.Y, big.Z)
			shape("Cylinder", Vector3.new(big.X, across, across), cf)
		end
		local upright = CFrame.Angles(0, 0, math.pi / 2)
		local mesh = o:FindFirstChildWhichIsA("DataModelMesh")
		if mesh then
			at *= CFrame.new(mesh.Offset)
			local big = size * mesh.Scale
			local kind = if mesh:IsA("SpecialMesh") then mesh.MeshType.Name elseif mesh:IsA("CylinderMesh") then "Upright" else "Brick"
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
				if data then
					look.whole = false
					scene:mesh(data, { across / 1.25, big.Y / 1.25, across / 1.25 }, parts(at), look)
				else
					round(Vector3.new(big.Y, across, across), at * upright)
				end
			elseif kind == "FileMesh" then
				local data = contents(mesh.MeshId, true)
				if data then
					look.whole = false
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
				scene:mesh(group.corners, parts3(size / own), parts(at), painted)
			end
			return
		end
		if o:IsA("MeshPart") then
			local data = contents(o.MeshContent)
			if data then
				look.whole = false
				scene:mesh(data, parts3(size), parts(at), look)
				return
			end
		end
		if o:IsA("TrussPart") then
			local long = math.max(size.X, size.Y, size.Z)
			local axis = if size.X == long then 1 elseif size.Y == long then 2 else 3
			look.whole = false
			scene:mesh(truss(long, axis, o.Style.Name), { 1, 1, 1 }, parts(at * TURNED[axis]), look)
			return
		end
		local limb = LIMBS[o.Name]
		if limb and o.ClassName == "Part" and o.Parent and o.Parent:FindFirstChildOfClass("Humanoid") then
			local data = studioMesh(`avatar/meshes/{limb[1]}.mesh`)
			if data then
				look.whole = false
				scene:mesh(data, parts3(size / limb[2]), parts(at), look)
				return
			end
		end
		local kind = SHAPES[o.ClassName] or (o:IsA("Part") and o.Shape.Name) or "Block"
		if kind == "Ball" then
			shape(kind, Vector3.one * math.min(size.X, size.Y, size.Z), at)
		elseif kind == "Cylinder" then
			round(size, at)
		else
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

	-- Each material's share of a part's color, averaged over its texture, which only
	-- Roblox's servers have; how rough it is; how strongly it mirrors next to
	-- plastic; and how much of that takes on its own color.
	local MATERIALS = {
		Plastic = { 1, 1, 1, 0.38, 1 },
		SmoothPlastic = { 1, 1, 1, 0.2, 1 },
		Wood = { 0.75, 0.75, 0.75, 0.32, 1.58 },
		WoodPlanks = { 0.64, 0.61, 0.58, 0.46, 2.01 },
		Marble = { 0.56, 0.56, 0.56, 0.28, 1 },
		Basalt = { 0.37, 0.37, 0.37, 0.5, 1 },
		Slate = { 0.52, 0.52, 0.52, 0.58, 1 },
		CrackedLava = { 0.1, 0.11, 0.13, 0.5, 1 },
		Concrete = { 0.6, 0.61, 0.6, 0.3, 1 },
		Limestone = { 0.87, 0.86, 0.83, 0.5, 1 },
		Granite = { 0.14, 0.14, 0.14, 0.5, 1 },
		Pavement = { 0.29, 0.29, 0.29, 0.52, 1 },
		Brick = { 0.67, 0.65, 0.64, 0.5, 1 },
		Pebble = { 0.62, 0.62, 0.62, 0.46, 1 },
		Cobblestone = { 0.64, 0.57, 0.5, 0.42, 1 },
		Rock = { 0.3, 0.31, 0.3, 0.5, 1.36 },
		Sandstone = { 0.49, 0.47, 0.45, 0.5, 1 },
		CorrodedMetal = { 0.51, 0.27, 0.16, 0.5, 1, 0.7 },
		DiamondPlate = { 0.39, 0.39, 0.39, 0.28, 1, 0.75 },
		Foil = { 0.99, 0.99, 0.99, 0.5, 1, 1 },
		Metal = { 0.56, 0.56, 0.56, 0.16, 1, 1 },
		Grass = { 0.35, 0.34, 0.31, 0.5, 1 },
		LeafyGrass = { 0.23, 0.2, 0.18, 0.5, 1 },
		Sand = { 0.69, 0.7, 0.69, 0.3, 1 },
		Fabric = { 0.15, 0.14, 0.14, 0.5, 1 },
		Snow = { 0.68, 0.69, 0.68, 0.56, 1 },
		Mud = { 0.22, 0.22, 0.22, 0.54, 1 },
		Ground = { 0.19, 0.19, 0.18, 0.5, 1 },
		Asphalt = { 0.24, 0.23, 0.24, 0.5, 1 },
		Salt = { 0.7, 0.7, 0.7, 0.5, 1 },
		Ice = { 0.99, 0.99, 0.99, 0.1, 1.32 },
		Glacier = { 0.84, 0.86, 0.87, 0.5, 1 },
		Glass = { 0.97, 0.98, 0.98, 0.08, 1.92 },
		Cardboard = { 0.39, 0.39, 0.39, 0.6, 1 },
		Carpet = { 0.76, 0.77, 0.76, 0.5, 1 },
		CeramicTiles = { 0.88, 0.88, 0.88, 0.16, 1 },
		ClayRoofTiles = { 0.42, 0.41, 0.41, 0.5, 1 },
		RoofShingles = { 0.61, 0.61, 0.58, 0.5, 1 },
		Leather = { 0.73, 0.74, 0.73, 0.28, 1 },
		Plaster = { 0.69, 0.7, 0.69, 0.5, 1 },
		Rubber = { 0.62, 0.62, 0.62, 0.44, 2.1 },
	}

	-- What makes light of the settings of a Lighting.
	local function lit(lighting)
		local inside, outside = lighting.Ambient, lighting.OutdoorAmbient
		local hour = lighting.ClockTime
		local sky = lighting:FindFirstChildOfClass("Sky")
		local sun = lighting:GetSunDirection()
		if hour < 5 or hour > 19 then
			sun = lighting:GetMoonDirection()
		end
		local realistic = lighting.LightingStyle == Enum.LightingStyle.Realistic
		local color = hourly(SUN, hour)
		for k = 1, 3 do
			color[k] = 0.907 * color[k] ^ 2
		end
		return {
			ambient = {
				math.max(inside.R, outside.R) * 255,
				math.max(inside.G, outside.G) * 255,
				math.max(inside.B, outside.B) * 255,
			},
			sun = { sun.X, sun.Y, sun.Z },
			brightness = lighting.Brightness,
			color = color,
			fill = if realistic then 0 else 0.4,
			shadows = realistic and lighting.GlobalShadows,
			soft = math.sqrt(0.0123 + 0.292 * math.clamp(lighting.ShadowSoftness, 0, 1)),
			exposure = 2 ^ lighting.ExposureCompensation,
			diffuse = lighting.EnvironmentDiffuseScale,
			specular = lighting.EnvironmentSpecularScale,
			low = hourly(LOW, hour),
			high = hourly(HIGH, hour),
			faint = hourly(FAINT, hour),
			bodies = not sky or sky.CelestialBodiesShown,
			sunAt = parts3(lighting:GetSunDirection()),
			sunSize = if sky then sky.SunAngularSize else 21,
			moonAt = parts3(lighting:GetMoonDirection()),
			moonSize = if sky then sky.MoonAngularSize else 11,
			realistic = realistic,
		}
	end

	function views.draw(canvas, game, w, h)
		local world = game:GetService("Workspace")
		local camera = world.CurrentCamera
		if not camera then
			return
		end
		local set = lit(game:GetService("Lighting"))
		set.w, set.h, set.fov, set.camera = w, h, camera.FieldOfView, parts(camera.CFrame)
		set.sky, set.room = host.studioSky(false), host.studioSky(true)
		local scene = host.scene(set)
		table.clear(found)
		for _, o in world:GetDescendants() do
			if not o:IsA("BasePart") or o:IsA("Terrain") then
				continue
			end
			local clear = 1 - (1 - o.Transparency) * (1 - math.clamp(o.LocalTransparencyModifier, 0, 1))
			if clear >= 1 then
				continue
			end
			local material = o.Material.Name
			if material == "ForceField" then
				continue
			end
			local surface = MATERIALS[material] or MATERIALS.Plastic
			local look = {
				color = rgb(o.Color),
				part = surface,
				rough = surface[4],
				shine = surface[5],
				metal = surface[6],
				clear = math.max(clear, 0),
				bright = material == "Neon",
				shadow = o.CastShadow and clear <= 0.75,
				whole = true,
				mirror = if material == "Glass" or string.find(material, "Plastic") then math.clamp(o.Reflectance, 0, 1) else 0,
			}
			build(scene, o, look)
		end
		scene:draw(canvas)
	end
	return views
end
