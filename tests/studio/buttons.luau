local ask = Instance.new("RemoteFunction")
ask.Name = "Ask"
local told
function ask.OnServerInvoke(p, what, a)
	if what == "tell" then
		told = a
	elseif what == "respawn" then
		p:LoadCharacter()
	elseif what == "tool" then
		local tool = Instance.new("Tool")
		tool.Name, tool.RequiresHandle = "One", false
		tool.Parent = p.Backpack
	end
	return
end
ask.Parent = game.ReplicatedStorage
while not told do
	task.wait(0.1)
end
out = told:split("\n")
