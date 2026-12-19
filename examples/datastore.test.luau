local faults = headless.datastore
local service = game:GetService("DataStoreService")
local store = service:GetDataStore("Profiles")
store:SetAsync("p1", { coins = 50 })
faults.configure({ latencyMs = 250, outage = 2 })
local start = time()
local ok, reason = pcall(function()
	store:SetAsync("p1", { coins = 0 })
end)
assert(not ok and tostring(reason):find("outage"))
assert(time() - start == 0.25)
task.wait(2)
faults.failNext("UpdateAsync", 2)
local calls = 0
local function award()
	return store:UpdateAsync("p1", function(old)
		calls += 1
		return { coins = old.coins + 5 }
	end)
end
assert(not pcall(award))
assert(not pcall(award))
assert(award().coins == 55 and calls == 1)
faults.configure({ budget = 1 })
-- The write cached p1 for 4 seconds; skip the cache so this read uses the budget.
local fresh = Instance.new("DataStoreGetOptions")
fresh.UseCache = false
assert(store:GetAsync("p1", fresh).coins == 55)
assert(not pcall(function()
	store:RemoveAsync("p1")
end))
task.wait(60)
assert(store:GetAsync("p1").coins == 55)
local stats = faults.stats()
assert(stats.outage == 1 and stats.throttled == 1 and stats.injected == 2)
print("Failure recovery passed", stats.attempts, "requests")
