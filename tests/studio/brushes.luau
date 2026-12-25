local AS = game:GetService("AssetService")
local W = 12
-- The pixels as a grid of letters, after the colors they stand for.
local function dump(img, w, h)
	w, h = w or img.Size.X, h or img.Size.Y
	local b = img:ReadPixelsBuffer(Vector2.zero, Vector2.new(w, h))
	local letters, names, n, rows = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789", {}, 0, {}
	local list = {}
	for y = 0, h - 1 do
		local row = {}
		for x = 0, w - 1 do
			local v = buffer.readu32(b, (y * w + x) * 4)
			local k = names[v]
			if not k then
				n += 1
				k = if n <= #letters then string.sub(letters, n, n) else `({n})`
				names[v] = k
				table.insert(list, k .. string.format("%02x%02x%02x%02x", buffer.readu8(b, (y * w + x) * 4), buffer.readu8(b, (y * w + x) * 4 + 1), buffer.readu8(b, (y * w + x) * 4 + 2), buffer.readu8(b, (y * w + x) * 4 + 3)))
			end
			table.insert(row, k)
		end
		table.insert(rows, table.concat(row))
	end
	return table.concat(list, " ") .. " / " .. table.concat(rows, "/")
end
local function image(w, h, fill)
	local img = AS:CreateEditableImage({ Size = Vector2.new(w or W, h or w or W) })
	if fill then
		local b = buffer.create(img.Size.X * img.Size.Y * 4)
		for i = 0, img.Size.X * img.Size.Y - 1 do
			local x, y = i % img.Size.X, i // img.Size.X
			if fill == "ramp" then
				buffer.writeu8(b, i * 4, x * 255 // (img.Size.X - 1)) buffer.writeu8(b, i * 4 + 1, y * 255 // (img.Size.Y - 1)) buffer.writeu8(b, i * 4 + 2, 100) buffer.writeu8(b, i * 4 + 3, 255)
			elseif fill == "clear" then
				buffer.writeu8(b, i * 4, x * 255 // (img.Size.X - 1)) buffer.writeu8(b, i * 4 + 1, 200) buffer.writeu8(b, i * 4 + 2, y * 20) buffer.writeu8(b, i * 4 + 3, (x + y) * 255 // (img.Size.X + img.Size.Y - 2))
			else
				buffer.writeu32(b, i * 4, fill)
			end
		end
		img:WritePixelsBuffer(Vector2.zero, img.Size, b)
	end
	return img
end
local V, C, U = Vector2.new, Color3.fromRGB, Enum.ImageCombineType
local GRAY = 0xff808080
local HALF = 0x80404040
local function case(name, fill, act)
	T(name, function()
		local img = image(W, W, fill)
		local ok, err = pcall(act, img)
		local r = dump(img)
		img:Destroy()
		return if ok then r else "ERR " .. tostring(err)
	end)
end
T("combine types", function() local o = {} for _, i in U:GetEnumItems() do table.insert(o, i.Name .. i.Value) end return table.concat(o, " ") end)
case("new", nil, function() end)
for _, c in U:GetEnumItems() do
	for _, t in { 0, 0.3, 1 } do
		for name, fill in { gray = GRAY, half = HALF, ramp = "clear" } do
			case(`rectangle {c.Name} {t} on {name}`, fill, function(img) img:DrawRectangle(V(2, 3), V(5, 4), C(200, 100, 50), t, c) end)
		end
	end
end
for i, q in {
	{ V(0, 0), V(3, 3) }, { V(-2, -2), V(5, 5) }, { V(10, 10), V(5, 5) }, { V(2.5, 2.5), V(3, 3) }, { V(2.4, 2.6), V(3.5, 3.4) }, { V(3, 3), V(0, 0) }, { V(3, 3), V(-2, -2) }, { V(3, 3), V(0.4, 4) }, { V(20, 0), V(3, 3) }, { V(1.9, 1.1), V(2, 2) }, { V(-0.5, 0), V(1, 2) },
} do
	case(`rectangle at {i}`, GRAY, function(img) img:DrawRectangle(q[1], q[2], C(255, 0, 0), 0, U.Overwrite) end)
end
for i, q in {
	{ V(6, 6), 3 }, { V(6, 6), 0 }, { V(6, 6), 1 }, { V(6, 6), 2 }, { V(6, 6), 5 }, { V(5.5, 5.5), 3 }, { V(5.3, 6.7), 3 }, { V(0, 0), 4 }, { V(12, 6), 4 }, { V(6, 6), 2.6 }, { V(6, 6), -2 }, { V(-3, 6), 5 }, { V(6, 6), 9 }, { V(5.75, 5.25), 4 },
} do
	case(`circle {i}`, GRAY, function(img) img:DrawCircle(q[1], q[2], C(255, 0, 0), 0, U.Overwrite) end)
	case(`circle {i} blended`, HALF, function(img) img:DrawCircle(q[1], q[2], C(255, 0, 0), 0.4, U.AlphaBlend) end)
end
for i, q in {
	{ V(1, 1), V(10, 10) }, { V(1, 1), V(10, 5) }, { V(1, 1), V(5, 10) }, { V(10, 1), V(1, 10) }, { V(2, 6), V(9, 6) }, { V(6, 2), V(6, 9) }, { V(6, 6), V(6, 6) }, { V(-3, -3), V(5, 9) }, { V(1.5, 1.5), V(9.5, 4.5) }, { V(1.2, 3.8), V(9.9, 4.1) }, { V(9, 5), V(1, 1) }, { V(-5, 6), V(20, 6) }, { V(0, 11), V(11, 0) }, { V(3, 3), V(4, 3) },
} do
	case(`line {i}`, GRAY, function(img) img:DrawLine(q[1], q[2], C(255, 0, 0), 0, U.Overwrite) end)
	case(`line {i} blended`, HALF, function(img) img:DrawLine(q[1], q[2], C(255, 0, 0), 0.4, U.AlphaBlend) end)
end
for i, q in {
	{ V(1, 1), V(10, 1), V(1, 10) }, { V(1, 1), V(1, 10), V(10, 1) }, { V(6, 1), V(11, 10), V(1, 10) }, { V(0, 0), V(12, 0), V(0, 12) }, { V(2.5, 2.5), V(9.5, 3.5), V(4.5, 9.5) }, { V(2, 2), V(8, 8), V(5, 5) }, { V(-4, 6), V(8, -3), V(9, 14) }, { V(3, 3), V(3, 3), V(3, 3) },
} do
	case(`triangle {i}`, GRAY, function(img) img:DrawTriangle(q[1], q[2], q[3], C(255, 0, 0), 0, U.Overwrite) end)
	case(`triangle {i} blended`, HALF, function(img) img:DrawTriangle(q[1], q[2], q[3], C(255, 0, 0), 0.4, U.AlphaBlend) end)
end
for _, c in U:GetEnumItems() do
	for name, fill in { gray = GRAY, clear = "clear" } do
		case(`image {c.Name} on {name}`, fill, function(img) local s = image(5, 5, "clear") img:DrawImage(V(3, 4), s, c) end)
	end
end
for i, at in { V(0, 0), V(-2, -3), V(9, 9), V(2.5, 2.5), V(2.4, 2.6), V(30, 0) } do
	case(`image at {i}`, GRAY, function(img) img:DrawImage(at, image(5, 5, "ramp"), U.Overwrite) end)
end
case("image itself", "ramp", function(img) img:DrawImage(V(3, 3), img, U.Overwrite) end)
case("image default", GRAY, function(img) img:DrawImage(V(3, 3), image(5, 5, "clear")) end)
case("image half", GRAY, function(img) (img :: any):DrawImage(V(3, 3), image(5, 5, "clear"), U.AlphaBlend, 0.5) end)
for i, q in {
	{ V(6, 6), V(1, 1), 0 }, { V(6, 6), V(2, 2), 0 }, { V(6, 6), V(1, 1), 90 }, { V(6, 6), V(1, 1), 45 }, { V(6, 6), V(1.5, 0.7), 0 }, { V(6, 6), V(-1, 1), 0 }, { V(6, 6), V(0, 1), 0 }, { V(5.5, 6.5), V(1, 1), 0 }, { V(6, 6), V(1.7, 1.7), 30 }, { V(1, 1), V(2, 1), -20 }, { V(6, 6), V(0.5, 0.5), 0 }, { V(6, 6), V(1, 1), 180 },
} do
	for _, s in Enum.ResamplerMode:GetEnumItems() do
		case(`transformed {i} {s.Name}`, GRAY, function(img) img:DrawImageTransformed(q[1], q[2], q[3], image(6, 6, "ramp"), { CombineType = U.Overwrite, SamplingMode = s }) end)
	end
	case(`transformed {i} default`, GRAY, function(img) (img :: any):DrawImageTransformed(q[1], q[2], q[3], image(6, 6, "clear")) end)
	case(`transformed {i} pivot`, GRAY, function(img) img:DrawImageTransformed(q[1], q[2], q[3], image(6, 6, "ramp"), { CombineType = U.Overwrite, SamplingMode = Enum.ResamplerMode.Pixelated, PivotPoint = V(0, 0) }) end)
end
for name, f in {
	["read outside"] = function(img) return buffer.len(img:ReadPixelsBuffer(V(8, 8), V(10, 10))) end,
	["read fraction"] = function(img) return buffer.len(img:ReadPixelsBuffer(V(1.5, 1.5), V(2.5, 2.5))) end,
	["read none"] = function(img) return buffer.len(img:ReadPixelsBuffer(V(1, 1), V(0, 0))) end,
	["read negative"] = function(img) return buffer.len(img:ReadPixelsBuffer(V(-1, 1), V(2, 2))) end,
	["write short"] = function(img) return img:WritePixelsBuffer(V(0, 0), V(2, 2), buffer.create(4)) end,
	["write long"] = function(img) return img:WritePixelsBuffer(V(0, 0), V(2, 2), buffer.create(40)) end,
	["write outside"] = function(img) return img:WritePixelsBuffer(V(11, 11), V(2, 2), buffer.create(16)) end,
	["size"] = function(img) return img.Size end,
	["set size"] = function(img) img.Size = V(4, 4) return img.Size end,
	["destroyed size"] = function(img) img:Destroy() return img.Size end,
	["destroyed draw"] = function(img) img:Destroy() return img:DrawCircle(V(1, 1), 1, C(1, 1, 1), 0, U.Overwrite) end,
	["name"] = function(img) return img.ClassName, tostring(img), typeof(img) end,
	["clear 2"] = function(img) return AS:CreateEditableImage({ Size = V(0, 0) }).Size end,
	["big"] = function() return AS:CreateEditableImage({ Size = V(1025, 4) }).Size end,
	["largest"] = function() return AS:CreateEditableImage({ Size = V(1024, 4) }).Size end,
	["fraction"] = function() return AS:CreateEditableImage({ Size = V(3.7, 4.2) }).Size end,
	["negative"] = function() return AS:CreateEditableImage({ Size = V(-3, 4) }).Size end,
	["no options"] = function() return AS:CreateEditableImage().Size end,
	["odd option"] = function() return AS:CreateEditableImage({ Nope = 1 }).Size end,
	["size text"] = function() return AS:CreateEditableImage({ Size = "x" }).Size end,
	["circle no color"] = function(img) return (img :: any):DrawCircle(V(1, 1), 1) end,
	["circle two"] = function(img) return (img :: any):DrawCircle(V(1, 1), 1, C(1, 1, 1)) end,
	["clear over 1"] = function(img) img:DrawRectangle(V(0, 0), V(2, 2), C(1, 2, 3), 1.5, U.Overwrite) return dump(img, 3, 1) end,
	["clear under 0"] = function(img) img:DrawRectangle(V(0, 0), V(2, 2), C(1, 2, 3), -1, U.Overwrite) return dump(img, 3, 1) end,
	["bright"] = function(img) img:DrawRectangle(V(0, 0), V(2, 2), Color3.new(2, -1, 0.5), 0, U.Overwrite) return dump(img, 3, 1) end,
	["from image"] = function(img) local c = AS:CreateEditableImageAsync(Content.fromObject(img)) return c.Size, dump(c, 3, 1) end,
	["from uri"] = function() return AS:CreateEditableImageAsync(Content.fromUri("rbxassetid://0")).Size end,
	["from none"] = function() return AS:CreateEditableImageAsync(Content.none).Size end,
} do
	T("image " .. name, function()
		local img = image(W, W, "ramp")
		return f(img)
	end)
end
