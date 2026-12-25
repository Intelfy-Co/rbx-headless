-- Members that Roblox lists and few games use: what each answers a server script and a
-- LocalScript (`odds.client.luau`), wrong arguments included.
local Players = game:GetService("Players")
local p = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
local e = Instance.new("RemoteEvent") e.Name = "Say" e.Parent = game.ReplicatedStorage
local said e.OnServerEvent:Connect(function(_, t) said = t end)
local function S(n) return game:GetService(n) :: any end
local C = Content.fromUri("rbxasset://textures/face.png")
T("rate", function() return S("SocialService"):PromptRateExperienceAsync() end)
for name, v in { empty = {}, text = "x", content = C, array = { C }, unknown = { ColorMap = C }, image = { NormalMapContent = C }, ["not content"] = { TextureContent = 5 } } do T("texture " .. name, function() return S("AssetService"):CreateTextureAsync(v) end) end
T("texture nil", function() return S("AssetService"):CreateTextureAsync() end)
for _, v in { "x", 0, -5 } do T("creator " .. v, function() return S("AssetService"):GetCreatorAssetID(v) end) end
T("link can", function() return S("AuthService"):CanPromptAccountLinkAsync() end)
T("link nil", function() return S("AuthService"):PromptAccountLinkAsync() end)
T("link", function() return S("AuthService"):PromptAccountLinkAsync({}) end)
T("scope", function() return typeof(S("TestService").ScopeTime) end)
T("scope called", function() return S("TestService"):ScopeTime("x", function() end) end)
for _, c in { "ScreenGui", "BillboardGui", "SurfaceGui", "AdGui" } do T("tree " .. c, function() return (Instance.new(c :: any) :: any):GetLayoutNodeTree() end) end
T("cloud v1", function() return S("OpenCloudService"):GetApiV1() end)
T("cloud new", function() return Instance.new("OpenCloudApiV1" :: any) end)
for i, a in { {}, { "v1" }, { "v1", "Nope" } } do T("cloud invoke " .. i, function() return S("OpenCloudService"):InvokeAsync(table.unpack(a)) end) end
for i, a in { {}, { 1 }, { 1, 1 }, { -1, 0 }, { 5, 20 } } do T("points award " .. i, function() return S("PointsService"):AwardPoints(table.unpack(a)) end) end
T("points", function() return S("PointsService"):GetAwardablePoints(), S("PointsService"):GetGamePointBalance(1), S("PointsService"):GetPointBalance(1) end)
T("points text", function() return S("PointsService"):GetPointBalance("x") end)
T("voice", function() return S("VoiceChatInternal").VoiceChatState end)
T("voice set", function() S("VoiceChatInternal").VoiceChatState = 1 end)
T("save", function() return (game :: any):SavePlace() end)
T("save text", function() return (game :: any):SavePlace("x") end)
T("sampler", function() return S("VideoService"):CreateVideoSamplerAsync(Content.none) end)
T("ad", function() return (Instance.new("AdGui") :: any).OnAdEvent end)
T("ad set", function() (Instance.new("AdGui") :: any).OnAdEvent = function() end return "set" end)
local M = S("MicroProfilerService")
for i, a in { {}, { 0 }, { 0, 0 }, { 0, 0, 4 }, { 0, 0, 4, 5 }, { "x", 0, 4, buffer.create(8), 0 }, { 0, 0, 4, buffer.create(8) }, { 0, 0, 4, buffer.create(8), "x" }, { 1, 0, 4, buffer.create(8), 0 } } do T("profile range " .. i, function() return M:GetDataInRange(table.unpack(a)) end) end
for i, a in { {}, { 5 }, { buffer.create(4) }, { buffer.create(4), 5 }, { buffer.create(4), buffer.create(4) } } do T("profile command " .. i, function() return M:ProcessCommand(table.unpack(a)) end) end
for _, a in { "x", 9, -1 } do T("profile size " .. a, function() return M:GetDataSize(a) end) end
T("profile event", function() return typeof(M.DataChanged) end)
for _, k in Enum.BinType:GetEnumItems() do
	local h, heard = Instance.new("HopperBin"), {} h.Changed:Connect(function(n) table.insert(heard, n) end) h.TextureId = "rbxassetid://5" h.BinType = k task.wait()
	P("bin " .. k.Name, h.TextureId, table.concat(heard, " "))
end
-- What a script holds that is not in the game.
local A = S("SceneAnalysisService")
local function shape(t: any, deep) local s = {} for _, c in t.Children do table.insert(s, c.Name .. ":" .. (if deep then tostring(c.Size) else "") .. (if c.Children then "(" .. shape(c, deep) .. ")" else "")) end return table.concat(s, " ") end
-- Studio ran this script under the name s.
local function named(s) return (string.gsub(s, "(ServerScriptService%.)" .. script.Name, "%1s")) end
local held = {} for i = 1, 3 do table.insert(held, Instance.new("Folder")) end held.part = Instance.new("Part") held.child = Instance.new("Decal", held.part)
held.clone = Instance.new("Hat"):Clone() held.gone = Instance.new("Sky") held.gone:Destroy() held.tween = S("TweenService"):Create(workspace, TweenInfo.new(1), { Gravity = 9 })
T("unparented", function() local t = A:GetUnparentedInstancesAsync() local all = shape(t, true) return t.Name, named((string.gsub(all, "RemoteEvent:%d+ ?", ""))) end)
T("script memory", function() local t = A:GetScriptMemoryAsync() return t.Name, t.Size > 0, named(string.match(shape(t), "ServerScriptService:%b()")) end)
local floor = Instance.new("Part") floor.Size = V(40, 4, 40) floor.Position = V(60, -2, 60) floor.Anchored = true floor.Parent = workspace
for _, how in { "falls", "is hit" } do
	local n, t = 0, 0 local a = Instance.new("Part") a.Size = V(2, 2, 2) a.Position = V(60, 5, 60) a.Anchored = how == "is hit" a.Parent = workspace if not a.Anchored then a:SetNetworkOwner(nil) end
	a.LocalSimulationTouched:Connect(function() n += 1 end) a.Touched:Connect(function() t += 1 end)
	if a.Anchored then local b = Instance.new("Part") b.Position = V(60, 12, 60) b.Parent = workspace b:SetNetworkOwner(nil) end
	task.wait(1.5) P("simulated touch, one that " .. how, n > 0, t > 0) a:Destroy()
end
local t0 = os.clock() while not said and os.clock() - t0 < 30 do task.wait(0.1) end
for _, l in string.split(said or "no client", "\n") do table.insert(out, "client " .. l) end
table.sort(out)
