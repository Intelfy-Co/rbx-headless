-- What a kick does, in order, and what still works with a player on its way out.
local Players, Teams, CS = game:GetService("Players"), game:GetService("Teams"), game:GetService("CollectionService")
local p = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
local ch = p.Character or p.CharacterAdded:Wait()
local h = ch:WaitForChild("Humanoid")
task.wait(1)
local team = Instance.new("Team") team.Name = "Red" team.Parent = Teams p.Team = team
local tool = Instance.new("Tool") tool.Name = "Sword" tool.RequiresHandle = false tool.Parent = p.Backpack h:EquipTool(tool)
local spare = Instance.new("Tool") spare.Name = "Spare" spare.RequiresHandle = false spare.Parent = p.Backpack
local seat = Instance.new("Seat") seat.Anchored = true seat.Position = Vector3.new(0, 50, 0) seat.Parent = workspace
local stats = Instance.new("Folder") stats.Name = "leaderstats" stats.Parent = p
local coins = Instance.new("IntValue") coins.Name = "Coins" coins.Parent = stats
local mine = Instance.new("Part") mine.Name = "Mine" mine.Position = Vector3.new(300, 52, 0) mine.Parent = workspace
local slab = Instance.new("Part") slab.Name = "Slab" slab.Size = Vector3.new(20, 2, 20) slab.Position = Vector3.new(300, 50, 0) slab.Anchored = true slab.Parent = workspace
local remote, call = Instance.new("RemoteEvent"), Instance.new("RemoteFunction")
remote.Parent, call.Parent = game.ReplicatedStorage, game.ReplicatedStorage
CS:AddTag(ch, "Alive") CS:AddTag(p, "Gamer")
seat:Sit(h)
task.wait(1)
-- What the player's own avatar or interface holds is left out.
local known = { PlayerGui = true, StarterGear = true, Backpack = true, Spare = true, Sword = true, leaderstats = true, Coins = true, SeatWeld = true, Mine = true, Red = true }
local list, t0 = {}, nil
local function name(o)
	if o == nil then return "nil" elseif o == p then return "player" elseif o == ch then return "character" end
	return o.Name
end
local function state()
	return `player in {name(p.Parent)}, {name(p.Character)} in {name(ch.Parent)}, listed {#Players:GetPlayers()}, team {name(p.Team)}, health {h.Health}, tool {name(ch:FindFirstChildOfClass("Tool"))}, seat {name(h.SeatPart)}`
end
local function on(event, label, brief)
	event:Connect(function(...)
		local a = table.pack(...)
		for i = 1, a.n do
			if typeof(a[i]) == "Instance" and a[i] ~= p and a[i] ~= ch and a[i] ~= Players and a[i] ~= workspace and not known[a[i].Name] then return end
			a[i] = if typeof(a[i]) == "Instance" then name(a[i]) else tostring(a[i])
		end
		table.insert(list, `{label}({table.concat(a, ",")})` .. if brief then "" else ": " .. state())
	end)
end
on(Players.PlayerRemoving, "PlayerRemoving")
on(Players.ChildRemoved, "Players.ChildRemoved") on(Players.DescendantRemoving, "Players.DescendantRemoving", true)
on(p.CharacterRemoving, "CharacterRemoving") on(p.CharacterAdded, "CharacterAdded")
on(p.AncestryChanged, "player.AncestryChanged") on(p.Destroying, "player.Destroying") on(p.ChildRemoved, "player.ChildRemoved", true)
for _, key in { "Character", "Team", "TeamColor", "Neutral", "Parent" } do on(p:GetPropertyChangedSignal(key), key .. " changed") end
on(team.PlayerRemoved, "team.PlayerRemoved")
on(ch.AncestryChanged, "character.AncestryChanged") on(ch.Destroying, "character.Destroying")
on(h.Died, "Died") on(h.HealthChanged, "HealthChanged")
on(tool.Unequipped, "Unequipped") on(tool.AncestryChanged, "tool.AncestryChanged") on(tool.Destroying, "tool.Destroying", true)
on(spare.AncestryChanged, "spare.AncestryChanged") on(spare.Destroying, "spare.Destroying", true)
on(coins.Destroying, "coins.Destroying", true) on(coins.AncestryChanged, "coins.AncestryChanged", true)
on(seat:GetPropertyChangedSignal("Occupant"), "Occupant changed") on(seat.ChildRemoved, "seat.ChildRemoved", true)
on(workspace.ChildRemoved, "workspace.ChildRemoved")
on(CS:GetInstanceRemovedSignal("Alive"), "Alive removed") on(CS:GetInstanceRemovedSignal("Gamer"), "Gamer removed")
-- What still answers, asked in CharacterRemoving, in PlayerRemoving and afterwards.
local function ask(when)
	for _, c in {
		{ "children", function() local n = {} for _, c in p:GetChildren() do if known[c.Name] then table.insert(n, c.Name) end end table.sort(n) return table.concat(n, ",") end },
		{ "found by id", function() return name(Players:GetPlayerByUserId(p.UserId)) end },
		{ "found by character", function() return name(Players:GetPlayerFromCharacter(ch)) end },
		{ "in the team", function() return #team:GetPlayers() end },
		{ "NumPlayers", function() return (Players :: any).NumPlayers end },
		{ "team, color, neutral", function() return name(p.Team), p.TeamColor, p.Neutral end },
		{ "FireClient", function() return remote:FireClient(p, 1) end },
		{ "network owner", function() mine:SetNetworkOwner(p) return name(mine:GetNetworkOwner()) end },
		{ "HasAppearanceLoaded", function() return p:HasAppearanceLoaded() end },
		{ "DistanceFromCharacter", function() return p:DistanceFromCharacter(Vector3.zero) > 0 end },
		{ "set Team", function() p.Team = team return name(p.Team) end },
		{ "set an attribute", function() p:SetAttribute("Level", 6) return p:GetAttribute("Level") end },
	} do
		local r = table.pack(pcall(c[2]))
		for i = 1, r.n do r[i] = (tostring(r[i]):gsub(p.Name, "ME")) end
		P(`{when}: {c[1]}`, table.unpack(r, 1, r.n))
	end
end
p.CharacterRemoving:Connect(function() ask("CharacterRemoving") end)
Players.PlayerRemoving:Connect(function()
	t0 = os.clock()
	ask("PlayerRemoving")
	task.wait() table.insert(list, "after a wait in PlayerRemoving: " .. state())
end)
ch.Destroying:Connect(function() table.insert(list, string.format("%.1f s later", os.clock() - t0)) end)
T("a copy while it plays", function() return name(p:Clone()), p.Archivable end)
p:Kick("bye")
table.insert(list, "Kick returned: " .. state())
task.wait(3)
for i, line in list do P(string.format("event %02d", i), line) end
ask("afterwards")
for _, c in {
	{ "LoadCharacter", function() return p:LoadCharacter() end },
	{ "InvokeClient", function() return call:InvokeClient(p) end },
	{ "Kick", function() return p:Kick("again") end },
	{ "back to Players", function() p.Parent = Players end },
	{ "to the Workspace", function() p.Parent = workspace end },
	{ "Parent = nil", function() p.Parent = nil end },
	{ "Clone", function() return name(p:Clone()) end },
	{ "Character = a model", function() p.Character = Instance.new("Model") return name(p.Character) end },
	{ "the character back", function() ch.Parent = workspace end },
	{ "Destroy", function() p:Destroy() return name(p.Parent) end },
} do
	T(`after it left: {c[1]}`, function()
		local r = table.pack(pcall(c[2]))
		for i = 1, r.n do r[i] = (tostring(r[i]):gsub(p.Name, "ME")) end
		return table.unpack(r, 1, r.n)
	end)
end
