local Players = game:GetService("Players")
local gui = Players.LocalPlayer:WaitForChild("PlayerGui")
local AS, GS, RS = game:GetService("AssetService"), game:GetService("GuiService"), game:GetService("ReplicatedStorage")
local V2 = Vector2.new
local made = {}
local function new(class, parent, props)
	local o = Instance.new(class)
	for k, v in props or {} do (o :: any)[k] = v end
	o.Parent = parent
	return o
end
local function screen(props)
	local s = new("ScreenGui", gui, { ResetOnSpawn = false, IgnoreGuiInset = true })
	for k, v in props or {} do (s :: any)[k] = v end
	table.insert(made, s)
	return s
end
local function clean() for _, o in made do o:Destroy() end made = {} end
-- Which points of a grid find an object, as rows of a picture.
local function map(object, x0, y0, step, w, h)
	local rows = {}
	local inset = GS:GetGuiInset()
	for y = 0, h - 1 do
		local row = {}
		for x = 0, w - 1 do
			local found = gui:GetGuiObjectsAtPosition(x0 + x * step - inset.X, y0 + y * step - inset.Y)
			table.insert(row, if table.find(found, object) then "#" else ".")
		end
		table.insert(rows, table.concat(row))
	end
	return table.concat(rows, "/")
end
for _, turn in { 0, 30, 45, 90, -20 } do
	T("turned " .. turn, function()
		local s = screen()
		local f = new("Frame", s, { Position = UDim2.fromOffset(300, 200), Size = UDim2.fromOffset(120, 40), Rotation = turn })
		task.wait(0.1)
		local r = map(f, 280, 130, 10, 17, 19)
		clean()
		return r
	end)
	T("in a turned " .. turn, function()
		local s = screen()
		local f = new("Frame", s, { Position = UDim2.fromOffset(300, 200), Size = UDim2.fromOffset(120, 60), Rotation = turn })
		local b = new("TextButton", f, { Position = UDim2.fromOffset(60, 10), Size = UDim2.fromOffset(50, 40), Rotation = 15 })
		task.wait(0.1)
		local r = map(b, 280, 130, 10, 17, 19)
		clean()
		return r
	end)
	T("clipped by a turned " .. turn, function()
		local s = screen()
		local f = new("Frame", s, { Position = UDim2.fromOffset(300, 200), Size = UDim2.fromOffset(120, 60), Rotation = turn, ClipsDescendants = true })
		local b = new("TextButton", f, { Position = UDim2.fromOffset(60, 10), Size = UDim2.fromOffset(150, 40) })
		task.wait(0.1)
		local r = map(b, 280, 130, 10, 30, 19)
		clean()
		return r
	end)
end
for name, props in { hidden = { Visible = false }, clear = { BackgroundTransparency = 1 }, inactive = { Active = false }, active = { Active = true }, noninteractable = { Interactable = false } } do
	T("found " .. name, function()
		local s = screen()
		local f = new("Frame", s, { Position = UDim2.fromOffset(300, 200), Size = UDim2.fromOffset(40, 40) })
		for k, v in props do (f :: any)[k] = v end
		local b = new("Frame", f, { Name = "b", Size = UDim2.fromOffset(20, 20) })
		task.wait(0.1)
		local r = map(f, 290, 190, 10, 7, 7) .. " " .. map(b, 290, 190, 10, 7, 7)
		clean()
		return r
	end)
end
T("rounded", function()
	local s = screen()
	local f = new("Frame", s, { Position = UDim2.fromOffset(300, 200), Size = UDim2.fromOffset(80, 80) })
	new("UICorner", f, { CornerRadius = UDim.new(0.5, 0) })
	task.wait(0.1)
	local r = map(f, 296, 196, 8, 12, 12)
	clean()
	return r
end)
T("edges", function()
	local s = screen()
	local f = new("Frame", s, { Position = UDim2.fromOffset(300, 200), Size = UDim2.fromOffset(3, 3) })
	task.wait(0.1)
	local r = map(f, 299, 199, 0.5, 11, 11)
	clean()
	return r
end)
T("order", function()
	local s, t, u = screen({ Name = "S" }), screen({ Name = "T", DisplayOrder = 2 }), screen({ Name = "U", DisplayOrder = -1 })
	local names = {}
	for i, q in { { s, "a", 1 }, { s, "b", 3 }, { s, "c", 2 }, { t, "d", 1 }, { u, "e", 9 } } do new("Frame", q[1], { Name = q[2], ZIndex = q[3], Size = UDim2.fromOffset(500, 500) }) end
	new("Frame", s.a, { Name = "x", Size = UDim2.fromScale(1, 1) }) new("Frame", s.c, { Name = "y", Size = UDim2.fromScale(1, 1), ZIndex = 0 })
	local f = new("Folder", gui) table.insert(made, f)
	local g = new("ScreenGui", f, { Name = "G", ResetOnSpawn = false }) new("Frame", g, { Name = "g", Size = UDim2.fromOffset(500, 500) })
	local d = new("ScreenGui", gui, { Name = "D", ResetOnSpawn = false, Enabled = false }) table.insert(made, d) new("Frame", d, { Name = "off", Size = UDim2.fromOffset(500, 500) })
	task.wait(0.1)
	for _, o in gui:GetGuiObjectsAtPosition(200, 200) do if #o.Name <= 3 then table.insert(names, o.Name) end end
	clean()
	return table.concat(names, " ")
end)
-- What StyleQueries make of conditions they do not know.
for name, q in { ["bad name"] = { Nope = 1 }, ["bad type"] = { MinSize = 1 }, ["enum word"] = { PreferredInput = "KeyboardAndMouse" }, ["other word"] = { PreferredInput = "Touch" }, ["bad and good"] = { Nope = 1, MinSize = V2(1, 1) }, ["bad and false"] = { Nope = 1, MinSize = V2(9000, 1) } } do
	T("query " .. name, function()
		local s = screen()
		local f = new("Frame", s, { Size = UDim2.fromOffset(300, 200) })
		local x = new("StyleQuery", f, { Name = "Q" })
		x:SetConditions(q)
		local sheet = new("StyleSheet", RS) table.insert(made, sheet)
		new("StyleRule", sheet, { Selector = "@Q" }):SetProperty("LayoutOrder", 7)
		new("StyleLink", s, { StyleSheet = sheet })
		task.wait(0.2)
		local r = tostring(x.IsActive) .. " " .. tostring(f:GetStyled("LayoutOrder"))
		clean()
		return r
	end)
end
T("named parts", function()
	local s = screen() new("Frame", s)
	local sheet = new("StyleSheet", RS) table.insert(made, sheet)
	new("StyleLink", s, { StyleSheet = sheet })
	local rules, out = {}, {}
	for _, c in { "UICorner", "UIStroke", "UIGradient", "UIPadding", "UIListLayout", "UIGridLayout", "UITableLayout", "UIPageLayout", "UIAspectRatioConstraint", "UISizeConstraint", "UITextSizeConstraint", "UIScale", "UIFlexItem", "UIDragDetector", "UIShadow", "UIContainerQuery", "Path2D", "TextLabel", "StyleQuery", "StyleLink", "Folder", "UIComponent", "UIBase", "UILayout", "UIConstraint" } do
		rules[c] = { new("StyleRule", sheet, { Selector = "Frame::" .. c }), new("StyleRule", sheet, { Selector = "Frame::" .. c .. "#Name" }) }
	end
	task.wait(0.3)
	for c, r in rules do table.insert(out, c .. "=" .. r[1].SelectorError .. "/" .. r[2].SelectorError) end
	table.sort(out)
	clean()
	return table.concat(out, "; ")
end)
T("rules without a link", function()
	local sheet = new("StyleSheet", RS) table.insert(made, sheet)
	local a, b = new("StyleRule", sheet, { Selector = "Nope" }), new("StyleRule", nil, { Selector = "Nope" })
	local now = "[" .. a.SelectorError .. "][" .. b.SelectorError .. "]"
	task.wait(0.3)
	now ..= " [" .. a.SelectorError .. "][" .. b.SelectorError .. "]"
	clean()
	return now
end)
-- Drawing calls not measured yet.
local U, AA, AT = Enum.ImageCombineType, Enum.AntiAliasing, Enum.ImageAlphaType
local function picture(img)
	local b, rows = img:ReadPixelsBuffer(Vector2.zero, img.Size), {}
	for y = 0, img.Size.Y - 1 do
		local row = {}
		for x = 0, img.Size.X - 1 do table.insert(row, string.format("%02x%02x", buffer.readu8(b, (y * img.Size.X + x) * 4), buffer.readu8(b, (y * img.Size.X + x) * 4 + 3))) end
		table.insert(rows, table.concat(row, " "))
	end
	return table.concat(rows, "/")
end
local function draw(name, act)
	T("draw " .. name, function()
		local img = AS:CreateEditableImage({ Size = V2(10, 10) })
		img:DrawRectangle(Vector2.zero, img.Size, Color3.new(0.25, 0.25, 0.25), 0.5, U.Overwrite)
		local ok, err = pcall(act, img)
		local r = picture(img)
		img:Destroy()
		return if ok then r else "ERR " .. tostring(err)
	end)
end
local RED = Color3.new(1, 0, 0)
for i, q in { { V2(4, 4), 3 }, { V2(4, 4), 1 }, { V2(4, 4), 2 }, { V2(4.5, 4.5), 2.5 }, { V2(4, 4), 0.4 }, { V2(4, 4), 4.2 } } do
	draw("hard circle " .. i, function(img) (img :: any):DrawCircle(q[1], q[2], RED, 0, U.Overwrite, AA.Disabled) end)
	draw("soft circle " .. i, function(img) (img :: any):DrawCircle(q[1], q[2], RED, 0, U.Overwrite, AA.Enabled) end)
end
for i, q in { { V2(1, 1), V2(8, 4) }, { V2(1, 1), V2(4, 8) }, { V2(8, 1), V2(1, 4) }, { V2(2, 2), V2(2, 2) }, { V2(1.7, 1.7), V2(8.2, 3.9) }, { V2(5, 5), V2(20, 12) }, { V2(20, 5), V2(2, 2) }, { V2(12, 12), V2(20, 20) }, { V2(5, 5), V2(-3, 5) }, { V2(9, 9), V2(10, 10) }, { V2(8, 6), V2(1, 1) } } do
	draw("hard line " .. i, function(img) (img :: any):DrawLine(q[1], q[2], RED, 0, U.Overwrite, AA.Disabled) end)
	draw("soft line " .. i, function(img) (img :: any):DrawLine(q[1], q[2], RED, 0, U.Overwrite, AA.Enabled) end)
end
for _, kind in AT:GetEnumItems() do
	for _, c in { U.Overwrite, U.AlphaBlend, U.Multiply, U.Screen } do
		draw(`{c.Name} {kind.Name}`, function(img) (img :: any):DrawRectangle(V2(1, 1), V2(2, 2), RED, 0.3, c, kind) end)
		draw(`circle {c.Name} {kind.Name}`, function(img) (img :: any):DrawCircle(V2(4, 4), 3, RED, 0.3, c, AA.Enabled, kind) end)
	end
end
draw("itself moved up", function(img) img:DrawRectangle(V2(5, 5), V2(3, 3), RED, 0, U.Overwrite) img:DrawImage(V2(-2, -2), img, U.Overwrite) end)
draw("itself moved along", function(img) img:DrawRectangle(V2(1, 1), V2(2, 2), RED, 0, U.Overwrite) img:DrawImage(V2(2, 0), img, U.Overwrite) end)
draw("itself turned", function(img) img:DrawRectangle(V2(1, 1), V2(4, 2), RED, 0, U.Overwrite) img:DrawImageTransformed(V2(5, 5), V2(1, 1), 90, img, { CombineType = U.Overwrite, SamplingMode = Enum.ResamplerMode.Pixelated }) end)
