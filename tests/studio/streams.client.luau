-- The client's side of the recordings with streaming: what it holds, and what came and went.
local RS = game:GetService("ReplicatedStorage")
local last, log = os.clock(), {}
local function path(o) if not o then return "nil" end if typeof(o) ~= "Instance" then return tostring(o) end local s = o.Name while o.Parent and o.Parent ~= workspace and o.Parent ~= game do o = o.Parent s = o.Name .. "." .. s end return s end
local function tree(o)
	local s, kids = {}, o:GetChildren()
	table.sort(kids, function(a, b) return a.Name < b.Name end)
	for _, k in kids do table.insert(s, tree(k)) end
	return o.Name .. (if #s > 0 then "{" .. table.concat(s, " ") .. "}" else "")
end
workspace.DescendantAdded:Connect(function(o) last = os.clock() table.insert(log, "+" .. path(o) .. "(" .. #o:GetChildren() .. ")") end)
workspace.DescendantRemoving:Connect(function(o) last = os.clock() table.insert(log, "-" .. path(o)) end)
pcall(function() workspace.PersistentLoaded:Connect(function(p) table.insert(log, "PersistentLoaded") end) end)
local first = tree(workspace.Start) .. " loaded " .. tostring(game:IsLoaded())
local ask, say = RS:WaitForChild("Ask"), RS:WaitForChild("Say")
say.OnClientEvent:Connect(function(name, ...)
	local s = {} for i = 1, select("#", ...) do table.insert(s, path((select(i, ...)))) end
	table.insert(log, "<" .. name .. (if #s > 0 then " " .. table.concat(s, ",") else "") .. ">")
end)
local function quiet() local t = os.clock() last = t while os.clock() - last < 0.4 and os.clock() - t < 10 do task.wait(0.05) end end
local commands = {
	log = function() quiet() local s = table.concat(log, " ") log = {} return s end,
	tree = function(name) quiet() return tree(workspace[name]) end,
	refs = function()
		quiet() local r = workspace.Refs
		return string.format("ov %s ov2 %s primary %s beam %s %s", path(r.ov.Value), path(r.ov2.Value), path(r.m.PrimaryPart), path(r.beam.Attachment0), path(r.beam.Attachment1))
	end,
}
ask.OnClientInvoke = function(cmd, ...) return commands[cmd](...) end
RS:WaitForChild("Ready"):FireServer(first)
