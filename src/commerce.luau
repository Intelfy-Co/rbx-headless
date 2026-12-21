-- CommerceService: real-world commerce products from headless.commerceProducts,
-- keyed by product ID (numeric, with or without its COM- prefix). Nothing reaches
-- Roblox's store. Purchase prompts are recorded in headless.commercePrompts and
-- answered on the next frame by headless.commercePurchase: true buys, false or nil
-- closes the webview, and a function(player, productId) decides per prompt.
return function(host, env)
	local method, headless, task = host.method, env.headless, env.task
	headless.commercePrompts, headless.commercePurchases, headless.commerceBrowserPrompts = {}, {}, {}
	local function shown(v)
		return if type(v) == "number" then "double" else typeof(v)
	end
	local function productId(v, name)
		if type(v) == "number" then
			v = tostring(v)
		end
		if type(v) ~= "string" then
			error(`Unable to cast {shown(v)} to string`, 3)
		end
		return v
	end
	-- A fixture entry: IsForSale, an Item of Name, Description, IconImageAssetId,
	-- DisplayPrice and IsPurchasable, Benefits, and optionally the bundled
	-- DeveloperProductId and AvatarAssetId that a purchase grants.
	local function entryOf(id)
		local list = headless.commerceProducts or {}
		local bare = string.match(id, "^COM%-(.+)$") or id
		for _, key in { id, bare, "COM-" .. bare, tonumber(bare) } do
			if key ~= nil and list[key] ~= nil then
				return list[key]
			end
		end
		return nil
	end
	local function copy(v)
		if type(v) ~= "table" then
			return v
		end
		local out = {}
		for k, x in v do
			out[k] = copy(x)
		end
		return out
	end
	local function localPlayer(svc)
		local players = svc.Parent and svc.Parent:FindFirstChildOfClass("Players")
		return players and players.LocalPlayer
	end
	local function eligible(player)
		local policy = (headless.policies or {})[player.UserId]
		return policy == nil or policy.IsEligibleToPurchaseCommerceProduct ~= false
	end

	-- Product info needs a signed-in user, so the server gets HTTP 401 as in a live
	-- experience. It yields a frame.
	method("CommerceService", "GetCommerceProductInfoAsync", function(svc, id)
		id = productId(id)
		task.wait()
		if not localPlayer(svc) then
			error("GetCommerceProductInfoAsync: HTTP 401 (Unauthorized)", 2)
		end
		local entry = entryOf(id)
		if not entry then
			host.limit("missingCommerceProduct")
			error(`GetCommerceProductInfoAsync: HTTP 404 (Not Found) for commerce product {id}`, 2)
		end
		local item = entry.Item or {}
		return {
			IsForSale = entry.IsForSale ~= false,
			Item = {
				Name = item.Name or "",
				Description = item.Description or "",
				IconImageAssetId = item.IconImageAssetId or 0,
				DisplayPrice = item.DisplayPrice or "",
				IsPurchasable = item.IsPurchasable ~= false,
			},
			Benefits = copy(entry.Benefits or {}),
		}
	end)

	-- A client may prompt only its LocalPlayer. A purchase needs the product on sale
	-- and purchasable and the player not marked ineligible by the policy fixture's
	-- IsEligibleToPurchaseCommerceProduct. It grants the bundled avatar item to
	-- headless.ownedAssets and sends the bundled developer product's receipt to the
	-- server's receipt handlers. PromptCommerceProductPurchaseFinished then fires on
	-- the server and the buyer's client, bought or not.
	local function serverPlayer(svc, p, name)
		if not (typeof(p) == "Instance" and p:IsA("Player")) then
			error(`Unable to cast {shown(p)} to Player`, 3)
		end
		local me = localPlayer(svc)
		if me and p ~= me then
			error(`{name} can only prompt the local player from a client`, 3)
		end
		return host.original and host.original(p) or p
	end
	method("CommerceService", "PromptCommerceProductPurchase", function(svc, p, id)
		local player = serverPlayer(svc, p, "PromptCommerceProductPurchase")
		id = productId(id)
		table.insert(headless.commercePrompts, { player = player, userId = player.UserId, productId = id })
		task.delay(0, function()
			if player.Parent ~= env.game:GetService("Players") then
				return
			end
			local rule, entry = headless.commercePurchase, entryOf(id)
			local yes = if type(rule) == "function" then rule(player, id) == true else rule == true
			local item = entry and entry.Item or {}
			if yes and entry and entry.IsForSale ~= false and item.IsPurchasable ~= false and eligible(player) then
				table.insert(headless.commercePurchases, { player = player, userId = player.UserId, productId = id })
				if entry.AvatarAssetId then
					host.grantAsset(player, entry.AvatarAssetId)
				end
				if entry.DeveloperProductId then
					host.commerceReceipt(player, entry.DeveloperProductId)
				end
			end
			local server = env.game:GetService("CommerceService")
			host.event(server, "PromptCommerceProductPurchaseFinished"):fire(player, id)
			local own = host.clientCopy(player, player)
			if own then
				local client = headless.clientGame(player):GetService("CommerceService")
				host.onClient(player, function()
					host.event(client, "PromptCommerceProductPurchaseFinished"):fire(own, id)
				end)
			end
		end)
	end)
	host.property("CommerceService", "PromptCommerceProductPurchaseFinished", function(o)
		return host.event(o, "PromptCommerceProductPurchaseFinished")
	end)

	-- Legacy. The browser opens only for a URL that starts with an entry of
	-- headless.commerceAllowlist; any other request is ignored. Each one is recorded
	-- with whether it opened.
	method("CommerceService", "PromptRealWorldCommerceBrowser", function(svc, p, url)
		local player = serverPlayer(svc, p, "PromptRealWorldCommerceBrowser")
		if type(url) ~= "string" then
			error(`Unable to cast {shown(url)} to string`, 2)
		end
		local opened = false
		for _, prefix in headless.commerceAllowlist or {} do
			if string.sub(url, 1, #prefix) == prefix then
				opened = true
			end
		end
		table.insert(headless.commerceBrowserPrompts, { player = player, url = url, opened = opened })
	end)
	-- Legacy. Whether the client's user may buy commerce products: true unless the
	-- policy fixture's IsEligibleToPurchaseCommerceProduct is false. The server has
	-- no current user.
	method("CommerceService", "UserEligibleForRealWorldCommerceAsync", function(svc)
		task.wait()
		local me = localPlayer(svc)
		if not me then
			return false
		end
		return eligible(me)
	end)
end
