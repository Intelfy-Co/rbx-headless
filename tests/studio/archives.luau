-- On a floor.
local RS = game.ReplicatedStorage
local ev = Instance.new("RemoteEvent") ev.Name = "Say" ev.Parent = RS
local function made(class, name, parent, off) local o = Instance.new(class) o.Name = name if off then o.Archivable = false end o.Parent = parent return o end
-- Before anyone joins.
made("Folder", "GuiOff", game.StarterGui, true) local sg = made("ScreenGui", "ScreenOff", game.StarterGui, true) made("Frame", "In", sg)
local sg2 = made("ScreenGui", "ScreenOn", game.StarterGui) made("Frame", "FrameOff", sg2, true) made("Frame", "FrameOn", sg2)
local tool = made("Tool", "ToolOff", game.StarterPack, true) made("Part", "Handle", tool)
local tool2 = made("Tool", "ToolOn", game.StarterPack) made("Part", "Handle", tool2) made("Folder", "KidOff", tool2, true)
made("Folder", "CharOff", game.StarterPlayer.StarterCharacterScripts, true) made("Folder", "CharOn", game.StarterPlayer.StarterCharacterScripts)
made("Folder", "PlayerOff", game.StarterPlayer.StarterPlayerScripts, true)
made("Folder", "StoreOff", RS, true) local on = made("Folder", "StoreOn", RS) made("Folder", "InOff", on, true)
local me = game.Players.PlayerAdded:Wait()
local char = me.Character or me.CharacterAdded:Wait()
task.wait(3)
local function names(o) if not o then return "nil" end local r = {} for _, c in o:GetDescendants() do table.insert(r, c.Name) end table.sort(r) return `{o.Name}[{table.concat(r, ",")}]` end
local function off(root) local r = {} for _, c in root:GetDescendants() do local ok, a = pcall(function() return c.Archivable end) if ok and not a then local p = c:GetFullName():gsub(me.Name, "Player1") table.insert(r, p .. ":" .. c.ClassName) end end table.sort(r) return table.concat(r, " ") end
P("not archivable in the Workspace", off(workspace)) P("not archivable in Players", off(game.Players)) P("not archivable elsewhere", off(game.StarterPlayer), "|", off(game.StarterGui), "|", off(game.ReplicatedStorage))
T("services", function() local r = {} for _, s in { workspace, game.Players, game.Lighting, game.StarterGui, workspace.Terrain, game } do table.insert(r, s.Name:sub(1, 8) .. "=" .. tostring(s.Archivable)) end return table.concat(r, " ") end)
P("character", char.Archivable, names(char:Clone()):sub(1, 60)) P("player", me.Archivable, me:Clone())
P("character's children off", (function() local r = {} for _, c in char:GetChildren() do if not c.Archivable then table.insert(r, c.Name) end end return table.concat(r, ",") end)())
P("PlayerGui", names(me.PlayerGui)) P("Backpack", names(me.Backpack)) P("scripts", char:FindFirstChild("CharOff"), char:FindFirstChild("CharOn"))
local m = Instance.new("Model") m.Name = "M" local a = made("Part", "A", m, true) local b = made("Part", "B", m) local c = made("Part", "C", a) made("Folder", "D", b, true) made("Folder", "E", b)
P("children", names(m:Clone())) P("itself", a:Clone(), pcall(a.Clone, a)) P("from existing", (pcall(function() return Instance.fromExisting(a).Archivable end)), Instance.fromExisting(a).Archivable, Instance.fromExisting(a).Name)
m.PrimaryPart = a P("primary part left out", m:Clone().PrimaryPart) m.PrimaryPart = b P("primary part kept", names(m:Clone().PrimaryPart))
local ref = made("ObjectValue", "Ref", m) ref.Value = a P("value left out", (function() local k = m:Clone() return k.Ref.Value == a, k.Ref.Value end)()) ref.Value = b P("value kept", m:Clone().Ref.Value == b)
local w = made("WeldConstraint", "W", b) w.Part0, w.Part1 = b, a P("weld to one left out", (function() local k = m:Clone().B.W return k.Part0 == b, k.Part1, k.Part1 == a end)())
P("whole off", (function() m.Archivable = false local k = m:Clone() m.Archivable = true return k end)())
P("clone keeps the flag", m:Clone().Archivable, m:Clone().B.Archivable)
T("serialized", function() local S = game:GetService("SerializationService") local buf = S:SerializeInstancesAsync({ m }) return names(S:DeserializeInstancesAsync(buf)[1]) end)
T("serialized itself", function() local S = game:GetService("SerializationService") local buf = S:SerializeInstancesAsync({ a }) local l = S:DeserializeInstancesAsync(buf) return #l, l[1] and l[1].Archivable end)
T("union", function() local x, y = Instance.new("Part"), Instance.new("Part") x.Archivable = false x.Parent = workspace y.Parent = workspace local u = x:UnionAsync({ y }) return u.Archivable, u.Name end)
P("sounds", (function() local r = {} for _, s in char.HumanoidRootPart:GetChildren() do if s:IsA("Sound") then table.insert(r, s.Name .. "=" .. tostring(s.Archivable)) end end return table.concat(r, " ") end)())
me:LoadCharacterAsync() task.wait(1) P("after respawn", names(me.PlayerGui), names(me.Backpack), me.Character.Archivable)
P("starter gear", names(me:FindFirstChild("StarterGear")))
local done = false
ev.OnServerEvent:Connect(function(_, k, ...) if k == "end" then done = true else P(k, ...) end end)
ev:FireAllClients()
local t0 = os.clock() while not done and os.clock() - t0 < 30 do task.wait(0.1) end
