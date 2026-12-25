-- Roblox's own interface over a player's screen, as pictures show it: the top bar, the
-- player list, the tools, the health bar and the chat window. Places, sizes and colors
-- were measured in Studio on 2026-12-25. The icons are plain shapes of our own. Nothing
-- is kept built: a picture asks for the objects, draws them and drops them.
return function(host, env)
	local headless = env.headless
	local Type = Enum.CoreGuiType
	local WHITE, ICON = Color3.fromRGB(255, 255, 255), Color3.fromRGB(247, 247, 248)
	local SOFT, PANEL = Color3.fromRGB(213, 215, 221), Color3.fromRGB(18, 18, 21)
	local function builder(weight)
		return Font.new("rbxasset://fonts/families/BuilderSans.json", weight)
	end
	local PLAIN, BOLD = builder(Enum.FontWeight.Medium), builder(Enum.FontWeight.Bold)
	local SOURCE = Font.fromEnum(Enum.Font.SourceSans)

	-- By player: when the chat was last in use, the messages of its window and how many
	-- came while it was closed; whether the player list and the backpack are open.
	local states = {}
	local function stateOf(player)
		local s = states[player]
		if not s then
			s = { used = host.clock(), said = -math.huge, lines = {}, missed = 0, list = true, pack = false }
			states[player] = s
		end
		return s
	end
	game:GetService("Players").PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)
	local Status = Enum.TextChatMessageStatus
	local function chatOpen(world)
		return host.chatActive(world:GetService("StarterGui"))
	end
	local function worldOf(player)
		local copy = host.clientCopy(player, player)
		return copy and copy:FindFirstAncestorOfClass("DataModel")
	end
	-- A message reached the client's window. The one on its way gives its place to the
	-- one that came back, or leaves it when it did not go through.
	function host.chatShown(player, m)
		local s = stateOf(player)
		local id, at = m.MessageId, nil
		for i = #s.lines, 1, -1 do
			if s.lines[i].id == id then
				at = i
				break
			end
		end
		if m.Status ~= Status.Success and m.Status ~= Status.Sending then
			if at then
				table.remove(s.lines, at)
			end
			return
		end
		local line = { id = id, prefix = m.PrefixText, text = m.Text, look = m.ChatWindowMessageProperties }
		s.said = host.clock()
		if at then
			s.lines[at] = line
			return
		end
		table.insert(s.lines, line)
		if #s.lines > 100 then
			table.remove(s.lines, 1)
		end
		local world = worldOf(player)
		if world and not chatOpen(world) then
			s.missed += 1
		end
	end
	function host.chatCleared(player)
		stateOf(player).lines = {}
	end
	-- StarterGui's ChatActive or its chat was switched.
	local switched = host.chatSwitched
	function host.chatSwitched(starter)
		if switched then
			switched(starter)
		end
		local world = host.contextOf(starter) and starter.Parent
		local me = world and world:GetService("Players").LocalPlayer
		local s = me and stateOf(host.original(me) or me)
		if s and host.chatActive(starter) then
			s.used, s.missed = host.clock(), 0
		end
	end
	local function within(service, at)
		for _, class in { "ChatWindowConfiguration", "ChatInputBarConfiguration" } do
			local config = service:FindFirstChildOfClass(class)
			if config and config.Enabled then
				local d, size = at - config.AbsolutePosition, config.AbsoluteSize
				if d.X >= 0 and d.Y >= 0 and d.X < size.X and d.Y < size.Y then
					return true
				end
			end
		end
		return false
	end
	-- The mouse left a place: the chat window fades from then on if it was there.
	function host.mouseLeaves(player, world, from)
		if from and within(world:GetService("TextChatService"), from) then
			stateOf(player).used = host.clock()
		end
	end
	-- A key that Roblox's own interface answers. Tab opens and closes the player list, and
	-- the key above it the backpack.
	function host.coreKey(player, key)
		local s = stateOf(player)
		if key == Enum.KeyCode.Tab then
			s.list = not s.list
		elseif key == Enum.KeyCode.Backquote then
			s.pack = not s.pack
		end
	end

	-- Whether a place on the screen is on a button or window of Roblox's own, which
	-- virtual input cannot reach. The chat's window counts even once it has faded.
	function host.coreAt(player, at)
		local world = worldOf(player)
		if not world then
			return false
		end
		local starter = world:GetService("StarterGui")
		local whole, safe = host.insetArea(Enum.ScreenInsets.None), host.insetArea(Enum.ScreenInsets.DeviceSafeInsets)
		local x, y = at.X - (safe.Min.X - whole.Min.X), at.Y
		local chat = starter:GetCoreGuiEnabled(Type.Chat)
		if (Vector2.new(x, y) - Vector2.new(38, 34)).Magnitude < 22 then
			return true
		elseif y >= 12 and y < 56 and x >= 68 and x < (if chat then 164 else 120) then
			return true
		elseif chat and host.chatActive(starter) and within(world:GetService("TextChatService"), at + whole.Min) then
			return true
		elseif starter:GetCoreGuiEnabled(Type.Backpack) then
			local input = world:GetService("UserInputService")
			local most = if input.TouchEnabled and not input.KeyboardEnabled and safe.Width <= 1024 then 3 else 10
			local n = math.min(#host.hotbar(world:GetService("Players").LocalPlayer), most)
			local from = x - (safe.Width / 2 - (65 * n - 5) / 2)
			local top = whole.Height - 65
			return n > 0 and from >= 0 and from < 65 * n - 5 and from % 65 < 60 and y >= top and y < top + 60
		end
		return false
	end
	-- Keys that Roblox's own interface keeps to itself, as Studio's virtual input says.
	local KEPT = { Escape = 1, Tab = 1, F7 = 1, F9 = 1, ButtonStart = 1, Thumbstick1 = 1, ButtonB = 1, DPadUp = 1 }
	local NUMBERS = { "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Zero" }
	function host.coreKeeps(player, key)
		if KEPT[key.Name] then
			return true
		end
		local slot = table.find(NUMBERS, key.Name)
		local world = slot and worldOf(player)
		if not world or not world:GetService("StarterGui"):GetCoreGuiEnabled(Type.Backpack) then
			return false
		end
		return host.hotbar(world:GetService("Players").LocalPlayer)[slot] ~= nil
	end

	-- Objects, placed in units from the screen's corner or their parent's.
	local function make(class, parent, x, y, w, h, set)
		local o = Instance.new(class)
		o.Position, o.Size = UDim2.fromOffset(x, y), UDim2.fromOffset(w, h)
		o.BorderSizePixel, o.BackgroundTransparency = 0, 1
		for k, v in set or {} do
			o[k] = v
		end
		o.Parent = parent
		return o
	end
	local function box(parent, x, y, w, h, color, clear, round)
		local o = make("Frame", parent, x, y, w, h, { BackgroundColor3 = color, BackgroundTransparency = clear or 0 })
		if round then
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, round)
			corner.Parent = o
		end
		return o
	end
	local function outline(o, color, thick, clear)
		local s = Instance.new("UIStroke")
		s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		s.Color, s.Thickness, s.Transparency = color, thick, clear or 0
		s.Parent = o
	end
	local function words(parent, text, x, y, w, h, font, size, color, set)
		local all = {
			Text = text,
			FontFace = font,
			TextSize = size,
			TextColor3 = color,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}
		for k, v in set or {} do
			all[k] = v
		end
		return make("TextLabel", parent, x, y, w, h, all)
	end
	local LEFT = { TextXAlignment = Enum.TextXAlignment.Left }
	-- A line between two points.
	local function line(parent, a, b, thick, color)
		local d, mid = b - a, (a + b) / 2
		local long = d.Magnitude + thick
		local o = box(parent, mid.X - long / 2, mid.Y - thick / 2, long, thick, color, 0, thick / 2)
		o.Rotation = math.deg(math.atan2(d.Y, d.X))
	end

	-- The icons are drawn in tenths of a unit: an offset is a whole number.
	local function icons(root)
		local o = make("Frame", root, 0, 0, 0, 0)
		local scale = Instance.new("UIScale")
		scale.Scale = 0.1
		scale.Parent = o
		return o
	end
	local function topBar(root, starter, s)
		box(root, 16, 12, 44, 44, PANEL, 0.08, 22)
		local chat = starter:GetCoreGuiEnabled(Type.Chat)
		box(root, 68, 12, if chat then 96 else 52, 44, PANEL, 0.08, 22)
		local on = icons(root)
		box(on, 303, 266, 159, 159, SOFT).Rotation = 15
		box(on, 361, 324, 43, 43, PANEL).Rotation = 15
		for i = 0, 2 do
			box(on, 835, 274 + 61 * i, 215, 16, ICON, 0, 8)
		end
		if not chat then
			return
		end
		local open = host.chatActive(starter)
		local marks = if open then PANEL else ICON
		if open then
			box(on, 1275, 251, 215, 150, ICON, 0, 15)
			box(on, 1346, 360, 72, 72, ICON, 0, 8).Rotation = 45
		else
			outline(box(on, 1291, 267, 183, 122, PANEL, 1, 5), ICON, 15)
			box(on, 1351, 385, 62, 30, PANEL)
			line(on, Vector2.new(1345, 397), Vector2.new(1382, 434), 15, ICON)
			line(on, Vector2.new(1420, 397), Vector2.new(1382, 434), 15, ICON)
		end
		box(on, 1335, 304, 95, 15, marks, 0, 7)
		box(on, 1355, 336, 52, 15, marks, 0, 7)
		if s.missed > 0 and not open then
			local text = if s.missed > 99 then "99+" else tostring(s.missed)
			local w = 105 + 55 * #text
			local middle = if #text == 1 then 148 else 151
			box(on, 10 * middle - w // 2, 205, w, 155, Color3.fromRGB(51, 95, 255), 0, 78)
			words(root, text, middle - 15, 20, 30, 16, BOLD, 14, ICON)
		end
	end

	-- A number in few letters, cut rather than rounded: 1,250, 12.3K, 1.2M.
	local function short(v)
		if type(v) == "boolean" then
			return if v then "1" else "0"
		elseif type(v) ~= "number" then
			return tostring(v)
		end
		local function grouped(n)
			local text, k = string.format("%d", n), 1
			while k > 0 do
				text, k = string.gsub(text, "^(%d+)(%d%d%d)", "%1,%2")
			end
			return text
		end
		local size, sign = math.abs(v), if v < 0 then "-" else ""
		local plain = string.format("%.14g", v)
		if size >= 2 ^ 63 or size ~= size or string.find(plain, "e-", 1, true) then
			return plain
		elseif size % 1 == 0 and size < 1e6 then
			return sign .. grouped(size)
		elseif #plain <= 6 and size < 1000 then
			return plain
		end
		local letter = ""
		for _, unit in { { 1e9, "B" }, { 1e6, "M" }, { 1e3, "K" } } do
			if size >= unit[1] then
				size, letter = size / unit[1], unit[2]
				break
			end
		end
		if size >= 100 then
			return sign .. grouped(math.floor(size)) .. letter
		end
		return sign .. string.format("%.14g", math.floor(size * 10 + 1e-9) / 10) .. letter
	end
	local function statsOf(player)
		local folder = player:FindFirstChild("leaderstats")
		local out = {}
		for i, o in if folder then folder:GetChildren() else {} do
			if o:IsA("ValueBase") and not o:IsA("ObjectValue") then
				local primary, order = o:FindFirstChild("IsPrimary"), o:FindFirstChild("Priority")
				table.insert(out, {
					name = o.Name,
					value = o.Value,
					first = primary ~= nil and primary:IsA("ValueBase") and primary.Value ~= false,
					order = if order and order:IsA("ValueBase") and type(order.Value) == "number" then order.Value else 0,
					i = i,
				})
			end
		end
		table.sort(out, function(a, b)
			if a.first ~= b.first then
				return a.first
			elseif a.order ~= b.order then
				return a.order > b.order
			end
			return a.i < b.i
		end)
		return out
	end
	local GRAY = Color3.fromRGB(188, 190, 200)
	local function playerList(root, world, view)
		local stats, values, seen = {}, {}, {}
		local all = world:GetService("Players"):GetPlayers()
		for _, p in all do
			values[p] = {}
			for _, stat in statsOf(p) do
				values[p][stat.name] = stat.value
				if not seen[stat.name] and #stats < 4 then
					seen[stat.name] = true
					table.insert(stats, stat.name)
				end
			end
		end
		local main = stats[1]
		table.sort(all, function(a, b)
			local x, y = main and values[a][main], main and values[b][main]
			if type(x) == "number" and type(y) == "number" and x ~= y then
				return x > y
			elseif (type(x) == "number") ~= (type(y) == "number") then
				return type(x) == "number"
			end
			return string.lower(a.Name) < string.lower(b.Name)
		end)
		local groups = {}
		local teams = world:FindService("Teams")
		for _, t in if teams then teams:GetTeams() else {} do
			table.insert(groups, { name = t.Name, color = t.TeamColor.Color, team = t, players = {} })
		end
		local rest = { name = "Neutral", color = BrickColor.new("White").Color, players = {} }
		for _, p in all do
			local home = rest
			for _, g in groups do
				if not p.Neutral and p.Team == g.team then
					home = g
				end
			end
			table.insert(home.players, p)
		end
		if #groups == 0 then
			rest.name = nil
			table.insert(groups, rest)
		elseif #rest.players > 0 then
			table.insert(groups, rest)
		end
		local n = #stats
		local w = 165 + 77 * n
		local top = if n > 0 then 38 else 18
		local h = top
		for _, g in groups do
			h += (if g.name then 24 else 0) + 40 * #g.players
		end
		h = math.min(h + 6, view.Y - 62 - 80)
		local panel = box(root, view.X - 5 - w, 62, w, h, Color3.fromRGB(19, 19, 21), 0.3, 8)
		local cross = icons(panel)
		line(cross, Vector2.new(70, 65), Vector2.new(155, 150), 12, WHITE)
		line(cross, Vector2.new(155, 65), Vector2.new(70, 150), 12, WHITE)
		local rows = make("Frame", panel, 0, top, w, h - top, { ClipsDescendants = true })
		local function cells(parent, y, high, size, color, font, of)
			for k, name in stats do
				local middle = w - 49 - 2 * (n - 1) - 64 * (n - k)
				words(parent, of(name), middle - 32, y, 64, high, font, size, color)
			end
		end
		if n > 0 then
			words(panel, "People", 15, 16, 100, 20, PLAIN, 13, GRAY, LEFT)
			cells(panel, 16, 20, 13, GRAY, PLAIN, function(name)
				return name
			end)
		end
		local y = 0
		for _, g in groups do
			if g.name then
				local c = g.color
				local dark = 0.299 * c.R + 0.587 * c.G + 0.114 * c.B > 0.7
				local color = if dark then Color3.fromRGB(39, 41, 48) else WHITE
				box(rows, 0, y, w - 7, 24, c, 0.5)
				words(rows, g.name, 16, y, 125, 24, PLAIN, 15, color, LEFT)
				cells(rows, y, 24, 15, color, PLAIN, function(name)
					local sum
					for _, p in g.players do
						local v = values[p][name]
						if type(v) == "number" then
							sum = (sum or 0) + v
						end
					end
					return if sum then short(sum) else "-"
				end)
				y += 24
			end
			for _, p in g.players do
				words(rows, p.DisplayName, 40, y, 101, 40, PLAIN, 15, WHITE, LEFT)
				cells(rows, y, 40, 15, WHITE, PLAIN, function(name)
					local v = values[p][name]
					return if v == nil then "-" else short(v)
				end)
				y += 40
			end
		end
	end

	local function tools(root, me, view, s, touch)
		local list = host.hotbar(me)
		local character = me.Character
		local most = if touch and view.X <= 1024 then 3 else 10
		local shown = math.min(#list, most)
		local open = s.pack and #list > 0
		local slot = Color3.fromRGB(32, 32, 32)
		local function draw(parent, tool, x, y, number)
			local held = tool.Parent == character or host.binOn(me) == tool
			local o = box(parent, x, y, 60, 60, if open then Color3.fromRGB(49, 49, 49) else slot, if open then 0 else 0.5)
			if tool.TextureId ~= "" then
				make("ImageLabel", o, 6, 6, 48, 48, { Image = tool.TextureId })
			else
				words(o, tool.Name, 1, 1, 58, 58, SOURCE, 14, WHITE, { TextWrapped = true })
			end
			if number then
				words(o, tostring(number % 10), 2, 0, 10, 9, SOURCE, 14, WHITE, LEFT)
			end
			if held then
				for _, side in { { 0, 0, 60, 6 }, { 0, 54, 60, 6 }, { 0, 6, 6, 48 }, { 54, 6, 6, 48 } } do
					box(o, side[1], side[2], side[3], side[4], Color3.fromRGB(90, 142, 233))
				end
			end
		end
		if open then
			local w = 5 + 65 * most
			local panel = box(root, view.X / 2 - w / 2, view.Y - 70 - 320, w, 320, slot, 0.5)
			local search = box(panel, w - 195, 5, 190, 30, Color3.fromRGB(94, 94, 94), 0.14)
			words(search, "Search", 0, 0, 190, 30, SOURCE, 24, WHITE, LEFT)
			local inside = make("Frame", panel, 0, 40, w, 280, { ClipsDescendants = true })
			for i = most + 1, #list do
				local k = i - most - 1
				draw(inside, list[i], 5 + 65 * (k % most), 65 * (k // most))
			end
		end
		for i = 1, shown do
			draw(root, list[i], view.X / 2 - (65 * shown - 5) / 2 + 65 * (i - 1), view.Y - 65, i)
		end
	end

	-- Red at a tenth, yellow at half and green at eight tenths, each weighed by how near.
	local STOPS =
		{ { 0.1, Color3.fromRGB(255, 28, 0) }, { 0.5, Color3.fromRGB(250, 235, 0) }, { 0.8, Color3.fromRGB(27, 252, 107) } }
	local function health(root, me, view)
		local character = me.Character
		local h = character and character:FindFirstChildOfClass("Humanoid")
		if not h or h.MaxHealth <= 0 or h.Health >= h.MaxHealth then
			return
		end
		local part = math.clamp(h.Health / h.MaxHealth, 0, 1)
		local color
		if part <= STOPS[1][1] then
			color = STOPS[1][2]
		elseif part >= STOPS[3][1] then
			color = STOPS[3][2]
		else
			local sum, r, g, b = 0, 0, 0, 0
			for _, stop in STOPS do
				local d = part - stop[1]
				if d == 0 then
					sum, r, g, b = 1, stop[2].R, stop[2].G, stop[2].B
					break
				end
				local weight = 1 / (d * d)
				sum += weight
				r += weight * stop[2].R
				g += weight * stop[2].G
				b += weight * stop[2].B
			end
			color = Color3.new(r / sum, g / sum, b / sum)
		end
		local bar = box(root, view.X - 16 - 120, 12, 120, 16, Color3.fromRGB(72, 78, 90), 0.2, 8)
		outline(bar, Color3.new(), 3, 0.2)
		if part > 0 then
			box(bar, 0, 0, math.max(16, 120 * part), 16, color, 0, 8)
		end
	end

	local function hex(c)
		return "#" .. c:ToHex()
	end
	local function chatWindow(root, world, view, s, inset)
		local service = world:GetService("TextChatService")
		if service.ChatVersion ~= Enum.ChatVersion.TextChatService then
			return
		end
		local window = service:FindFirstChildOfClass("ChatWindowConfiguration")
		local bar = service:FindFirstChildOfClass("ChatInputBarConfiguration")
		window = if window and window.Enabled then window else nil
		bar = if bar and bar.Enabled then bar else nil
		if not window and not bar then
			return
		end
		local now = host.clock()
		local over = headless.mouseLocation ~= nil and within(service, headless.mouseLocation)
		if bar and bar.IsFocused or over then
			s.used = now
		end
		-- Its back goes 3.5 seconds after it was last in use, and its lines 30 seconds
		-- after that or the last of them.
		local back = math.clamp(1 - (now - s.used - 3.5) / 0.25, 0, 1)
		local lines = math.clamp(1 - (now - math.max(s.used, s.said) - 30) / 0.25, 0, 1)
		local function clear(own)
			return 1 - (1 - own) * back
		end
		local lead = window or bar
		local at, size = lead.AbsolutePosition + inset, lead.AbsoluteSize
		if size.X <= 0 then
			return
		end
		if window and back > 0 then
			local high = if bar then bar.AbsolutePosition.Y + bar.AbsoluteSize.Y - window.AbsolutePosition.Y else size.Y
			box(root, at.X, at.Y - 8, size.X, high + 16, window.BackgroundColor3, clear(window.BackgroundTransparency), 8)
		end
		if window and lines > 0 then
			local area = make("Frame", root, at.X + 8, at.Y, size.X - 16, size.Y, { ClipsDescendants = true })
			local y, wide = 0, size.X - 56
			local made = {}
			for i = #s.lines, 1, -1 do
				local m = s.lines[i]
				local look = m.look or window
				local prefix = m.prefix
				local named = m.look and m.look.PrefixTextProperties
				if prefix ~= "" and named then
					prefix = `<font color="{hex(named.TextColor3)}" size="{named.TextSize}">{prefix}</font>`
				end
				local text = words(
					area,
					if prefix ~= "" then prefix .. " " .. m.text else m.text,
					0,
					0,
					wide,
					0,
					look.FontFace,
					look.TextSize,
					look.TextColor3,
					{
						RichText = true,
						TextWrapped = true,
						TextTruncate = Enum.TextTruncate.None,
						TextXAlignment = Enum.TextXAlignment.Left,
						TextYAlignment = Enum.TextYAlignment.Top,
						TextTransparency = 1 - lines,
						TextStrokeColor3 = look.TextStrokeColor3,
						TextStrokeTransparency = 1 - (1 - look.TextStrokeTransparency) * lines,
					}
				)
				local high = host.textExtent(text, wide, 1e5).Y
				text.Size = UDim2.fromOffset(wide, high)
				table.insert(made, { o = text, high = high })
				y += high
				if y > size.Y then
					break
				end
			end
			-- The newest line is at the bottom once they fill the window.
			local from = math.min(0, size.Y - y)
			if over and y > size.Y then
				local high = size.Y * size.Y / y
				box(root, at.X + size.X - 16, at.Y + size.Y - 4 - high, 8, high, Color3.fromRGB(181, 187, 222), 0.5, 4)
			end
			for i = #made, 1, -1 do
				made[i].o.Position = UDim2.fromOffset(0, from)
				from += made[i].high
			end
		end
		if bar and back > 0 then
			local p = bar.AbsolutePosition + inset
			local w, h = bar.AbsoluteSize.X, bar.AbsoluteSize.Y - (if window then 8 else 0) - 1
			local y = p.Y + if window then 8 else 0
			local field = box(root, p.X, y, w, h, bar.BackgroundColor3, clear(bar.BackgroundTransparency), h / 2)
			outline(field, Color3.fromRGB(181, 194, 228), 1, clear(0.867))
			if not bar.IsFocused then
				words(
					field,
					"To chat click here or press / key",
					22,
					0,
					w - 64,
					h,
					bar.FontFace,
					bar.TextSize,
					bar.PlaceholderColor3,
					{ TextXAlignment = Enum.TextXAlignment.Left, TextTransparency = 1 - 0.5 * back }
				)
			end
			-- The microphone, and the three dots at the window's corner.
			local on = icons(root)
			local faint = 1 - back
			local x, mid = (p.X + w) * 10 - 5, (y + h // 2) * 10
			outline(box(on, x - 227, mid - 78, 72, 94, ICON, 1, 36), ICON, 13, faint)
			local cup = make("Frame", on, x - 260, mid - 5, 140, 78, { ClipsDescendants = true })
			outline(box(cup, 12, -52, 114, 114, ICON, 1, 57), ICON, 13, faint)
			box(on, x - 197, mid + 60, 13, 36, ICON, faint)
			box(on, x - 229, mid + 87, 77, 13, ICON, faint, 6)
			if window then
				for i = 0, 2 do
					box(on, (at.X + size.X) * 10 - 305 + 55 * i, (at.Y + 15) * 10 + 1 + 2 * i, 25, 25, SOFT, faint).Rotation = 15
				end
			end
		end
	end

	-- What Roblox shows over a player's screen, as a ScreenGui's worth of objects, or nil.
	function host.coreInterface(player, world, view)
		local me = world:GetService("Players").LocalPlayer
		local starter = world:GetService("StarterGui")
		local input = world:GetService("UserInputService")
		local touch = input.TouchEnabled and not input.KeyboardEnabled
		local s = stateOf(player)
		local gui = Instance.new("ScreenGui")
		gui.ScreenInsets = Enum.ScreenInsets.None
		gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		-- Everything keeps clear of a notch at the sides, but not of the screen's bottom.
		local whole, safe = host.insetArea(Enum.ScreenInsets.None), host.insetArea(Enum.ScreenInsets.DeviceSafeInsets)
		local root = make("Frame", gui, safe.Min.X - whole.Min.X, 0, 0, 0)
		view = Vector2.new(safe.Width, view.Y)
		if starter:GetCoreGuiEnabled(Type.Chat) and host.chatActive(starter) then
			chatWindow(root, world, view, s, Vector2.new(-safe.Min.X, -whole.Min.Y))
		end
		if starter:GetCoreGuiEnabled(Type.Backpack) then
			tools(root, me, view, s, touch)
		end
		if starter:GetCoreGuiEnabled(Type.PlayerList) and s.list and not touch then
			playerList(root, world, view)
		end
		if starter:GetCoreGuiEnabled(Type.Health) then
			health(root, me, view)
		end
		topBar(root, starter, s)
		return gui
	end
end
