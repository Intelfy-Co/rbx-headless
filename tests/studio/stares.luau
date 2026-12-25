-- A character of plain blocks, which every place has, for the default camera.
local Players, StarterPlayer = game:GetService("Players"), game:GetService("StarterPlayer")
local ask = Instance.new("RemoteFunction")
ask.Name = "Ask"
local told
local O = Vector3.new(0, 500, 0)
local floor = Instance.new("Part")
floor.Name, floor.Anchored, floor.Size, floor.Position = "Ground", true, Vector3.new(400, 1, 400), O - Vector3.yAxis / 2
floor.Parent = workspace
function ask.OnServerInvoke(p, what, a)
	local character = p.Character
	if what == "tell" then
		told = a
	elseif what == "load" then
		local model = Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType[a])
		model.Name = "StarterCharacter"
		local old = StarterPlayer:FindFirstChild("StarterCharacter")
		if old then
			old:Destroy()
		end
		model.Parent = StarterPlayer
		p:LoadCharacter()
		character = p.Character
		character:PivotTo(CFrame.new(O + Vector3.new(0, 3, 0)))
		character.HumanoidRootPart.Anchored = true
	elseif what == "pivot" then
		character:PivotTo(a)
	elseif what == "set" then
		p[a[1]] = a[2]
	elseif what == "kill" then
		character.Humanoid.Health = 0
	elseif what == "seat" then
		local seat = Instance.new(a)
		seat.Name, seat.Anchored, seat.Size, seat.CFrame = "Seat", true, Vector3.new(4, 1, 4), CFrame.new(O + Vector3.new(30, 1, 0)) * CFrame.Angles(0, 1, 0)
		seat.Parent = workspace
		character.HumanoidRootPart.Anchored = false
		task.wait(0.2)
		seat:Sit(character.Humanoid)
	end
	return
end
ask.Parent = game.ReplicatedStorage
while not told do
	task.wait(0.1)
end
out = told:split("\n")
local p = Players:GetPlayers()[1]
for _, w in { { "UserId", 5 }, { "Name", "Zed" }, { "HasVerifiedBadge", true }, { "DisplayName", "Zed" }, { "GameplayPaused", true }, { "DevEnableMouseLock", false }, { "CharacterAppearanceId", 7 } } do
	local ok, err = pcall(function()
		p[w[1]] = w[2]
	end)
	table.insert(out, `server sets {w[1]} = {ok} {err}`)
end
