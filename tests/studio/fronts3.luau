-- As fronts, from a client: which methods it may call, for whom, and what the others say.
local p = game.Players.LocalPlayer or game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait()
local MP, BS, GS, US, PO, TS = game:GetService("MarketplaceService") :: any, game:GetService("BadgeService") :: any, game:GetService("GroupService") :: any, game:GetService("UserService") :: any, game:GetService("PolicyService") :: any, game:GetService("TeleportService") :: any
local function shape(v: any, d: number?): string
	local ty, d = typeof(v), d or 0
	if ty == "table" then
		if (d :: number) > 3 then return "{..}" end
		local keys = {} for k in v do table.insert(keys, k) end table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
		if #v > 0 then return `[{math.min(#v, 99)}x{shape(v[1], (d :: number) + 1)}]` end
		local s = {} for _, k in keys do table.insert(s, `{k}:{shape(v[k], (d :: number) + 1)}`) end return "{" .. table.concat(s, ",") .. "}"
	elseif ty == "string" then return if #v < 40 and (v == "" or d == 0) then `"{v}"` else "string"
	elseif ty == "Instance" then return v.ClassName
	elseif (ty == "boolean" and d == 0) or ty == "nil" or ty == "EnumItem" then return tostring(v) end
	return if d == 0 then `{ty} {v}` else ty
end
local function W(name, fn) T(name, function()
	local done, r = false, nil
	local co = coroutine.running() local at
	task.spawn(function() r = table.pack(pcall(fn)) done = true if at then task.defer(co) end end)
	local waited = "" if not done then waited = "yields " at = true coroutine.yield() end
	if not r[1] then return waited .. "ERR " .. (tostring(r[2]):gsub("^[%w%.]*:%d+: ", "S: "):gsub(p.Name, "Player1"):gsub(if p.UserId > 99 then tostring(p.UserId) else "~~", "ID")) end
	local s = {} for i = 2, r.n do table.insert(s, shape(r[i])) end return waited .. table.concat(s, " ; ") end)
end
local function bad(o, name, ...)
	local good = table.pack(...)
	W(`{name}()`, function() return o[name](o) end)
	for i = 1, good.n do for k, v in { ["\"x\""] = "x", ["true"] = true, ["{}"] = {}, ["part"] = workspace:FindFirstChildOfClass("Terrain") } do
		local a = table.clone(good) a[i] = v
		W(`{name} {i}={k}`, function() return o[name](o, table.unpack(a, 1, good.n)) end)
	end if i > 1 then W(`{name} {i - 1} only`, function() return o[name](o, table.unpack(good, 1, i - 1)) end) end end
end
task.wait(3)
bad(MP, "UserOwnsGamePassAsync", 1, 1) bad(MP, "PlayerOwnsAssetAsync", p, 1818) W("info", function() return MP:GetProductInfoAsync(1818) end) W("info pass", function() return MP:GetProductInfoAsync(1, Enum.InfoType.GamePass) end)
for _, n in { "PromptPurchase", "PromptProductPurchase", "PromptGamePassPurchase", "PromptBundlePurchase", "PromptPremiumPurchase", "PromptSubscriptionPurchase", "PromptBulkPurchase", "PromptRobuxTransferAsync" } do W(n .. "()", function() return MP[n](MP) end) W(n .. " text", function() return MP[n](MP, "x", 1) end) end
W("receipt set", function() MP.ProcessReceipt = function() end return "ok" end) W("GetDeveloperProductsAsync", function() return MP:GetDeveloperProductsAsync() end)
W("sub status", function() return MP:GetUserSubscriptionStatusAsync(p, "EXP-1") end) W("BindReceiptHandler", function() return MP:BindReceiptHandler(Enum.ReceiptType.DeveloperProduct, function() end) end)
W("badge info", function() return BS:GetBadgeInfoAsync(1) end) W("award", function() return BS:AwardBadgeAsync(p.UserId, 1) end) W("has", function() return BS:UserHasBadgeAsync(p.UserId, 1) end) W("has other", function() return BS:UserHasBadgeAsync(1, 1) end) W("check other", function() return BS:CheckUserBadgesAsync(1, { 1 }) end) W("check", function() return BS:CheckUserBadgesAsync(p.UserId, { 1 }) end)
W("groups", function() return GS:GetGroupsAsync(1) end) W("group", function() return GS:GetGroupInfoAsync(7) end) W("PromptJoinAsync()", function() return GS:PromptJoinAsync() end) W("PromptJoinAsync text", function() return GS:PromptJoinAsync("x") end) W("PromptJoinAsync {}", function() return GS:PromptJoinAsync({}) end)
W("infos", function() return US:GetUserInfosByUserIdsAsync({ 1 }) end) W("policy", function() return PO:GetPolicyInfoForPlayerAsync(p) end) W("policy ()", function() return PO:GetPolicyInfoForPlayerAsync() end)
W("local data", function() return TS:GetLocalPlayerTeleportData() end) W("arriving gui", function() return TS:GetArrivingTeleportGui() end) W("setting", function() TS:SetTeleportSetting("k", { a = 1 }) return TS:GetTeleportSetting("k") end) W("place of", function() return TS:GetPlayerPlaceInstanceAsync(1) end) W("gui", function() return TS:SetTeleportGui(Instance.new("ScreenGui")) end) W("reserve", function() return TS:ReserveServerAsync(0) end) W("TeleportAsync", function() return TS:TeleportAsync(0, { p }) end)
TS.TeleportInitFailed:Connect(function(...) P("init failed", shape({ ... }), select(2, ...), (select(3, ...))) end)
W("Teleport 0", function() return TS:Teleport(0) end) W("Teleport ()", function() return TS:Teleport() end) W("Teleport 0 p", function() return TS:Teleport(0, p) end) W("Teleport words", function() return TS:Teleport("x") end)
W("rank ()", function() return MP:RankProductsAsync({}) end) W("rank one", function() return MP:RankProductsAsync({ { InfoType = Enum.InfoType.Product, Id = 1 } }) end) W("rank odd", function() return MP:RankProductsAsync({ { InfoType = Enum.InfoType.Asset, Id = 1 } }) end) W("rank plain", function() return MP:RankProductsAsync({ 1 }) end) W("rank word", function() return MP:RankProductsAsync({ { InfoType = Enum.InfoType.Product, Id = "x" } }) end) W("rank many", function() return MP:RankProductsAsync(table.create(51, { InfoType = Enum.InfoType.Product, Id = 1 })) end)
W("top ()", function() return MP:RecommendTopProductsAsync({}) end) W("top", function() return MP:RecommendTopProductsAsync({ Enum.InfoType.Product }) end) W("top odd", function() return MP:RecommendTopProductsAsync({ Enum.InfoType.Asset }) end) W("top word", function() return MP:RecommendTopProductsAsync({ "x" }) end)
W("sub info", function() return MP:GetSubscriptionProductInfoAsync("EXP-1") end) W("sub info x", function() return MP:GetSubscriptionProductInfoAsync("x") end) W("sub details", function() return MP:GetUserSubscriptionDetailsAsync(p, "EXP-1") end) W("sub history", function() return MP:GetUserSubscriptionPaymentHistoryAsync(p, "EXP-1") end)
W("roles", function() return GS:GetRolesInGroupAsync(1, 7) end) W("brand", function() return PO:CanViewBrandProjectAsync(p, "x") end) W("policy other", function() return PO:GetPolicyInfoForPlayerAsync(workspace) end)
W("levels", function() return MP:GetUsersPriceLevelsAsync({ p.UserId }) end) W("robloxsub", function() return MP:GetRobloxSubscriptionDetailsAsync(p) end) W("get badges", function() return BS:GetUserBadgesAsync(1, { 1 }) end) W("get badges mine", function() return BS:GetUserBadgesAsync(p.UserId, { 1 }) end)
W("prompt part", function() return MP:PromptPurchase(workspace, 1818) end) W("prompt part product", function() return MP:PromptProductPurchase(workspace, 1) end) W("prompt part pass", function() return MP:PromptGamePassPurchase(workspace, 1) end)
W("details ()", function() return TS:PromptExperienceDetailsAsync() end) W("details part", function() return TS:PromptExperienceDetailsAsync(workspace, 1) end) W("details x", function() return TS:PromptExperienceDetailsAsync(p, "x") end)
W("spawn part", function() return TS:TeleportToSpawnByName(0, "x") end) W("instance", function() return TS:TeleportToPlaceInstance(0, "x") end) W("private", function() return TS:TeleportToPrivateServer(0, "x", { p }) end) W("party", function() return TS:TeleportPartyAsync(0, { p }) end)
task.wait(1)
