-- Text chat: what a message is on its way, as a client sees it, for `chats.client.luau`.
local P, TCS = game:GetService("Players"), game:GetService("TextChatService")
local ev = Instance.new("RemoteFunction") ev.Name = "Do" ev.Parent = game.ReplicatedStorage
local log, answer, asked = {}, true, 0
local function hook(ch) ch.ShouldDeliverCallback = function(m, s) asked += 1 table.insert(log, `D [{m.PrefixText}] [{m.Text}] {m.Status.Name} [{m.Metadata}] {m.TextSource ~= nil} {m.TextChannel and m.TextChannel.Name}`) if answer == "error" then error("oops") end return answer end end
for _, d in { { "Sink", "/sink", false }, { "Pass", "/pass", true } } do
	local c = Instance.new("TextChatCommand") c.Name, c.PrimaryAlias, c.DeliverMessage = d[1], d[2], d[3] c.Parent = TCS
	c.Triggered:Connect(function(s, t) table.insert(log, `T {d[1]} [{t}] {s.ClassName}`) end)
end
local mine
local function channel() if mine then mine:Destroy() end mine = Instance.new("TextChannel") mine.Name = "Mine" hook(mine) mine.Parent = TCS end
channel()
task.spawn(function() hook(TCS:WaitForChild("TextChannels"):WaitForChild("RBXGeneral")) end)
local function heard(p) p.Chatted:Connect(function(s, r) table.insert(log, `C [{s}] {r}`) end) end
P.PlayerAdded:Connect(heard) for _, p in P:GetPlayers() do heard(p) end
local over
ev.OnServerInvoke = function(p, what, a, b)
	local Teams = game:GetService("Teams")
	if what == "team" then local t = Instance.new("Team") t.Name, t.TeamColor, t.AutoAssignable = a, BrickColor.new(b), false t.Parent = Teams
	elseif what == "join" then p.Team = if a then Teams[a] else nil p.Neutral = a == nil
	elseif what == "add" then mine:AddUserAsync(p.UserId)
	elseif what == "log" then local l = table.concat(log, " | ") table.clear(log) return l
	elseif what == "channels" then local o = {} for _, c in TCS.TextChannels:GetChildren() do table.insert(o, c.Name) end table.sort(o) return table.concat(o, " ")
	elseif what == "answer" then answer = a asked = 0
	elseif what == "count" then return asked
	elseif what == "reset" then p.Team = nil p.Neutral = true Teams:ClearAllChildren() channel() answer = true
	elseif what == "done" then over = a end
end
while not over do task.wait(0.1) end
for _, line in string.split(over, "\n") do table.insert(out, line) end
