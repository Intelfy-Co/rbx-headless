-- Speaks for `chats.luau`, in a LocalScript: what a client sees of its chat.
local me = game:GetService("Players").LocalPlayer
local TCS, SG = game:GetService("TextChatService"), game:GetService("StarterGui")
local go = game.ReplicatedStorage:WaitForChild("Do")
local out, section, logged = {}, "", false
local function add(line) table.insert(out, section .. line) end
-- The player's name and the color it picks are left out.
local own
local function text(s)
	s = string.gsub(string.gsub(s, me.DisplayName, "ME"), me.Name, "ME")
	return (if own then string.gsub(s, own, "#NAME") else s)
end
local function about(m) return `[{text(m.PrefixText)}] [{text(m.Text)}] {if m.TextSource then "source" else "none"} {if m.TextChannel then m.TextChannel.Name else "-"} {m.Status.Name} [{m.Metadata}] {m.ChatWindowMessageProperties ~= nil}` end
local rows = {}
TCS.MessageReceived:Connect(function(m) table.insert(rows, "R " .. about(m)) end)
TCS.SendingMessage:Connect(function(m) table.insert(rows, "S " .. about(m)) end)
local function case(name, fn, wait)
	rows = {}
	go:InvokeServer("log")
	local ok, e, over = true, nil, false
	task.spawn(function() ok, e = pcall(fn) over = true end)
	task.wait(wait or 0.7)
	if not over then table.insert(rows, "still waiting") end
	local l = go:InvokeServer("log")
	if logged and l ~= "" then table.insert(rows, text(l)) end
	add(name .. " = " .. (if ok then "" else "ERR " .. text(tostring(e)) .. " ") .. (string.gsub(table.concat(rows, " | "), "\n", "\\n")))
end
local general = TCS:WaitForChild("TextChannels"):WaitForChild("RBXGeneral")
task.wait(5)
do
	local m = general:SendAsync("First")
	own = string.match(m.PrefixText, "#%x%x%x%x%x%x")
end
local function part(name, logs, wait, fn)
	task.wait(wait)
	go:InvokeServer("reset") TCS.OnIncomingMessage = nil TCS.OnChatWindowAdded = nil
	task.wait(1)
	section, logged = name .. ", ", logs
	fn()
end
part("words", false, 0, function()
	local ch = TCS:WaitForChild("TextChannels"):WaitForChild("RBXGeneral")
	local sys = TCS.TextChannels:FindFirstChild("RBXSystem")
	case("neutral", function() ch:SendAsync("Hi") end)
	case("system", function() ch:DisplaySystemMessage("Sys") end)
	case("system with metadata", function() ch:DisplaySystemMessage("Sys", "Meta") end)
	case("system channel", function() sys:DisplaySystemMessage("Sys") end)
	case("own channel", function() go:InvokeServer("add") local c = TCS:WaitForChild("Mine") task.wait(0.5) c:SendAsync("Mine") end)
	go:InvokeServer("team", "Red team", "Bright red")
	case("join a team", function() go:InvokeServer("join", "Red team") end)
	case("on a team", function() ch:SendAsync("Hi") end)
	case("on a team, own channel", function() TCS.Mine:SendAsync("Mine") end)
	case("leave the team", function() go:InvokeServer("join") end)
	local function hook(m) table.insert(rows, "I " .. about(m)) return nil end
	TCS.OnIncomingMessage = hook
	case("incoming", function() ch:SendAsync("Hi") end)
	case("incoming, system", function() ch:DisplaySystemMessage("Sys") end)
	TCS.OnIncomingMessage = function(m) hook(m) local p = Instance.new("TextChatMessageProperties") p.PrefixText = "<b>X</b> " .. m.PrefixText return p end
	case("incoming, changed", function() ch:SendAsync("Hi") end)
	case("incoming, changed, system", function() ch:DisplaySystemMessage("Sys") end)
	TCS.OnIncomingMessage = function(m) hook(m) return Instance.new("TextChatMessageProperties") end
	case("incoming, empty properties", function() ch:SendAsync("Hi") end)
	TCS.OnIncomingMessage = nil
	TCS.OnChatWindowAdded = function(m) table.insert(rows, "W " .. about(m)) return nil end
	case("window", function() ch:SendAsync("Hi") end)
	TCS.OnChatWindowAdded = function(m) table.insert(rows, "W " .. about(m)) return TCS.ChatWindowConfiguration:DeriveNewMessageProperties() end
	case("window, properties", function() ch:SendAsync("Hi") end)
	TCS.OnChatWindowAdded = function(m) table.insert(rows, "W " .. about(m)) local p = TCS.ChatWindowConfiguration:DeriveNewMessageProperties() p.PrefixTextProperties = TCS.ChatWindowConfiguration:DeriveNewMessageProperties() return p end
	case("window, prefix properties", function() ch:SendAsync("Hi") end)
	TCS.OnChatWindowAdded = nil
	case("markup in the text", function() ch:SendAsync("<b>Hi</b> & all") end)
end)
part("signs", true, 31, function()
	local ch = general
	local function send(c, ...) local m = c:SendAsync(...) table.insert(rows, "= " .. about(m)) end
	local function say(name, ...) local a = { ... } case(name, function() send(ch, table.unpack(a)) end, 2.6) end
	add("channels = " .. go:InvokeServer("channels"))
	say("plain", "Hi")
	say("signs", "a & b < c > d")
	say("quotes", "\"q\" 'a' `b`")
	say("entity", "&amp; &lt;")
	say("spaces", "  two  spaces  ")
	say("line", "one\ntwo")
	say("empty", "")
	say("blank", "   ")
	say("metadata", "Hi", "Some <b>")
	say("200", string.rep("x", 200))
	say("201", string.rep("y", 201))
	say("emote", "/e dance")
	say("unknown command", "/nothing here")
	go:InvokeServer("add") local mine = TCS:WaitForChild("Mine") task.wait(3)
	case("signs in an own channel", function() send(mine, "a & <b>b</b>") end, 2.6)
	go:InvokeServer("team", "Red team", "Bright red") go:InvokeServer("join", "Red team") task.wait(1)
	add("channels with teams = " .. go:InvokeServer("channels"))
	for _, c in TCS.TextChannels:GetChildren() do if string.find(c.Name, "Team") then case("team channel", function() send(c, "Hi <team>") end, 2.6) end end
	go:InvokeServer("join")
end)
part("flood", true, 14, function()
	local ch = general
	go:InvokeServer("add") local mine = TCS:WaitForChild("Mine")
	local got = {}
	local function flood(name, chans, times)
		task.wait(17)
		local t0, log = os.clock(), {}
		local c = TCS.MessageReceived:Connect(function(m) if m.TextSource then table.insert(log, (string.match(m.Text, "%d+") or "?") .. (if m.Status.Name == "Success" then "" else "!")) end end)
		for i, t in times do
			while os.clock() - t0 < t do task.wait() end
			task.spawn(function() chans[(i - 1) % #chans + 1]:SendAsync("n" .. i) end)
		end
		task.wait(1.5) c:Disconnect()
		add(name .. " = " .. table.concat(log, " ")) 
	end
	local function every(n, gap, from) local l = {} for i = 1, n do l[i] = (from or 0) + (i - 1) * gap end return l end
	flood("two channels, 0.2 s apart", { ch, mine }, every(20, 0.2))
	flood("after a burst", { ch }, { 0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 5, 10, 14, 14.5, 15.2, 15.3, 15.4, 15.5, 15.6, 15.7, 15.8, 15.9 })
	task.wait(17)
	local function follow(name, c, str)
		local r
		local rec
		local con = TCS.MessageReceived:Connect(function(m) if m.TextSource then rec = m end end)
		local t0, back = os.clock(), nil
		task.spawn(function() r = c:SendAsync(str) back = os.clock() - t0 end)
		task.wait(1) con:Disconnect()
		add(name .. " = " .. (if r then "returned " .. (if back < 0.005 then "at once" else "later") .. " " .. r.Status.Name .. " " .. tostring(r == rec) .. " " .. tostring(rec and r.MessageId == rec.MessageId) .. " " .. tostring(rec and r.Timestamp == rec.Timestamp) else "not returned") .. " " .. (if rec then rec.Status.Name .. " " .. #rec.Text .. " [" .. string.gsub(string.gsub(string.sub(rec.Text, 1, 40), "\n", "\\n"), "\t", "\\t") .. "]" else "not received"))
		
	end
	follow("hi", ch, "Hi")
	follow("tabs", ch, "\ta\tb\t")
	follow("lines", ch, "a\n\n\nb\r\nc")
	follow("201 letters", mine, string.rep("y", 201))
	follow("199 letters and spaces around", mine, " " .. string.rep("y", 199) .. "  ")
	follow("100 signs", mine, string.rep("&", 100))
	follow("201 accents", mine, string.rep("\u{e9}", 201))
	follow("101 accents", ch, string.rep("\u{e9}", 101))
	task.wait(10)
	follow("emote", ch, "/e dance")
	follow("console", ch, "/version")
	follow("clear", ch, "/clear")
	follow("not a member", TCS.TextChannels.RBXSystem, "Hi")
	case("system, signs", function() ch:DisplaySystemMessage("a & <b>b</b>  ") end)
	case("system channel, signs", function() TCS.TextChannels.RBXSystem:DisplaySystemMessage("a & <b>b</b>", "M") end)
end)
part("commands", true, 31, function()
	local ch = general
	for _, n in { "Sink", "Pass" } do TCS:WaitForChild(n).Triggered:Connect(function(s, t) table.insert(rows, `TC {n} [{t}]`) end) end
	me.Chatted:Connect(function(t) table.insert(rows, `CC [{text(t)}]`) end)
	go:InvokeServer("add") local mine = TCS:WaitForChild("Mine")
	local function send(c, ...) local m = c:SendAsync(...) table.insert(rows, "= " .. about(m)) end
	local function say(name, c, ...) local a = { ... } case(name, function() send(c, table.unpack(a)) end, 1.5) end
	say("too long", ch, string.rep("&", 60))
	say("too long, own channel", mine, string.rep("&", 60))
	say("no source", TCS.TextChannels.RBXSystem, "Hi")
	say("long metadata", ch, "Hi", string.rep("m", 201))
	say("metadata of 200", ch, "Hi", string.rep("m", 200))
	say("sinking command", ch, "/sink a & b")
	say("delivering command", ch, "/pass a & b")
	say("a space first", ch, "  /sink x")
	say("wave", ch, "/e wave")
	say("help", ch, "/help")
	say("mute nobody", ch, "/mute Nobody")
	say("whisper nobody", ch, "/w Nobody hi")
	say("team without a team", ch, "/t hi")
	go:InvokeServer("team", "Red team", "Bright red") go:InvokeServer("team", "Yellow", "New Yeller")
	case("join", function() go:InvokeServer("join", "Red team") end, 2)
	case("switch", function() go:InvokeServer("join", "Yellow") end, 2)
	say("on yellow", ch, "Hi")
	say("team message", ch, "/t hi there")
	case("leave", function() go:InvokeServer("join") end, 2)
	for _, k in { "OnIncomingMessage" } do add("reading the callback = " .. text(tostring(select(2, pcall(function() return (ch :: any)[k] end))))) end
end)
part("answers", true, 16, function()
	local ch = general
	do local l = {} for _, o in TCS:GetDescendants() do local x = "" if o:IsA("TextSource") then x = " " .. tostring(o.CanSend) elseif o:IsA("TextChatCommand") then x = ` {o.PrimaryAlias} {o.SecondaryAlias} {o.MatchMode.Name} {o.DeliverMessage}` end if o:IsA("TextSource") or o:IsA("TextChatCommand") or o:IsA("TextChannel") then table.insert(l, text(o:GetFullName()) .. x) end end table.sort(l) add("tree = " .. table.concat(l, "; ")) end
	for _, c in { "/mute", "/mute ME", "/mute @ME", "/mute  Two Words ", "/unmute Nobody", "/unmute ME", "/unmute", "/w", "/w ME hi", "/w Nobody", "/online", "/version", "/console", "/t", "/?", "/e", "/cls" } do
		case((string.gsub(c, "  ", " _")), function() ch:SendAsync((string.gsub(c, "ME", me.Name))) end, 1)
	end
	task.wait(31)
	local function flood(name, fn, n)
		local log = {}
		local c = TCS.MessageReceived:Connect(function(m) if m.TextSource then table.insert(log, m.Text .. (if m.Status.Name == "Success" then "" else "!" .. m.Status.Name)) end end)
		for i = 1, n do task.spawn(fn, i) task.wait(0.1) end
		for i = 1, 11 do task.spawn(function() ch:SendAsync("n" .. i) end) task.wait(0.1) end
		task.wait(1.5) c:Disconnect() add(name .. " = " .. table.concat(log, " "))
	end
	TCS.OnIncomingMessage = function(m) if m.TextSource then local p = Instance.new("TextChatMessageProperties") p.Text = "changed" p.PrefixText = "" return p end end
	case("changed text", function() ch:SendAsync("Hi") end, 2)
	TCS.OnIncomingMessage = function(m) if m.TextSource then local p = TCS.ChatWindowConfiguration:DeriveNewMessageProperties() p.Text = "derived" return p end end
	case("derived properties from OnIncomingMessage", function() ch:SendAsync("Hi") end, 2)
	TCS.OnIncomingMessage = nil
	TCS.OnChatWindowAdded = function(m) local p = TCS.ChatWindowConfiguration:DeriveNewMessageProperties() p.Text = "window" p.PrefixText = "wp" return p end
	case("window text", function() ch:SendAsync("Hi") end, 2)
	case("window text, system", function() TCS.TextChannels.RBXSystem:DisplaySystemMessage("Sys") end, 2)
	TCS.OnChatWindowAdded = nil
	case("system error", function() TCS.TextChannels.RBXSystem:DisplaySystemMessage("Sys", "Error") end, 1)
	case("system error 2", function() TCS.TextChannels.RBXSystem:DisplaySystemMessage("Sys", "My.Error.Thing") end, 1)
	case("system error 3", function() TCS.TextChannels.RBXSystem:DisplaySystemMessage("Sys", "Roblox.Thing.Error") end, 1)
	flood("after 3 too long", function() ch:SendAsync(string.rep("x", 201)) end, 3)
end)
part("delivery", false, 31, function()
	local ch = general
	for _, a in { "nil", false, true, 0, "x", "error" } do
		case("answer " .. tostring(a), function() go:InvokeServer("answer", if a == "nil" then nil else a) ch:SendAsync("Hi") task.wait(1) table.insert(rows, "asked " .. go:InvokeServer("count")) end, 2)
	end
end)
part("callbacks", true, 16, function()
	local ch = general
	go:InvokeServer("add") local mine = TCS:WaitForChild("Mine")
	mine.OnIncomingMessage = function(m) table.insert(rows, "IC " .. about(m)) end
	case("system in own channel", function() mine:DisplaySystemMessage("Sys", "M") end)
	TCS.TextChannels.RBXSystem.OnIncomingMessage = function(m) table.insert(rows, "IS " .. about(m)) end
	case("system channel with a callback", function() TCS.TextChannels.RBXSystem:DisplaySystemMessage("Sys", "M") end)
	ch.OnIncomingMessage = function(m) table.insert(rows, "IC " .. about(m)) end
	TCS.OnIncomingMessage = function(m) table.insert(rows, "I " .. about(m)) end
	ch.MessageReceived:Connect(function(m) table.insert(rows, "RC " .. about(m)) end)
	case("both callbacks", function() ch:SendAsync("Hi") end, 2)
end)
go:InvokeServer("done", table.concat(out, "\n"))
