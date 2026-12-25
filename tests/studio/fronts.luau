-- What the methods of the market, badge, group, user, policy and teleport services do with
-- arguments of every kind, and which of them wait. No prompt here is complete enough to
-- open. Answers that came from Roblox's own servers are left out of the recording.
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
-- Marketplace: nothing here can open a prompt, since each prompt lacks an argument or has a bad one.
bad(MP, "GetProductInfo", 1818, Enum.InfoType.Asset) bad(MP, "GetProductInfoAsync", 1818, Enum.InfoType.Asset)
for _, a in { { 1818 }, { 1818, 0 }, { 1818, "Asset" }, { 1818, 99 }, { "1818" }, { 0 }, { -5 }, { 1.5 }, { 1, Enum.InfoType.Product }, { 1, Enum.InfoType.GamePass }, { 1, Enum.InfoType.Bundle }, { 1, Enum.InfoType.Subscription }, { "EXP-1", Enum.InfoType.Subscription } } do W(`info {a[1]} {a[2]}`, function() return MP:GetProductInfoAsync(table.unpack(a)) end) end
bad(MP, "UserOwnsGamePassAsync", 1, 1) W("pass 0", function() return MP:UserOwnsGamePassAsync(1, 0) end) W("pass user 0", function() return MP:UserOwnsGamePassAsync(0, 1) end) W("pass user -1", function() return MP:UserOwnsGamePassAsync(-1, 1) end)
bad(MP, "PlayerOwnsAsset", p, 1818) bad(MP, "PlayerOwnsAssetAsync", p, 1818) bad(MP, "PlayerOwnsBundleAsync", p, 1) W("asset 0", function() return MP:PlayerOwnsAssetAsync(p, 0) end) W("bundle 0", function() return MP:PlayerOwnsBundleAsync(p, 0) end)
W("GetDeveloperProductsAsync", function() return MP:GetDeveloperProductsAsync() end)
for _, n in { "PromptPurchase", "PromptProductPurchase", "PromptGamePassPurchase", "PromptBundlePurchase", "PromptPremiumPurchase", "PromptSubscriptionPurchase", "PromptCancelSubscription", "PromptBulkPurchase", "PromptRobuxTransferAsync" } do
	W(n .. "()", function() return MP[n](MP) end) W(n .. " text", function() return MP[n](MP, "x", 1) end) W(n .. " true", function() return MP[n](MP, true, 1) end) W(n .. " part", function() return MP[n](MP, workspace.Terrain, 1) end)
	if n ~= "PromptPremiumPurchase" then W(n .. " player only", function() return MP[n](MP, p) end) if n ~= "PromptBulkPurchase" then W(n .. " bad id", function() return MP[n](MP, p, {}) end) end end
end
bad(MP, "GetUserSubscriptionStatusAsync", p, "EXP-1") bad(MP, "GetSubscriptionProductInfoAsync", "EXP-1") bad(MP, "GetUserSubscriptionDetailsAsync", p, "EXP-1") bad(MP, "GetUserSubscriptionPaymentHistoryAsync", p, "EXP-1")
bad(MP, "RankProductsAsync", {}) bad(MP, "RecommendTopProductsAsync", {}) W("RankProducts one", function() return MP:RankProductsAsync({ { InfoType = Enum.InfoType.Product, Id = 1 } }) end) W("RankProducts odd", function() return MP:RankProductsAsync({ { InfoType = Enum.InfoType.Asset, Id = 1 } }) end) W("Recommend", function() return MP:RecommendTopProductsAsync({ Enum.InfoType.Product }) end)
W("receipt set", function() MP.ProcessReceipt = nil MP.ProcessReceipt = function() end return "ok" end) W("receipt text", function() MP.ProcessReceipt = "x" end) W("receipt get", function() return MP.ProcessReceipt end)
bad(MP, "BindReceiptHandler", Enum.ReceiptType.DeveloperProduct, function() end)
