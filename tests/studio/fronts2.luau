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
bad(BS, "GetBadgeInfoAsync", 1) W("badge 0", function() return BS:GetBadgeInfoAsync(0) end) W("badge real", function() return BS:GetBadgeInfoAsync(2124445684) end) W("badge -1", function() return BS:GetBadgeInfoAsync(-1) end)
bad(BS, "AwardBadge", 1, 1) bad(BS, "AwardBadgeAsync", 1, 1) W("award me", function() return BS:AwardBadgeAsync(p.UserId, 1) end) W("award me 0", function() return BS:AwardBadgeAsync(p.UserId, 0) end)
bad(BS, "UserHasBadgeAsync", 1, 1) W("has 0", function() return BS:UserHasBadgeAsync(1, 0) end) W("has user 0", function() return BS:UserHasBadgeAsync(0, 1) end) bad(BS, "UserHasBadge", 1, 1)
bad(BS, "CheckUserBadgesAsync", 1, { 1 }) bad(BS, "GetUserBadgesAsync", 1, { 1 }) W("check none", function() return BS:CheckUserBadgesAsync(1, {}) end) W("check words", function() return BS:CheckUserBadgesAsync(1, { "x" }) end) W("check many", function() return BS:CheckUserBadgesAsync(1, table.create(101, 1)) end)
for _, n in { "IsDisabled", "IsLegal" } do bad(BS, n, 1) end
bad(GS, "GetGroupInfoAsync", 7) W("group 0", function() return GS:GetGroupInfoAsync(0) end) W("group -1", function() return GS:GetGroupInfoAsync(-1) end) W("group huge", function() return GS:GetGroupInfoAsync(999999999999) end) W("group 1.5", function() return GS:GetGroupInfoAsync(7.5) end)
bad(GS, "GetGroupsAsync", 1) W("groups 0", function() return GS:GetGroupsAsync(0) end) W("groups -1", function() return GS:GetGroupsAsync(-1) end)
bad(GS, "GetAlliesAsync", 7) bad(GS, "GetEnemiesAsync", 7) W("allies 0", function() return GS:GetAlliesAsync(0) end) W("allies page", function() local a = GS:GetAlliesAsync(7) return a.IsFinished, a:GetCurrentPage() end) W("allies next", function() local a = GS:GetEnemiesAsync(7) while not a.IsFinished do a:AdvanceToNextPageAsync() end return a:AdvanceToNextPageAsync() end)
W("PromptJoinAsync()", function() return GS:PromptJoinAsync() end)
bad(US, "GetUserInfosByUserIdsAsync", { 1 }) for n, ids in { zero = { 0 }, minus = { -1 }, word = { "x" }, numeral = { "1" }, two = { 1, 1 }, none = {}, map = { a = 1 }, half = { 1.5 }, huge = { 99999999999999 } } do W("infos " .. n, function() return US:GetUserInfosByUserIdsAsync(ids) end) end
W("infos many", function() return US:GetUserInfosByUserIdsAsync(table.create(201, 1)) end)
bad(PO, "GetPolicyInfoForPlayerAsync", p) W("policy", function() return PO:GetPolicyInfoForPlayerAsync(p) end) bad(PO, "CanViewBrandProjectAsync", p, "x")
bad(TS, "SetTeleportSetting", "a", 1) bad(TS, "GetTeleportSetting", "a") W("setting", function() TS:SetTeleportSetting("k", { a = 1, [2] = true }) return TS:GetTeleportSetting("k"), TS:GetTeleportSetting("nope") end) W("setting odd", function() TS:SetTeleportSetting("k", workspace) return TS:GetTeleportSetting("k") end) W("setting fn", function() TS:SetTeleportSetting("k", function() end) return TS:GetTeleportSetting("k") end) W("setting vector", function() TS:SetTeleportSetting("k", Vector3.new(1, 2, 3)) return TS:GetTeleportSetting("k") end) W("setting number", function() TS:SetTeleportSetting(5, 6) return TS:GetTeleportSetting("5") end)
W("local data", function() return TS:GetLocalPlayerTeleportData() end) W("arriving gui", function() return TS:GetArrivingTeleportGui() end)
bad(TS, "SetTeleportGui", Instance.new("ScreenGui")) bad(TS, "GetPlayerPlaceInstanceAsync", 1) W("place of me", function() return TS:GetPlayerPlaceInstanceAsync(p.UserId) end)
TS.TeleportInitFailed:Connect(function(...) P("init failed", shape({ ... }), select(2, ...), (select(3, ...))) end)
bad(TS, "ReserveServerAsync", 0) bad(TS, "ReserveServer", 0) bad(TS, "Teleport", 0, p) bad(TS, "TeleportAsync", 0, { p }) bad(TS, "TeleportToPlaceInstance", 0, "x", p) bad(TS, "TeleportToPrivateServer", 0, "x", { p }) bad(TS, "TeleportToSpawnByName", 0, "x", p) bad(TS, "TeleportPartyAsync", 0, { p })
W("teleport 0", function() return TS:TeleportAsync(0, { p }) end) W("teleport none", function() return TS:TeleportAsync(0, {}) end) W("teleport words", function() return TS:TeleportAsync(0, { "x" }) end) W("teleport options", function() local o = Instance.new("TeleportOptions") o.ReservedServerAccessCode = "x" o.ShouldReserveServer = true return TS:TeleportAsync(0, { p }, o) end) W("teleport bad options", function() return TS:TeleportAsync(0, { p }, workspace) end)
W("options", function() local o = Instance.new("TeleportOptions") o:SetTeleportData({ a = 1 }) return o:GetTeleportData(), o.ShouldReserveServer, o.ServerInstanceId, o.ReservedServerAccessCode end) W("options odd", function() local o = Instance.new("TeleportOptions") o:SetTeleportData({ a = workspace, b = 2 }) return o:GetTeleportData() end) W("options fn", function() local o = Instance.new("TeleportOptions") o:SetTeleportData(print) return o:GetTeleportData() end)
task.wait(3)
