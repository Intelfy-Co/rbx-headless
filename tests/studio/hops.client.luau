-- The client's side of hops.luau: when each part came and went.
local RS = game:GetService("ReplicatedStorage")
local events = {}
local function hook(name)
	local f = workspace:WaitForChild(name)
	local seen = {}
	local function cell(p) return tonumber(string.match(p.Name, "%-?%d+$")) end
	f.ChildAdded:Connect(function(p) table.insert(events, { workspace:GetServerTimeNow(), "+" .. name, cell(p) }) end)
	f.ChildRemoved:Connect(function(p) table.insert(events, { workspace:GetServerTimeNow(), "-" .. name, cell(p) }) end)
end
hook("P") hook("Q")
RS:WaitForChild("Take").OnClientInvoke = function() local e = events events = {} return e end
RS:WaitForChild("Ready"):FireServer()
