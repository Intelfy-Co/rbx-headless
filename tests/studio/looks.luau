-- When a player counts as having its appearance: from the first one on, but for a new character's load.
local Players = game:GetService("Players")
local p = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
if not p.Character then p.CharacterAdded:Wait() end
task.wait(2)
local function L(name) P(name, p:HasAppearanceLoaded()) end
L("in play")
p.Character:Destroy() L("character destroyed")
p.Character = nil L("character nil") task.wait(.5) L("half a second later")
p.CharacterAdded:Once(function() L("in CharacterAdded") end)
p.CharacterAppearanceLoaded:Once(function() L("in CharacterAppearanceLoaded") end)
p:LoadCharacter() L("LoadCharacter returned") task.wait(2) L("loaded")
local old = p.Character
p.Character = nil L("nil again") p.Character = old L("the old one back") task.wait(.5) L("the old one later")
local m = Instance.new("Model") m.Parent = workspace p.Character = m L("a bare model") task.wait(1) L("a bare model later")
p.Character = nil L("nil after the model")
p:ClearCharacterAppearance() L("cleared")
