local me = game.Players.LocalPlayer
local ev = game.ReplicatedStorage:WaitForChild("Say")
ev.OnClientEvent:Wait() task.wait(1)
local function names(o) if not o then return "nil" end local r = {} for _, c in o:GetDescendants() do table.insert(r, c.Name) end table.sort(r) return `{o.Name}[{table.concat(r, ",")}]` end
local function off(root) local r = {} for _, c in root:GetDescendants() do local ok, a = pcall(function() return c.Archivable end) if ok and not a then table.insert(r, (c:GetFullName():gsub(me.Name, "Player1")) .. ":" .. c.ClassName) end end table.sort(r) return table.concat(r, " ") end
local function say(k, ...) ev:FireServer(k, ...) end
local RS = game.ReplicatedStorage
say("client store", tostring(RS:FindFirstChild("StoreOff")), tostring(RS:FindFirstChild("StoreOff") and (RS :: any).StoreOff.Archivable), names(RS:FindFirstChild("StoreOn")))
say("client Workspace", off(workspace)) say("client Players", off(game.Players))
say("client character", me.Character.Archivable, tostring(me.Character:Clone()))
say("client scripts", tostring(me.PlayerScripts:FindFirstChild("PlayerOff")))
say("end")
