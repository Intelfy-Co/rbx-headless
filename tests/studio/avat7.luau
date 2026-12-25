local ps = game:GetService("Players")
local RT, AT = Enum.HumanoidRigType, Enum.AccessoryType
local function D(t) local d = Instance.new("HumanoidDescription") :: any for k, v in t or {} do d[k] = v end return d end
local function made(t, d) local m = ps:CreateHumanoidModelFromDescription(d or D(), t or RT.R15) :: any m.HumanoidRootPart.Anchored = true m.Parent = workspace return m end
local function c3(c) return string.format("%.3g,%.3g,%.3g", c.R, c.G, c.B) end
local function v3(v) return string.format("%.3f,%.3f,%.3f", v.X, v.Y, v.Z) end
local function names(o) local r = {} for _, c in o:GetChildren() do table.insert(r, c.Name .. (if c.ClassName ~= c.Name then ":" .. c.ClassName else "")) end return table.concat(r, " ") end
local function scales(h) local r = {} for _, c in h:GetChildren() do if c:IsA("NumberValue") then table.insert(r, `{c.Name}={string.format("%.3g", c.Value)}`) end end return table.concat(r, " ") end
local BOTH = { RT.R6, RT.R15 }
local function each(fn) return function() local r = {} for _, t in BOTH do local ok, v = pcall(fn, t) table.insert(r, `{t.Name}: {if ok then v else "!" .. tostring(v):gsub("^[%w%.]*:%d+: ", "")}`) end return "\n   " .. table.concat(r, "\n   ") end end
local function cap(name, at) local a = Instance.new("Accessory") a.Name = name or "Cap" local h = Instance.new("Part") h.Name = "Handle" h.Size = V(1, 1, 1) h.CanCollide = false h.Parent = a local t = Instance.new("Attachment") t.Name = at or "HatAttachment" t.Parent = h return a end
local function worn(kind, inst, id) local a = Instance.new("AccessoryDescription") :: any a.AccessoryType = kind a.Instance = inst a.AssetId = id or 0 return a end
local function log(o, r) for _, e in { "ChildAdded", "ChildRemoved" } do o[e]:Connect(function(c) table.insert(r, (if e == "ChildAdded" then "+" else "-") .. c.Name) end) end end

local function accs(m) local r = {} for _, c in m:GetChildren() do if c:IsA("Accoutrement") then table.insert(r, c.Name) end end return table.concat(r, " ") end
local function desc(...) local d = D() for _, w in { ... } do w.Parent = d end return d end
local one, two, three = cap("One"), cap("Two", "BodyBackAttachment"), cap("Three", "NeckAttachment")
local function W(i) return worn(({ [one] = AT.Hat, [two] = AT.Back, [three] = AT.Neck })[i], i) end
local function place(m, a) local h, on = a.Handle, a.Handle:FindFirstChildWhichIsA("Weld") local c = h:FindFirstChildWhichIsA("RigidConstraint") local p = if c then c.Attachment1.Parent else on.Part1 task.wait() local rel = p.CFrame:ToObjectSpace(h.CFrame) local x, y, z = rel:ToOrientation() return `{p.Name} {v3(rel.Position)} {v3(V(math.deg(x), math.deg(y), math.deg(z)))} {v3(h.Size)} a={v3(h:FindFirstChildOfClass("Attachment").Position)}` end
local function why(f) local ok, e = pcall(f) return if ok then "" else "!" .. tostring(e):gsub("^[%w%.]*:%d+: ", ""):gsub("Humanoid::ApplyDescription%(%) ", "") end
local SP = game:GetService("StarterPlayer")
local p = ps:GetPlayers()[1] or ps.PlayerAdded:Wait() if not p.Character then p.CharacterAdded:Wait() end task.wait(1)
local function look(c) local h = c:FindFirstChildOfClass("Humanoid") local cd = h and h:FindFirstChildOfClass("HumanoidDescription") return `{accs(c)} [{cd and #cd:GetChildren()}] {h and h.RigType.Name} {h and scales(h)} {c:FindFirstChild("Head") and c3(c.Head.Color)}` end
local function L(name, d, after) T("load " .. name, function() local ev = {} local links = { p.CharacterAdded:Connect(function(c) table.insert(ev, "added " .. look(c)) c.Humanoid.ApplyDescriptionFinished:Connect(function() table.insert(ev, "finished") end) end), p.CharacterAppearanceLoaded:Connect(function(c) table.insert(ev, "looks " .. look(c)) end), p.CharacterRemoving:Connect(function(c) table.insert(ev, "removing") end) } local e = why(function() p:LoadCharacterWithHumanoidDescription(d()) end) table.insert(ev, "back " .. (if p.Character then look(p.Character) else "nil") .. e) task.wait(0.3) for _, l in links do l:Disconnect() end if after then table.insert(ev, after(p.Character)) end return "\n   " .. table.concat(ev, "\n   ") end) end
L("blank", function() return D() end)
L("colours and scales", function() return D({ HeadColor = Color3.new(1, 0, 0), HeadScale = 1.5, BodyTypeScale = 0.5 }) end)
L("accessories", function() return desc(W(one), W(two)) end, function(c) c.Humanoid:ApplyDescription(desc(W(two))) return look(c) end)
L("twice the same", function() return desc(W(one), W(one)) end)
L("an unknown one", function() return desc(worn(AT.Unknown, one)) end)
L("nil", function() return nil :: any end)
L("part", function() return Instance.new("Part") :: any end)
local sc = made(RT.R15, D({ HeadScale = 1.25 })) sc.Name = "StarterCharacter" sc.HumanoidRootPart.Anchored = false sc.Humanoid:AddAccessory(cap("Own")) sc.Parent = SP
L("with a starter character", function() return desc(W(one)) end)
T("starter character plain", function() p:LoadCharacter() task.wait(0.3) local c = p.Character return `{look(c)} {names(c.Humanoid)}` end)
sc:Destroy()
local bare = Instance.new("Model") bare.Name = "StarterCharacter" do local r = Instance.new("Part") r.Name = "HumanoidRootPart" r.Size = V(2, 2, 1) r.Parent = bare cap("Own").Parent = bare Instance.new("Humanoid", bare) Instance.new("Shirt", bare) Instance.new("HumanoidDescription", bare.Humanoid) end bare.Parent = SP
L("with a bare starter character", function() return desc(W(one)) end)
bare:Destroy()
T("character reset", function() p:LoadCharacterWithHumanoidDescription(desc(W(one))) local c = p.Character local ev = {} log(c, ev) c.Humanoid:ApplyDescriptionReset(desc(W(two))) return `{look(c)} {c:FindFirstChild("Animate") ~= nil} {c.Humanoid.Health} {c.Parent}` end)
T("applied in play", function() local c = p.Character local h = c.Humanoid h:ApplyDescription(D({ HeadScale = 2, HeightScale = 1.5 })) task.wait(0.5) return `{look(c)} {string.format("%.3f", h.HipHeight)} {v3(c.Head.Size)}` end)
-- Each answer on one line.
for i, line in out do out[i] = line:gsub("%s*\n%s*", " / "):gsub("%s+$", ""):gsub("%-0%.000", "0.000") end
