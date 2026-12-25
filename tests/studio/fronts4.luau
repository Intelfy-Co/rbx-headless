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
for n, id in { a = "EXP-1", b = "EXP-", c = "EXP-abc", d = "EXP-1-2", e = "exp-1", f = 1, g = "EXP-3500000000000000000", h = "", i = " EXP-1", j = "EXP-0" } do W(`sub {n}`, function() return MP:GetUserSubscriptionStatusAsync(p, id) end) end
W("sub details", function() return MP:GetUserSubscriptionDetailsAsync(p, "EXP-1") end) W("sub history", function() return MP:GetUserSubscriptionPaymentHistoryAsync(p, "EXP-1") end)
W("roles ()", function() return GS:GetRolesInGroupAsync() end) W("roles 1", function() return GS:GetRolesInGroupAsync(1) end) W("roles 1 7", function() return GS:GetRolesInGroupAsync(1, 7) end) W("roles 0 7", function() return GS:GetRolesInGroupAsync(0, 7) end) W("roles 1 0", function() return GS:GetRolesInGroupAsync(1, 0) end) W("roles me 7", function() return GS:GetRolesInGroupAsync(p.UserId, 7) end) W("roles x 7", function() return GS:GetRolesInGroupAsync("x", 7) end) W("roles -1 7", function() return GS:GetRolesInGroupAsync(-1, 7) end)
W("join", function() return GS:PromptJoinAsync("x") end)
W("levels ()", function() return MP:GetUsersPriceLevelsAsync() end) W("levels {}", function() return MP:GetUsersPriceLevelsAsync({}) end) W("levels me", function() return MP:GetUsersPriceLevelsAsync({ p.UserId }) end) W("levels x", function() return MP:GetUsersPriceLevelsAsync({ "x" }) end) W("levels 1", function() return MP:GetUsersPriceLevelsAsync(1) end)
W("robloxsub", function() return MP:GetRobloxSubscriptionDetailsAsync(p) end) W("robloxsub ()", function() return MP:GetRobloxSubscriptionDetailsAsync() end) W("robloxsub part", function() return MP:GetRobloxSubscriptionDetailsAsync(workspace) end)
W("group user", function() return p:GetRankInGroupAsync(0), p:GetRoleInGroupAsync(0), p:IsInGroupAsync(0) end) W("group user -1", function() return p:IsInGroupAsync(-1) end) W("group user x", function() return p:IsInGroupAsync("x") end) W("group user ()", function() return p:GetRankInGroupAsync() end) W("group user none", function() return p:GetRankInGroupAsync(999999999999), p:GetRoleInGroupAsync(999999999999) end)
W("badge ids", function() return BS:CheckUserBadgesAsync(1, { 0 }) end) W("badge ids 10", function() return BS:CheckUserBadgesAsync(1, table.create(10, 1)) end) W("badge ids map", function() return BS:CheckUserBadgesAsync(1, { a = 1 }) end) W("badge user 0", function() return BS:CheckUserBadgesAsync(0, { 1 }) end) W("get badge many", function() return BS:GetUserBadgesAsync(1, table.create(101, 1)) end) W("get badge 0", function() return BS:GetUserBadgesAsync(0, { 1 }) end) W("get badge word", function() return BS:GetUserBadgesAsync(1, { "x" }) end)
W("award -1", function() return BS:AwardBadgeAsync(p.UserId, -1) end) W("award user 0", function() return BS:AwardBadgeAsync(0, 1) end) W("award none", function() return BS:AwardBadgeAsync(p.UserId, 999999999999) end)
TS.TeleportInitFailed:Connect(function(...) P("init failed", shape({ ... }), select(2, ...), (select(3, ...))) end)
local part = workspace.Terrain
local function opt(key, v) local o = Instance.new("TeleportOptions") o[key] = v return o end
local CASES = {
	{ "TeleportAsync", 0, { p } }, { "TeleportAsync", -5, { p } }, { "TeleportAsync", 1, {} }, { "TeleportAsync", 1, { part } }, { "TeleportAsync", 1, { p }, workspace }, { "TeleportAsync", 1, { p, p } }, { "TeleportAsync", 1, { p, part } },
	{ "TeleportAsync", 1, { p }, opt("ReservedServerAccessCode", "x") }, { "TeleportAsync", 1, { p }, opt("ServerInstanceId", "x") }, { "TeleportAsync", 1, { p }, opt("ShouldReserveServer", true) }, { "TeleportAsync", 0, { p }, opt("ShouldReserveServer", true) },
	{ "Teleport", 1, part }, { "Teleport", 0, p }, { "Teleport", 1, p, 5, part }, { "TeleportToSpawnByName", 1, "x", part }, { "TeleportToPlaceInstance", 1, "x", part }, { "TeleportToPrivateServer", 1, "x", {} }, { "TeleportToPrivateServer", 1, "x", { part } }, { "TeleportToPrivateServer", 1, "x", { 5 } }, { "TeleportPartyAsync", 1, {} }, { "TeleportPartyAsync", 1, { part } }, { "TeleportPartyAsync", 1, { p } }, { "ReserveServerAsync", 0 }, { "ReserveServerAsync", -1 },
}
local both = opt("ServerInstanceId", "x") both.ShouldReserveServer = true table.insert(CASES, { "TeleportAsync", 1, { p }, both })
for i, c in CASES do local n = 0 for k in c do n = math.max(n, k :: number) end W(`{i} {c[1]} {c[2]}`, function() return TS[c[1]](TS, table.unpack(c, 2, n)) end) task.wait(if c[1] == "TeleportAsync" or c[1] == "TeleportPartyAsync" then 6 else 0.5) end
W("hang", function() return MP:PlayerOwnsAssetAsync(part, 1818) end)
task.wait(2)
