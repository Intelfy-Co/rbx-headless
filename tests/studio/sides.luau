-- What a player's Team, TeamColor and Neutral do to each other, and in which order each says so.
local Players, Teams = game:GetService("Players"), game:GetService("Teams")
local p = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
while not p.Character do task.wait() end
task.wait(1)
local log, made = {}, {}
local function now() return `{if p.Team then p.Team.Name else "none"}/{p.TeamColor.Name}/{p.Neutral}` end
for _, k in { "Team", "TeamColor", "Neutral" } do p:GetPropertyChangedSignal(k):Connect(function() table.insert(log, k .. "=" .. now()) end) end
p.Changed:Connect(function(k) table.insert(log, "." .. k) end)
local function team(name, color, auto)
	local t = Instance.new("Team") t.Name = name t.TeamColor = BrickColor.new(color) t.AutoAssignable = auto or false t.Parent = Teams made[name] = t
	t.PlayerAdded:Connect(function(q) table.insert(log, "+" .. name .. now()) end) t.PlayerRemoved:Connect(function(q) table.insert(log, "-" .. name .. now()) end)
	return t
end
local function counts() local s = {} for n, t in made do table.insert(s, n .. #t:GetPlayers()) end table.sort(s) return table.concat(s, ",") end
local function C(name, fn) log = {} T(name, function() local ok, err = pcall(fn) task.wait(0.2) return `{if ok then "" else tostring(err)} {now()} {counts()}: {table.concat(log, " ")}` end) end
C("start", function() end)
C("teams", function() team("Reds", "Bright red") team("Blues", "Bright blue") end)
C("join", function() p.Team = made.Reds end)
C("other", function() p.Team = made.Blues end)
C("same", function() p.Team = made.Blues end)
C("off", function() p.Team = nil end)
C("back", function() p.Team = made.Blues end)
C("neutral", function() p.Neutral = true end)
C("neutral off", function() p.Neutral = false end)
C("color", function() p.TeamColor = BrickColor.new("Bright red") end)
C("color of none", function() p.TeamColor = BrickColor.new("Lime green") end)
C("color back", function() p.TeamColor = BrickColor.new("Bright red") end)
C("team recolored", function() made.Reds.TeamColor = BrickColor.new("Bright green") end)
C("team recolored back", function() made.Reds.TeamColor = BrickColor.new("Bright red") end)
C("other team takes the color", function() made.Blues.TeamColor = BrickColor.new("Bright red") end)
C("own recolored while two", function() made.Reds.TeamColor = BrickColor.new("Bright green") end)
C("apart", function() made.Blues.TeamColor = BrickColor.new("Bright blue") made.Reds.TeamColor = BrickColor.new("Bright red") end)
C("in reds", function() p.Team = made.Reds end)
C("reds gone", function() made.Reds.Parent = nil end)
C("reds again", function() made.Reds.Parent = Teams end)
C("in reds 2", function() p.Team = made.Reds end)
C("reds destroyed", function() made.Reds:Destroy() made.Reds = nil end)
C("new team of that color", function() team("Reds2", "Bright red") end)
C("neutral then color", function() p.Neutral = true p.TeamColor = BrickColor.new("Bright blue") end)
C("neutral off 2", function() p.Neutral = false end)
C("neutral with team set", function() p.Neutral = true p.Team = made.Blues end)
C("renamed", function() made.Blues.Name = "Azure" end)
C("team outside", function() local t = Instance.new("Team") t.Name = "Out" t.TeamColor = BrickColor.new("Bright orange") p.Team = t end)
C("last", function() p.Team = nil end)
