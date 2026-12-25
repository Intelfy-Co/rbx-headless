local ask = Instance.new("RemoteFunction")
ask.Name = "Ask"
local told
function ask.OnServerInvoke(p, what, a)
	told = a
	return
end
ask.Parent = game.ReplicatedStorage
while not told do
	task.wait(0.1)
end
out = told:split("\n")
